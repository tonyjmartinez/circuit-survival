extends Node
## Global game state: planks, what you've built, save/load, unified input
## (keyboard + on-screen touch), and small look helpers.

signal planks_changed(amount: int)
signal interact_requested

const SAVE_PATH := "user://save_v3.json"

const SKY := Color(0.55, 0.78, 1.0)
const CREAM := Color(1.0, 0.96, 0.88)
const ORANGE := Color(1.0, 0.55, 0.2)
const YELLOW := Color(1.0, 0.85, 0.3)
const PINK := Color(1.0, 0.45, 0.6)
const MINT := Color(0.45, 0.9, 0.7)
const BLUE := Color(0.35, 0.6, 1.0)
const PURPLE := Color(0.65, 0.5, 1.0)
const WOOD := Color(0.85, 0.6, 0.35)

var planks := 0
var built := {}  # spot id -> true
var best_time := 0.0
var races_won := 0
var races_run := 0
const UPGRADES := ["engine", "tyres", "nitro"]
const UPGRADE_COSTS := [6, 10, 15]  # per level
var upgrades := {"engine": 0, "tyres": 0, "nitro": 0}

# Ramps and boost pads in the world (car.gd reads these).
# ramp: {pos: Vector3, dir: Vector3 (up-slope, unit), length, height, width}
# boost: {pos: Vector3, dir: Vector3, length, width}
var ramps: Array = []
var boosts: Array = []
var bouncers: Array = []  # same shape as boosts

# Written by the touch UI.
var touch_move := Vector2.ZERO  # x = right, y = forward
var touch_gas := false
var touch_ebrake := false


func _ready() -> void:
	_setup_inputs()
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


# --- Progress ---------------------------------------------------------------

func add_planks(n: int) -> void:
	planks = maxi(planks + n, 0)
	planks_changed.emit(planks)
	save_game()


func spend_planks(n: int) -> bool:
	if planks < n:
		return false
	add_planks(-n)
	return true


func record_race(place: int, t: float) -> bool:
	races_run += 1
	if place == 1:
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
		"planks": planks, "built": built.keys(), "best_time": best_time,
		"races_won": races_won, "races_run": races_run, "upgrades": upgrades,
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
	planks = int(data.get("planks", 0))
	best_time = float(data.get("best_time", 0.0))
	races_won = int(data.get("races_won", 0))
	races_run = int(data.get("races_run", 0))
	var up = data.get("upgrades", {})
	for k in UPGRADES:
		upgrades[k] = int(up.get(k, 0)) if typeof(up) == TYPE_DICTIONARY else 0
	built.clear()
	for id in data.get("built", []):
		built[str(id)] = true


func reset_progress() -> void:
	planks = 0
	best_time = 0.0
	races_won = 0
	races_run = 0
	built.clear()
	for k in UPGRADES:
		upgrades[k] = 0
	save_game()


# --- Look helpers ------------------------------------------------------------

func mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	if c.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


func glow(c: Color, energy := 1.5, alpha := 1.0) -> StandardMaterial3D:
	var m := mat(Color(c.r, c.g, c.b, alpha), 0.6)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


func flat(c: Color) -> StandardMaterial3D:
	var m := mat(c)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if c.a < 1.0:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _add_mesh(parent: Node, mesh: Mesh, pos: Vector3, material: Material, shadow: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func box(parent: Node, size: Vector3, pos: Vector3, material: Material, shadow := false) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return _add_mesh(parent, bm, pos, material, shadow)


func sphere(parent: Node, radius: float, pos: Vector3, material: Material, shadow := false, squash := 1.0) -> MeshInstance3D:
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0 * squash
	sm.radial_segments = 16
	sm.rings = 8
	return _add_mesh(parent, sm, pos, material, shadow)


func cylinder(parent: Node, top: float, bottom: float, height: float, pos: Vector3, material: Material, shadow := false, segs := 16) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = top
	cm.bottom_radius = bottom
	cm.height = height
	cm.radial_segments = segs
	cm.rings = 1
	return _add_mesh(parent, cm, pos, material, shadow)


func label3d(parent: Node, text: String, pos: Vector3, color: Color, font_size := 48) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = font_size
	l.outline_size = 10
	l.pixel_size = 0.01
	l.modulate = color
	l.outline_modulate = Color(0.15, 0.1, 0.2, 0.85)
	parent.add_child(l)
	return l
