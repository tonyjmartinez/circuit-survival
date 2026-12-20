extends Node3D
## Sunny toy-town world: soft grass, one curbed race circuit right next to
## your yard, round trees, a few pastel houses, a grandstand, puffy clouds.
##
## Exposes `loop` (closed, dense polyline of the circuit, ~2 m spacing, in
## race direction) and helpers for distances/tangents along it.

const ROAD_WIDTH := 14.0
const LOOP_CTRL := [
	Vector2(-70, -40), Vector2(30, -40), Vector2(100, -72), Vector2(126, -150),
	Vector2(92, -232), Vector2(0, -258), Vector2(-92, -236), Vector2(-132, -160), Vector2(-116, -82),
]
const START_LINE := Vector3(-30, 0, -35.4)  # on the spline; race goes +x here

var loop := PackedVector3Array()
var start_idx := 0
var _loop2 := PackedVector2Array()
var _rng := RandomNumberGenerator.new()
var _keepout: Array = []  # [Vector2 center, radius]


func _ready() -> void:
	_rng.seed = 2026
	_loop2 = _sample_closed(LOOP_CTRL, 2.0)
	for p in _loop2:
		loop.append(Vector3(p.x, 0, p.y))
	start_idx = nearest_index(START_LINE)
	_keepout.append([Vector2(0, 0), 26.0])        # yard
	_keepout.append([Vector2(-60, 10), 42.0])     # stunt park
	_build_ground()
	_build_road()
	_build_start()
	_build_houses()
	_build_trees()
	_build_clouds()
	_build_walls()


# --- Track math ---------------------------------------------------------------

static func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


func _sample_closed(pts: Array, step: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	for i in range(n):
		var p0: Vector2 = pts[(i - 1 + n) % n]
		var p1: Vector2 = pts[i]
		var p2: Vector2 = pts[(i + 1) % n]
		var p3: Vector2 = pts[(i + 2) % n]
		var steps := maxi(2, int(p1.distance_to(p2) / step))
		for s in range(steps):
			out.append(_catmull(p0, p1, p2, p3, float(s) / steps))
	return out


func nearest_index(p: Vector3, hint := -1, window := 40) -> int:
	var q := Vector2(p.x, p.z)
	var n := _loop2.size()
	var best := 0
	var best_d := INF
	if hint < 0:
		for i in range(n):
			var d := q.distance_squared_to(_loop2[i])
			if d < best_d:
				best_d = d
				best = i
	else:
		for k in range(-window / 4, window):
			var i := (hint + k + n) % n
			var d := q.distance_squared_to(_loop2[i])
			if d < best_d:
				best_d = d
				best = i
	return best


func point_at(i: int) -> Vector3:
	return loop[(i % loop.size() + loop.size()) % loop.size()]


func tangent_at(i: int) -> Vector3:
	return (point_at(i + 1) - point_at(i - 1)).normalized()


func road_distance(p: Vector3) -> float:
	var q := Vector2(p.x, p.z)
	var best := INF
	for i in range(0, _loop2.size(), 2):
		best = minf(best, q.distance_squared_to(_loop2[i]))
	return sqrt(best)


func _clear(c: Vector2, r: float) -> bool:
	if road_distance(Vector3(c.x, 0, c.y)) < r + ROAD_WIDTH * 0.5 + 5.0:
		return false
	for k in _keepout:
		if c.distance_to(k[0]) < r + k[1]:
			return false
	return true


# --- Ground & road ----------------------------------------------------------

func _build_ground() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode diffuse_lambert_wrap, specular_disabled;
varying vec3 wpos;
float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wpos.xz;
	float big = noise(p * 0.012) * 0.65 + noise(p * 0.04) * 0.35;
	vec3 a = vec3(0.52, 0.74, 0.42);
	vec3 b = vec3(0.62, 0.8, 0.46);
	vec3 col = mix(a, b, smoothstep(0.35, 0.7, big));
	float stripes = step(0.5, fract((p.x + p.y) * 0.05));
	col *= 0.97 + 0.03 * stripes;
	vec2 y = abs(p - vec2(0.0, -3.0));
	float yard = 1.0 - step(15.5, max(y.x, y.y * 0.85));
	vec2 tile = abs(fract(p / 3.0) - 0.5);
	vec3 pave = vec3(0.86, 0.8, 0.72) * (1.0 - 0.06 * step(0.47, max(tile.x, tile.y)));
	float drive = (1.0 - step(5.0, abs(p.x))) * step(-34.0, p.y) * (1.0 - step(-10.0, p.y));
	col = mix(col, pave, max(yard, drive));
	ALBEDO = pow(col, vec3(2.2));
	ROUGHNESS = 1.0;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1600, 1600)
	mi.mesh = pm
	mi.material_override = m
	mi.position = Vector3(0, 0, -120)
	add_child(mi)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1600, 1, 1600)
	cs.shape = shape
	cs.position = Vector3(0, -0.5, -120)
	body.add_child(cs)
	add_child(body)


