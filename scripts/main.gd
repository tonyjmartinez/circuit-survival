extends Node3D
## Core loop POC: race through the gate -> earn wood -> hop out -> build fence.

const CarScript := preload("res://scripts/car.gd")
const PlayerScript := preload("res://scripts/player.gd")
const CamScript := preload("res://scripts/chase_camera.gd")
const TouchUIScript := preload("res://scripts/touch_ui.gd")

# Base fence: 8 segments around a 32x32 square, gap on the north side for the gate.
const FENCE_SEGMENTS := [
	[Vector2(-16, -16), Vector2(-4, -16)],
	[Vector2(4, -16), Vector2(16, -16)],
	[Vector2(16, -16), Vector2(16, 0)],
	[Vector2(16, 0), Vector2(16, 16)],
	[Vector2(16, 16), Vector2(0, 16)],
	[Vector2(0, 16), Vector2(-16, 16)],
	[Vector2(-16, 16), Vector2(-16, 0)],
	[Vector2(-16, 0), Vector2(-16, -16)],
]
const GATE_POS := Vector3(0, 0, -26)
const CHECKPOINTS := [
	Vector2(0, -75), Vector2(30, -120), Vector2(85, -138), Vector2(132, -105),
	Vector2(125, -50), Vector2(75, -60), Vector2(38, -42),
]
const CP_RADIUS := 9.0
# [max time, medal, wood]
const MEDALS := [[16.0, "GOLD", 6], [21.0, "SILVER", 5], [INF, "BRONZE", 4]]
const INTERACT_RANGE := 3.5

var car: CharacterBody3D
var player: CharacterBody3D
var cam: Camera3D
var touch_ui: Control
var driving := true

var fence_ghosts: Array = []
var fence_built_nodes: Array = []
var cp_meshes: Array = []
var cp_mats: Array = []
var gate_mat: StandardMaterial3D

var race_state := "free"  # free | countdown | racing
var race_time := 0.0
var countdown := 0.0
var cp_index := 0
var gate_armed := true
var msg_timer := 0.0

var wood_label: Label
var race_label: Label
var msg_label: Label
var prompt_label: Label
var goal_label: Label
var speed_label: Label
var help_label: Label


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_skyline()
	_build_base()
	_build_track()

	car = CarScript.new()
	add_child(car)
	car.position = Vector3(0, 0.05, 2)

	player = PlayerScript.new()
	add_child(player)
	_set_player_active(false)

	cam = CamScript.new()
	cam.far = 1500.0
	add_child(cam)
	cam.target = car
	cam.current = true
	cam.snap()

	_build_hud()
	Game.wood_changed.connect(func(_w): _refresh_hud())
	Game.interact_requested.connect(_handle_interact)
	_refresh_hud()
	_update_cp_visuals()
	if Game.races_won == 0:
		show_msg("Drive north through the RACE gate\nto earn WOOD for your base", 6.0)
	else:
		show_msg("Welcome back", 2.0)


# --- World -----------------------------------------------------------------

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.0, 0.05)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.2, 0.55)
	env.ambient_light_energy = 0.5
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_strength = 1.1
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 0.7
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.fog_enabled = true
	env.fog_light_color = Color(0.12, 0.02, 0.2)
	env.fog_density = 0.0025
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var moon := DirectionalLight3D.new()
	moon.light_color = Color(0.55, 0.45, 1.0)
	moon.light_energy = 0.35
	moon.rotation_degrees = Vector3(-50, 30, 0)
	add_child(moon)


func _build_ground() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
uniform vec4 base_color : source_color = vec4(0.025, 0.01, 0.05, 1.0);
uniform vec4 line_color : source_color = vec4(0.55, 0.1, 1.0, 1.0);
uniform float spacing = 8.0;
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 c = wpos.xz / spacing;
	vec2 g = abs(fract(c - 0.5) - 0.5) / (fwidth(c) * 1.5);
	float line = 1.0 - min(min(g.x, g.y), 1.0);
	float fade = clamp(1.0 - length(wpos.xz - CAMERA_POSITION_WORLD.xz) / 220.0, 0.0, 1.0);
	ALBEDO = base_color.rgb;
	ROUGHNESS = 0.4;
	EMISSION = line_color.rgb * line * fade * 1.6;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200, 1200)
	mi.mesh = pm
	mi.material_override = mat
	add_child(mi)

	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1200, 1, 1200)
	cs.shape = shape
	cs.position = Vector3(0, -0.5, 0)
	body.add_child(cs)
	add_child(body)


