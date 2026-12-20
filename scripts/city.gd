extends Node3D
## Procedural night city on a grid. Streets, sidewalks, markings and sodium
## light pools are all drawn by one ground shader; buildings and street lamps
## are MultiMeshes so it stays cheap on phones.
##
## Grid: blocks are centered on multiples of PITCH; street centerlines sit at
## 28 + 56k on both axes. Block (0,0) is the player's scrapyard.

const PITCH := 56.0
const HALF_BLOCKS := 4
const LOT_HALF := 17.0
const LAMP_SIDE := 9.8
const LAMP_REACH := 6.5
const WALL_AT := 258.0

var lamp_heads: PackedVector3Array = PackedVector3Array()
var _rng := RandomNumberGenerator.new()


static func lamp_broken(k: int, n: int, orient: int) -> bool:
	return absi(k * 37 + n * 91 + k * n * 13 + orient * 5) % 7 == 0


func _ready() -> void:
	_rng.seed = 4242
	_build_ground()
	_build_buildings()
	_build_lamps()
	_build_walls()


const NOISE_LIB := """
float hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) { return noise(p) * 0.6 + noise(p * 2.7) * 0.3 + noise(p * 7.1) * 0.1; }
"""


func _build_ground() -> void:
	var sh := Shader.new()
	sh.code = "shader_type spatial;\n" + NOISE_LIB + """
uniform vec3 sodium = vec3(1.0, 0.55, 0.22);
uniform float pool_strength = 0.6;
varying vec3 wpos;

bool broken(int k, int n, int o) { return abs(k * 37 + n * 91 + k * n * 13 + o * 5) % 7 == 0; }

float pool(float across, float along_pos, int k, int o) {
	float t = along_pos - 14.0;
	float n = round(t / 28.0);
	if (broken(k, int(n), o)) return 0.0;
	float d = length(vec2(across - 6.5, t - n * 28.0));
	float f = clamp(1.0 - d / 11.0, 0.0, 1.0);
	return f * f;
}

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 p = wpos.xz;
	vec2 cid = floor(p / 56.0 + 0.5);
	vec2 lp = p - cid * 56.0;
	vec2 dr = 28.0 - abs(lp);
	bool rx = dr.x < 8.0;
	bool rz = dr.y < 8.0;
	float n1 = fbm(p * 0.35);
	float n2 = fbm(p * 2.3 + 17.0);
	vec3 col;
	float rough;
	if (rx || rz) {
		col = vec3(0.06, 0.06, 0.065) * (0.75 + 0.5 * n2);
		float wet = smoothstep(0.56, 0.64, fbm(p * 0.11 + 3.0));
		col *= mix(1.0, 0.5, wet);
		rough = mix(0.85, 0.08, wet);
		float m = 0.0;
		vec3 mcol = vec3(0.78, 0.76, 0.7);
		if (rx && !rz) {
			if (dr.x < 0.12 && fract(p.y / 6.0) < 0.55) { m = 1.0; mcol = vec3(0.7, 0.5, 0.1); }
			if (abs(dr.x - 7.3) < 0.1) m = 1.0;
			if (dr.y > 8.5 && dr.y < 11.0 && dr.x < 7.0 && fract(p.x / 1.2) < 0.5) m = 1.0;
		}
		if (rz && !rx) {
			if (dr.y < 0.12 && fract(p.x / 6.0) < 0.55) { m = 1.0; mcol = vec3(0.7, 0.5, 0.1); }
			if (abs(dr.y - 7.3) < 0.1) m = 1.0;
			if (dr.x > 8.5 && dr.x < 11.0 && dr.y < 7.0 && fract(p.y / 1.2) < 0.5) m = 1.0;
		}
		m *= smoothstep(0.3, 0.6, n2 + 0.15);
		col = mix(col, mcol * (0.6 + 0.4 * n1), m * 0.8);
		rough = mix(rough, 0.7, m);
	} else if (dr.x < 11.0 || dr.y < 11.0) {
		vec2 tl = abs(fract(p / 2.0) - 0.5);
		float joint = step(0.47, max(tl.x, tl.y));
		col = vec3(0.17, 0.165, 0.16) * (0.7 + 0.5 * n2) * (1.0 - joint * 0.35);
		col = mix(col, vec3(0.24, 0.23, 0.22), step(min(dr.x, dr.y), 8.4));
		rough = 0.9;
	} else {
		bool base = cid.x == 0.0 && cid.y == 0.0;
		col = base ? vec3(0.12, 0.1, 0.08) * (0.55 + 0.8 * n2) : vec3(0.08, 0.075, 0.07) * (0.6 + 0.6 * n2);
		rough = 0.95;
	}
	col *= 0.75 + 0.5 * n1;
	int kx = int(cid.x) - (lp.x > 0.0 ? 0 : 1);
	int kz = int(cid.y) - (lp.y > 0.0 ? 0 : 1);
	float l = 0.0;
	if (dr.x < 15.0) l += pool(dr.x, p.y, kx, 0);
	if (dr.y < 15.0) l += pool(dr.y, p.x, kz, 1);
	ALBEDO = col;
	ROUGHNESS = rough;
	EMISSION = sodium * l * pool_strength * (col * 5.0 + 0.04);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(WALL_AT * 2.0 + 120.0, WALL_AT * 2.0 + 120.0)
	mi.mesh = pm
	mi.material_override = m
	add_child(mi)

	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1200, 1, 1200)
	cs.shape = shape
	cs.position = Vector3(0, -0.5, 0)
	body.add_child(cs)
	add_child(body)


func _building_shader() -> Shader:
	var sh := Shader.new()
	sh.code = "shader_type spatial;\n" + NOISE_LIB + """
