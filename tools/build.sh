#!/usr/bin/env bash
# Exports the web build (into dist/web, wasm gzipped for Cloudflare's 25 MiB
# per-file limit) and a debug-signed Android APK (into build/android).
# Usage: GODOT=/path/to/godot4.3 tools/build.sh [web|android|all]
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
what="${1:-all}"

"$GODOT" --headless --editor --quit >/dev/null 2>&1 || true

if [[ "$what" == web || "$what" == all ]]; then
  rm -rf build/web && mkdir -p build/web dist/web
  "$GODOT" --headless --export-release "Web" build/web/index.html
  rm -f dist/web/*
  cp build/web/* dist/web/
  rm dist/web/index.wasm
  gzip -9 -n -c build/web/index.wasm > dist/web/index.wasm.gz
  cp tools/share.png dist/web/share.png   # link-preview image (og:image)
  ls -la dist/web
fi

if [[ "$what" == android || "$what" == all ]]; then
  mkdir -p build/android
  "$GODOT" --headless --export-debug "Android" build/android/circuit-survival.apk
  ls -la build/android
fi
