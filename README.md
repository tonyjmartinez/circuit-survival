# Circuit Survival (POC)

A neon-night racing × base-building game in Godot 4.3. Race to earn materials,
hop out of the car, and build up your base.

## Core loop (v0.2 "haul it home")
1. Roll out of your scrapyard under the **STREET RUN** gantry: the run starts.
2. Drive the 4-corner city loop. Lumber bundles lie on the road: drive through
   them to toss them into the truck bed. Crash hard and planks spill out.
3. Come back in the driveway and **stop on the UNLOAD pad** to finish. Medal
   bonus planks are added, everything flies onto your stash, and you hop out.
4. Walk up to a fence outline and stand there: it builds (3 planks each, 8 segments).
5. Walk to the truck's driver door (amber ring) to hop back in.

Progress saves automatically (`user://save.json`, IndexedDB on web).

## Controls
| | Keyboard | Touch (landscape) |
|---|---|---|
| Steer / walk | A/D (WASD on foot) | Left thumb stick |
| Gas | W | GAS button |
| Brake / reverse | S | Stick down |
| E-brake (drift) | Space | E-BRAKE button |
| Hop out | E | EXIT button (when slow) |
| Hop in / build | walk into door ring / stand at outline | same |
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
