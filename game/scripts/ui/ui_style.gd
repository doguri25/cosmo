class_name UIStyle
extends RefCounted
## Shared look: cyan glass panels from the original game (#38e0f8).

const CYAN := Color("#38e0f8")
const VIOLET := Color("#a78bfa")
const AMBER := Color("#fbbf24")
const RED := Color("#fb7185")
const GREEN := Color("#34d399")
const TEXT := Color("#e2f3fb")
const MUTED := Color("#8fb1c4")

static func panel(alpha: float = 0.72) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.024, 0.07, 0.12, alpha)
	sb.border_color = Color(0.22, 0.88, 0.97, 0.35)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb

static func button_box(col: Color = CYAN) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col.r, col.g, col.b, 0.16)
	sb.border_color = Color(col.r, col.g, col.b, 0.6)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb

static func style_button(b: Button, col: Color = CYAN) -> Button:
	b.add_theme_stylebox_override("normal", button_box(col))
	var hover := button_box(col)
	hover.bg_color = Color(col.r, col.g, col.b, 0.32)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", TEXT)
	b.pressed.connect(func(): Audio.play("ui_click", -12.0))
	return b

static func label(text: String, size: int = 14, col: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l

static func bar(col: Color) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(0, 8)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(1, 1, 1, 0.08)
	bg.set_corner_radius_all(4)
	var fg := StyleBoxFlat.new()
	fg.bg_color = col
	fg.set_corner_radius_all(4)
	pb.add_theme_stylebox_override("background", bg)
	pb.add_theme_stylebox_override("fill", fg)
	return pb
