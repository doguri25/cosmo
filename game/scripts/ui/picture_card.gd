extends Control
## v4.5 §3: the picture card — a concept card with its illustration, the labels over it in the words
## of the chosen level, the text, "생각해 보기", the card's words from the glossary and its quizzes.
## Opened from the HUD banner's "자세히", the terminal academy and the picture gallery ("그림 도감").
## Wide screens: the picture on the left, the words beside it. Tall screens: the picture on top. The
## buttons (quiz numbers, answers, close) never scroll away; only the words scroll.
## A card without a picture (or before its file is in) is a plain text card.
## The caller owns the menu shield: in a world, open it through world.open_picture_card(concept_id)
## (open_in_world below), which holds the shield while the card is up.

signal closed

const Education = preload("res://data/education.gd")
const Illustrations = preload("res://data/illustrations.gd")
const PictureView = preload("res://scripts/ui/picture_view.gd")
const FieldCards = preload("res://scripts/ui/field_cards.gd")

const LAYER := 25   # above the HUD (10), the map (19), the terminal (20) and help (21); under a dialogue (30)

var concept_id := ""
var level := "elementary"
var view: Control = null            # the picture with its labels; null: the card has no picture
var text_label: Label
var think_label: Label
var quiz_buttons: Array = []        # one per quiz of the card at its level
var quiz_id := ""                   # the question on screen ("": the card itself)
var answered := -1                  # the choice made for quiz_id (-1: not yet)
var _quizzes: Array = []
var _panel: PanelContainer
var _kicker: Label
var _title: Label
var _close_b: Button
var _body: BoxContainer
var _info: ScrollContainer
var _quiz_row: HFlowContainer
var _quiz_box: VBoxContainer
var _q_label: Label
var _result: Label
var _why: Label
var _answers: GridContainer
var _back: Button
var _texts: Array = []              # [Label, design px, CSS px]: sized for the screen in _apply_layout
var _closing := false

## A picture card over `host` (a CanvasLayer or a Control), filling the screen. Counts in the gallery.
static func open(host: Node, concept: String, lvl: String) -> Control:
	var card: Control = load("res://scripts/ui/picture_card.gd").new()
	card.concept_id = concept
	card.level = lvl if Education.LEVELS.has(lvl) else "elementary"
	host.add_child(card)
	if not Education.concept(concept).is_empty():
		GameState.cards_seen[concept] = true
	return card

## world.open_picture_card(concept_id): the card on its own layer over the world. It holds the menu
## shield (world.ui_open) unless a menu underneath (the terminal) already does, and lets go of it on
## closing; death closes it (the blows held behind it are dropped, as on any death). A world freed
## with the card open takes the card along and its _exit_tree lets go of the shield.
static func open_in_world(world: Node, concept: String) -> Control:
	var old = world.get("picture_card")
	if is_instance_valid(old) and old is Control and old.is_inside_tree():
		old.close()
	var layer := CanvasLayer.new()
	layer.name = "PictureCardLayer"
	layer.layer = LAYER
	world.add_child(layer)
	var held: bool = world.get("ui_open") != true
	world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var card := open(layer, concept, GameState.edu_level)
	var on_died := func(_cause: String) -> void:
		if is_instance_valid(card):
			GameState.drop_held_blows()
			card.close()
	GameState.died.connect(on_died)
	card.tree_exited.connect(func() -> void:
		if GameState.died.is_connected(on_died):
			GameState.died.disconnect(on_died))
	card.closed.connect(func() -> void:
		if held and is_instance_valid(world):
			world.ui_open = false
		if is_instance_valid(layer):
			layer.queue_free())
	return card

