extends CharacterBody3D
## Chunky toy car. Arcade "bicycle model" handling: steering is limited to
## what the tyres can hold (planted), the e-brake breaks grip (slide), the
## body rolls/pitches, front wheels steer, rear wheels smoke. Rides player-
## built ramps (Game.ramps) for air time, and boost pads (Game.boosts).
## Driven by the player (Game input) or by an AI following `ai_path`.

signal crashed(impact: float)
signal landed(air_time: float)
signal boosted
signal bounced
signal turbo  # player launched off a ramp: free boost
signal drift_boost(charge: float)  # released a drift held >= 0.5 s
signal mini_turbo(level: int)       # released a charged e-brake

const MAX_SPEED := 34.0  # ~120 km/h: room to set up drifts between corners
const REVERSE_MAX := 10.0
const ACCEL := 17.0
const BRAKE := 34.0
const DRIFT_LAT_DEMAND := 24.0  # m/s^2 of asked-for cornering (tyres give ~33)...
const AUTO_DRIFT_HOLD := 0.25    # ...held this long...
const AUTO_DRIFT_SPEED := 15.0   # ...above this speed kicks a drift
const COAST := 2.5
const WHEELBASE := 2.6
const ROAD_HALF_OFF := 12.6  # half of the 24 m road + a little
const MAX_STEER := 0.55
const GRIP := 32.0
const DRIFT_GRIP := 12.0
const GRAVITY := 24.0
const AIR_GRAVITY := 12.0  # floaty, gliding jumps
const STEER_RATE := 3.3
const STEER_RETURN := 7.0
const OFFROAD_FACTOR := 0.7
const BOUNCE_V := 13.0
const WHEEL_R := 0.42

@export var body_color := Game.ORANGE

var is_player := true
var driver_active := true
var frozen := false
var forward_speed := 0.0
var sliding := false
var airborne := false
var air_time := 0.0
var boost_time := 0.0
var drift_charge := 0.0
var drifting := false  # player drift state (one-button model)
var mt_charge := 0.0
var _db := 0.0
var drift_style := 0.0  # -1 soft .. +1 hard (player input)
var _commit_t := 0.0
var flow_mult := 1.0  # FLOW raises top speed (set by main)
var _yaw_rate := 0.0
var _neutral_t := 0.0
# Stats (garage upgrades raise these for the player; see apply_upgrades)
var top_speed := MAX_SPEED
var accel := ACCEL
var grip_mult := 1.0
var nitro := 1.0
var _boost_cap := 1.4
var _smoke_mat: StandardMaterial3D
var _ground_fx: Node3D
var _glow_mat: ShaderMaterial
var offroad := false
var world: Node  # for road_distance / AI path

# AI
var ai_skill := 1.0   # multiplier on target speed
var ai_idx := -1
var obstacles: Array = []  # Node3Ds the AI steers around (other cars, player)
var _stuck := 0.0
var _reverse := 0.0

var _steer := 0.0
var _on_ramp := false
var _ramp_slope := 0.0
var _crash_cooldown := 0.0
var _prev_f := 0.0
var _prev_l := 0.0
var _pivot: Node3D
var _front_wheels: Array = []
var _all_wheels: Array = []
var _wheel_spin := 0.0
var _squash := 0.0
var _smoke: CPUParticles3D
var _flame: MeshInstance3D
var _tail_mat: StandardMaterial3D
var _skids: MultiMesh
var _skid_i := 0
var _skid_timer := 0.0
var _audio: AudioStreamPlayer
static var _paint_shader: Shader
static var _shadow_mat: ShaderMaterial
var _road_idx := -1
var _trail: ImmediateMesh
var _trail_pts: Array = []
static var _trail_mat: ShaderMaterial
static var _glass_mat: ShaderMaterial
static var _skid_mm: MultiMesh
static var _skid_next := 0
const SKID_MAX := 1400
var _skid_last: Array = [null, null]
var skids_laid := 0
var _sparks: CPUParticles3D
var _spark_t := 0.0
var _engine_load := 0.0
var _road_tick := 0
var _screech: AudioStreamPlayer


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.1, 1.2, 4.0)
	cs.shape = shape
	cs.position = Vector3(0, 0.62, 0)  # box bottom ~at the origin, so tyres meet the road
	add_child(cs)
	floor_snap_length = 0.4
	_build_visuals()
	_build_fx()
	if is_player:
		_build_audio()


