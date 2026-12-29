extends Node
## Headless gameplay test for v0.3. An autopilot plays the loop:
##   drive into the RACE start box -> countdown -> 2 laps vs 3 AI rivals
##   -> planks by place -> a rival steers around the parked player car
##   -> stop on build plates (boost pad + ramp get built)
##   -> full-throttle run over the boost and off the ramp (boost + air time)
##   -> build a bounce pad and drive across it (boing)
##   -> hop out, walk away, walk back into the driver door (auto hop-in).
## Prints one line per check and TEST PASS / TEST FAIL; exit code 0/1.
## Run: godot --headless --fixed-fps 60 res://tests/autopilot_test.tscn

const TIMEOUT_FRAMES := 60 * 450

var main: Node3D
var frames := 0
var phase := "to_start"
var phase_frames := 0
var failures: Array = []
var waypoints: Array = []
var max_air := 0.0
var rivals_moved := 0.0
var planks_before := 0


func _ready() -> void:
	Game.reset_progress()
	Game.skip_title = true
	main = load("res://main.tscn").instantiate()
	add_child(main)
	if not ("car" in main):
		check("main scene loads", false, "main.gd failed to load")
		finish()
		return
	main.car.landed.connect(func(t: float) -> void: max_air = maxf(max_air, t))


func check(name: String, ok: bool, detail := "") -> void:
	print(("  ok   " if ok else "  FAIL ") + name + ("" if detail == "" else "  (" + detail + ")"))
	if not ok:
		failures.append(name)


func goto(p: String) -> void:
	phase = p
	phase_frames = 0
	waypoints = []


func finish() -> void:
	print("TEST PASS" if failures.is_empty() else "TEST FAIL: " + ", ".join(failures))
	Game.reset_progress()
	get_tree().quit(0 if failures.is_empty() else 1)


func drive_to(target: Vector3, max_speed: float, stop := false) -> float:
	var car: CharacterBody3D = main.car
	var to := target - car.global_position
	to.y = 0
	var fwd := -car.global_transform.basis.z
	var ang := fwd.signed_angle_to(to, Vector3.UP)
	var speed: float = car.forward_speed
	var desired := max_speed
	if absf(ang) > 0.5:
		desired = minf(desired, 9.0)
	if stop:
		desired = minf(desired, maxf(to.length() * 0.9 - 0.4, 0.0))
	var brake := speed > desired + 1.5
	Game.touch_move = Vector2(clampf(-ang * 2.5, -1, 1), -1.0 if brake else 0.0)
	Game.touch_gas = speed < desired - 0.3 and not brake
	# Like a player: tap the e-brake into the marked tough corners.
	Game.touch_ebrake = false
	if main.race_state == "racing" and speed > 12.0:
		for k in main.world.corners:
			if k.tough and Vector2(car.global_position.x, car.global_position.z).distance_to(k.apex) < 16.0:
				Game.touch_ebrake = true
	return to.length()


func follow_waypoints(max_speed: float, stop_last := true) -> bool:
	var last := waypoints.size() == 1
	var d := drive_to(waypoints[0], max_speed, stop_last and last)
	if d < (2.0 if last else 6.0):
		if last:
			return true
		waypoints.pop_front()
	return false


func walk_to(target: Vector3) -> float:
	var p: CharacterBody3D = main.player
	var to := target - p.global_position
	var yaw: float = main.cam.yaw
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var d := Vector2(to.dot(right), to.dot(fwd))
	Game.touch_move = d.normalized() if d.length() > 0.4 else Vector2.ZERO
	Game.touch_gas = false
	return d.length()


var _gentle_drift := false
var _smash_target: Dictionary = {}
var _smash_v0 := 0.0
var _slip_acc := 0.0
var _race_max_y := 0.0
var _hard_slip := 0.0
var _spiral_top := 0.0


func idle() -> void:
	Game.touch_move = Vector2.ZERO
	Game.touch_gas = false
	Game.touch_brake = false
	Game.touch_ebrake = false
	Game.touch_drift = 0.0


func place_car(pos: Vector3, yaw: float) -> void:
	main.car.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	main.car.velocity = Vector3.ZERO
	main.cam.yaw = yaw
	main.cam.snap()


