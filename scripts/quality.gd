extends Node
## Adaptive graphics quality. Picks a sensible tier per platform, caps the 3D
## render resolution (~1080p worth of pixels, so 4K / retina screens don't
## render 4x the work), and steps down automatically if frames run slow.
## Q cycles tiers manually.

signal changed(level: int, name: String)

const NAMES := ["LOW", "MEDIUM", "HIGH", "ULTRA"]
const SCALE := [0.6, 0.78, 1.0, 1.0]
const MAX_PIXELS := 1920.0 * 1080.0

var level := 2
var auto := true
var _acc := 0.0
var _frames := 0
var _slow_strikes := 0
var _warmup := 3.0


func _ready() -> void:
	if OS.has_feature("web"):
		level = 2
	elif OS.has_feature("mobile"):
		level = 1
	else:
		level = 3
	get_viewport().size_changed.connect(apply)
	apply()


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_Q:
		auto = false
		set_level((level + 3) % 4)


func set_level(l: int) -> void:
	level = clampi(l, 0, 3)
	apply()
	changed.emit(level, NAMES[level])


func apply() -> void:
	var vp := get_viewport()
	var px := float(DisplayServer.window_get_size().x * DisplayServer.window_get_size().y)
	var cap := 1.0 if px <= 0.0 else minf(1.0, sqrt(MAX_PIXELS / px))
	vp.scaling_3d_scale = minf(SCALE[level], cap)
	vp.msaa_3d = Viewport.MSAA_2X if level >= 3 else Viewport.MSAA_DISABLED
	var env := _env()
	if env:
		env.glow_enabled = level >= 1
		env.fog_enabled = true


func _env() -> Environment:
	var cam := get_viewport().get_camera_3d()
	if cam and cam.environment:
		return cam.environment
	var we := get_tree().root.find_children("*", "WorldEnvironment", true, false)
	return we[0].environment if we.size() > 0 else null


func _process(delta: float) -> void:
	if _warmup > 0.0:
		_warmup -= delta
		if _warmup <= 0.0:
			apply()  # re-apply once the scene's environment exists
		return
	if not auto or level == 0:
		return
	_acc += delta
	_frames += 1
	if _acc >= 2.0:
		var fps := _frames / _acc
		_acc = 0.0
		_frames = 0
		if fps < 50.0:
			_slow_strikes += 1
			if _slow_strikes >= 2:
				_slow_strikes = 0
				set_level(level - 1)
		else:
			_slow_strikes = 0
