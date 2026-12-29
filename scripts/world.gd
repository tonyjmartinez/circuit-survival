extends Node3D
## Neon night toy city: one curbed race circuit right next to your yard,
## lined with chunky towers (lit windows, neon signs), glowing street lamps,
## a few dark park trees in the infield.
##
## Exposes `loop` (closed, dense polyline of the circuit, ~2 m spacing, in
## race direction) and helpers for distances/tangents along it.

const ROAD_WIDTH := 24.0  # wide futuristic boulevards
## Highway circuit: start straight, a two-lap SPIRAL RAMP up to an elevated
## highway (14 m) with gentle sweepers, a ramp down that crosses OVER the
## start straight, then two tighter right-handers back to the line.
const LOOP_CTRL := [
	Vector2(266, -35.4),
	Vector2(266, -276),
	Vector2(214, -276),
	Vector2(214, -224),
	Vector2(266, -224),
	Vector2(266, -276),
	Vector2(214, -276),
	Vector2(214, -224),
	Vector2(266, -224),
	Vector2(266, -405),
	Vector2(60, -385),
	Vector2(-200, -405),
	Vector2(-195, -120),
	Vector2(-200, 90),
	Vector2(-290, 90),
	Vector2(-290, -35.4),
]
const CORNER_RADII := [50.0, 26.0, 26.0, 26.0, 26.0, 26.0, 26.0, 26.0, 26.0, 50.0, 60.0, 50.0, 60.0, 40.0, 35.0, 35.0]
## Road height (m) at each corner's apex; between corners it blends smoothly.
## Corners 1-8 are the spiral ramp (two laps round one square, climbing).
const CORNER_H := [0.00, 1.75, 3.50, 5.25, 7.00, 8.75, 10.50, 12.25, 14.00, 14.00, 14.00, 14.00, 12.00, 4.00, 0.00, 0.00]
## The two tighter right-handers back onto the start straight: E-BRAKE.
const TOUGH_CORNERS := [14, 15]
const SHARP_DEG := 75.0
## Per-corner geometry, filled in _ready: {c, din, dout, r, t, deg, inward, apex}
var corners: Array = []
var wet_reflect: MeshInstance3D
var light_shafts: MultiMeshInstance3D
var tower_mat: ShaderMaterial
var barriers := 0
var gantries := 0
var highway_signs := 0
var billboards: Array[Transform3D] = []
var _bb_rng := RandomNumberGenerator.new()
## Drift zones: [start_idx, end_idx] track ranges over the fast sweepers.
var drift_zones: Array = []
const START_LINE := Vector3(-30, 0, -35.4)  # on the spline; race goes +x here
const START_LINE_2D := Vector2(-30, -35.4)

var loop := PackedVector3Array()
var start_idx := 0
var _loop2 := PackedVector2Array()
var _rng := RandomNumberGenerator.new()
var _keepout: Array = []  # [Vector2 center, radius]
var corner_signs := 0
var beacons := 0
var trees := 0
var apexes: Array = []  # [Vector3 pos, Vector3 dir] inside-line drift boost pads


func _ready() -> void:
	_rng.seed = 2026
	_bb_rng.seed = 77
	_compute_corners()
	_loop2 = _sample_streets(2.0)
	_compute_heights()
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
	_build_apex_pads()
	_build_drift_zones()
	_build_barriers()
	_build_gantries()
	_build_flyover()
	_build_skyline()
	_build_trees()
	_build_walls()


# --- Track math ---------------------------------------------------------------

func _compute_corners() -> void:
	var n := LOOP_CTRL.size()
	for i in range(n):
		var c: Vector2 = LOOP_CTRL[i]
		var pc: Vector2 = LOOP_CTRL[(i - 1 + n) % n]
		var qc: Vector2 = LOOP_CTRL[(i + 1) % n]
		var din: Vector2 = (c - pc).normalized()
		var dout: Vector2 = (qc - c).normalized()
		var th := acos(clampf(din.dot(dout), -1.0, 1.0))
		var r: float = CORNER_RADII[i]
		var t := r * tan(th * 0.5)
		var turn_sign := 1.0 if din.cross(dout) > 0.0 else -1.0
		var nl := Vector2(-din.y, din.x) * turn_sign  # toward the inside of the turn
		var o := c - din * t + nl * r                  # arc centre
		var apex := o + (c - o).normalized() * r       # arc midpoint on the centre line
		corners.append({"c": c, "din": din, "dout": dout, "r": r, "t": t, "deg": rad_to_deg(th),
			"inward": (o - c).normalized(), "apex": apex, "o": o, "sign": turn_sign, "tough": i in TOUGH_CORNERS})


func _sample_streets(step: float) -> PackedVector2Array:
	# Straights between corners joined by true circular arcs.
	var dense := PackedVector2Array()
	var mid_dense: Array[int] = []
	for k in corners:
		var a: Vector2 = k.c - k.din * k.t
		var b: Vector2 = k.c + k.dout * k.t
		var o: Vector2 = k.o
		var a0 := (a - o).angle()
		var d := wrapf((b - o).angle() - a0, -PI, PI)
		var segs := maxi(2, int(absf(d) * k.r / 1.5))
		for j in range(segs + 1):
			if j == segs / 2:
				mid_dense.append(dense.size())
			dense.append(o + Vector2.from_angle(a0 + d * j / segs) * k.r)
	var cum := 0.0
	var cum_at := PackedFloat32Array()
	for i in range(dense.size()):
		cum_at.append(cum)
		cum += dense[i].distance_to(dense[(i + 1) % dense.size()])
	for ci in range(corners.size()):
		corners[ci]["si"] = int(round(cum_at[mid_dense[ci]] / step))
		corners[ci]["h"] = float(CORNER_H[ci])
	var out := PackedVector2Array()
	var carry := 0.0
	var m := dense.size()
	for i in range(m):
		var u := dense[i]
		var v := dense[(i + 1) % m]
		var seg := u.distance_to(v)
		var dd := carry
		while dd < seg:
			out.append(u.lerp(v, dd / seg))
			dd += step
		carry = dd - seg
	return out