func _build_visuals() -> void:
	# Low, wide wedge sports car. Glow is kept to thin strips (lights + skirt line).
	_pivot = Node3D.new()
	add_child(_pivot)
	# Paint carries a faint self-lit sheen + rim so cars pop without real lights.
	# Car paint: glossy base + a faked neon-city reflection (pink horizon on
	# the flanks, deep blue sky on top) so cars pop without real reflections.
	if _paint_shader == null:
		_paint_shader = Shader.new()
		_paint_shader.code = """
shader_type spatial;
render_mode diffuse_toon, specular_toon;
uniform vec4 paint : source_color = vec4(1.0);
void fragment() {
	vec3 wn = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.5);
	vec3 env = mix(vec3(0.95, 0.22, 0.65), vec3(0.12, 0.3, 0.95), clamp(wn.y * 1.6 + 0.35, 0.0, 1.0));
	ALBEDO = paint.rgb;
	METALLIC = 0.3;
	ROUGHNESS = 0.25;
	EMISSION = paint.rgb * 0.3 + env * fres * 0.45 + vec3(0.55, 0.65, 1.0) * pow(clamp(wn.y, 0.0, 1.0), 6.0) * 0.12;
}
"""
	var paint := ShaderMaterial.new()
	paint.shader = _paint_shader
	paint.set_shader_parameter("paint", body_color)
	paint.next_pass = Game.outline_material(1.3)  # comic ink line
	var dark := Game.mat(Color(0.07, 0.07, 0.09), 0.5)
	var glass := Game.mat(Color(0.08, 0.1, 0.16), 0.08, 0.6)
	var tyre := Game.mat(Color(0.1, 0.1, 0.12), 0.9)
	var rim := Game.mat(Color(0.75, 0.76, 0.8), 0.25, 0.8)
	# Sculpted body: smooth lofted shell (wedge nose, pinched waist, wide rear
	# haunches) with a teardrop glass canopy on top.
	_loft(_pivot, [
		[-2.28, 0.80, 0.30, 0.50, 0.70], [-2.05, 0.97, 0.27, 0.60, 0.72], [-1.45, 1.04, 0.25, 0.72, 0.74],
		[-0.85, 0.99, 0.25, 0.73, 0.78], [0.0, 0.96, 0.25, 0.75, 0.80], [0.75, 1.02, 0.25, 0.80, 0.80],
		[1.40, 1.07, 0.25, 0.85, 0.78], [2.0, 1.01, 0.27, 0.87, 0.80], [2.27, 0.90, 0.33, 0.84, 0.82],
	], paint)
	if _glass_mat == null:
		var gsh := Shader.new()
		gsh.code = """
shader_type spatial;
void fragment() {
	vec3 wn = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	vec3 env = mix(vec3(1.0, 0.3, 0.7), vec3(0.15, 0.4, 1.0), clamp(wn.y * 2.0 + 0.2, 0.0, 1.0));
	float band = smoothstep(0.04, 0.0, abs(fract(UV.y * 1.5 + wn.x * 0.4) - 0.5));
	ALBEDO = vec3(0.01, 0.012, 0.025);
	METALLIC = 0.6;
	ROUGHNESS = 0.05;
	EMISSION = env * (fres * 0.9 + band * 0.18) + vec3(0.02, 0.03, 0.06);
}
"""
		_glass_mat = ShaderMaterial.new()
		_glass_mat.shader = gsh
		_glass_mat.next_pass = Game.outline_material(1.0)
	_loft(_pivot, [
		[-0.95, 0.60, 0.70, 0.73, 0.6], [-0.45, 0.70, 0.71, 1.06, 0.62], [0.15, 0.72, 0.73, 1.17, 0.66],
		[0.75, 0.70, 0.75, 1.12, 0.66], [1.35, 0.62, 0.79, 0.93, 0.6], [1.75, 0.55, 0.83, 0.85, 0.6],
	], _glass_mat)
	# Side intakes and a paint-coloured roof strip.
	for x in [-1.0, 1.0]:
		Game.box(_pivot, Vector3(0.06, 0.2, 0.7), Vector3(x * 1.04, 0.55, 0.95), dark)
	Game.box(_pivot, Vector3(1.9, 0.05, 0.4), Vector3(0, 0.29, -2.12), dark, true)        # splitter
	Game.box(_pivot, Vector3(1.6, 0.2, 0.3), Vector3(0, 0.4, 2.2), dark)                 # diffuser
	Game.box(_pivot, Vector3(2.0, 0.06, 0.42), Vector3(0, 1.12, 2.0), paint, true)        # wing
	for x in [-0.6, 0.6]:
		Game.box(_pivot, Vector3(0.07, 0.3, 0.16), Vector3(x, 0.95, 2.0), dark)
	# Lights: slim headlight strips, a full-width tail bar, a faint skirt line.
	var lamp := Game.glow(Color(0.85, 0.95, 1.0), 1.8)
	for x in [-0.6, 0.6]:
		var hl := Game.box(_pivot, Vector3(0.5, 0.06, 0.08), Vector3(x, 0.52, -2.2), lamp)
		hl.rotation.y = 0.18 * signf(x)
	_tail_mat = Game.glow(Color(1, 0.15, 0.2), 1.0).duplicate()  # animated per car
	Game.box(_pivot, Vector3(1.7, 0.07, 0.05), Vector3(0, 0.74, 2.27), _tail_mat)
	var accent := Game.glow(body_color.lightened(0.35), 0.9)
	for x in [-1.0, 1.0]:
		Game.box(_pivot, Vector3(0.04, 0.04, 2.6), Vector3(x, 0.32, 0), accent)
	# Fake lights (no real light cost): blob shadow + underglow pool on every
	# car, a headlight pool ahead of the player. Kept on the ground each frame.
	_ground_fx = Node3D.new()
	_ground_fx.top_level = true
	add_child(_ground_fx)
	if _shadow_mat == null:
		var ssh := Shader.new()
		ssh.code = """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Soft body shadow plus four tight, dark contact patches under the tyres.
float tyre(vec2 p, vec2 c) { vec2 d = (p - c) / vec2(0.3, 0.45); return 1.0 - smoothstep(0.55, 1.0, length(d)); }
void fragment() {
	vec2 p = (UV - 0.5) * vec2(3.0, 5.4);
	vec2 q = abs(p) - vec2(0.95, 2.1);
	float body = 1.0 - smoothstep(-0.2, 0.55, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0));
	float t = max(max(tyre(p, vec2(-1.1, -1.35)), tyre(p, vec2(1.1, -1.35))), max(tyre(p, vec2(-1.1, 1.35)), tyre(p, vec2(1.1, 1.35))));
	ALBEDO = vec3(0.0);
	ALPHA = clamp(body * 0.55 + t * 0.85, 0.0, 0.92);
}
"""
		_shadow_mat = ShaderMaterial.new()
		_shadow_mat.shader = ssh
	Game.ground_quad(_ground_fx, Vector2(3.0, 5.4), Vector3(0, 0.045, 0), _shadow_mat)
	_glow_mat = Game.pool_material(Color(body_color, 0.3))
	Game.ground_quad(_ground_fx, Vector2(5.0, 7.0), Vector3(0, 0.05, 0), _glow_mat)
	Game.ground_quad(_ground_fx, Vector2(9.0, 24.0), Vector3(0, 0.06, -14.0), Game.pool_material(Color(0.95, 0.97, 1.0, 0.3 if is_player else 0.18), true))
	# Low-profile wheels with silver spokes.
	for x in [-1.1, 1.1]:  # tyres poke out past the body so you can see them meet the road
		for z in [-1.35, 1.35]:
			var steer_pivot := Node3D.new()
			steer_pivot.position = Vector3(x, WHEEL_R + 0.02, z)
			add_child(steer_pivot)
			var spin := Node3D.new()
			steer_pivot.add_child(spin)
			var t := Game.cylinder(spin, WHEEL_R, WHEEL_R, 0.44, Vector3.ZERO, tyre, true, 20)
			t.rotation.z = PI / 2
			var h := Game.cylinder(spin, 0.28, 0.28, 0.46, Vector3.ZERO, dark, false, 16)
			h.rotation.z = PI / 2
			for k in range(3):
				var spoke := Game.box(spin, Vector3(0.47, 0.06, 0.5), Vector3.ZERO, rim)
				spoke.rotation.x = k * PI / 3.0
			_all_wheels.append(spin)
			if z < 0.0:
				_front_wheels.append(steer_pivot)
	# Merge the parts: ~35 body pieces + 5 per wheel -> a handful of draw calls.
	# Wheels first (they spin), then mark them so the body bake leaves them be.
	for w in _all_wheels:
		var wm := Game.bake(w)
		if wm:
			wm.set_meta("no_bake", true)
	Game.bake(_pivot)