func _build_skyline() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var palette := [Game.CYAN, Game.MAGENTA, Game.PURPLE, Game.PINK, Game.YELLOW]
	var mats := palette.map(func(c): return Game.neon(c, 3.0))
	var dark := Game.dark(Color(0.03, 0.02, 0.06))
	var city := Node3D.new()
	add_child(city)
	for i in range(60):
		var a := rng.randf() * TAU
		var r := rng.randf_range(300, 460)
		var w := rng.randf_range(18, 45)
		var d := rng.randf_range(18, 45)
		var h := rng.randf_range(30, 150)
		var p := Vector3(cos(a) * r, 0, sin(a) * r)
		Game.box(city, Vector3(w, h, d), p + Vector3(0, h / 2, 0), dark)
		var m: Material = mats[rng.randi() % mats.size()]
		Game.box(city, Vector3(w + 0.6, 1.2, d + 0.6), p + Vector3(0, h, 0), m)
		Game.box(city, Vector3(1.0, h * 0.8, d + 0.4), p + Vector3(w / 2, h * 0.45, 0), m)
	var moon := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 40
	sm.height = 80
	moon.mesh = sm
	moon.material_override = Game.neon(Color(1.0, 0.4, 0.8), 2.0)
	moon.position = Vector3(-250, 260, -600)
	add_child(moon)


func _build_base() -> void:
	# Base pad
	var pad := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(32, 32)
	pad.mesh = pm
	pad.material_override = Game.dark(Color(0.02, 0.06, 0.08))
	pad.position = Vector3(0, 0.01, 0)
	add_child(pad)

	# Home shack
	var shack := Node3D.new()
	shack.position = Vector3(-8, 0, 9)
	add_child(shack)
	Game.box(shack, Vector3(6, 3.5, 5), Vector3(0, 1.75, 0), Game.dark())
	Game.outline_box(shack, Vector3(6, 3.5, 5), Vector3.ZERO, Game.neon(Game.YELLOW, 3.0))
	Game.box(shack, Vector3(1.4, 2.2, 0.1), Vector3(0, 1.1, -2.55), Game.neon(Game.YELLOW, 1.5))
	Game.label3d(shack, "HOME", Vector3(0, 4.6, 0), Game.YELLOW, 96)
	var lamp := OmniLight3D.new()
	lamp.light_color = Game.YELLOW
	lamp.light_energy = 2.0
	lamp.omni_range = 10
	lamp.position = Vector3(0, 3, -4)
	shack.add_child(lamp)

	# Future garage plot (teaser for next step of progression)
	var plot := Node3D.new()
	plot.position = Vector3(9, 0, 9)
	add_child(plot)
	var pm2 := Game.neon(Game.PURPLE, 1.5, 0.5)
	Game.box(plot, Vector3(8, 0.05, 0.15), Vector3(0, 0.03, -3.5), pm2)
	Game.box(plot, Vector3(8, 0.05, 0.15), Vector3(0, 0.03, 3.5), pm2)
	Game.box(plot, Vector3(0.15, 0.05, 7), Vector3(-4, 0.03, 0), pm2)
	Game.box(plot, Vector3(0.15, 0.05, 7), Vector3(4, 0.03, 0), pm2)
	Game.label3d(plot, "GARAGE PLOT\nlocked - finish fence", Vector3(0, 1.8, 0), Game.PURPLE, 56)

	# Fence segments
	for i in range(FENCE_SEGMENTS.size()):
		var seg: Array = FENCE_SEGMENTS[i]
		var ghost := _make_fence(seg[0], seg[1], Game.neon(Game.CYAN, 1.2, 0.18), false)
		Game.label3d(ghost, "FENCE  %d WOOD" % Game.FENCE_COST, Vector3(0, 2.4, 0), Color(0.6, 1, 1, 0.8), 48)
		add_child(ghost)
		fence_ghosts.append(ghost)
		fence_built_nodes.append(null)
		if Game.fences_built[i]:
			_place_fence(i, false)

	# Race gate
	var gate := Node3D.new()
	gate.position = GATE_POS
	add_child(gate)
	gate_mat = Game.neon(Game.MAGENTA, 4.0)
	Game.box(gate, Vector3(0.6, 7, 0.6), Vector3(-7, 3.5, 0), gate_mat)
	Game.box(gate, Vector3(0.6, 7, 0.6), Vector3(7, 3.5, 0), gate_mat)
	Game.box(gate, Vector3(14.6, 0.6, 0.6), Vector3(0, 7, 0), gate_mat)
	Game.box(gate, Vector3(14, 0.05, 1.0), Vector3(0, 0.03, 0), Game.neon(Color.WHITE, 2.0))
	Game.label3d(gate, "RACE", Vector3(0, 8.4, 0), Game.MAGENTA, 160)


