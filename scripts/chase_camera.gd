extends Camera3D
## Smooth chase camera. In car mode it swings behind the car's heading;
## on foot it keeps its yaw so movement stays predictable.

var target: Node3D
var yaw := 0.0
var follow_heading := true
var dist := 9.0
var height := 4.2


func snap() -> void:
	if target == null:
		return
	global_position = _desired()
	look_at(target.global_position + Vector3.UP, Vector3.UP)


func _desired() -> Vector3:
	return target.global_position + Vector3(sin(yaw), 0, cos(yaw)) * dist + Vector3.UP * height


func _physics_process(dt: float) -> void:
	if target == null:
		return
	if follow_heading:
		yaw = lerp_angle(yaw, target.global_rotation.y, 1.0 - exp(-3.5 * dt))
	global_position = global_position.lerp(_desired(), 1.0 - exp(-10.0 * dt))
	look_at(target.global_position + Vector3.UP, Vector3.UP)