## Garage levels (0-3 each) -> stats. Engine: top speed + acceleration,
## tyres: grip (corners and drift), nitro: longer, stronger boosts.
func apply_upgrades(engine: int, tyres: int, nitro_lvl: int) -> void:
	top_speed = MAX_SPEED * (1.0 + 0.06 * engine)
	accel = ACCEL * (1.0 + 0.12 * engine)
	grip_mult = 1.0 + 0.1 * tyres
	nitro = 1.0 + 0.3 * nitro_lvl
	_boost_cap = 1.4 + 0.06 * nitro_lvl


func _build_fx() -> void:
	_smoke = CPUParticles3D.new()
	_smoke.amount = 64
	_smoke.lifetime = 1.3
	_smoke.emitting = false
	_smoke.local_coords = false
	_smoke.position = Vector3(0, 0.3, 1.4)
	_smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_smoke.emission_box_extents = Vector3(1.0, 0.1, 0.2)
	_smoke.direction = Vector3(0, 1, 0.5)
	_smoke.spread = 30.0
	_smoke.initial_velocity_min = 1.0
	_smoke.initial_velocity_max = 2.5
	_smoke.gravity = Vector3(0, 0.6, 0)
	_smoke.scale_amount_min = 0.6
	_smoke.scale_amount_max = 1.7
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.4))
	curve.add_point(Vector2(0.5, 1.0))
	curve.add_point(Vector2(1, 0.0))
	_smoke.scale_amount_curve = curve
	var puff := SphereMesh.new()
	puff.radius = 0.45
	puff.height = 0.9
	puff.radial_segments = 8
	puff.rings = 4
	_smoke.mesh = puff
	_smoke_mat = Game.mat(Color(1, 1, 1, 0.75)).duplicate()  # recoloured per car
	_smoke.material_override = _smoke_mat
	add_child(_smoke)
	# Sparks: bursts on hard hits, a steady shower once a drift is charged.
	_sparks = CPUParticles3D.new()
	_sparks.amount = 24
	_sparks.lifetime = 0.35
	_sparks.emitting = false
	_sparks.local_coords = false
	_sparks.position = Vector3(0, 0.25, 2.2)
	_sparks.direction = Vector3(0, 0.6, 1)
	_sparks.spread = 55.0
	_sparks.initial_velocity_min = 5.0
	_sparks.initial_velocity_max = 11.0
	_sparks.gravity = Vector3(0, -22, 0)
	var spark := BoxMesh.new()
	spark.size = Vector3(0.05, 0.05, 0.3)
	_sparks.mesh = spark
	_sparks.particle_flag_align_y = false
	_sparks.material_override = Game.glow(Color(1.0, 0.75, 0.3), 4.0)
	add_child(_sparks)

	_flame = Game.cylinder(self, 0.0, 0.28, 1.0, Vector3(0, 0.45, 2.85), Game.glow(Color(1.0, 0.6, 0.2), 3.0, 0.9))
	_flame.rotation.x = -PI / 2
	_flame.visible = false

	_skids = MultiMesh.new()
	_skids.transform_format = MultiMesh.TRANSFORM_3D
	var q := PlaneMesh.new()
	q.size = Vector2(0.4, 0.7)
	_skids.mesh = q
	_skids.instance_count = 300
	for i in range(_skids.instance_count):
		_skids.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _skids
	mmi.material_override = Game.mat(Color(0.2, 0.2, 0.25, 0.35))
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.top_level = true
	add_child(mmi)


static var _engine_wav: AudioStreamWAV
static var _screech_wav: AudioStreamWAV
const ENGINE_BASE_HZ := 105.0  # 22050 / 105 = 210 samples per cycle -> seamless loop


