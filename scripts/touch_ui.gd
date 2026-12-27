extends Control
## On-screen controls for phones/tablets (landscape).
## In the car: ONE pad - touch anywhere and hold to drive, slide sideways to
## steer/drift, up = drift harder, down = softer / back up. EXIT button when
## slow. On foot: floating stick on the left half.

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
		# One pad, centre-bottom: hold = engine; slide sideways = steer (far =
		# drift); push up = drift harder, pull down = softer (or back up).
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
			elif _joy_index == -1 and (mode == "car" or event.position.x < size.x * 0.5):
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
	Game.touch_drift = 0.0
	if _joy_index >= 0:
		var v := ((_joy_pos - _joy_origin) / JOY_RADIUS).limit_length(1.0)
		if v.length() < DEADZONE:
			v = Vector2.ZERO
		if mode == "car":
			Game.touch_gas = true  # holding the pad IS the engine
			Game.touch_move = Vector2(v.x, 0.0)
			Game.touch_drift = clampf(-v.y * 1.4, -1.0, 1.0)
		else:
			Game.touch_move = Vector2(v.x, -v.y)
	else:
		Game.touch_move = Vector2.ZERO


func _draw() -> void:
	var font := ThemeDB.fallback_font
	# Thumb stick
	var rest := Vector2(size.x * 0.5, size.y - 150) if mode == "car" else Vector2(170, size.y - 170)
	var origin := _joy_origin if _joy_index >= 0 else rest
	if mode == "car":
		var a := 0.75 if _joy_index >= 0 else 0.5
		draw_string(font, origin + Vector2(-90, -JOY_RADIUS - 14), "HARDER", HORIZONTAL_ALIGNMENT_CENTER, 180, 13, Color(1.0, 0.6, 0.2, a))
		draw_string(font, origin + Vector2(-90, JOY_RADIUS + 26), "SOFTER / BACK", HORIZONTAL_ALIGNMENT_CENTER, 180, 13, Color(0.5, 0.9, 1.0, a))
		if _joy_index < 0:
			draw_string(font, origin + Vector2(-90, 6), "HOLD", HORIZONTAL_ALIGNMENT_CENTER, 180, 18, Color(Game.PINK, 0.9))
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
