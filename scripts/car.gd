extends CharacterBody3D
## Beat-up pickup truck with arcade handling. Throttle, brake/reverse, steering
## and an e-brake that drops grip so you can slide. The bed visibly fills with
## the planks you're hauling; hard hits emit `crashed`.

signal crashed(impact: float)

const MAX_SPEED := 33.0
const REVERSE_MAX := 10.0
const ACCEL := 19.0
const BRAKE := 38.0
const COAST := 4.0
const TURN_RATE := 2.3
const GRIP := 9.0
const DRIFT_GRIP := 1.2
const GRAVITY := 25.0
const CRASH_LOSS := 8.0
const BED_SLOTS := 24

var driver_active := true
var frozen := false
var forward_speed := 0.0

var _tail_mat: StandardMaterial3D
var _bed: Node3D
var _wood_mats: Array = []
var _crash_cooldown := 0.0


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.0, 1.2, 4.8)
	cs.shape = shape
	cs.position = Vector3(0, 0.8, 0)
	add_child(cs)
	floor_snap_length = 0.5
	_build_visuals()


func _build_visuals() -> void:
	var paint := Game.mat(Color(0.32, 0.46, 0.44), 0.45, 0.25)
	var rust := Game.mat(Color(0.25, 0.12, 0.05), 0.95, 0.2)
	var trim := Game.mat(Color(0.5, 0.5, 0.5), 0.3, 0.9)
	var glass := Game.mat(Color(0.03, 0.04, 0.05), 0.05, 0.8)
	var black := Game.mat(Color(0.03, 0.03, 0.03), 0.9)
	Game.box(self, Vector3(2.0, 0.7, 4.8), Vector3(0, 0.78, 0), paint)
	Game.box(self, Vector3(2.02, 0.18, 1.1), Vector3(0, 0.55, 1.6), rust)
	Game.box(self, Vector3(1.9, 0.18, 1.6), Vector3(0, 1.22, -0.45), paint)
	Game.box(self, Vector3(1.92, 0.42, 1.45), Vector3(0, 1.52, -0.45), glass)
	Game.box(self, Vector3(1.9, 0.12, 1.55), Vector3(0, 1.78, -0.45), paint)
	for x in [-0.96, 0.96]:
		Game.box(self, Vector3(0.08, 0.42, 2.1), Vector3(x, 1.34, 1.3), paint)
	Game.box(self, Vector3(2.0, 0.42, 0.08), Vector3(0, 1.34, 2.36), paint)
	Game.box(self, Vector3(2.1, 0.22, 0.2), Vector3(0, 0.55, -2.45), trim)
	Game.box(self, Vector3(2.1, 0.22, 0.2), Vector3(0, 0.55, 2.45), trim)
	var head := Game.neon(Color(1.0, 0.95, 0.8), 5.0)
	Game.box(self, Vector3(0.38, 0.2, 0.05), Vector3(-0.68, 0.92, -2.42), head)
	Game.box(self, Vector3(0.38, 0.2, 0.05), Vector3(0.68, 0.92, -2.42), head)
	_tail_mat = Game.neon(Game.RED, 1.5)
	Game.box(self, Vector3(0.25, 0.3, 0.05), Vector3(-0.85, 0.95, 2.42), _tail_mat)
	Game.box(self, Vector3(0.25, 0.3, 0.05), Vector3(0.85, 0.95, 2.42), _tail_mat)
	var hub := Game.mat(Color(0.35, 0.35, 0.35), 0.4, 0.8)
	for x in [-0.95, 0.95]:
		for z in [-1.5, 1.5]:
			var w := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.45
			cm.bottom_radius = 0.45
			cm.height = 0.32
			cm.radial_segments = 12
			w.mesh = cm
			w.material_override = black
			w.rotation.z = PI / 2
			w.position = Vector3(x, 0.45, z)
			add_child(w)
			Game.box(self, Vector3(0.34, 0.3, 0.3), Vector3(x * 1.01, 0.45, z), hub)

	var lamp := SpotLight3D.new()
	lamp.position = Vector3(0, 0.95, -2.5)
	lamp.light_color = Color(1.0, 0.92, 0.78)
	lamp.light_energy = 4.0
	lamp.spot_range = 32.0
	lamp.spot_angle = 32.0
	lamp.rotation.x = deg_to_rad(-7)
	add_child(lamp)

	_bed = Node3D.new()
	add_child(_bed)
	for c in [Color(0.42, 0.28, 0.15), Color(0.5, 0.35, 0.2), Color(0.36, 0.23, 0.12)]:
		_wood_mats.append(Game.mat(c, 0.9))


