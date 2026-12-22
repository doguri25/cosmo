class_name UIStyle
extends RefCounted
## Design tokens and widgets for the bold action-RPG look (spec v2 §5). Picked with the
## ui-ux-pro-max skill: "Cyberpunk UI" shapes (angled plates, neon edges), the "Gaming"
## palette (rose accent) and the Russo One + Chakra Petch pairing; Pretendard for Hangul.
## An original design — no assets or layouts from any existing game.

# --- colour tokens (contrast checked in tests/test_ui.gd)
const BG := Color("#0B0F1A")
const PANEL := Color("#111827")
const PRIMARY := Color("#38E0F8")
const ACCENT := Color("#F43F5E")
const HIGHLIGHT := Color("#FBBF24")
const TEXT := Color("#F1F5F9")
const MUTED := Color("#94A3B8")
const GREEN := Color("#34D399")
const VIOLET := Color("#A78BFA")
const ROSE := ACCENT            # laser mode, warnings
# older names still used by world scripts
const CYAN := PRIMARY
const AMBER := HIGHLIGHT
const RED := ACCENT

# --- shape, size, type scale
const SKEW := Vector2(-0.18, 0.0)
const TOUCH := 48
const TAP_SLOP_CSS := 10.0   # v4.5.2: how far a tap may wobble on a touch screen before a list scrolls
const FS_LABEL := 16
const FS_BODY := 18
const FS_H2 := 24
const FS_H1 := 32
const FS_TITLE := 64

const FONT_FILES := {
	"display": "res://assets/fonts/RussoOne-Regular.woff2",
	"label": "res://assets/fonts/ChakraPetch-SemiBold.woff2",
	"body": "res://assets/fonts/Pretendard-SemiBold.otf",
	"heavy": "res://assets/fonts/Pretendard-Black.otf",
}
const FALLBACK := {"display": "heavy", "label": "body", "kicker": "body"}

static var _fonts := {}

# --- size on the screen (v4.4)
## The canvas keeps its short side at 720 logical px on every screen, so a phone (a 360-430 CSS px
## short side) shows a 48 px button at about 25 CSS px. Finger targets ask for at least TOUCH_CSS
## CSS px (Apple's 44 pt minimum, Material's 48 dp).
const TOUCH_CSS := 48.0
static var css_override := 0.0   # tests: CSS px per logical px

## CSS px per logical canvas px. Web: the canvas's CSS height (the shell sizes it inside the safe
## area) over the logical height. Elsewhere: window pixels per logical px over the screen's scale.
static func css_per_px(vp: Viewport) -> float:
	if css_override > 0.0:
		return css_override
	if vp == null:
		return 1.0
	var logical := vp.get_visible_rect().size.y
	if logical <= 0.0:
		return 1.0
	if OS.has_feature("web"):
		var h = JavaScriptBridge.eval("(function () { var c = document.getElementById('canvas'); return c ? c.clientHeight : 0; })()", true)
		if (h is float or h is int) and float(h) > 0.0:
			return float(h) / logical
	var win := float(DisplayServer.window_get_size().y)
	return win / logical / maxf(DisplayServer.screen_get_scale(), 0.01) if win > 0.0 else 1.0

## Logical px for a finger target of `css` CSS px on this screen, never below `design`.
static func touch_px(vp: Viewport, design: float, css: float = TOUCH_CSS) -> float:
	return maxf(design, ceilf(css / maxf(css_per_px(vp), 0.01)))

## v4.4: the smallest button height in logical px: TOUCH (48) on computers; on phones and tablets as
## many logical px as TOUCH_CSS CSS px (a phone in landscape: about 94). Every style_button and
## cta_button starts at least this big; set at boot (fit_fingers), before a screen is built.
## v4.5: it follows the screen when its size changes (a tablet's split view, a folding phone opened
## or closed): the viewport's size_changed fits it again before the screens lay themselves out.
static var finger := float(TOUCH)
static var _handheld := false
static var _fit_vp = null          # the viewport fit_fingers watches (null: none)
static var _refit_cb := func(): _refit()

