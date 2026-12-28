// Cloudflare Worker: serves the Godot web build from this repo's dist/web on GitHub.
// index.wasm is stored gzipped (Cloudflare caps files at 25 MiB) and sent with
// Content-Encoding: gzip so the browser inflates it transparently.
const REPO = "tonyjmartinez/circuit-survival";
const DEFAULT_REF = "claude/clever-tesla-yt2bq3";

const TYPES = {
  html: "text/html; charset=utf-8",
  js: "application/javascript",
  wasm: "application/wasm",
  pck: "application/octet-stream",
  png: "image/png",
};

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    let path = url.pathname === "/" ? "/index.html" : url.pathname;
    if (!/^\/[\w.\-]+$/.test(path)) return new Response("Not found", { status: 404 });
    const ext = path.split(".").pop();
    if (!TYPES[ext]) return new Response("Not found", { status: 404 });

    const ref = (env && env.GIT_REF) || DEFAULT_REF;
    const isWasm = ext === "wasm";
    const src = `https://raw.githubusercontent.com/${REPO}/${ref}/dist/web${path}${isWasm ? ".gz" : ""}`;
    // GitHub's raw host sometimes rate-limits or times out; a single failed
    // fetch used to reach the game as "failed to load index.pck". Retry, and
    // fall back to the last good copy kept in this colo's cache.
    const cache = caches.default;
    const goodKey = new Request(`https://cache.local/${ref}${path}`);
    let upstream = null;
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        upstream = await fetch(src, { cf: { cacheTtl: 120, cacheEverything: true } });
        if (upstream.ok) break;
      } catch (e) {
        upstream = null;
      }
      await new Promise((r) => setTimeout(r, 300 * (attempt + 1)));
    }
    if (upstream && upstream.ok) {
      const copy = upstream.clone();
      const put = cache.put(goodKey, new Response(copy.body, { headers: { "Cache-Control": "public, max-age=86400" } }));
      if (ctx && ctx.waitUntil) ctx.waitUntil(put);
    } else {
      upstream = await cache.match(goodKey);
      if (!upstream) return new Response("Upstream unavailable, please retry", { status: 503, headers: { "Retry-After": "2" } });
    }

    const headers = new Headers({
      "Content-Type": TYPES[ext],
      "Cache-Control": ext === "html" ? "no-cache" : "public, max-age=120",
      "Cross-Origin-Opener-Policy": "same-origin",
      "Cross-Origin-Embedder-Policy": "require-corp",
    });
    if (isWasm) {
      headers.set("Content-Encoding", "gzip");
      return new Response(upstream.body, { headers, encodeBody: "manual" });
    }
    return new Response(upstream.body, { headers });
  },
};