func _build_billboards() -> void:
	# Animated ad screens: scrolling colour bands, chunky "headline" blocks,
	# a logo blip and a bright frame. Unshaded and emissive; one draw call.
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, shadows_disabled;
varying flat float seed;
float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void vertex() { seed = fract(float(INSTANCE_ID) * 0.6180339); }
void fragment() {
	vec2 uv = UV;
	float t = TIME * (0.4 + seed * 0.5);
	vec3 a = 0.5 + 0.5 * cos(6.2832 * (seed + vec3(0.0, 0.33, 0.67)));
	vec3 b = 0.5 + 0.5 * cos(6.2832 * (seed + 0.45 + vec3(0.0, 0.33, 0.67)));
	float scene = floor(mod(t * 0.35 + seed * 3.0, 3.0));
	vec3 c = mix(a, b, smoothstep(0.3, 0.7, fract(uv.x * 2.0 - t * 0.5 + uv.y)));
	// Headline blocks scroll across.
	vec2 g = vec2(floor((uv.x + t * 0.25) * 14.0), floor(uv.y * 5.0));
	float txt = step(0.45, h(g + scene * 17.0)) * step(0.55, uv.y) * step(uv.y, 0.85) * step(0.15, fract(uv.y * 5.0));
	c = mix(c * 0.35, vec3(1.0), txt * step(scene, 1.5));
	// Logo circle pulsing on the left.
	float logo = 1.0 - smoothstep(0.16, 0.18, length((uv - vec2(0.18, 0.32)) * vec2(1.7, 1.0)));
	c = mix(c, b * 1.6, logo * (0.6 + 0.4 * sin(TIME * 3.0 + seed * 9.0)));
	// Scanlines + frame.
	c *= 0.82 + 0.18 * step(0.5, fract(uv.y * 60.0));
	float fr = 1.0 - step(0.03, uv.x) * step(uv.x, 0.97) * step(0.05, uv.y) * step(uv.y, 0.95);
	c = mix(c, a * 2.0, fr);
	ALBEDO = c * 0.7;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	_multimesh(q, billboards, m, false)


## --- Flyover: the lap climbs onto an elevated, railed deck through corner 4
const FLYOVER_H := 14.0  # highway deck height (top of the spiral)
const SPIRAL_CORNERS := [1, 8]  # first/last corner of the spiral ramp
var _hprof: PackedFloat32Array = []
var flyover_range := Vector2i(-1, -1)  # first/last index with height


func _idx2(q: Vector2) -> int:
	var best := 0
	var bd := INF
	for i in range(_loop2.size()):
		var d := q.distance_squared_to(_loop2[i])
		if d < bd:
			bd = d
			best = i
	return best


func _compute_heights() -> void:
	# Linear between corner keyframes, then smoothed (+-30 m) so ramps ease
	# in and out; the spiral keeps a steady climb.
	var n := _loop2.size()
	var raw := PackedFloat32Array()
	raw.resize(n)
	var m := corners.size()
	for ci in range(m):
		var k0: Dictionary = corners[ci]
		var k1: Dictionary = corners[(ci + 1) % m]
		var s0: int = k0.si
		var span: int = (int(k1.si) - s0 + n) % n
		for j in range(span):
			raw[(s0 + j) % n] = lerpf(k0.h, k1.h, float(j) / maxf(span, 1))
	for _pass in range(3):
		var sm := PackedFloat32Array()
		sm.resize(n)
		for i in range(n):
			var acc := 0.0
			for d in range(-5, 6):
				acc += raw[(i + d + n) % n]
			sm[i] = acc / 11.0
		raw = sm
	_hprof = raw
	for i in range(n):
		if _hprof[i] < 0.08:
			_hprof[i] = 0.0
	var first := -1
	for i in range(n):
		if _hprof[i] > 0.5 and _hprof[(i - 1 + n) % n] <= 0.5:
			first = i
			break
	flyover_range = Vector2i(first, first)


## 2D distance to the nearest ground-level (or elevated) stretch of track.
func ground_road_distance(q: Vector2) -> float:
	var best := INF
	for i in range(0, _loop2.size(), 2):
		if _hprof[i] < 1.0:
			best = minf(best, q.distance_squared_to(_loop2[i]))
	return sqrt(best)


func elevated_distance(q: Vector2) -> float:
	var best := INF
	for i in range(0, _loop2.size(), 2):
		if _hprof[i] >= 3.0:
			best = minf(best, q.distance_squared_to(_loop2[i]))
	return sqrt(best)


func height_at(i: int) -> float:
	var n := _hprof.size()
	return _hprof[(i % n + n) % n] if n > 0 else 0.0


## [height, slope] of the road under p (0 off the deck), interpolated.
func track_height(p: Vector3, hint: int) -> Array:
	var i := nearest_index(p, hint, 24) if hint >= 0 else nearest_index(p)
	var h0 := height_at(i)
	if h0 <= 0.0 and height_at(i + 1) <= 0.0 and height_at(i - 1) <= 0.0:
		return [0.0, 0.0, i]
	var q := Vector2(p.x, p.z)
	if q.distance_to(_loop2[i]) > ROAD_WIDTH * 0.5 + 3.6:
		return [0.0, 0.0, i]
	var n := _loop2.size()
	var a: Vector2 = _loop2[i]
	var b: Vector2 = _loop2[(i + 1) % n]
	var t := clampf((q - a).dot(b - a) / maxf((b - a).length_squared(), 0.01), -1.0, 1.0)
	var h1 := height_at(i + 1) if t >= 0.0 else height_at(i - 1)
	var h := lerpf(h0, h1, absf(t))
	return [h, absf(height_at(i + 1) - height_at(i - 1)) / 4.0, i]


func _build_flyover() -> void:
	# Deck skirts, glowing guard rails (with colliders) and pillars.
	var n := _loop2.size()
	var edge := ROAD_WIDTH * 0.5 + 3.4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rails := SurfaceTool.new()
	rails.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pillars: Array[Transform3D] = []
	var body := StaticBody3D.new()
	for i in range(n):
		var h0 := height_at(i)
		var h1 := height_at(i + 1)
		if h0 <= 0.05 and h1 <= 0.05:
			continue
		var p0: Vector2 = _loop2[i]
		var p1: Vector2 = _loop2[(i + 1) % n]
		var t0 := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
		var t1 := (_loop2[(i + 2) % n] - _loop2[i]).normalized()
		var n0 := Vector2(-t0.y, t0.x)
		var n1 := Vector2(-t1.y, t1.x)
		for sd in [-1.0, 1.0]:
			var a := Vector3(p0.x + n0.x * edge * sd, h0 + 0.03, p0.y + n0.y * edge * sd)
			var b := Vector3(p1.x + n1.x * edge * sd, h1 + 0.03, p1.y + n1.y * edge * sd)
			var dn := Vector3(0, -1.2, 0)
			for v in [a, b, b + dn, a, b + dn, a + dn]:
				st.add_vertex(v)
			if h0 > 0.4:
				var up := Vector3(0, 1.0, 0)
				for v in [a, a + up, b + up, a, b + up, b]:
					rails.add_vertex(v)
				if i % 2 == 0:
					var cs := CollisionShape3D.new()
					var bs := BoxShape3D.new()
					bs.size = Vector3(0.5, 1.4, (b - a).length() * 2.0 + 0.4)
					cs.shape = bs
					var mid := a + Vector3(0, 0.7, 0)
					cs.transform = Transform3D(Basis(Vector3.UP, atan2(-(b - a).x, -(b - a).z)), mid)
					body.add_child(cs)
			if i % 12 == 0 and h0 > 2.0 and ground_road_distance(Vector2(a.x, a.z) - n0 * sd * 1.5) > ROAD_WIDTH * 0.5 + 2.0:
				pillars.append(Transform3D(Basis.from_scale(Vector3(1.1, h0, 1.1)), Vector3(a.x, h0 * 0.5 - 0.6, a.z) - Vector3(n0.x, 0, n0.y) * sd * 1.5))
		# underside
		var l0 := Vector3(p0.x - n0.x * edge, h0 - 1.17, p0.y - n0.y * edge)
		var r0 := Vector3(p0.x + n0.x * edge, h0 - 1.17, p0.y + n0.y * edge)
		var l1 := Vector3(p1.x - n1.x * edge, h1 - 1.17, p1.y - n1.y * edge)
		var r1 := Vector3(p1.x + n1.x * edge, h1 - 1.17, p1.y + n1.y * edge)
		for v in [l0, r0, r1, l0, r1, l1]:
			st.add_vertex(v)
	st.generate_normals()
	var slab := StandardMaterial3D.new()
	slab.albedo_color = Color(0.5, 0.48, 0.46)
	slab.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = slab
	add_child(mi)
	var rm := MeshInstance3D.new()
	rm.mesh = rails.commit()
	var rmat := StandardMaterial3D.new()
	rmat.albedo_color = Color(0.78, 0.76, 0.72)  # concrete jersey barrier
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rm.material_override = rmat
	add_child(rm)
	_multimesh(BoxMesh.new(), pillars, Game.mat(Color(0.3, 0.28, 0.36)), false)
	add_child(body)
	flyover_pillars = pillars.size()


var flyover_pillars := 0


## --- Spiral garage: a multi-storey helix ramp to drift up (and launch off) -
const SPIRAL_C := Vector2(30, -76)  # right across the start straight from home
const SPIRAL_R_IN := 7.0
const SPIRAL_R_OUT := 19.0
const SPIRAL_R_MID := 13.0
const SPIRAL_PITCH := 6.0   # metres climbed per lap
const SPIRAL_TURNS := 4
const SPIRAL_TOP := 24.0    # = PITCH * TURNS: the roof deck
const SPIRAL_EXIT_A := PI   # gap in the roof parapet: launch off here


## Helix parameter u (0 at the ground entry, grows as you climb) for a point.
func spiral_u(p: Vector3) -> float:
	return fposmod(-atan2(p.z - SPIRAL_C.y, p.x - SPIRAL_C.x), TAU)


## [height, slope] of the spiral surface nearest the car's own height, or
## [0, 0] when not on it. Several storeys overlap, so the car's y picks one.
func spiral_height(p: Vector3) -> Array:
	var r := Vector2(p.x - SPIRAL_C.x, p.z - SPIRAL_C.y).length()
	if not spiral_built or r > SPIRAL_R_OUT:
		return [0.0, 0.0]
	var best := 1e9
	var slope := 0.0
	if r >= SPIRAL_R_IN:
		var u := spiral_u(p)
		for k in range(SPIRAL_TURNS):
			var h := (u / TAU + k) * SPIRAL_PITCH
			if absf(h - p.y) < absf(best - p.y):
				best = h
				slope = SPIRAL_PITCH / (TAU * r)
	if absf(SPIRAL_TOP - p.y) < absf(best - p.y):
		best = SPIRAL_TOP
		slope = 0.0
	if absf(best - p.y) > 1.0:
		return [0.0, 0.0]
	return [best, slope]


## Inside the garage or on its access lane: paved, never "off-road".
func in_garage(p: Vector3) -> bool:
	var q := Vector2(p.x, p.z)
	if not spiral_built:
		return false
	if q.distance_to(SPIRAL_C) < SPIRAL_R_OUT + 2.0:
		return true
	return absf(q.x - SPIRAL_C.x - SPIRAL_R_MID) < 8.0 and q.y > SPIRAL_C.y - 2.0 and q.y < START_LINE_2D.y


var spiral_built := false


func _build_spiral() -> void:
	var c3 := Vector3(SPIRAL_C.x, 0, SPIRAL_C.y)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rails := SurfaceTool.new()
	rails.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 40 * SPIRAL_TURNS
	var du := SPIRAL_TURNS * TAU / seg
	for i in range(seg):
		var u0 := i * du
		var u1 := u0 + du
		var h0 := u0 / TAU * SPIRAL_PITCH + 0.03
		var h1 := u1 / TAU * SPIRAL_PITCH + 0.03
		var d0 := Vector3(cos(u0), 0, -sin(u0))
		var d1 := Vector3(cos(u1), 0, -sin(u1))
		var a := c3 + d0 * SPIRAL_R_IN + Vector3(0, h0, 0)
		var b := c3 + d0 * SPIRAL_R_OUT + Vector3(0, h0, 0)
		var cc := c3 + d1 * SPIRAL_R_OUT + Vector3(0, h1, 0)
		var dd := c3 + d1 * SPIRAL_R_IN + Vector3(0, h1, 0)
		st.set_normal(Vector3.UP)
		for v in [a, b, cc, a, cc, dd]:
			st.add_vertex(v)
		var drop := Vector3(0, -0.6, 0)  # slab thickness (underside edge)
		for v in [b, b + drop, cc + drop, b, cc + drop, cc]:
			st.add_vertex(v)
		# glowing rails on both edges (both faces)
		for edge in [[b, cc], [a, dd]]:
			var e0: Vector3 = edge[0]
			var e1: Vector3 = edge[1]
			var up := Vector3(0, 0.85, 0)
			for v in [e0, e0 + up, e1 + up, e0, e1 + up, e1, e0, e1 + up, e0 + up, e0, e1, e1 + up]:
				rails.add_vertex(v)
	var slab := StandardMaterial3D.new()
	slab.albedo_color = Color(0.34, 0.33, 0.33)
	slab.roughness = 0.6
	slab.cull_mode = BaseMaterial3D.CULL_DISABLED
	var ramp := MeshInstance3D.new()
	ramp.mesh = st.commit()
	ramp.material_override = slab
	add_child(ramp)
	var rm := MeshInstance3D.new()
	rm.mesh = rails.commit()
	rm.material_override = Game.mat(Color(0.85, 0.83, 0.78))
	add_child(rm)
	# core, roof deck, pillars
	var core := CylinderMesh.new()
	core.top_radius = SPIRAL_R_IN - 0.2
	core.bottom_radius = SPIRAL_R_IN - 0.2
	core.height = SPIRAL_TOP + 1.0
	core.radial_segments = 20
	var core_mi := MeshInstance3D.new()
	core_mi.mesh = core
	core_mi.material_override = Game.mat(Color(0.28, 0.26, 0.34))
	core_mi.position = c3 + Vector3(0, core.height * 0.5, 0)
	add_child(core_mi)
	var deck := CylinderMesh.new()
	deck.top_radius = SPIRAL_R_OUT + 0.4
	deck.bottom_radius = SPIRAL_R_OUT + 0.4
	deck.height = 0.6
	deck.radial_segments = 32
	var deck_mi := MeshInstance3D.new()
	deck_mi.mesh = deck
	deck_mi.material_override = slab
	deck_mi.position = c3 + Vector3(0, SPIRAL_TOP - 0.27, 0)
	add_child(deck_mi)
	var pillars: Array[Transform3D] = []
	for j in range(16):
		var a := j * TAU / 16.0
		var q := c3 + Vector3(cos(a), 0, sin(a)) * (SPIRAL_R_OUT + 0.9)
		pillars.append(Transform3D(Basis.from_scale(Vector3(0.7, SPIRAL_TOP + 1.2, 0.7)), q + Vector3(0, (SPIRAL_TOP + 1.2) * 0.5, 0)))
	_multimesh(BoxMesh.new(), pillars, Game.mat(Color(0.6, 0.58, 0.55)), false)
	# Colliders: core, outer wall (open at the ground entry; low at the roof exit)
	var body := StaticBody3D.new()
	var ccs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = SPIRAL_R_IN - 0.2
	cyl.height = SPIRAL_TOP + 2.0
	ccs.shape = cyl
	ccs.position = c3 + Vector3(0, cyl.height * 0.5, 0)
	body.add_child(ccs)
	var nseg := 36
	var wr := SPIRAL_R_OUT + 0.6
	for j in range(nseg):
		var a := (j + 0.5) * TAU / nseg
		var y0 := 0.0
		var y1 := SPIRAL_TOP + 1.3
		if a > TAU - 0.15 or a < 1.15:
			y0 = 4.2  # ground entry: drive in under the first storey
		if absf(angle_difference(a, SPIRAL_EXIT_A)) < 0.25:
			y1 = SPIRAL_TOP - 0.7  # roof exit: the deck edge is open
		var bs := BoxShape3D.new()
		bs.size = Vector3(TAU * wr / nseg + 0.4, y1 - y0, 0.6)
		var cs := CollisionShape3D.new()
		cs.shape = bs
		cs.transform = Transform3D(Basis(Vector3.UP, -a + PI * 0.5), c3 + Vector3(cos(a) * wr, (y0 + y1) * 0.5, sin(a) * wr))
		body.add_child(cs)
	add_child(body)
	# Access lane from the start straight, and a sign
	var lane_len := START_LINE_2D.y - SPIRAL_C.y
	var lane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(12.0, lane_len)
	lane.mesh = pm
	lane.material_override = slab
	lane.position = Vector3(SPIRAL_C.x + SPIRAL_R_MID, 0.025, SPIRAL_C.y + lane_len * 0.5)
	add_child(lane)
	var sign := Game.label3d(self, "SPIRAL GARAGE", c3 + Vector3(0, SPIRAL_TOP + 9.0, 0), Color(0.95, 0.95, 0.9), 420)
	sign.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	sign.visibility_range_end = 0.0
	var arrow := Game.label3d(self, "SPIRAL GARAGE  >>  DRIFT UP", Vector3(SPIRAL_C.x + SPIRAL_R_MID + 9.0, 5.5, START_LINE_2D.y - 12.0), Color(1.0, 0.85, 0.3), 200)
	arrow.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	# Beacon: a glowing crown ring and a light column, visible across the city.
	var ring := TorusMesh.new()
	ring.inner_radius = SPIRAL_R_OUT - 0.6
	ring.outer_radius = SPIRAL_R_OUT + 0.6
	ring.rings = 48
	ring.ring_segments = 6
	var ring_mi := MeshInstance3D.new()
	ring_mi.mesh = ring
	ring_mi.material_override = Game.mat(Color(0.8, 0.25, 0.15))
	ring_mi.position = c3 + Vector3(0, SPIRAL_TOP + 1.6, 0)
	add_child(ring_mi)
	var beam := CylinderMesh.new()
	beam.top_radius = 1.6
	beam.bottom_radius = 0.6
	beam.height = 60.0
	beam.radial_segments = 10
	beam.cap_top = false
	beam.cap_bottom = false
	var beam_mi := MeshInstance3D.new()
	beam_mi.mesh = beam
	beam_mi.material_override = Game.glow(Color(1.0, 0.4, 0.85), 2.0, 0.35)
	beam_mi.position = c3 + Vector3(0, SPIRAL_TOP + 30.0, 0)
	add_child(beam_mi)
	beam_mi.visible = false  # daytime: no light beam
	spiral_built = true


## --- Breakables: trees and street lamps snap away when you hit them ------
var breakables: Array = []  # {pos, r, kind, parts:[[MultiMesh, idx, Transform3D]], broken, t}
var _debris := {}           # kind -> Array[CPUParticles3D] pool
var _debris_i := 0
const REGROW_TIME := 30.0


func _add_breakable(pos: Vector3, r: float, kind: String, parts: Array) -> void:
	for pt in parts:
		pt.append(pt[0].get_instance_transform(pt[1]))
	breakables.append({"pos": pos, "r": r, "kind": kind, "parts": parts, "broken": false, "t": 0.0})


## Break anything within `radius` of `pos`; returns how many broke.
func break_at(pos: Vector3, radius: float, vel: Vector3) -> int:
	var count := 0
	for b in breakables:
		if b.broken:
			continue
		var bp: Vector3 = b.pos
		if Vector2(bp.x - pos.x, bp.z - pos.z).length() > b.r + radius:
			continue
		b.broken = true
		b.t = 0.0
		for pt in b.parts:
			var hidden: Transform3D = pt[2]
			pt[0].set_instance_transform(pt[1], Transform3D(Basis.from_scale(Vector3.ONE * 0.001), hidden.origin - Vector3(0, 60, 0)))
		_burst(b.kind, bp, vel)
		count += 1
	return count


func prewarm_debris() -> void:
	_ensure_debris("tree")
	_ensure_debris("lamp")


func _burst(kind: String, at: Vector3, vel: Vector3) -> void:
	_ensure_debris(kind)
	var pool2: Array = _debris[kind]
	for j in range(2):  # two emitters: two colours of chunks
		var ps2: CPUParticles3D = pool2[(_debris_i + j) % pool2.size()]
		ps2.global_position = at + Vector3(0, 1.8 if kind == "tree" else 2.5, 0)
		var dir := vel.normalized() * 0.8 + Vector3.UP
		ps2.direction = dir.normalized()
		ps2.visible = true
		ps2.restart()
	_debris_i = (_debris_i + 2) % 6


func _ensure_debris(kind: String) -> void:
	if not _debris.has(kind):
		var pool: Array = []
		var cols: Array = [Color(0.38, 0.62, 0.46), Color(0.4, 0.28, 0.2)] if kind == "tree" else [Color(0.55, 0.55, 0.62), Color(1.0, 0.85, 0.6)]
		for i in range(6):
			var ps := CPUParticles3D.new()
			ps.one_shot = true
			ps.visible = false  # no draw call until something breaks
			ps.emitting = false
			ps.amount = 28
			ps.lifetime = 1.6
			ps.explosiveness = 0.95
			ps.local_coords = false
			ps.spread = 55.0
			ps.gravity = Vector3(0, -16, 0)
			ps.initial_velocity_min = 5.0
			ps.initial_velocity_max = 13.0
			ps.angular_velocity_min = -540.0
			ps.angular_velocity_max = 540.0
			ps.scale_amount_min = 0.5
			ps.scale_amount_max = 1.3
			ps.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			ps.emission_sphere_radius = 1.0
			var bm := BoxMesh.new()
			bm.size = Vector3(0.45, 0.3, 0.35) if kind == "tree" else Vector3(0.15, 0.6, 0.15)
			ps.mesh = bm
			ps.material_override = Game.mat(cols[0]) if i % 2 == 0 else (Game.mat(cols[1]) if kind == "tree" else Game.glow(cols[1], 2.0))
			add_child(ps)
			pool.append(ps)
		_debris[kind] = pool


func _process(dt: float) -> void:
	for b in breakables:
		if b.broken:
			b.t += dt
			if b.t > REGROW_TIME:
				b.broken = false
				for pt in b.parts:
					pt[0].set_instance_transform(pt[1], pt[2])


func _build_gantries() -> void:
	# Futuristic boulevard: glowing light gantries span the straights every
	# ~70 m, so speed reads as gates flashing overhead (one draw call).
	var xf: Array[Transform3D] = []
	var boards: Array[Transform3D] = []
	var sign_texts: Array = ["CITY CENTRE  2", "HARBOUR  >", "RING ROAD  1", "EXIT 14  >"]
	var n := _loop2.size()
	var half := ROAD_WIDTH * 0.5
	for i in range(0, n, 35):
		var p: Vector2 = _loop2[i]
		var gh := height_at(i)
		var near := p.distance_to(START_LINE_2D) < 30.0
		if gh < 0.5 and elevated_distance(p) < 30.0:
			near = true  # no gantry poking into the overpass deck above
		if gh > 0.5 and ground_road_distance(p) < 30.0:
			near = true  # nor posts landing on the road below
		for k in corners:
			if p.distance_to(k.c) < k.t + 25.0:
				near = true
		if near:
			continue
		var t := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
		var perp := Vector2(-t.y, t.x)
		var yaw := atan2(-t.x, -t.y)
		var b := Basis(Vector3.UP, yaw)
		for sd in [-1.0, 1.0]:
			var q: Vector2 = p + perp * sd * (half + 1.2)
			xf.append(Transform3D(b * Basis.from_scale(Vector3(0.5, 9.0 + gh, 0.5)), Vector3(q.x, (9.0 + gh) * 0.5, q.y)))
		xf.append(Transform3D(b * Basis.from_scale(Vector3(ROAD_WIDTH + 3.4, 0.4, 0.6)), Vector3(p.x, 9.0 + gh, p.y)))
		xf.append(Transform3D(b * Basis.from_scale(Vector3(ROAD_WIDTH + 2.0, 0.12, 0.2)), Vector3(p.x, 8.6 + gh, p.y)))
		if gh > 3.0:
			# Highway: green direction boards hung on the gantry.
			for sd2 in [-0.25, 0.25]:
				var sp: Vector2 = p + perp * sd2 * ROAD_WIDTH
				boards.append(Transform3D(b * Basis.from_scale(Vector3(8.0, 2.8, 0.25)), Vector3(sp.x, 7.4 + gh, sp.y)))
				if sign_texts.size() > 0:
					var tx: String = sign_texts.pop_front()
					var l := Game.label3d(self, tx, Vector3(sp.x, 7.4 + gh, sp.y) + Vector3(t.x, 0, t.y) * -0.2, Color(0.95, 0.95, 0.9), 96)
					l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
					l.rotation.y = yaw
	gantries = xf.size() / 4
	_multimesh(BoxMesh.new(), xf, Game.mat(Color(0.45, 0.47, 0.5), 0.5, 0.6), false)
	highway_signs = boards.size()
	if boards.size() > 0:
		_multimesh(BoxMesh.new(), boards, Game.mat(Color(0.05, 0.4, 0.22), 0.6), false)


func _build_barriers() -> void:
	# Street-circuit concrete barriers with red/white kerb paint on the outside
	# of every corner (visual; one draw call).
	var xf: Array[Transform3D] = []
	var half := ROAD_WIDTH * 0.5
	for k in corners:
		if k.deg < 30.0 or k.h > 0.5:
			continue  # elevated corners have their own guard rails
		var kc: Vector2 = k.c
		var kdin: Vector2 = k.din
		var kdout: Vector2 = k.dout
		var kt: float = k.t
		var o: Vector2 = k.o
		var a0: float = (kc - kdin * kt - o).angle()
		var a1: float = (kc + kdout * kt - o).angle()
		var dd: float = wrapf(a1 - a0, -PI, PI)
		var rr: float = k.r + half + 1.4
		var segs := maxi(2, int(absf(dd) * rr / 3.0))
		var pts: Array[Vector2] = []
		# lead-in straight, arc, lead-out straight (all on the outside)
		pts.append(k.c - k.din * (k.t + 10.0) - Vector2(-k.din.y, k.din.x) * k.sign * (half + 1.4))
		for j in range(segs + 1):
			pts.append(o + Vector2.from_angle(a0 + dd * j / segs) * rr)
		pts.append(k.c + k.dout * (k.t + 10.0) - Vector2(-k.dout.y, k.dout.x) * k.sign * (half + 1.4))
		for j in range(pts.size() - 1):
			var p0: Vector2 = pts[j]
			var p1: Vector2 = pts[j + 1]
			var seg := p1 - p0
			var ln := seg.length()
			if ln < 0.3:
				continue
			var z := Vector3(seg.x, 0, seg.y) / ln
			var x := Vector3.UP.cross(z)
			var mid := (p0 + p1) * 0.5
			xf.append(Transform3D(Basis(x * 0.55, Vector3.UP * 0.85, z * (ln + 0.05)), Vector3(mid.x, 0.42, mid.y)))
	barriers = xf.size()
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
varying flat float idx;
varying vec3 lp;
void vertex() { idx = float(INSTANCE_ID); lp = VERTEX; }
void fragment() {
	float stripe = mod(idx, 2.0);
	vec3 paint = mix(vec3(0.85, 0.06, 0.08), vec3(0.92, 0.92, 0.95), stripe);
	float band = step(0.05, lp.y);  // painted upper part, raw concrete foot
	vec3 conc = vec3(0.32, 0.32, 0.36);
	ALBEDO = mix(conc, paint, band);
	ROUGHNESS = 0.55;
	EMISSION = paint * band * 0.06 + vec3(1.0, 0.2, 0.6) * step(0.47, lp.y) * 0.8;  // neon top strip
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	_multimesh(BoxMesh.new(), xf, m, false)


func _build_skyline() -> void:
	# Far skyline: a huge inward-facing ring of tower silhouettes with lit
	# windows and haze, so the city seems to go on forever (one draw call).
	var cyl := CylinderMesh.new()
	cyl.top_radius = 700.0
	cyl.bottom_radius = 700.0
	cyl.height = 260.0
	cyl.radial_segments = 48
	cyl.rings = 1
	cyl.cap_top = false
	cyl.cap_bottom = false
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_front, fog_disabled, shadows_disabled;
float h(float x) { return fract(sin(x * 127.1) * 43758.5453); }
float h2(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	float u = UV.x * 360.0;
	float v = 1.0 - UV.y;            // 0 bottom .. 1 top
	float y = v * 260.0 - 20.0;      // metres above ground (ring sits slightly low)
	vec3 sky = mix(vec3(0.78, 0.8, 0.82), vec3(0.5, 0.64, 0.82), smoothstep(0.0, 160.0, y));
	vec3 c = sky;
	// Two layers of buildings: far (hazier) and near.
	for (int layer = 0; layer < 2; layer++) {
		float sc = layer == 0 ? 1.0 : 1.9;
		float col = floor(u * sc);
		float bh = (layer == 0 ? 25.0 : 15.0) + pow(h(col + float(layer) * 31.0), 2.0) * (layer == 0 ? 95.0 : 60.0);
		if (y < bh) {
			vec2 w = vec2(fract(u * sc * 6.0), fract(y / 2.6));
			float win = step(0.3, w.x) * step(w.x, 0.75) * step(0.3, w.y) * step(w.y, 0.75);
			float lit = step(0.62, h2(vec2(floor(u * sc * 6.0), floor(y / 2.6)) + float(layer) * 7.0));
			vec3 wc = mix(vec3(1.0, 0.7, 0.45), vec3(0.5, 0.75, 1.0), step(0.5, h(col * 3.1)));
			vec3 bcol = layer == 0 ? vec3(0.62, 0.66, 0.72) : vec3(0.5, 0.53, 0.58);
			c = bcol - vec3(0.06) * win;
		}
	}
	// Haze toward the ground, matching the fog colour.
	c = mix(c, vec3(0.74, 0.77, 0.8), (1.0 - smoothstep(-10.0, 60.0, y)) * 0.55);
	ALBEDO = c;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(-30, 110, -190)
	add_child(mi)


func _build_drift_zones() -> void:
	# The big sweepers (radius >= 65 m) are DRIFT ZONES: drift points x2.
	# Neon gates mark the entry and exit.
	var gate_mat := Game.mat(Color(0.9, 0.55, 0.1))
	var posts: Array[Transform3D] = []
	var bars: Array[Transform3D] = []
	for ki in range(corners.size()):
		var k: Dictionary = corners[ki]
		if k.r < 40.0 or k.deg < 60.0:
			continue  # only the big sweepers (highway ones too: gates stand on the deck)
		var a: Vector2 = k.c - k.din * (k.t + 8.0)
		var b: Vector2 = k.c + k.dout * (k.t + 8.0)
		var kh: float = height_at(k.si)
		var i0 := nearest_index(Vector3(a.x, kh, a.y))
		var i1 := nearest_index(Vector3(b.x, kh, b.y))
		drift_zones.append([i0, i1])
		for e in [[a, k.din, height_at(i0)], [b, k.dout, height_at(i1)]]:
			var at: Vector2 = e[0]
			var dir: Vector2 = e[1]
			var gy: float = e[2]
			var perp := Vector2(-dir.y, dir.x)
			for sd in [-1.0, 1.0]:
				var pp: Vector2 = at + perp * sd * (ROAD_WIDTH * 0.5 + 0.6)
				posts.append(Transform3D(Basis.from_scale(Vector3(0.35, 7.5, 0.35)), Vector3(pp.x, 3.75 + gy, pp.y)))
			var yaw := atan2(-dir.x, -dir.y)
			bars.append(Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(ROAD_WIDTH + 1.5, 0.35, 0.3)), Vector3(at.x, 7.5 + gy, at.y)))
		var lbl := Game.label3d(self, "DRIFT ZONE  x2", Vector3(a.x, 8.5 + height_at(i0), a.y), Color(1.0, 0.5, 0.95), 64)
		lbl.rotation.y = atan2(-k.din.x, -k.din.y) + PI
	posts.append_array(bars)
	_multimesh(BoxMesh.new(), posts, gate_mat, false)


func in_drift_zone(idx: int) -> bool:
	for z in drift_zones:
		var a: int = z[0]
		var b: int = z[1]
		if (a <= b and idx >= a and idx <= b) or (a > b and (idx >= a or idx <= b)):
			return true
	return false


## Nearest track sample. The track overlaps itself at different heights (the
## spiral, the overpass), so height counts too unless flat is asked for.
func nearest_index(p: Vector3, hint := -1, window := 40, flat := false) -> int:
	var q := Vector2(p.x, p.z)
	var n := _loop2.size()
	var best := 0
	var best_d := INF
	var useh := not flat and _hprof.size() == n
	if hint < 0:
		for i in range(n):
			var d := q.distance_squared_to(_loop2[i])
			if useh:
				d += pow(p.y - _hprof[i], 2.0) * 4.0
			if d < best_d:
				best_d = d
				best = i
	else:
		for k in range(-window / 4, window):
			var i := (hint + k + n) % n
			var d := q.distance_squared_to(_loop2[i])
			if useh:
				d += pow(p.y - _hprof[i], 2.0) * 4.0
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
	vec3 col = mix(vec3(0.38, 0.37, 0.35), vec3(0.45, 0.44, 0.42), big);
	col *= 1.0 - 0.18 * step(0.48, max(slab.x, slab.y));
	vec2 y = abs(p - vec2(0.0, -3.0));
	float yard = 1.0 - step(15.5, max(y.x, y.y * 0.85));
	vec2 tile = abs(fract(p / 3.0) - 0.5);
	vec3 pave = vec3(0.56, 0.55, 0.52) * (1.0 - 0.1 * step(0.47, max(tile.x, tile.y)));
	float drive = (1.0 - step(5.0, abs(p.x))) * step(-34.0, p.y) * (1.0 - step(-10.0, p.y));
	col = mix(col, pave, max(yard, drive));
	float wet = smoothstep(0.55, 0.8, noise(p * 0.05));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = pow(col, vec3(2.2)) * (1.0 - wet * 0.3);
	EMISSION = vec3(0.0);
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
uniform vec2 xw[12];
uniform vec2 xd[12];
varying vec3 wpos;
float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float u = abs(UV.x - 0.5);
	float m = UV.y * 14.0;  // metres along the track
	float grain = noise(wpos.xz * 1.7) * 0.5 + noise(wpos.xz * 0.23) * 0.5;
	float speck = step(0.82, hash(floor(wpos.xz * 9.0))) * 0.06;  // aggregate in the tarmac
	vec3 col = mix(vec3(0.2, 0.2, 0.21), vec3(0.32, 0.32, 0.33), grain) + speck;
	// Patched sections and a crack network.
	vec2 pc = floor(wpos.xz / vec2(3.5, 5.0));
	float patch = step(0.92, hash(pc));
	col = mix(col, col * vec3(0.8, 0.82, 0.92), patch);
	float crack = 1.0 - smoothstep(0.0, 0.012, abs(noise(wpos.xz * 0.55) - 0.5));
	crack *= step(0.55, noise(wpos.xz * 0.11 + 7.0));
	col *= 1.0 - crack * 0.55;
	// Darker, polished tyre tracks in each lane.
	float du = abs(u - 0.213);
	float tracks = 1.0 - smoothstep(0.012, 0.04, abs(du - 0.05));
	col *= 1.0 - tracks * 0.3;
	// Paint (slightly worn).
	float wear = 0.72 + 0.28 * noise(wpos.xz * 2.5);
	float edge = step(0.41, u) * (1.0 - step(0.43, u));
	float center = (1.0 - step(0.008, u)) * step(fract(UV.y * 2.5), 0.5);
	float curb = step(0.44, u);
	vec3 cc = mix(vec3(0.75, 0.12, 0.1), vec3(0.92), step(0.5, fract(UV.y * 4.0)));
	// Zebra crossings before each corner.
	float zebra = 0.0;
	for (int i = 0; i < 12; i++) {
		vec2 rel = wpos.xz - xw[i];
		float along = dot(rel, xd[i]);
		float across = dot(rel, vec2(-xd[i].y, xd[i].x));
		zebra = max(zebra, step(abs(along), 1.7) * step(abs(across), 6.3) * step(0.5, fract(across / 1.1)));
	}
	// Manhole covers now and then.
	float cell = floor(m / 34.0);
	vec2 mh = vec2((u - 0.12) * 16.4, m - (cell * 34.0 + 17.0));
	float hole = step(hash(vec2(cell, 3.0)), 0.6) * (1.0 - step(0.5, length(mh)));
	float hole_ring = hole * step(0.42, length(mh));
	float hole_grid = hole * step(0.5, fract(mh.x * 4.0 + mh.y * 4.0));
	col = mix(col, vec3(0.13, 0.13, 0.16) + hole_grid * 0.05, hole);
	col *= 1.0 - hole_ring * 0.5;
	col = mix(col, vec3(0.9, 0.9, 0.88), edge * wear);
	col = mix(col, vec3(1.0, 0.85, 0.3), center * wear);
	col = mix(col, vec3(0.85, 0.85, 0.9), zebra * wear * (1.0 - curb));
	col = mix(col, cc, curb);
	// Rain-wet asphalt: puddles + a view-angle sheen tinted like the neon sky.
	float puddle = 0.0;  // dry daytime streets
	float asphalt = 1.0 - max(curb, max(edge, center));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	float smear = noise(vec2(wpos.x * 0.9, wpos.z * 0.12)) * noise(vec2(wpos.x * 0.12, wpos.z * 0.9));
	vec3 refl = mix(vec3(0.75, 0.15, 0.6), vec3(0.15, 0.7, 1.0), noise(wpos.xz * 0.015));
	ALBEDO = pow(col, vec3(2.2)) * (1.0 - puddle * 0.45 * asphalt);
	EMISSION = vec3(0.0);
	ROUGHNESS = mix(0.9, 0.6, tracks * 0.5 * asphalt);
	SPECULAR = 0.5 + 0.4 * puddle;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var xw := PackedVector2Array()
	var xd := PackedVector2Array()
	for k in corners:
		if k.deg > SHARP_DEG and xw.size() < 12 and k.h < 0.5:
			xw.append(k.c - k.din * (k.t + 6.0))
			xd.append(k.din)
	while xw.size() < 12:
		xw.append(Vector2(9999, 9999))
		xd.append(Vector2(1, 0))
	m.set_shader_parameter("xw", xw)
	m.set_shader_parameter("xd", xd)
	var half := ROAD_WIDTH / 2.0 + 1.2
	_ribbon(-half, half, 0.03, m)
	wet_reflect = _ribbon(-half, half, 0.045, _wet_material())
	wet_reflect.visible = false  # dry daytime streets
	# Paved sidewalks either side, flush so cars roll over them cleanly.
	var walk := ShaderMaterial.new()
	var wsh := Shader.new()
	wsh.code = """
shader_type spatial;
render_mode cull_disabled;
varying vec3 wpos;
float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 t = wpos.xz / 1.1;
	vec2 g = abs(fract(t) - 0.5);
	float grout = step(0.46, max(g.x, g.y));
	float tone = hash(floor(t));
	vec3 col = mix(vec3(0.5, 0.47, 0.55), vec3(0.62, 0.59, 0.66), tone) * (0.85 + 0.15 * noise(wpos.xz * 3.0));
	col *= 1.0 - grout * 0.45;
	col *= 1.0 - 0.25 * smoothstep(0.6, 0.8, noise(wpos.xz * 0.3));  // stains
	float kerb = step(0.9, UV.x);  // concrete kerb next to the road
	col = mix(col, vec3(0.55, 0.54, 0.58), kerb);
	float wet = smoothstep(0.55, 0.8, noise(wpos.xz * 0.09));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
	ALBEDO = pow(col, vec3(2.2));
	EMISSION = pow(col, vec3(2.2)) * 0.07 + pow(vec3(0.6, 0.2, 0.6), vec3(2.2)) * fres * (0.1 + 0.4 * wet);
	ROUGHNESS = mix(0.9, 0.2, wet);
}
"""
	walk.shader = wsh
	_ribbon(half, half + 3.4, 0.035, walk, true)
	_ribbon(-half - 3.4, -half, 0.035, walk)


## A strip following the track between two signed offsets across it.
## UV.x runs 0 (offset a) -> 1 (offset b); UV.y = metres along / ROAD_WIDTH.
## `flip_u` makes UV.x = 1 at the road side for the left sidewalk.
## Wet-road reflections: neon and lamps above the road smear down onto the
## asphalt as soft vertical streaks (screen-space; HIGH/ULTRA only).
func _wet_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
varying vec3 wpos;
float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y); }
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 uv = SCREEN_UV;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.5);
	float puddle = smoothstep(0.35, 0.75, vn(wpos.xz * 0.12) * 0.7 + vn(wpos.xz * 0.5) * 0.3);
	float ripple = (vn(wpos.xz * 3.0 + TIME * 0.6) - 0.5) * 0.004;
	vec3 acc = vec3(0.0);
	float ws = 0.0;
	for (int i = 1; i <= 7; i++) {
		float o = float(i) * 0.022;
		vec3 c = texture(screen_tex, vec2(uv.x + ripple, uv.y - o)).rgb;
		float w = 1.0 - float(i) / 8.0;
		acc += max(c - vec3(0.42), vec3(0.0)) * w;
		ws += w;
	}
	ALBEDO = acc / ws * (0.35 + 0.9 * puddle) * (0.25 + fres) * 0.6;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


