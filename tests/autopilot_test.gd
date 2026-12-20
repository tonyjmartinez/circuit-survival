extends Node
## Headless smoke test: drives the race with an autopilot, then hops out and
## builds a fence. Run: godot --headless res://tests/autopilot_test.tscn

var main: Node3D
var frames := 0
var phase := "race"
var earned := 0
var exit_code := 1

func _ready() -> void:
	Game.reset_progress()
	main = load("res://main.tscn").instantiate()
	add_child(main)

func _physics_process(_dt: float) -> void:
	frames += 1
	var car: CharacterBody3D = main.car
	match phase:
		"race":
			var target: Vector3
			if main.race_state == "free":
				target = main.GATE_POS + Vector3(0, 0, -3)
			else:
				target = main._cp_pos(main.cp_index)
			var to := target - car.global_position
			var fwd := -car.global_transform.basis.z
			var ang := fwd.signed_angle_to(Vector3(to.x, 0, to.z), Vector3.UP)
			Game.touch_move = Vector2(clampf(-ang * 2.0, -1, 1), 0)
			Game.touch_gas = true
			Game.touch_ebrake = absf(ang) > 1.0 and car.forward_speed > 15
			if Game.wood > 0:
				print("RACE DONE frames=", frames, " time=%.2f" % main.race_time, " wood=", Game.wood)
				earned = Game.wood
				phase = "stop"
		"stop":
			Game.touch_gas = false
			Game.touch_ebrake = false
			Game.touch_move = Vector2(0, -1)
			if absf(car.forward_speed) < 1.0:
				Game.touch_move = Vector2.ZERO
				Game.interact_requested.emit()
				print("exited car: driving=", main.driving)
				phase = "walk"
		"walk":
			# Walk to the midpoint of fence segment 0 (north-west).
			var target := Vector3(-10, 0, -15)
			var p: CharacterBody3D = main.player
			var to := target - p.global_position
			var yaw: float = main.cam.yaw
			var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
			var right := Vector3(cos(yaw), 0, -sin(yaw))
			var d := Vector2(to.dot(right), to.dot(fwd))
			Game.touch_move = d.normalized() if d.length() > 1.0 else Vector2.ZERO
			if d.length() <= 1.0:
				var t: Dictionary = main._nearest_target()
				print("near target: ", t)
				Game.interact_requested.emit()
				print("fences built=", Game.fences_done(), " wood=", Game.wood)
				var ok: bool = Game.fences_done() == 1 and Game.wood == earned - Game.FENCE_COST and Game.fences_built[0]
				print("TEST PASS" if ok else "TEST FAIL")
				exit_code = 0 if ok else 1
				Game.reset_progress()
				get_tree().quit(exit_code)
	if frames > 60 * 120:
		print("TEST FAIL timeout phase=", phase, " state=", main.race_state, " cp=", main.cp_index, " pos=", car.global_position)
		get_tree().quit(1)
