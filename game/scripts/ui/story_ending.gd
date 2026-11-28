class_name StoryEnding
extends CanvasLayer
## A role's ending (spec v4 §9): two stills that slowly drift and cross-fade, the protagonist's
## portrait, the ending's title and its paragraphs one by one (Enter · Space · click · tap),
## then the credits with "탐사 계속하기" (Enter) and "타이틀로". closed(to_title).

const Common = preload("res://data/story/common.gd")
const FALLBACK_STILLS := ["res://assets/intro/shot6_bg.png", "res://assets/intro/shot2_bg.png"]

signal closed(to_title: bool)

var role := ""
var branch: Dictionary = {}
var stills: Array = []          # two TextureRects
var portrait: StoryPortrait
var credits_shown := false
var para := 0
var _text: Label
var _hint: Label
var _story_box: Control
var _credits: Control
var _continue_btn: Button
var _title_btn: Button
var _t := 0.0
var _swap_t := -1.0

func _init() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS

func setup(r: String, b: Dictionary) -> void:
	role = r
	branch = b.duplicate()
	branch["text"] = StoryBook.branch_text(b)   # paragraphs gated on what the player did
	_build()
	_show_para()
	Audio.play("core_get", -8.0)

func _still_tex(i: int) -> Texture2D:
	var paths: Array = branch.get("stills", [])
	var p := String(paths[i]) if i < paths.size() else ""
	if p == "" or not ResourceLoader.exists(p):
		p = FALLBACK_STILLS[i % FALLBACK_STILLS.size()]
	return load(p) if ResourceLoader.exists(p) else null

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UIStyle.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.gui_input.connect(_on_click)
	add_child(bg)
	for i in 2:
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.texture = _still_tex(i)
		tr.modulate.a = 1.0 if i == 0 else 0.0
		add_child(tr)
		stills.append(tr)
	var shade := TextureRect.new()   # bottom darkening so the text reads over the stills
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color(UIStyle.BG, 0.0), Color(UIStyle.BG, 0.55), Color(UIStyle.BG, 0.95)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 32)
	add_child(margin)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_END
	v.add_theme_constant_override("separation", 14)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(v)
	_story_box = v
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 18)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)
	var hero := StoryBook.hero(role)
	portrait = StoryPortrait.new()
	portrait.custom_minimum_size = Vector2(150, 150)
	portrait.setup(StoryBook.speaker(role, "me"))
	head.add_child(portrait)
	var hv := VBoxContainer.new()
	hv.alignment = BoxContainer.ALIGNMENT_CENTER
	hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hv)
	hv.add_child(UIStyle.kicker("ENDING · %s" % hero.get("title", ""), UIStyle.HIGHLIGHT))
	var t := UIStyle.label(String(StoryBook.ending(role).get("title", "")), 40, Color.WHITE, "heavy")
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	t.add_theme_constant_override("shadow_offset_y", 3)
	hv.add_child(t)
	hv.add_child(UIStyle.label("%s · %s" % [hero.get("name", ""), branch.get("title", "")], 22, UIStyle.HIGHLIGHT, "heavy"))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIStyle.panel(0.82, Color(String(hero.get("color", "#fbbf24")))))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(panel)
	var pv := VBoxContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(pv)
	_text = UIStyle.para("", 20, UIStyle.TEXT)
	_text.custom_minimum_size = Vector2(0, 88)
	pv.add_child(_text)
	_hint = UIStyle.label("탭하여 계속 ▶" if DisplayServer.is_touchscreen_available() else "Enter ▶", 16, UIStyle.HIGHLIGHT, "label")
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	pv.add_child(_hint)
	_build_credits()

func _build_credits() -> void:
	var c := CenterContainer.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.visible = false
	add_child(c)
	_credits = c
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UIStyle.panel(0.94, UIStyle.VIOLET))
	c.add_child(pc)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.custom_minimum_size = Vector2(560, 0)
	pc.add_child(v)
	v.add_child(UIStyle.kicker("CREDITS · 제작진", UIStyle.VIOLET))
	var hero := StoryBook.hero(role)
	var rows: Array = [["주인공", "%s (%s, %d세)" % [hero.get("name", ""), hero.get("title", ""), int(hero.get("age", 0))]],
		["결말", "%s — %s" % [StoryBook.ending(role).get("title", ""), branch.get("title", "")]]]
	rows.append_array(Common.CREDITS)
	for r in rows:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		row.add_child(UIStyle.label(String(r[0]), 16, UIStyle.MUTED, "body"))
		var l := UIStyle.para(String(r[1]), 20, UIStyle.TEXT)
		row.add_child(l)
		v.add_child(row)
	v.add_child(UIStyle.para("도감 %d종 · 회수한 코어 %d · 방문 행성 %d" % [GameState.discovered.size(), GameState.cores.size(), GameState.visited.size()], 17, UIStyle.PRIMARY))
	var btns := HFlowContainer.new()
	btns.add_theme_constant_override("h_separation", 12)
	btns.add_theme_constant_override("v_separation", 10)
	v.add_child(btns)
	_continue_btn = UIStyle.cta_button(Button.new(), UIStyle.ACCENT, 22)
	_continue_btn.text = "탐사 계속하기"
	_continue_btn.pressed.connect(func(): _close(false))
	btns.add_child(_continue_btn)
	_title_btn = UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 20)
	_title_btn.text = "타이틀로"
	_title_btn.custom_minimum_size = Vector2(0, 64)
	_title_btn.pressed.connect(func(): _close(true))
	btns.add_child(_title_btn)

func _show_para() -> void:
	var text: Array = branch.get("text", [])
	_text.text = StoryBook.fill(String(text[para]), role) if para < text.size() else ""
	UIStyle.slide_in(_text, 0.0, Vector2.ZERO, 0.5)
	if para >= 1 and _swap_t < 0.0:
		_swap_t = 0.0   # the second still fades in with the second paragraph

## Next paragraph, then the credits; after the credits Enter keeps exploring.
func advance() -> void:
	if credits_shown:
		_close(false)
		return
	para += 1
	if para < branch.get("text", []).size():
		_show_para()
		return
	credits_shown = true
	_story_box.visible = false
	_credits.visible = true
	UIStyle.slide_in(_credits, 0.0, Vector2(0, 24), 0.4)

func handle_key(k: int) -> bool:
	if k in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
		advance()
		return true
	return false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and handle_key(event.physical_keycode):
		get_viewport().set_input_as_handled()

func _on_click(event: InputEvent) -> void:
	if credits_shown:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:   # taps arrive as clicks
		advance()

func _close(to_title: bool) -> void:
	closed.emit(to_title)

func _process(dt: float) -> void:
	_t += dt
	for i in stills.size():   # slow drift (Ken Burns), each still its own way
		var tr: TextureRect = stills[i]
		tr.pivot_offset = tr.size * 0.5
		tr.scale = Vector2.ONE * (1.06 + 0.04 * sin(_t * 0.07 + i * 1.7))
	if _swap_t >= 0.0:
		_swap_t += dt
		stills[1].modulate.a = clampf(_swap_t / 2.5, 0.0, 1.0)