## World position of the top of the cargo pile (for fly-in/out effects).
func bed_point() -> Vector3:
	return to_global(Vector3(0, 1.4 + 0.2 * (_bed.get_child_count() / 4), 1.3))


func set_cargo_visual(n: int) -> void:
	n = mini(n, BED_SLOTS)
	while _bed.get_child_count() > n:
		var c := _bed.get_child(_bed.get_child_count() - 1)
		_bed.remove_child(c)
		c.queue_free()
	while _bed.get_child_count() < n:
		var i := _bed.get_child_count()
		var layer := i / 4
		var slot := i % 4
		var p := Vector3(-0.44 + 0.88 * (slot % 2), 1.22 + 0.19 * layer, 0.8 + 1.0 * (slot / 2))
		var b := Game.box(_bed, Vector3(0.82, 0.17, 0.95), p, _wood_mats[i % _wood_mats.size()])
		b.rotation.y = randf_range(-0.12, 0.12)


func _physics_process(dt: float) -> void:
	_crash_cooldown = maxf(0.0, _crash_cooldown - dt)
	if frozen:
		velocity = Vector3.ZERO
		forward_speed = 0.0
		return

	var steer := 0.0
	var gas := false
	var braking := false
	var ebrake := false
	if driver_active:
		steer = Game.get_move().x
		gas = Game.is_gas()
		braking = Game.is_brake()
		ebrake = Game.is_ebrake()

	var fwd := -global_transform.basis.z
	var right := global_transform.basis.x
	var hv := Vector3(velocity.x, 0, velocity.z)
	var f := hv.dot(fwd)
	var l := hv.dot(right)

	if gas and not braking:
		f += ACCEL * dt * (1.0 - clampf(f / MAX_SPEED, 0.0, 1.0) * 0.6)
	elif braking:
		if f > 0.5:
			f -= BRAKE * dt
		else:
			f -= ACCEL * 0.6 * dt
	else:
		f = move_toward(f, 0.0, COAST * dt)
	if ebrake:
		f = move_toward(f, 0.0, 9.0 * dt)
	if not driver_active:
		f = move_toward(f, 0.0, 12.0 * dt)
	f = clampf(f, -REVERSE_MAX, MAX_SPEED)

	var grip := DRIFT_GRIP if ebrake else GRIP
	l = lerpf(l, 0.0, 1.0 - exp(-grip * dt))

	# Velocity stays in the old frame; turning the body creates slip that
	# grip then cancels. Low grip (e-brake) == slide.
	var nv := fwd * f + right * l
	velocity.x = nv.x
	velocity.z = nv.z
	var speed_factor := clampf(f / 9.0, -1.0, 1.0)
	var turn := TURN_RATE * (1.5 if ebrake else 1.0)
	rotate_y(-steer * turn * speed_factor * dt)

	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y -= GRAVITY * dt
	var pre := Vector2(velocity.x, velocity.z).length()
	move_and_slide()
	var post := Vector2(velocity.x, velocity.z).length()
	if get_slide_collision_count() > 0 and pre - post > CRASH_LOSS and _crash_cooldown <= 0.0:
		_crash_cooldown = 0.6
		crashed.emit(pre - post)
	forward_speed = Vector3(velocity.x, 0, velocity.z).dot(-global_transform.basis.z)

	_tail_mat.emission_energy_multiplier = 6.0 if (braking or ebrake) else 1.5
