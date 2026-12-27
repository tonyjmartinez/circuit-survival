# Circuit Survival

A cute toy-car racing × stunt-park building game in Godot 4.3, set in a neon Tokyo-style city at night. Race for
planks, build ramps and boost pads, then launch off what you built.

## Core loop (v0.3 "cute stunts")
1. Drive out of your yard to the big **RACE** arch (pink beacon, the arrow at
   the top points there) and roll into the start box.
2. 3-2-1-GO: two laps against Rosie, Skye and Minty. Planks by place: 8/5/3/2.
3. Head west of home to the **STUNT PARK**. Blue blueprints show what you can
   build; stop on the blue plate in front of one to build it (cost shown above).
4. Hit boost pads, the bounce pad and ramps: air time over 0.7 s pays bonus planks. Four pieces
   go on the race track itself (2 boosts, 2 jumps); only you get a turbo off them.
5. Upgrade the car at the **GARAGE**: stop on the ENGINE, TYRES or NITRO plate in front of
   your house (6/10/15 planks per level, 3 levels each; drive off and back for the next level).
6. E / HOP OUT to walk around; walk into the yellow ring by the driver door to hop in.

Progress saves automatically (`user://save_v3.json`, IndexedDB on web).

## Controls
One button: hold W (or hold your thumb anywhere on the touch pad) to drive, steer with A/D (slide the thumb sideways). Turn hard at speed to drift; Space (pad up) drifts harder and sharper, S (pad down) drifts softer and shallower, or backs up when slow. Drive up the Spiral Garage (the glowing tower right across the start straight from home). The race lap climbs an elevated flyover through corner 4.
R resets the car onto the track (also automatic mid-race if you're stuck or far off-road).
| | Keyboard | Touch (landscape) |
|---|---|---|
| Steer / walk | A/D (WASD on foot) | Slide the pad sideways (stick on foot) |
| Drive | hold W | Hold the pad anywhere |
| Drift harder / sharper | Space | Push the pad up |
| Drift softer / back up | S | Pull the pad down |

## Building
Requires Godot 4.3 + export templates (and the Android SDK for the APK):
```
GODOT=/path/to/godot tools/build.sh all   # web -> dist/web, apk -> build/android
```
Full verification (parse, autopilot loop, web + Android export, browser smoke):
```
GODOT=/path/to/godot tools/verify.sh         # everything incl. perf budget
GODOT=/path/to/godot tools/verify.sh quick   # parse + autopilot only, for fast loops
```
Performance bench (full track, AI drives; prints ms/frame + draw calls):
```
xvfb-run godot --rendering-driver opengl3 res://tests/bench.tscn -- q=2   # q=0..3 tier
```
Graphics tiers (Q in game cycles them): ULTRA (desktop: MSAA 2x), HIGH (web),
MEDIUM (mobile, 0.78 render scale), LOW (0.6 scale, no glow). 3D is capped at
~1080p worth of pixels and drops a tier automatically if fps stays under 50.
Autopilot gameplay test alone (races the rivals, builds, jumps, hops out/in):
```
godot --headless --fixed-fps 60 res://tests/autopilot_test.tscn
```

## Web hosting
`worker/index.js` is a Cloudflare Worker that serves `dist/web` straight from
this GitHub repo. `index.wasm` (35 MB) is stored gzipped to stay under
Cloudflare's 25 MiB per-file limit and sent with `Content-Encoding: gzip`.
Pushing a new `dist/web` updates the live site within ~2 minutes.
