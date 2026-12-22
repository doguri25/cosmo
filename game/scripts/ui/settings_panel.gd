class_name SettingsPanel
extends Control
## v4.8 U2: every setting on one screen, opened from the title, the terminal and the in-game menu.
## A choice applies at once and is kept in settings.json at once (GameState), so there is nothing to
## confirm. Modal: keys and fingers stay here while it is open; Esc or `닫기` leaves.

signal closed
signal hud_mode_picked(id: String)

const LEVELS := [["elementary", "초등"], ["middle", "중등"], ["high", "고등"]]
const HUD_MODES := [["full", "기본"], ["minimal", "최소"], ["hidden", "숨김"]]
const QUALITY := [["auto", "자동"], ["high", "높음"], ["low", "낮음"]]
const TEXT_SIZE := [["normal", "보통"], ["large", "크게"]]
const TURN := [["off", "보통"], ["on", "뒤집기"]]
## How fast the view turns, as factors of the speed the game was made with.
const SPEEDS := [["0.5", "아주 느림"], ["0.75", "느림"], ["1.0", "보통"], ["1.4", "빠름"], ["2.0", "아주 빠름"]]

var choices := {}                  # setting -> UIKit.Segmented
var level_buttons := {}
var sound_button: Button
var intro_button: Button
var close_button: Button
var reset_button: Button           # "그래픽 자동 조절 초기화": only while the automatic step has lowered it
var report_button: Button          # "보기": the device's numbers (DeviceReport), then in its place ...
var report_label: Label            # ... the numbers
var on_title := true               # opened from the title (the intro can be watched again from there)
var with_mouse := not InputMode.is_mobile_device()   # a phone has no mouse to set
var with_touch := InputMode.is_mobile_device() or DisplayServer.is_touchscreen_available()
var _rows: VBoxContainer
var _scroll: ScrollContainer
var _sound: SoundPanel
var _closing := false
var _narrow := false
var _reported := false             # the numbers are shown (kept when the panel is built again)

func _ready() -> void:
	name = "SettingsPanel"
	Controls.ensure_actions()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	UIKit.hold_focus(self)
	_build()
	get_viewport().size_changed.connect(_build)
	GameState.text_size_changed.connect(_build)
	Audio.play("ui_open", -14.0)

func _build() -> void:
	if not is_inside_tree():
		return
	var at := _scroll.scroll_vertical if is_instance_valid(_scroll) else 0
	var f := get_viewport().gui_get_focus_owner()
	var here: bool = f != null and is_ancestor_of(f) and not (is_instance_valid(_sound) and _sound.is_ancestor_of(f))
	var which = _buttons().find_key(f) if here else null   # the button with the focus, to find it again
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
		UIKit.hold_focus(_sound)
	if here:   # the same button of the new panel; the first setting when it is gone
		var b: Button = _buttons().get(which)
		if b == null:
			focus_first()
		else:
			b.grab_focus()
		if not get_tree().process_frame.is_connected(_show_focus):
			get_tree().process_frame.connect(_show_focus, CONNECT_ONE_SHOT)   # (once the new rows have their places)

func _show_focus() -> void:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and _rows.is_ancestor_of(f):
		_scroll.ensure_control_visible(f)

## The buttons by what they are, the same before and after the panel is built again.
func _buttons() -> Dictionary:
	var out := {"close": close_button, "sound": sound_button, "intro": intro_button, "reset": reset_button, "report": report_button}
	for id in choices:
		for o in choices[id].buttons:
			out[id + ":" + o] = choices[id].buttons[o]
	return out

func focus_first() -> void:
	(choices["quality"].buttons[choices["quality"].value] as Button).grab_focus()

