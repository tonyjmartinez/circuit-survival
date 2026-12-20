extends Node3D
## Core loop: roll out of the yard to start a street run -> grab lumber on the
## course (it lands in the truck bed; crashes spill it) -> race back and stop
## on the UNLOAD pad to finish -> planks fly onto your stash and you hop out ->
## walk up to a fence outline to build it -> walk to the driver door to drive again.

const CityScript := preload("res://scripts/city.gd")
const CarScript := preload("res://scripts/car.gd")
const PlayerScript := preload("res://scripts/player.gd")
const CamScript := preload("res://scripts/chase_camera.gd")
const TouchUIScript := preload("res://scripts/touch_ui.gd")

# Yard fence: 8 segments around a 32x32 lot, driveway gap on the north side.
const FENCE_SEGMENTS := [
	[Vector2(-16, -16), Vector2(-5, -16)],
	[Vector2(5, -16), Vector2(16, -16)],
	[Vector2(16, -16), Vector2(16, 0)],
	[Vector2(16, 0), Vector2(16, 16)],
	[Vector2(16, 16), Vector2(0, 16)],
	[Vector2(0, 16), Vector2(-16, 16)],
	[Vector2(-16, 16), Vector2(-16, 0)],
	[Vector2(-16, 0), Vector2(-16, -16)],
]
const PAD_POS := Vector3(0, 0, -6)
const STASH_POS := Vector3(7.0, 0, -6)
const GANTRY_Z := -18.0
# Street run: out the driveway, around four city corners, back in the driveway.
const ROUTE := [Vector2(84, -28), Vector2(84, -140), Vector2(-84, -140), Vector2(-84, -28), Vector2(0, -19)]
const ROUTE_RADIUS := [10.0, 10.0, 10.0, 10.0, 6.0]
const PICKUP_LEGS := [
	[Vector2(0, -28), Vector2(84, -28)],
	[Vector2(84, -28), Vector2(84, -140)],
	[Vector2(84, -140), Vector2(-84, -140)],
	[Vector2(-84, -140), Vector2(-84, -28)],
	[Vector2(-84, -28), Vector2(0, -28)],
]
const LANE_PATTERN := [-4.0, 3.5, 0.0, -3.0, 4.5, -1.5]
# [max time, medal, bonus planks]
const MEDALS := [[27.0, "GOLD", 3], [33.0, "SILVER", 2], [INF, "BRONZE", 1]]
const PAD_RADIUS := 3.2
const PICKUP_RADIUS := 2.8
const BUILD_RANGE := 2.4
const BUILD_TIME := 0.7

var city: Node3D
var car: CharacterBody3D
var player: CharacterBody3D
var cam: Camera3D
var touch_ui: Control
var driving := true
var busy := false  # unloading / hopping animation

var fence_ghosts: Array = []
var fence_built_nodes: Array = []
var cp_beacons: Array = []  # per checkpoint: Array of StandardMaterial3D
var pickups: Array = []  # {node, pos, course}
var proxy_lights: Array = []
var stash_pile: Node3D
var compass: Control
var door_marker: MeshInstance3D
var fire_light: OmniLight3D
var wood_mats: Array = []

var race_state := "free"  # free | racing
var race_time := 0.0
var cp_index := 0
var start_armed := false
var pad_armed := false
var enter_armed := false
var build_idx := -1
var build_progress := 0.0
var msg_timer := 0.0
var _t := 0.0

var stash_label: Label
var cargo_label: Label
var race_label: Label
var msg_label: Label
var prompt_label: Label
var goal_label: Label
var speed_label: Label
var help_label: Label
var build_bar: ProgressBar


func _ready() -> void:
	for c in [Color(0.42, 0.28, 0.15), Color(0.5, 0.35, 0.2), Color(0.36, 0.23, 0.12)]:
		wood_mats.append(Game.mat(c, 0.9))
	_build_environment()
	city = CityScript.new()
	add_child(city)
	_build_yard()
	_build_route_markers()

	car = CarScript.new()
	add_child(car)
	car.position = PAD_POS + Vector3(0, 0.05, 0)
	car.crashed.connect(_on_crash)

	player = PlayerScript.new()
	add_child(player)
	_set_player_active(false)

	cam = CamScript.new()
	cam.far = 600.0
	add_child(cam)
	cam.target = car
	cam.current = true
	cam.snap()

	for i in range(4):
		var l := OmniLight3D.new()
		l.light_color = Game.SODIUM
		l.omni_range = 19.0
		l.omni_attenuation = 1.3
		l.light_energy = 0.0
		add_child(l)
		proxy_lights.append(l)

	door_marker = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.55
	tm.outer_radius = 0.68
	door_marker.mesh = tm
	var dm := Game.neon(Game.AMBER, 1.2, 0.6)
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	door_marker.material_override = dm
	door_marker.visible = false
	add_child(door_marker)

	_build_hud()
	Game.wood_changed.connect(func(_w): _refresh_hud())
	Game.cargo_changed.connect(func(_c): _refresh_hud())
	Game.interact_requested.connect(_handle_interact)
	_refresh_hud()
	_update_beacons()
	if Game.races_won == 0:
		show_msg("Roll out the driveway to start a run  ·  stop on UNLOAD to finish", 6.0)
	else:
		show_msg("Back at the yard", 2.0)