# ------------------------------------------------------------------ building
func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var c := Education.concept(concept_id)
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.84)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIStyle.panel(0.97, UIStyle.GREEN))
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_panel.add_child(v)
	# head: kicker and title, close
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 0)
	_kicker = _text(UIStyle.kicker("그림 카드 · " + String(Education.LEVEL_NAMES.get(level, "")), UIStyle.GREEN), 16, 11.0)
	tv.add_child(_kicker)
	_title = _text(UIStyle.label(String(c.get("title", concept_id)), 26, UIStyle.TEXT, "heavy"), 26, 17.0)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.clip_text = true
	tv.add_child(_title)
	head.add_child(tv)
	_close_b = UIStyle.style_button(Button.new(), UIStyle.ACCENT, 18)
	_close_b.text = "닫기" if _touch() else "닫기 Esc"
	_close_b.focus_mode = Control.FOCUS_NONE
	_close_b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_b.pressed.connect(close)
	head.add_child(_close_b)
	v.add_child(head)
	# body: the picture and the words
	_body = BoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 14)
	v.add_child(_body)
	var pic := Illustrations.for_concept(concept_id)
	if pic != "" and Illustrations.has_picture(pic):
		view = PictureView.new()
		view.setup(pic, level)
		view.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_body.add_child(view)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 10)
	_body.add_child(side)
	_build_info(c, side)
	_build_quiz_row(side)
	_build_quiz_box(side)
	_apply_layout()
	get_viewport().size_changed.connect(_apply_layout)
	UIStyle.slide_in(_panel, 0.0, Vector2.ZERO, 0.22)   # a fade: the panel's place is set by _apply_layout

func _build_info(c: Dictionary, side: VBoxContainer) -> void:
	_info = ScrollContainer.new()
	_info.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_info.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	UIStyle.touch_scroll(_info)
	side.add_child(_info)
	var iv := VBoxContainer.new()
	iv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	iv.add_theme_constant_override("separation", 12)
	_info.add_child(iv)
	var words: Dictionary = c.get("text", {})
	text_label = _text(UIStyle.para(String(words.get(level, words.get("middle", ""))), 20), 20, 14.0)
	iv.add_child(text_label)
	if String(c.get("think", "")) != "":
		var box := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(UIStyle.HIGHLIGHT, 0.1)
		sb.border_color = Color(UIStyle.HIGHLIGHT, 0.7)
		sb.border_width_left = 4
		sb.set_corner_radius_all(10)
		sb.content_margin_left = 14
		sb.content_margin_right = 12
		sb.content_margin_top = 8
		sb.content_margin_bottom = 10
		box.add_theme_stylebox_override("panel", sb)
		var bv := VBoxContainer.new()
		bv.add_theme_constant_override("separation", 2)
		box.add_child(bv)
		bv.add_child(_text(UIStyle.label("생각해 보기", 17, UIStyle.HIGHLIGHT, "heavy"), 17, 12.0))
		think_label = _text(UIStyle.para(String(c["think"]), 19), 19, 13.5)
		bv.add_child(think_label)
		iv.add_child(box)
	else:
		think_label = UIStyle.para("", 19)
	for t in c.get("terms", []):
		for e in Education.GLOSSARY:
			if e["term"] == t:
				iv.add_child(_text(UIStyle.para("%s — %s" % [e["term"], e["desc"]], 17, UIStyle.MUTED), 17, 12.0))
				break

func _build_quiz_row(side: VBoxContainer) -> void:
	_quiz_row = HFlowContainer.new()
	_quiz_row.add_theme_constant_override("h_separation", 8)
	_quiz_row.add_theme_constant_override("v_separation", 8)
	side.add_child(_quiz_row)
	_quizzes = Education.quiz(level).filter(func(q): return q["concept"] == concept_id)
	if _quizzes.is_empty():
		_quiz_row.visible = false
		return
	var k := _text(UIStyle.label("퀴즈", 17, UIStyle.HIGHLIGHT, "heavy"), 17, 12.0)
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_quiz_row.add_child(k)
	for i in _quizzes.size():
		var b := UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT, 17)
		b.focus_mode = Control.FOCUS_NONE
		var qid: String = _quizzes[i]["id"]
		b.pressed.connect(func(): show_quiz(qid))
		_quiz_row.add_child(b)
		quiz_buttons.append(b)
	_mark_quiz_buttons()

