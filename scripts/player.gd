extends CharacterBody3D
## On-foot character. Moves relative to the camera's yaw.

const SPEED := 7.5
const GRAVITY := 25.0

var cam_yaw := 0.0


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.8
	cs.shape = shape
	cs.position = Vector3(0, 0.9, 0)
	add_child(cs)

	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.38
	cm.height = 1.7
	mi.mesh = cm
	mi.material_override = Game.dark(Color(0.1, 0.06, 0.16))
	mi.position = Vector3(0, 0.88, 0)
	add_child(mi)
	Game.box(self, Vector3(0.5, 0.12, 0.2), Vector3(0, 1.45, -0.3), Game.neon(Game.GREEN, 5.0))
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.4
	tm.outer_radius = 0.48
	ring.mesh = tm
	ring.material_override = Game.neon(Game.GREEN, 4.0)
	ring.position = Vector3(0, 0.9, 0)
	add_child(ring)


func _physics_process(dt: float) -> void:
	var m := Game.get_move()
	var fwd := Vector3(-sin(cam_yaw), 0, -cos(cam_yaw))
	var right := Vector3(cos(cam_yaw), 0, -sin(cam_yaw))
	var dir := (fwd * m.y + right * m.x).limit_length(1.0)
	velocity.x = dir.x * SPEED
	velocity.z = dir.z * SPEED
	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y -= GRAVITY * dt
	move_and_slide()
	if dir.length() > 0.1:
		rotation.y = lerp_angle(rotation.y, atan2(-dir.x, -dir.z), 1.0 - exp(-12.0 * dt))