func _ribbon(a: float, b: float, y: float, material: Material, flip_u := false) -> MeshInstance3D:
	var p := _loop2.duplicate()
	p.append(_loop2[0])
	var n := p.size()
	var m2 := _loop2.size()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dist := 0.0
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	var prev_v := 0.0
	var ua := 1.0 if flip_u else 0.0
	var ub := 0.0 if flip_u else 1.0
	for i in range(n):
		var t := (_loop2[(i + 1) % m2] - _loop2[(i - 1 + m2) % m2]).normalized()
		var perp := Vector2(-t.y, t.x)
		if i > 0:
			dist += p[i].distance_to(p[i - 1])
		var yh := y + height_at(i)
		var l := Vector3(p[i].x + perp.x * b, yh, p[i].y + perp.y * b)
		var r := Vector3(p[i].x + perp.x * a, yh, p[i].y + perp.y * a)
		var v := dist / ROAD_WIDTH
		if i > 0:
			for q in [[prev_l, ub, prev_v], [prev_r, ua, prev_v], [l, ub, v], [prev_r, ua, prev_v], [r, ua, v], [l, ub, v]]:
				st.set_normal(Vector3.UP)
				st.set_uv(Vector2(q[1], q[2]))
				st.add_vertex(q[0])
		prev_l = l
		prev_r = r
		prev_v = v
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _build_start() -> void:
	var s := Node3D.new()
	s.position = START_LINE
	add_child(s)
	var white := Game.mat(Color(1, 1, 1))
	var dark := Game.mat(Color(0.15, 0.15, 0.2))
	# Checkered line across the road (road runs along x here)
	var nck := int(ROAD_WIDTH)
	for i in range(nck):
		for j in range(2):
			Game.box(s, Vector3(0.7, 0.02, 1.0), Vector3(-0.35 + j * 0.7, 0.05, -nck * 0.5 + 0.5 + i), white if (i + j) % 2 == 0 else dark)
	# Arch: posts stand off the road (half width + sidewalk)
	var red := Game.mat(Color(0.95, 0.3, 0.3))
	var hw := ROAD_WIDTH * 0.5 + 2.0
	for z in [-hw, hw]:
		Game.cylinder(s, 0.45, 0.55, 8.0, Vector3(0, 4.0, z), red, true)
		Game.sphere(s, 0.7, Vector3(0, 8.2, z), Game.mat(Game.YELLOW), true)
	Game.box(s, Vector3(1.2, 2.0, hw * 2.0 + 0.8), Vector3(0, 7.2, 0), Game.mat(Color(0.98, 0.98, 0.95)), true)
	for y in [6.1, 8.3]:
		Game.box(s, Vector3(1.3, 0.12, hw * 2.0 + 1.2), Vector3(0, y, 0), Game.mat(Color(0.2, 0.2, 0.22)))
	for z in [-hw, hw]:
		Game.box(s, Vector3(0.12, 7.6, 1.2), Vector3(0, 3.8, z), Game.mat(Color(0.9, 0.9, 0.88)))
	var nb := int(hw * 2.0)
	for i in range(nb):
		Game.box(s, Vector3(1.22, 0.5, 1.0), Vector3(0, 6.45 if i % 2 == 0 else 7.95, -hw + 0.5 + i), dark)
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
	stand.position = Vector3(-35, 0, -59)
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

