extends Control
## Opening "still animation" (spec §4.8): six Blender-rendered stills with slow zoom/pan,
## a parallax foreground layer on some shots, captions, drifting dust, skip button.

signal finished

const SHOT_SEC := 8.0
const FADE := 0.9
const SHOTS := [
	{"img": 1, "kicker": "A.D. 2094 · 신호", "caption": "2094년. 우주에서 한 줄의 신호가 도착했다.\n— 생명을 지켜 다오.", "zoom": [1.0, 1.12], "pan": [Vector2(0, 0.02), Vector2(0, -0.03)]},
	{"img": 2, "kicker": "설계자", "caption": "보낸 이는 오래전 사라진 문명.\n우리는 그들을 '설계자'라 부른다.", "zoom": [1.15, 1.0], "pan": [Vector2(0, -0.02), Vector2(0, 0.02)]},
	{"img": 3, "kicker": "보레아스 성계", "caption": "첫 신호는 보레아스 성계의 다섯 행성을 가리켰다.\n그러나 신호는 그 너머로도 이어진다.", "zoom": [1.0, 1.1], "pan": [Vector2(0.04, 0), Vector2(-0.04, 0)]},
	{"img": 4, "kicker": "A.D. 2149 · 출항", "caption": "2149년. 거점 도시 노바 테라에서\n탐사선 아르카디아호가 출항한다.", "zoom": [1.05, 1.18], "pan": [Vector2(-0.02, 0.01), Vector2(0.03, -0.01)]},
	{"img": 5, "kicker": "렌즈 대원", "caption": "각 행성의 동굴 깊은 곳엔 봉인 코어가 잠들어 있다.\n위험한 강과 재해를 넘어 코어를 모아라.", "zoom": [1.0, 1.1], "pan": [Vector2(0.02, 0), Vector2(-0.02, -0.01)]},
	{"img": 6, "kicker": "EXO-LENS ARCADIA", "caption": "코어가 모일 때마다, 설계자의 별길이 한 구간씩 열린다.", "zoom": [1.12, 1.0], "pan": [Vector2(0, 0), Vector2(0, 0.02)]},
]

## v4.6 P: the black between two stills (and after the last) is held at most this long (wall clock)
## while the shader warm-up draws behind it. The stills themselves move with no compile under them: on a
## first run every compile is a real one (no GPU program cache yet), and a warm frame in the zoom or the
## captions showed as a stall every half second (docs/perf/v4.6-first-run.md).
const CUT_HOLD_MS := WarmupPre.CUT_HOLD_MS   # (this session's: WarmupPre.hold_ms)

var standalone := false      # tests: don't change scenes
var warm: WarmupPre = null   # the world's shaders, warmed at the cuts
var holds := 0               # cuts held for the warm-up (tests, perf)
var _hold_from := -1         # ms the held cut began (-1: not held)
var _skip_btn: Button = null
var _skipped := false        # skipped (not ended): the title then warms at its pace (little was warmed)
var _i := -1
var _t := 0.0
var _bg: TextureRect
var _fg: TextureRect
var _kicker: Label
var _caption: Label
var _bar: ProgressBar
var _fade: ColorRect
var _done := false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(black)
	_bg = _layer()
	_fg = _layer()
	var dust := CPUParticles2D.new()
	dust.amount = 70
	dust.lifetime = 9.0
	dust.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	dust.emission_rect_extents = Vector2(900, 500)
	dust.position = Vector2(640, 360)
	dust.direction = Vector2(1, -0.3)
	dust.spread = 30.0
	dust.gravity = Vector2.ZERO
	dust.initial_velocity_min = 6.0
	dust.initial_velocity_max = 18.0
	dust.scale_amount_min = 1.0
	dust.scale_amount_max = 2.5
	dust.color = Color(0.8, 0.9, 1.0, 0.35)
	add_child(dust)
	var shade := TextureRect.new()
	var grad := GradientTexture2D.new()
	grad.fill_from = Vector2(0, 0)
	grad.fill_to = Vector2(0, 1)
	var g := Gradient.new()
	g.set_color(0, Color(0, 0, 0, 0))
	g.set_color(1, Color(0, 0, 0, 0.75))
	grad.gradient = g
	shade.texture = grad
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(shade)
	var box := VBoxContainer.new()
	box.anchor_left = 0.0
	box.anchor_right = 1.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = 24
	box.offset_right = -24
	box.offset_top = -230
	box.offset_bottom = -36
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 10)
	add_child(box)
	var krow := HBoxContainer.new()
	krow.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(krow)
	_kicker = UIStyle.plate("", UIStyle.PRIMARY, 18, "kicker")
	krow.add_child(_kicker)
	_caption = UIStyle.label("", 30, Color.WHITE, "heavy")
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_caption.add_theme_constant_override("shadow_offset_y", 3)
	var band := StyleBoxFlat.new()
	band.bg_color = Color(UIStyle.BG, 0.6)
	band.border_color = Color(UIStyle.PRIMARY, 0.55)
	band.border_width_top = 2
	band.border_width_bottom = 2
	band.content_margin_left = 20
	band.content_margin_right = 20
	band.content_margin_top = 12
	band.content_margin_bottom = 12
	_caption.add_theme_stylebox_override("normal", band)
	box.add_child(_caption)
	_bar = UIStyle.bar(UIStyle.PRIMARY, 4.0)
	box.add_child(_bar)
	var skip_btn := UIStyle.style_button(Button.new())
	_skip_btn = skip_btn
	skip_btn.text = "건너뛰기  ▶"
	skip_btn.anchor_left = 1.0
	skip_btn.anchor_right = 1.0
	skip_btn.offset_left = -190
	skip_btn.offset_right = -20
	skip_btn.offset_top = 20
	skip_btn.offset_bottom = 72
	skip_btn.pressed.connect(skip)
	add_child(skip_btn)
	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fade)
	move_child(skip_btn, -1)   # v4.6 review: over the black of a fade and of a held cut (there to press)
	if not standalone:
		Audio.music_intro()
		WebHooks.mark("intro")
		if not get_tree().has_meta("no_prewarm"):
			start_warmup()   # v4.2 §8 (T7b): the world's shaders warm behind the stills (v4.6: at the cuts)
	_next()