static func _loop_wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	for i in range(buf.size()):
		bytes.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	w.data = bytes
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = buf.size()
	return w


func _build_audio() -> void:
	# Pre-rendered loops pitched by speed: no per-sample script work at runtime
	# (the old generator cost ~22k GDScript iterations/s per car, brutal on web).
	if _engine_wav == null:
		# Smooth harmonic stack + half-order rumble (like a 4-cylinder), no saw
		# buzz. 420 samples = 2 firing cycles = 1 rumble cycle -> seamless.
		var e := PackedFloat32Array()
		e.resize(420 * 20)
		var phases := [0.0, 1.3, 2.1, 0.7, 2.9, 1.8, 0.4]
		for i in range(e.size()):
			var ph := i / 210.0
			var v := sin(TAU * ph * 0.5) * 0.35  # rumble
			for k in range(1, 7):
				v += sin(TAU * ph * k + phases[k]) * 0.55 / pow(k, 1.4)
			e[i] = v * 0.7
		_engine_wav = _loop_wav(e)
		var n := PackedFloat32Array()
		n.resize(11025)
		var rng := RandomNumberGenerator.new()
		rng.seed = 7
		for i in range(n.size()):
			n[i] = rng.randf_range(-1.0, 1.0) * 0.5
		_screech_wav = _loop_wav(n)
	_audio = AudioStreamPlayer.new()
	_screech = AudioStreamPlayer.new()
	_audio.stream = _engine_wav
	_screech.stream = _screech_wav
	_audio.volume_db = -80.0
	_screech.volume_db = -80.0
	add_child(_audio)
	add_child(_screech)
	_audio.play()
	_screech.play()


## Smooth shell lofted through cross-sections [z, half_width, bottom, top,
## top_width_ratio]; shared ring vertices give rounded, smooth shading.
func _loft(parent: Node3D, secs: Array, material: Material) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring := 0
	for sec in secs:
		var z: float = sec[0]
		var hw: float = sec[1]
		var yb: float = sec[2]
		var yt: float = sec[3]
		var tk: float = sec[4]
		var hh := yt - yb
		var half := [Vector2(0, yb), Vector2(hw * 0.8, yb), Vector2(hw, yb + hh * 0.14), Vector2(hw, yb + hh * 0.5),
			Vector2(hw * 0.95, yb + hh * 0.8), Vector2(hw * tk, yt - hh * 0.03), Vector2(0, yt)]
		var pts: Array = half.duplicate()
		for i in range(half.size() - 2, 0, -1):
			var q: Vector2 = half[i]
			pts.append(Vector2(-q.x, q.y))
		ring = pts.size()
		for i in range(ring):
			var q: Vector2 = pts[i]
			st.set_uv(Vector2(float(i) / ring, (z + 2.3) / 4.6))
			st.add_vertex(Vector3(q.x, q.y, z))
	var nsec := secs.size()
	for k in range(nsec - 1):
		for i in range(ring):
			var a := k * ring + i
			var b := k * ring + (i + 1) % ring
			var c := a + ring
			var d := b + ring
			st.add_index(a); st.add_index(c); st.add_index(b)
			st.add_index(b); st.add_index(c); st.add_index(d)
	# Caps (fan from the first/last ring).
	for k in [0, nsec - 1]:
		var base: int = k * ring
		for i in range(1, ring - 1):
			if k == 0:
				st.add_index(base); st.add_index(base + i); st.add_index(base + i + 1)
			else:
				st.add_index(base); st.add_index(base + i + 1); st.add_index(base + i)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