const NEON := [Color(0.75, 0.2, 0.15), Color(0.2, 0.35, 0.6), Color(0.85, 0.75, 0.6), Color(0.85, 0.6, 0.15), Color(0.25, 0.45, 0.3)]  # plain painted shop signs
const TOWER_TINTS := [Color(0.62, 0.6, 0.56), Color(0.55, 0.4, 0.33), Color(0.72, 0.66, 0.56), Color(0.47, 0.48, 0.5), Color(0.6, 0.53, 0.46)]  # concrete, brick, sandstone


func _tower_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
uniform bool interior_on = true;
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
	vec3 base = pow(tint.rgb, vec3(2.2)) * mix(0.9, 0.75, smoothstep(0.0, 70.0, y)) * (1.0 - seam * 0.35);
	// Sleek glass towers: about a third of buildings are dark curtain-wall glass.
	float sleek = step(0.62, h(vec2(tint.a * 13.0, 4.0)));
	vec2 fuv = fract(UV * vec2(3.0, 2.0));  // BoxMesh face-local uv
	float edge = side * (1.0 - step(0.012, fuv.x) * step(fuv.x, 0.988));
	float crown = side * (1.0 - step(0.006, fuv.y));
	// Street-level shopfronts: glowing glass with mullions under a neon awning line.
	float shopzone = 1.0 - step(3.6, y);
	float bay = fract(f.x / 5.0);
	float glass = step(0.08, bay) * step(bay, 0.92) * step(0.35, y) * (1.0 - step(2.7, y));
	float awning = step(3.0, y) * (1.0 - step(3.35, y));
	vec3 shopc = 0.5 + 0.5 * cos(6.2832 * (h(vec2(floor(f.x / 5.0), tint.a * 31.0)) + vec3(0.0, 0.33, 0.67)));
	shopc = mix(shopc, vec3(1.0, 0.85, 0.65), 0.55);  // mostly warm shop light, a hint of colour
	// Floor ledges, window frames, AC boxes, curtains and interior falloff.
	float ledge = 1.0 - step(0.06, l.y);
	float frame = win * (1.0 - step(0.22, l.x) * step(l.x, 0.78) * step(0.32, l.y) * step(l.y, 0.74));
	float ac = step(h(cell + 9.0), 0.12) * step(0.55, l.x) * step(l.x, 0.8) * step(0.08, l.y) * step(l.y, 0.24) * step(4.0, y);
	float curtain = step(h(cell + 5.0), 0.35) * step(0.5 + 0.2 * h(cell + 6.0), l.x);
	float interior = (0.55 + 0.45 * smoothstep(0.3, 0.75, l.y)) * (1.0 - curtain * 0.55);
	vec3 glass_dark = mix(vec3(0.2, 0.26, 0.33), vec3(0.42, 0.5, 0.58), l.y);  // daytime: windows reflect the sky
	vec3 alb = base;
	alb = mix(alb, pow(glass_dark, vec3(2.2)), win * (1.0 - shopzone));
	alb = mix(alb, base * 1.5, (ledge + frame) * (1.0 - shopzone));
	alb = mix(alb, vec3(0.18, 0.18, 0.2), ac);
	// Glass curtain wall: near-black blue glass, thin floor lines.
	float fl = 1.0 - step(0.05, fract(y / 3.2));
	vec3 glassw = mix(vec3(0.07, 0.1, 0.14), vec3(0.16, 0.2, 0.26), fl);
	alb = mix(alb, glassw, sleek * side * (1.0 - shopzone));
	// Roofs: gravel with vents.
	float roof = step(0.5, wnorm.y);
	float grav = h(floor(wpos.xz * 6.0));
	alb = mix(alb, vec3(0.22, 0.21, 0.2) * (0.7 + 0.6 * grav), roof);
	ALBEDO = alb;
	// Interior mapping: each lit window shows a real 3D room (back wall, side
	// walls, floor, ceiling) with parallax as you drive past.
	float room = interior;
	if (interior_on && win * lit > 0.5) {
		vec3 U = abs(wnorm.x) > 0.5 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
		vec3 rd = normalize(wpos - CAMERA_POSITION_WORLD);
		vec3 d = vec3(dot(rd, U) / 2.4, rd.y / 3.2, max(-dot(rd, wnorm), 0.05) / 3.0);
		vec2 p = l;
		float tx = ((d.x > 0.0 ? 1.0 : 0.0) - p.x) / d.x;
		float ty = ((d.y > 0.0 ? 1.0 : 0.0) - p.y) / d.y;
		float tz = 1.0 / d.z;
		float t = min(min(tx, ty), tz);
		vec3 hit = vec3(p + d.xy * t, d.z * t);
		float shade = 1.0;
		if (t == tz) {
			shade = 0.85 + 0.15 * step(0.5, fract(hit.x * 2.0 + seed * 3.0));  // back wall + a picture
			shade *= 1.0 - 0.6 * step(0.35, hit.y) * step(hit.y, 0.6) * step(0.3, hit.x) * step(hit.x, 0.55) * step(0.6, seed);
		} else if (t == ty) {
			shade = d.y > 0.0 ? 1.25 : 0.45;  // ceiling (lamp) / floor
		} else {
			shade = 0.65;  // side walls
		}
		shade *= mix(1.0, 0.55, hit.z);  // deeper = dimmer
		room = shade * (1.0 - curtain * 0.5);
	}
	vec3 e = pow(wc, vec3(2.2)) * win * lit * step(4.0, y) * 1.3 * room * (1.0 - frame);
	e += pow(shopc, vec3(2.2)) * glass * 0.45 * step(0.3, h(vec2(floor(f.x / 5.0), tint.a))) + pow(shopc, vec3(2.2)) * awning * 1.6;
	// unlit glass catches a faint pink sky reflection
	e += vec3(0.05, 0.01, 0.05) * win * (1.0 - lit) * step(4.0, y) * (1.0 - frame);
	// Glass towers: sparse cool office light, neon corner edges and crown line.
	vec3 neon = 0.5 + 0.5 * cos(6.2832 * (h(vec2(tint.a, 7.0)) * 0.35 + vec3(0.55, 0.85, 0.15)));
	e = mix(e, pow(vec3(0.6, 0.8, 1.0), vec3(2.2)) * win * step(0.78, seed) * step(4.0, y) * 0.9, sleek * (1.0 - shopzone));
	e += pow(neon, vec3(2.2)) * (edge + crown) * 0.0 * step(0.35, h(vec2(tint.a, 2.0)) + sleek);
	EMISSION = e * max(side, 0.0) * 0.1;  // daytime: interiors barely glow
	float glossy = max(win * (1.0 - shopzone), sleek * side);
	ROUGHNESS = mix(0.75, 0.12, glossy);
	METALLIC = 0.35 * glossy;
	SPECULAR = mix(0.4, 0.8, glossy);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


