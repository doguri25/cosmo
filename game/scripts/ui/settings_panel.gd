class_name SettingsPanel
extends Control
## v4.8 U2: every setting on one screen, opened from the title, the terminal and the in-game menu.
## A choice applies at once and is kept in settings.json at once (GameState), so there is nothing to
## confirm. Modal: keys and fingers stay here while it is open; Esc or `닫기` leaves.

signal closed

const LEVELS := [["elementary", "초등"], ["middle", "중등"], ["high", "고등"]]
const HUD_MODES := [["full", "기본"], ["minimal", "최소"], ["hidden", "숨김"]]

var choices := {}                  # setting -> UIKit.Segmented
var level_buttons := {}
var sound_button: Button
var intro_button: Button
var close_button: Button
var on_title := true               # opened from the title (the intro can be watched again from there)
var _rows: VBoxContainer
var _scroll: ScrollContainer
var _sound: SoundPanel
var _closing := false
var _narrow := false

func _ready() -> void:
	name = "SettingsPanel"
	Controls.ensure_actions()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	get_viewport().size_changed.connect(_build)
	Audio.play("ui_open", -14.0)

func _build() -> void:
	var at := _scroll.scroll_vertical if is_instance_valid(_scroll) else 0
	for c in get_children():
		if c is SoundPanel:
			continue
		remove_child(c)
		c.queue_free()
	choices.clear()
	level_buttons.clear()
	var sz := get_viewport().get_visible_rect().size
	_narrow = sz.x < 1000.0
	var bg := ColorRect.new()
	bg.color = Color(UIStyle.BG, 0.97)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.add_theme_constant_override("separation", 0)
	add_child(v)
	var head := MarginContainer.new()
	for s in ["left", "right"]:
		head.add_theme_constant_override("margin_" + s, 24 if _narrow else 56)
	head.add_theme_constant_override("margin_top", 16)
	head.add_theme_constant_override("margin_bottom", 10)
	v.add_child(head)
	var hr := HBoxContainer.new()
	hr.add_theme_constant_override("separation", 14)
	head.add_child(hr)
	hr.add_child(UIGlyph.make("gear", UIStyle.fs(30), UIStyle.PRIMARY))
	var t := UIStyle.label("설정", 30, UIStyle.TEXT, "heavy")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hr.add_child(t)
	close_button = UIKit.close_button(close)
	hr.add_child(close_button)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.follow_focus = true
	UIStyle.touch_scroll(_scroll)
	v.add_child(_scroll)
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s in ["left", "right"]:
		m.add_theme_constant_override("margin_" + s, 24 if _narrow else 56)
	m.add_theme_constant_override("margin_bottom", 24)
	_scroll.add_child(m)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 14)
	m.add_child(_rows)
	_fill()
	UIStyle.fit_tree(self)
	if at > 0:
		_scroll.set_deferred("scroll_vertical", at)
	if is_instance_valid(_sound):
		move_child(_sound, -1)

func _fill() -> void:
	_choice("quality", "그래픽", "낮음으로 하면 느린 기기에서도 부드러워요.", [["high", "높음"], ["low", "낮음"]], GameState.quality,
		func(id): GameState.quality = id)
	sound_button = UIKit.button("소리 조절", "mute" if GameState.audio["muted"] else "sound", UIStyle.PRIMARY, false, 18)
	sound_button.pressed.connect(open_sound)
	_row("소리", "전체·효과음·배경음·음악 크기와 음소거예요.", sound_button)
	_choice("hud", "화면 정보", "탐사 중에 보이는 글자와 그림의 양이에요.", HUD_MODES, GameState.hud_mode, func(id): GameState.set_hud_mode(id))
	level_buttons = _choice("level", "학습 수준", "설명과 퀴즈가 이 수준에 맞춰 나와요.", LEVELS, GameState.edu_level, select_level).buttons
	if on_title:
		intro_button = UIKit.button("인트로 다시 보기", "film", UIStyle.VIOLET, false, 18)
		intro_button.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/intro.tscn"))
		_row("이야기", "처음에 나온 장면을 다시 볼 수 있어요.", intro_button)

## One setting: its name and one plain sentence, and what it can be. Side by side on a wide screen.
func _row(title: String, hint: String, what: Control) -> void:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyle.panel(0.9))
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := BoxContainer.new()
	box.vertical = _narrow
	box.add_theme_constant_override("separation", 10 if _narrow else 32)
	card.add_child(box)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 2)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	words.add_child(UIStyle.label(title, 22, UIStyle.TEXT, "heavy"))
	words.add_child(UIStyle.para(hint, 17, UIStyle.MUTED.lightened(0.15)))
	box.add_child(words)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(what)
	_rows.add_child(card)

func _choice(id: String, title: String, hint: String, options: Array, now: String, set_it: Callable) -> UIKit.Segmented:
	var seg := UIKit.Segmented.new(options, now)
	seg.picked.connect(set_it)
	choices[id] = seg
	_row(title, hint, seg)
	return seg

func select_level(id: String) -> void:
	GameState.set_edu_level(id)

func open_sound() -> void:
	if is_instance_valid(_sound):
		return
	_sound = SoundPanel.new()
	_sound.closed.connect(func(): UIGlyph.on_button(sound_button, "mute" if GameState.audio["muted"] else "sound", UIStyle.fs(18) * 1.15))
	add_child(_sound)

func close() -> void:
	if _closing:
		return
	_closing = true
	Audio.play("ui_close", -14.0)
	closed.emit()
	queue_free()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		close()
	elif event.is_action_pressed("ui_down") or event.is_action_pressed("ui_up"):   # the first arrow brings the focus in
		(choices["quality"].buttons[choices["quality"].value] as Button).grab_focus()
	get_viewport().set_input_as_handled()   # modal: what is underneath does not react