func _build_road() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, specular_disabled;
void fragment() {
	float u = abs(UV.x - 0.5);
	vec3 col = vec3(0.55, 0.56, 0.6);
	float edge = step(0.41, u) * (1.0 - step(0.43, u));
	float center = (1.0 - step(0.008, u)) * step(fract(UV.y * 2.5), 0.5);
	col = mix(col, vec3(1.0), edge);
	col = mix(col, vec3(1.0, 0.85, 0.3), center);
	float curb = step(0.44, u);
	vec3 cc = mix(vec3(0.95, 0.25, 0.25), vec3(1.0), step(0.5, fract(UV.y * 4.0)));
	col = mix(col, cc, curb);
	ALBEDO = pow(col, vec3(2.2));
	ROUGHNESS = 0.9;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var p := _loop2.duplicate()
	p.append(_loop2[0])
	var n := p.size()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := ROAD_WIDTH / 2.0 + 1.2
	var dist := 0.0
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	var prev_v := 0.0
	for i in range(n):
		var m2 := _loop2.size()
		var t := (_loop2[(i + 1) % m2] - _loop2[(i - 1 + m2) % m2]).normalized()
		var perp := Vector2(-t.y, t.x)
		if i > 0:
			dist += p[i].distance_to(p[i - 1])
		var l := Vector3(p[i].x + perp.x * half, 0.03, p[i].y + perp.y * half)
		var r := Vector3(p[i].x - perp.x * half, 0.03, p[i].y - perp.y * half)
		var v := dist / ROAD_WIDTH
		if i > 0:
			for q in [[prev_l, 0.0, prev_v], [prev_r, 1.0, prev_v], [l, 0.0, v], [prev_r, 1.0, prev_v], [r, 1.0, v], [l, 0.0, v]]:
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(q[1], q[2]))
				st.add_vertex(q[0])
		prev_l = l
		prev_r = r
		prev_v = v
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_start() -> void:
	var s := Node3D.new()
	s.position = START_LINE
	add_child(s)
	var white := Game.mat(Color(1, 1, 1))
	var dark := Game.mat(Color(0.15, 0.15, 0.2))
	# Checkered line across the road (road runs along x here)
	for i in range(14):
		for j in range(2):
			Game.box(s, Vector3(0.7, 0.02, 1.0), Vector3(-0.35 + j * 0.7, 0.05, -6.5 + i), white if (i + j) % 2 == 0 else dark)
	# Arch
	var red := Game.mat(Color(0.95, 0.3, 0.3))
	for z in [-8.6, 8.6]:
		Game.cylinder(s, 0.45, 0.55, 8.0, Vector3(0, 4.0, z), red, true)
		Game.sphere(s, 0.7, Vector3(0, 8.2, z), Game.mat(Game.YELLOW), true)
	Game.box(s, Vector3(1.2, 2.0, 18.0), Vector3(0, 7.2, 0), Game.mat(Color(0.98, 0.98, 0.95)), true)
	for i in range(18):
		Game.box(s, Vector3(1.22, 0.5, 1.0), Vector3(0, 6.45 if i % 2 == 0 else 7.95, -8.5 + i), dark)
	for face in [-1.0, 1.0]:
		var t := Label3D.new()
		t.text = "RACE"
		t.font_size = 140
		t.pixel_size = 0.01
		t.modulate = Color(0.95, 0.3, 0.3)
		t.outline_size = 0
		t.position = Vector3(0.62 * face, 7.2, 0)
		t.rotation_degrees = Vector3(0, 90.0 * face, 0)
		s.add_child(t)
	# Grandstand across the road from the start, outside the loop
	var stand := Node3D.new()
	stand.position = Vector3(-35, 0, -54)
	add_child(stand)
	var seat_cols := [Game.PINK, Game.BLUE, Game.YELLOW, Game.MINT]
	for row in range(4):
		Game.box(stand, Vector3(26, 0.8, 1.4), Vector3(0, 0.4 + row * 0.8, -row * 1.4), Game.mat(Color(0.9, 0.88, 0.85)), true)
		for k in range(12):
			Game.box(stand, Vector3(1.2, 0.5, 0.8), Vector3(-11 + k * 2.0, 1.05 + row * 0.8, -row * 1.4), Game.mat(seat_cols[(k + row) % 4]))
	Game.box(stand, Vector3(27, 0.4, 7), Vector3(0, 5.2, -2.5), Game.mat(Color(0.35, 0.65, 0.95)), true)
	for x in [-13.0, 13.0]:
		Game.cylinder(stand, 0.2, 0.2, 5.2, Vector3(x, 2.6, 0.6), white, true)
	_static(stand, Vector3(27, 5, 6), Vector3(0, 2.5, -2.5))
	# Bunting flags along the start straight
	var flag_cols := [Game.PINK, Game.YELLOW, Game.BLUE, Game.MINT, Game.ORANGE]
	for i in range(10):
		var x := -18.0 + i * 6.0
		if absf(x) < 7.0:
			continue
		var f := Game.box(self, Vector3(0.05, 0.9, 0.7), Vector3(x, 3.4, -26.0), Game.mat(flag_cols[i % 5]))
		f.rotation.x = 0.2
	for x in [-21.0, -7.0, 7.0, 39.0]:
		Game.cylinder(self, 0.08, 0.08, 4.0, Vector3(x, 2.0, -26.0), white, true)
	_keepout.append([Vector2(-35, -56), 16.0])


