extends Node3D
## Neon night toy city: one curbed race circuit right next to your yard,
## lined with chunky towers (lit windows, neon signs), glowing street lamps,
## a few dark park trees in the infield.
##
## Exposes `loop` (closed, dense polyline of the circuit, ~2 m spacing, in
## race direction) and helpers for distances/tangents along it.

const ROAD_WIDTH := 14.0
## City-block circuit: corners of a grid route (travel order), each rounded
## with a short fillet so it drives like 90-degree street corners.
const LOOP_CTRL := [
	Vector2(50, -35.4), Vector2(50, -80), Vector2(120, -80), Vector2(120, -170),
	Vector2(60, -170), Vector2(60, -250), Vector2(-40, -250), Vector2(-40, -200),
	Vector2(-120, -200), Vector2(-120, -120), Vector2(-160, -120), Vector2(-160, -35.4),
]
const CORNER_R := 14.0
const START_LINE := Vector3(-30, 0, -35.4)  # on the spline; race goes +x here
const START_LINE_2D := Vector2(-30, -35.4)

var loop := PackedVector3Array()
var start_idx := 0
var _loop2 := PackedVector2Array()
var _rng := RandomNumberGenerator.new()
var _keepout: Array = []  # [Vector2 center, radius]
var corner_signs := 0
var beacons := 0


func _ready() -> void:
	_rng.seed = 2026
	_loop2 = _sample_streets(LOOP_CTRL, CORNER_R, 2.0)
	for p in _loop2:
		loop.append(Vector3(p.x, 0, p.y))
	start_idx = nearest_index(START_LINE)
	_keepout.append([Vector2(0, 0), 26.0])        # yard
	_keepout.append([Vector2(-60, 10), 42.0])     # stunt park
	_build_ground()
	_build_road()
	_build_start()
	_build_city()
	_build_lamps()
	_build_corner_signs()
	_build_trees()
	_build_walls()


# --- Track math ---------------------------------------------------------------

func _sample_streets(pts: Array, r: float, step: float) -> PackedVector2Array:
	# Dense polyline: straight runs between corners, quadratic-bezier fillets
	# (tangent points r before/after each corner) at the corners.
	var dense := PackedVector2Array()
	var n := pts.size()
	for i in range(n):
		var p: Vector2 = pts[(i - 1 + n) % n]
		var c: Vector2 = pts[i]
		var q: Vector2 = pts[(i + 1) % n]
		var a := c - (c - p).normalized() * r
		var b := c + (q - c).normalized() * r
		for k in range(8):
			var t := k / 8.0
			dense.append(a.lerp(c, t).lerp(c.lerp(b, t), t))
		dense.append(b)
	# Resample at an even step so indices map to distance.
	var out := PackedVector2Array()
	var carry := 0.0
	var m := dense.size()
	for i in range(m):
		var u := dense[i]
		var v := dense[(i + 1) % m]
		var seg := u.distance_to(v)
		var d := carry
		while d < seg:
			out.append(u.lerp(v, d / seg))
			d += step
		carry = d - seg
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


