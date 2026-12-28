extends Node3D
## Circuit Survival v0.3: sunny toy town.
##   Race 3 rivals at the big RACE arch (drive into the start box) -> planks
##   by finishing place -> build ramps and boost pads (stop on a blue plate)
##   -> jump them for air-time bonus planks. Hop out with E (or HOP OUT),
##   walk back to the driver door to hop in.

const WorldScript := preload("res://scripts/world.gd")
const CarScript := preload("res://scripts/car.gd")
const PlayerScript := preload("res://scripts/player.gd")
const CamScript := preload("res://scripts/chase_camera.gd")
const TouchUIScript := preload("res://scripts/touch_ui.gd")
const MenuScript := preload("res://scripts/menu.gd")
var menu: CanvasLayer

const LAPS := 2
const REWARDS := [8, 5, 3, 2]
const PLACE_NAMES := ["1st", "2nd", "3rd", "4th"]
const HOME_SPAWN := Vector3(0, 0.05, -11)  # clear of the garage plates so the opening view is clean
const START_BOX := Rect2(-58, -42.5, 28.5, 14)   # x, z, w, d (on the road behind the line)
const GRID := [Vector2(-38, -33.4), Vector2(-38, -38.4), Vector2(-45, -33.5), Vector2(-45, -38.5)]  # last = player
const RIVALS := [["Rosie", Game.PINK, 0.9], ["Skye", Game.BLUE, 0.86], ["Minty", Game.MINT, 0.82]]
const PLATE_RADIUS := 3.2
const BUILD_HOLD := 0.5

var world: Node3D
var car: CharacterBody3D
var player: CharacterBody3D
var cam: Camera3D
var touch_ui: Control
var driving := true
var busy := false
var enter_armed := false

var rivals: Array = []      # CharacterBody3D
var racers: Array = []      # {car, idx, prog, done, time}
var race_state := "free"    # free | countdown | racing
var race_time := 0.0
var countdown := 0.0
var race_armed := true
var player_place := 0
var last_place := 0
var _park_timer := -1.0

var spots: Array = []       # see _add_spot
var garage: Array = []      # upgrade plates: {kind, pos, label, hold, armed}
var air_awarded := 0
var boosts_hit := 0
var bounces := 0
var turbos := 0
var drift_boosts := 0

var _t := 0.0
var _toast_timer := 0.0
var beacon: Node3D
var door_marker: MeshInstance3D
var compass: Control

var planks_label: Label
var race_label: Label
var big_label: Label
var lap_splits: Array[float] = []
var _lap_seen := 1
var _lap_start := 0.0
var _stuck_t := 0.0
var _off_t := 0.0
var _streaks: CPUParticles3D
var _rain: CPUParticles3D
var _results: Label
var toast_label: Label
var goal_label: Label
var help_label: Label
var speed_label: Label
var drift_label: Label
var drift_points := 0.0      # live (unbanked) points of the current drift
var drift_total := 0         # banked this race
var drift_best := 0
var apex_hits := 0
var zone_points := 0.0
## FLOW (0..1): builds while you drift and hit apexes, eases off slowly,
## drops a little on scrapes. Higher flow = faster car, golden scarf trail,
## warmer screen: opt-in intensity for players who keep the chain going.
var flow := 0.0
var smashes := 0
var prewarmed := 0
var flow_peak := 0.0
var flow_label: Label
var _zone_hint := -1
var _drift_time := 0.0
var _drift_live := false
var _apex_cd: Array[float] = []


func _ready() -> void:
	Quality.changed.connect(func(_l: int, n: String) -> void: toast("Graphics: " + n, 1.5))
	_build_environment()
	world = WorldScript.new()
	add_child(world)
	_build_home()

	car = CarScript.new()
	car.body_color = Color(1.0, 0.4, 0.12)
	car.world = world
	add_child(car)
	car.global_position = HOME_SPAWN
	car.crashed.connect(_on_crash)
	car.landed.connect(_on_landed)
	car.boosted.connect(_on_boost)
	car.bounced.connect(_on_bounce)
	car.turbo.connect(_on_turbo)
	car.drift_boost.connect(_on_drift_boost)
	car.mini_turbo.connect(_on_mini_turbo)

	for i in range(RIVALS.size()):
		var r: CharacterBody3D = CarScript.new()
		r.body_color = RIVALS[i][1]
		r.is_player = false
		r.world = world
		r.ai_skill = RIVALS[i][2]
		add_child(r)
		Game.label3d(r, RIVALS[i][0], Vector3(0, 2.3, 0), RIVALS[i][1].lightened(0.3), 40)
		rivals.append(r)
	_park_rivals()

	player = PlayerScript.new()
	add_child(player)
	_set_player_active(false)
	for r in rivals:
		r.obstacles = [car, player] + rivals

	cam = CamScript.new()
	cam.far = 1100.0
	cam.dist = 8.0
	cam.height = 3.4
	add_child(cam)
	cam.target = car
	cam.current = true
	cam.snap()
	_build_streaks()
	_build_grade()
	_build_rotate_hint()
	_prewarm_shaders()
	menu = MenuScript.new()
	add_child(menu)
	if not Game.skip_title:
		menu.show_title.call_deferred()

	door_marker = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.55
	tm.outer_radius = 0.7
	door_marker.mesh = tm
	door_marker.material_override = Game.flat(Color(1.0, 0.85, 0.3, 0.8))
	door_marker.visible = false
	add_child(door_marker)

	_build_beacon()
	_build_hud()
	Game.ramps.clear()
	Game.boosts.clear()
	Game.bouncers.clear()
	_define_spots()
	_build_garage()
	Game.planks_changed.connect(func(_p): _refresh_hud())
	Game.interact_requested.connect(_handle_interact)
	_refresh_hud()
	if Game.races_run == 0:
		toast("Drive to the big RACE arch to race!", 5.0)


# --- Environment & home ------------------------------------------------------