func _mark_quiz_buttons() -> void:
	for i in quiz_buttons.size():
		var done: bool = GameState.quiz_done.has(_quizzes[i]["id"])
		quiz_buttons[i].text = "%d번%s" % [i + 1, " · 맞힘" if done else ""]
		quiz_buttons[i].add_theme_color_override("font_color", UIStyle.GREEN if done else UIStyle.TEXT)

func _build_quiz_box(side: VBoxContainer) -> void:
	_quiz_box = VBoxContainer.new()
	_quiz_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_quiz_box.add_theme_constant_override("separation", 10)
	_quiz_box.visible = false
	side.add_child(_quiz_box)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	UIStyle.touch_scroll(sc)
	_quiz_box.add_child(sc)
	var qv := VBoxContainer.new()
	qv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	qv.add_theme_constant_override("separation", 6)
	sc.add_child(qv)
	_q_label = _text(UIStyle.para("", 21), 21, 14.0)
	_q_label.add_theme_font_override("font", UIStyle.font("heavy"))
	qv.add_child(_q_label)
	_result = _text(UIStyle.label("", 19, UIStyle.GREEN, "heavy"), 19, 13.0)
	qv.add_child(_result)
	_why = _text(UIStyle.para("", 18), 18, 13.0)
	qv.add_child(_why)
	_answers = GridContainer.new()
	_answers.columns = 2
	_answers.add_theme_constant_override("h_separation", 8)
	_answers.add_theme_constant_override("v_separation", 8)
	_quiz_box.add_child(_answers)
	_back = UIStyle.style_button(Button.new(), UIStyle.GREEN, 17)
	_back.text = "카드로 돌아가기"
	_back.focus_mode = Control.FOCUS_NONE
	_back.size_flags_horizontal = Control.SIZE_SHRINK_END
	_back.pressed.connect(back_to_card)
	_quiz_box.add_child(_back)

## A label sized for the screen: `design` px on a computer, at least `css` CSS px on a phone.
func _text(l: Label, design: int, css: float) -> Label:
	_texts.append([l, design, css])
	return l

func _px(design: float, css: float) -> int:
	if UIStyle.finger <= UIStyle.TOUCH:
		return int(design)
	return int(maxf(design, ceilf(css / maxf(UIStyle.css_per_px(get_viewport()), 0.01))))

static func _touch() -> bool:
	return UIStyle.finger > UIStyle.TOUCH or DisplayServer.is_touchscreen_available()

## Wide (landscape): the picture left, as big as the height allows up to 62 % of the width. Tall: the
## picture across the top. A computer screen gets a centred card of at most 1240×700.
func _apply_layout() -> void:
	if not is_inside_tree():
		return
	var sz := get_viewport_rect().size
	var phone := UIStyle.finger > UIStyle.TOUCH
	var wide := sz.x >= sz.y
	var m := 8.0 if phone else 24.0
	var pw := sz.x - 2.0 * m
	var ph := sz.y - 2.0 * m
	if not phone:
		pw = minf(pw, 1240.0)
		ph = minf(ph, 700.0)
	_panel.position = ((sz - Vector2(pw, ph)) * 0.5).floor()
	_panel.size = Vector2(pw, ph)
	for t in _texts:
		(t[0] as Label).add_theme_font_size_override("font_size", _px(t[1], t[2]))
	var bfs := _px(18, 13.0)
	for b in quiz_buttons + [_close_b, _back]:
		(b as Button).add_theme_font_size_override("font_size", bfs)
	_body.vertical = not wide
	var sb := _panel.get_theme_stylebox("panel")
	var inner := Vector2(pw, ph) - Vector2(sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT), sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM))
	var head_h := maxf(UIStyle.finger, _kicker.get_combined_minimum_size().y + _title.get_combined_minimum_size().y)
	var body_h := inner.y - head_h - 14.0
	_answers.columns = 2
	if view != null:
		var share := 0.5 if quiz_id != "" else 0.62   # a question: the answers get more room
		var w := minf(inner.x * share, body_h * 1.6) if wide else minf(inner.x, body_h * 0.55 * 1.6)
		view.custom_minimum_size = Vector2(floorf(w), floorf(w / 1.6))
		view.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if wide else Control.SIZE_SHRINK_CENTER
	UIStyle.fit_tree(self)

