class_name UIKit
extends RefCounted
## v4.8 U: the parts the menu screens share, built from UIStyle's plates and UIGlyph's icons — a step
## header, a bottom action bar, a segmented choice, a progress bar with its count, a reason chip, a
## folding section and a confirm dialog. One look and one behaviour on every screen: finger-sized,
## reachable with the arrow keys, no key names in the words.

const GAP := 12

## A button that says what it does with an icon before the words. `primary`: the one solid button of
## the screen.
static func button(text: String, glyph: String = "", col: Color = UIStyle.PRIMARY, primary: bool = false, size: int = 20) -> Button:
	var b := Button.new()
	if primary:
		UIStyle.cta_button(b, col, size)
	else:
		UIStyle.style_button(b, col, size)
		var bg := UIStyle.PANEL.lerp(col, 0.16)   # (readable over a picture too)
		b.add_theme_stylebox_override("normal", UIStyle.slant(Color(bg, 0.93), Color(col, 0.75)))
	b.text = text
	if glyph != "":
		UIGlyph.on_button(b, glyph, float(UIStyle.fs(size)) * 1.15)
	return b

## The way out of a screen, the same everywhere: an X and "닫기" (the Esc hint is the footer's, on
## computers only).
static func close_button(on_press: Callable, text: String = "닫기") -> Button:
	var b := button(text, "close", UIStyle.ACCENT, false, 18)
	b.name = "close"
	b.pressed.connect(on_press)
	return b

## "파이로로", "불의 땅으로": where to, with the right ending after a final consonant (a final "l" keeps 로).
static func to_word(name: String) -> String:
	var c := name.unicode_at(name.length() - 1) if name != "" else 0
	var last := (c - 0xAC00) % 28 if c >= 0xAC00 and c <= 0xD7A3 else 0
	return name + ("으로" if last != 0 and last != 8 else "로")

# ------------------------------------------------------------------ steps
## "1 방식 — 2 역할 — 3 출발 행성": where a flow in steps stands. Done steps show a check.
class Steps extends HBoxContainer:
	var names: Array = []
	var current := 0

	func _init() -> void:
		name = "Steps"
		add_theme_constant_override("separation", 8)

	func show_steps(step_names: Array, at: int) -> void:
		names = step_names
		current = at
		for c in get_children():
			remove_child(c)
			c.queue_free()
		for i in names.size():
			if i > 0:
				var line := ColorRect.new()
				line.color = Color(UIStyle.PRIMARY, 0.8) if i <= at else Color(UIStyle.MUTED, 0.4)
				line.custom_minimum_size = Vector2(20, 3)
				line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				line.mouse_filter = Control.MOUSE_FILTER_IGNORE
				add_child(line)
			var on := i == at
			var done := i < at
			var num := UIStyle.plate("" if done else str(i + 1), UIStyle.HIGHLIGHT if on else (UIStyle.PRIMARY if done else UIStyle.MUTED), 18, "display")
			if done:
				var ck := UIGlyph.make("check", UIStyle.fs(16), UIStyle.BG)
				ck.set_anchors_preset(Control.PRESET_FULL_RECT)
				num.custom_minimum_size = Vector2(UIStyle.fs(18) + 26.0, 0)
				num.add_child(ck)
			num.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			add_child(num)
			var l := UIStyle.label(names[i], 20 if on else 18, UIStyle.TEXT if on else UIStyle.MUTED, "heavy" if on else "body")
			l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			add_child(l)

# ------------------------------------------------------------------ bottom action bar
## The plate at the bottom edge that holds a screen's buttons: always in sight, whatever scrolls above.
class ActionBar extends PanelContainer:
	var row: HBoxContainer

	func _init(side: float = 24.0) -> void:
		name = "ActionBar"
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(UIStyle.BG, 0.94)
		sb.border_color = Color(UIStyle.PRIMARY, 0.35)
		sb.border_width_top = 2
		sb.content_margin_left = side
		sb.content_margin_right = side
		sb.content_margin_top = 12
		sb.content_margin_bottom = 14
		add_theme_stylebox_override("panel", sb)
		row = HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		add_child(row)

	## Adds a button; `share`: its part of the free width (0: as wide as its words).
	func put(b: Button, share: float = 0.0) -> Button:
		if share > 0.0:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.size_flags_stretch_ratio = share
		row.add_child(b)
		return b

# ------------------------------------------------------------------ focus
## A panel over a screen has the keys for itself: what stands beside it in the tree (behind it on the
## screen) takes no focus while it is up, so the arrows and Tab stay in the panel and Enter presses
## nothing behind it. `on` false: when it closes.
static func hold_focus(panel: Control, on: bool = true) -> void:
	for c in panel.get_parent().get_children():
		if c is Control and c != panel:
			(c as Control).focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if on else Control.FOCUS_BEHAVIOR_INHERITED