# --- World -----------------------------------------------------------------

func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.01, 0.012, 0.025)
	sm.sky_horizon_color = Color(0.16, 0.1, 0.07)
	sm.ground_horizon_color = Color(0.1, 0.07, 0.05)
	sm.ground_bottom_color = Color(0.01, 0.01, 0.01)
	sm.sun_angle_max = 0.0
	sky.sky_material = sm
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.4, 0.38, 0.42)
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.15
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_strength = 0.9
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.fog_enabled = true
	env.fog_light_color = Color(0.13, 0.09, 0.07)
	env.fog_density = 0.007
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.55, 0.6, 0.8)
	moon.light_energy = 0.25
	moon.rotation_degrees = Vector3(-55, 35, 0)
	add_child(moon)


func _static_box(parent: Node3D, size: Vector3, pos: Vector3, material: Material, rot_y := 0.0) -> MeshInstance3D:
	var mi := Game.box(parent, size, pos, material)
	mi.rotation.y = rot_y
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	mi.add_child(body)
	return mi


func _paint_rect(parent: Node3D, center: Vector3, w: float, d: float, material: Material) -> void:
	Game.box(parent, Vector3(w, 0.04, 0.14), center + Vector3(0, 0.02, -d / 2.0), material)
	Game.box(parent, Vector3(w, 0.04, 0.14), center + Vector3(0, 0.02, d / 2.0), material)
	Game.box(parent, Vector3(0.14, 0.04, d), center + Vector3(-w / 2.0, 0.02, 0), material)
	Game.box(parent, Vector3(0.14, 0.04, d), center + Vector3(w / 2.0, 0.02, 0), material)