## Clear space between the road edge and any building (run-off for drifts).
const RUNOFF := 18.0
var building_gap := INF  # closest building face to the road edge (m)


func _build_city() -> void:
	var towers: Array = []  # [Transform3D, Color custom]
	var signs := {}         # color index -> Array[Transform3D]
	for k in range(NEON.size()):
		signs[k] = [] as Array[Transform3D]
	var placed: Array = []  # [Vector2, radius]
	var n := _loop2.size()
	for ring in [[38.0, 50.0, 8.0, 26.0], [64.0, 90.0, 14.0, 55.0]]:
		for i in range(0, n, 5):
			var t := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
			var perp := Vector2(-t.y, t.x)
			for side in [-1.0, 1.0]:
				var off: float = _rng.randf_range(ring[0], ring[1])
				var c: Vector2 = _loop2[i] + perp * side * off
				var w := _rng.randf_range(7.0, 12.0)
				var d := _rng.randf_range(7.0, 12.0)
				var r := maxf(w, d) * 0.6
				if road_distance(Vector3(c.x, 0, c.y)) < ROAD_WIDTH * 0.5 + r + RUNOFF:
					continue
				var ok := true
				for k in corners:  # drifts swing wide: extra room on the outside of corners
					var ko: Vector2 = k.o
					var dk := c.distance_to(ko)
					if dk > k.r and dk < k.r + ROAD_WIDTH * 0.5 + r + RUNOFF + 10.0 and c.distance_to(k.c) < k.t + 40.0:
						ok = false
						break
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
				building_gap = minf(building_gap, road_distance(Vector3(c.x, 0, c.y)) - ROAD_WIDTH * 0.5 - r)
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
				# Big animated billboard on the road-facing wall of some inner towers.
				if hgt > 16.0 and _bb_rng.randf() < 0.18:
					var nrm: Vector3 = basis * Vector3(side, 0, 0)
					var bw := d * 0.78
					var bh := minf(bw * 0.6, hgt * 0.35)
					var bx := nrm.cross(Vector3.UP).normalized()
					var bxf := Transform3D(Basis(bx * bw, Vector3.UP * bh, nrm), Vector3(c.x, 0, c.y) + nrm * (w * 0.5 + 0.12) + Vector3(0, hgt * 0.62, 0))
					billboards.append(bxf)
				var ci2 := (ci + 1 + _rng.randi() % (NEON.size() - 1)) % NEON.size()
				signs[ci2].append(Transform3D(basis * Basis.from_scale(Vector3(w + 0.3, 0.35, d + 0.3)), Vector3(c.x, hgt - 0.6, c.y)))
	# Skyline: tall towers step back in tiers (art-deco setbacks) and the
	# tallest carry a slim spire, so the silhouette isn't a field of boxes.
	var spires: Array[Transform3D] = []
	for ti in range(towers.size()):
		var xf: Transform3D = towers[ti][0]
		var sc: Vector3 = xf.basis.get_scale()
		var rb := xf.basis.orthonormalized()
		var top := xf.origin.y + sc.y * 0.5
		var cust: Color = towers[ti][1]
		if sc.y < 20.0:
			continue
		var tiers := 2 if sc.y > 34.0 else 1
		var tw := sc.x
		var td := sc.z
		for k in range(tiers):
			tw *= _rng.randf_range(0.62, 0.78)
			td *= _rng.randf_range(0.62, 0.78)
			var th := sc.y * _rng.randf_range(0.18, 0.32)
			towers.append([Transform3D(rb * Basis.from_scale(Vector3(tw, th, td)), Vector3(xf.origin.x, top + th * 0.5, xf.origin.z)),
				Color(cust.r, cust.g, cust.b, fmod(cust.a + 0.37 * (k + 1), 1.0))])
			top += th
		if sc.y > 30.0 and _rng.randf() < 0.6:
			var sp := _rng.randf_range(5.0, 11.0)
			spires.append(Transform3D(rb * Basis.from_scale(Vector3(0.35, sp, 0.35)), Vector3(xf.origin.x, top + sp * 0.5, xf.origin.z)))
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
	tower_mat = _tower_material()
	mmi.material_override = tower_mat
	tower_mat.next_pass = Game.outline_material(1.6)
	tower_mat.set_shader_parameter("interior_on", Quality.level >= 2)
	Quality.changed.connect(func(_l: int, _n: String) -> void: tower_mat.set_shader_parameter("interior_on", Quality.level >= 2))
	add_child(mmi)
	for k in signs.keys():
		_multimesh(BoxMesh.new(), signs[k], Game.mat(NEON[k], 0.7), false)
	_build_billboards()
	# Rooftop clutter: AC units, water tanks, stair huts (one draw call).
	var junk: Array[Transform3D] = []
	for tw in towers:
		var xf: Transform3D = tw[0]
		var sc: Vector3 = xf.basis.get_scale()
		var rb := xf.basis.orthonormalized()
		for k in range(_rng.randi_range(1, 3)):
			var lx := _rng.randf_range(-0.35, 0.35) * sc.x
			var lz := _rng.randf_range(-0.35, 0.35) * sc.z
			var bs := Vector3(_rng.randf_range(0.8, 2.2), _rng.randf_range(0.6, 2.0), _rng.randf_range(0.8, 2.2))
			junk.append(Transform3D(rb * Basis.from_scale(bs), xf.origin + rb * Vector3(lx, sc.y * 0.5 + bs.y * 0.5, lz)))
	junk.append_array(spires)  # spires share the rooftop-clutter draw call
	_multimesh(BoxMesh.new(), junk, Game.mat(Color(0.3, 0.29, 0.34)), false)
	# Blinking red aircraft beacons on the tall towers (one draw call).
	var tops: Array[Transform3D] = []
	for tw in towers:
		var xf: Transform3D = tw[0]
		var hgt2: float = xf.basis.get_scale().y
		if xf.origin.y + hgt2 * 0.5 > 36.0 and xf.origin.y > hgt2 * 0.6:  # top tier only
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
			if Vector2(c.x, c.y).distance_to(START_LINE_2D) < 12.0 or height_at(i) > 0.05:
				continue
			poles.append(Transform3D(Basis(), Vector3(c.x, 2.5, c.y)))
			var hc: Vector2 = c - perp * side * 1.0
			heads.append(Transform3D(Basis(), Vector3(hc.x, 5.0, hc.y)))
	var pole := CylinderMesh.new()
	pole.top_radius = 0.1
	pole.bottom_radius = 0.14
	pole.height = 5.0
	pole.radial_segments = 6
	var pole_mmi := _multimesh(pole, poles, Game.mat(Color(0.3, 0.3, 0.38)), false)
	var head := SphereMesh.new()
	head.radius = 0.45
	head.height = 0.6
	head.radial_segments = 10
	head.rings = 5
	var head_mmi := _multimesh(head, heads, Game.mat(Color(0.9, 0.88, 0.8)), false)
	# Volumetric light shafts: soft additive cones from each lamp head down to
	# the road, catching the rain/haze (one draw call, MEDIUM and up).
	var cone := CylinderMesh.new()
	cone.top_radius = 0.35
	cone.bottom_radius = 3.4
	cone.height = 4.8
	cone.radial_segments = 14
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	var shafts: Array[Transform3D] = []
	for hx in heads:
		shafts.append(Transform3D(Basis(), hx.origin - Vector3(0, 2.45, 0)))
	var csh := Shader.new()
	csh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