# ------------------------------------------------------------------ segmented choice
## A row of buttons of which exactly one is on: [보통 | 크게]. ← → move between them, Enter picks.
class Segmented extends HBoxContainer:
	signal picked(id: String)

	var buttons := {}
	var value := ""

	func _init(options: Array, current: String, col: Color = UIStyle.PRIMARY, size: int = 18) -> void:
		add_theme_constant_override("separation", 8)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for o in options:
			var b := UIStyle.style_button(Button.new(), col, size)
			b.text = o[1]
			b.toggle_mode = true
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.add_theme_stylebox_override("normal", UIStyle.slant(Color(UIStyle.PANEL, 0.9), Color(col, 0.45), 2, 14.0, 6.0))
			b.add_theme_stylebox_override("hover", UIStyle.slant(Color(col, 0.22), col, 2, 14.0, 6.0))
			b.add_theme_stylebox_override("pressed", UIStyle.slant(col, col, 2, 14.0, 6.0))
			b.add_theme_stylebox_override("hover_pressed", UIStyle.slant(col, Color.WHITE, 2, 14.0, 6.0))
			b.add_theme_stylebox_override("disabled", UIStyle.slant(Color(UIStyle.PANEL, 0.75), Color(UIStyle.MUTED, 0.35), 2, 14.0, 6.0))
			var id: String = o[0]
			b.name = id
			b.pressed.connect(func():
				select(id)
				picked.emit(id))
			add_child(b)
			buttons[id] = b
		select(current)

	func select(id: String) -> void:
		value = id
		for k in buttons:
			(buttons[k] as Button).set_pressed_no_signal(k == id)

# ------------------------------------------------------------------ progress, reasons
## "발견  12 / 24" over its bar. The number is part of the picture: `count` finds it.
class CountBar extends VBoxContainer:
	var count: Label
	var bar: ProgressBar

	func _init(word: String, n: int, total: int, col: Color = UIStyle.GREEN, size: int = 18) -> void:
		name = "CountBar"
		add_theme_constant_override("separation", 4)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		count = UIStyle.label("%s %d/%d" % [word, n, total], size, UIStyle.TEXT if n < total or total == 0 else col, "heavy")
		count.name = "count"
		add_child(count)
		bar = UIStyle.bar(col, 8.0)
		bar.max_value = maxi(1, total)
		bar.value = n
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(bar)

## Why a button beside it cannot be pressed: "120 CR 부족", "가방에 없음".
static func reason(text: String, glyph: String = "lock") -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "reason"
	p.add_theme_stylebox_override("panel", UIStyle.slant(Color(UIStyle.HIGHLIGHT, 0.12), Color(UIStyle.HIGHLIGHT, 0.5), 1, 12.0, 4.0))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(h)
	h.add_child(UIGlyph.make(glyph, UIStyle.fs(16), UIStyle.HIGHLIGHT))
	h.add_child(UIStyle.label(text, 16, UIStyle.HIGHLIGHT, "heavy"))
	return p

# ------------------------------------------------------------------ folding section
## A heading that opens and closes the list under it. The body is built on its first opening
## (`fill`), so a long screen costs only what is open.
class Fold extends VBoxContainer:
	signal toggled(open: bool)

	var header: Button
	var body: VBoxContainer
	var line: HBoxContainer      # the header's own row: an icon, the title, and whatever is added at its end
	var _fill := Callable()
	var _chevron: TextureRect

	func _init(title: String, fill: Callable = Callable(), open: bool = false, col: Color = UIStyle.PRIMARY, lead: Control = null) -> void:
		_fill = fill
		add_theme_constant_override("separation", 10)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header = UIStyle.style_button(Button.new(), col, 20)
		header.name = "fold"
		header.toggle_mode = true
		header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_theme_stylebox_override("normal", UIStyle.slant(Color(UIStyle.PANEL, 0.92), Color(col, 0.5), 2, 18.0, 8.0))
		header.add_theme_stylebox_override("pressed", UIStyle.slant(Color(col.darkened(0.6), 0.95), col, 2, 18.0, 8.0))
		header.add_theme_stylebox_override("hover_pressed", UIStyle.slant(Color(col.darkened(0.5), 0.95), Color.WHITE, 2, 18.0, 8.0))
		line = HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 0)
		line.offset_left = 24
		line.offset_right = -20
		header.add_child(line)
		_chevron = UIGlyph.make("down" if open else "next", UIStyle.fs(20), col)
		line.add_child(_chevron)
		if lead != null:
			line.add_child(lead)
		var t := UIStyle.label(title, 20, UIStyle.TEXT, "heavy")
		t.name = "title"
		t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(t)
		add_child(header)
		line.minimum_size_changed.connect(_fit)
		body = VBoxContainer.new()
		body.name = "body"
		body.add_theme_constant_override("separation", 12)
		body.visible = false
		add_child(body)
		header.pressed.connect(func(): set_open(not body.visible))
		if open:
			set_open(true, false)
		_fit()

	func _fit() -> void:
		header.custom_minimum_size.y = maxf(maxf(56.0, UIStyle.finger), line.get_combined_minimum_size().y + 16.0)

	func is_open() -> bool:
		return body.visible

	func set_open(on: bool, tell: bool = true) -> void:
		if on and _fill.is_valid():
			var f := _fill
			_fill = Callable()   # once
			f.call(body)
			UIStyle.fit_tree(body)
		body.visible = on
		header.set_pressed_no_signal(on)
		_chevron.texture = UIGlyph.tex("down" if on else "next", UIStyle.fs(20))
		if tell:
			toggled.emit(on)