func _build_yard() -> void:
	var yard := Node3D.new()
	add_child(yard)
	var rust := Game.mat(Color(0.3, 0.13, 0.07), 0.85, 0.35)
	var dark_metal := Game.mat(Color(0.12, 0.12, 0.13), 0.6, 0.6)
	var rubber := Game.mat(Color(0.04, 0.04, 0.04), 0.95)
	var paint := Game.mat(Color(0.75, 0.6, 0.15), 0.8)

	# Shipping-container home
	var home := _static_box(yard, Vector3(6.1, 2.6, 2.5), Vector3(-9, 1.3, 9), rust)
	var ridge := Game.mat(Color(0.24, 0.1, 0.05), 0.9, 0.3)
	for i in range(12):
		Game.box(home, Vector3(0.12, 2.4, 2.56), Vector3(-2.8 + i * 0.51, 0, 0), ridge)
	Game.box(yard, Vector3(1.0, 2.0, 0.06), Vector3(-7.5, 1.05, 7.73), Game.neon(Color(1.0, 0.75, 0.45), 1.6))
	# Fire barrel
	var barrel := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.4
	cm.bottom_radius = 0.4
	cm.height = 0.95
	barrel.mesh = cm
	barrel.material_override = rust
	barrel.position = Vector3(-4, 0.48, 6)
	yard.add_child(barrel)
	var flame := MeshInstance3D.new()
	var fm := SphereMesh.new()
	fm.radius = 0.32
	fm.height = 0.5
	flame.mesh = fm
	flame.material_override = Game.neon(Color(1.0, 0.45, 0.1), 4.0)
	flame.position = Vector3(-4, 1.0, 6)
	yard.add_child(flame)
	fire_light = OmniLight3D.new()
	fire_light.light_color = Color(1.0, 0.5, 0.2)
	fire_light.light_energy = 2.0
	fire_light.omni_range = 9.0
	fire_light.position = Vector3(-4, 1.6, 6)
	yard.add_child(fire_light)

	# Floodlight over the pad
	Game.box(yard, Vector3(0.2, 7, 0.2), Vector3(-5.5, 3.5, -8), dark_metal)
	Game.box(yard, Vector3(0.9, 0.4, 0.5), Vector3(-5.1, 7.0, -8), Game.neon(Color(1, 0.95, 0.85), 4.0))
	var flood := SpotLight3D.new()
	flood.light_color = Color(1.0, 0.93, 0.8)
	flood.light_energy = 3.0
	flood.spot_range = 18.0
	flood.spot_angle = 50.0
	flood.position = Vector3(-3.5, 6.8, -7)
	flood.rotation_degrees = Vector3(-90, 0, 0)
	yard.add_child(flood)

	# Junk: tires, pallets, a wreck
	for t in [Vector3(12, 0, 12), Vector3(12.9, 0, 12.3), Vector3(12.4, 0, 11.2)]:
		for k in range(3):
			var tire := MeshInstance3D.new()
			var tm := TorusMesh.new()
			tm.inner_radius = 0.22
			tm.outer_radius = 0.42
			tire.mesh = tm
			tire.material_override = rubber
			tire.position = t + Vector3(0, 0.1 + k * 0.2, 0)
			yard.add_child(tire)
	var pallet := Game.mat(Color(0.35, 0.27, 0.17), 0.95)
	for i in range(3):
		Game.box(yard, Vector3(1.2, 0.14, 1.0), Vector3(-12.5, 0.07 + i * 0.15, -11), pallet)
	_static_box(yard, Vector3(1.9, 1.2, 4.3), Vector3(12, 0.6, -10), Game.mat(Color(0.2, 0.17, 0.15), 0.9, 0.3), 0.4)

	# Unload pad (painted)
	_paint_rect(yard, PAD_POS, 5.0, 6.0, paint)
	var pad_text := Label3D.new()
	pad_text.text = "UNLOAD"
	pad_text.font_size = 96
	pad_text.pixel_size = 0.005
	pad_text.modulate = Color(0.75, 0.6, 0.15, 0.85)
	pad_text.outline_size = 0
	pad_text.rotation_degrees = Vector3(-90, 0, 0)
	pad_text.position = PAD_POS + Vector3(0, 0.04, 4.0)
	yard.add_child(pad_text)

	# Stash pile
	stash_pile = Node3D.new()
	stash_pile.position = STASH_POS
	yard.add_child(stash_pile)
	
	# Garage plot (locked teaser)
	_paint_rect(yard, Vector3(9, 0, 8), 8.0, 7.0, Game.mat(Color(0.6, 0.6, 0.6), 0.8))
	Game.label3d(yard, "garage plot", Vector3(9, 0.8, 8), Color(0.7, 0.7, 0.7, 0.6), 22)

	# Start gantry over the driveway
	var g := Node3D.new()
	g.position = Vector3(0, 0, GANTRY_Z)
	yard.add_child(g)
	Game.box(g, Vector3(0.3, 6, 0.3), Vector3(-6, 3, 0), dark_metal)
	Game.box(g, Vector3(0.3, 6, 0.3), Vector3(6, 3, 0), dark_metal)
	Game.box(g, Vector3(12.3, 1.0, 0.2), Vector3(0, 5.6, 0), Game.mat(Color(0.08, 0.08, 0.08), 0.8))
	for face in [-1.0, 1.0]:
		var banner := Label3D.new()
		banner.text = "STREET RUN"
		banner.font_size = 64
		banner.pixel_size = 0.01
		banner.modulate = Color(0.95, 0.8, 0.5)
		banner.position = Vector3(0, 5.6, 0.12 * face)
		banner.rotation_degrees = Vector3(0, 0.0 if face > 0 else 180.0, 0)
		g.add_child(banner)
	var white := Game.mat(Color(0.85, 0.85, 0.82), 0.8)
	var black := Game.mat(Color(0.05, 0.05, 0.05), 0.8)
	for i in range(12):
		Game.box(g, Vector3(1.0, 0.03, 0.5), Vector3(-5.5 + i, 0.02, 0.25), white if i % 2 == 0 else black)
		Game.box(g, Vector3(1.0, 0.03, 0.5), Vector3(-5.5 + i, 0.02, -0.25), black if i % 2 == 0 else white)

	# Fence outlines
	for i in range(FENCE_SEGMENTS.size()):
		var seg: Array = FENCE_SEGMENTS[i]
		var ghost := _make_ghost(seg[0], seg[1])
		add_child(ghost)
		fence_ghosts.append(ghost)
		fence_built_nodes.append(null)
		if Game.fences_built[i]:
			_place_fence(i, false)


func _seg_xform(n: Node3D, a: Vector2, b: Vector2) -> float:
	var mid := (a + b) / 2.0
	var d := b - a
	n.position = Vector3(mid.x, 0, mid.y)
	n.rotation.y = atan2(-d.y, d.x)
	return d.length()


