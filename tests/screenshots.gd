extends Node
## Renders a few staged screenshots (needs a display, e.g. xvfb-run).
## Run: xvfb-run godot --rendering-driver opengl3 res://tests/screenshots.tscn -- <out_dir>

var main: Node3D
var out_dir := "user://shots"
var frame := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	Game.reset_progress()
	Game.wood = 16
	Game.fences_built[0] = true
	Game.fences_built[7] = true
	main = load("res://main.tscn").instantiate()
	add_child(main)

func shot(name: String) -> void:
	get_viewport().get_texture().get_image().save_png(out_dir.path_join(name + ".png"))

func _process(_dt: float) -> void:
	frame += 1
	match frame:
		30:
			main._exit_car()
		60:
			main.player.global_position = Vector3(-8, 0.1, -10)
			main.cam.yaw = -PI * 0.75
		90:
			shot("yard_on_foot")
			main._enter_car()
		120:
			main.car.global_position = Vector3(20, 0.1, -28)
			main.car.rotation.y = -PI / 2
			main.cam.yaw = -PI / 2
			main.cam.snap()
			main._start_race()
			Game.set_cargo(7)
		180:
			shot("street_run")
			main.car.global_position = Vector3(84, 0.1, -100)
			main.car.rotation.y = 0.0
			main.cam.yaw = 0.0
			main.cam.snap()
		240:
			shot("street_north")
			Game.reset_progress()
			get_tree().quit()