varying float hgt;
void vertex() { hgt = VERTEX.y / 4.8 + 0.5; }
void fragment() {
	float edge = pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 1.6);
	float fade = smoothstep(0.0, 0.35, hgt) * (0.35 + 0.65 * hgt);
	ALBEDO = vec3(1.0, 0.78, 0.5) * edge * fade * 0.07;
}
"""
	var cm := ShaderMaterial.new()
	cm.shader = csh
	light_shafts = _multimesh(cone, shafts, cm, false)
	for li in range(poles.size()):
		var lp: Vector3 = poles[li].origin
		_add_breakable(Vector3(lp.x, 0, lp.z), 0.5, "lamp", [[pole_mmi.multimesh, li], [head_mmi.multimesh, li], [light_shafts.multimesh, li]])
	light_shafts.visible = false  # daytime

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
	for k in corners:
		if not k.tough:
			continue  # sweepers flow; only the tough corners get E-BRAKE boards
		var din: Vector2 = k.din
		var dout: Vector2 = k.dout
		var at: Vector2 = k.apex - k.inward * 15.0
		var right_turn := Vector2(-din.y, din.x).dot(dout) > 0.0  # viewer's right = (-fz, fx)
		var col: Color = Color(1.0, 0.55, 0.15)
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
		t.text = ("E-BRAKE  >>>" if right_turn else "<<<  E-BRAKE")
		t.font_size = 110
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


func _build_apex_pads() -> void:
	# Glowing chevron pads on the inside line of every corner. Drift across one
	# and it pays a boost + points (player only). One draw call for all 12.
	var xf: Array[Transform3D] = []
	for k in corners:
		if k.deg < 40.0:
			continue
		var at: Vector2 = k.apex + k.inward * 3.6
		var dir: Vector2 = (k.din + k.dout).normalized()
		var p3 := Vector3(at.x, 0.055 + height_at(k.si), at.y)
		var d3 := Vector3(dir.x, 0, dir.y)
		apexes.append([p3, d3])
		xf.append(Transform3D(Basis(Vector3.UP, atan2(-d3.x, -d3.z)), p3))
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
void fragment() {
	vec2 uv = UV;
	float chev = fract((1.0 - uv.y) * 3.0 - abs(uv.x - 0.5) * 1.4 - TIME * 1.6);
	float stripe = smoothstep(0.0, 0.08, chev) * (1.0 - smoothstep(0.35, 0.45, chev));
	float edge = smoothstep(0.42, 0.5, abs(uv.x - 0.5)) + smoothstep(0.44, 0.5, abs(uv.y - 0.5));
	float fade = 1.0 - smoothstep(0.3, 0.5, abs(uv.y - 0.5));
	vec3 col = mix(vec3(0.2, 1.0, 1.0), vec3(1.0, 0.3, 0.8), uv.y);
	ALBEDO = col * (stripe * 1.4 * fade + clamp(edge, 0.0, 1.0) * 0.8);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var q := PlaneMesh.new()
	q.size = Vector2(4.6, 8.0)
	_multimesh(q, xf, m, false)


func _build_trees() -> void:
	# Each tree = tapered trunk + 3-4 lumpy canopy clumps with leaf shading and
	# a hint of neon rim light. Park trees fill the infield; street trees in
	# planters line the sidewalks. Three draw calls for the whole forest.
	var clumps: Array[Transform3D] = []
	var tints: Array[Color] = []
	var trunks: Array[Transform3D] = []
	var planters: Array[Transform3D] = []
	var spots: Array = []  # [Vector2, scale, street?]
	var tries := 0
	while spots.size() < 70 and tries < 5000:
		tries += 1
		var p := Vector2(_rng.randf_range(-110, 110), _rng.randf_range(-230, -60))  # infield park
		if _clear(p, 3.0):
			spots.append([p, _rng.randf_range(0.85, 1.5), false])
	var n := _loop2.size()
	for i in range(8, n, 11):
		var t := (_loop2[(i + 1) % n] - _loop2[(i - 1 + n) % n]).normalized()
		var perp := Vector2(-t.y, t.x)
		for side in [-1.0, 1.0]:
			var c: Vector2 = _loop2[i] + perp * side * (ROAD_WIDTH * 0.5 + 1.2 + 2.3)
			if road_distance(Vector3(c.x, 0, c.y)) < ROAD_WIDTH * 0.5 + 3.0:
				continue
			if c.distance_to(START_LINE_2D) < 40.0 or c.distance_to(Vector2(-35, -59)) < 20.0:
				continue
			var near_corner := false
			for k in corners:
				if c.distance_to(k.apex) < 20.0:
					near_corner = true
			var blocked := near_corner
			for k in _keepout:
				if c.distance_to(k[0]) < k[1] + 2.0:
					blocked = true
			if not blocked:
				spots.append([c, _rng.randf_range(0.7, 0.95), true])
	var recs: Array = []  # [pos, clump_from, clump_to, planter_idx]
	for sp in spots:
		var p: Vector2 = sp[0]
		var sc: float = sp[1]
		var c0 := clumps.size()
		var yaw := _rng.randf() * TAU
		trunks.append(Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc * _rng.randf_range(0.9, 1.2), sc)), Vector3(p.x, 1.25 * sc, p.y)))
		var base := Color(0.3, 0.62, 0.5).lerp(Color(0.38, 0.5, 0.75), _rng.randf()).lerp(Color(0.55, 0.65, 0.38), _rng.randf() * 0.4)
		var k := _rng.randi_range(3, 4)
		for j in range(k):
			var a := yaw + j * TAU / k + _rng.randf_range(-0.4, 0.4)
			var off := Vector3(cos(a), 0, sin(a)) * _rng.randf_range(0.5, 0.95) * sc
			var cs := _rng.randf_range(0.65, 0.9) * sc
			var hy := (3.0 + _rng.randf_range(-0.2, 0.6)) * sc
			if j == 0:
				off = Vector3.ZERO
				cs = sc
				hy = 3.6 * sc
			clumps.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(Vector3(cs, cs * 0.85, cs)), Vector3(p.x, hy, p.y) + off))
			tints.append(Color(base.r * _rng.randf_range(0.9, 1.1), base.g * _rng.randf_range(0.9, 1.1), base.b, _rng.randf()))
		var pi := -1
		if sp[2]:
			pi = planters.size()
			planters.append(Transform3D(Basis(Vector3.UP, atan2(p.x, p.y)), Vector3(p.x, 0.12, p.y)))
		recs.append([Vector3(p.x, 0, p.y), c0, clumps.size(), pi])  # breakable: no collider
	var leaf_sh := Shader.new()
	leaf_sh.code = """
