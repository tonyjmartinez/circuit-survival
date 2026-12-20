extends Node
## Global game state: resources, base progress, save/load, and unified input
## (keyboard + on-screen touch controls feed into the same getters).

signal wood_changed(amount: int)
signal cargo_changed(amount: int)
signal interact_requested

const SAVE_PATH := "user://save.json"
const FENCE_COST := 3
const FENCE_COUNT := 8

const SODIUM := Color(1.0, 0.62, 0.28)
const AMBER := Color(1.0, 0.7, 0.2)
const WHITE := Color(0.95, 0.95, 0.92)
const RED := Color(1.0, 0.12, 0.08)
const WOOD_COLOR := Color(0.95, 0.68, 0.38)

var wood := 0  # stash at base
var cargo := 0  # planks in the truck bed
var fences_built: Array = []
var best_time := 0.0
var races_won := 0

# Written by the touch UI.
var touch_move := Vector2.ZERO  # x = right, y = forward
var touch_gas := false
var touch_ebrake := false


func _ready() -> void:
	_setup_inputs()
	fences_built.resize(FENCE_COUNT)
	fences_built.fill(false)
	load_game()


func _setup_inputs() -> void:
	_add_action("steer_left", [KEY_A, KEY_LEFT])
	_add_action("steer_right", [KEY_D, KEY_RIGHT])
	_add_action("accel", [KEY_W, KEY_UP])
	_add_action("brake", [KEY_S, KEY_DOWN])
	_add_action("ebrake", [KEY_SPACE, KEY_SHIFT])
	_add_action("interact", [KEY_E, KEY_ENTER, KEY_F])
	_add_action("reset_progress", [KEY_F9])


func _add_action(action: String, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)


# --- Unified input --------------------------------------------------------

func get_move() -> Vector2:
	var v := Vector2(
		Input.get_axis("steer_left", "steer_right"),
		Input.get_axis("brake", "accel"))
	v += touch_move
	return v.limit_length(1.0)


func is_gas() -> bool:
	return Input.is_action_pressed("accel") or touch_gas


func is_brake() -> bool:
	return Input.is_action_pressed("brake") or touch_move.y < -0.55


func is_ebrake() -> bool:
	return Input.is_action_pressed("ebrake") or touch_ebrake


# --- Resources & progress -------------------------------------------------

func add_wood(n: int) -> void:
	wood += n
	wood_changed.emit(wood)
	save_game()


func set_cargo(n: int) -> void:
	cargo = maxi(n, 0)
	cargo_changed.emit(cargo)


func spend_wood(n: int) -> bool:
	if wood < n:
		return false
	wood -= n
	wood_changed.emit(wood)
	save_game()
	return true


func fences_done() -> int:
	return fences_built.count(true)


func record_time(t: float) -> bool:
	races_won += 1
	var is_best := best_time <= 0.0 or t < best_time
	if is_best:
		best_time = t
	save_game()
	return is_best


func save_game() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({
		"wood": wood,
		"cargo": cargo,
		"fences": fences_built,
		"best_time": best_time,
		"races": races_won,
	}))
	f.close()


func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(data) != TYPE_DICTIONARY:
		return
	wood = int(data.get("wood", 0))
	cargo = int(data.get("cargo", 0))
	best_time = float(data.get("best_time", 0.0))
	races_won = int(data.get("races", 0))
	var fb = data.get("fences", [])
	for i in range(min(fb.size(), FENCE_COUNT)):
		fences_built[i] = bool(fb[i])


func reset_progress() -> void:
	wood = 0
	cargo = 0
	best_time = 0.0
	races_won = 0
	fences_built.fill(false)
	save_game()


# --- Shared look helpers ---------------------------------------------------

func neon(c: Color, energy := 3.0, alpha := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, alpha)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func dark(c := Color(0.05, 0.03, 0.09)) -> StandardMaterial3D:
	return mat(c, 0.6, 0.2)


func mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func box(parent: Node, size: Vector3, pos: Vector3, material: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = material
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## Adds the 12 glowing edges of a box (centered at pos, sitting on pos.y).
func outline_box(parent: Node, size: Vector3, pos: Vector3, material: Material, t := 0.12) -> void:
	var hx := size.x / 2.0
	var hz := size.z / 2.0
	for y in [0.0, size.y]:
		box(parent, Vector3(size.x + t, t, t), pos + Vector3(0, y, -hz), material)
		box(parent, Vector3(size.x + t, t, t), pos + Vector3(0, y, hz), material)
		box(parent, Vector3(t, t, size.z + t), pos + Vector3(-hx, y, 0), material)
		box(parent, Vector3(t, t, size.z + t), pos + Vector3(hx, y, 0), material)
	for sx in [-hx, hx]:
		for sz in [-hz, hz]:
			box(parent, Vector3(t, size.y, t), pos + Vector3(sx, size.y / 2.0, sz), material)


func label3d(parent: Node, text: String, pos: Vector3, color: Color, font_size := 64) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = font_size
	l.outline_size = 8
	l.pixel_size = 0.01
	l.modulate = color
	l.outline_modulate = Color(0, 0, 0, 0.8)
	l.no_depth_test = false
	parent.add_child(l)
	return l