# ------------------------------------------------------------------ confirm dialog
## A question over the screen with two buttons that say what happens. Modal: Esc is "no", ← → move
## between the buttons, Enter presses. Nothing outside it reacts while it is up.
class Confirm extends Control:
	signal answered(yes: bool)

	var yes_button: Button
	var no_button: Button
	var card: PanelContainer
	var _done := false

	func _init(title: String, text: String, yes: String, no: String, col: Color = UIStyle.ACCENT) -> void:
		name = "Confirm"
		mouse_filter = Control.MOUSE_FILTER_STOP
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var dim := ColorRect.new()
		dim.color = Color(UIStyle.BG, 0.82)
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(dim)
		var center := CenterContainer.new()
		center.set_anchors_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(center)
		card = PanelContainer.new()
		card.add_theme_stylebox_override("panel", UIStyle.panel(0.98, col))
		center.add_child(card)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 16)
		card.add_child(v)
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 12)
		head.add_child(UIGlyph.make("warn", UIStyle.fs(30), UIStyle.HIGHLIGHT))
		var tl := UIStyle.para(title, 26, UIStyle.TEXT)
		tl.add_theme_font_override("font", UIStyle.font("heavy"))
		tl.name = "title"
		head.add_child(tl)
		v.add_child(head)
		var body := UIStyle.para(text, 19, UIStyle.TEXT)
		body.name = "text"
		v.add_child(body)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		v.add_child(row)
		no_button = UIKit.button(no, "", UIStyle.PRIMARY, false, 20)
		no_button.name = "no"
		yes_button = UIKit.button(yes, "", col, true, 20)
		yes_button.name = "yes"
		for b in [no_button, yes_button]:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.custom_minimum_size.y = maxf(64.0, UIStyle.finger)
			row.add_child(b)
		for b in [no_button, yes_button]:   # the focus stays on the two buttons
			for side in ["top", "bottom", "left", "right"]:
				b.set("focus_neighbor_" + side, NodePath("."))
		no_button.focus_neighbor_right = no_button.get_path_to(yes_button)
		no_button.focus_next = no_button.focus_neighbor_right
		no_button.focus_previous = no_button.focus_neighbor_right
		yes_button.focus_neighbor_left = yes_button.get_path_to(no_button)
		yes_button.focus_next = yes_button.focus_neighbor_left
		yes_button.focus_previous = yes_button.focus_neighbor_left
		no_button.pressed.connect(func(): answer(false))
		yes_button.pressed.connect(func(): answer(true))

	func _ready() -> void:
		var vp := get_viewport()
		vp.size_changed.connect(_fit)
		tree_exiting.connect(func(): vp.size_changed.disconnect(_fit))
		_fit()
		no_button.grab_focus()   # (Enter pressed twice by mistake keeps the save)
		UIStyle.slide_in(card, 0.0, Vector2(0, 16), 0.2)

	func _fit() -> void:
		if not is_inside_tree():   # (taken off by the same resize)
			return
		card.custom_minimum_size.x = minf(620.0 * maxf(1.0, UIStyle.fs(19) / 24.0), get_viewport().get_visible_rect().size.x - 32.0)

	func answer(yes: bool) -> void:
		if _done:
			return
		_done = true
		answered.emit(yes)
		queue_free()

	func _unhandled_input(event: InputEvent) -> void:
		if not (event is InputEventKey and event.pressed):
			return
		if event.is_action_pressed("ui_cancel"):
			answer(false)
		get_viewport().set_input_as_handled()