## The shader warm-up behind the intro, drawing only while a cut is held black (warm_gate).
func start_warmup() -> WarmupPre:
	warm = WarmupPre.new()
	warm.gate = warm_gate
	add_child(warm)
	return warm

func warm_gate() -> int:
	return WarmupPre.BURST if _hold_from >= 0 else WarmupPre.NONE

func _warm_left() -> bool:
	return warm != null and is_instance_valid(warm) and not warm.is_done()

func _end_hold() -> void:
	if _hold_from >= 0:
		_hold_from = -1
		PerfMarks.cover(false, "cut")

func _layer() -> TextureRect:
	var tr := TextureRect.new()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)
	return tr

static func _tex(path: String) -> Texture2D:
	return load(path) if ResourceLoader.exists(path) else null

func _next() -> void:
	_i += 1
	_t = 0.0
	if _i >= SHOTS.size():
		_finish()
		return
	var s: Dictionary = SHOTS[_i]
	_bg.texture = _tex("res://assets/intro/shot%d_bg.png" % s["img"])
	_fg.texture = _tex("res://assets/intro/shot%d_fg.png" % s["img"])
	_kicker.text = s["kicker"]
	_caption.text = s["caption"]

func _process(dt: float) -> void:
	if _done or _i >= SHOTS.size():
		return
	if _hold_from >= 0:   # a held cut: black, the warm-up draws (this frame too) until its time is up
		if _warm_left() and Time.get_ticks_msec() - _hold_from < WarmupPre.hold_ms:
			return
		_end_hold()
		_next()
		return
	_t += minf(dt, 0.1)   # a long frame (a warm-up frame on a slow renderer) does not eat a still's caption time
	var s: Dictionary = SHOTS[_i]
	var f := clampf(_t / SHOT_SEC, 0.0, 1.0)
	var e := f * f * (3.0 - 2.0 * f)
	var z := lerpf(s["zoom"][0], s["zoom"][1], e)
	var pan: Vector2 = s["pan"][0].lerp(s["pan"][1], e)
	var sz := size
	_apply(_bg, z, pan, sz)
	_apply(_fg, z * 1.06, pan * 1.8, sz)    # foreground moves a little more: parallax
	_fade.color.a = clampf(1.0 - _t / FADE, 0.0, 1.0) + clampf((_t - (SHOT_SEC - FADE)) / FADE, 0.0, 1.0)
	_caption.modulate.a = clampf((_t - 0.6) / 0.8, 0.0, 1.0) * clampf((SHOT_SEC - 0.4 - _t) / 0.6, 0.0, 1.0)
	_kicker.modulate.a = _caption.modulate.a
	_bar.value = ((_i + f) / SHOTS.size()) * 100.0
	if _t >= SHOT_SEC:
		if _warm_left():   # faded to black: hold the cut while the warm-up draws
			_hold_from = Time.get_ticks_msec()
			holds += 1
			PerfMarks.cover(true, "cut")
			return
		_next()

func _apply(tr: TextureRect, z: float, pan: Vector2, sz: Vector2) -> void:
	tr.pivot_offset = sz * 0.5
	tr.scale = Vector2.ONE * z
	tr.position = pan * sz

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause") or (event is InputEventKey and event.pressed and event.keycode == KEY_SPACE):
		skip()

func skip() -> void:
	_skipped = true
	_finish()

func _finish() -> void:
	if _done:
		return
	_done = true
	_end_hold()
	# v4.6 review: the title rests only on the planet the intro warmed, and only if it ran to its end
	Warmup.cut_planet = "" if _skipped or warm == null or not is_instance_valid(warm) else warm.planet
	GameState.intro_seen = true
	GameState.save_game()
	finished.emit()
	if not standalone:
		get_tree().change_scene_to_file("res://scenes/title.tscn")