func _make_fence(a: Vector2, b: Vector2, mat: Material, solid: bool) -> Node3D:
	var n := Node3D.new()
	var mid := (a + b) / 2.0
	var d := b - a
	var length := d.length()
	n.position = Vector3(mid.x, 0, mid.y)
	n.rotation.y = atan2(-d.y, d.x)
	Game.box(n, Vector3(length, 0.12, 0.12), Vector3(0, 0.6, 0), mat)
	Game.box(n, Vector3(length, 0.12, 0.12), Vector3(0, 1.3, 0), mat)
	var posts := int(length / 3.0) + 1
	for i in range(posts):
		var x := -length / 2.0 + i * length / float(posts - 1)
		Game.box(n, Vector3(0.25, 1.6, 0.25), Vector3(x, 0.8, 0), mat)
	if solid:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(length, 2.0, 0.4)
		cs.shape = shape
		cs.position = Vector3(0, 1.0, 0)
		body.add_child(cs)
		n.add_child(body)
	return n


func _place_fence(i: int, animate: bool) -> void:
	var seg: Array = FENCE_SEGMENTS[i]
	var f := _make_fence(seg[0], seg[1], Game.neon(Game.CYAN, 4.0), true)
	add_child(f)
	fence_built_nodes[i] = f
	fence_ghosts[i].visible = false
	if animate:
		f.scale = Vector3(1, 0.05, 1)
		create_tween().tween_property(f, "scale", Vector3.ONE, 0.35) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _build_track() -> void:
	var pts: Array = [Vector2(GATE_POS.x, GATE_POS.z)]
	pts.append_array(CHECKPOINTS)
	pts.append(Vector2(GATE_POS.x, GATE_POS.z))
	var road_mat := Game.dark(Color(0.04, 0.03, 0.08))
	var edge_mat := Game.neon(Game.CYAN, 3.0)
	for i in range(pts.size() - 1):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var d := b - a
		var leg := Node3D.new()
		var mid := (a + b) / 2.0
		leg.position = Vector3(mid.x, 0, mid.y)
		leg.rotation.y = atan2(-d.y, d.x)
		add_child(leg)
		Game.box(leg, Vector3(d.length() + 14, 0.02, 14), Vector3(0, 0.02 + i * 0.002, 0), road_mat)
		Game.box(leg, Vector3(d.length(), 0.06, 0.25), Vector3(0, 0.06, -7), edge_mat)
		Game.box(leg, Vector3(d.length(), 0.06, 0.25), Vector3(0, 0.06, 7), edge_mat)

	for i in range(CHECKPOINTS.size()):
		var c: Vector2 = CHECKPOINTS[i]
		var prev: Vector2 = pts[i]
		var dir := (c - prev).normalized()
		var pivot := Node3D.new()
		pivot.position = Vector3(c.x, 0, c.y)
		pivot.rotation.y = atan2(-dir.x, -dir.y)
		add_child(pivot)
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = 6.6
		tm.outer_radius = 7.3
		ring.mesh = tm
		ring.rotation.x = PI / 2
		ring.position = Vector3(0, 3.5, 0)
		var m := Game.neon(Game.PURPLE, 1.0)
		ring.material_override = m
		pivot.add_child(ring)
		Game.label3d(pivot, str(i + 1), Vector3(0, 9.5, 0), Color.WHITE, 120)
		cp_meshes.append(pivot)
		cp_mats.append(m)


func _update_cp_visuals() -> void:
	for i in range(cp_meshes.size()):
		var m: StandardMaterial3D = cp_mats[i]
		if race_state != "racing":
			cp_meshes[i].visible = true
			m.emission = Game.PURPLE
			m.emission_energy_multiplier = 0.8
		elif i < cp_index:
			cp_meshes[i].visible = false
		elif i == cp_index:
			cp_meshes[i].visible = true
			m.emission = Game.YELLOW
			m.emission_energy_multiplier = 5.0
		else:
			cp_meshes[i].visible = true
			m.emission = Game.PURPLE
			m.emission_energy_multiplier = 1.5
	var final_leg := race_state == "racing" and cp_index >= CHECKPOINTS.size()
	gate_mat.emission = Game.YELLOW if final_leg else Game.MAGENTA
	gate_mat.emission_energy_multiplier = 6.0 if final_leg else 4.0


# --- HUD -------------------------------------------------------------------

