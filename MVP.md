# Circuit Survival — MVP checklist

**"Worth sharing"** = a stranger can open the link (or install the APK), get
the hook within a minute — *race toy cars for planks, build your own stunt
park, launch off what you built* — and want to play a few loops on phone or
desktop.

Run `GODOT=/path/to/godot4.3 tools/verify.sh` for the automated checks.
Each mechanic gets a step in `tests/autopilot_test.gd` (or a new test there).

## Core loop (v0.3 "cute stunts")
- [x] Cute neon-Tokyo night city: glowing track lines, towers with lit windows + neon signs, lanterns, car underglow + headlights
- [x] Driving feel: grip-limited steering, smoothed input, body roll/squash, skid marks + smoke, off-road slowdown
- [x] Drift: controllable (slip capped, keeps most speed, ~2x tighter turns); hold it >0.5 s and release for a drift boost (smoke turns cyan, then pink for a bigger one)
- [x] Races are obvious: big RACE arch, pink beacon + start box, compass arrow, HUD goal
- [x] Rival cars: 3 named AI racers (rubber-banded), 3-2-1 countdown, 2 laps, POS/LAP HUD
- [x] Planks by finishing place (8/5/3/2)
- [x] Building = stunts: stop on a blue plate to build ramps and boost pads (blueprint ghost, flying planks, pop + confetti)
- [x] Ramps launch the car; air time pays bonus planks; boost pads fire
- [x] Track pieces too: 2 boosts + 2 jumps on the race track; only you get a turbo off jumps and boosts (rivals don't)
- [x] Rivals steer around stopped/slow cars (and back out if pinned)
- [x] Jumps have no hidden ceiling: floatier air, stronger launch
- [x] Hop out (E / HOP OUT), walk back into the yellow door ring to hop in
- [x] Progress saves (planks, builds, wins, best time)
- [x] Bounce pad build piece (stunt park): drive across at speed for a ~1 s pop of air
- [ ] More build pieces: loop-de-loop, half pipe, garage with paint jobs
- [x] Garage upgrades bought with planks: ENGINE (top speed + accel), TYRES (grip), NITRO (longer, stronger boosts); 3 levels each, 6/10/15 planks; rivals scale up a little with your car level
- [ ] A second race (reverse direction or a dirt track) unlocked by builds
- [ ] Stunt challenges (land a 2 s jump, chain boost→ramp→ramp) for extra planks

## Feel & presentation
- [x] Subtle, small HUD text; big text only for countdown/place
- [x] Sports-car look: low wedge body, wing, slim headlight strips + full-width tail bar (brighter on brake), faint skirt glow
- [x] Procedural engine hum + tyre screech (player car)
- [x] Sound effects (countdown, GO, boost, turbo, landing, crash, build pop, chime, boing, fanfare, hop in/out) + night-drive music loop, all synthesised (M toggles music)
- [x] Works on web (desktop) and Android landscape
- [x] Performance pass: no real-time shadows or dynamic lights (blob shadows + additive light pools), cars/props merged per material, cached materials, pre-rendered engine loop, windowed track lookups -> draw calls 286 -> ~90, frame time about halved (more on lower tiers)
- [x] Drift circuit: 12 corners with their own radii - fast sweepers, sharp corners, S-bends and a hairpin - true circular arcs, ~960 m lap
- [x] Realistic engine: quiet harmonic hum, louder only under hard acceleration; soft car-to-car nudges with a muffled thud
- [x] Polish: neon chevron signs at every corner, speed streaks, lap splits + FINAL LAP callout, results card, R / auto reset-to-track when stuck or lost
- [x] Graphics overhaul: custom night sky (stars, haloed moon, pink skyline glow), rain-wet streets with neon smears, lit shopfronts + facade shading + flickering windows, blinking rooftop beacons, glossy car paint with faked neon reflections, sparks, drizzle, wider bloom + colour grade
- [x] Detail pass: tyres sit on the road (rest height fixed, wheels poke out, contact-patch shadows), lumpy leafy trees with sway + street trees in planters, paved sidewalks, tarmac aggregate/cracks/patches/tyre tracks/manholes/zebra crossings, building ledges/frames/curtains/AC units/gravel roofs + rooftop clutter
- [x] Drift direction: one-button driving (hold = drive, steer while holding = drift that lasts as long as you hold), drift score with chain multiplier (walls lose it), inside-line APEX BOOST pads on every corner, drift score pays bonus planks, rivals drift the big corners
- [x] v0.28: spiral ramp on the race course - a two-lap square-cornered helix (8 x 90 deg, r 26 m) climbing 14 m onto an elevated highway with gentle r 50-60 sweepers, green direction boards on gantries, pillars and jersey barriers; the highway ramps down and crosses OVER the start straight; 2.3 km lap, gentlest corner set yet (tightest r 26 on the spiral, two r 35 e-brake corners); heights come from per-corner keyframes (CORNER_H, smoothed), `nearest_index` weighs height so overlapping levels never confuse cars, racers or respawn; free-roam garage removed; camera: smoother height follow on ramps, FOV opens with speed; verifiers: race climbs the spiral to the 14 m highway, no corner tighter than r 26, >= 4 sweepers + 2 e-brake corners, highway boards, drift zones on the highway too
- [x] v0.27: landscape only - phone browsers in portrait get a full-screen "turn your phone sideways" card and the game pauses until rotated (APK was already sensor-landscape); dev efficiency: `tools/patch.py` (all-or-nothing exact-match patcher, Python API + block-format CLI; copy it to other projects), Worker deploy via GitHub Actions (`.github/workflows/deploy-worker.yml` + `worker/wrangler.toml`) on pushes touching `worker/**` - needs repo secrets CLOUDFLARE_API_TOKEN (Cloudflare "Edit Cloudflare Workers" template) and CLOUDFLARE_ACCOUNT_ID; verifier: portrait card shows and pauses, clears in landscape
- [x] v0.26: back to the classic controls (stick + DRIVE + small E-BRAKE; S brakes / backs up), drift by turning in hard at speed; new 15-corner, 1.87 km layout: 6 drift sweepers (r 40-55), 4 e-brake hairpins (90-103 deg, r 20-28), kinks; top speed 34 m/s; realistic daytime art direction: blue-grey afternoon sky and haze, neutral sun, concrete/brick/sandstone towers with sky-reflecting windows, plain shop signs, grey asphalt with white edge lines and red/white curbs, no neon/wet sheen/light shafts/motes, steel gantries, concrete garage and flyover; low-res pixel-grid grade pass (HIGH+); worker: upstream retry + last-good cache fallback (deploy pending approval); verifiers: >= 12 corners, >= 5 sweepers + >= 4 hairpins
- [x] v0.25: startup stutter root cause - phones in a browser were detected as desktop web and started on HIGH, then auto-stepped down a level every ~4 s (each step a hitch); now phone web (web_android / web_ios / touchscreen) starts MEDIUM, calibrates in the first 12 s in one step (jumps 2 levels if < 25 fps), and exported builds remember the level that fit (user://quality.cfg); roads 20 -> 24 m, buildings keep 18 m run-off from the road edge (+ extra on the outside of corners), start arch posts moved off the road; verifier: run-off >= 15 m and road >= 24 m
- [x] v0.24: map pass - Spiral Garage moved right across the start straight from home (visible from spawn), 4 storeys / 24 m, glowing crown ring, light beam and big billboard signs; race lap gets verticality: an 8 m elevated flyover deck through corner 4 (height profile `_hprof` in world.gd, `track_height()` used by every car's ramp code), with skirts, pillars, glowing guard rails + colliders; road, gantries, barriers and apex pads follow the height; verifiers: race lap climbs the flyover, drive up the spiral to the roof
- [x] v0.23: less glare / haze (glow threshold up, bloom off, fog -45%, softer wet reflections, light shafts, sun haze, grain, fringe; contrast up); startup stutter fix (every material drawn once behind the title so shaders compile before you drive; debris and skid/trail meshes pre-made); ONE touch pad (hold anywhere = engine, slide = steer, up = drift harder, down = softer / back up), keyboard W + A/D + Space harder + S softer; drift style changes trigger threshold and drift angle; SPIRAL GARAGE: 3-storey helix ramp off the start straight with glowing rails, roof deck and a launch gap; verifiers: harder vs softer slip angle, drive up the spiral to the roof
- [x] v0.22: breakable trees and street lamps (no hard colliders): hitting one hides it, bursts tumbling chunks (leaves + bark / metal + glowing glass), small shake and crunch, costs ~6% speed, +100 drift points mid-drift, regrows after 30 s; verifier: tree breaks and car keeps >80% speed
- [x] v0.21: fast boulevard course - 9 corners (was 14), long straights, sweepers r45-90 m, 1.53 km lap, road 20 m, top speed 28 -> 40 m/s, light gantries over the straights, 2 tough right-handers for the e-brake, drift zones on the 3 biggest sweepers; drift trigger is now physical (asked-for lateral force > 24 m/s^2 for 0.25 s); verifiers: hard turn drifts at 20/28/36 m/s, gentle at top speed grips, <= 10 corners, gantries
- [x] v0.20: reverse is back - pull the left stick down (or S / Down) with the drive button released: brakes, then backs up; verifier: stick down reverses
- [x] v0.19 (Journey-inspired): golden-hour dusk (low sun, warm gold/rose sky with clouds, warm haze, warm skyline ring and grade), glowing golden motes drifting in the air instead of rain, floaty gliding jumps (air gravity 17 -> 12); cozy by default (light scrapes keep the drift combo, only a real smash ends it); opt-in intensity via FLOW (builds while drifting/apexes, up to +15% top speed, golden scarf trail, stronger speed blur, drops on scrapes); verifiers: flow builds, light scrape keeps combo
- [x] v0.18: less sensitive driving (soft steering centre curve, slower steer rate, calmer drift yaw, drift trigger 0.9 lock held 0.4 s), fewer sharp turns (all corners widened except 3 tough ones), e-brake back (Space / touch E-BRAKE) for the 3 orange E-BRAKE corners; graphics: interior-mapped 3D rooms behind lit windows (HIGH/ULTRA), red/white street-circuit barriers with neon tops on every corner, far skyline ring, ACES tonemapping, taller drift-zone gates; verifiers: e-brake kicks a drift, race autopilot e-brakes the tough corners
- [x] v0.17: feel pass - course 1.3x bigger (1.27 km lap, sweepers ~45% wider radius), road 14 -> 16 m, top speed 34 -> 28 m/s, calmer drift rotation, camera follows the direction of travel with look-ahead (steady through drifts), higher/further chase cam; drift zones only on the big sweepers
- [x] v0.16: truly one button (W / Space / touch DRIVE) - no brake or e-brake; grip by default, drift only on near-full-lock held 0.3 s above 15 m/s, straighten to catch it (drift boost, spark colour shows charge); verifiers: gentle / medium / tap grip, held sharp turn drifts, zone pays
- [x] v0.15: skid marks (shared ring-buffer MultiMesh), visible counter-steer, heavier smoke, DRIFT ZONES x2 with neon gates on the sweepers, 43 animated billboards, rival headlight beams, speed blur on boost/flat-out (HIGH/ULTRA); verifiers for zones, skids, billboards
- [x] v0.14: 14-corner course with alternating S-bends (9 left / 5 right, the most a loop allows without crossing), auto-drift only on sharp steering (gentle steering grips), speed-sensitive steering, volumetric lamp light shafts; new verifiers: auto-drift on sharp turn, no drift on gentle turn, course left/right mix
- [x] Graphics leap: sculpted smooth-shell sports car with reflective glass canopy, art-deco tower setbacks + spires, screen-space wet-road neon reflections with puddles (HIGH/ULTRA)
- [x] Two brakes: S trail-brake (slows, keeps the slide) and SPACE e-brake (hold through a turn to charge a 3-level mini-turbo, blue/orange/pink sparks, release to fire); smoother drift (blended grip, smoothed yaw)
- [x] Darker night look: lower ambient, deeper fog, harder vignette; sleek glass towers, neon corner edges and crown lines, glossy windows
- [x] Art direction: comic ink outlines (cars + towers), toon-shaded paint and foliage, neon tail-light drift trails, signature split-tone grade + vignette + grain (HIGH/ULTRA)
- [x] Graphics tiers with 1080p render cap + auto-downgrade, Q to cycle
- [x] First-time onboarding: How to Play panel (touch or keyboard controls + the race/build/upgrade loop), clean opening view
- [ ] Guided first-race tutorial prompts (nice-to-have)
- [x] Title screen + pause menu (Esc / P / II button): play/resume, how to play, music, graphics tier, reset progress (double-confirm)

## Shipping
- [x] Public web build on Cloudflare (`circuit-survival.ajosephmartinez.workers.dev`)
- [x] Debug APK build
- [x] Link previews when shared: page description + og/twitter image (share.png)
- [x] One-command verify script (parse, autopilot loop, perf draw-call budget, web + Android export, web smoke, screenshots); `quick` mode for fast loops
- [ ] Release-signed APK with a persistent keystore (needs Tony: keep a key safe)
- [ ] Worker serving `main` after merge (needs Tony: merge, then set `GIT_REF=main`)
- [ ] Real-device pass on a phone + tablet (needs Tony)


## Handoff (for the next session)
- Branch `claude/clever-tesla-yt2bq3`; the live site serves `dist/web` from it. Version is in `export_presets.cfg` (now 0.28.0 / code 28).
- Verify: `GODOT=<godot 4.3 binary> tools/verify.sh > build/verify_out.txt 2>&1; tail -9 build/verify_out.txt` (about 7 min). `tools/verify.sh quick` runs only parse + autopilot (about 2 min). Logs are in `build/verify/`.
- Autopilot checks live in `tests/autopilot_test.gd` (phases: race, build, drift, brakes, autodrift, garage, ...). Add one per new mechanic.
- Track: `LOOP_CTRL` + `CORNER_RADII` in `scripts/world.gd`; per-corner data is in `world.corners`. Check a new layout's fit/clearance offline before editing.
- Driving: `car.gd` `_inputs()` (one button; auto-drift = asked-for lateral force > DRIFT_LAT_DEMAND for AUTO_DRIFT_HOLD above AUTO_DRIFT_SPEED); physics is in `_physics_process` (drift blend `_db`, smoothed yaw, mini-turbo `mt_charge`).
- Look: towers shader `_tower_material()`, wet reflections `_wet_material()`, colour grade `main.gd _build_grade()`, car body `car.gd _loft()`.
- Open for 1.0 (needs Tony): release keystore, merge to main + set GIT_REF=main, real-device test.
