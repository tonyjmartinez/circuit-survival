extends Node
## Procedural sound: every effect and the music loop are synthesised at
## startup (no audio files). Sfx.play("boost"), M toggles music.

const RATE := 22050
const MUSIC_RATE := 16000
const BPM := 96.0
const VOICES := 10

var streams := {}
var _players: Array = []
var _next := 0
var music: AudioStreamPlayer
var music_on := true
var _music_buf := PackedFloat32Array()
var _music_pos := 0
var _music_len := 0
var _rng := RandomNumberGenerator.new()
var played := 0  # for tests


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # music keeps playing on title/pause
	_rng.seed = 7
	if not InputMap.has_action("toggle_music"):
		InputMap.add_action("toggle_music")
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_M
		InputMap.action_add_event("toggle_music", ev)
	for i in range(VOICES):
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	music = AudioStreamPlayer.new()
	music.volume_db = -13.0
	add_child(music)
	_build_effects()
	# Music is rendered a slice per frame so startup stays snappy on web.
	_music_len = int(16.0 * 60.0 / BPM * MUSIC_RATE)
	_music_buf.resize(_music_len)


func play(sfx_name: String, volume_db := 0.0, pitch := 1.0) -> void:
	if not streams.has(sfx_name):
		return
	played += 1
	var p: AudioStreamPlayer = _players[_next]
	_next = (_next + 1) % VOICES
	p.stream = streams[sfx_name]
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_music"):
		music_on = not music_on
		if music.stream != null:
			music.stream_paused = not music_on


func _process(_dt: float) -> void:
	if _music_pos < _music_len:
		var end := mini(_music_pos + 4000, _music_len)
		_render_music(_music_pos, end)
		_music_pos = end
		if _music_pos >= _music_len:
			music.stream = _to_wav(_music_buf, MUSIC_RATE, true)
			if music_on:
				music.play()


# --- Synthesis helpers --------------------------------------------------------