## Skid marks: rear tyres lay dark rubber strips while sliding. One shared
## MultiMesh ring buffer for every car (one draw call, O(1) per segment).
func _lay_skids(on: bool) -> void:
	if not on:
		_skid_last = [null, null]
		return
	if _skid_mm == null or not is_instance_valid(_skid_mm.get_meta("node", null)):
		_skid_mm = MultiMesh.new()
		_skid_mm.transform_format = MultiMesh.TRANSFORM_3D
		var q := PlaneMesh.new()
		q.size = Vector2(1, 1)
		_skid_mm.mesh = q
		_skid_mm.instance_count = SKID_MAX
		for i in range(SKID_MAX):
			_skid_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(0.001, 1, 0.001)), Vector3(0, -50, 0)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = _skid_mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(Vector3(-1000, -60, -1000), Vector3(2000, 120, 2000))
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;
void fragment() {
	float e = smoothstep(0.0, 0.25, UV.x) * smoothstep(1.0, 0.75, UV.x);
	ALBEDO = vec3(0.0);
	ALPHA = 0.5 * e;
}
"""
		var m := ShaderMaterial.new()
		m.shader = sh
		mmi.material_override = m
		get_tree().current_scene.add_child(mmi)
		_skid_mm.set_meta("node", mmi)
		_skid_next = 0
	for side in range(2):
		var p := to_global(Vector3(-1.1 if side == 0 else 1.1, 0, 1.35))
		p.y = 0.04
		var last = _skid_last[side]
		if last == null:
			_skid_last[side] = p
			continue
		var lp: Vector3 = last
		var d := p - lp
		if d.length() < 0.7:
			continue
		if d.length() > 4.0:  # teleport / respawn
			_skid_last[side] = p
			continue
		var z := d.normalized()
		var x := Vector3.UP.cross(z).normalized()
		_skid_mm.set_instance_transform(_skid_next, Transform3D(Basis(x * 0.34, Vector3.UP, z * (d.length() + 0.05)), (p + lp) * 0.5))
		_skid_next = (_skid_next + 1) % SKID_MAX
		_skid_last[side] = p
		skids_laid += 1


func mt_level() -> int:
	# Spark colour shows how big the drift-release boost will be.
	return 3 if drift_charge >= 2.0 else (2 if drift_charge >= 1.1 else (1 if drift_charge >= 0.5 else 0))


## Neon light trails streaming from the tail lights while drifting.
func _update_trail(on: bool) -> void:
	if _trail == null:
		_trail = ImmediateMesh.new()
		var mi := MeshInstance3D.new()
		mi.mesh = _trail
		mi.top_level = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if _trail_mat == null:
			var sh := Shader.new()
			sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
void fragment() { ALBEDO = COLOR.rgb * COLOR.a * 2.2; }
"""
			_trail_mat = ShaderMaterial.new()
			_trail_mat.shader = sh
		mi.material_override = _trail_mat
		add_child(mi)
	if on:
		_trail_pts.append([to_global(Vector3(-0.85, 0.62, 2.25)), to_global(Vector3(0.85, 0.62, 2.25))])
		if _trail_pts.size() > 42:
			_trail_pts.pop_front()
	elif not _trail_pts.is_empty():
		_trail_pts.pop_front()
		if not _trail_pts.is_empty():
			_trail_pts.pop_front()
	_trail.clear_surfaces()
	var n := _trail_pts.size()
	if n < 2:
		return
	var col := body_color.lightened(0.3)
	if is_player and not drifting:
		col = Color(1.0, 0.78, 0.4)  # golden FLOW scarf
	elif is_player:
		col = Color(1.0, 0.25, 0.45) if drift_charge < 1.0 else (Color(0.3, 1.0, 1.0) if drift_charge < 2.0 else Color(1.0, 0.85, 0.4))
	for side in range(2):
		_trail.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for i in range(n):
			var p: Vector3 = _trail_pts[i][side]
			var a := float(i) / float(n - 1)
			var w := 0.05 + 0.07 * a
			_trail.surface_set_color(Color(col, a * a))
			_trail.surface_add_vertex(p + Vector3(0, w, 0))
			_trail.surface_set_color(Color(col, a * a))
			_trail.surface_add_vertex(p - Vector3(0, w, 0))
		_trail.surface_end()


func _sync_ground_fx() -> void:
	# Top-level so it ignores body pitch/roll; follow the car every frame,
	# even while parked/frozen (physics-side visuals don't run then).
	var gy := global_position.y if _on_ramp else 0.0
	_ground_fx.global_transform = Transform3D(Basis(Vector3.UP, rotation.y), Vector3(global_position.x, gy, global_position.z))
	var lift := global_position.y - gy
	_ground_fx.visible = lift < 4.0
	if _ground_fx.visible:
		var k := clampf(1.0 - lift / 4.0, 0.0, 1.0)
		_ground_fx.scale = Vector3(0.6 + 0.4 * k, 1.0, 0.6 + 0.4 * k)


func _process(_dt: float) -> void:
	if _ground_fx:
		_sync_ground_fx()
	if _audio == null:
		return
	var speed := absf(forward_speed)
	var gas := driver_active and Game.is_drive()
	# Load: high only while really pulling (gas, below top speed, or boosting).
	var load := 0.0
	if gas:
		load = clampf(1.25 - speed / maxf(top_speed, 1.0), 0.0, 1.0)
	if boost_time > 0.0:
		load = 1.0
	_engine_load = move_toward(_engine_load, load, _dt * (3.0 if load > _engine_load else 1.5))
	var freq := 42.0 + speed * 3.4 + _engine_load * 14.0
	_audio.pitch_scale = freq / ENGINE_BASE_HZ
	_audio.volume_db = -80.0 if not driver_active else lerpf(-37.0, -25.0, _engine_load)
	_screech.volume_db = -42.0 if sliding and driver_active else -80.0


# --- Ground height from ramps -----------------------------------------------

func _ramp_height(p: Vector3) -> Array:
	# Returns [height, slope] of the highest ramp surface under p (or [0, 0]).
	var best := [0.0, 0.0]
	for r in Game.ramps:
		var d: Vector3 = p - r.pos
		var along: float = d.x * r.dir.x + d.z * r.dir.z
		var lateral: float = d.x * r.dir.z - d.z * r.dir.x
		if absf(lateral) <= r.width * 0.5 and along >= -r.length * 0.5 and along <= r.length * 0.5:
			var h: float = r.height * (along + r.length * 0.5) / r.length
			if h > best[0]:
				best = [h, r.height / r.length]
	if world != null:
		var th: Array = world.track_height(p, _road_idx)
		if th[0] > best[0]:
			best = [th[0], th[1]]
	if world != null and is_player:
		var sh: Array = world.spiral_height(p)
		if sh[0] > best[0]:
			best = sh
	return best


func _on_boost(p: Vector3) -> bool:
	return _on_pad(Game.boosts, p)


func _on_pad(pads: Array, p: Vector3) -> bool:
	for b in pads:
		var d: Vector3 = p - b.pos
		var along: float = d.x * b.dir.x + d.z * b.dir.z
		var lateral: float = d.x * b.dir.z - d.z * b.dir.x
		if absf(lateral) <= b.width * 0.5 and absf(along) <= b.length * 0.5:
			return true
	return false


# --- Driving -------------------------------------------------------------------

