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
var touch_brake := false
var touch_drift := 0.0  # center pad vertical: +1 pushed up = drift harder, -1 pulled down = softer
var car_speed := 0.0  # player car speed (touch pad uses it to tell drift-harder from reverse)
var touch_ebrake := false


var skip_title := false  # tests/bench set this to boot straight into play


func _ready() -> void:
	_setup_inputs()
	load_game()


func _setup_inputs() -> void:
	_add_action("steer_left", [KEY_A, KEY_LEFT])
	_add_action("steer_right", [KEY_D, KEY_RIGHT])
	_add_action("accel", [KEY_W, KEY_UP])
	_add_action("brake", [KEY_S, KEY_DOWN])
	_add_action("ebrake", [KEY_SPACE, KEY_SHIFT])  # e-brake for the tough corners
	_add_action("interact", [KEY_E, KEY_ENTER, KEY_F])
	_add_action("reset_progress", [KEY_F9])
	_add_action("reset_car", [KEY_R])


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
	return Input.is_action_pressed("brake") or touch_brake or touch_move.y < -0.55 or (touch_drift < -0.5 and car_speed < 4.0)


## Drift style while holding the one button: +1 = harder/sharper (Space, or
## push the pad up), -1 = softer/shallower (S while moving, or pull it down).
func get_drift_bias() -> float:
	var b := touch_drift
	if Input.is_action_pressed("ebrake") or touch_ebrake:
		b += 1.0
	if Input.is_action_pressed("brake") and car_speed > 6.0:
		b -= 1.0
	return clampf(b, -1.0, 1.0)


## Drive: W / Up / touch DRIVE (steer hard while holding to drift).
## E-brake: Space / Shift / touch E-BRAKE, for the few marked tough corners.
func is_drive() -> bool:
	return Input.is_action_pressed("accel") or touch_gas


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

# Materials are cached by their parameters so identical looks share one
# material (fewer state changes). Never mutate a returned material: call
# .duplicate() first if you need to animate it.
var _mats := {}


func _new_mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	if c.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


func mat(c: Color, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var key := "m%s|%s|%s" % [c, rough, metal]
	if not _mats.has(key):
		_mats[key] = _new_mat(c, rough, metal)
	return _mats[key]


func glow(c: Color, energy := 1.5, alpha := 1.0) -> StandardMaterial3D:
	var key := "g%s|%s|%s" % [c, energy, alpha]
	if not _mats.has(key):
		var m := _new_mat(Color(c.r, c.g, c.b, alpha), 0.6, 0.0)
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = energy
		_mats[key] = m
	return _mats[key]


func flat(c: Color) -> StandardMaterial3D:
	var key := "f%s" % c
	if not _mats.has(key):
		var m := _new_mat(c, 0.85, 0.0)
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		if c.a < 1.0:
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mats[key] = m
	return _mats[key]


## Merge every MeshInstance3D under `root` into one mesh (one surface per
## material) to cut draw calls. Use for things that never move relative to
## `root`. Nodes with meta "no_bake" are left alone.
func bake(root: Node3D) -> MeshInstance3D:
	if DisplayServer.get_name() == "headless":
		return null  # dummy renderer has no mesh data; baking is visual only
	var groups := {}
	var inv := root.global_transform.affine_inverse()
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		if not is_instance_valid(mi) or mi.mesh == null or mi.material_override == null or not mi.visible:
			continue
		if mi.get_meta("no_bake", false) or mi.get_child_count() > 0:
			continue
		var m: Material = mi.material_override
		if not groups.has(m):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			groups[m] = st
		groups[m].append_from(mi.mesh, 0, inv * mi.global_transform)
		mi.get_parent().remove_child(mi)
		mi.free()
	var am := ArrayMesh.new()
	for m in groups:
		groups[m].commit(am)
		am.surface_set_material(am.get_surface_count() - 1, m)
	var out := MeshInstance3D.new()
	out.mesh = am
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(out)
	return out


# --- Fake lights: additive glow pools on the ground (no real light cost) -------

var _pool_shader: Shader
var _blob_shader: Shader


func pool_material(c: Color, cone := false) -> ShaderMaterial:
	if _pool_shader == null:
		_pool_shader = Shader.new()
		_pool_shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec4 tint : source_color = vec4(1.0);
uniform float cone = 0.0;
void fragment() {
	vec2 d = UV * 2.0 - 1.0;
	float a;
	if (cone > 0.5) {
		float along = 1.0 - UV.y;  // 0 at the car, 1 far ahead
		float w = mix(0.3, 1.0, along);
		a = (1.0 - smoothstep(0.2, 1.0, abs(d.x) / w)) * pow(1.0 - along, 1.3) * smoothstep(0.0, 0.12, along);
	} else {
		a = pow(clamp(1.0 - length(d), 0.0, 1.0), 1.8);
	}
	ALBEDO = tint.rgb * a * tint.a;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _pool_shader
	m.set_shader_parameter("tint", c)
	m.set_shader_parameter("cone", 1.0 if cone else 0.0)
	return m


func blob_material(strength := 0.55) -> ShaderMaterial:
	if _blob_shader == null:
		_blob_shader = Shader.new()
		_blob_shader.code = """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;
uniform float strength = 0.55;
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	ALBEDO = vec3(0.0);
	ALPHA = strength * (1.0 - smoothstep(0.35, 1.0, r));
}
"""
	var m := ShaderMaterial.new()
	m.shader = _blob_shader
	m.set_shader_parameter("strength", strength)
	return m


## Ink outline (inverted hull, constant screen width) for the comic look.
## Use as a material's next_pass.
func outline_material(width := 1.0) -> ShaderMaterial:
	var key := "outline%s" % width
	if not _mats.has(key):
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float width = 1.0;
void vertex() {
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 vn = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vp.xyz += vn * width * 0.0022 * max(-vp.z, 1.0);
	POSITION = PROJECTION_MATRIX * vp;
}
void fragment() {
	ALBEDO = vec3(0.025, 0.0, 0.06);
}
"""
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("width", width)
		_mats[key] = m
	return _mats[key]


func ground_quad(parent: Node, size: Vector2, pos: Vector3, material: Material) -> MeshInstance3D:
	var pm := PlaneMesh.new()
	pm.size = size
	var mi := _add_mesh(parent, pm, pos, material, false)
	mi.set_meta("no_bake", true)
	return mi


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