func _make_label(parent: Node, font_size: int, color: Color, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(color.r * 0.3, color.g * 0.3, color.b * 0.3, 0.9))
	l.add_theme_constant_override("outline_size", 8)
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

	wood_label = _make_label(root, 34, Game.WOOD_COLOR, HORIZONTAL_ALIGNMENT_LEFT)
	wood_label.position = Vector2(24, 14)

	goal_label = _make_label(root, 20, Game.CYAN, HORIZONTAL_ALIGNMENT_RIGHT)
	goal_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	goal_label.offset_left = -520
	goal_label.offset_right = -24
	goal_label.offset_top = 18
	goal_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN

	race_label = _make_label(root, 40, Game.YELLOW, HORIZONTAL_ALIGNMENT_CENTER)
	race_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	race_label.offset_top = 12

	msg_label = _make_label(root, 44, Game.MAGENTA, HORIZONTAL_ALIGNMENT_CENTER)
	msg_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	msg_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	msg_label.offset_bottom = -120

	prompt_label = _make_label(root, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	prompt_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	prompt_label.offset_top = 70

	speed_label = _make_label(root, 30, Game.CYAN, HORIZONTAL_ALIGNMENT_CENTER)
	speed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	speed_label.offset_top = -60
	speed_label.offset_bottom = -16

	help_label = _make_label(root, 16, Color(0.7, 0.7, 0.9, 0.8), HORIZONTAL_ALIGNMENT_LEFT)
	help_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help_label.offset_top = -70
	help_label.offset_left = 24
	help_label.offset_right = 600

	touch_ui = TouchUIScript.new()
	root.add_child(touch_ui)


func _refresh_hud() -> void:
	wood_label.text = "WOOD  %d" % Game.wood
	var done := Game.fences_done()
	var goal := ""
	if done >= Game.FENCE_COUNT:
		goal = "BASE SECURED  -  garages coming next"
	elif Game.wood >= Game.FENCE_COST:
		goal = "Hop out & build fence  %d/%d" % [done, Game.FENCE_COUNT]
	else:
		goal = "Race for wood  -  fence %d/%d" % [done, Game.FENCE_COUNT]
	if Game.best_time > 0.0:
		goal += "\nBest lap  %.2fs" % Game.best_time
	goal_label.text = goal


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


func _physics_process(dt: float) -> void:
	match race_state:
		"countdown":
			countdown -= dt
			race_label.text = str(ceili(countdown))
			if countdown <= 0.0:
				race_state = "racing"
				car.frozen = false
				race_time = 0.0
				cp_index = 0
				_update_cp_visuals()
				show_msg("GO!", 1.0)
		"racing":
			race_time += dt
			race_label.text = "%.2f   CP %d/%d" % [race_time, mini(cp_index + 1, CHECKPOINTS.size() + 1), CHECKPOINTS.size() + 1]
			if _flat_dist(car.global_position, _cp_pos(cp_index)) < CP_RADIUS:
				cp_index += 1
				if cp_index > CHECKPOINTS.size():
					_finish_race()
				else:
					_update_cp_visuals()
		"free":
			var gd := _flat_dist(car.global_position, GATE_POS)
			var heading_north := (-car.global_transform.basis.z).z < -0.3
			if driving and gate_armed and gd < 6.0 and heading_north:
				_start_race()
			elif not gate_armed and gd > 18.0:
				gate_armed = true

	if not driving:
		player.cam_yaw = cam.yaw


func _process(dt: float) -> void:
	if msg_timer > 0.0:
		msg_timer -= dt
		if msg_timer < 0.6:
			msg_label.modulate.a = clampf(msg_timer / 0.6, 0.0, 1.0)
	if race_state == "free" and msg_timer <= 0.0:
		race_label.text = ""

	var speed: float = absf(car.forward_speed)
	cam.fov = lerpf(cam.fov, (70.0 + speed * 0.5) if driving else 65.0, 1.0 - exp(-3.0 * dt))
	speed_label.text = ("%d KM/H" % int(speed * 3.6)) if driving else ""

	var is_touch := touch_ui.visible
	help_label.visible = not is_touch
	if driving:
		touch_ui.set_mode("car")
		touch_ui.set_action("EXIT")
		help_label.text = "W/S  gas / brake      A/D  steer      SPACE  e-brake      E  hop out"
		var near_gate := race_state == "free" and _flat_dist(car.global_position, GATE_POS) < 30.0
		prompt_label.text = "Drive through the gate to start" if near_gate else ""
	else:
		touch_ui.set_mode("foot")
		help_label.text = "WASD  walk      E  interact"
		var t := _nearest_target()
		match t.type:
			"car":
				touch_ui.set_action("DRIVE")
				prompt_label.text = ("" if is_touch else "[E] ") + "Get in car"
			"fence":
				touch_ui.set_action("BUILD")
				var ok := Game.wood >= Game.FENCE_COST
				prompt_label.text = ("" if is_touch else "[E] ") + "Build fence (%d wood)%s" % [Game.FENCE_COST, "" if ok else "  - need more wood"]
			_:
				touch_ui.set_action("")
				prompt_label.text = ""
		for i in range(fence_ghosts.size()):
			var g: Node3D = fence_ghosts[i]
			if g.visible:
				g.scale = Vector3.ONE * (1.06 if (t.type == "fence" and t.idx == i) else 1.0)


func _start_race() -> void:
	race_state = "countdown"
	countdown = 3.0
	car.frozen = true
	car.global_position = GATE_POS + Vector3(0, 0.05, 0)
	car.rotation = Vector3.ZERO
	cam.yaw = 0.0


func _finish_race() -> void:
	race_state = "free"
	gate_armed = false
	var medal: Array = MEDALS[MEDALS.size() - 1]
	for m in MEDALS:
		if race_time <= m[0]:
			medal = m
			break
	var first := Game.races_won == 0
	var best := Game.record_time(race_time)
	Game.add_wood(medal[2])
	var text := "%s  %.2fs%s\n+%d WOOD" % [medal[1], race_time, "  NEW BEST" if best else "", medal[2]]
	if first:
		text += "\nHop out (E / EXIT) and build a fence"
	show_msg(text, 5.0)
	race_label.text = ""
	_update_cp_visuals()
	_refresh_hud()


func _cancel_race(reason: String) -> void:
	race_state = "free"
	car.frozen = false
	gate_armed = false
	race_label.text = ""
	_update_cp_visuals()
	show_msg(reason)


func _cp_pos(i: int) -> Vector3:
	if i < CHECKPOINTS.size():
		var c: Vector2 = CHECKPOINTS[i]
		return Vector3(c.x, 0, c.y)
	return GATE_POS


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _nearest_target() -> Dictionary:
	var best := {"type": "", "idx": -1, "d": INTERACT_RANGE}
	var pp := Vector2(player.global_position.x, player.global_position.z)
	var cd := _flat_dist(player.global_position, car.global_position)
	if cd < best.d + 1.0:
		best = {"type": "car", "idx": -1, "d": cd - 1.0}
	for i in range(FENCE_SEGMENTS.size()):
		if Game.fences_built[i]:
			continue
		var seg: Array = FENCE_SEGMENTS[i]
		var d := _seg_dist(pp, seg[0], seg[1])
		if d < best.d:
			best = {"type": "fence", "idx": i, "d": d}
	return best


func _handle_interact() -> void:
	if driving:
		if absf(car.forward_speed) > 8.0:
			show_msg("Slow down to hop out", 1.5)
			return
		if race_state != "free":
			_cancel_race("Race abandoned")
		_exit_car()
		return
	var t := _nearest_target()
	match t.type:
		"car":
			_enter_car()
		"fence":
			if Game.spend_wood(Game.FENCE_COST):
				Game.fences_built[t.idx] = true
				Game.save_game()
				_place_fence(t.idx, true)
				_refresh_hud()
				if Game.fences_done() >= Game.FENCE_COUNT:
					show_msg("BASE SECURED!\nGarages unlock in the next update", 5.0)
				else:
					show_msg("Fence built  %d/%d" % [Game.fences_done(), Game.FENCE_COUNT], 1.5)
			else:
				show_msg("Need %d wood - go race!" % Game.FENCE_COST, 2.0)


func _set_player_active(on: bool) -> void:
	player.visible = on
	player.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	player.collision_layer = 1 if on else 0
	player.collision_mask = 1 if on else 0
	if not on:
		player.global_position = Vector3(0, -50, 0)


func _exit_car() -> void:
	driving = false
	car.driver_active = false
	_set_player_active(true)
	player.global_position = car.global_position - car.global_transform.basis.x * 2.4 + Vector3(0, 0.1, 0)
	player.velocity = Vector3.ZERO
	cam.target = player
	cam.follow_heading = false
	cam.dist = 8.0
	cam.height = 6.0


func _enter_car() -> void:
	driving = true
	car.driver_active = true
	_set_player_active(false)
	cam.target = car
	cam.follow_heading = true
	cam.dist = 9.0
	cam.height = 4.2