func _to_wav(buf: PackedFloat32Array, rate: int, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	for i in range(buf.size()):
		bytes.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = buf.size()
	return w


func _synth(dur: float, fn: Callable) -> AudioStreamWAV:
	var n := int(dur * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var state := {"phase": 0.0, "lp": 0.0}
	for i in range(n):
		buf[i] = fn.call(float(i) / RATE, state)
	# tiny fade-out to avoid clicks
	for i in range(mini(200, n)):
		buf[n - 1 - i] *= float(i) / 200.0
	return _to_wav(buf, RATE, false)


func _tone(state: Dictionary, freq: float) -> float:
	state.phase = fmod(state.phase + freq / RATE, 1.0)
	return sin(state.phase * TAU)


func _noise_lp(state: Dictionary, k: float) -> float:
	state.lp += (_rng.randf_range(-1.0, 1.0) - state.lp) * k
	return state.lp


func _build_effects() -> void:
	streams["beep"] = _synth(0.16, func(t: float, s: Dictionary) -> float: return _tone(s, 660.0) * exp(-t * 14.0) * 0.6)
	streams["go"] = _synth(0.5, func(t: float, s: Dictionary) -> float:
		var v: float = _tone(s, 990.0)
		return (v + 0.3 * signf(v)) * exp(-t * 5.0) * 0.45)
	streams["boost"] = _synth(0.7, func(t: float, s: Dictionary) -> float:
		return (_tone(s, 180.0 + 900.0 * t) * 0.35 + _noise_lp(s, 0.25) * 0.6) * sin(PI * t / 0.7) * 0.7)
	streams["turbo"] = _synth(0.55, func(t: float, s: Dictionary) -> float:
		return (_tone(s, 400.0 + 1400.0 * t) * 0.4 + _noise_lp(s, 0.4) * 0.4) * sin(PI * t / 0.55) * 0.6)
	streams["land"] = _synth(0.4, func(t: float, s: Dictionary) -> float:
		return _tone(s, maxf(110.0 - 160.0 * t, 40.0)) * exp(-t * 9.0) * 0.9 + _noise_lp(s, 0.3) * exp(-t * 30.0) * 0.5)
	streams["crash"] = _synth(0.6, func(t: float, s: Dictionary) -> float:
		# Muffled body thud rather than a noise blast.
		return _noise_lp(s, 0.12) * exp(-t * 16.0) * 0.8 + _tone(s, maxf(90.0 - 120.0 * t, 45.0)) * exp(-t * 11.0) * 0.55)
	streams["pop"] = _synth(0.55, func(t: float, s: Dictionary) -> float:
		var sweep: float = _tone(s, 300.0 + 2600.0 * minf(t, 0.12)) * exp(-t * 10.0) * 0.6
		var sparkle := 0.0
		for k in range(3):
			var tk := t - 0.12 - k * 0.08
			if tk > 0.0:
				sparkle += sin(TAU * (1600.0 + k * 500.0) * tk) * exp(-tk * 25.0) * 0.25
		return sweep + sparkle)
	streams["chime"] = _synth(0.45, func(t: float, s: Dictionary) -> float:
		var notes := [880.0, 1108.7, 1318.5]
		var k := mini(int(t / 0.08), 2)
		var tk := t - k * 0.08
		return sin(TAU * notes[k] * tk) * exp(-tk * 9.0) * 0.45)
	streams["boing"] = _synth(0.6, func(t: float, s: Dictionary) -> float:
		return _tone(s, 160.0 + 260.0 * t + 70.0 * sin(TAU * 11.0 * t)) * exp(-t * 4.0) * 0.6)
	streams["click"] = _synth(0.08, func(t: float, s: Dictionary) -> float: return _noise_lp(s, 0.8) * exp(-t * 60.0) * 0.6 + _tone(s, 1200.0) * exp(-t * 50.0) * 0.3)
	streams["fanfare"] = _synth(1.3, func(t: float, s: Dictionary) -> float:
		var notes := [523.3, 659.3, 784.0, 1046.5]
		var k := mini(int(t / 0.14), 3)
		var tk := t - k * 0.14
		var f: float = notes[k]
		var v := sin(TAU * f * tk) + 0.4 * sin(TAU * f * 2.0 * tk)
		return v * exp(-tk * (2.0 if k == 3 else 7.0)) * 0.35)
	streams["nope"] = _synth(0.25, func(t: float, s: Dictionary) -> float:
		var v: float = _tone(s, 220.0 - 80.0 * t)
		return signf(v) * 0.18 * exp(-t * 8.0))


# --- Music: a mellow night-drive loop (Am F C G), kick + hats + bass + arp ----

func _render_music(from: int, to: int) -> void:
	var beat_len := 60.0 / BPM
	var chords := [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]  # Am F C G (MIDI)
	for i in range(from, to):
		var t := float(i) / MUSIC_RATE
		var beat := t / beat_len
		var bar := int(beat / 4.0) % 4
		var tb := fmod(beat, 1.0) * beat_len        # time since beat
		var t8 := fmod(beat * 2.0, 1.0) * beat_len * 0.5
		var t16 := fmod(beat * 4.0, 1.0) * beat_len * 0.25
		var ch: Array = chords[bar]
		var v := 0.0
		# kick on every beat
		v += sin(TAU * (50.0 + 90.0 * exp(-tb * 30.0)) * tb) * exp(-tb * 9.0) * 0.55
		# offbeat hat (deterministic noise)
		var off := fmod(beat + 0.5, 1.0) * beat_len
		v += (fmod(sin(float(i) * 12.9898) * 43758.5453, 1.0) - 0.5) * exp(-off * 60.0) * 0.18
		# bass: root, eighth notes
		var bf := 440.0 * pow(2.0, (ch[0] - 24 - 69) / 12.0)
		var bp := fmod(bf * t, 1.0)
		v += (absf(bp * 4.0 - 2.0) - 1.0) * (0.6 + 0.4 * exp(-t8 * 8.0)) * 0.28
		# pad: soft chord
		for n in ch:
			v += sin(TAU * 440.0 * pow(2.0, (n - 69) / 12.0) * t) * 0.045
		# arp: sixteenth plinks up the chord, an octave up
		var step := int(beat * 4.0) % 4
		var an: int = ch[step % 3] + 12 + (12 if step == 3 else 0)
		v += sin(TAU * 440.0 * pow(2.0, (an - 69) / 12.0) * t16) * exp(-t16 * 18.0) * 0.12
		_music_buf[i] = v * 0.7
