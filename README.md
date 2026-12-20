# Circuit Survival (POC)

A neon-night racing × base-building game in Godot 4.3. Race to earn materials,
hop out of the car, and build up your base.

## Core loop (v0.1)
1. Spawn in your base with a car. Drive north through the **RACE** gate.
2. Hit the 7 checkpoint rings and come back through the gate.
3. Earn **wood** (Gold < 16s = 6, Silver < 21s = 5, Bronze = 4).
4. Hop out, walk up to a ghost fence segment and **build** it (2 wood each, 8 segments).
5. Complete the fence → base secured (garages are the next step).

Progress saves automatically (`user://save.json`, IndexedDB on web).

## Controls
| | Keyboard | Touch (landscape) |
|---|---|---|
| Steer / walk | A/D (WASD on foot) | Left thumb stick |
| Gas | W | GAS button |
| Brake / reverse | S | Stick down |
| E-brake (drift) | Space | E-BRAKE button |
| Exit / enter / build | E | Context button |
| Reset progress | F9 | – |

## Building
Requires Godot 4.3 + export templates (and the Android SDK for the APK):
```
GODOT=/path/to/godot tools/build.sh all   # web -> dist/web, apk -> build/android
```
Full verification (parse, autopilot loop, web + Android export, browser smoke):
```
GODOT=/path/to/godot tools/verify.sh
```
Autopilot gameplay test alone (drives the race, builds a fence):
```
godot --headless --fixed-fps 60 res://tests/autopilot_test.tscn
```

## Web hosting
`worker/index.js` is a Cloudflare Worker that serves `dist/web` straight from
this GitHub repo. `index.wasm` (35 MB) is stored gzipped to stay under
Cloudflare's 25 MiB per-file limit and sent with `Content-Encoding: gzip`.
Pushing a new `dist/web` updates the live site within ~2 minutes.