static func fit_fingers(vp: Viewport, handheld: bool) -> void:
	if is_instance_valid(_fit_vp) and (_fit_vp as Viewport).size_changed.is_connected(_refit_cb):
		(_fit_vp as Viewport).size_changed.disconnect(_refit_cb)
	_handheld = handheld
	_fit_vp = vp if handheld else null
	if vp != null and handheld:
		vp.size_changed.connect(_refit_cb)
	_refit()

static func _refit() -> void:
	var vp: Viewport = _fit_vp if is_instance_valid(_fit_vp) else null
	finger = touch_px(vp, TOUCH) if _handheld else float(TOUCH)
	text_floor = ceili(MENU_TEXT_CSS / maxf(css_per_px(vp), 0.01) - 0.001) if _handheld else 0

## v4.5: HUD text is at least TEXT_CSS CSS px on the screen (a 16 px label on a phone's 720 px canvas
## is about 8 CSS px).
const TEXT_CSS := 11.0

## Font size in logical px for `design` px text on a screen of `css` CSS px per logical px.
static func text_px(design: int, css: float) -> int:
	return roundi(maxi(design, ceili(TEXT_CSS / maxf(css, 0.01) - 0.001)) * text_scale)

## v4.8 U5: text on the menu screens (everything built by label() and style_button()) is at least
## MENU_TEXT_CSS CSS px on a phone or tablet: a 17 px line was about 9 CSS px on a phone. The HUD keeps
## its own floor (TEXT_CSS, through text_px): it shares the screen with the world.
const MENU_TEXT_CSS := 13.0
static var text_floor := 0      # logical px, set with `finger`
## v4.8 U2: the player's text size (설정 · 글자 크기): 1.0 보통, LARGE_TEXT 크게.
const LARGE_TEXT := 1.18
static var text_scale := 1.0

## The font size in logical px of `design` px text on this screen, at the player's text size.
static func fs(design: int) -> int:
	return maxi(maxi(roundi(design * text_scale), FS_LABEL), roundi(text_floor * text_scale))

## The smallest button: finger tall, and 44 CSS px wide (a row of tabs must still fit a phone).
static func finger_size() -> Vector2:
	return Vector2(ceilf(finger * 44.0 / TOUCH_CSS), finger) if finger > TOUCH else Vector2(TOUCH, TOUCH)

## Raises every button under `n` to finger_size() (screens that set their own button sizes call it
## after building). Nothing changes on a computer.
static func fit_tree(n: Node) -> void:
	if finger <= TOUCH or n == null:
		return
	var m := finger_size()
	for b in n.find_children("*", "BaseButton", true, false):
		(b as Control).custom_minimum_size = (b as Control).custom_minimum_size.max(m)

## v4.5.2: a finger drag scrolls a ScrollContainer only once the drag reaches it, and on the way up
## from the control under the finger a card (PanelContainer) or a button stops it
## (MOUSE_FILTER_STOP) — a list made of cards, like the warp tab, did not scroll on a phone at all.
## Everything inside `scroll`, now and added later, passes the drag on instead. The engine still
## presses a button that was tapped, and not one the finger slid over to scroll.
## Final review: a scroll that begins lets go of the button under the finger, and Godot's deadzone is
## 0 — a tap that wobbled a pixel did nothing. A finger moves TAP_SLOP_CSS before the list scrolls.
## And a tap that stops a gliding list (after a flick) only stops it, as phone lists do: it pressed
## the button it came down on (a 구입, a 워프, a quiz answer).
static func touch_scroll(scroll: ScrollContainer) -> void:
	var pass_on := func(n: Node) -> void:
		if n is Control and not n is ScrollBar and (n as Control).mouse_filter == Control.MOUSE_FILTER_STOP \
				and scroll.is_ancestor_of(n):
			(n as Control).mouse_filter = Control.MOUSE_FILTER_PASS
	for n in scroll.find_children("*", "Control", true, false):
		pass_on.call(n)
	var hook := func() -> void:
		scroll.scroll_deadzone = ceili(TAP_SLOP_CSS / maxf(css_per_px(scroll.get_viewport()), 0.01))
		if not scroll.get_tree().node_added.is_connected(pass_on):
			scroll.get_tree().node_added.connect(pass_on)
	var unhook := func() -> void:
		if scroll.get_tree().node_added.is_connected(pass_on):
			scroll.get_tree().node_added.disconnect(pass_on)
	scroll.tree_entered.connect(hook)
	scroll.tree_exiting.connect(unhook)
	if scroll.is_inside_tree():
		hook.call()
	# moving: from the drag passing the deadzone to the end of its glide; and the frame a glide ended.
	# The press that stops a glide reaches us either still moving (the box ends the glide after this
	# signal) or just ended: a box that follows focus ends it when the button takes focus, first.
	var moving := [false, -1]
	scroll.scroll_started.connect(func(): moving[0] = true)
	scroll.scroll_ended.connect(func() -> void:
		moving[0] = false
		moving[1] = Engine.get_process_frames())
	# (deferred: the button takes the finger's touch after its mouse press, and would take it again)
	scroll.gui_input.connect(func(e: InputEvent) -> void:
		if (moving[0] or moving[1] == Engine.get_process_frames()) and e is InputEventMouseButton \
				and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			scroll.propagate_notification.call_deferred(Control.NOTIFICATION_SCROLL_BEGIN))

