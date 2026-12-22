extends Node
## Render benchmark: the player car is driven around the circuit by the AI
## with all 3 rivals racing, everything built, camera following. Prints
## average/p95 frame time plus draw calls/objects/primitives.
## Run (needs a display): xvfb-run godot --rendering-driver opengl3 res://tests/bench.tscn

const WARMUP := 90
const FRAMES := 300

var main: Node3D
var frame := 0
var times: Array = []
var draws := 0.0
var objects := 0.0
var prims := 0.0
var _last := 0


func _ready() -> void:
	Quality.auto = false
	Quality.set_level(3)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("q="):
			Quality.set_level(int(a.substr(2)))
	Game.reset_progress()
	for id in ["boost_park", "ramp_small", "ramp_big", "bounce_park", "boost_track", "jump_track", "jump_track2", "boost_track2"]:
		Game.built[id] = true
	Game.skip_title = true
	main = load("res://main.tscn").instantiate()
	add_child(main)


func _process(_dt: float) -> void:
	frame += 1
	var now := Time.get_ticks_usec()
	if frame == 10:
		main.start_race()
		main.countdown = 0.01
	if frame == 11:
		_ablate(OS.get_cmdline_user_args())
	if frame == 12:
		main.car.is_player = false  # let the AI drive us so the camera tours the track
		main.car.ai_skill = 0.95
	if frame > WARMUP and frame <= WARMUP + FRAMES:
		times.append((now - _last) / 1000.0)
		draws += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		objects += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
		prims += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	_last = now
	if frame == WARMUP + FRAMES + 1:
		times.sort()
		var avg := 0.0
		for t in times:
			avg += t
		avg /= times.size()
		print("BENCH avg %.2f ms (%.0f fps)  p95 %.2f ms  draws %.0f  objects %.0f  prims %.0fk" % [
			avg, 1000.0 / avg, times[int(times.size() * 0.95)], draws / FRAMES, objects / FRAMES, prims / FRAMES / 1000.0])
		Game.reset_progress()
		get_tree().quit()


## Debug toggles for measuring: -- noshadow nolights noglow nomsaa scale=0.5
func _ablate(args: Array) -> void:
	for a in args:
		if a == "nograde" and main._grade:
			main._grade.visible = false
		if a == "noshadow" or a == "nolights":
			for n in main.find_children("*", "Light3D", true, false):
				if n is DirectionalLight3D:
					n.shadow_enabled = false
				elif a == "nolights":
					n.visible = false
		elif a == "noglow":
			var we: WorldEnvironment = main.find_children("*", "WorldEnvironment", true, false)[0]
			we.environment.glow_enabled = false
		elif a == "nomsaa":
			get_viewport().msaa_3d = Viewport.MSAA_DISABLED
		elif a.begins_with("scale="):
			get_viewport().scaling_3d_scale = float(a.substr(6))
	print("ablate ", args)