func _fill() -> void:
	_choice("quality", "그래픽", "자동은 기기에 맞춰 골라요. 느리면 낮음으로 바꿔 보세요." if on_title
			else "바꾼 그래픽은 다음에 착륙할 때부터 보여요.", QUALITY, GameState.quality_mode, func(id): GameState.set_quality_mode(id); _check_reset.call_deferred())
	reset_button = null
	if GameState.perf_step > 0:
		reset_button = UIKit.button("그래픽 자동 조절 초기화", "gear", UIStyle.VIOLET, false, 18)
		reset_button.pressed.connect(func(): GameState.reset_perf_step(); _build.call_deferred())
		_row("자동 조절", "게임이 느려서 그래픽을 낮췄어요. 처음 상태로 되돌릴 수 있어요.", reset_button)
	if with_touch:
		_choice("look_touch", "손가락으로 둘러보기", "화면을 밀 때 시점이 도는 빠르기예요.", SPEEDS, _speed_id(GameState.look_touch),
			func(id): GameState.set_look("look_touch", float(id)))
	if with_mouse:
		_choice("look_mouse", "마우스로 둘러보기", "마우스를 움직일 때 시점이 도는 빠르기예요.", SPEEDS, _speed_id(GameState.look_mouse),
			func(id): GameState.set_look("look_mouse", float(id)))
	_choice("invert", "위아래 뒤집기", "뒤집으면 위로 밀 때 아래를 봐요.", TURN, "on" if GameState.look_invert else "off",
		func(id): GameState.set_look("look_invert", id == "on"))
	_choice("text", "글자 크기", "글자가 작게 느껴지면 크게로 바꾸세요.", TEXT_SIZE, GameState.text_size, func(id): GameState.set_text_size.call_deferred(id))
	sound_button = UIKit.button("소리 조절", "mute" if GameState.audio["muted"] else "sound", UIStyle.PRIMARY, false, 18)
	sound_button.pressed.connect(open_sound)
	_row("소리", "전체·효과음·배경음·음악 크기를 바꿔요.", sound_button)
	_choice("hud", "화면 정보", "탐사할 때 화면에 보이는 정보의 양이에요.", HUD_MODES, GameState.hud_mode, _set_hud)
	level_buttons = _choice("level", "학습 수준", "설명과 퀴즈가 이 수준에 맞춰 나와요.", LEVELS, GameState.edu_level, select_level).buttons
	intro_button = null
	if on_title:
		intro_button = UIKit.button("인트로 다시 보기", "film", UIStyle.VIOLET, false, 18)
		intro_button.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/intro.tscn"))
		_row("이야기", "처음에 나온 장면을 다시 볼 수 있어요.", intro_button)
	var report := VBoxContainer.new()
	report_button = UIKit.button("숫자 보기", "help", UIStyle.PRIMARY, false, 18)
	report_label = UIStyle.para(DeviceReport.now() if _reported else "", 16, UIStyle.TEXT)
	report_label.visible = _reported
	report_button.pressed.connect(_report)
	report.add_child(report_button)
	report.add_child(report_label)
	_row("기기 상태", "게임이 느리거나 화면이 이상할 때, 누르고 화면을 찍어서 보여 주세요.", report)

func _report() -> void:
	_reported = true
	report_label.text = DeviceReport.now()
	report_label.visible = true
	_scroll.ensure_control_visible.call_deferred(report_label)

## 높음 picked by hand gives back what the automatic step took: nothing is left to undo, its row goes.
func _check_reset() -> void:
	if (reset_button != null) != (GameState.perf_step > 0):
		_build()

## The step nearest to a kept factor (a settings file may hold any number).
static func _speed_id(v: float) -> String:
	var best := "1.0"
	for s in SPEEDS:
		if absf(float(s[0]) - v) < absf(float(best) - v):
			best = s[0]
	return best

## The HUD on screen takes the mode at once (it reads the setting only when it is made).
func _set_hud(id: String) -> void:
	GameState.set_hud_mode(id)
	hud_mode_picked.emit(id)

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
	GameState.choose_edu_level(id)

func open_sound() -> void:
	if is_instance_valid(_sound):
		return
	_sound = SoundPanel.new()
	_sound.closed.connect(func():
		UIGlyph.on_button(sound_button, "mute" if GameState.audio["muted"] else "sound", UIStyle.fs(18) * 1.15)
		sound_button.grab_focus())
	add_child(_sound)

func close() -> void:
	if _closing:
		return
	_closing = true
	Audio.play("ui_close", -14.0)
	UIKit.hold_focus(self, false)
	closed.emit()
	queue_free()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		close()
	elif event.is_action_pressed("ui_down") or event.is_action_pressed("ui_up"):   # the first arrow brings the focus in
		focus_first()
	get_viewport().set_input_as_handled()   # modal: what is underneath does not react