varying vec3 wpos;
varying flat vec3 wn;
varying flat vec4 cust;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	cust = INSTANCE_CUSTOM;
}

void fragment() {
	float seed = floor(cust.x * 100.0 + 0.5) / 100.0;
	float h = cust.y;
	float litr = cust.z;
	float style = cust.w;
	vec3 an = abs(wn);
	if (an.y > 0.5) {
		ALBEDO = vec3(0.05, 0.05, 0.055);
		ROUGHNESS = 0.9;
	} else {
		vec3 wall = style < 0.3 ? vec3(0.22, 0.11, 0.08)
			: (style < 0.55 ? vec3(0.2, 0.195, 0.185)
			: (style < 0.8 ? vec3(0.27, 0.23, 0.18) : vec3(0.1, 0.1, 0.11)));
		wall *= 0.8 + 0.4 * hash(vec2(seed, 3.1));
		float u = an.x > 0.5 ? wpos.z : wpos.x;
		float v = wpos.y;
		float side = an.x > 0.5 ? sign(wn.x) : 2.0 * sign(wn.z);
		wall *= 0.65 + 0.5 * noise(vec2(u * 0.35, v * 0.07) + seed * 10.0);
		wall *= mix(0.5, 1.0, smoothstep(0.0, 4.5, v));
		if (style < 0.3) {
			float row = fract(v / 0.3);
			float off = mod(floor(v / 0.3), 2.0) * 0.5;
			if (row < 0.1 || fract(u / 0.6 + off) < 0.05) wall *= 0.72;
		}
		vec3 albedo = wall;
		float rough = 0.92;
		float metal = 0.0;
		vec3 emit = vec3(0.0);
		if (v > 4.4 && v < h - 1.2) {
			vec2 g = vec2(u / 3.2, (v - 4.4) / 3.4);
			vec2 cell = floor(g);
			vec2 f = fract(g);
			if (f.x > 0.22 && f.x < 0.78 && f.y > 0.2 && f.y < 0.8) {
				float r = hash(cell + vec2(seed * 31.0 + side * 7.0, side * 13.0));
				albedo = vec3(0.02, 0.022, 0.025);
				rough = 0.12;
				metal = 0.6;
				if (r < litr) {
					float tone = hash(cell * 1.7 + seed);
					vec3 lc = tone < 0.6 ? vec3(1.0, 0.7, 0.4) : (tone < 0.88 ? vec3(0.9, 0.85, 0.75) : vec3(0.5, 0.65, 1.0));
					float flick = tone > 0.96 ? 0.6 + 0.4 * sin(TIME * 9.0 + r * 40.0) : 1.0;
					float blind = hash(cell + seed * 3.0) > 0.5 ? 0.55 + 0.45 * step(0.5, fract(f.y * 7.0)) : 1.0;
					emit = lc * (0.6 + 1.2 * r / max(litr, 0.01)) * flick * blind;
					albedo = lc * 0.25;
				}
			}
		} else if (v <= 4.4) {
			float sc = floor(u / 6.0);
			float sf = fract(u / 6.0);
			float r = hash(vec2(sc, seed * 7.0 + side));
			if (sf > 0.08 && sf < 0.92 && v > 0.3 && v < 3.4) {
				if (r < 0.4) {
					albedo = vec3(0.2, 0.2, 0.21) * (0.7 + 0.3 * step(0.5, fract(v * 4.0))) * (0.6 + 0.6 * noise(vec2(u, v) * 2.0));
					rough = 0.5;
					metal = 0.6;
				} else if (r < 0.58) {
					albedo = vec3(0.3, 0.22, 0.12);
					emit = vec3(1.0, 0.78, 0.5) * 1.1;
				} else {
					albedo = vec3(0.02);
					rough = 0.2;
					metal = 0.5;
				}
			}
		}
		ALBEDO = albedo;
		ROUGHNESS = rough;
		METALLIC = metal;
		EMISSION = emit;
	}
}
"""
	return sh


func _build_buildings() -> void:
	var specs: Array = []  # [center Vector3, size Vector3]
	for bx in range(-HALF_BLOCKS, HALF_BLOCKS + 1):
		for bz in range(-HALF_BLOCKS, HALF_BLOCKS + 1):
			if bx == 0 and bz == 0:
				continue
			var c := Vector2(bx * PITCH, bz * PITCH)
			var r := _rng.randf()
			if r < 0.1:
				_junk_lot(c)
				continue
			var parts: Array = []
			var L := LOT_HALF
			if r < 0.35:
				parts.append(Rect2(c.x - L, c.y - L, 2 * L, 2 * L))
			elif r < 0.65:
				if _rng.randf() < 0.5:
					parts.append(Rect2(c.x - L, c.y - L, L - 0.6, 2 * L))
					parts.append(Rect2(c.x + 0.6, c.y - L, L - 0.6, 2 * L))
				else:
					parts.append(Rect2(c.x - L, c.y - L, 2 * L, L - 0.6))
					parts.append(Rect2(c.x - L, c.y + 0.6, 2 * L, L - 0.6))
			else:
				for qx in [0, 1]:
					for qz in [0, 1]:
						parts.append(Rect2(c.x - L + qx * (L + 0.6), c.y - L + qz * (L + 0.6), L - 0.6, L - 0.6))
			var center_dist := c.length() / PITCH
			for rect in parts:
				var h := _rng.randf_range(9.0, 26.0) + _rng.randf() * maxf(0.0, 5.0 - center_dist) * 6.0
				if _rng.randf() < 0.12:
					h += _rng.randf_range(15, 35)
				h = snappedf(h - 4.4, 3.4) + 4.4 + 1.0
				var size := Vector3(rect.size.x, h, rect.size.y)
				var pos := Vector3(rect.position.x + rect.size.x / 2.0, h / 2.0, rect.position.y + rect.size.y / 2.0)
				specs.append([pos, size])
				if _rng.randf() < 0.22:
					_shop_sign(pos, size, c)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	mm.mesh = bm
	mm.instance_count = specs.size()
	var body := StaticBody3D.new()
	add_child(body)
	for i in range(specs.size()):
		var pos: Vector3 = specs[i][0]
		var size: Vector3 = specs[i][1]
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(size), pos))
		mm.set_instance_custom_data(i, Color(_rng.randf() * 10.0, size.y, _rng.randf_range(0.08, 0.32), _rng.randf()))
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		cs.shape = shape
		cs.position = pos
		body.add_child(cs)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	var m := ShaderMaterial.new()
	m.shader = _building_shader()
	mmi.material_override = m
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _shop_sign(pos: Vector3, size: Vector3, block_c: Vector2) -> void:
	# Put a small lit sign on a face that fronts a street.
	var colors := [Color(1.0, 0.15, 0.1), Color(1.0, 0.85, 0.6), Color(0.2, 1.0, 0.4), Color(0.3, 0.6, 1.0), Color(1.0, 0.5, 0.1)]
	var col: Color = colors[_rng.randi() % colors.size()]
	var hx := size.x / 2.0
	var hz := size.z / 2.0
	var options: Array = []
	if absf(pos.x + hx - (block_c.x + LOT_HALF)) < 0.1:
		options.append([Vector3(pos.x + hx + 0.15, 5.4, pos.z), Vector3(0.15, 0.9, minf(size.z * 0.5, 5.0))])
	if absf(pos.x - hx - (block_c.x - LOT_HALF)) < 0.1:
		options.append([Vector3(pos.x - hx - 0.15, 5.4, pos.z), Vector3(0.15, 0.9, minf(size.z * 0.5, 5.0))])
	if absf(pos.z + hz - (block_c.y + LOT_HALF)) < 0.1:
		options.append([Vector3(pos.x, 5.4, pos.z + hz + 0.15), Vector3(minf(size.x * 0.5, 5.0), 0.9, 0.15)])
	if absf(pos.z - hz - (block_c.y - LOT_HALF)) < 0.1:
		options.append([Vector3(pos.x, 5.4, pos.z - hz - 0.15), Vector3(minf(size.x * 0.5, 5.0), 0.9, 0.15)])
	if options.is_empty():
		return
	var o: Array = options[_rng.randi() % options.size()]
	Game.box(self, o[1], o[0], Game.neon(col, 2.2))


func _junk_lot(c: Vector2) -> void:
	# Empty lot with wrecked cars and a chain-link-ish wall.
	var rust := Game.mat(Color(0.18, 0.1, 0.06), 0.9, 0.3)
	var body := StaticBody3D.new()
	add_child(body)
	for i in range(_rng.randi_range(2, 5)):
		var p := Vector3(c.x + _rng.randf_range(-12, 12), 0.7, c.y + _rng.randf_range(-12, 12))
		var w := Game.box(self, Vector3(1.9, 1.3, 4.3), p, rust)
		w.rotation.y = _rng.randf() * TAU
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(1.9, 1.3, 4.3)
		cs.shape = shape
		cs.transform = w.transform
		body.add_child(cs)


func _build_lamps() -> void:
	var poles: Array[Transform3D] = []
	var arms: Array[Transform3D] = []
	var lit: Array[Transform3D] = []
	var dead: Array[Transform3D] = []
	var rot := Basis(Vector3.UP, PI / 2.0)
	for orient in [0, 1]:
		for k in range(-HALF_BLOCKS, HALF_BLOCKS):
			var s := 28.0 + PITCH * k
			for n in range(-9, 9):
				var along := 14.0 + 28.0 * n
				var broken := lamp_broken(k, n, orient)
				for side in [-1.0, 1.0]:
					var pole_p: Vector3
					var arm_p: Vector3
					var head_p: Vector3
					var b := Basis.IDENTITY
					if orient == 0:
						pole_p = Vector3(s + side * LAMP_SIDE, 3.75, along)
						arm_p = Vector3(s + side * (LAMP_SIDE + LAMP_REACH) / 2.0, 7.45, along)
						head_p = Vector3(s + side * LAMP_REACH, 7.35, along)
					else:
						b = rot
						pole_p = Vector3(along, 3.75, s + side * LAMP_SIDE)
						arm_p = Vector3(along, 7.45, s + side * (LAMP_SIDE + LAMP_REACH) / 2.0)
						head_p = Vector3(along, 7.35, s + side * LAMP_REACH)
					poles.append(Transform3D(Basis.IDENTITY, pole_p))
					arms.append(Transform3D(b, arm_p))
					if broken:
						dead.append(Transform3D(b, head_p))
					else:
						lit.append(Transform3D(b, head_p))
						lamp_heads.append(head_p)

	var metal := Game.mat(Color(0.12, 0.12, 0.12), 0.6, 0.6)
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.08
	pole_mesh.bottom_radius = 0.13
	pole_mesh.height = 7.5
	pole_mesh.radial_segments = 6
	_multimesh(pole_mesh, poles, metal)
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(LAMP_SIDE - LAMP_REACH + 0.3, 0.1, 0.1)
	_multimesh(arm_mesh, arms, metal)
	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.8, 0.16, 0.38)
	_multimesh(head_mesh, lit, Game.neon(Game.SODIUM, 5.0))
	_multimesh(head_mesh, dead, Game.mat(Color(0.15, 0.15, 0.14), 0.5, 0.3))


func _multimesh(mesh: Mesh, xforms: Array[Transform3D], material: Material) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _build_walls() -> void:
	var body := StaticBody3D.new()
	add_child(body)
	for i in range(4):
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		var horizontal := i < 2
		shape.size = Vector3(WALL_AT * 2.0, 20, 2) if horizontal else Vector3(2, 20, WALL_AT * 2.0)
		cs.shape = shape
		var sgn := -1.0 if i % 2 == 0 else 1.0
		cs.position = Vector3(0, 10, sgn * WALL_AT) if horizontal else Vector3(sgn * WALL_AT, 10, 0)
		body.add_child(cs)


## Positions of the n lit lamp heads closest to p (for proxy lights).
func nearest_lamps(p: Vector3, n: int) -> Array:
	var best: Array = []
	for h in lamp_heads:
		var d := Vector2(h.x - p.x, h.z - p.z).length_squared()
		if d > 2500.0:
			continue
		best.append([d, h])
	best.sort_custom(func(a, b): return a[0] < b[0])
	return best.slice(0, n)
