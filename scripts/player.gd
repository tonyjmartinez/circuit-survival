extends CharacterBody3D
## On-foot character: a round little driver with a big helmet. Moves
## relative to the camera's yaw and bobs while walking.

const SPEED := 7.5
const GRAVITY := 25.0

var cam_yaw := 0.0
var _vis: Node3D
var _bob := 0.0


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.6
	cs.shape = shape
	cs.position = Vector3(0, 0.8, 0)
	add_child(cs)

	_vis = Node3D.new()
	add_child(_vis)
	var suit := Game.mat(Game.ORANGE, 0.6)
	var white := Game.mat(Color(1, 1, 1), 0.4)
	var skin := Game.mat(Color(1.0, 0.82, 0.68), 0.7)
	var dark := Game.mat(Color(0.15, 0.12, 0.2))
	var body := Game.sphere(_vis, 0.42, Vector3(0, 0.62, 0), suit, true)
	body.scale = Vector3(1.0, 1.1, 0.9)
	for x in [-0.18, 0.18]:
		Game.sphere(_vis, 0.13, Vector3(x, 0.15, 0), dark, true)
		Game.sphere(_vis, 0.11, Vector3(x * 2.6, 0.7, 0), suit, true)
	Game.sphere(_vis, 0.42, Vector3(0, 1.38, 0), white, true)  # helmet
	Game.sphere(_vis, 0.3, Vector3(0, 1.33, -0.17), skin)       # face
	for x in [-0.11, 0.11]:
		Game.sphere(_vis, 0.05, Vector3(x, 1.38, -0.44), dark)
	Game.box(_vis, Vector3(0.86, 0.1, 0.5), Vector3(0, 1.62, -0.05), Game.mat(Game.ORANGE))  # stripe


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
		_bob += dt * 14.0
	else:
		_bob = lerpf(_bob, round(_bob / PI) * PI, 1.0 - exp(-10.0 * dt))
	_vis.position.y = absf(sin(_bob)) * 0.12
	_vis.rotation.z = sin(_bob) * 0.08
