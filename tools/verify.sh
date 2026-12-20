#!/usr/bin/env bash
# One-shot verification: script parse, autopilot gameplay test, web + Android
# export, and a headless-browser smoke of the web build. Prints a summary.
# Usage: GODOT=/path/to/godot4.3 tools/verify.sh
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
  ! grep -E "SCRIPT ERROR|Parse Error|Compile Error|Failed to load script" "$LOG/parse.raw"
}
autopilot() {
  timeout 300 "$GODOT" --headless --fixed-fps 60 res://tests/autopilot_test.tscn 2>&1 | grep -v "$FILTER" | tee "$LOG/autopilot.raw"
  grep -q "TEST PASS" "$LOG/autopilot.raw" && ! grep -q "SCRIPT ERROR" "$LOG/autopilot.raw"
}
web_export() { GODOT="$GODOT" timeout 300 tools/build.sh web && test -s dist/web/index.wasm.gz && test -s dist/web/index.pck; }
android_export() { GODOT="$GODOT" timeout 600 tools/build.sh android && test -s build/android/circuit-survival.apk; }
web_smoke() { timeout 180 node tools/web_smoke.js dist/web build/web_smoke.png; }

step parse parse_check
step autopilot autopilot
step web_export web_export
step android_export android_export
step web_smoke web_smoke

echo "---- verify summary ----"
for i in "${!NAMES[@]}"; do printf '%-15s %s\n' "${NAMES[$i]}" "${RESULTS[$i]}"; done
[[ $FAILED == 0 ]] && echo "ALL PASS" || echo "FAILURES (logs in $LOG/)"
exit $FAILED