## display: Russo One (numbers, latin titles) · label/kicker: Chakra Petch · body/heavy: Pretendard.
## Latin faces fall back to Pretendard for Hangul.
static func font(kind: String) -> Font:
	if _fonts.has(kind):
		return _fonts[kind]
	var file_kind := "label" if kind == "kicker" else kind
	var base: Font = load(FONT_FILES[file_kind])
	var out: Font = base
	if FALLBACK.has(kind):
		var v := FontVariation.new()
		v.base_font = base
		v.fallbacks = [font(FALLBACK[kind])]
		if kind == "kicker":
			v.spacing_glyph = 3
		out = v
	_fonts[kind] = out
	return out

## WCAG contrast ratio between two colours.
static func contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)

static func _lum(c: Color) -> float:
	var l := c.srgb_to_linear()
	return 0.2126 * l.r + 0.7152 * l.g + 0.0722 * l.b

# ------------------------------------------------------------------ boxes
## Tall panels: chamfered corners (top-right, bottom-left), heavy accent edge on the left.
static func panel(alpha: float = 0.9, accent: Color = PRIMARY) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(PANEL, alpha)
	sb.border_color = Color(accent, 0.8)
	sb.border_width_left = 4
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.corner_radius_top_right = 18
	sb.corner_radius_bottom_left = 18
	sb.corner_detail = 1
	sb.shadow_color = Color(accent, 0.16)
	sb.shadow_size = 10
	sb.content_margin_left = 18
	sb.content_margin_right = 16
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	return sb