func _inputs() -> Array:
	# [steer, gas, brake, ebrake]
	if frozen or not driver_active:
		return [0.0, false, false, false]
	if is_player:
		# One-button driving: hold to drive; steer while holding at speed and the
		# car slides into a drift that keeps going as long as you hold.
		var steer_in := Game.get_move().x
		steer_in = signf(steer_in) * pow(absf(steer_in), 1.4)  # soft centre: small inputs stay small
		var btn := Game.is_drive()
		var bias := Game.get_drift_bias()
		var hand := bias > 0.6  # drift HARDER: kick the rear out, sharper angle
		var soft := bias < -0.3  # drift SOFTER: shallow, grippy, fast line
		var f0 := forward_speed
		var pdt := get_physics_process_delta_time()
		# One button. Grip by default; only a committed, sharp turn at speed
		# (near full lock, held for a moment) breaks into a slide.
		# Realistic trigger: ask for more cornering force than the tyres have
		# (speed x steering), briefly, and the rear lets go. Consistent at any
		# speed above the floor; slow or gentle turns never slide.
		var gd := minf(MAX_STEER, atan(GRIP * grip_mult * 1.05 * WHEELBASE / maxf(f0 * f0, 1.0)))
		var lat_demand := f0 * f0 * tan(absf(steer_in) * gd) / WHEELBASE
		var demand := DRIFT_LAT_DEMAND * (1.0 - 0.35 * maxf(bias, 0.0) + 0.3 * maxf(-bias, 0.0))
		if btn and f0 > AUTO_DRIFT_SPEED and lat_demand > demand:
			_commit_t += pdt
		else:
			_commit_t = maxf(0.0, _commit_t - pdt * 2.0)
		if not drifting and (_commit_t > AUTO_DRIFT_HOLD or (hand and f0 > 8.0 and absf(steer_in) > 0.2)):
			drifting = true
		if drifting:
			if not (btn or hand) or f0 < 7.0:
				drifting = false
			elif absf(steer_in) < 0.35 and not hand:
				_neutral_t += pdt
				if _neutral_t > 0.25:
					drifting = false  # straighten the wheel to catch the slide
			else:
				_neutral_t = 0.0
		# Back up: pull the stick down (or S / Down). Brakes first, then reverses.
		var back := Game.is_brake() and (not btn or (soft and f0 < 4.0))
		drift_style = bias
		return [steer_in, btn and not hand and not back, back, drifting, hand, soft]
	return _ai_inputs()


func _ai_inputs() -> Array:
	if world == null:
		return [0.0, false, false, false]
	ai_idx = world.nearest_index(global_position, ai_idx)
	var speed := absf(forward_speed)
	var look := int((8.0 + speed * 0.45) / 2.0)
	var target: Vector3 = world.point_at(ai_idx + look)
	var fwd := -global_transform.basis.z
	var right := global_transform.basis.x
	# Avoidance: if something is in our lane ahead, aim beside it instead.
	var shift := 0.0
	var blocked := false
	var reach := 10.0 + speed * 0.6
	var nearest := INF
	for o in obstacles:
		if o == self or not is_instance_valid(o) or not o.visible:
			continue
		var lp: Vector3 = to_local(o.global_position)
		if lp.z < -0.5 and lp.z > -reach and absf(lp.x) < 3.0 and -lp.z < nearest:
			nearest = -lp.z
			var side := -1.0 if lp.x > 0.0 else 1.0  # pass on the open side
			if absf(lp.x) < 0.4:
				side = 1.0 if world.road_distance(o.global_position + right * 3.5) < 6.5 else -1.0
			shift = side
			target = o.global_position + right * side * 3.6 - fwd * 1.5
			blocked = lp.z > -5.0 and absf(lp.x) < 2.3
	var to := target - global_position
	var ang := fwd.signed_angle_to(Vector3(to.x, 0, to.z), Vector3.UP)
	var t0: Vector3 = world.tangent_at(ai_idx + 4)
	var t1: Vector3 = world.tangent_at(ai_idx + 26)
	var turn := t0.angle_to(t1)
	var target_speed := lerpf(MAX_SPEED * 0.95, 20.0, clampf(turn / 1.1, 0.0, 1.0)) * ai_skill
	if shift != 0.0:
		target_speed = minf(target_speed, 18.0)
	if blocked:
		target_speed = minf(target_speed, 6.0)
	# Stuck (pinned against something)? Back up with opposite lock for a moment.
	if _reverse > 0.0:
		return [clampf(ang * 2.0, -1.0, 1.0), false, true, false]
	var steer := clampf(-ang * 2.4, -1.0, 1.0)
	return [steer, speed < target_speed, speed > target_speed + 4.0, turn > 0.9 and speed > 15.0 and shift == 0.0]  # rivals drift the big corners too


