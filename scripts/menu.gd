extends CanvasLayer
## Title screen + pause menu. Pauses the game tree while open; the paused
## neon city stays visible behind it. Esc / P / the II button opens pause.

const PINK := Color(1.0, 0.35, 0.7)
const CYAN := Color(0.35, 0.95, 1.0)

var _dim: ColorRect
var _box: VBoxContainer
var _title: Label
var _tag: Label
var _play: Button
var _help_btn: Button
var _music: Button
var _gfx: Button
var _reset: Button
var _help: Label
var _pause_btn: Button
var _reset_armed := false
var is_open := false


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_dim = ColorRect.new()
	_dim.color = Color(0.03, 0.0, 0.08, 0.62)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.add_child(center)
	_box = VBoxContainer.new()
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_box.add_theme_constant_override("separation", 12)
	center.add_child(_box)
	_title = _label("CIRCUIT SURVIVAL", 64, PINK)
	_title.add_theme_constant_override("outline_size", 14)
	_title.add_theme_color_override("font_outline_color", Color(0.25, 0.0, 0.3))
	_tag = _label("Drift the city streets. Find your flow. Build stunts. Upgrade your ride.", 20, Color(0.85, 0.9, 1.0))
	_box.add_child(_title)
	_box.add_child(_tag)
	_box.add_child(_spacer(10))
	_play = _button("PLAY", CYAN, _close)
	_help_btn = _button("HOW TO PLAY", Color(1, 1, 1), _toggle_help)
	_music = _button("", Color(1, 1, 1), _toggle_music)
	_gfx = _button("", Color(1, 1, 1), _cycle_gfx)
	_reset = _button("RESET PROGRESS", Color(1.0, 0.55, 0.5), _reset_progress)
	_help = _label("", 18, Color(1, 1, 1))
	_help.visible = false
	_box.add_child(_help)
	_dim.visible = false
	# Small pause button (top centre-right) for touch players.
	_pause_btn = Button.new()
	_pause_btn.text = "II"
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_pause_btn.add_theme_font_size_override("font_size", 22)
	_pause_btn.add_theme_stylebox_override("normal", _style(Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.4)))
	_pause_btn.add_theme_stylebox_override("hover", _style(Color(1, 1, 1, 0.2), Color(1, 1, 1, 0.6)))
	_pause_btn.add_theme_stylebox_override("pressed", _style(Color(1, 1, 1, 0.3), Color(1, 1, 1, 0.8)))
	_pause_btn.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_pause_btn.position = Vector2(_pause_btn.position.x + 250, 10)
	_pause_btn.custom_minimum_size = Vector2(48, 40)
	_pause_btn.pressed.connect(open_pause)
	add_child(_pause_btn)
	_refresh()


func _label(text: String, size: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb


func _button(text: String, col: Color, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(320, 52)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", 22)
	b.add_theme_color_override("font_color", col)
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_stylebox_override("normal", _style(Color(0.08, 0.04, 0.16, 0.85), Color(col, 0.6)))
	b.add_theme_stylebox_override("hover", _style(Color(0.16, 0.06, 0.28, 0.95), col))
	b.add_theme_stylebox_override("focus", _style(Color(0.16, 0.06, 0.28, 0.95), col))
	b.add_theme_stylebox_override("pressed", _style(Color(0.3, 0.1, 0.4, 1.0), col))
	b.pressed.connect(func() -> void:
		Sfx.play("click", -6.0)
		cb.call())
	_box.add_child(b)
	return b


func show_title() -> void:
	_title.visible = true
	_tag.visible = true
	_play.text = "PLAY"
	_reset.visible = false
	_open()


func open_pause() -> void:
	if is_open:
		return
	_title.visible = false
	_tag.visible = false
	_play.text = "RESUME"
	_reset.visible = true
	_open()


func _open() -> void:
	is_open = true
	_reset_armed = false
	_help.visible = false
	_refresh()
	_dim.visible = true
	_pause_btn.visible = false
	get_tree().paused = true
	_set_hud(false)
	_play.grab_focus()


func _close() -> void:
	is_open = false
	_dim.visible = false
	_pause_btn.visible = true
	get_tree().paused = false
	_set_hud(true)


func _set_hud(on: bool) -> void:
	var m := get_parent()
	if m and m.get("hud") is CanvasLayer:
		m.hud.visible = on
	if m and m.get("touch_ui") is Control:
		m.touch_ui.visible = on and DisplayServer.is_touchscreen_available()


func _toggle_help() -> void:
	_help.visible = not _help.visible
	if DisplayServer.is_touchscreen_available():
		_help.text = "Hold DRIVE to go. Left stick: steer (pull down to back up) - turn in hard at speed to drift the sweepers\nE-BRAKE: tap it into the two tight right-handers (orange E-BRAKE boards) to swing the car round\nThe lap drifts up a SPIRAL RAMP onto the elevated highway. HOP OUT to walk"
	else:
		_help.text = "Hold W to drive     A / D steer: turn in hard at speed to drift the sweepers     S  brake / back up\nSPACE  e-brake: tap it into the two tight right-handers (orange E-BRAKE boards)     SPIRAL RAMP up to the highway on every lap\nE  hop out / in     R  back on track     M  music     Q  graphics     Esc  pause"
	_help.text += "\n\nDrift to score: longer drifts climb the multiplier; only a real smash loses it.\nKeep drifting to build FLOW - a faster car and a golden trail. Scrapes cost a little flow. Straighten out of a long drift for a boost - sparks go blue, orange, pink as it charges.\nCross the glowing chevron pads on the inside of corners while drifting for an APEX BOOST.\nDrive into the glowing RACE arch to start a race - your drift score pays bonus planks.\nPlace well to win planks, then stop on a blue plate in the stunt park to build ramps and boosts.\nSpend planks at the GARAGE to upgrade engine, tyres and nitro."


func _toggle_music() -> void:
	Sfx.music_on = not Sfx.music_on
	if Sfx.music.stream != null:
		Sfx.music.stream_paused = not Sfx.music_on
	_refresh()


func _cycle_gfx() -> void:
	Quality.auto = false
	Quality.set_level((Quality.level + 1) % 4)
	Quality._save()
	_refresh()


func _reset_progress() -> void:
	if not _reset_armed:
		_reset_armed = true
		_reset.text = "TAP AGAIN TO ERASE EVERYTHING"
		return
	Game.reset_progress()
	get_tree().paused = false
	get_tree().reload_current_scene()


func _refresh() -> void:
	_music.text = "MUSIC: " + ("ON" if Sfx.music_on else "OFF")
	_gfx.text = "GRAPHICS: " + Quality.NAMES[Quality.level]
	if not _reset_armed:
		_reset.text = "RESET PROGRESS"


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and (e.keycode == KEY_ESCAPE or e.keycode == KEY_P):
		if is_open:
			_close()
		else:
			open_pause()
		get_viewport().set_input_as_handled()
