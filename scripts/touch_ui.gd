extends Control
## On-screen controls for phones/tablets (landscape).
## Left half: floating thumb stick. Right side: one DRIFT button (in car) and a
## EXIT button when slow enough. On foot: stick only (auto enter / build).

const JOY_RADIUS := 90.0
const DEADZONE := 0.12

var mode := "car"
var action_label := "EXIT"

var _joy_index := -1
var _joy_origin := Vector2.ZERO
var _joy_pos := Vector2.ZERO
var _btn_touches := {}  # touch index -> button name


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = DisplayServer.is_touchscreen_available()


func set_mode(m: String) -> void:
	if m == mode:
		return
	mode = m
	for k in _btn_touches.keys():
		if _btn_touches[k] != "action":
			_btn_touches.erase(k)
	_sync()
	queue_redraw()


func set_action(text: String) -> void:
	if text != action_label:
		action_label = text
		queue_redraw()


func _buttons() -> Dictionary:
	var s := size
	var b := {}
	if mode == "car":
		# Big DRIVE button (hold + steer = drift), plus BRAKE and the
		# E-BRAKE (hold through a turn, let go for a mini-turbo).
		b["gas"] = [Vector2(s.x - 140, s.y - 135), 95.0, "DRIVE", Game.PINK]
		b["ebrake"] = [Vector2(s.x - 330, s.y - 95), 62.0, "E-BRAKE", Color(1.0, 0.6, 0.2)]
		b["brake"] = [Vector2(s.x - 300, s.y - 245), 48.0, "BRAKE", Color(0.5, 0.75, 1.0)]
		if action_label != "":
			b["action"] = [Vector2(s.x - 110, s.y - 320), 52.0, action_label, Color(0.85, 0.85, 0.85)]
	return b


func _hit(p: Vector2) -> String:
	var b := _buttons()
	for key in b.keys():
		if p.distance_to(b[key][0]) <= b[key][1] * 1.2:
			return key
	return ""


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		visible = true
		if event.pressed:
			var hit := _hit(event.position)
			if hit != "":
				_btn_touches[event.index] = hit
				if hit == "action":
					Game.interact_requested.emit()
			elif event.position.x < size.x * 0.5 and _joy_index == -1:
				_joy_index = event.index
				_joy_origin = event.position
				_joy_pos = event.position
		else:
			if event.index == _joy_index:
				_joy_index = -1
			_btn_touches.erase(event.index)
		_sync()
		queue_redraw()
	elif event is InputEventScreenDrag:
		if event.index == _joy_index:
			_joy_pos = event.position
			_sync()
			queue_redraw()
		elif _btn_touches.has(event.index) and _btn_touches[event.index] != "action":
			# Let the thumb slide between GAS and E-BRAKE.
			var hit := _hit(event.position)
			if hit == "gas" or hit == "ebrake":
				_btn_touches[event.index] = hit
				_sync()
				queue_redraw()


func _sync() -> void:
	var held := _btn_touches.values()
	Game.touch_gas = "gas" in held
	Game.touch_ebrake = "ebrake" in held
	Game.touch_brake = "brake" in held
	if _joy_index >= 0:
		var v := ((_joy_pos - _joy_origin) / JOY_RADIUS).limit_length(1.0)
		if v.length() < DEADZONE:
			v = Vector2.ZERO
		Game.touch_move = Vector2(v.x, -v.y)
	else:
		Game.touch_move = Vector2.ZERO


func _draw() -> void:
	var font := ThemeDB.fallback_font
	# Thumb stick
	var origin := _joy_origin if _joy_index >= 0 else Vector2(170, size.y - 170)
	var knob := origin
	if _joy_index >= 0:
		knob = origin + (_joy_pos - origin).limit_length(JOY_RADIUS)
	draw_circle(origin, JOY_RADIUS, Color(Color(0.85, 0.85, 0.85), 0.08))
	draw_arc(origin, JOY_RADIUS, 0, TAU, 48, Color(Color(0.85, 0.85, 0.85), 0.6), 3.0, true)
	draw_circle(knob, 38, Color(Color(0.85, 0.85, 0.85), 0.35 if _joy_index >= 0 else 0.2))
	draw_arc(knob, 38, 0, TAU, 32, Color(0.85, 0.85, 0.85), 3.0, true)

	var held := _btn_touches.values()
	var b := _buttons()
	for key in b.keys():
		var c: Vector2 = b[key][0]
		var r: float = b[key][1]
		var col: Color = b[key][3]
		var down: bool = key in held
		draw_circle(c, r, Color(1, 1, 1, 0.18) if not down else Color(col, 0.35))
		draw_arc(c, r, 0, TAU, 48, Color(col, 0.8), 3.0, true)
		var fs := 16 if r > 60 else 13
		draw_string(font, c + Vector2(-r, fs * 0.35), b[key][2],
			HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, Color.WHITE)