func _physics_process(dt: float) -> void:
	_crash_cooldown = maxf(0.0, _crash_cooldown - dt)
	if frozen:
		velocity = Vector3.ZERO
		forward_speed = 0.0
		sliding = false
		_smoke.emitting = false
		return
	var inp := _inputs()
	if not is_player and driver_active:
		_reverse = maxf(0.0, _reverse - dt)
		_stuck = _stuck + dt if absf(forward_speed) < 1.0 and _reverse <= 0.0 else 0.0
		if _stuck > 1.2:
			_stuck = 0.0
			_reverse = 1.0
	var steer_target: float = inp[0]
	var gas: bool = inp[1]
	var braking: bool = inp[2]
	var ebrake: bool = inp[3]
	var hand: bool = inp[4] if inp.size() > 4 else false
	var soft: bool = inp[5] if inp.size() > 5 else false
	_db = move_toward(_db, (0.55 if soft else 1.0) if ebrake else 0.0, dt * (5.0 if ebrake else 2.5))  # drift blend: no snapping
	# Steering is quick at low speed and calmer at high speed (less twitchy).
	var rate := (STEER_RATE if absf(steer_target) > absf(_steer) else STEER_RETURN) * lerpf(1.25, 0.8, clampf(forward_speed / MAX_SPEED, 0.0, 1.0))
	_steer = move_toward(_steer, steer_target, rate * dt)

	var fwd := -global_transform.basis.z
	var right := global_transform.basis.x
	var hv := Vector3(velocity.x, 0, velocity.z)
	var f := hv.dot(fwd)
	var l := hv.dot(right)

	# Ramps: ride the surface, launch off the top.
	var rh := _ramp_height(global_position)
	var was_on_ramp := _on_ramp
	_on_ramp = rh[0] > 0.05 and global_position.y >= rh[0] - 0.6 and global_position.y <= rh[0] + 0.35
	if _on_ramp:
		_ramp_slope = rh[1]
	var grounded := is_on_floor() or _on_ramp

	if world != null:
		_road_tick += 1
		if _road_tick % 60 == 0:
			_road_idx = -1  # periodic full resync (cheap once a second)
		var rd: Array = world.road_distance_near(global_position, _road_idx)
		_road_idx = rd[1]
		offroad = rd[0] > ROAD_HALF_OFF and not world.in_garage(global_position)
	var vmax := top_speed * flow_mult * (OFFROAD_FACTOR if offroad else 1.0)
	if boost_time > 0.0:
		boost_time -= dt
		vmax = top_speed * _boost_cap

	if grounded:
		if gas and not braking:
			var push := accel * (1.0 - pow(clampf(f / vmax, 0.0, 1.0), 2.0))
			f += push * dt * (1.8 if boost_time > 0.0 else 1.0)
		elif braking and is_player and ebrake and f > 0.5:
			f -= BRAKE * 0.6 * dt  # trail-braking: scrub speed, keep the slide
		elif braking:
			f -= (BRAKE if f > 0.5 else accel * 0.6) * dt
		else:
			f = move_toward(f, 0.0, COAST * dt)
		if f > vmax:
			f = move_toward(f, vmax, 12.0 * dt)
		if ebrake and not is_player:
			f = move_toward(f, 0.0, 2.0 * dt)  # drifting keeps most of your speed
		if hand:
			f = move_toward(f, 0.0, 4.0 * dt)  # e-brake bites, rear steps out
		f = maxf(f, -REVERSE_MAX)
		var grip := lerpf(GRIP, DRIFT_GRIP * (0.65 if hand else 1.0), _db) * grip_mult * (0.75 if offroad else 1.0)
		var scrub := minf(absf(l), grip * dt)
		var l0 := l
		l = move_toward(l, 0.0, grip * dt)
		if _db > 0.05:
			var cap := absf(f) * (0.45 + (0.12 if hand else 0.0))
			l = clampf(l, -cap * 0.85, cap * 0.85)  # cap slip angle: controllable, no spin-outs
			# Arcade drift: most sideways speed you shed is fed back into forward speed.
			if f > 0.0 and not hand and not braking:
				f = minf(f + absf(l0 - l) * 0.75 * _db, maxf(f, vmax * 0.9))
		elif absf(l) > 3.0:
			f -= scrub * 0.15 * signf(f)
		var v2 := maxf(f * f, 1.0)
		var grip_delta := minf(MAX_STEER, atan(GRIP * grip_mult * 1.05 * WHEELBASE / v2))
		# Drifting lets you turn about twice as tight as grip allows, not wildly more.
		var max_delta := lerpf(grip_delta, minf(MAX_STEER * 0.85, grip_delta * 1.45), _db)  # calm, steady drift rotation
		var yaw_target := f * tan(_steer * max_delta) / WHEELBASE
		_yaw_rate = lerpf(_yaw_rate, yaw_target, 1.0 - exp(-7.0 * dt))  # smooth, unhurried rotation in/out
		rotate_y(-_yaw_rate * dt)
		if is_player:
			if ebrake:
				if absf(f) > 10.0 and absf(l) > 2.0:
					drift_charge += dt
			elif drift_charge > 0.0:
				if drift_charge >= 0.5:
					boost_time = maxf(boost_time, (0.5 + minf(drift_charge, 2.0) * 0.5) * nitro)
					drift_boost.emit(drift_charge)
				drift_charge = 0.0
		if is_player and _on_boost(global_position) and boost_time < 1.0:
			if boost_time <= 0.0:
				boosted.emit()
			boost_time = 1.3 * nitro
	else:
		rotate_y(-_steer * 1.2 * dt)

	var nv := fwd * f + right * l
	velocity.x = nv.x
	velocity.z = nv.z

	# Vertical
	if _on_ramp:
		global_position.y = rh[0]
		velocity.y = 0.0
		floor_snap_length = 0.0
	elif was_on_ramp and global_position.y > 0.55:
		velocity.y = maxf(f * _ramp_slope * 1.25 + 1.5, 3.0)
		floor_snap_length = 0.0
		if is_player and f > 8.0:
			boost_time = maxf(boost_time, 1.4 * nitro)  # only you get a turbo off your ramps
			turbo.emit()
	elif is_on_floor() and absf(f) > 6.0 and _on_pad(Game.bouncers, global_position):
		velocity.y = BOUNCE_V  # boing (needs speed, so you can't farm it parked)
		floor_snap_length = 0.0
		_squash = 0.25
		if is_player:
			bounced.emit()
	elif is_on_floor():
		velocity.y = -0.5
		floor_snap_length = 0.4
	else:
		velocity.y -= (AIR_GRAVITY if velocity.y > -9.0 else GRAVITY) * dt
		floor_snap_length = 0.0

	var pre := Vector2(velocity.x, velocity.z).length()
	move_and_slide()
	var post := Vector2(velocity.x, velocity.z).length()
	if get_slide_collision_count() > 0 and pre - post > 4.0 and _crash_cooldown <= 0.0:
		var col := get_slide_collision(0)
		var n := col.get_normal()
		n.y = 0.0
		var hit_car := col.get_collider() is CharacterBody3D
		if hit_car:
			# Car-to-car: a soft nudge. Keep most of your speed, no bounce-back.
			var hv2 := Vector3(velocity.x, 0, velocity.z)
			if hv2.length() > 1.0:
				hv2 = hv2.normalized() * maxf(hv2.length(), pre * 0.75)
				velocity = Vector3(hv2.x, velocity.y, hv2.z)
			if n.length() > 0.1:
				velocity += n.normalized() * 0.6
			_crash_cooldown = 0.6
			_spark_t = 0.12
			crashed.emit((pre - post) * 0.35)
		elif pre - post > 7.0:
			if n.length() > 0.1:
				velocity += n.normalized() * minf(pre - post, 10.0) * 0.15
			_crash_cooldown = 0.5
			_spark_t = 0.25
			crashed.emit(pre - post)

	# Air time
	var now_air := not is_on_floor() and not _on_ramp and global_position.y > 0.5
	if now_air:
		air_time += dt
	elif airborne:
		if air_time > 0.25:
			landed.emit(air_time)
			_squash = clampf(air_time * 0.25, 0.08, 0.25)
		air_time = 0.0
	airborne = now_air

	var lat_acc := (l - _prev_l) / dt if dt > 0.0 else 0.0
	var long_acc := (f - _prev_f) / dt if dt > 0.0 else 0.0
	_prev_l = l
	_prev_f = f
	forward_speed = f
	sliding = grounded and absf(l) > 2.5 and absf(f) > 4.0
	_lay_skids(grounded and (sliding or (drifting and absf(f) > 6.0)))
	_update_trail((ebrake or flow_mult > 1.04) and grounded and absf(f) > 8.0)
	_update_visuals(dt, f, lat_acc, long_acc, braking or ebrake)