## Cheap per-frame version: searches a window around `hint` (a loop index the
## caller keeps) and returns [distance, new_hint]. Full scan when hint < 0.
func road_distance_near(p: Vector3, hint: int) -> Array:
	var i := nearest_index(p, hint, 24) if hint >= 0 else nearest_index(p)
	var q := Vector2(p.x, p.z)
	return [q.distance_to(_loop2[i]), i]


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
	float big = noise(p * 0.02) * 0.6 + noise(p * 0.08) * 0.4;
	vec2 slab = abs(fract(p / 6.0) - 0.5);
	vec3 col = mix(vec3(0.2, 0.19, 0.27), vec3(0.25, 0.23, 0.32), big);
	col *= 1.0 - 0.18 * step(0.48, max(slab.x, slab.y));
	vec2 y = abs(p - vec2(0.0, -3.0));
	float yard = 1.0 - step(15.5, max(y.x, y.y * 0.85));
	vec2 tile = abs(fract(p / 3.0) - 0.5);
	vec3 pave = vec3(0.55, 0.5, 0.56) * (1.0 - 0.1 * step(0.47, max(tile.x, tile.y)));
	float drive = (1.0 - step(5.0, abs(p.x))) * step(-34.0, p.y) * (1.0 - step(-10.0, p.y));
	col = mix(col, pave, max(yard, drive));
	float wet = smoothstep(0.55, 0.8, noise(p * 0.05));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = pow(col, vec3(2.2)) * (1.0 - wet * 0.3);
	EMISSION = pow(vec3(0.6, 0.15, 0.55), vec3(2.2)) * fres * (0.05 + 0.25 * wet);
	ROUGHNESS = mix(1.0, 0.25, wet);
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
render_mode cull_disabled, specular_schlick_ggx;
varying vec3 wpos;
float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float u = abs(UV.x - 0.5);
	float grain = noise(wpos.xz * 1.7) * 0.5 + noise(wpos.xz * 0.23) * 0.5;
	vec3 col = mix(vec3(0.17, 0.17, 0.24), vec3(0.24, 0.24, 0.32), grain);
	float edge = step(0.41, u) * (1.0 - step(0.43, u));
	float center = (1.0 - step(0.008, u)) * step(fract(UV.y * 2.5), 0.5);
	float curb = step(0.44, u);
	vec3 cc = mix(vec3(1.0, 0.3, 0.6), vec3(1.0), step(0.5, fract(UV.y * 4.0)));
	col = mix(col, vec3(0.4, 1.0, 1.0), edge);
	col = mix(col, vec3(1.0, 0.85, 0.3), center);
	col = mix(col, cc, curb);
	// Rain-wet asphalt: puddles + a view-angle sheen tinted like the neon sky.
	float puddle = smoothstep(0.5, 0.72, noise(wpos.xz * 0.07) * 0.75 + noise(wpos.xz * 0.4) * 0.25);
	float asphalt = 1.0 - max(curb, max(edge, center));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	// Streaky vertical-ish smears like neon reflected in wet tarmac.
	float smear = noise(vec2(wpos.x * 0.9, wpos.z * 0.12)) * noise(vec2(wpos.x * 0.12, wpos.z * 0.9));
	vec3 refl = mix(vec3(0.75, 0.15, 0.6), vec3(0.15, 0.7, 1.0), noise(wpos.xz * 0.015));
	ALBEDO = pow(col, vec3(2.2)) * (1.0 - puddle * 0.45 * asphalt);
	EMISSION = pow(vec3(0.4, 1.0, 1.0), vec3(2.2)) * edge * 1.6 + pow(vec3(1.0, 0.85, 0.3), vec3(2.2)) * center * 1.2 + pow(cc, vec3(2.2)) * curb * 0.35;
	EMISSION += pow(refl, vec3(2.2)) * fres * asphalt * (0.1 + puddle * (0.5 + 1.6 * smear));
	ROUGHNESS = mix(0.85, 0.12, puddle * asphalt);
	METALLIC = 0.0;
	SPECULAR = 0.5 + 0.4 * puddle;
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
	for y in [6.1, 8.3]:
		Game.box(s, Vector3(1.3, 0.12, 18.4), Vector3(0, y, 0), Game.glow(Color(0.3, 1.0, 1.0), 3.0))
	for z in [-8.6, 8.6]:
		Game.box(s, Vector3(0.12, 7.6, 1.2), Vector3(0, 3.8, z), Game.glow(Color(1.0, 0.3, 0.6), 2.5))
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
	var flag_cols := [Color(1, 0.3, 0.35), Game.YELLOW, Color(1, 0.3, 0.35), Game.PINK, Game.ORANGE]
	for i in range(10):
		var x := -18.0 + i * 6.0
		if absf(x) < 7.0:
			continue
		Game.sphere(self, 0.45, Vector3(x, 3.4, -26.0), Game.glow(flag_cols[i % 5], 2.2), false, 1.3)
	for x in [-21.0, -7.0, 7.0, 39.0]:
		Game.cylinder(self, 0.08, 0.08, 4.0, Vector3(x, 2.0, -26.0), white, true)
	Game.bake(s)
	Game.bake(stand)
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

