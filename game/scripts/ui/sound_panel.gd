class_name SoundPanel
extends Control
## Sound settings (spec v3.2 §3.3): master / effects / ambience / music sliders and mute, in the
## angled-plate UI style. A change applies at once (GameState.set_audio -> Audio.apply_settings);
## the settings are saved when the panel closes. Opened from the title screen and the terminal.
## Modal: keys go to the panel while it is open (Esc / T closes it).

signal closed

const ROWS := [["master", "전체"], ["sfx", "효과음"], ["ambience", "배경음"], ["music", "음악"]]

var sliders := {}
var mute_button: Button
var _values := {}
var _card: PanelContainer
var _closing := false

func _ready() -> void:
	Controls.ensure_actions()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)   # already in the tree: fill it now
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e): if e is InputEventMouseButton and e.pressed: close())   # a click outside closes
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_card = PanelContainer.new()
	_card.add_theme_stylebox_override("panel", UIStyle.panel(0.97, UIStyle.PRIMARY))
	_card.custom_minimum_size = Vector2(minf(560.0, get_viewport().get_visible_rect().size.x - 32.0), 0)
	center.add_child(_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	_card.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	head.add_child(UIStyle.plate("SOUND", UIStyle.PRIMARY, 22, "display"))
	head.add_child(UIStyle.label("소리 설정", 26, UIStyle.TEXT, "heavy"))
	v.add_child(head)
	for row in ROWS:
		v.add_child(_row(row[0], row[1]))
	mute_button = UIStyle.style_button(Button.new(), UIStyle.VIOLET, 20)
	mute_button.toggle_mode = true
	mute_button.button_pressed = GameState.audio["muted"] == true
	mute_button.custom_minimum_size = Vector2(0, 56)
	mute_button.toggled.connect(func(on): GameState.set_audio("muted", on); _refresh())
	v.add_child(mute_button)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	var hint := UIStyle.label("←→ 조절 · ↑↓ 고르기 · Esc 닫기", 16, UIStyle.MUTED)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.modulate.a = 0.0 if InputMode.is_mobile_device() else 1.0   # v4.4: no keys on a phone (keeps the close key right)
	foot.add_child(hint)
	var close_btn := UIStyle.style_button(Button.new(), UIStyle.ACCENT, 20)
	close_btn.text = "닫기"
	close_btn.custom_minimum_size = Vector2(120, 52)
	close_btn.pressed.connect(close)
	foot.add_child(close_btn)
	v.add_child(foot)
	UIStyle.fit_tree(_card)   # v4.4: finger-sized on a phone
	_refresh()
	Audio.play("ui_open", -14.0)
	UIStyle.slide_in(_card, 0.0, Vector2(0, 24), 0.28)
	UIKit.hold_focus(self)
	(sliders["master"] as HSlider).call_deferred("grab_focus")

func _row(key: String, title: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var name_l := UIStyle.label(title, 20, UIStyle.TEXT, "heavy")
	name_l.custom_minimum_size = Vector2(84, 0)
	h.add_child(name_l)
	var s := HSlider.new()
	s.min_value = 0.0
	s.max_value = 1.0
	s.step = 0.05
	s.value = float(GameState.audio[key])
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size = Vector2(150, UIStyle.finger)   # v4.4: a finger-high slider on a phone
	s.add_theme_stylebox_override("slider", UIStyle.slant(Color(1, 1, 1, 0.08), Color(UIStyle.PRIMARY, 0.4), 1, 0.0, 5.0))
	var fill := UIStyle.slant(UIStyle.PRIMARY, UIStyle.PRIMARY.lightened(0.3), 0, 0.0, 5.0)
	fill.shadow_color = Color(UIStyle.PRIMARY, 0.4)
	fill.shadow_size = 6
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	s.add_theme_icon_override("grabber", _grabber(UIStyle.PRIMARY))
	s.add_theme_icon_override("grabber_highlight", _grabber(Color.WHITE))
	s.add_theme_stylebox_override("focus", UIStyle.slant(Color(0, 0, 0, 0), UIStyle.TEXT, 2, 0.0, 0.0))
	s.value_changed.connect(func(x): _set_level(key, x))
	h.add_child(s)
	sliders[key] = s
	var val := UIStyle.label("", 18, UIStyle.PRIMARY, "display")
	val.custom_minimum_size = Vector2(64, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(val)
	_values[key] = val
	return h

## Diamond handle (the slider grabber) in the angled UI style.
static func _grabber(col: Color) -> ImageTexture:
	var n := 26
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := (n - 1) * 0.5
	for y in n:
		for x in n:
			var d := absf(x - c) + absf(y - c)
			if d <= c:
				img.set_pixel(x, y, UIStyle.BG if d < c - 3.0 else col)
			if d <= c - 6.0:
				img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _set_level(key: String, x: float) -> void:
	GameState.set_audio(key, x)
	if key == "master" or key == "sfx":
		Audio.ui_hover()   # a tick at the new level
	_refresh()

func _refresh() -> void:
	for k in _values:
		(_values[k] as Label).text = "%d%%" % int(round(float(GameState.audio[k]) * 100.0))
	var on: bool = GameState.audio["muted"] == true
	mute_button.text = "음소거 · 켜짐" if on else "음소거 · 꺼짐"
	mute_button.set_pressed_no_signal(on)

## Saves the settings with the game and closes the panel.
func close() -> void:
	if _closing:
		return
	_closing = true
	GameState.save_to(GameState.slot_path(GameState.mode))   # (its time stays: on the title nothing was played)
	Audio.play("ui_close", -14.0)
	UIKit.hold_focus(self, false)
	closed.emit()
	queue_free()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause") or event.is_action_pressed("terminal"):
		close()
	get_viewport().set_input_as_handled()   # modal: the title / terminal do not react underneath