func _update_visuals(dt: float, f: float, lat_acc: float, long_acc: float, braking: bool) -> void:
	var yaw_rate_vis := -_steer * clampf(f / 10.0, -1.0, 1.0)
	var roll := clampf(yaw_rate_vis * absf(f) * 0.006, -0.12, 0.12)
	var pitch := clampf(-long_acc * 0.006, -0.08, 0.08)
	if airborne:
		pitch = clampf(-velocity.y * 0.03, -0.35, 0.35)
	_pivot.rotation.z = lerpf(_pivot.rotation.z, roll, 1.0 - exp(-8.0 * dt))
	_pivot.rotation.x = lerpf(_pivot.rotation.x, pitch, 1.0 - exp(-6.0 * dt))
	_squash = move_toward(_squash, 0.0, dt * 0.9)
	_pivot.scale = Vector3(1.0 + _squash * 0.5, 1.0 - _squash, 1.0 + _squash * 0.3)
	# While sliding, the front wheels point where the car is actually going
	# (visible counter-steer), otherwise they follow the steering input.
	var wheel_yaw := -_steer * 0.5
	var hv := Vector3(velocity.x, 0, velocity.z)
	if sliding and hv.length() > 4.0:
		var slip := (-global_transform.basis.z).signed_angle_to(hv, Vector3.UP)
		wheel_yaw = lerpf(wheel_yaw, clampf(slip, -0.6, 0.6), 0.75)
	for w in _front_wheels:
		w.rotation.y = lerp_angle(w.rotation.y, wheel_yaw, 1.0 - exp(-14.0 * dt))
	_wheel_spin += f * dt / WHEEL_R
	for s in _all_wheels:
		s.rotation.x = -_wheel_spin
	_smoke.emitting = sliding or (boost_time > 0.0 and absf(f) > 5.0)
	_spark_t = maxf(0.0, _spark_t - dt)
	var lvl := mt_level() if is_player else 0
	if lvl > 0:
		_sparks.material_override = Game.glow([Color(1, 1, 1), Color(0.3, 0.6, 1.0), Color(1.0, 0.55, 0.15), Color(1.0, 0.3, 0.85)][lvl], 5.0)
	else:
		_sparks.material_override = Game.glow(Color(1.0, 0.75, 0.3), 4.0)
	_sparks.emitting = _spark_t > 0.0 or lvl > 0 or (sliding and drift_charge > 1.0 and absf(f) > 10.0)
	# Drift smoke shows the charge: white -> cyan (boost ready) -> pink (max).
	var sc := Color(1, 1, 1, 0.75)
	if drift_charge >= 1.4:
		sc = Color(1.0, 0.4, 0.8, 0.85)
	elif drift_charge >= 0.5:
		sc = Color(0.4, 0.95, 1.0, 0.85)
	_smoke_mat.albedo_color = sc
	_flame.visible = boost_time > 0.0
	if _flame.visible:
		_flame.scale = Vector3.ONE * (0.8 + randf() * 0.4)
	_tail_mat.emission_energy_multiplier = 3.0 if braking else 1.0
	if sliding:
		_skid_timer -= dt
		if _skid_timer <= 0.0:
			_skid_timer = 0.035
			for x in [-1.0, 1.0]:
				var p := to_global(Vector3(x, 0, 1.3))
				p.y = (global_position.y if _on_ramp else 0.0) + 0.045
				_skids.set_instance_transform(_skid_i, Transform3D(Basis(Vector3.UP, rotation.y), p))
				_skid_i = (_skid_i + 1) % _skids.instance_count
