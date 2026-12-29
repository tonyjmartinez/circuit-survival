extends Node
## Renders a few staged screenshots (needs a display, e.g. xvfb-run).
## Run: xvfb-run godot --rendering-driver opengl3 res://tests/screenshots.tscn -- <out_dir>

var main: Node3D
var out_dir := "user://shots"
var frame := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # keep stepping while the menu pauses the game
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	Game.reset_progress()
	Game.planks = 7
	Game.races_run = 1
	Game.built["boost_park"] = true
	Game.built["ramp_small"] = true
	Game.built["bounce_park"] = true
	Game.skip_title = true
	main = load("res://main.tscn").instantiate()
	add_child(main)

func shot(name: String) -> void:
	get_viewport().get_texture().get_image().save_png(out_dir.path_join(name + ".png"))

func place(pos: Vector3, yaw: float) -> void:
	main.car.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	main.cam.yaw = yaw
	main.cam.snap()

func _physics_process(_dt: float) -> void:
	frame += 1
	match frame:
		20:
			place(Vector3(0, 0.05, -11), 0.0)
		60:
			shot("home")
			main.start_race()
		100:
			shot("race_start")
			main.countdown = 0.01
		200:
			shot("racing")
			main.cancel_race("")
			var ci: int = main.world.nearest_index(Vector3(-150, 0, -385))  # approaching a drift sweeper
			var ct: Vector3 = main.world.tangent_at(ci)
			place(main.world.point_at(ci) + Vector3(0, 0.05 + main.world.height_at(ci), 0), atan2(-ct.x, -ct.z))
		215:
			shot("corner")
			var sk: Dictionary = main.world.corners[6]  # on the spiral ramp, second lap
			var si2: int = sk.si - 6
			var stg2: Vector3 = main.world.tangent_at(si2)
			place(main.world.point_at(si2) + Vector3(0, main.world.height_at(si2) + 0.05, 0), atan2(-stg2.x, -stg2.z))
			main.car.velocity = stg2 * 10.0
		219:
			shot("spiral")
			var fr: Vector2i = main.world.flyover_range
			var fi: int = main.world.corners[10].si - 40  # highway
			var ft: Vector3 = main.world.tangent_at(fi)
			place(main.world.point_at(fi) + Vector3(0, main.world.height_at(fi) + 0.05, 0), atan2(-ft.x, -ft.z))
			main.car.velocity = ft * 20.0
		227:
			shot("flyover")
			var si: int = main.world.start_idx + 30
			var stg: Vector3 = main.world.tangent_at(si)
			place(main.world.point_at(si) + Vector3(0, 0.05, 0), atan2(-stg.x, -stg.z))
			main.car.velocity = Vector3.ZERO
			main._blur = 0.0
			main.race_label.text = ""
			main.menu.show_title()
		237:
			shot("title")
			main.menu._close()
			place(Vector3(-18, 0.05, 5), PI / 2)
			main.car.velocity = Vector3(-30, 0, 0)
		251:
			shot("stunt_jump")
			main.car.velocity = Vector3.ZERO
			main.car.global_position = Vector3(-8, 0.05, -6)
			main.exit_car()
		277:
			main.cam.yaw = PI * 0.6
			main.cam.snap()
		295:
			shot("on_foot")
			main.player.global_position = Vector3(-3, 0.1, -6)
			main.cam.yaw = PI
			main.cam.snap()
		325:
			shot("garage")
			Game.reset_progress()
			get_tree().quit()
