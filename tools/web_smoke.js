// Headless-browser smoke test of dist/web. Serves it like the Cloudflare
// Worker does (index.wasm -> index.wasm.gz + Content-Encoding: gzip), loads it
// in Chromium, presses W for a few seconds, and checks: no page errors, the
// canvas exists, and the frame has plenty of bright neon pixels.
// Usage: node tools/web_smoke.js [dist/web] [out.png]
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const root = path.resolve(process.argv[2] || path.join(__dirname, '..', 'dist', 'web'));
const out = process.argv[3] || path.join(__dirname, '..', 'build', 'web_smoke.png');
const T = { html: 'text/html', js: 'application/javascript', wasm: 'application/wasm', pck: 'application/octet-stream', png: 'image/png' };

const server = http.createServer((req, res) => {
  let p = req.url.split('?')[0]; if (p === '/') p = '/index.html';
  const ext = p.split('.').pop(), wasm = ext === 'wasm';
  const f = path.join(root, path.basename(p) + (wasm ? '.gz' : ''));
  if (!fs.existsSync(f)) { res.writeHead(404); return res.end(); }
  const h = { 'Content-Type': T[ext] || 'application/octet-stream' };
  if (wasm) h['Content-Encoding'] = 'gzip';
  res.writeHead(200, h); fs.createReadStream(f).pipe(res);
});

(async () => {
  await new Promise(r => server.listen(0, r));
  const url = `http://localhost:${server.address().port}/index.html`;
  const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
  const errors = [];
  let fail = '';
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
    page.on('pageerror', e => errors.push(String(e)));
    page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
    await page.goto(url);
    await page.waitForFunction(() => document.querySelector('#status')?.style.display === 'none' ||
      getComputedStyle(document.querySelector('#status') || document.body).visibility === 'hidden', null, { timeout: 60000 }).catch(() => {});
    await page.waitForTimeout(4000);
    await page.mouse.click(640, 360);
    await page.keyboard.down('KeyW');
    await page.waitForTimeout(3000);
    await page.keyboard.up('KeyW');
    fs.mkdirSync(path.dirname(out), { recursive: true });
    const png = await page.screenshot({ path: out });
    const bright = await page.evaluate(async (b64) => {
      const img = new Image(); img.src = 'data:image/png;base64,' + b64; await img.decode();
      const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
      const x = c.getContext('2d'); x.drawImage(img, 0, 0);
      const d = x.getImageData(0, 0, c.width, c.height).data; let n = 0;
      for (let i = 0; i < d.length; i += 16) if (Math.max(d[i], d[i + 1], d[i + 2]) > 180) n++;
      return n / (d.length / 16);
    }, png.toString('base64'));
    const hasCanvas = await page.$('canvas') !== null;
    const realErrors = errors.filter(e => !/favicon|WebGL: INVALID|GPU stall/i.test(e));
    if (!hasCanvas) fail = 'no canvas';
    else if (bright < 0.02) fail = `frame too dark (bright=${bright.toFixed(3)})`;
    else if (realErrors.length) fail = 'page errors: ' + realErrors.slice(0, 3).join(' | ');
    console.log(fail ? `WEB SMOKE FAIL: ${fail}` : `WEB SMOKE PASS (bright=${bright.toFixed(3)}, screenshot ${out})`);
  } catch (e) {
    fail = String(e); console.log('WEB SMOKE FAIL: ' + fail);
  }
  await browser.close(); server.close();
  process.exit(fail ? 1 : 0);
})();