shader_type spatial;
render_mode diffuse_toon;
varying flat vec4 cd;
varying vec3 wp;
varying vec3 lp;
float h3(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float n3(vec3 x) {
	vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void vertex() {
	cd = INSTANCE_CUSTOM;
	lp = VERTEX;
	float d = n3(VERTEX * 1.6 + cd.a * 13.0) * 0.7 + n3(VERTEX * 4.0 + cd.a * 7.0) * 0.3;
	VERTEX += NORMAL * (d - 0.45) * 0.75;
	// gentle sway
	VERTEX.x += sin(TIME * 1.3 + cd.a * 30.0) * 0.04 * max(VERTEX.y, 0.0);
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float leaves = n3(wp * 3.2) * 0.6 + n3(wp * 7.5) * 0.4;
	float gaps = smoothstep(0.35, 0.15, leaves);
	vec3 c = cd.rgb * mix(0.55, 1.2, leaves) * (1.0 - gaps * 0.45);
	c *= mix(0.6, 1.15, smoothstep(-1.2, 1.4, lp.y));  // darker underneath
	ALBEDO = pow(c, vec3(2.2));
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = pow(vec3(0.85, 0.3, 0.7), vec3(2.2)) * rim * 0.6 + pow(c, vec3(2.2)) * 0.35;
	ROUGHNESS = 0.95;
}
"""
	var leaf_m := ShaderMaterial.new()
	leaf_m.shader = leaf_sh
	var ball := SphereMesh.new()
	ball.radius = 1.9
	ball.height = 3.6
	ball.radial_segments = 11
	ball.rings = 6
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = ball
	mm.instance_count = clumps.size()
	for i in range(clumps.size()):
		mm.set_instance_transform(i, clumps[i])
		mm.set_instance_custom_data(i, tints[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = leaf_m
	add_child(mmi)
	var bark_sh := Shader.new()
	bark_sh.code = """
shader_type spatial;
varying vec3 lp;
float hash(vec2 p) { vec3 p3 = fract(vec3(p.xyx) * 0.1031); p3 += dot(p3, p3.yzx + 33.33); return fract((p3.x + p3.y) * p3.z); }
void vertex() { lp = VERTEX; }
void fragment() {
	float a = atan(lp.z, lp.x) * 6.0;
	float ridge = abs(fract(a + hash(vec2(floor(lp.y * 3.0), 1.0)) * 0.6) - 0.5);
	vec3 c = mix(vec3(0.2, 0.13, 0.1), vec3(0.42, 0.3, 0.22), smoothstep(0.05, 0.4, ridge));
	ALBEDO = pow(c, vec3(2.2));
	ROUGHNESS = 1.0;
}
"""
	var bark := ShaderMaterial.new()
	bark.shader = bark_sh
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.14
	trunk.bottom_radius = 0.3
	trunk.height = 2.5
	trunk.radial_segments = 8
	var trunk_mmi := _multimesh(trunk, trunks, bark, false)
	var planter := BoxMesh.new()
	planter.size = Vector3(1.6, 0.24, 1.6)
	var planter_mmi := _multimesh(planter, planters, Game.mat(Color(0.42, 0.4, 0.46)), false)
	trees = spots.size()
	for ti in range(recs.size()):
		var r: Array = recs[ti]
		var parts: Array = [[trunk_mmi.multimesh, ti]]
		for ci in range(r[1], r[2]):
			parts.append([mm, ci])
		if r[3] >= 0:
			parts.append([planter_mmi.multimesh, r[3]])
		_add_breakable(r[0], 0.9, "tree", parts)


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


func _multimesh(mesh: Mesh, xforms: Array[Transform3D], material: Material, shadows: bool) -> MultiMeshInstance3D:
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
	return mmi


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