func _make_ghost(a: Vector2, b: Vector2) -> Node3D:
	var n := Node3D.new()
	var length := _seg_xform(n, a, b)
	var stake := Game.mat(Color(0.5, 0.45, 0.35), 0.9)
	var tape := Game.neon(Color(1.0, 0.75, 0.2), 0.6, 0.7)
	var posts := int(length / 2.5) + 1
	for i in range(posts):
		var x := -length / 2.0 + i * length / float(posts - 1)
		Game.box(n, Vector3(0.08, 0.7, 0.08), Vector3(x, 0.35, 0), stake)
	Game.box(n, Vector3(length, 0.04, 0.02), Vector3(0, 0.6, 0), tape)
	var ghost_boards := Game.mat(Color(0.6, 0.45, 0.3, 0.12), 0.9)
	ghost_boards.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	Game.box(n, Vector3(length, 1.7, 0.05), Vector3(0, 0.95, 0), ghost_boards)
	return n


func _make_fence(a: Vector2, b: Vector2) -> Node3D:
	var n := Node3D.new()
	var length := _seg_xform(n, a, b)
	var posts := int(length / 2.5) + 1
	var post_mat := Game.mat(Color(0.22, 0.15, 0.09), 0.95)
	for i in range(posts):
		var x := -length / 2.0 + i * length / float(posts - 1)
		Game.box(n, Vector3(0.18, 2.1, 0.18), Vector3(x, 1.05, 0), post_mat)
	for r in range(5):
		var board := Game.box(n, Vector3(length, 0.3, 0.05), Vector3(0, 0.3 + r * 0.36, 0.1), wood_mats[r % wood_mats.size()])
		board.rotation.z = randf_range(-0.008, 0.008)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, 2.2, 0.4)
	cs.shape = shape
	cs.position = Vector3(0, 1.1, 0)
	body.add_child(cs)
	n.add_child(body)
	return n


func _place_fence(i: int, animate: bool) -> void:
	var seg: Array = FENCE_SEGMENTS[i]
	var f := _make_fence(seg[0], seg[1])
	add_child(f)
	fence_built_nodes[i] = f
	fence_ghosts[i].visible = false
	if animate:
		f.scale = Vector3(1, 0.05, 1)
		create_tween().tween_property(f, "scale", Vector3.ONE, 0.4) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _refresh_pile() -> void:
	var n := mini(Game.wood, 48)
	while stash_pile.get_child_count() > n:
		var c := stash_pile.get_child(stash_pile.get_child_count() - 1)
		stash_pile.remove_child(c)
		c.queue_free()
	while stash_pile.get_child_count() < n:
		var i := stash_pile.get_child_count()
		var b := Game.box(stash_pile, Vector3(0.9, 0.17, 1.6), _pile_slot(i), wood_mats[i % wood_mats.size()])
		b.rotation.y = randf_range(-0.15, 0.15)


func _pile_slot(i: int) -> Vector3:
	var layer := i / 6
	var s := i % 6
	return Vector3(-0.95 + 0.95 * (s % 3), 0.09 + 0.18 * layer, -0.85 + 1.7 * (s / 3))


func _build_route_markers() -> void:
	var stripe_a := Game.mat(Color(0.85, 0.4, 0.05), 0.7)
	var stripe_b := Game.mat(Color(0.85, 0.85, 0.8), 0.7)
	var prev := Vector2(0, -28)
	for i in range(ROUTE.size()):
		var c: Vector2 = ROUTE[i]
		var dir := (c - prev).normalized()
		var perp := Vector2(-dir.y, dir.x)
		var mats: Array = []
		var half := 8.6 if i < ROUTE.size() - 1 else 6.6
		for side in [-1.0, 1.0]:
			var p: Vector2 = c + perp * half * side
			var post := Node3D.new()
			post.position = Vector3(p.x, 0, p.y)
			add_child(post)
			for k in range(4):
				Game.box(post, Vector3(0.35, 0.3, 0.35), Vector3(0, 0.15 + k * 0.3, 0), stripe_a if k % 2 == 0 else stripe_b)
			var bm := Game.neon(Game.AMBER, 0.2)
			var bulb := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.2
			sm.height = 0.35
			bulb.mesh = sm
			bulb.material_override = bm
			bulb.position = Vector3(0, 1.4, 0)
			post.add_child(bulb)
			mats.append(bm)
		cp_beacons.append(mats)
		prev = c


func _update_beacons() -> void:
	var blink := 0.5 + 0.5 * sin(_t * 10.0)
	for i in range(cp_beacons.size()):
		var on := race_state == "racing" and i == cp_index
		for m in cp_beacons[i]:
			m.emission_energy_multiplier = (1.5 + 5.0 * blink) if on else 0.15


# --- HUD -------------------------------------------------------------------