## Short elements (buttons, tabs, bars, banners): a skewed parallelogram.
static func slant(fill: Color, border: Color, bw: int = 2, margin_h: float = 22.0, margin_v: float = 8.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.skew = SKEW
	sb.anti_aliasing = true
	sb.content_margin_left = margin_h
	sb.content_margin_right = margin_h
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb

## Tall elements (cards to choose from): upright, with the panel's cut corners.
static func card(fill: Color, border: Color, bw: int = 2, margin_h: float = 20.0, margin_v: float = 10.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.corner_radius_top_right = 18
	sb.corner_radius_bottom_left = 18
	sb.corner_detail = 1
	sb.content_margin_left = margin_h
	sb.content_margin_right = margin_h
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb

# ------------------------------------------------------------------ widgets
const STAGGER := 0.05   # cards appear 0.05 s apart (spec v2 §5)

static func style_button(b: Button, col: Color = PRIMARY, size: int = FS_BODY) -> Button:
	b.language = WHOLE_WORDS
	b.add_theme_stylebox_override("normal", slant(Color(col, 0.14), Color(col, 0.75)))
	b.add_theme_stylebox_override("hover", slant(Color(col, 0.32), col))
	b.add_theme_stylebox_override("pressed", slant(col, col))
	b.add_theme_stylebox_override("hover_pressed", slant(col, col))
	b.add_theme_stylebox_override("disabled", slant(Color(PANEL, 0.75), Color(MUTED, 0.35)))
	b.add_theme_stylebox_override("focus", slant(Color(0, 0, 0, 0), TEXT, 2))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", TEXT)
	b.add_theme_color_override("font_pressed_color", BG)
	b.add_theme_color_override("font_hover_pressed_color", BG)
	b.add_theme_color_override("font_disabled_color", MUTED)
	b.add_theme_font_override("font", font("heavy"))
	b.set_meta("fs", maxi(size, FS_LABEL))   # the design size: the HUD fits it to its own floor (_fit_text)
	b.add_theme_font_size_override("font_size", fs(size))
	b.custom_minimum_size = b.custom_minimum_size.max(finger_size())
	b.pressed.connect(func(): Audio.play("ui_click", -12.0))
	b.mouse_entered.connect(func(): if not b.disabled: Audio.ui_hover())
	return b

## Big solid call-to-action (dark text on the accent: contrast >= 4.5).
static func cta_button(b: Button, col: Color = ACCENT, size: int = 26) -> Button:
	style_button(b, col, size)
	var n := slant(col, col.lightened(0.25), 2, 30.0, 12.0)
	n.shadow_color = Color(col, 0.45)
	n.shadow_size = 14
	b.add_theme_stylebox_override("normal", n)
	var h := slant(col.lightened(0.12), Color.WHITE, 2, 30.0, 12.0)
	h.shadow_color = Color(col, 0.6)
	h.shadow_size = 20
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", slant(col.darkened(0.15), col, 2, 30.0, 12.0))
	b.add_theme_color_override("font_color", BG)
	b.add_theme_color_override("font_hover_color", BG)
	b.add_theme_color_override("font_focus_color", BG)
	b.custom_minimum_size = b.custom_minimum_size.max(Vector2(finger_size().x, maxf(64.0, finger)))
	return b

## v4.8 U: Korean lines break between words, not inside one ("보세 / 요."): the line breaker's phrase mode.
const WHOLE_WORDS := "ko-u-lw-phrase"

static func label(text: String, size: int = FS_BODY, col: Color = TEXT, kind: String = "body") -> Label:
	var l := Label.new()
	l.text = text
	l.language = WHOLE_WORDS
	l.add_theme_font_override("font", font(kind))
	l.set_meta("fs", maxi(size, FS_LABEL))
	l.add_theme_font_size_override("font_size", fs(size))
	l.add_theme_color_override("font_color", col)
	return l

## Wrapping paragraph that fills its container's width.
static func para(text: String, size: int = FS_BODY, col: Color = TEXT) -> Label:
	var l := label(text, size, col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.resized.connect(no_orphan.bind(l))
	return l

## v4.8 U: no last line with a syllable or two alone on it ("…갈 수 있어 / 요."): Hangul may break inside a
## word, so a paragraph a hair too wide left its last syllable behind. The lines are made a little
## narrower instead, so the last one takes a few syllables more. Called when a paragraph gets its width;
## call it again after changing the words of one that keeps it.
static func no_orphan(l: Label, words_changed: bool = false) -> void:
	if (not words_changed and is_equal_approx(l.get_meta("lines_for", -1.0), l.size.x)) or l.size.x < 40.0:
		return
	l.set_meta("lines_for", l.size.x)
	var sb: StyleBoxEmpty = l.get_meta("lines_box") if l.has_meta("lines_box") else null
	if sb != null:
		sb.content_margin_right = 0.0
	var n := l.get_line_count()
	if n < 2 or l.max_lines_visible > 0 or l.text.contains("\n"):
		return
	var px := float(l.get_theme_font_size("font_size"))
	var last := l.get_character_bounds(l.text.length() - 1)
	if last.end.x - last.size.x > px * 2.2 or last.size.x <= 0.0:
		return
	if sb == null:
		sb = StyleBoxEmpty.new()
		l.set_meta("lines_box", sb)
		l.add_theme_stylebox_override("normal", sb)
	sb.content_margin_right = minf(ceilf(px * 3.4 / float(n - 1)), l.size.x * 0.3)

## Spaced-out latin tag ("MISSION", "OXYGEN").
static func kicker(text: String, col: Color = PRIMARY, size: int = FS_LABEL) -> Label:
	return label(text, size, col, "kicker")

## Solid skewed heading plate with dark text.
static func plate(text: String, col: Color = PRIMARY, size: int = FS_H2, kind: String = "heavy") -> Label:
	var l := label(text, size, BG, kind)
	l.add_theme_stylebox_override("normal", slant(col, col.lightened(0.2), 0, 18.0, 4.0))
	return l

static func bar(col: Color, h: float = 12.0) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.show_percentage = false
	pb.mouse_filter = Control.MOUSE_FILTER_IGNORE   # v4.4: a bar is not a control (it took touches)
	pb.custom_minimum_size = Vector2(0, h)
	pb.add_theme_stylebox_override("background", slant(Color(1, 1, 1, 0.07), Color(col, 0.35), 1, 0.0, 0.0))
	var fg := slant(col, col.lightened(0.35), 0, 0.0, 0.0)
	fg.shadow_color = Color(col, 0.4)
	fg.shadow_size = 6
	pb.add_theme_stylebox_override("fill", fg)
	return pb

## Icon from a texture path, fit inside a square.
static func icon(path: String, px: float) -> TextureRect:
	var t := TextureRect.new()
	if ResourceLoader.exists(path):
		t.texture = load(path)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2(px, px)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return t

# ------------------------------------------------------------------ motion
## Fade + slide (free controls) or fade + scale pop (container children), back-out ease.
static func slide_in(c: Control, delay: float = 0.0, from: Vector2 = Vector2(-48, 0), dur: float = 0.32) -> void:
	if not c.is_inside_tree():
		return
	# a second call while sliding restarts from the original resting place; otherwise the
	# current position is the resting place (it may have moved: anchors, growing content)
	var sliding := false
	if c.has_meta("slide_tween"):
		var old: Tween = c.get_meta("slide_tween")
		if old and old.is_valid() and old.is_running():
			old.kill()
			sliding = true
	if not sliding or not c.has_meta("rest_pos"):
		c.set_meta("rest_pos", c.position)
	c.modulate.a = 0.0
	var tw := c.create_tween()
	c.set_meta("slide_tween", tw)
	tw.tween_interval(delay)
	if from == Vector2.ZERO:
		tw.tween_property(c, "modulate:a", 1.0, dur * 0.7)   # fade only (content that resizes itself)
	elif c.get_parent() is Container:
		tw.tween_callback(func():
			c.pivot_offset = c.size * 0.5
			c.scale = Vector2(0.92, 0.92))
		tw.set_parallel(true)
		tw.tween_property(c, "modulate:a", 1.0, dur * 0.7)
		tw.tween_property(c, "scale", Vector2.ONE, dur).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		var p: Vector2 = c.get_meta("rest_pos")
		c.position = p + from
		tw.set_parallel(true)
		tw.tween_property(c, "modulate:a", 1.0, dur * 0.7)
		tw.tween_property(c, "position", p, dur).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## Staggered entrance for a list of controls (cards 0.05 s apart).
static func stagger(items: Array, start: float = 0.0, step: float = 0.05) -> void:
	for i in items.size():
		slide_in(items[i], start + step * i)

## Diagonal hazard stripes (warning band ends, card corners).
class Stripes extends Control:
	var color := Color(0, 0, 0, 0.3)
	var gap := 16.0
	var width := 7.0

	func _init(c: Color = Color(0, 0, 0, 0.3)) -> void:
		color = c
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var h := size.y
		var rect := PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, h)])
		var x := -h
		while x < size.x:
			var quad := PackedVector2Array([Vector2(x, h), Vector2(x + width, h), Vector2(x + width + h, 0), Vector2(x + h, 0)])
			for poly in Geometry2D.intersect_polygons(quad, rect):
				draw_colored_polygon(poly, color)
			x += gap