func _physics_process(_dt: float) -> void:
	frames += 1
	phase_frames += 1
	var w = main.world
	if main.race_state == "racing":
		_race_max_y = maxf(_race_max_y, main.car.global_position.y)
	match phase:
		"to_start":
			if waypoints.is_empty():
				waypoints = [Vector3(0, 0, -30), Vector3(-12, 0, -35.5), Vector3(-42, 0, -35.5)]
			follow_waypoints(12.0, false)
			if main.race_state == "countdown":
				check("driving into the RACE box starts a countdown", true)
				goto("countdown")
		"countdown":
			idle()
			if main.race_state == "racing":
				check("countdown hands over to the race", main.racers.size() == 4, "%d racers" % main.racers.size())
				goto("race")
		"race":
			var rc: Dictionary = main.racers[0]
			var speed: float = absf(main.car.forward_speed)
			var look := int((8.0 + speed * 0.45) / 2.0)
			var turn: float = w.tangent_at(rc.idx + 4).angle_to(w.tangent_at(rc.idx + 26))
			var target_speed := lerpf(33.0, 15.0, clampf(turn / 1.1, 0.0, 1.0))
			drive_to(w.point_at(rc.idx + look), target_speed)
			if phase_frames == 60 * 10:
				var moved := 0.0
				for r in main.rivals:
					moved += r.global_position.distance_to(Vector3(-8, 0, -40))
				rivals_moved = moved / main.rivals.size()
				check("rival cars race too", rivals_moved > 80.0, "avg %.0f m from grid after 10 s" % rivals_moved)
			if main.race_state == "free":
				var others := []
				for k in range(1, main.racers.size()):
					var o: Dictionary = main.racers[k]
					others.append("%.1fs" % o.time if o.done else "%d%%" % int(100.0 * o.prog / (main.LAPS * w.loop.size())))
				check("race lap drives up the spiral ramp onto the highway", _race_max_y > w.FLYOVER_H - 0.8 and w.flyover_pillars >= 6,
					"peak %.1f m, %d pillars" % [_race_max_y, w.flyover_pillars])
				check("race finishes after %d laps" % main.LAPS, Game.races_run == 1,
					"place %d, %.1fs; rivals %s" % [main.last_place, Game.best_time, ", ".join(others)])
				var dbonus: int = mini(main.drift_total / 2500, 6)
				check("planks awarded by place + drift bonus", Game.planks == main.REWARDS[main.last_place - 1] + dbonus,
					"%d planks, drift score %d (+%d)" % [Game.planks, main.drift_total, dbonus])
				check("racing line drifts score points", main.drift_total > 0, "%d pts" % main.drift_total)
				check("drifting builds FLOW (faster car)", main.flow_peak > 0.15, "peak flow %.2f" % main.flow_peak)
				check("drifting lays skid marks", main.car.skids_laid > 20, "%d segments" % main.car.skids_laid)
				check("wide run-off: buildings stand well back from the road", main.world.building_gap >= 15.0 and main.world.ROAD_WIDTH >= 24.0,
					"road %.0f m, nearest building %.1f m past the edge" % [main.world.ROAD_WIDTH, main.world.building_gap])
				var vp: Viewport = main.get_viewport()
				var ws := DisplayServer.window_get_size()
				DisplayServer.window_set_size(Vector2i(720, 1280))
				vp.size = Vector2i(720, 1280)
				main._check_orientation()
				var shown: bool = main.rotate_hint.visible and get_tree().paused
				vp.size = Vector2i(1280, 720)
				DisplayServer.window_set_size(ws)
				main._check_orientation()
				check("portrait shows the rotate-to-landscape card (and pauses)", shown and not main.rotate_hint.visible and not get_tree().paused,
					"portrait card %s, landscape clear %s" % [shown, not main.rotate_hint.visible])
				check("highway gantries carry green direction boards", main.world.highway_signs >= 4, "%d boards" % main.world.highway_signs)
				check("light gantries span the straights", main.world.gantries >= 6, "%d" % main.world.gantries)
				check("animated billboards on the towers", main.world.billboards.size() >= 8, "%d" % main.world.billboards.size())
				goto("avoid")
		"avoid":
			# A rival comes up behind the stopped player car and must steer around it.
			idle()
			var r: CharacterBody3D = main.rivals[0]
			var s0: int = w.start_idx
			if phase_frames == 240:  # rivals are parked by now
				place_car(w.point_at(s0 + 12) + Vector3(0, 0.05, 0), atan2(-w.tangent_at(s0 + 12).x, -w.tangent_at(s0 + 12).z))
				var t: Vector3 = w.tangent_at(s0)
				r.global_transform = Transform3D(Basis(Vector3.UP, atan2(-t.x, -t.z)), w.point_at(s0) + Vector3(0, 0.05, 0))
				r.ai_idx = -1
				r.frozen = false
			elif phase_frames > 240:
				var past: float = (r.global_position - w.point_at(s0 + 12)).dot(w.tangent_at(s0 + 12))
				if past > 8.0:
					check("rivals steer around a stopped player", true, "passed in %.1fs" % ((phase_frames - 240) / 60.0))
					main._park_rivals()
					goto("build")
				elif phase_frames > 240 + 60 * 10:
					check("rivals steer around a stopped player", false, "rival stuck %.1f m behind" % -past)
					main._park_rivals()
					goto("build")
		"build":
			if waypoints.is_empty():
				Game.add_planks(20)
				planks_before = Game.planks
				place_car(Vector3(0, 0.05, 5), PI / 2)  # home, facing the stunt park (west)
				waypoints = [main.spot("boost_park").plate]
			if follow_waypoints(14.0) and main.spot("boost_park").built:
				waypoints = [main.spot("ramp_small").plate]
			if main.spot("ramp_small").built and Game.ramps.size() == 1:
				var cost: int = main.spot("boost_park").cost + main.spot("ramp_small").cost
				check("stopping on blue plates builds a boost pad and a ramp", Game.boosts.size() == 1 and Game.planks == planks_before - cost,
					"planks %d -> %d" % [planks_before, Game.planks])
				goto("jump")
		"jump":
			if phase_frames == 40:
				place_car(Vector3(8, 0.05, 5), PI / 2)
			if phase_frames > 40:
				drive_to(Vector3(-140, 0, 5), 60.0)
			if max_air > 0.7 and main.car.is_on_floor():
				check("boost pad fires", main.boosts_hit >= 1, "%d boosts" % main.boosts_hit)
				check("launching off your ramp gives you a turbo", main.turbos >= 1, "%d turbos" % main.turbos)
				check("ramp launches the car (air time pays planks)", main.air_awarded > 0, "air %.2fs, +%d" % [max_air, main.air_awarded])
				goto("bounce")
			elif phase_frames > 60 * 12:
				check("ramp launches the car", false, "max air %.2f boosts %d pos %s" % [max_air, main.boosts_hit, main.car.global_position])
				finish()
				return
		"bounce":
			var b: Dictionary = main.spot("bounce_park")
			if phase_frames == 1:
				place_car(b.plate + Vector3(12, 0.05, 0), PI / 2)
			elif not b.built:
				drive_to(b.plate, 12.0, true)
			elif phase_frames > 1 and main.bounces == 0:
				if waypoints.is_empty():
					waypoints = ["run"]
					max_air = 0.0
					place_car(b.plate + Vector3(20, 0.05, 0), PI / 2)
				drive_to(b.plate + Vector3(-40, 0, 0), 25.0)
			elif max_air > 0.8 and main.car.is_on_floor():
				check("built bounce pad launches the car", main.bounces >= 1 and Game.bouncers.size() == 1,
					"%d bounces, air %.2fs" % [main.bounces, max_air])
				goto("drift")
			else:
				drive_to(b.plate + Vector3(-40, 0, 0), 25.0)
			if phase_frames > 60 * 15:
				check("built bounce pad launches the car", false, "built %s bounces %d air %.2f" % [b.built, main.bounces, max_air])
				finish()
				return
		"drift":
			# Committed full-lock drift through a turn: must not spin out, keeps
			# speed, boost when you straighten out.
			var s0: int = w.drift_zones[0][0] + 3  # entry of the first DRIFT ZONE
			if phase_frames == 1:
				main.zone_points = 0.0
				var t: Vector3 = w.tangent_at(s0)
				place_car(w.point_at(s0) + Vector3(0, 0.05 + w.height_at(s0), 0), atan2(-t.x, -t.z))
				main.car.velocity = t * 28.0
			elif phase_frames < 80:
				Game.touch_gas = true
				Game.touch_move = Vector2(1.0, 0)
			elif phase_frames == 80:
				var hv: Vector3 = main.car.velocity
				hv.y = 0.0
				var slip: float = rad_to_deg(hv.angle_to(-main.car.global_transform.basis.z))
				check("drift is controllable (no spin-out, keeps speed)", main.car.drifting and slip < 35.0 and hv.length() > 18.0,
					"drifting %s, slip %.0f deg, speed %.1f m/s" % [main.car.drifting, slip, hv.length()])
				check("drift zones on the sweepers pay double", w.drift_zones.size() >= 3 and main.zone_points > 0.0,
					"%d zones, %d zone pts" % [w.drift_zones.size(), int(main.zone_points)])
				check("drift charge shows boost sparks", main.car.mt_level() >= 1, "level %d" % main.car.mt_level())
				# Cozy: a light scrape costs a little flow but keeps the drift combo.
				var f0: float = main.flow
				main._on_crash(5.0)
				check("light scrape keeps the drift combo (cozy)", main._drift_live and main.flow < f0 + 0.001,
					"combo %s, flow %.2f -> %.2f" % [main._drift_live, f0, main.flow])
				Game.touch_move = Vector2.ZERO  # straighten: catch the slide, keep driving
			elif phase_frames == 100:
				check("straightening out of a drift gives a drift boost", main.drift_boosts >= 1 and not main.car.drifting,
					"%d drift boosts, drifting %s" % [main.drift_boosts, main.car.drifting])
				idle()
				goto("smash")
		"smash":
			# Drive straight into a street tree: it breaks away and the car keeps
			# most of its speed.
			if phase_frames == 1:
				idle()
				_smash_target = {}
				for b in w.breakables:
					if b.kind == "tree" and not b.broken and w.road_distance(b.pos) < w.ROAD_WIDTH * 0.5 + 6.0:
						_smash_target = b
						break
				var tp: Vector3 = _smash_target.pos
				var d0: Vector3 = (tp - w.point_at(w.nearest_index(tp))).normalized()
				var start: Vector3 = tp - d0 * 14.0
				place_car(start + Vector3(0, 0.05, 0), atan2(-d0.x, -d0.z))
				main.car.velocity = d0 * 20.0
				_smash_v0 = 0.0
			elif phase_frames < 60:
				Game.touch_gas = true
				var tp2: Vector3 = _smash_target.pos
				if _smash_v0 == 0.0 and Vector2(tp2.x - main.car.global_position.x, tp2.z - main.car.global_position.z).length() < 4.0:
					_smash_v0 = Vector3(main.car.velocity.x, 0, main.car.velocity.z).length()
			elif phase_frames == 60:
				var v1: float = Vector3(main.car.velocity.x, 0, main.car.velocity.z).length()
				check("hitting a tree breaks it away", _smash_target.broken and main.smashes >= 1, "smashes %d" % main.smashes)
				check("smashing barely slows the car", _smash_v0 > 0.0 and v1 > _smash_v0 * 0.8,
					"%.1f -> %.1f m/s" % [_smash_v0, v1])
				idle()
				goto("autodrift")
		"spiral":
			# Drive up the spiral garage: the helix ramp climbs three storeys.
			var c2: Vector2 = w.SPIRAL_C
			if phase_frames == 1:
				idle()
				place_car(Vector3(c2.x + w.SPIRAL_R_MID, 0.05, c2.y + 30.0), 0.0)  # facing -z, toward the entry
				_spiral_top = 0.0
			else:
				var cp: Vector3 = main.car.global_position
				var u: float = w.spiral_u(cp)
				var r: float = Vector2(cp.x - c2.x, cp.z - c2.y).length()
				var tang := Vector3(-sin(u), 0, -cos(u))
				var outward := Vector3(cos(u), 0, -sin(u))
				var want: Vector3 = tang + outward * (w.SPIRAL_R_MID - r) * 0.3
				if cp.z > c2.y + 1.0 and cp.y < 1.0:
					want = Vector3(0, 0, -1) + Vector3(c2.x + w.SPIRAL_R_MID - cp.x, 0, 0) * 0.3  # approach lane
				var right: Vector3 = main.car.global_transform.basis.x
				Game.touch_move = Vector2(clampf(want.normalized().dot(right) * 3.0, -1.0, 1.0), 0)
				var spd: float = Vector3(main.car.velocity.x, 0, main.car.velocity.z).length()
				Game.touch_gas = spd < 12.0
				_spiral_top = maxf(_spiral_top, cp.y)
				if _spiral_top > w.SPIRAL_TOP - 0.5 or phase_frames > 60 * 50:
					check("drive up the spiral garage to the roof", _spiral_top > w.SPIRAL_TOP - 0.5,
						"reached %.1f m of %.0f" % [_spiral_top, w.SPIRAL_TOP])
					idle()
					goto("autodrift")
		"autodrift":
			# One button, no brakes: gentle and medium turns and quick full-lock
			# taps must grip; only a held sharp turn at speed drifts.
			var s2: int = w.start_idx + 40
			var t3: Vector3 = w.tangent_at(s2)
			var seg := [[0.3, "gentle", 24.0], [0.6, "medium", 24.0], [1.0, "tap", 24.0], [1.0, "sharp", 24.0], [0.4, "ebrake", 24.0],
				[0.3, "gentle at top speed", 38.0], [0.85, "hard turn at 20 m/s", 20.0], [0.85, "hard turn at 28 m/s", 28.0], [0.85, "hard turn at 36 m/s", 36.0]]
			var nseg := seg.size()
			var k: int = mini(phase_frames / 40, nseg - 1)
			var lf: int = phase_frames % 40
			var rev0 := nseg * 40
			if phase_frames >= rev0 and phase_frames < rev0 + 90:
				# Reverse: stick pulled down (no drive button) backs the car up.
				if phase_frames == rev0:
					idle()
					main.car.velocity = Vector3.ZERO
				Game.touch_move = Vector2(0, -1.0)
				if phase_frames == rev0 + 89:
					check("pulling the stick down reverses", main.car.forward_speed < -2.0,
						"%.1f m/s" % main.car.forward_speed)
			elif phase_frames >= rev0 + 90:
				idle()
				place_car(Vector3(0, 0.05, -3), 0.0)  # back to the open yard
				goto("garage")
			elif lf == 1:
				idle()
				place_car(w.point_at(s2) + Vector3(0, 0.05, 0), atan2(-t3.x, -t3.z))
				main.car.velocity = t3 * float(seg[k][2])
				main.car.drifting = false
				main.car.boost_time = 0.0
				_gentle_drift = false
			elif lf < 36:
				Game.touch_gas = true
				var on: bool = seg[k][1] != "tap" or lf < 13  # a tap is ~0.2 s at full lock
				Game.touch_move = Vector2(seg[k][0] if on else 0.0, 0)
				Game.touch_ebrake = seg[k][1] == "ebrake" and lf < 20
				Game.touch_drift = 1.0 if seg[k][1] == "drift harder" else (-1.0 if seg[k][1] == "drift softer" else 0.0)
				if main.car.drifting:
					_gentle_drift = true
				if lf > 20:
					var fw: Vector3 = -main.car.global_transform.basis.z
					var hv: Vector3 = Vector3(main.car.velocity.x, 0, main.car.velocity.z)
					_slip_acc += rad_to_deg(absf(fw.signed_angle_to(hv, Vector3.UP))) if hv.length() > 3.0 else 0.0
			elif lf == 36:
				var name: String = seg[k][1]
				Game.touch_drift = 0.0
				var slip_avg: float = _slip_acc / 15.0
				_slip_acc = 0.0
				if name == "drift harder":
					_hard_slip = slip_avg
					check("drift harder (pad up / Space) drifts", _gentle_drift, "drifted: %s, slip %.0f deg" % [_gentle_drift, slip_avg])
				elif name == "drift softer":
					check("drift softer (pad down / S) holds a shallower angle", _gentle_drift and slip_avg < _hard_slip - 3.0,
						"drifted: %s, slip %.0f vs hard %.0f deg" % [_gentle_drift, slip_avg, _hard_slip])
				elif name == "sharp":
					check("held sharp turn at speed drifts", _gentle_drift, "drifted: %s" % _gentle_drift)
				elif name.begins_with("hard turn"):
					check("drift triggers consistently: %s" % name, _gentle_drift, "drifted: %s" % _gentle_drift)
				elif name == "ebrake":
					check("e-brake kicks a drift on a moderate turn", _gentle_drift and main.car.forward_speed > 8.0,
						"drifted: %s, %.1f m/s" % [_gentle_drift, main.car.forward_speed])
				else:
					check("%s steering grips (no auto drift)" % name, not _gentle_drift, "drifted: %s" % _gentle_drift)
		"garage":
			# Drive onto the ENGINE plate: buys one level and the car gets faster.
			var before: float = main.car.top_speed
			if phase_frames == 1:
				Game.add_planks(Game.UPGRADE_COSTS[0])
				planks_before = Game.planks
				waypoints = [Vector3(-9, 0, -3), main.GARAGE_INFO.engine[2]]
			if Game.upgrades.engine == 0:
				follow_waypoints(8.0)
			else:
				idle()
				check("garage plate upgrades the car", Game.planks == planks_before - Game.UPGRADE_COSTS[0]
					and main.car.top_speed > main.car.MAX_SPEED and main.car.accel > main.car.ACCEL,
					"engine lvl 1, top speed %.1f -> %.1f" % [main.car.MAX_SPEED, main.car.top_speed])
				goto("stop")
			if phase_frames > 60 * 15:
				check("garage plate upgrades the car", false, "pos %s" % main.car.global_position)
				goto("stop")
		"stop":
			Game.touch_gas = false
			Game.touch_move = Vector2(0, -1)
			if absf(main.car.forward_speed) < 1.0:
				idle()
				main._handle_interact()
				check("hop out when stopped", not main.driving and main.player.visible)
				goto("walk")
		"walk":
			if waypoints.is_empty():
				waypoints = [main.car.to_global(Vector3(-5.5, 0, -0.3)), main.door_point()]
			if walk_to(waypoints[0]) < 0.6 and waypoints.size() > 1:
				waypoints.pop_front()
			if main.driving and not main.busy:
				check("walking into the driver door hops back in", true)
				var peak := 0.0
				for k in range(0, Sfx._music_buf.size(), 7):
					peak = maxf(peak, absf(Sfx._music_buf[k]))
				check("sound: effects built, music loop rendered, gameplay plays sounds",
					Sfx.streams.size() >= 12 and Sfx.music.stream != null and peak > 0.2 and peak < 1.0 and Sfx.played > 10,
					"%d sfx, music peak %.2f, %d played" % [Sfx.streams.size(), peak, Sfx.played])
				var lefts := 0
				var rights := 0
				for k in main.world.corners:
					if k.deg < 30.0:
						continue
					if k.sign > 0.0:
						rights += 1
					else:
						lefts += 1
				var sweep := 0
				var hair := 0
				for kk in main.world.corners:
					if kk.r >= 40.0 and kk.deg >= 60.0:
						sweep += 1
					if kk.tough and kk.deg >= 85.0 and kk.r <= 40.0:
						hair += 1
				var rmin := 999.0
				for kk in main.world.corners:
					if kk.deg >= 30.0:
						rmin = minf(rmin, kk.r)
				check("gentler turns: drift sweepers, no corner tighter than r 26 m", sweep >= 4 and hair >= 2 and rmin >= 26.0,
					"%d sweepers, %d e-brake corners, tightest r %.0f m" % [sweep, hair, rmin])
				check("many corners, both directions", mini(lefts, rights) >= 3 and main.world.corners.size() >= 12,
					"%d left, %d right" % [lefts, rights])
				check("E-BRAKE boards mark the tough corners", main.world.corner_signs == main.world.TOUGH_CORNERS.size(), "%d signs" % main.world.corner_signs)
				check("lap split shown during the race", main.lap_splits.size() >= 1, str(main.lap_splits))
				var wb: float = main.car._all_wheels[0].global_position.y - main.car.WHEEL_R
				check("apex pads on the corners", main.world.apexes.size() >= 8, "%d pads, %d hit" % [main.world.apexes.size(), main.apex_hits])
				check("tyres sit on the road (no floating)", main.car.is_on_floor() and absf(wb) < 0.06, "wheel bottom %.3f" % wb)
				check("trees planted (park + street)", main.world.trees > 70, "%d trees" % main.world.trees)
				main.menu.open_pause()
				var paused_ok: bool = get_tree().paused and main.menu.is_open
				main.menu._close()
				check("pause menu pauses and resumes the game", paused_ok and not get_tree().paused)
				main.respawn_car()
				var ri: int = main.world.nearest_index(main.car.global_position)
				var on_road: bool = main.car.global_position.distance_to(main.world.point_at(ri)) < 1.5
				var facing: float = (-main.car.global_transform.basis.z).dot(main.world.tangent_at(ri))
				check("R puts the car back on the track facing the race direction", on_road and facing > 0.95, "facing %.2f" % facing)
				idle()
				finish()
				return
	if frames > TIMEOUT_FRAMES:
		check("timeout in phase " + phase, false, "race=%s pos=%s" % [main.race_state, main.car.global_position])
		finish()