const NEON := [Color(1.0, 0.25, 0.65), Color(0.2, 0.95, 1.0), Color(0.7, 0.35, 1.0), Color(1.0, 0.85, 0.25), Color(0.4, 1.0, 0.55)]
const TOWER_TINTS := [Color(0.35, 0.3, 0.5), Color(0.28, 0.32, 0.45), Color(0.45, 0.32, 0.45), Color(0.3, 0.38, 0.42)]


func _tower_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
varying flat vec4 tint;
varying vec3 wpos;
varying vec3 wnorm;
float h(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
void vertex() {
	tint = INSTANCE_CUSTOM;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec2 f = abs(wnorm.x) > 0.5 ? vec2(wpos.z, wpos.y) : vec2(wpos.x, wpos.y);
	vec2 cell = floor(f / vec2(2.4, 3.2));
	vec2 l = fract(f / vec2(2.4, 3.2));
	float win = step(0.18, l.x) * step(l.x, 0.82) * step(0.28, l.y) * step(l.y, 0.78);
	float seed = h(cell + tint.a * 97.0);
	float lit = step(0.5, seed);
	// A few windows switch on/off now and then so the city feels alive.
	lit = abs(lit - step(0.985, h(cell * 0.37 + floor(TIME * 0.25 + seed * 7.0))));
	float side = 1.0 - step(0.5, abs(wnorm.y));
	float y = wpos.y;
	vec3 wc = mix(vec3(1.0, 0.78, 0.5), vec3(0.6, 0.82, 1.0), step(0.6, h(cell * 1.7 + tint.a)));
	wc = mix(wc, vec3(1.0, 0.45, 0.75), step(0.93, h(cell * 2.3 + tint.a)));  // the odd pink room
	// Facade: vertical panel seams, darker toward the top.
	float seam = step(0.96, fract(f.x / 4.8));
	vec3 base = pow(tint.rgb, vec3(2.2)) * mix(1.15, 0.55, smoothstep(0.0, 70.0, y)) * (1.0 - seam * 0.35);
	// Street-level shopfronts: glowing glass with mullions under a neon awning line.
	float shopzone = 1.0 - step(3.6, y);
	float bay = fract(f.x / 5.0);
	float glass = step(0.08, bay) * step(bay, 0.92) * step(0.35, y) * (1.0 - step(2.7, y));
	float awning = step(3.0, y) * (1.0 - step(3.35, y));
	vec3 shopc = 0.5 + 0.5 * cos(6.2832 * (h(vec2(floor(f.x / 5.0), tint.a * 31.0)) + vec3(0.0, 0.33, 0.67)));
	shopc = mix(shopc, vec3(1.0, 0.85, 0.65), 0.55);  // mostly warm shop light, a hint of colour
	ALBEDO = base * (1.0 - win * 0.6 * (1.0 - shopzone));
	vec3 e = pow(wc, vec3(2.2)) * win * lit * step(4.0, y) * 1.3;
	e += pow(shopc, vec3(2.2)) * glass * 0.45 * step(0.3, h(vec2(floor(f.x / 5.0), tint.a))) + pow(shopc, vec3(2.2)) * awning * 1.6;
	EMISSION = e * side;
	ROUGHNESS = 0.7;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _build_city() -> void:
	var towers: Array = []  # [Transform3D, Color custom]
	var signs := {}         # color index -> Array[Transform3D]
	for k in range(NEON.size()):
		signs[k] = [] as Array[Transform3D]
	var placed: Array = []  # [Vector2, radius]
	var n := _loop2.size()
	for ring in [[24.0, 34.0, 8.0, 26.0], [52.0, 78.0, 14.0, 55.0]]:
		for i in range(0, n, 5):
			var t := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
			var perp := Vector2(-t.y, t.x)
			for side in [-1.0, 1.0]:
				var off: float = _rng.randf_range(ring[0], ring[1])
				var c: Vector2 = _loop2[i] + perp * side * off
				var w := _rng.randf_range(7.0, 12.0)
				var d := _rng.randf_range(7.0, 12.0)
				var r := maxf(w, d) * 0.6
				if road_distance(Vector3(c.x, 0, c.y)) < ROAD_WIDTH * 0.5 + r + 6.0:
					continue
				var ok := true
				for k in _keepout:
					if c.distance_to(k[0]) < r + k[1]:
						ok = false
						break
				for p in placed:
					if ok and c.distance_to(p[0]) < r + p[1] + 2.0:
						ok = false
				if not ok:
					continue
				placed.append([c, r])
				var hgt := _rng.randf_range(ring[2], ring[3])
				var yaw := atan2(t.x, t.y)
				var basis := Basis(Vector3.UP, yaw)
				towers.append([Transform3D(basis * Basis.from_scale(Vector3(w, hgt, d)), Vector3(c.x, hgt * 0.5, c.y)),
					Color(TOWER_TINTS[_rng.randi() % TOWER_TINTS.size()], _rng.randf())])
				var body := StaticBody3D.new()
				var cs := CollisionShape3D.new()
				var shape := BoxShape3D.new()
				shape.size = Vector3(w, hgt, d)
				cs.shape = shape
				body.transform = Transform3D(basis, Vector3(c.x, hgt * 0.5, c.y))
				body.add_child(cs)
				add_child(body)
				# Neon: a vertical sign facing the road and a glowing roof band.
				# Tower local +x points back toward the road for this side.
				var ci := _rng.randi() % NEON.size()
				var sz := _rng.randf_range(-d * 0.35, d * 0.35)
				var sh := minf(hgt * 0.6, 9.0)
				var local := Vector3(side * (w * 0.5 + 0.3), minf(hgt - sh * 0.5 - 1.0, 3.0 + sh * 0.5), sz)
				signs[ci].append(Transform3D(basis * Basis.from_scale(Vector3(0.35, sh, 1.4)), Vector3(c.x, 0, c.y) + basis * local))
				var ci2 := (ci + 1 + _rng.randi() % (NEON.size() - 1)) % NEON.size()
				signs[ci2].append(Transform3D(basis * Basis.from_scale(Vector3(w + 0.3, 0.35, d + 0.3)), Vector3(c.x, hgt - 0.6, c.y)))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = towers.size()
	for i in range(towers.size()):
		mm.set_instance_transform(i, towers[i][0])
		mm.set_instance_custom_data(i, towers[i][1])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = _tower_material()
	add_child(mmi)
	for k in signs.keys():
		_multimesh(BoxMesh.new(), signs[k], Game.glow(NEON[k], 3.5), false)
	# Blinking red aircraft beacons on the tall towers (one draw call).
	var tops: Array[Transform3D] = []
	for tw in towers:
		var xf: Transform3D = tw[0]
		var hgt2: float = xf.basis.get_scale().y
		if hgt2 > 28.0:
			tops.append(Transform3D(Basis(), xf.origin + Vector3(0, hgt2 * 0.5 + 0.5, 0)))
	var bead := SphereMesh.new()
	bead.radius = 0.45
	bead.height = 0.9
	bead.radial_segments = 8
	bead.rings = 4
	var bsh := Shader.new()
	bsh.code = """
shader_type spatial;
render_mode unshaded, fog_disabled;
varying float ph;
void vertex() { ph = fract(float(INSTANCE_ID) * 0.618); }
void fragment() {
	float on = step(0.55, fract(TIME * 0.6 + ph));
	ALBEDO = vec3(1.0, 0.12, 0.1) * (0.25 + 3.5 * on);
}
"""
	var bm := ShaderMaterial.new()
	bm.shader = bsh
	_multimesh(bead, tops, bm, false)
	beacons = tops.size()


func _build_lamps() -> void:
	var poles: Array[Transform3D] = []
	var heads: Array[Transform3D] = []
	var n := _loop2.size()
	for i in range(0, n, 16):
		var t := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
		var perp := Vector2(-t.y, t.x)
		for side in [-1.0, 1.0]:
			var c: Vector2 = _loop2[i] + perp * side * (ROAD_WIDTH * 0.5 + 2.6)
			if road_distance(Vector3(c.x, 0, c.y)) < ROAD_WIDTH * 0.5 + 1.5:
				continue
			if Vector2(c.x, c.y).distance_to(START_LINE_2D) < 12.0:
				continue
			poles.append(Transform3D(Basis(), Vector3(c.x, 2.5, c.y)))
			var hc: Vector2 = c - perp * side * 1.0
			heads.append(Transform3D(Basis(), Vector3(hc.x, 5.0, hc.y)))
	var pole := CylinderMesh.new()
	pole.top_radius = 0.1
	pole.bottom_radius = 0.14
	pole.height = 5.0
	pole.radial_segments = 6
	_multimesh(pole, poles, Game.mat(Color(0.3, 0.3, 0.38)), false)
	var head := SphereMesh.new()
	head.radius = 0.45
	head.height = 0.6
	head.radial_segments = 10
	head.rings = 5
	_multimesh(head, heads, Game.glow(Color(1.0, 0.85, 0.6), 3.0), false)
	# Fake light pools under every lamp: one draw call, zero lights.
	var pools: Array[Transform3D] = []
	for h in heads:
		pools.append(Transform3D(Basis(), Vector3(h.origin.x, 0.05, h.origin.z)))
	var quad := PlaneMesh.new()
	quad.size = Vector2(13, 13)
	_multimesh(quad, pools, Game.pool_material(Color(1.0, 0.8, 0.55, 0.35)), false)


func _build_corner_signs() -> void:
	# Neon chevron boards on the outside of every street corner, facing the
	# traffic coming in, pointing the way the road turns.
	var boards := Node3D.new()
	add_child(boards)
	var dark := Game.mat(Color(0.1, 0.08, 0.16))
	var pole := Game.mat(Color(0.3, 0.3, 0.38))
	var n := LOOP_CTRL.size()
	for i in range(n):
		var p: Vector2 = LOOP_CTRL[(i - 1 + n) % n]
		var c: Vector2 = LOOP_CTRL[i]
		var q: Vector2 = LOOP_CTRL[(i + 1) % n]
		var din := (c - p).normalized()
		var dout := (q - c).normalized()
		var out := (din - dout).normalized()  # away from the inside of the turn
		var at := c + out * 7.5
		var right_turn := Vector2(-din.y, din.x).dot(dout) > 0.0  # viewer's right = (-fz, fx)
		var col: Color = Color(1.0, 0.3, 0.65) if right_turn else Color(0.3, 0.95, 1.0)
		var holder := Node3D.new()
		holder.position = Vector3(at.x, 0, at.y)
		holder.rotation.y = atan2(-din.x, -din.y)  # local +z faces the incoming car
		holder.scale = Vector3.ONE * 1.4
		boards.add_child(holder)
		Game.box(holder, Vector3(6.4, 2.0, 0.25), Vector3(0, 2.6, 0), dark)
		Game.box(holder, Vector3(6.6, 0.12, 0.3), Vector3(0, 3.65, 0), Game.glow(col, 2.5))
		Game.box(holder, Vector3(6.6, 0.12, 0.3), Vector3(0, 1.55, 0), Game.glow(col, 2.5))
		for x in [-2.6, 2.6]:
			Game.box(holder, Vector3(0.2, 1.6, 0.2), Vector3(x, 0.8, 0), pole)
		var t := Label3D.new()
		t.text = ">>>" if right_turn else "<<<"
		t.font_size = 150
		t.pixel_size = 0.012
		t.outline_size = 0
		t.modulate = Color(col.r * 2.2, col.g * 2.2, col.b * 2.2)
		t.position = Vector3(0, 2.6, 0.15)
		t.visibility_range_end = 180.0
		holder.add_child(t)
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(6.4, 3.8, 0.5)
		cs.shape = shape
		cs.position = Vector3(0, 1.9, 0)
		body.add_child(cs)
		holder.add_child(body)
		corner_signs += 1
	Game.bake(boards)


func _build_trees() -> void:
	var leaves_a: Array[Transform3D] = []
	var leaves_b: Array[Transform3D] = []
	var trunks: Array[Transform3D] = []
	var tries := 0
	while trunks.size() < 60 and tries < 4000:
		tries += 1
		var p := Vector2(_rng.randf_range(-110, 110), _rng.randf_range(-230, -60))  # infield park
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
	_multimesh(ball, leaves_a, Game.mat(Color(0.25, 0.5, 0.4)), true)
	_multimesh(ball, leaves_b, Game.mat(Color(0.3, 0.45, 0.55)), true)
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
