extends RefCounted
## v4.8 U: what the screen tests share — the devices the game is played on, a screen of a device's
## size to put a menu in, and the questions asked of every screen: is it on the screen, big enough for
## a finger, readable, not cut and not covering its neighbour.

## [name, CSS width, CSS height, handheld]: the canvas inside the safe area (the shell keeps it there).
const DEVICES := [
	["phone portrait", 390, 763, true], ["phone landscape", 750, 369, true],
	["small phone", 320, 568, true], ["small phone landscape", 667, 375, true],
	["tablet portrait", 820, 1136, true], ["tablet landscape", 1180, 776, true],
	["fold inner", 673, 731, true], ["fold inner landscape", 884, 770, true], ["phone split view", 412, 450, true],
	["laptop 1280", 1280, 720, false], ["desktop 1920", 1920, 1080, false], ["narrow window", 960, 720, false],
]

## The logical canvas (short side 720).
static func logical(d: Array) -> Vector2:
	var k := 720.0 / minf(d[1], d[2])
	return Vector2(roundf(d[1] * k), roundf(d[2] * k))

static func css(d: Array) -> float:
	return minf(d[1], d[2]) / 720.0

## Sets the size rules for the device (css, finger, handheld) as boot.gd does. `off()` undoes it.
static func on(d: Array) -> void:
	UIStyle.css_override = css(d)
	UIStyle.fit_fingers(null, d[3])
	InputMode._handheld = 1 if d[3] else 0

static func off() -> void:
	UIStyle.css_override = 0.0
	UIStyle.text_scale = 1.0
	UIStyle.fit_fingers(null, false)
	InputMode.reset()

## A screen of the device's size (keys and touches are pushed into it).
static func screen(tree: SceneTree, d: Array) -> SubViewport:
	on(d)
	var vp := SubViewport.new()
	vp.size = Vector2i(logical(d))
	vp.handle_input_locally = true
	tree.root.add_child(vp)
	return vp

static func frames(tree: SceneTree, n: int = 3) -> void:
	for i in n:
		await tree.process_frame

static func key(vp: Viewport, code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		vp.push_input(e)

static func texts(n: Node, visible_only: bool = true) -> String:
	var all := []
	for c in n.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and c.text != "" and (not visible_only or c.is_visible_in_tree()):
			all.append(c.text)
	return "\n".join(all)

## Every visible button under `n` that is smaller than 44 CSS px, or off the screen (sideways: a list
## may go on below).
static func bad_buttons(n: Node, vp: Viewport) -> Array:
	var out := []
	var sz := vp.get_visible_rect().size
	var k := UIStyle.css_per_px(vp)
	for b in n.find_children("*", "BaseButton", true, false):
		if not b.is_visible_in_tree():
			continue
		var r: Rect2 = b.get_global_rect()
		var min_css := 44.0 if UIStyle.finger > UIStyle.TOUCH else 44.0 * minf(1.0, k)
		if r.size.x * k < min_css - 0.6 or r.size.y * k < min_css - 0.6:
			out.append("%s '%s' %.0f×%.0f CSS px" % [b.name, b.get("text"), r.size.x * k, r.size.y * k])
		if r.position.x < -1.0 or r.end.x > sz.x + 1.0:
			out.append("%s '%s' off the screen %s" % [b.name, b.get("text"), r])
	return out

## Words that do not fit: a line wider than its label (and not trimmed on purpose), a wrapped label
## lower than its lines, a button narrower than its words, or anything past the screen's sides.
static func cut_texts(n: Node, vp: Viewport) -> Array:
	var out := []
	var sz := vp.get_visible_rect().size
	for l in n.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text == "":
			continue
		var r: Rect2 = l.get_global_rect()
		if r.position.x < -1.0 or r.end.x > sz.x + 1.0:
			out.append("'%s' off the screen %s" % [l.text, r])
		if l.autowrap_mode == TextServer.AUTOWRAP_OFF:
			var f: Font = l.get_theme_font("font")
			var w := 0.0
			for line in String(l.text).split("\n"):
				w = maxf(w, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x)
			if w > r.size.x + 1.5:
				out.append("'%s' cut (%.0f in %.0f)" % [l.text, w, r.size.x])
		elif l.max_lines_visible < 0 and l.get_line_count() > l.get_visible_line_count():
			out.append("'%s' cut (%d of %d lines)" % [l.text, l.get_visible_line_count(), l.get_line_count()])
	for b in n.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and b.text != "" and b.size.x + 1.0 < b.get_minimum_size().x:
			out.append("button '%s' cut" % b.text)
	return out

## Pairs of visible siblings (by the leaves people see: labels, buttons) that cover each other.
static func overlaps(items: Array) -> Array:
	var out := []
	for i in items.size():
		for j in range(i + 1, items.size()):
			var a: Control = items[i]
			var b: Control = items[j]
			if not a.is_visible_in_tree() or not b.is_visible_in_tree() or a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			if a.get_global_rect().grow(-1.5).intersects(b.get_global_rect().grow(-1.5)):
				out.append("%s '%s' over %s '%s'" % [a.name, str(a.get("text")).left(16), b.name, str(b.get("text")).left(16)])
	return out

## Visible words smaller than `min_css` CSS px.
static func small_texts(n: Node, vp: Viewport, min_css: float) -> Array:
	var out := []
	var k := UIStyle.css_per_px(vp)
	for c in n.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and c.is_visible_in_tree() and c.text != "":
			var fs: float = c.get_theme_font_size("font_size") * k
			if fs < min_css - 0.05:
				out.append("'%s' %.1f CSS px" % [str(c.text).left(20), fs])
	return out

## Visible words whose colour is too close to what is drawn under them (WCAG contrast below `ratio`):
## the plates of the labels, buttons and panels around them, laid over the dark base.
static func low_contrast(n: Node, ratio: float = 4.5) -> Array:
	var out := []
	for c in n.find_children("*", "Control", true, false):
		if not (c is Label or c is Button) or not c.is_visible_in_tree() or c.text == "":
			continue
		var ink: Color = c.get_theme_color("font_color")
		if c is Button and c.disabled:
			ink = c.get_theme_color("font_disabled_color")
		elif c is Button and c.button_pressed:
			ink = c.get_theme_color("font_pressed_color")
		var got := contrast(ink, _under(c))
		if got < ratio:
			out.append("'%s' %.2f:1" % [str(c.text).left(24), got])
	return out

static func _under(c: Control) -> Color:
	var plates := []
	var at: Node = c
	while at is Control:
		var sb: StyleBox = null
		if at is Button:
			sb = at.get_theme_stylebox("disabled" if at.disabled else ("pressed" if at.button_pressed else "normal"))
		elif at is PanelContainer:
			sb = at.get_theme_stylebox("panel")
		elif at is Label:
			sb = at.get_theme_stylebox("normal")
		if sb is StyleBoxFlat:
			plates.push_front(sb.bg_color)
		at = at.get_parent()
	var under := UIStyle.BG
	for p in plates:
		under = under.blend(p)
	return under

static func contrast(a: Color, under: Color) -> float:
	return UIStyle.contrast(under.blend(a), under)
