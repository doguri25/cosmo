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
# older names still used by world scripts
const CYAN := PRIMARY
const AMBER := HIGHLIGHT
const RED := ACCENT

# --- shape, size, type scale
const SKEW := Vector2(-0.18, 0.0)
const TOUCH := 48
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

# ------------------------------------------------------------------ widgets
const STAGGER := 0.05   # cards appear 0.05 s apart (spec v2 §5)

## Short side of the canvas: small touch screens (phones) get 540 so the UI is 1.33x bigger
## than the desktop base of 720 (spec v3.1 §7.3).
static func base_short_side(screen_css: Vector2, touch: bool) -> int:
	return 540 if touch and minf(screen_css.x, screen_css.y) < 500.0 else 720

static func style_button(b: Button, col: Color = PRIMARY, size: int = FS_BODY) -> Button:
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
	b.add_theme_font_size_override("font_size", maxi(size, FS_LABEL))
	b.custom_minimum_size = b.custom_minimum_size.max(Vector2(TOUCH, TOUCH))
	b.pressed.connect(func(): Audio.play("ui_click", -12.0))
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
	b.custom_minimum_size = b.custom_minimum_size.max(Vector2(TOUCH, 64))
	return b

static func label(text: String, size: int = FS_BODY, col: Color = TEXT, kind: String = "body") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(kind))
	l.add_theme_font_size_override("font_size", maxi(size, FS_LABEL))
	l.add_theme_color_override("font_color", col)
	return l

## Wrapping paragraph that fills its container's width.
static func para(text: String, size: int = FS_BODY, col: Color = TEXT) -> Label:
	var l := label(text, size, col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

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
