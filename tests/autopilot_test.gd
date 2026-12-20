extends Node
## Headless gameplay test. Drives the full loop with an autopilot:
##   roll out -> street run collecting lumber -> stop on UNLOAD pad (finish)
##   -> auto unload + auto hop-out -> walk to a fence outline (auto build)
##   -> walk into the truck (auto enter) -> crash into a wall with cargo (spill).
## Prints one line per check and TEST PASS / TEST FAIL; exit code 0/1.
## Run: godot --headless --fixed-fps 60 res://tests/autopilot_test.tscn

const TIMEOUT_FRAMES := 60 * 180

var main: Node3D
var frames := 0
var phase := "to_start"
var phase_frames := 0
var max_cargo := 0
var stash_after_unload := 0
var failures: Array = []
var waypoints: Array = []


func _ready() -> void:
	Game.reset_progress()
	main = load("res://main.tscn").instantiate()
	add_child(main)


func check(name: String, ok: bool, detail := "") -> void:
	print(("  ok   " if ok else "  FAIL ") + name + ("" if detail == "" else "  (" + detail + ")"))
	if not ok:
		failures.append(name)


func goto(p: String) -> void:
	phase = p
	phase_frames = 0


func finish() -> void:
	print("TEST PASS" if failures.is_empty() else "TEST FAIL: " + ", ".join(failures))
	Game.reset_progress()
	get_tree().quit(0 if failures.is_empty() else 1)


func drive_to(target: Vector3, max_speed: float, stop := false) -> void:
	var car: CharacterBody3D = main.car
	var to := target - car.global_position
	to.y = 0
	var fwd := -car.global_transform.basis.z
	var ang := fwd.signed_angle_to(to, Vector3.UP)
	var speed: float = car.forward_speed
	var desired := max_speed
	if to.length() < 28.0 and not stop:
		desired = minf(desired, 15.0)
	if absf(ang) > 0.4:
		desired = minf(desired, 10.0)
	if stop:
		desired = minf(desired, maxf(to.length() * 0.8 - 0.5, 0.0))
	var brake := speed > desired + 2.0
	Game.touch_move = Vector2(clampf(-ang * 2.5, -1, 1), -1.0 if brake else 0.0)
	Game.touch_gas = speed < desired - 0.5 and not brake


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


func idle() -> void:
	Game.touch_move = Vector2.ZERO
	Game.touch_gas = false


func _physics_process(_dt: float) -> void:
	frames += 1
	phase_frames += 1
	max_cargo = maxi(max_cargo, Game.cargo)
	match phase:
		"to_start":
			drive_to(Vector3(0, 0, -32), 12.0)
			if main.race_state == "racing":
				check("rolling out of the yard starts the run", true)
				goto("race")
		"race":
			var final: bool = main.cp_index >= main.ROUTE.size()
			drive_to(main.current_target(), 26.0, final)
			if main.race_state == "free":
				check("run finishes by stopping on the UNLOAD pad", true, "time %.2fs" % Game.best_time)
				check("lumber collected on the course", max_cargo >= 10, "peak cargo %d" % max_cargo)
				goto("unload")
		"unload":
			idle()
			if not main.driving and not main.busy:
				check("auto unload moved cargo to stash", Game.cargo == 0 and Game.wood >= 10, "stash %d" % Game.wood)
				check("auto hop-out after unloading", main.player.visible)
				stash_after_unload = Game.wood
				goto("walk_build")
		"walk_build":
			# Walk around the back of the truck (away from the driver door),
			# then to the NW fence outline.
			if waypoints.is_empty():
				waypoints = [main.car.to_global(Vector3(-2.8, 0, 0.6)), main.car.to_global(Vector3(-2.8, 0, 3.8)),
					main.car.to_global(Vector3(2.8, 0, 3.8)), Vector3(-10.5, 0, -14.8)]
			if walk_to(waypoints[0]) < 0.6 and waypoints.size() > 1:
				waypoints.pop_front()
			if Game.fences_done() == 1:
				check("walking to a fence outline builds it", Game.fences_built[0] and Game.wood == stash_after_unload - Game.FENCE_COST,
					"stash %d" % Game.wood)
				waypoints = []
				goto("walk_car")
		"walk_car":
			if waypoints.is_empty():
				waypoints = [main.car.to_global(Vector3(2.8, 0, 3.8)), main.car.to_global(Vector3(-2.8, 0, 3.8)), main.door_point()]
			if walk_to(waypoints[0]) < 0.6 and waypoints.size() > 1:
				waypoints.pop_front()
			if main.driving and not main.busy:
				check("walking into the truck auto-enters", true)
				Game.set_cargo(6)
				goto("crash")
		"crash":
			drive_to(Vector3(0, 0, -70), 30.0)
			var spilled := 0
			for pk in main.pickups:
				if not pk.course:
					spilled += 1
			if Game.cargo < 6 and spilled > 0:
				check("crash spills cargo onto the road", true, "cargo %d, %d on road" % [Game.cargo, spilled])
				idle()
				finish()
				return
			if phase_frames > 60 * 15:
				check("crash spills cargo onto the road", false, "cargo %d" % Game.cargo)
				finish()
				return
	if frames > TIMEOUT_FRAMES:
		check("timeout in phase " + phase, false, "race=%s cp=%d pos=%s" % [main.race_state, main.cp_index, main.car.global_position])
		finish()
