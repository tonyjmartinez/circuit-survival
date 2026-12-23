#!/usr/bin/env bash
# One-shot verification: script parse, autopilot gameplay test, web + Android
# export, a headless-browser smoke of the web build, and staged native
# screenshots in build/shots/. Prints a summary.
# Usage: GODOT=/path/to/godot4.3 tools/verify.sh [quick]
#   quick = parse + autopilot only (~3 min) for fast iteration loops.
set -uo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
LOG=build/verify; mkdir -p "$LOG"
declare -a NAMES RESULTS
FAILED=0
FILTER='mesh_storage\|Parameter "m" is null'

step() { # name, command...
  local name="$1"; shift
  if "$@" >"$LOG/$name.log" 2>&1; then RESULTS+=("PASS"); else RESULTS+=("FAIL"); FAILED=1; fi
  NAMES+=("$name")
}

parse_check() {
  timeout 180 "$GODOT" --headless --editor --quit 2>&1 | grep -v "$FILTER" > "$LOG/parse.raw"
  # The import pass can miss parse errors; actually load the main scene too.
  timeout 120 "$GODOT" --headless --quit-after 30 res://main.tscn 2>&1 | grep -v "$FILTER" >> "$LOG/parse.raw"
  ! grep -E "SCRIPT ERROR|Parse Error|Compile Error|Failed to load script" "$LOG/parse.raw"
}
autopilot() {
  timeout 300 "$GODOT" --headless --fixed-fps 60 res://tests/autopilot_test.tscn 2>&1 | grep -v "$FILTER" | tee "$LOG/autopilot.raw"
  grep -q "TEST PASS" "$LOG/autopilot.raw" && ! grep -q "SCRIPT ERROR" "$LOG/autopilot.raw"
}
web_export() { GODOT="$GODOT" timeout 300 tools/build.sh web && test -s dist/web/index.wasm.gz && test -s dist/web/index.pck; }
android_export() { GODOT="$GODOT" timeout 600 tools/build.sh android && test -s build/android/circuit-survival.apk; }
web_smoke() { timeout 180 node tools/web_smoke.js dist/web build/web_smoke.png; }
screenshots() { # native GL render of staged scenes (catches shader errors); needs xvfb-run
  command -v xvfb-run >/dev/null || { echo "xvfb-run missing, skipped"; return 0; }
  timeout 180 xvfb-run -a -s "-screen 0 1280x720x24" "$GODOT" --rendering-driver opengl3 --resolution 1280x720 \
    res://tests/screenshots.tscn -- "$PWD/build/shots" 2>&1 | tee "$LOG/shots.raw"
  ! grep -qE "SCRIPT ERROR|SHADER ERROR" "$LOG/shots.raw" && test -s build/shots/race_start.png
}

perf() { # draw-call budget on the full built-up track (guards against perf regressions)
  command -v xvfb-run >/dev/null || { echo "xvfb-run missing, skipped"; return 0; }
  timeout 240 xvfb-run -a -s "-screen 0 1280x720x24" "$GODOT" --rendering-driver opengl3 --resolution 1280x720 \
    res://tests/bench.tscn 2>&1 | tee "$LOG/perf.raw" | grep BENCH
  local d; d=$(grep -oE "draws [0-9]+" "$LOG/perf.raw" | awk '{print $2}')
  [[ -n "$d" && "$d" -le 155 ]]  # was 150; +5 for v0.15 zones, billboards, rival headlights
}

step parse parse_check
step autopilot autopilot
if [[ "${1:-}" == "quick" ]]; then
  echo "---- verify summary (quick) ----"
  for i in "${!NAMES[@]}"; do printf '%-15s %s\n' "${NAMES[$i]}" "${RESULTS[$i]}"; done
  [[ $FAILED == 0 ]] && echo "ALL PASS" || echo "FAILURES (logs in $LOG/)"
  exit $FAILED
fi
step perf perf
step web_export web_export
step android_export android_export
step web_smoke web_smoke
step screenshots screenshots

echo "---- verify summary ----"
for i in "${!NAMES[@]}"; do printf '%-15s %s\n' "${NAMES[$i]}" "${RESULTS[$i]}"; done
[[ $FAILED == 0 ]] && echo "ALL PASS" || echo "FAILURES (logs in $LOG/)"
exit $FAILED
