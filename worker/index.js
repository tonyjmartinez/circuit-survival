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
  async fetch(request, env) {
    const url = new URL(request.url);
    let path = url.pathname === "/" ? "/index.html" : url.pathname;
    if (!/^\/[\w.\-]+$/.test(path)) return new Response("Not found", { status: 404 });
    const ext = path.split(".").pop();
    if (!TYPES[ext]) return new Response("Not found", { status: 404 });

    const ref = (env && env.GIT_REF) || DEFAULT_REF;
    const isWasm = ext === "wasm";
    const src = `https://raw.githubusercontent.com/${REPO}/${ref}/dist/web${path}${isWasm ? ".gz" : ""}`;
    const upstream = await fetch(src, { cf: { cacheTtl: 120, cacheEverything: true } });
    if (!upstream.ok) return new Response("Not found", { status: upstream.status });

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