func _make_label(parent: Node, font_size: int, color: Color, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	l.add_theme_constant_override("outline_size", 0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(root)

	stash_label = _make_label(root, 18, Color(0.9, 0.9, 0.88, 0.85), HORIZONTAL_ALIGNMENT_LEFT)
	stash_label.position = Vector2(20, 12)
	cargo_label = _make_label(root, 16, Game.WOOD_COLOR, HORIZONTAL_ALIGNMENT_LEFT)
	cargo_label.position = Vector2(20, 36)

	goal_label = _make_label(root, 14, Color(0.85, 0.85, 0.8, 0.7), HORIZONTAL_ALIGNMENT_RIGHT)
	goal_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	goal_label.offset_left = -520
	goal_label.offset_right = -20
	goal_label.offset_top = 14
	goal_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN

	race_label = _make_label(root, 24, Game.AMBER, HORIZONTAL_ALIGNMENT_CENTER)
	race_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	race_label.offset_top = 10

	msg_label = _make_label(root, 20, Color(1, 1, 1, 0.9), HORIZONTAL_ALIGNMENT_CENTER)
	msg_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	msg_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	msg_label.offset_bottom = -260

	prompt_label = _make_label(root, 15, Color(0.95, 0.9, 0.75, 0.8), HORIZONTAL_ALIGNMENT_CENTER)
	prompt_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	prompt_label.offset_top = 84

	build_bar = ProgressBar.new()
	build_bar.show_percentage = false
	build_bar.max_value = 1.0
	build_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	build_bar.offset_left = -70
	build_bar.offset_right = 70
	build_bar.offset_top = 108
	build_bar.offset_bottom = 112
	var fill := StyleBoxFlat.new()
	fill.bg_color = Game.WOOD_COLOR
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.5)
	build_bar.add_theme_stylebox_override("fill", fill)
	build_bar.add_theme_stylebox_override("background", bg)
	build_bar.visible = false
	build_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(build_bar)

	speed_label = _make_label(root, 16, Color(1, 1, 1, 0.75), HORIZONTAL_ALIGNMENT_CENTER)
	speed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	speed_label.offset_top = -34
	speed_label.offset_bottom = -10

	help_label = _make_label(root, 12, Color(0.75, 0.75, 0.75, 0.55), HORIZONTAL_ALIGNMENT_LEFT)
	help_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help_label.offset_top = -30
	help_label.offset_left = 20
	help_label.offset_right = 800

	compass = Control.new()
	compass.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	compass.position.y = 64
	compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	compass.draw.connect(func() -> void:
		compass.draw_colored_polygon(PackedVector2Array([Vector2(0, -12), Vector2(9, 8), Vector2(0, 3), Vector2(-9, 8)]), Color(1.0, 0.75, 0.3, 0.85)))
	compass.visible = false
	root.add_child(compass)

	touch_ui = TouchUIScript.new()
	root.add_child(touch_ui)


func _refresh_hud() -> void:
	stash_label.text = "STASH  %d planks" % Game.wood
	cargo_label.text = ("IN TRUCK  %d" % Game.cargo) if Game.cargo > 0 else ""
	var done := Game.fences_done()
	var goal := ""
	if done >= Game.FENCE_COUNT:
		goal = "Yard secured  -  garage coming next"
	elif Game.cargo > 0:
		goal = "Haul it home: stop on the UNLOAD pad"
	elif Game.wood >= Game.FENCE_COST:
		goal = "Walk up to a fence outline to build  %d/%d" % [done, Game.FENCE_COUNT]
	else:
		goal = "Street run for lumber  -  fence %d/%d" % [done, Game.FENCE_COUNT]
	if Game.best_time > 0.0:
		goal += "\nBest run  %.2fs" % Game.best_time
	goal_label.text = goal
	_refresh_pile()
	car.set_cargo_visual(Game.cargo)


func show_msg(text: String, secs := 2.5) -> void:
	msg_label.text = text
	msg_label.modulate.a = 1.0
	msg_timer = secs


# --- Loop ------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact") and not event.is_echo():
		_handle_interact()
	elif event.is_action_pressed("reset_progress"):
		Game.reset_progress()
		for i in range(fence_built_nodes.size()):
			if fence_built_nodes[i] != null:
				fence_built_nodes[i].queue_free()
				fence_built_nodes[i] = null
			fence_ghosts[i].visible = true
		_refresh_hud()
		show_msg("Progress reset")


func current_target() -> Vector3:
	if cp_index < ROUTE.size():
		var c: Vector2 = ROUTE[cp_index]
		return Vector3(c.x, 0, c.y)
	return PAD_POS


func _physics_process(dt: float) -> void:
	var cp := car.global_position
	var in_yard := absf(cp.x) < 16.0 and cp.z > GANTRY_Z + 1.0 and cp.z < 16.0
	var on_pad := _flat_dist(cp, PAD_POS) < PAD_RADIUS
	var slow := absf(car.forward_speed) < 2.5

	if race_state == "racing":
		race_time += dt
		if cp_index < ROUTE.size():
			if _flat_dist(cp, current_target()) < ROUTE_RADIUS[cp_index]:
				cp_index += 1
				_update_beacons()
				if cp_index == ROUTE.size():
					show_msg("Brake on the UNLOAD pad!", 2.0)
		elif driving and on_pad and slow and not busy:
			_finish_race()
	else:
		if in_yard:
			start_armed = true
		if driving and start_armed and not busy and cp.z < GANTRY_Z - 1.0 and absf(cp.x) < 7.0:
			_start_race()

	if _flat_dist(cp, PAD_POS) > PAD_RADIUS + 3.0:
		pad_armed = true
	if race_state == "free" and driving and not busy and pad_armed and on_pad and slow:
		pad_armed = false
		_arrive_home(false)

	_collect_pickups()

	if not driving and not busy:
		player.cam_yaw = cam.yaw
		var d := _flat_dist(player.global_position, door_point())
		if d > 2.5:
			enter_armed = true
		if enter_armed and d < 0.9:
			_enter_car()
		else:
			_auto_build(dt)


func _process(dt: float) -> void:
	_t += dt
	if msg_timer > 0.0:
		msg_timer -= dt
		if msg_timer < 0.6:
			msg_label.modulate.a = clampf(msg_timer / 0.6, 0.0, 1.0)
	fire_light.light_energy = 1.7 + 0.5 * sin(_t * 13.0) * sin(_t * 7.3)

	var speed: float = absf(car.forward_speed)
	cam.fov = lerpf(cam.fov, (68.0 + speed * 0.45) if driving else 62.0, 1.0 - exp(-3.0 * dt))
	speed_label.text = ("%d KM/H" % int(speed * 3.6)) if driving else ""

	if race_state == "racing":
		var leg := "PAD" if cp_index >= ROUTE.size() else "%d/%d" % [cp_index + 1, ROUTE.size()]
		race_label.text = "%.2f    %s" % [race_time, leg]
		_update_beacons()
		var to := current_target() - car.global_position
		var cam_fwd := -cam.global_transform.basis.z
		compass.visible = driving
		compass.rotation = Vector2(cam_fwd.x, cam_fwd.z).angle_to(Vector2(to.x, to.z))
	else:
		race_label.text = ""
		compass.visible = false

	_update_proxy_lights()
	door_marker.visible = not driving and not busy
	if door_marker.visible:
		door_marker.global_position = door_point() + Vector3(0, 0.05, 0)
		door_marker.scale = Vector3.ONE * (1.0 + 0.08 * sin(_t * 5.0))

	var is_touch := touch_ui.visible
	help_label.visible = not is_touch
	if driving:
		touch_ui.set_mode("car")
		touch_ui.set_action("EXIT" if speed < 6.0 and not busy else "")
		help_label.text = "W/S  gas / brake      A/D  steer      SPACE  e-brake      E  hop out"
		var p := ""
		if race_state == "free" and Game.cargo > 0:
			p = "Stop on the UNLOAD pad to drop your planks"
		elif race_state == "free" and start_armed and _flat_dist(car.global_position, Vector3(0, 0, GANTRY_Z)) < 25.0:
			p = "Roll out under STREET RUN to start"
		prompt_label.text = p
	else:
		touch_ui.set_mode("foot")
		touch_ui.set_action("")
		help_label.text = "WASD  walk      walk to the driver door to drive      stand at a fence outline to build"
		if build_idx >= 0 and Game.wood < Game.FENCE_COST:
			prompt_label.text = "Need %d planks (stash %d) - go on a street run" % [Game.FENCE_COST, Game.wood]
		elif build_idx >= 0:
			prompt_label.text = "Building fence..."
		else:
			prompt_label.text = ""
	build_bar.visible = not driving and build_idx >= 0 and Game.wood >= Game.FENCE_COST
	build_bar.value = build_progress


func _update_proxy_lights() -> void:
	var focus: Vector3 = car.global_position if driving else player.global_position
	var near: Array = city.nearest_lamps(focus, proxy_lights.size())
	for i in range(proxy_lights.size()):
		var l: OmniLight3D = proxy_lights[i]
		if i < near.size():
			var h: Vector3 = near[i][1]
			var d := sqrt(float(near[i][0]))
			l.global_position = h - Vector3(0, 0.6, 0)
			l.light_energy = 2.2 * clampf(1.0 - (d - 14.0) / 22.0, 0.0, 1.0)
		else:
			l.light_energy = 0.0


# --- Race ------------------------------------------------------------------

func _start_race() -> void:
	race_state = "racing"
	race_time = 0.0
	cp_index = 0
	start_armed = false
	_spawn_course_pickups()
	_update_beacons()
	show_msg("GO!  Grab the lumber", 1.5)


func _finish_race() -> void:
	race_state = "free"
	_clear_course_pickups()
	_update_beacons()
	var medal: Array = MEDALS[MEDALS.size() - 1]
	for m in MEDALS:
		if race_time <= m[0]:
			medal = m
			break
	var best := Game.record_time(race_time)
	Game.set_cargo(Game.cargo + int(medal[2]))
	show_msg("%s  %.2fs%s  ·  +%d bonus planks" % [medal[1], race_time, "  NEW BEST" if best else "", medal[2]], 3.5)
	pad_armed = false
	_arrive_home(true)


func _cancel_race(reason: String) -> void:
	race_state = "free"
	_clear_course_pickups()
	_update_beacons()
	show_msg(reason)


func _spawn_course_pickups() -> void:
	_clear_course_pickups()
	var k := 0
	for leg in PICKUP_LEGS:
		var a: Vector2 = leg[0]
		var b: Vector2 = leg[1]
		var d := b - a
		var perp := Vector2(-d.y, d.x).normalized()
		var n := int(d.length() / 28.0)
		for j in range(n):
			var t := 0.18 + 0.64 * (j + 0.5) / float(n)
			var p: Vector2 = a + d * t + perp * float(LANE_PATTERN[k % LANE_PATTERN.size()])
			k += 1
			_add_pickup(Vector3(p.x, 0, p.y), true)


func _clear_course_pickups() -> void:
	for pk in pickups.duplicate():
		if pk.course:
			pk.node.queue_free()
			pickups.erase(pk)


func _add_pickup(pos: Vector3, course: bool) -> void:
	var n := Node3D.new()
	n.position = pos
	add_child(n)
	for i in range(3):
		var b := Game.box(n, Vector3(1.4, 0.16, 0.24), Vector3(0, 0.1 + i * 0.17, 0.1 * (i % 2)), wood_mats[i % 3])
		b.rotation.y = 0.1 * (i - 1)
	var strap := Game.mat(Color(0.1, 0.1, 0.1), 0.6)
	Game.box(n, Vector3(0.06, 0.55, 0.42), Vector3(-0.4, 0.27, 0.05), strap)
	Game.box(n, Vector3(0.06, 0.55, 0.42), Vector3(0.4, 0.27, 0.05), strap)
	var beam := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.08
	cm.bottom_radius = 0.3
	cm.height = 4.0
	cm.radial_segments = 8
	beam.mesh = cm
	var bm := Game.neon(Game.AMBER, 0.8, 0.1)
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam.material_override = bm
	beam.position = Vector3(0, 2.0, 0)
	n.add_child(beam)
	pickups.append({"node": n, "pos": pos, "course": course})


func _collect_pickups() -> void:
	if not driving:
		return
	for pk in pickups.duplicate():
		if _flat_dist(car.global_position, pk.pos) < PICKUP_RADIUS:
			pickups.erase(pk)
			var from: Vector3 = pk.node.global_position + Vector3(0, 0.4, 0)
			pk.node.queue_free()
			Game.set_cargo(Game.cargo + 1)
			_fly(from, car.bed_point(), 0.25, 1.5, Callable())


func _on_crash(impact: float) -> void:
	cam.shake = clampf(impact / 20.0, 0.2, 1.0)
	if Game.cargo <= 0:
		return
	var n := mini(Game.cargo, clampi(int(impact / 7.0), 1, 3))
	Game.set_cargo(Game.cargo - n)
	var from: Vector3 = car.bed_point()
	for i in range(n):
		var a := randf() * TAU
		var land: Vector3 = car.global_position + Vector3(cos(a), 0, sin(a)) * randf_range(3.5, 6.0)
		land.y = 0.0
		_fly(from, land, 0.5, 3.0, _add_pickup.bind(land, false))
	show_msg("Lost %d plank%s!" % [n, "" if n == 1 else "s"], 1.5)


func _fly(from: Vector3, to: Vector3, dur: float, arc: float, on_done: Callable) -> void:
	var piece := Game.box(self, Vector3(0.8, 0.17, 0.95), from, wood_mats[randi() % wood_mats.size()])
	piece.rotation = Vector3(randf() * 0.6, randf() * TAU, randf() * 0.6)
	var step := func(t: float) -> void:
		piece.global_position = from.lerp(to, t) + Vector3.UP * arc * 4.0 * t * (1.0 - t)
	var done := func() -> void:
		piece.queue_free()
		if on_done.is_valid():
			on_done.call()
	var tw := create_tween()
	tw.tween_method(step, 0.0, 1.0, dur)
	tw.tween_callback(done)


## Truck stopped on the pad: unload everything onto the stash, then hop out.
func _arrive_home(after_race: bool) -> void:
	busy = true
	car.frozen = true
	var n := Game.cargo
	if n > 0 and not after_race:
		show_msg("Unloading %d planks" % n, 1.5)
	for i in range(n):
		Game.set_cargo(Game.cargo - 1)
		var target: Vector3 = stash_pile.to_global(_pile_slot(mini(Game.wood + i, 47)))
		_fly(car.bed_point(), target, 0.4, 2.5, Game.add_wood.bind(1))
		await get_tree().create_timer(0.06).timeout
	if n > 0:
		await get_tree().create_timer(0.45).timeout
	car.frozen = false
	busy = false
	_exit_car()
	if Game.fences_done() < Game.FENCE_COUNT and Game.wood >= Game.FENCE_COST:
		show_msg("Walk up to a fence outline to build", 2.5)


func _auto_build(dt: float) -> void:
	var pp := Vector2(player.global_position.x, player.global_position.z)
	var best := -1
	var best_d := BUILD_RANGE
	for i in range(FENCE_SEGMENTS.size()):
		if Game.fences_built[i]:
			continue
		var seg: Array = FENCE_SEGMENTS[i]
		var d := _seg_dist(pp, seg[0], seg[1])
		if d < best_d:
			best_d = d
			best = i
	if best != build_idx:
		build_progress = 0.0
	build_idx = best
	if best < 0 or Game.wood < Game.FENCE_COST:
		build_progress = 0.0
		return
	build_progress += dt / BUILD_TIME
	if build_progress >= 1.0:
		build_progress = 0.0
		_build_fence(best)


func _build_fence(i: int) -> void:
	if not Game.spend_wood(Game.FENCE_COST):
		return
	Game.fences_built[i] = true
	Game.save_game()
	var seg: Array = FENCE_SEGMENTS[i]
	var mid: Vector2 = (seg[0] + seg[1]) / 2.0
	for k in range(Game.FENCE_COST):
		var from: Vector3 = stash_pile.to_global(_pile_slot(Game.wood + k)) + Vector3(0, 0.3, 0)
		_fly(from, Vector3(mid.x, 1.0, mid.y), 0.35 + 0.08 * k, 2.5, Callable())
	_place_fence.call_deferred(i, true)
	build_idx = -1
	_refresh_hud()
	if Game.fences_done() >= Game.FENCE_COUNT:
		show_msg("Yard secured  ·  garage unlocks next", 4.0)
	else:
		show_msg("Fence %d/%d" % [Game.fences_done(), Game.FENCE_COUNT], 1.2)


# --- Car / foot ------------------------------------------------------------

func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Driver's door, on the ground: walk into it to hop in.
func door_point() -> Vector3:
	var p := car.to_global(Vector3(-1.35, 0, -0.45))
	p.y = 0.0
	return p


## Distance from p to the truck's footprint.
func _car_gap(p: Vector3) -> float:
	var l := car.to_local(p)
	return Vector2(maxf(absf(l.x) - 1.0, 0.0), maxf(absf(l.z) - 2.4, 0.0)).length()


func _handle_interact() -> void:
	if busy:
		return
	if driving:
		if absf(car.forward_speed) > 6.0:
			show_msg("Slow down to hop out", 1.2)
			return
		if race_state != "free":
			_cancel_race("Run abandoned")
		_exit_car()
	elif _flat_dist(player.global_position, door_point()) < 2.0:
		_enter_car()


func _set_player_active(on: bool) -> void:
	player.visible = on
	player.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	player.collision_layer = 1 if on else 0
	player.collision_mask = 1 if on else 0
	if not on:
		player.global_position = Vector3(0, -50, 0)


func _exit_car() -> void:
	driving = false
	enter_armed = false
	car.driver_active = false
	var door: Vector3 = car.to_global(Vector3(-1.05, 0.05, -0.45))
	var out: Vector3 = car.to_global(Vector3(-2.0, 0.05, -0.45))
	_set_player_active(true)
	player.global_position = door
	player.rotation.y = car.rotation.y + PI / 2
	player.velocity = Vector3.ZERO
	player.scale = Vector3.ONE * 0.6
	var tw := create_tween().set_parallel()
	tw.tween_property(player, "global_position", out, 0.22).set_ease(Tween.EASE_OUT)
	tw.tween_property(player, "scale", Vector3.ONE, 0.22)
	cam.target = player
	cam.follow_heading = false
	cam.dist = 7.0
	cam.height = 5.0


func _enter_car() -> void:
	busy = true
	var door: Vector3 = car.to_global(Vector3(-1.05, 0.05, -0.45))
	var tw := create_tween().set_parallel()
	tw.tween_property(player, "global_position", door, 0.16)
	tw.tween_property(player, "scale", Vector3.ONE * 0.5, 0.16)
	await tw.finished
	player.scale = Vector3.ONE
	_set_player_active(false)
	driving = true
	busy = false
	car.driver_active = true
	cam.target = car
	cam.follow_heading = true
	cam.dist = 7.5
	cam.height = 3.2