func _static(parent: Node3D, size: Vector3, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = pos
	body.add_child(cs)
	parent.add_child(body)


# --- Scenery ----------------------------------------------------------------

func _house(c: Vector2, rot: float, wall: Color, roof: Color, size := Vector3(8, 4.5, 7)) -> void:
	var h := Node3D.new()
	h.position = Vector3(c.x, 0, c.y)
	h.rotation.y = rot
	add_child(h)
	Game.box(h, size, Vector3(0, size.y / 2.0, 0), Game.mat(wall), true)
	var roof_mesh := PrismMesh.new()
	roof_mesh.size = Vector3(size.x + 1.0, 3.0, size.z + 1.0)
	var r := MeshInstance3D.new()
	r.mesh = roof_mesh
	r.material_override = Game.mat(roof)
	r.position = Vector3(0, size.y + 1.5, 0)
	r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	h.add_child(r)
	var win := Game.mat(Color(0.55, 0.8, 1.0), 0.3)
	var frame := Game.mat(Color(1, 1, 1))
	for x in [-size.x * 0.28, size.x * 0.28]:
		Game.box(h, Vector3(1.5, 1.5, 0.1), Vector3(x, size.y * 0.55, size.z / 2.0 + 0.02), frame)
		Game.box(h, Vector3(1.2, 1.2, 0.12), Vector3(x, size.y * 0.55, size.z / 2.0 + 0.03), win)
	Game.box(h, Vector3(1.4, 2.4, 0.12), Vector3(0, 1.2, size.z / 2.0 + 0.03), Game.mat(Color(0.6, 0.38, 0.25)))
	_static(h, size, Vector3(0, size.y / 2.0, 0))
	_keepout.append([c, maxf(size.x, size.z) * 0.8])


func _build_houses() -> void:
	_house(Vector2(48, 12), -0.4, Color(1.0, 0.85, 0.75), Color(0.95, 0.4, 0.35))
	_house(Vector2(62, 34), 0.2, Color(0.85, 0.95, 0.85), Color(0.35, 0.65, 0.7))
	_house(Vector2(34, 44), 0.6, Color(0.92, 0.88, 1.0), Color(0.9, 0.5, 0.6), Vector3(7, 4, 6))
	_house(Vector2(0, -150), 0.3, Color(1.0, 0.95, 0.75), Color(0.45, 0.55, 0.9), Vector3(10, 5, 8))
	_house(Vector2(-30, -175), -0.5, Color(0.85, 0.92, 1.0), Color(0.95, 0.55, 0.3))
	_house(Vector2(35, -125), 1.2, Color(1.0, 0.88, 0.9), Color(0.45, 0.7, 0.45), Vector3(7, 4, 6))
	_house(Vector2(190, -120), 0.0, Color(1.0, 0.9, 0.8), Color(0.9, 0.35, 0.35))
	_house(Vector2(-200, -60), 0.9, Color(0.88, 0.95, 0.88), Color(0.5, 0.5, 0.85))


func _build_trees() -> void:
	var leaves_a: Array[Transform3D] = []
	var leaves_b: Array[Transform3D] = []
	var trunks: Array[Transform3D] = []
	var tries := 0
	while trunks.size() < 140 and tries < 4000:
		tries += 1
		var p := Vector2(_rng.randf_range(-300, 300), _rng.randf_range(-420, 160))
		if not _clear(p, 3.0):
			continue
		var s := _rng.randf_range(0.8, 1.6)
		trunks.append(Transform3D(Basis.from_scale(Vector3(s, s, s)), Vector3(p.x, 1.0 * s, p.y)))
		var xf := Transform3D(Basis.from_scale(Vector3(s, s * 0.95, s)), Vector3(p.x, 3.2 * s, p.y))
		if _rng.randf() < 0.5:
			leaves_a.append(xf)
		else:
			leaves_b.append(xf)
	var ball := SphereMesh.new()
	ball.radius = 1.9
	ball.height = 3.6
	ball.radial_segments = 12
	ball.rings = 6
	_multimesh(ball, leaves_a, Game.mat(Color(0.3, 0.68, 0.32)), true)
	_multimesh(ball, leaves_b, Game.mat(Color(0.42, 0.78, 0.3)), true)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.22
	trunk.bottom_radius = 0.3
	trunk.height = 2.0
	trunk.radial_segments = 6
	_multimesh(trunk, trunks, Game.mat(Color(0.55, 0.38, 0.25)), true)


func _build_clouds() -> void:
	var white := Game.flat(Color(1, 1, 1))
	for i in range(14):
		var c := Node3D.new()
		var a := _rng.randf() * TAU
		var r := _rng.randf_range(250, 600)
		c.position = Vector3(cos(a) * r, _rng.randf_range(70, 120), sin(a) * r - 120)
		add_child(c)
		for k in range(_rng.randi_range(3, 5)):
			Game.sphere(c, _rng.randf_range(8, 14), Vector3(k * 10.0 - 15.0, _rng.randf_range(-2, 3), _rng.randf_range(-4, 4)), white, false, 0.6)


func _multimesh(mesh: Mesh, xforms: Array[Transform3D], material: Material, shadows: bool) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _build_walls() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	for i in range(4):
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		var horizontal := i < 2
		shape.size = Vector3(800, 20, 2) if horizontal else Vector3(2, 20, 800)
		cs.shape = shape
		var sgn := -1.0 if i % 2 == 0 else 1.0
		cs.position = Vector3(0, 10, -120 + sgn * 330) if horizontal else Vector3(sgn * 330, 10, -120)
		body.add_child(cs)