# ------------------------------------------------------------------ the quiz inside the card
## Shows one of the card's questions beside the picture; a picture question hides its label ("?").
func show_quiz(qid: String) -> void:
	var q := Education.question(qid)
	if q.is_empty():
		return
	quiz_id = qid
	answered = -1
	_info.visible = false
	_quiz_row.visible = false
	_quiz_box.visible = true
	_q_label.text = q["q"]
	_result.text = ""
	_result.visible = false
	_why.text = ""
	_why.visible = false
	for ch in _answers.get_children():
		_answers.remove_child(ch)
		ch.queue_free()
	for i in q["choices"].size():
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 18)
		b.text = "%d. %s" % [i + 1, q["choices"][i]]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.set_meta("choice", i)
		b.add_theme_font_size_override("font_size", _px(18, 13.0))
		var idx: int = i
		b.pressed.connect(func(): answer(idx))
		_answers.add_child(b)
	if view != null:
		view.hide_label(String(q.get("hide", "")) if q.get("picture", "") == view.pic_id else "")
	_apply_layout()

## Grades the answer (GameState.answer_quiz: the first right answer pays), shows why, and shows the
## hidden label again.
func answer(choice: int) -> void:
	if quiz_id == "" or answered >= 0:
		return
	var q := Education.question(quiz_id)
	var ok := Education.grade(quiz_id, choice)
	var reward := GameState.answer_quiz(quiz_id, ok)
	answered = choice
	Audio.play("scan_done" if ok else "ui_error", -8.0)
	if view != null:
		view.hide_label("")
	_result.visible = true
	_result.text = ("정답! +%d SP" % reward if reward > 0 else "정답!") if ok else "아쉬워요. 정답은 %d번이에요." % (int(q["answer"]) + 1)
	_result.add_theme_color_override("font_color", UIStyle.GREEN if ok else UIStyle.ACCENT)
	_why.visible = true
	_why.text = String(q.get("why", ""))
	for b in _answers.get_children():
		var i: int = b.get_meta("choice")
		b.disabled = true
		if i == int(q["answer"]):
			b.add_theme_stylebox_override("disabled", UIStyle.slant(Color(UIStyle.GREEN, 0.3), UIStyle.GREEN))
			b.add_theme_color_override("font_disabled_color", UIStyle.TEXT)
		elif i == choice:
			b.add_theme_stylebox_override("disabled", UIStyle.slant(Color(UIStyle.ACCENT, 0.2), UIStyle.ACCENT))
	_mark_quiz_buttons()

## From a question back to the card's words and quiz numbers.
func back_to_card() -> void:
	quiz_id = ""
	answered = -1
	_quiz_box.visible = false
	_info.visible = true
	_quiz_row.visible = not _quizzes.is_empty()
	if view != null:
		view.hide_label("")
	_apply_layout()

func close() -> void:
	if _closing:
		return
	_closing = true
	Audio.play("ui_close", -14.0)
	FieldCards.card_closed()   # the next field card waits its 90 s from now
	closed.emit()
	queue_free()

## The card takes the keys while it is up: Esc (or T) goes back from a question, then closes; 1–4
## answer; Enter goes back after an answer. Nothing under it (the world, the terminal) gets a key.
func _unhandled_input(event: InputEvent) -> void:
	if _closing or not is_visible_in_tree():
		return
	if not (event is InputEventKey or event is InputEventJoypadButton):
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause") or event.is_action_pressed("terminal"):
		if quiz_id != "":
			back_to_card()
		else:
			close()
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode
		if quiz_id != "" and answered < 0 and k >= KEY_1 and k <= KEY_4:
			answer(k - KEY_1)
		elif quiz_id != "" and answered >= 0 and (k == KEY_ENTER or k == KEY_KP_ENTER):
			back_to_card()
	get_viewport().set_input_as_handled()
