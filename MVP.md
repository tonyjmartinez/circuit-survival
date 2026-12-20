# Circuit Survival — MVP checklist

**"Worth sharing"** = a stranger can open the link (or install the APK), get
the hook within a minute — *racing is how you survive; what you win builds your
base, and your base makes you a better racer* — and want to play a few loops
on phone or desktop.

Run `GODOT=/path/to/godot4.3 tools/verify.sh` for the automated checks.
Each mechanic gets a step in `tests/autopilot_test.gd` (or a new test there).

## Core loop
- [x] Drive an arcade pickup truck with e-brake slides (keyboard + touch)
- [x] Street run through a city grid: roll out of the yard to start, 4 corners, timed, medals
- [x] Lumber lies on the course; driving through it fills the truck bed (racing line vs. loot)
- [x] Hard crashes spill planks onto the road (can be picked back up)
- [x] Finish = stop on the UNLOAD pad in your yard: planks fly onto the stash, auto hop-out
- [x] Auto get-in by walking to the driver door; exit button / auto at the pad
- [x] Build fence by standing at an outline (planks fly from the stash), saved progress
- [ ] More than one material (e.g. wood + scrap + circuits), different races pay different materials
- [ ] Garage: build after the fence; unlocks car upgrades (speed / grip / boost)
- [ ] Upgrades visibly change race performance (the loop "closes")
- [ ] 2–3 race tracks/events unlocked by base progress
- [ ] Survival pressure: something threatens the base (e.g. night raids / storms damaging fences) so racing is needed to keep up, not just to grow
- [ ] Rival(s) on track (ghost of best lap or simple AI) so races feel like races

## Feel & presentation
- [x] Gritty night city look (sodium lights, wet asphalt, lit windows, scrapyard base)
- [x] Subtle, small HUD text
- [x] Works on web (desktop) and Android landscape
- [ ] Sound: engine, drift, checkpoint, build, music loop
- [ ] Juice: speed lines/particles, camera shake on impacts, checkpoint pop
- [ ] First-time onboarding that explains the loop in ~30s
- [ ] Simple title/pause menu with reset progress (beyond F9)

## Shipping
- [x] Public web build on Cloudflare (`circuit-survival.ajosephmartinez.workers.dev`)
- [x] Debug APK build
- [x] One-command verify script (parse, autopilot loop, web + Android export, web smoke)
- [ ] Release-signed APK with a persistent keystore (needs Tony: keep a key safe)
- [ ] Worker serving `main` after merge (needs Tony: merge, then set `GIT_REF=main`)
- [ ] Real-device pass on a phone + tablet (needs Tony)