func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	# Hand-made night sky: deep violet zenith, pink city glow on the horizon,
	# stars and a haloed moon. Also feeds reflections on car paint.
	var sh := Shader.new()
	sh.code = """
shader_type sky;
// Golden-hour dusk: a low, soft sun, warm gold-peach horizon rising to rose
// and deep blue-violet, sun haze and long wispy clouds. Calm and warm.
float h2(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h2(i), h2(i + vec2(1, 0)), f.x), mix(h2(i + vec2(0, 1)), h2(i + vec2(1, 1)), f.x), f.y); }
void sky() {
	vec3 d = EYEDIR;
	float h = d.y;
	vec3 sd = normalize(vec3(0.55, 0.5, -0.45));
	float sdot = max(dot(d, sd), 0.0);
	vec3 hor = vec3(0.8, 0.82, 0.84);   // hazy city horizon
	vec3 low = vec3(0.68, 0.76, 0.86);
	vec3 mid = vec3(0.48, 0.63, 0.84);
	vec3 top = vec3(0.26, 0.44, 0.74);
	vec3 col = mix(hor, low, smoothstep(0.0, 0.1, h));
	col = mix(col, mid, smoothstep(0.08, 0.32, h));
	col = mix(col, top, smoothstep(0.3, 0.9, h));
	col *= 0.95 + 0.15 * pow(sdot, 3.0);                        // brighter toward the sun
	col += vec3(1.0, 0.95, 0.85) * pow(sdot, 12.0) * 0.15;       // sun haze
	col += vec3(1.0, 0.85, 0.6) * pow(sdot, 200.0) * 1.5;     // glow
	col += vec3(1.0, 0.95, 0.85) * smoothstep(0.9993, 0.9997, sdot) * 4.0;  // disc
	if (!AT_CUBEMAP_PASS && h > 0.02) {
		vec2 cp = d.xz / (h + 0.15) * vec2(1.2, 4.0);
		float cl = smoothstep(0.55, 0.85, vn(cp * 1.3 + vec2(TIME * 0.01, 0.0)) * 0.7 + vn(cp * 4.0) * 0.3);
		vec3 cc = mix(vec3(0.9, 0.92, 0.95), vec3(1.0, 0.98, 0.94), pow(sdot, 4.0));
		col = mix(col, cc, cl * 0.55 * smoothstep(0.02, 0.12, h) * (1.0 - smoothstep(0.35, 0.7, h)));
	}
	if (h < 0.0) col = mix(hor * 0.8, vec3(0.35, 0.35, 0.36), smoothstep(0.0, -0.25, h));
	COLOR = col;
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	sky.sky_material = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.72, 0.82)
	env.ambient_light_energy = 0.8
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	# Crisp, not hazy: tight glow on genuinely bright things only.
	env.glow_intensity = 0.3
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.5
	env.set_glow_level(1, 0.45)
	env.set_glow_level(3, 0.55)
	env.set_glow_level(5, 0.12)
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.fog_enabled = true
	env.fog_light_color = Color(0.74, 0.78, 0.84)
	env.fog_density = 0.0026  # city air: distant blocks fade blue-grey
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.05
	env.adjustment_saturation = 0.92
	env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var moon := DirectionalLight3D.new()
	moon.light_color = Color(1.0, 0.94, 0.84)  # afternoon sun
	moon.light_energy = 1.2
	moon.rotation_degrees = Vector3(-35, 125, 0)
	# No real-time shadows: cars carry blob shadows and the night scene reads
	# through neon and fake light pools instead (huge win on web/mobile).
	moon.shadow_enabled = false
	add_child(moon)


func _static_box(parent: Node3D, size: Vector3, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.position = pos
	body.add_child(cs)
	parent.add_child(body)


func _build_home() -> void:
	var home := Node3D.new()
	home.position = Vector3(0, 0, 14)
	add_child(home)
	var wall := Game.mat(Color(1.0, 0.93, 0.8))
	Game.box(home, Vector3(14, 5, 8), Vector3(0, 2.5, 0), wall, true)
	var roof := PrismMesh.new()
	roof.size = Vector3(15.5, 3.4, 9.5)
	var r := MeshInstance3D.new()
	r.mesh = roof
	r.material_override = Game.mat(Color(0.95, 0.42, 0.38))
	r.position = Vector3(0, 6.7, 0)
	r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	home.add_child(r)
	# Garage door with stripes, front door, window, chimney
	Game.box(home, Vector3(6, 3.6, 0.15), Vector3(-2.5, 1.8, -4.05), Game.mat(Color(0.98, 0.98, 0.98)))
	for i in range(4):
		Game.box(home, Vector3(6, 0.08, 0.2), Vector3(-2.5, 0.6 + i * 0.85, -4.1), Game.mat(Color(0.8, 0.8, 0.85)))
	Game.box(home, Vector3(1.6, 2.8, 0.15), Vector3(3.5, 1.4, -4.05), Game.mat(Game.BLUE))
	Game.sphere(home, 0.1, Vector3(4.0, 1.4, -4.15), Game.mat(Game.YELLOW))
	Game.box(home, Vector3(1.6, 1.4, 0.12), Vector3(5.6, 3.3, -4.05), Game.mat(Color(0.6, 0.85, 1.0), 0.2))
	Game.box(home, Vector3(1.0, 2.2, 1.0), Vector3(4.5, 8.2, 1.5), Game.mat(Color(0.85, 0.5, 0.4)), true)
	_static_box(home, Vector3(14, 5, 8), Vector3(0, 2.5, 0))
	Game.box(home, Vector3(14.3, 0.15, 0.15), Vector3(0, 5.05, -4.1), Game.glow(Color(1.0, 0.35, 0.7), 3.0))
	Game.box(home, Vector3(6.4, 0.12, 0.12), Vector3(-2.5, 3.7, -4.15), Game.glow(Color(0.3, 1.0, 1.0), 3.0))
	Game.bake(home)
	# Bushes with flowers along the front of the house
	var flower_cols := [Game.PINK, Game.YELLOW, Color(1, 1, 1), Game.PURPLE]
	for i in range(18):
		var x := -14.0 + i * (28.0 / 17.0)
		if absf(x) < 6.0:
			continue
		Game.sphere(self, 0.9, Vector3(x, 0.6, 9.2), Game.mat(Color(0.35, 0.72, 0.35)), true, 0.8)
		Game.sphere(self, 0.25, Vector3(x + 0.3, 1.25, 8.8), Game.mat(flower_cols[i % 4]))
	# Mailbox by the driveway
	Game.cylinder(self, 0.08, 0.08, 1.2, Vector3(6.5, 0.6, -30), Game.mat(Color(0.9, 0.9, 0.9)))
	Game.box(self, Vector3(0.5, 0.45, 0.8), Vector3(6.5, 1.35, -30), Game.mat(Game.BLUE), true)
	# Stunt park sign west of the yard
	for z in [-2.5, 4.5]:
		Game.cylinder(self, 0.15, 0.15, 4.4, Vector3(-20, 2.2, z), Game.mat(Color(1, 1, 1)), true)
	Game.box(self, Vector3(0.3, 1.6, 7.6), Vector3(-20, 4.4, 1), Game.glow(Game.YELLOW, 1.4), true)
	for face in [-1.0, 1.0]:
		var t := Label3D.new()
		t.text = "STUNT PARK"
		t.font_size = 80
		t.pixel_size = 0.01
		t.outline_size = 0
		t.modulate = Color(0.35, 0.25, 0.55)
		t.position = Vector3(-20 + 0.17 * face, 4.4, 1)
		t.rotation_degrees = Vector3(0, 90.0 * face, 0)
		add_child(t)


func _build_beacon() -> void:
	beacon = Node3D.new()
	beacon.position = Vector3(START_BOX.position.x + START_BOX.size.x * 0.5, 0, START_BOX.position.y + START_BOX.size.y * 0.5)
	add_child(beacon)
	# Start box outline on the road
	var col := Color(1.0, 0.45, 0.6, 0.7)
	var w := START_BOX.size.x
	var d := START_BOX.size.y
	for z in [-d * 0.5, d * 0.5]:
		Game.box(beacon, Vector3(w, 0.03, 0.5), Vector3(0, 0.07, z), Game.flat(col))
	for x in [-w * 0.5, w * 0.5]:
		Game.box(beacon, Vector3(0.5, 0.03, d), Vector3(x, 0.07, 0), Game.flat(col))
	Game.cylinder(beacon, 2.2, 2.2, 60.0, Vector3(0, 30, 0), Game.flat(Color(1.0, 0.5, 0.7, 0.2)), false, 24)
	var tag := Game.label3d(beacon, "RACE", Vector3(0, 12, 0), Color(1, 0.55, 0.7), 160)
	tag.name = "Tag"


# --- Build spots -------------------------------------------------------------

func _define_spots() -> void:
	var west := Vector3(-1, 0, 0)
	_add_spot("boost_park", "boost", Vector3(-30, 0, 5), west, 5.0, 0.0, 5.0, 2)
	_add_spot("bounce_park", "bounce", Vector3(-40, 0, -10), west, 5.0, 0.0, 5.0, 4)
	_add_spot("ramp_small", "ramp", Vector3(-45, 0, 5), west, 8.0, 2.0, 6.0, 3)
	_add_spot("ramp_big", "ramp", Vector3(-82, 0, 5), west, 12.0, 4.0, 7.0, 6)
	_add_spot("boost_track", "boost", Vector3(22, 0, -38.6), Vector3(1, 0, 0), 5.0, 0.0, 9.0, 4)
	# Track pieces: rivals get no turbo off these, you do.
	var i: int = world.nearest_index(Vector3(215, 0, -120))
	_add_spot("jump_track", "ramp", world.point_at(i), world.tangent_at(i), 10.0, 1.5, 13.0, 8)
	i = world.nearest_index(Vector3(-10, 0, -365))
	_add_spot("jump_track2", "ramp", world.point_at(i), world.tangent_at(i), 10.0, 1.6, 13.0, 7)
	i = world.nearest_index(Vector3(-266, 0, -90))
	_add_spot("boost_track2", "boost", world.point_at(i), world.tangent_at(i), 5.0, 0.0, 9.0, 5)


func spot(id: String) -> Dictionary:
	for s in spots:
		if s.id == id:
			return s
	return {}


func _add_spot(id: String, kind: String, pos: Vector3, dir: Vector3, length: float, height: float, width: float, cost: int) -> void:
	dir = Vector3(dir.x, 0, dir.z).normalized()
	var s := {
		"id": id, "kind": kind, "pos": pos, "dir": dir, "length": length, "height": height,
		"width": width, "cost": cost, "hold": 0.0, "built": false,
		"plate": pos - dir * (length * 0.5 + 3.5) if kind == "ramp" else pos,
	}
	s["ghost"] = _make_piece(s, true)
	var plate := Node3D.new()
	plate.position = s.plate
	add_child(plate)
	var ring := Game.cylinder(plate, PLATE_RADIUS, PLATE_RADIUS, 0.04, Vector3(0, 0.08, 0), Game.flat(Color(0.35, 0.6, 1.0, 0.5)), false, 32)
	ring.name = "Ring"
	s["plate_node"] = plate
	s["label"] = Game.label3d(self, "", pos + Vector3(0, height + 3.0, 0), Color(1, 1, 1), 56)
	spots.append(s)
	if Game.built.has(id):
		_complete_spot(s, false)
	_refresh_spot_label(s)


func _make_piece(s: Dictionary, ghost: bool) -> Node3D:
	var root := Node3D.new()
	root.position = s.pos
	var d: Vector3 = s.dir
	add_child(root)
	if s.kind == "ramp":
		root.rotation.y = atan2(-d.z, d.x)  # local +x = up-slope
		var pm := PrismMesh.new()
		pm.left_to_right = 1.0
		pm.size = Vector3(s.length, s.height, s.width)
		var mi := MeshInstance3D.new()
		mi.mesh = pm
		mi.position = Vector3(0, s.height * 0.5, 0)
		root.add_child(mi)
		if ghost:
			mi.material_override = Game.flat(Color(0.4, 0.65, 1.0, 0.2))
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mi.material_override = Game.mat(Game.WOOD, 0.8)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			var slope_len: float = sqrt(s.length * s.length + s.height * s.height)
			var ang: float = atan2(s.height, s.length)
			for k in range(3):
				var f := (k + 1) / 4.0
				var stripe := Game.box(root, Vector3(0.5, 0.06, s.width * 0.9), Vector3(-s.length * 0.5 + s.length * f, s.height * f + 0.03, 0), Game.mat(Game.YELLOW))
				stripe.rotation.z = ang
			for z in [-s.width * 0.5, s.width * 0.5]:
				var rail := Game.box(root, Vector3(slope_len, 0.3, 0.3), Vector3(0, s.height * 0.5 + 0.15, z), Game.mat(Game.ORANGE), true)
				rail.rotation.z = ang
			# Solid back face so you can't drive through it the wrong way.
			# Kept low so a car's nose never clips it while riding up to the lip.
			var wall_h: float = maxf(s.height * 0.5, 0.2)
			_static_box(root, Vector3(0.4, wall_h, s.width), Vector3(s.length * 0.5 + 0.6, wall_h * 0.5, 0))
	else:
		root.rotation.y = atan2(-d.x, -d.z)  # local -z = forward
		var pm2 := PlaneMesh.new()
		pm2.size = Vector2(s.width, s.length)
		var mi2 := MeshInstance3D.new()
		mi2.mesh = pm2
		mi2.position = Vector3(0, 0.07, 0)
		root.add_child(mi2)
		if ghost:
			mi2.material_override = Game.flat(Color(0.4, 0.65, 1.0, 0.2))
		elif s.kind == "bounce":
			mi2.visible = false
			var r: float = minf(s.width, s.length) * 0.5
			Game.cylinder(root, r, r + 0.2, 0.5, Vector3(0, 0.25, 0), Game.mat(Game.PINK, 0.5), true, 24)
			Game.cylinder(root, r * 0.75, r * 0.75, 0.52, Vector3(0, 0.27, 0), Game.mat(Color(1, 0.75, 0.85), 0.5), false, 24)
			for k in range(6):
				var a := k * TAU / 6.0
				Game.sphere(root, 0.22, Vector3(cos(a) * r * 0.88, 0.5, sin(a) * r * 0.88), Game.mat(Color(1, 1, 1)))
		else:
			var sh := Shader.new()
			sh.code = """
