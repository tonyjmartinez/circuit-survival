extends CharacterBody3D
## On-foot character. Moves relative to the camera's yaw.

const SPEED := 7.5
const GRAVITY := 25.0

var cam_yaw := 0.0


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.35
	shape.height = 1.8
	cs.shape = shape
	cs.position = Vector3(0, 0.9, 0)
	add_child(cs)

	var hoodie := Game.mat(Color(0.22, 0.24, 0.18), 0.95)
	var jeans := Game.mat(Color(0.1, 0.12, 0.18), 0.9)
	var skin := Game.mat(Color(0.55, 0.4, 0.3), 0.7)
	Game.box(self, Vector3(0.22, 0.85, 0.24), Vector3(-0.13, 0.43, 0), jeans)
	Game.box(self, Vector3(0.22, 0.85, 0.24), Vector3(0.13, 0.43, 0), jeans)
	Game.box(self, Vector3(0.56, 0.65, 0.32), Vector3(0, 1.17, 0), hoodie)
	Game.box(self, Vector3(0.16, 0.6, 0.18), Vector3(-0.36, 1.15, 0), hoodie)
	Game.box(self, Vector3(0.16, 0.6, 0.18), Vector3(0.36, 1.15, 0), hoodie)
	var head := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.16
	sm.height = 0.34
	head.mesh = sm
	head.material_override = skin
	head.position = Vector3(0, 1.66, 0)
	add_child(head)
	Game.box(self, Vector3(0.38, 0.2, 0.36), Vector3(0, 1.72, 0.04), hoodie)  # hood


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
