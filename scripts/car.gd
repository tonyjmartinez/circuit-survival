extends CharacterBody3D
## Arcade car: throttle, brake/reverse, steering, and an e-brake that drops
## rear grip so you can drift.

const MAX_SPEED := 34.0
const REVERSE_MAX := 10.0
const ACCEL := 20.0
const BRAKE := 36.0
const COAST := 4.0
const TURN_RATE := 2.3
const GRIP := 9.0
const DRIFT_GRIP := 1.1
const GRAVITY := 25.0

var driver_active := true
var frozen := false
var forward_speed := 0.0

var _underglow_mat: StandardMaterial3D
var _tail_mat: StandardMaterial3D


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.0, 1.0, 4.0)
	cs.shape = shape
	cs.position = Vector3(0, 0.6, 0)
	add_child(cs)
	floor_snap_length = 0.5
	_build_visuals()


func _build_visuals() -> void:
	var body := Game.dark(Color(0.08, 0.04, 0.14))
	Game.box(self, Vector3(1.9, 0.55, 4.0), Vector3(0, 0.6, 0), body)
	Game.box(self, Vector3(1.6, 0.5, 2.0), Vector3(0, 1.1, 0.3), body)
	var trim := Game.neon(Game.CYAN, 4.0)
	Game.outline_box(self, Vector3(1.9, 0.55, 4.0), Vector3(0, 0.33, 0), trim, 0.06)
	Game.outline_box(self, Vector3(1.6, 0.45, 2.0), Vector3(0, 0.88, 0.3), Game.neon(Game.MAGENTA, 4.0), 0.05)
	_underglow_mat = Game.neon(Game.CYAN, 3.0)
	Game.box(self, Vector3(2.1, 0.04, 4.2), Vector3(0, 0.12, 0), _underglow_mat)
	var head := Game.neon(Color(1, 1, 0.9), 6.0)
	Game.box(self, Vector3(0.45, 0.15, 0.05), Vector3(-0.6, 0.65, -2.02), head)
	Game.box(self, Vector3(0.45, 0.15, 0.05), Vector3(0.6, 0.65, -2.02), head)
	_tail_mat = Game.neon(Color(1, 0.05, 0.1), 3.0)
	Game.box(self, Vector3(1.6, 0.1, 0.05), Vector3(0, 0.7, 2.02), _tail_mat)
	var tire := Game.dark(Color(0.02, 0.02, 0.03))
	var rim := Game.neon(Game.MAGENTA, 3.0)
	for x in [-1.0, 1.0]:
		for z in [-1.3, 1.3]:
			var w := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.42
			cm.bottom_radius = 0.42
			cm.height = 0.3
			w.mesh = cm
			w.material_override = tire
			w.rotation.z = PI / 2
			w.position = Vector3(x, 0.42, z)
			add_child(w)
			Game.box(self, Vector3(0.32, 0.18, 0.18), Vector3(x * 1.02, 0.42, z), rim)
	var lamp := SpotLight3D.new()
	lamp.position = Vector3(0, 0.8, -2.2)
	lamp.light_color = Color(0.8, 0.95, 1.0)
	lamp.light_energy = 3.0
	lamp.spot_range = 30.0
	lamp.spot_angle = 35.0
	lamp.rotation.x = deg_to_rad(-8)
	add_child(lamp)


func _physics_process(dt: float) -> void:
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
	f = clampf(f, -REVERSE_MAX, MAX_SPEED)

	var grip := DRIFT_GRIP if ebrake else GRIP
	l = lerpf(l, 0.0, 1.0 - exp(-grip * dt))

	# Velocity stays in the old frame; turning the body creates slip that
	# grip then cancels. Low grip (e-brake) == drift.
	velocity.x = (fwd * f + right * l).x
	velocity.z = (fwd * f + right * l).z
	var speed_factor := clampf(f / 9.0, -1.0, 1.0)
	var turn := TURN_RATE * (1.5 if ebrake else 1.0)
	rotate_y(-steer * turn * speed_factor * dt)

	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y -= GRAVITY * dt
	move_and_slide()
	forward_speed = f

	_tail_mat.emission_energy_multiplier = 8.0 if (braking or ebrake) else 3.0
	_underglow_mat.emission = Game.MAGENTA if ebrake else Game.CYAN