shader_type spatial;
render_mode unshaded;
void fragment() {
	float c = fract(UV.y * 3.0 + abs(UV.x - 0.5) * 1.6 + TIME * 2.0);
	vec3 col = mix(vec3(1.0, 0.5, 0.2), vec3(1.0, 0.92, 0.4), step(0.5, c));
	float edge = step(0.44, abs(UV.x - 0.5)) + step(0.46, abs(UV.y - 0.5));
	ALBEDO = pow(mix(col, vec3(1.0), clamp(edge, 0.0, 1.0)), vec3(2.2));
}
"""
			var m := ShaderMaterial.new()
			m.shader = sh
			mi2.material_override = m
	if not ghost:
		Game.bake(root)
	return root


func _refresh_spot_label(s: Dictionary) -> void:
	var l: Label3D = s.label
	if s.built:
		l.visible = false
		return
	var what: String = {"ramp": "RAMP", "boost": "BOOST", "bounce": "BOUNCE PAD"}[s.kind]
	if s.id == "ramp_big":
		what = "BIG RAMP"
	elif s.id.begins_with("jump_track"):
		what = "TRACK JUMP"
	elif s.id.begins_with("boost_track"):
		what = "TRACK BOOST"
	l.text = "%s\n%d planks" % [what, s.cost]
	l.modulate = Color(1, 1, 1) if Game.planks >= s.cost else Color(1, 0.85, 0.85, 0.75)


func _complete_spot(s: Dictionary, animate: bool) -> void:
	s.built = true
	Game.built[s.id] = true
	s.ghost.visible = false
	s.plate_node.visible = false
	var piece := _make_piece(s, false)
	s["node"] = piece
	if s.kind == "ramp":
		Game.ramps.append({"pos": s.pos, "dir": s.dir, "length": s.length, "height": s.height, "width": s.width})
	elif s.kind == "bounce":
		Game.bouncers.append({"pos": s.pos, "dir": s.dir, "length": s.length, "width": s.width})
	else:
		Game.boosts.append({"pos": s.pos, "dir": s.dir, "length": s.length, "width": s.width})
	_refresh_spot_label(s)
	if animate:
		Game.save_game()
		piece.scale = Vector3(0.05, 0.05, 0.05)
		var tw := create_tween()
		tw.tween_property(piece, "scale", Vector3.ONE, 0.55).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_confetti(s.pos + Vector3(0, s.height + 1.0, 0))
		Sfx.play("pop")
		cam.shake = 0.35
		_refresh_hud()


func try_build(s: Dictionary) -> bool:
	if s.built or not Game.spend_planks(s.cost):
		return false
	s.built = true  # reserve now; the piece pops in when the planks land
	s.plate_node.visible = false
	var from: Vector3 = (car.global_position if driving else player.global_position) + Vector3.UP * 1.5
	for k in range(mini(s.cost, 6)):
		get_tree().create_timer(k * 0.06).timeout.connect(func() -> void:
			_fly(from, s.pos + Vector3(randf_range(-1, 1), 0.5, randf_range(-1, 1)), 0.45, 4.0))
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		_complete_spot(s, true)
		toast("%s built!" % {"ramp": "Ramp", "boost": "Boost pad", "bounce": "Bounce pad"}[s.kind], 2.0))
	return true


# --- Garage upgrades (yard plates in front of the house) -----------------------

const GARAGE_INFO := {
	"engine": ["ENGINE", Color(1.0, 0.55, 0.2), Vector3(-9, 0, 3)],
	"tyres": ["TYRES", Color(0.3, 0.95, 1.0), Vector3(-3, 0, 3)],
	"nitro": ["NITRO", Color(1.0, 0.35, 0.75), Vector3(3, 0, 3)],
}


func _upgrade_total() -> int:
	return Game.upgrades.engine + Game.upgrades.tyres + Game.upgrades.nitro


func _cheapest_upgrade() -> int:
	var best := 0
	for k in Game.UPGRADES:
		var lvl: int = Game.upgrades[k]
		if lvl < Game.UPGRADE_COSTS.size():
			var c: int = Game.UPGRADE_COSTS[lvl]
			best = c if best == 0 else mini(best, c)
	return best


func _build_garage() -> void:
	var sign := Game.label3d(self, "GARAGE", Vector3(-2.5, 5.6, 8.9), Color(1.0, 0.4, 0.75), 120)
	sign.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sign.rotation_degrees = Vector3(0, 180, 0)
	for k in Game.UPGRADES:
		var info: Array = GARAGE_INFO[k]
		var plate := Node3D.new()
		plate.position = info[2]
		add_child(plate)
		var ring := Game.cylinder(plate, 2.4, 2.4, 0.04, Vector3(0, 0.08, 0), Game.glow(info[1], 1.2, 0.55), false, 32)
		ring.name = "Ring"
		var g := {"kind": k, "pos": info[2], "node": plate, "hold": 0.0, "armed": true,
			"label": Game.label3d(self, "", info[2] + Vector3(0, 2.6, 0), info[1].lightened(0.3), 44)}
		garage.append(g)
		_refresh_garage_label(g)
	_apply_upgrades()


func _refresh_garage_label(g: Dictionary) -> void:
	var lvl: int = Game.upgrades[g.kind]
	var l: Label3D = g.label
	if lvl >= Game.UPGRADE_COSTS.size():
		l.text = "%s MAX" % GARAGE_INFO[g.kind][0]
	else:
		l.text = "%s %d/3\n%d planks" % [GARAGE_INFO[g.kind][0], lvl, Game.UPGRADE_COSTS[lvl]]
	l.modulate.a = 1.0 if lvl >= Game.UPGRADE_COSTS.size() or Game.planks >= Game.UPGRADE_COSTS[lvl] else 0.6


func _apply_upgrades() -> void:
	car.apply_upgrades(Game.upgrades.engine, Game.upgrades.tyres, Game.upgrades.nitro)


func try_upgrade(kind: String) -> bool:
	var lvl: int = Game.upgrades[kind]
	if lvl >= Game.UPGRADE_COSTS.size() or not Game.spend_planks(Game.UPGRADE_COSTS[lvl]):
		return false
	Game.upgrades[kind] = lvl + 1
	Game.save_game()
	_apply_upgrades()
	var g: Dictionary = {}
	for x in garage:
		if x.kind == kind:
			g = x
	_fly(car.global_position + Vector3.UP * 1.5, g.pos + Vector3.UP, 0.4, 3.0)
	_confetti(g.pos + Vector3(0, 1.5, 0))
	Sfx.play("pop")
	toast("%s upgraded to level %d!" % [GARAGE_INFO[kind][0], lvl + 1], 2.0)
	_refresh_hud()
	return true


func _update_garage(dt: float) -> void:
	for g in garage:
		g.node.get_node("Ring").scale = Vector3.ONE * (1.0 + 0.04 * sin(_t * 3.0))
		var p: Vector3 = car.global_position if driving else player.global_position
		var on: bool = not busy and race_state == "free" and _flat_dist(p, g.pos) < 2.4 \
			and (not driving or absf(car.forward_speed) < 3.0)
		if not on:
			g.hold = 0.0
			g.armed = true
			continue
		if not g.armed:
			continue
		var lvl: int = Game.upgrades[g.kind]
		if lvl >= Game.UPGRADE_COSTS.size():
			continue
		if Game.planks < Game.UPGRADE_COSTS[lvl]:
			g.armed = false
			toast("Need %d more planks - go race!" % (Game.UPGRADE_COSTS[lvl] - Game.planks), 2.0)
			Sfx.play("nope")
			continue
		g.hold += dt
		if g.hold >= BUILD_HOLD:
			g.armed = false  # one level per visit: drive off and back for the next
			try_upgrade(g.kind)


func _update_spots(dt: float) -> void:
	for s in spots:
		if s.built:
			continue
		s.plate_node.get_node("Ring").scale = Vector3.ONE * (1.0 + 0.05 * sin(_t * 4.0))
		var on := false
		if busy:
			on = false
		elif driving:
			on = _flat_dist(car.global_position, s.plate) < PLATE_RADIUS and absf(car.forward_speed) < 3.0
		else:
			on = _flat_dist(player.global_position, s.plate) < PLATE_RADIUS
		if on and race_state == "free":
			if Game.planks >= s.cost:
				s.hold += dt
				if s.hold >= BUILD_HOLD:
					s.hold = 0.0
					try_build(s)
			elif s.hold == 0.0:
				s.hold = -1.0
				toast("Need %d more planks - go race!" % (s.cost - Game.planks), 2.0)
				Sfx.play("nope")
		elif not on:
			s.hold = 0.0


func _confetti(at: Vector3) -> void:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = 70
	p.lifetime = 1.6
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = 6.0
	p.initial_velocity_max = 12.0
	p.gravity = Vector3(0, -12, 0)
	p.angular_velocity_min = -400
	p.angular_velocity_max = 400
	var q := BoxMesh.new()
	q.size = Vector3(0.25, 0.04, 0.18)
	p.mesh = q
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	p.material_override = m
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.25, 0.5, 0.75, 1.0])
	g.colors = PackedColorArray([Game.PINK, Game.YELLOW, Game.MINT, Game.BLUE, Game.ORANGE])
	p.color_initial_ramp = g
	p.position = at
	add_child(p)
	p.emitting = true
	get_tree().create_timer(2.0).timeout.connect(p.queue_free)


func _fly(from: Vector3, to: Vector3, dur: float, arc: float) -> void:
	var piece := Game.box(self, Vector3(0.9, 0.18, 0.35), from, Game.mat(Game.WOOD))
	piece.rotation = Vector3(randf() * 0.6, randf() * TAU, randf() * 0.6)
	var step := func(t: float) -> void:
		piece.global_position = from.lerp(to, t) + Vector3.UP * arc * 4.0 * t * (1.0 - t)
		piece.rotation.x += 0.2
	var tw := create_tween()
	tw.tween_method(step, 0.0, 1.0, dur)
	tw.tween_callback(piece.queue_free)


# --- Racing ------------------------------------------------------------------

func _grid_xform(slot: int) -> Transform3D:
	var g: Vector2 = GRID[slot]
	return Transform3D(Basis(Vector3.UP, -PI / 2), Vector3(g.x, 0.05, g.y))  # facing +x


func _park_rivals() -> void:
	for i in range(rivals.size()):
		var r: CharacterBody3D = rivals[i]
		r.global_transform = _grid_xform(i)
		r.velocity = Vector3.ZERO
		r.frozen = true
		r.ai_idx = -1


func _in_start_box(p: Vector3) -> bool:
	return START_BOX.has_point(Vector2(p.x, p.z))


func start_race() -> void:
	race_state = "countdown"
	countdown = 3.0
	race_time = 0.0
	race_armed = false
	_park_timer = -1.0
	_park_rivals()
	car.global_transform = _grid_xform(GRID.size() - 1)
	car.velocity = Vector3.ZERO
	car.frozen = true
	cam.yaw = car.rotation.y
	cam.snap()
	racers.clear()
	for c in [car] + rivals:
		var idx: int = world.nearest_index(c.global_position)
		racers.append({"car": c, "idx": idx, "prog": float(_wrap(idx - world.start_idx)), "done": false, "time": 0.0})


func _wrap(d: int) -> int:
	var n: int = world.loop.size()
	if d > n / 2:
		d -= n
	elif d < -n / 2:
		d += n
	return d


func _go() -> void:
	race_state = "racing"
	drift_total = 0
	lap_splits.clear()
	_lap_seen = 1
	_lap_start = 0.0
	car.frozen = false
	for r in rivals:
		r.frozen = false
	Sfx.play("go")
	big_label.text = "GO!"
	big_label.modulate.a = 1.0
	create_tween().tween_property(big_label, "modulate:a", 0.0, 0.8).set_delay(0.4)


func _update_progress() -> void:
	var n: int = world.loop.size()
	for rc in racers:
		var c: CharacterBody3D = rc.car
		var idx: int = world.nearest_index(c.global_position, rc.idx)
		if c.global_position.distance_to(world.point_at(idx)) > 25.0:
			idx = world.nearest_index(c.global_position)
		rc.prog += _wrap(idx - rc.idx)
		rc.idx = idx
		if not rc.done and rc.prog >= LAPS * n:
			rc.done = true
			rc.time = race_time
	# Rubber-band rivals toward the player so races stay close.
	var me: Dictionary = racers[0]
	for k in range(1, racers.size()):
		var rc2: Dictionary = racers[k]
		var gap: float = (me.prog - rc2.prog) * 2.0  # metres, + = player ahead
		rc2.car.ai_skill = RIVALS[k - 1][2] * (1.0 + 0.022 * _upgrade_total()) * (1.0 + clampf(gap / 220.0, -0.12, 0.12))


func place_of(rc: Dictionary) -> int:
	var place := 1
	for o in racers:
		if o == rc:
			continue
		if o.done and (not rc.done or o.time < rc.time):
			place += 1
		elif not o.done and not rc.done and o.prog > rc.prog:
			place += 1
	return place


func _finish_race() -> void:
	race_state = "free"
	var place := place_of(racers[0])
	player_place = place
	last_place = place
	var reward: int = REWARDS[place - 1]
	var drift_bonus := mini(drift_total / 2500, 6)
	reward += drift_bonus
	var best := Game.record_race(place, race_time)
	Game.add_planks(reward)
	big_label.text = PLACE_NAMES[place - 1] + "!"
	big_label.modulate.a = 1.0
	create_tween().tween_property(big_label, "modulate:a", 0.0, 1.0).set_delay(1.6)
	toast("+%d planks (drift score %d = +%d)%s" % [reward, drift_total, drift_bonus, "  best time!" if best else ""], 4.5)
	Sfx.play("fanfare" if place <= 2 else "chime")
	if place == 1:
		_confetti(car.global_position + Vector3(0, 3, 0))
	_show_results()
	_park_timer = 3.0


## Signature look: indigo shadows / peach highlights split-tone, a soft
## vignette, faint film grain and a whisper of chromatic fringe at the edges.
## One full-screen pass, HIGH/ULTRA only.
var _grade: CanvasLayer
var _grade_mat: ShaderMaterial
var _blur := 0.0


## Landscape only: in portrait (phone browser held upright) cover the screen
## with a "rotate" card and pause the game until the phone is turned.
var rotate_hint: CanvasLayer
var _rotate_paused := false


func _build_rotate_hint() -> void:
	rotate_hint = CanvasLayer.new()
	rotate_hint.layer = 120
	rotate_hint.process_mode = Node.PROCESS_MODE_ALWAYS
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.09, 0.11)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	rotate_hint.add_child(bg)
	var lbl := Label.new()
	lbl.text = "Turn your phone sideways\\n\\nCircuit Survival plays in landscape"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 40)
	lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(lbl)
	add_child(rotate_hint)
	get_viewport().size_changed.connect(_check_orientation)
	_check_orientation()


func is_portrait() -> bool:
	var s := get_viewport().get_visible_rect().size
	return s.y > s.x * 1.05


func _check_orientation() -> void:
	var portrait := is_portrait()
	rotate_hint.visible = portrait
	if portrait and not get_tree().paused:
		get_tree().paused = true
		_rotate_paused = true
	elif not portrait and _rotate_paused:
		get_tree().paused = false
		_rotate_paused = false


## Startup stutter fix: every shader compiles the first time something using
## it is drawn. Draw a tiny sample of every material (instanced and plain
## variants) right in front of the camera for a few frames behind the title
## screen, so nothing compiles mid-race.
func _prewarm_shaders() -> void:
	car._update_trail(false)
	car._lay_skids(true)
	car._lay_skids(false)
	world.prewarm_debris()
	var plain := {}
	var inst := {}
	var stack: Array = [self]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		var mats: Array = []
		if nd is GeometryInstance3D and nd.material_override:
			mats.append(nd.material_override)
		if nd is MeshInstance3D and nd.mesh and not (nd.mesh is ImmediateMesh):
			for si in range(nd.mesh.get_surface_count()):
				var sm: Material = nd.get_active_material(si)
				if sm:
					mats.append(sm)
		var instanced: bool = nd is MultiMeshInstance3D or nd is CPUParticles3D
		for m in mats:
			var mm: Material = m
			while mm != null:
				(inst if instanced else plain)[mm] = true
				mm = mm.next_pass
	var holder := Node3D.new()
	holder.position = Vector3(0, 0, -1.6)
	cam.add_child(holder)
	var q := QuadMesh.new()
	q.size = Vector2(0.04, 0.04)
	var i := 0
	for m in plain.keys():
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.material_override = m
		mi.position = Vector3((i % 20) * 0.05 - 0.5, (i / 20) * 0.05 - 0.3, 0)
		holder.add_child(mi)
		i += 1
	for m in inst.keys():
		var mmm := MultiMesh.new()
		mmm.transform_format = MultiMesh.TRANSFORM_3D
		mmm.use_custom_data = true
		mmm.use_colors = true
		mmm.mesh = q
		mmm.instance_count = 1
		mmm.set_instance_transform(0, Transform3D(Basis(), Vector3((i % 20) * 0.05 - 0.5, (i / 20) * 0.05 - 0.3, 0)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mmm
		mmi.material_override = m
		holder.add_child(mmi)
		i += 1
	prewarmed = i
	get_tree().create_timer(0.25).timeout.connect(holder.queue_free)


func _build_grade() -> void:
	_grade = CanvasLayer.new()
	_grade.layer = -1
	add_child(_grade)
	var rect := ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform float blur = 0.0;
void fragment() {
	// Low-res look: sample on a coarse ~480-line pixel grid.
	vec2 px = vec2(480.0 * SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x, 480.0);
	vec2 uv = (floor(SCREEN_UV * px) + 0.5) / px;
	vec2 d = uv - 0.5;
	float r2 = dot(d, d);
	vec2 off = d * r2 * (blur * 0.03);
	vec3 c = vec3(texture(screen_tex, uv + off).r, texture(screen_tex, uv).g, texture(screen_tex, uv - off).b);
	if (blur > 0.01) {
		// Speed blur: radial smear toward the edges when boosting / flat out.
		vec3 acc = c;
		for (int i = 1; i <= 5; i++) {
			acc += texture(screen_tex, uv - d * float(i) * blur * 0.018 * smoothstep(0.02, 0.2, r2)).rgb;
		}
		c = acc / 6.0;
	}
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c *= mix(vec3(0.97, 0.98, 1.03), vec3(1.03, 1.0, 0.96), smoothstep(0.08, 0.7, l));
	c *= 1.0 - smoothstep(0.15, 0.6, r2) * 0.25;
	float g = fract(sin(dot(floor(uv * vec2(960.0, 540.0)) + floor(TIME * 24.0) * 7.31, vec2(12.9898, 78.233))) * 43758.5453);
	c += (g - 0.5) * 0.012;
	COLOR = vec4(c, 1.0);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	rect.material = m
	_grade_mat = m
	_grade.add_child(rect)
	Quality.changed.connect(func(_l: int, _n: String) -> void: _grade.visible = Quality.level >= 2)
	_grade.visible = Quality.level >= 2


func _build_streaks() -> void:
	# Thin light streaks rushing past the lens at speed: one draw call.
	_streaks = CPUParticles3D.new()
	_streaks.amount = 36
	_streaks.lifetime = 0.4
	_streaks.local_coords = true
	_streaks.emitting = false
	_streaks.position = Vector3(0, 0, -26)
	_streaks.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	_streaks.emission_ring_axis = Vector3(0, 0, 1)
	_streaks.emission_ring_radius = 9.0
	_streaks.emission_ring_inner_radius = 4.5
	_streaks.emission_ring_height = 4.0
	_streaks.direction = Vector3(0, 0, 1)
	_streaks.spread = 0.0
	_streaks.gravity = Vector3.ZERO
	_streaks.initial_velocity_min = 55.0
	_streaks.initial_velocity_max = 70.0
	var m := BoxMesh.new()
	m.size = Vector3(0.035, 0.035, 2.6)
	_streaks.mesh = m
	_streaks.material_override = Game.glow(Color(0.75, 0.9, 1.0), 1.2, 0.28)
	cam.add_child(_streaks)
	# Glowing golden motes drifting slowly through the air (Journey-style
	# wonder dust). World-space so you fly through them; scaled by tier.
	_rain = CPUParticles3D.new()
	_rain.amount = 140
	_rain.lifetime = 5.0
	_rain.local_coords = false
	_rain.position = Vector3(0, 1.5, -18)
	_rain.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_rain.emission_box_extents = Vector3(26, 6, 26)
	_rain.direction = Vector3(0.3, 1, 0)
	_rain.spread = 60.0
	_rain.gravity = Vector3(0.15, 0.05, 0)
	_rain.initial_velocity_min = 0.2
	_rain.initial_velocity_max = 0.8
	_rain.scale_amount_min = 0.5
	_rain.scale_amount_max = 1.4
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0))
	sc.add_point(Vector2(0.2, 1))
	sc.add_point(Vector2(0.8, 1))
	sc.add_point(Vector2(1, 0))
	_rain.scale_amount_curve = sc
	var drop := SphereMesh.new()
	drop.radius = 0.06
	drop.height = 0.12
	drop.radial_segments = 6
	drop.rings = 3
	_rain.mesh = drop
	_rain.material_override = Game.glow(Color(1.0, 0.8, 0.45), 3.0)
	cam.add_child(_rain)
	Quality.changed.connect(func(_l: int, _n: String) -> void: _apply_rain())
	_apply_rain()


func _apply_rain() -> void:
	_rain.emitting = false  # daytime: no floating motes
	_rain.amount = 140 if Quality.level >= 2 else 60


func drift_mult() -> int:
	return mini(1 + int(_drift_time / 1.5), 5)


## Drift scoring: points flow while you hold a drift (more for speed and
## angle), the multiplier climbs the longer you chain it, a wall hit loses the
## lot. Drifting over a corner's inside-line apex pad pays a boost + bonus.
func _update_drift(dt: float, speed: float) -> void:
	if _apex_cd.size() != world.apexes.size():
		_apex_cd.resize(world.apexes.size())
		_apex_cd.fill(0.0)
	for i in range(_apex_cd.size()):
		_apex_cd[i] = maxf(0.0, _apex_cd[i] - dt)
	var on: bool = driving and car.drifting and speed > 8.0
	if on:
		if not _drift_live:
			_drift_live = true
			drift_points = 0.0
			_drift_time = 0.0
		_drift_time += dt
		var hv := Vector3(car.velocity.x, 0, car.velocity.z)
		var slip := 0.0
		if hv.length() > 1.0:
			slip = absf((-car.global_transform.basis.z).signed_angle_to(hv, Vector3.UP))
		var zone: bool = world.in_drift_zone(world.nearest_index(car.global_position))
		var gain: float = dt * speed * (2.0 + slip * 8.0) * drift_mult() * (2.0 if zone else 1.0)
		drift_points += gain
		if zone:
			zone_points += gain
		for i in range(world.apexes.size()):
			var ap: Vector3 = world.apexes[i][0]
			if _apex_cd[i] <= 0.0 and _flat_dist(car.global_position, ap) < 3.4:
				_apex_cd[i] = 5.0
				apex_hits += 1
				flow = minf(1.0, flow + 0.15)
				drift_points += 250.0 * drift_mult()
				car.boost_time = maxf(car.boost_time, 1.2 * car.nitro)
				Sfx.play("turbo", -4.0)
				toast("APEX BOOST  +%d" % (250 * drift_mult()), 1.2)
		drift_label.text = "DRIFT  %d   x%d%s" % [int(drift_points), drift_mult(), "   ZONE x2" if zone else ""]
		drift_label.modulate = Color(1, 1, 1, 1)
		drift_label.scale = Vector2.ONE
	elif _drift_live:
		_drift_live = false
		var pts := int(drift_points)
		if race_state == "racing":
			drift_total += pts
		drift_best = maxi(drift_best, pts)
		drift_label.text = "+%d" % pts
		create_tween().tween_property(drift_label, "modulate:a", 0.0, 0.9).set_delay(0.5)


func _fmt_time(t: float) -> String:
	return "%d:%04.1f" % [int(t) / 60, fmod(t, 60.0)]


## Put the car back on the road at the nearest track point, facing the race
## direction. R does it on demand; it also happens if you're stuck or lost.
func respawn_car() -> void:
	var i: int = racers[0].idx if race_state == "racing" and not racers.is_empty() else world.nearest_index(car.global_position)
	var p: Vector3 = world.point_at(i)
	var t: Vector3 = world.tangent_at(i)
	car.global_transform = Transform3D(Basis(Vector3.UP, atan2(-t.x, -t.z)), p + Vector3(0, 0.6 + world.height_at(i), 0))
	car.velocity = Vector3.ZERO
	car.boost_time = 0.0
	cam.yaw = car.rotation.y
	cam.snap()
	_stuck_t = 0.0
	_off_t = 0.0
	Sfx.play("pop", -8.0)
	toast("Back on track", 1.5)


func _auto_recover(dt: float, speed: float) -> void:
	if race_state != "racing" or not driving or car.frozen:
		_stuck_t = 0.0
		_off_t = 0.0
		return
	_stuck_t = _stuck_t + dt if speed < 2.0 and Game.is_drive() else 0.0
	var off: float = world.road_distance_near(car.global_position, racers[0].idx)[0]
	_off_t = _off_t + dt if off > 22.0 else 0.0
	if _stuck_t > 3.5 or _off_t > 2.5:
		respawn_car()


func _show_results() -> void:
	var order := racers.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return place_of(a) < place_of(b))
	var lines: PackedStringArray = ["RESULTS"]
	for rc in order:
		var k: int = racers.find(rc)
		var who: String = "You" if k == 0 else RIVALS[k - 1][0]
		var tm: String = _fmt_time(rc.time) if rc.done else "--"
		lines.append("%d.  %-6s  %s" % [place_of(rc), who, tm])
	_results.text = "\n".join(lines)
	_results.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_results, "modulate:a", 1.0, 0.3).set_delay(0.8)
	tw.tween_property(_results, "modulate:a", 0.0, 0.6).set_delay(4.5)


func cancel_race(reason: String) -> void:
	race_state = "free"
	car.frozen = false
	toast(reason, 2.0)
	_park_timer = 0.5


# --- Events ----------------------------------------------------------------

func _on_crash(impact: float) -> void:
	# Cozy: light scrapes cost a little flow, only a real smash ends the drift.
	if impact > 3.0:
		flow = maxf(0.0, flow - (0.15 if impact < 9.0 else 0.4))
	if _drift_live and impact > 9.0:
		_drift_live = false
		drift_points = 0.0
		_drift_time = 0.0
		drift_label.text = "DRIFT LOST"
		drift_label.modulate = Color(1, 0.4, 0.4, 1)
		create_tween().tween_property(drift_label, "modulate:a", 0.0, 0.8).set_delay(0.4)
	cam.shake = clampf(impact / 30.0, 0.05, 0.35)
	Sfx.play("crash", linear_to_db(clampf(impact / 25.0, 0.12, 0.55)))


func _on_landed(t: float) -> void:
	cam.shake = clampf(t * 0.4, 0.15, 0.5)
	Sfx.play("land", linear_to_db(clampf(t, 0.4, 1.0)))
	if t >= 0.7 and driving:
		var n := maxi(1, int(t * 1.5))
		air_awarded += n
		Game.add_planks(n)
		toast("AIR %.1fs   +%d" % [t, n], 1.6)
		Sfx.play("chime", -4.0)


var mini_turbos := 0


func _on_mini_turbo(level: int) -> void:
	mini_turbos += 1
	cam.fov += 3.0 + level * 2.0
	Sfx.play("turbo", -6.0 + level * 2.0)
	toast(["", "MINI TURBO", "SUPER TURBO!", "ULTRA TURBO!!"][level], 0.9)


func _on_drift_boost(charge: float) -> void:
	drift_boosts += 1
	cam.fov += 4.0
	toast("DRIFT BOOST!" if charge < 1.4 else "SUPER DRIFT BOOST!", 0.9)
	Sfx.play("turbo", -2.0, 0.8 if charge < 1.4 else 1.15)


func _on_turbo() -> void:
	turbos += 1
	cam.fov += 6.0
	toast("TURBO!", 0.8)
	Sfx.play("turbo")


func _on_bounce() -> void:
	bounces += 1
	toast("BOING!", 0.8)
	Sfx.play("boing")


func _on_boost() -> void:
	boosts_hit += 1
	cam.fov += 8.0
	toast("BOOST!", 0.8)
	Sfx.play("boost")


# --- HUD ---------------------------------------------------------------------

func _make_label(parent: Node, font_size: int, color: Color, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0.25, 0.15, 0.35, 0.8))
	l.add_theme_constant_override("outline_size", 5)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


var hud: CanvasLayer


func _build_hud() -> void:
	hud = CanvasLayer.new()
	add_child(hud)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(root)

	var pill := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 0.97, 0.9, 0.85)
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 14
	sb.content_margin_right = 16
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	pill.add_theme_stylebox_override("panel", sb)
	pill.position = Vector2(16, 14)
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(pill)
	planks_label = Label.new()
	planks_label.add_theme_font_size_override("font_size", 20)
	planks_label.add_theme_color_override("font_color", Color(0.55, 0.33, 0.18))
	pill.add_child(planks_label)

	_results = _make_label(root, 22, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_CENTER)
	_results.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_results.offset_top = 40
	_results.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_results.add_theme_constant_override("outline_size", 6)
	_results.add_theme_color_override("font_outline_color", Color(0.1, 0.05, 0.2, 0.8))
	_results.modulate.a = 0.0
	race_label = _make_label(root, 22, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_CENTER)
	race_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	race_label.offset_top = 12

	big_label = _make_label(root, 96, Color(1.0, 0.9, 0.35), HORIZONTAL_ALIGNMENT_CENTER)
	big_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	big_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	big_label.offset_bottom = -140
	big_label.add_theme_constant_override("outline_size", 14)
	big_label.modulate.a = 0.0

	toast_label = _make_label(root, 20, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_CENTER)
	toast_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	toast_label.offset_top = 92

	goal_label = _make_label(root, 15, Color(1, 1, 1, 0.9), HORIZONTAL_ALIGNMENT_RIGHT)
	goal_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	goal_label.offset_left = -520
	goal_label.offset_right = -18
	goal_label.offset_top = 16
	goal_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN

	flow_label = _make_label(root, 20, Color(1.0, 0.85, 0.5), HORIZONTAL_ALIGNMENT_CENTER)
	flow_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	flow_label.offset_top = -64
	flow_label.offset_bottom = -36
	drift_label = _make_label(root, 30, Color(1.0, 0.45, 0.8), HORIZONTAL_ALIGNMENT_CENTER)
	drift_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	drift_label.offset_top = -120
	drift_label.offset_bottom = -70
	drift_label.add_theme_constant_override("outline_size", 8)
	drift_label.add_theme_color_override("font_outline_color", Color(0.1, 0.0, 0.18))
	speed_label = _make_label(root, 16, Color(1, 1, 1, 0.8), HORIZONTAL_ALIGNMENT_CENTER)
	speed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	speed_label.offset_top = -34
	speed_label.offset_bottom = -10

	help_label = _make_label(root, 12, Color(1, 1, 1, 0.75), HORIZONTAL_ALIGNMENT_LEFT)
	help_label.add_theme_constant_override("outline_size", 3)
	help_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	help_label.offset_top = -28
	help_label.offset_left = 18
	help_label.offset_right = 900

	compass = Control.new()
	compass.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	compass.position.y = 62
	compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	compass.draw.connect(func() -> void:
		var pts := PackedVector2Array([Vector2(0, -14), Vector2(11, 9), Vector2(0, 4), Vector2(-11, 9)])
		compass.draw_colored_polygon(pts, Color(1.0, 0.5, 0.7))
		pts.append(pts[0])
		compass.draw_polyline(pts, Color(1, 1, 1), 2.0, true))
	root.add_child(compass)

	touch_ui = TouchUIScript.new()
	root.add_child(touch_ui)


func _refresh_hud() -> void:
	planks_label.text = "%d planks" % Game.planks
	var built := 0
	var cheapest := 999
	for s in spots:
		_refresh_spot_label(s)
		if s.built:
			built += 1
		else:
			cheapest = mini(cheapest, s.cost)
	var goal := ""
	if Game.races_run == 0:
		goal = "Race at the pink RACE beacon"
	elif cheapest <= Game.planks:
		goal = "Stop on a blue plate to build"
	elif built < spots.size():
		goal = "Race for planks - next build %d" % cheapest
	else:
		goal = "Everything built - go get air!"
	var next_up := _cheapest_upgrade()
	if Game.races_run > 0 and next_up > 0 and next_up <= Game.planks and cheapest > Game.planks:
		goal = "Upgrade your car at the GARAGE"
	goal += "\nBuilt %d/%d   Car lvl %d/9" % [built, spots.size(), _upgrade_total()]
	for g in garage:
		_refresh_garage_label(g)
	if Game.races_won > 0:
		goal += "   Wins %d" % Game.races_won
	goal_label.text = goal


func toast(text: String, secs := 2.5) -> void:
	toast_label.text = text
	toast_label.modulate.a = 1.0
	_toast_timer = secs


# --- Loop ----------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact") and not event.is_echo():
		_handle_interact()
	elif event.is_action_pressed("reset_progress"):
		Game.reset_progress()
		get_tree().reload_current_scene()


func _physics_process(dt: float) -> void:
	var cp := car.global_position
	match race_state:
		"free":
			if not _in_start_box(cp) or not driving:
				if _flat_dist(cp, beacon.position) > 18.0:
					race_armed = true
			elif race_armed and not busy:
				start_race()
		"countdown":
			countdown -= dt
			var shown := str(int(ceil(countdown)))
			if countdown > 0.0 and big_label.text != shown:
				big_label.text = shown
				big_label.modulate.a = 1.0
				Sfx.play("beep")
			if countdown <= 0.0:
				_go()
		"racing":
			race_time += dt
			_update_progress()
			if racers[0].done:
				_finish_race()
	if _park_timer > 0.0:
		_park_timer -= dt
		if _park_timer <= 0.0 and race_state == "free":
			_park_rivals()
	_update_spots(dt)
	_update_garage(dt)

	if not driving and not busy:
		player.cam_yaw = cam.yaw
		var d := _flat_dist(player.global_position, door_point())
		if d > 2.5:
			enter_armed = true
		if enter_armed and d < 0.9:
			_enter_car()


func _process(dt: float) -> void:
	_t += dt
	if _toast_timer > 0.0:
		_toast_timer -= dt
		if _toast_timer < 0.5:
			toast_label.modulate.a = clampf(_toast_timer / 0.5, 0.0, 1.0)
	var speed: float = absf(car.forward_speed)
	cam.fov = lerpf(cam.fov, (66.0 + speed * 0.4 + (6.0 if car.boost_time > 0.0 else 0.0)) if driving else 60.0, 1.0 - exp(-3.0 * dt))
	speed_label.text = ("%d km/h" % int(speed * 3.6)) if driving else ""

	beacon.visible = race_state == "free"
	beacon.get_node("Tag").position.y = 12.0 + sin(_t * 2.0) * 0.6
	if race_state == "racing":
		var place := place_of(racers[0])
		var n: int = world.loop.size()
		var lap := clampi(int(floor(racers[0].prog / float(n))) + 1, 1, LAPS)
		race_label.text = "POS %d/%d     LAP %d/%d     %s" % [place, racers.size(), lap, LAPS, _fmt_time(race_time)]
		player_place = place
		if lap > _lap_seen:
			lap_splits.append(race_time - _lap_start)
			toast("Lap %d  %s" % [_lap_seen, _fmt_time(lap_splits[-1])], 2.0)
			_lap_seen = lap
			_lap_start = race_time
			if lap == LAPS:
				big_label.text = "FINAL LAP"
				big_label.modulate.a = 1.0
				create_tween().tween_property(big_label, "modulate:a", 0.0, 0.8).set_delay(1.0)
				Sfx.play("chime")
	_auto_recover(dt, speed)
	Game.car_speed = speed if driving else 0.0
	_update_drift(dt, speed)
	if driving and speed > 3.0:
		var smashed: int = world.break_at(car.global_position, 1.5, car.velocity)
		if smashed > 0:
			# Satisfying, barely slows you: chunks fly, a little shake and crunch.
			car.velocity *= pow(0.94, smashed)
			cam.shake = maxf(cam.shake, 0.12)
			Sfx.play("crash", -15.0)
			smashes += smashed
			if _drift_live:
				drift_points += 100.0 * smashed
	if driving and car.drifting and speed > 8.0:
		flow = minf(1.0, flow + dt * 0.09)
	else:
		flow = maxf(0.0, flow - dt * 0.025)
	flow_peak = maxf(flow_peak, flow)
	car.flow_mult = 1.0 + 0.15 * flow
	var lvl := int(flow * 3.0 + 0.001)
	var bar := int(flow * 10.0 + 0.5)
	flow_label.text = ("FLOW %d   [%s%s]" % [lvl, "=".repeat(bar), " ".repeat(10 - bar)]) if flow > 0.02 else ""
	flow_label.modulate = Color(1.0, 0.85, 0.5).lerp(Color(1.0, 0.55, 0.9), flow)
	if _grade_mat:
		var want := clampf((speed - 27.0) / 8.0, 0.0, 0.6) * 0.5 + flow * 0.25 + (0.6 if driving and car.boost_time > 0.0 else 0.0)
		_blur = lerpf(_blur, minf(want, 1.0), 1.0 - exp(-4.0 * dt))
		_grade_mat.set_shader_parameter("blur", _blur)
	if driving and Input.is_action_just_pressed("reset_car"):
		respawn_car()
	if _streaks:
		_streaks.emitting = driving and (speed > 24.0 or car.boost_time > 0.0)
	elif race_state == "countdown":
		race_label.text = "Get ready..."
	else:
		race_label.text = ""

	# Compass toward the race when you're away from it.
	var to := beacon.position - car.global_position
	compass.visible = race_state == "free" and driving and to.length() > 30.0
	if compass.visible:
		var cam_fwd := -cam.global_transform.basis.z
		compass.rotation = Vector2(cam_fwd.x, cam_fwd.z).angle_to(Vector2(to.x, to.z))

	door_marker.visible = not driving and not busy
	if door_marker.visible:
		door_marker.global_position = door_point() + Vector3(0, 0.05, 0)
		door_marker.scale = Vector3.ONE * (1.0 + 0.08 * sin(_t * 5.0))

	help_label.visible = not touch_ui.visible
	if driving:
		touch_ui.set_mode("car")
		touch_ui.set_action("HOP OUT" if speed < 6.0 and not busy and race_state == "free" else "")
		help_label.text = "W drive   A/D steer (turn in hard = drift)   SPACE e-brake for hairpins   S brake / back up   E hop out"
	else:
		touch_ui.set_mode("foot")
		touch_ui.set_action("")
		help_label.text = "WASD walk    walk to the yellow ring to hop in"


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func door_point() -> Vector3:
	var p := car.to_global(Vector3(-1.7, 0, -0.3))
	p.y = 0.0
	return p


func _handle_interact() -> void:
	if busy:
		return
	if driving:
		if absf(car.forward_speed) > 6.0:
			toast("Slow down to hop out", 1.2)
			return
		if race_state != "free":
			cancel_race("Race abandoned")
		exit_car()
	elif _flat_dist(player.global_position, door_point()) < 2.0:
		_enter_car()


func _set_player_active(on: bool) -> void:
	player.visible = on
	player.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	player.collision_layer = 1 if on else 0
	player.collision_mask = 1 if on else 0
	if not on:
		player.global_position = Vector3(0, -50, 0)


func exit_car() -> void:
	Sfx.play("click")
	driving = false
	enter_armed = false
	car.driver_active = false
	var door: Vector3 = car.to_global(Vector3(-1.1, 0.05, -0.3))
	var out: Vector3 = car.to_global(Vector3(-2.3, 0.05, -0.3))
	_set_player_active(true)
	player.global_position = door
	player.rotation.y = car.rotation.y + PI / 2
	player.velocity = Vector3.ZERO
	player.scale = Vector3.ONE * 0.5
	var tw := create_tween().set_parallel()
	tw.tween_property(player, "global_position", out, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(player, "scale", Vector3.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	cam.target = player
	cam.follow_heading = false
	cam.dist = 7.0
	cam.height = 4.5


func _enter_car() -> void:
	busy = true
	var door: Vector3 = car.to_global(Vector3(-1.1, 0.05, -0.3))
	var tw := create_tween().set_parallel()
	tw.tween_property(player, "global_position", door, 0.16)
	tw.tween_property(player, "scale", Vector3.ONE * 0.4, 0.16)
	await tw.finished
	Sfx.play("click", 0.0, 0.8)
	player.scale = Vector3.ONE
	_set_player_active(false)
	driving = true
	busy = false
	car.driver_active = true
	cam.target = car
	cam.follow_heading = true
	cam.dist = 8.0
	cam.height = 3.4
