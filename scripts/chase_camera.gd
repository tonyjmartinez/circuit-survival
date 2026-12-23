extends Camera3D
## Smooth chase camera. In car mode it swings behind the truck's heading;
## on foot it keeps its yaw so movement stays predictable. `shake` (0..1)
## decays over time.

var target: Node3D
var yaw := 0.0
var follow_heading := true
var dist := 8.6
var height := 3.9
var shake := 0.0


func snap() -> void:
	if target == null:
		return
	global_position = _desired()
	look_at(_focus(), Vector3.UP)


func _focus() -> Vector3:
	var v: Vector3 = target.velocity if "velocity" in target else Vector3.ZERO
	v.y = 0.0
	return target.global_position + Vector3.UP * 1.3 + v.limit_length(30.0) * 0.12  # look ahead


func _desired() -> Vector3:
	return target.global_position + Vector3(sin(yaw), 0, cos(yaw)) * dist + Vector3.UP * height


func _physics_process(dt: float) -> void:
	if target == null:
		return
	if follow_heading:
		# Look where the car is GOING, not where its nose points: drifts swing
		# the car under a steady camera instead of whipping the view around.
		var want: float = target.global_rotation.y
		var v: Vector3 = target.velocity if "velocity" in target else Vector3.ZERO
		v.y = 0.0
		if v.length() > 4.0:
			want = lerp_angle(want, atan2(-v.x, -v.z), 0.65)
		yaw = lerp_angle(yaw, want, 1.0 - exp(-3.0 * dt))
	global_position = global_position.lerp(_desired(), 1.0 - exp(-8.0 * dt))
	look_at(_focus(), Vector3.UP)
	if shake > 0.0:
		shake = maxf(0.0, shake - dt * 2.5)
		var s := shake * shake * 0.6
		h_offset = randf_range(-s, s)
		v_offset = randf_range(-s, s)
	else:
		h_offset = 0.0
		v_offset = 0.0
