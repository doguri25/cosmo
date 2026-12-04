class_name DialoguePanel
extends CanvasLayer
## Story dialogue (spec v4 §9): portrait (or a coloured circle with initials), speaker name and
## title, typed text, then 2–3 choices. Enter · Space · click · tap: the first press finishes the
## typing, the next goes on; 1–3 or a click picks a choice. finished(choice) (-1 = no choice).
## The box sits at the bottom, below the HUD's side panels (status · mission · radar); the HUD
## tucks its bottom pieces away while it is open (HUD.dialogue_mode). The director pauses the
## world meanwhile, so this layer runs on its own (process always).

signal finished(choice: int)

const TYPE_CPS := 45.0        # characters per second
const MARGIN := 16.0
const GAP := 12.0             # space kept below the HUD panels

var hud: Node = null
var pages: Array = []
var choices: Array = []
var page := 0
var box: PanelContainer
var portrait: StoryPortrait
var name_label: Label
var title_label: Label
var text_label: Label
var hint: Label
var choice_row: GridContainer
var choice_buttons: Array = []
var _dim: ColorRect
var _typing := 0.0
var _closed := false
var _touch := false

func _init() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_touch = DisplayServer.is_touchscreen_available()
	_build()

func _build() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(UIStyle.BG, 0.28)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.gui_input.connect(_on_click)
	add_child(_dim)
	box = PanelContainer.new()
	box.name = "DialogueBox"
	box.gui_input.connect(_on_click)
	add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	portrait = StoryPortrait.new()
	portrait.custom_minimum_size = Vector2(128, 128)
	portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(portrait)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)
	name_label = UIStyle.plate("", UIStyle.PRIMARY, 20)
	head.add_child(name_label)
	title_label = UIStyle.label("", 16, UIStyle.MUTED)
	title_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_label.clip_text = true
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title_label)
	hint = UIStyle.label("탭하여 계속 ▶" if _touch else "Enter ▶", 16, UIStyle.HIGHLIGHT, "label")
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(hint)
	text_label = UIStyle.label("", 18, UIStyle.TEXT)
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(text_label)
	choice_row = GridContainer.new()
	choice_row.add_theme_constant_override("h_separation", 10)
	choice_row.add_theme_constant_override("v_separation", 8)
	choice_row.visible = false
	col.add_child(choice_row)

## Shows a run of lines (pages from StoryBook.pages) and, after the last, the choices.
func setup(p: Array, c: Array = [], h: Node = null) -> void:
	pages = p
	choices = c
	page = 0
	_closed = false
	if h != null and is_instance_valid(h):
		hud = h
		if hud.has_method("dialogue_mode"):
			hud.dialogue_mode(true)
	_show_page()
	_layout()

func _show_page() -> void:
	for b in choice_buttons:
		b.queue_free()
	choice_buttons.clear()
	choice_row.visible = false
	hint.visible = true
	if pages.is_empty():
		text_label.text = ""
		return
	var pg: Dictionary = pages[clampi(page, 0, pages.size() - 1)]
	var col := Color(String(pg.get("color", "#38e0f8")))
	name_label.text = String(pg.get("name", ""))
	name_label.add_theme_stylebox_override("normal", UIStyle.slant(col, col.lightened(0.2), 0, 18.0, 4.0))
	title_label.text = String(pg.get("title", ""))
	box.add_theme_stylebox_override("panel", UIStyle.panel(0.96, col))
	portrait.setup(pg)
	text_label.text = String(pg.get("text", ""))
	_typing = 0.0
	text_label.visible_characters = 0

func _typed() -> bool:
	return text_label.visible_characters < 0 or text_label.visible_characters >= text_label.get_total_character_count()

func _finish_typing() -> void:
	text_label.visible_characters = -1
	if page >= pages.size() - 1 and not choices.is_empty():
		_show_choices()

func waiting_choice() -> bool:
	return choice_row.visible and not choice_buttons.is_empty()

func _show_choices() -> void:
	if choice_row.visible:
		return
	hint.visible = false
	choice_row.visible = true
	for i in choices.size():
		var b := UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT, 17)
		b.text = String(choices[i]["text"]) if _touch else "%d  %s" % [i + 1, choices[i]["text"]]
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(52.0, UIStyle.finger))   # v4.4: finger-sized on a phone
		var idx := i
		b.pressed.connect(func(): choose(idx))
		choice_row.add_child(b)
		choice_buttons.append(b)
	_layout()

## Enter / Space / click: finish the typing, else the next line, else the choices.
func advance() -> void:
	if _closed or waiting_choice():
		return
	if not _typed():
		_finish_typing()
		return
	if page < pages.size() - 1:
		page += 1
		_show_page()
		_layout()
		return
	if choices.is_empty():
		finished.emit(-1)
	else:
		_show_choices()

func choose(i: int) -> void:
	if _closed or not waiting_choice() or i < 0 or i >= choices.size():
		return
	finished.emit(i)

## Keyboard: returns whether the key was used.
func handle_key(k: int) -> bool:
	match k:
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			advance()
			return true
		KEY_1, KEY_2, KEY_3, KEY_KP_1, KEY_KP_2, KEY_KP_3:
			var i := (k - KEY_1) if k <= KEY_3 else (k - KEY_KP_1)
			if waiting_choice() and i < choices.size():
				choose(i)
				return true
			return false
	return false

func _unhandled_input(event: InputEvent) -> void:
	if _closed:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if handle_key(event.physical_keycode):
			get_viewport().set_input_as_handled()

func _on_click(event: InputEvent) -> void:
	# a tap arrives as an emulated left click (the project keeps mouse-from-touch on)
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		advance()
		get_viewport().set_input_as_handled()

func _process(dt: float) -> void:
	if _closed:
		return
	if not _typed():
		_typing += dt * TYPE_CPS
		text_label.visible_characters = int(_typing)
		if _typed():
			_finish_typing()
	_layout()

## Full width at the bottom, from below the HUD's side panels: the portrait shrinks on short
## landscape screens, the choices go side by side when they fit and stack otherwise.
func _layout() -> void:
	if box == null or not is_inside_tree():
		return
	var sz := get_viewport().get_visible_rect().size
	var top := MARGIN
	if hud != null and is_instance_valid(hud) and hud.has_method("panels_bottom"):
		top = float(hud.panels_bottom()) + GAP
	var w := sz.x - MARGIN * 2.0
	var avail := sz.y - MARGIN - top
	var ps := clampf(avail - 70.0, 84.0, 140.0) if sz.x > sz.y else 112.0
	portrait.custom_minimum_size = Vector2(ps, ps)
	var col_w := w - 34.0 - ps - 16.0
	text_label.custom_minimum_size.x = col_w
	var n := maxi(1, choice_buttons.size())
	var side_by_side := col_w / n >= 240.0
	choice_row.columns = n if side_by_side else 1
	var bw := (col_w - 10.0 * (n - 1)) / n if side_by_side else col_w
	for b in choice_buttons:
		b.custom_minimum_size.x = bw
	var h := box.get_combined_minimum_size().y
	box.position = Vector2(MARGIN, maxf(top, sz.y - MARGIN - h))
	box.size = Vector2(w, h)

func close() -> void:
	if _closed:
		return
	_closed = true
	if hud != null and is_instance_valid(hud) and hud.has_method("dialogue_mode"):
		hud.dialogue_mode(false)
	queue_free()
