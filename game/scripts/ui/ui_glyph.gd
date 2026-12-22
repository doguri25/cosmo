class_name UIGlyph
extends RefCounted
## v4.8 U: the interface's own line icons, drawn here as small SVG paths on a 24 × 24 grid (square
## ends, sharp corners: the angled plates' language) and rasterised once per size. No picture files, so
## the packs do not grow; no emoji, so every device shows the same shape. White, tinted by the control
## that shows them (a TextureRect's modulate, a button's icon colours).

const LINE := "fill='none' stroke='#fff' stroke-width='2.2' stroke-linecap='square' stroke-linejoin='miter'"
const SOLID := "fill='#fff' stroke='none'"

## name -> [solid path, line path] ("" = none).
const PATHS := {
	"play": ["M7 4 L20 12 L7 20 Z", ""],
	"plus": ["", "M12 5 V19 M5 12 H19"],
	"back": ["", "M15 5 L8 12 L15 19"],
	"next": ["", "M9 5 L16 12 L9 19"],
	"down": ["", "M5 9 L12 16 L19 9"],
	"up": ["", "M5 15 L12 8 L19 15"],
	"check": ["", "M4.5 12.5 L10 18 L19.5 6.5"],
	"close": ["", "M6 6 L18 18 M18 6 L6 18"],
	"gear": ["M10.6 2.5 H13.4 L14 5.3 L16.3 6.3 L18.7 4.7 L20.7 6.7 L19.1 9.1 L20 11 H21.5 V13.4 L18.9 14.2 L18.2 16 L19.6 18.4 L17.6 20.4 L15.2 19 L13.4 19.7 L12.8 21.5 H10.6 L10 19 L8.2 18.2 L5.8 19.6 L3.8 17.6 L5.2 15.2 L4.5 13.4 L2.5 12.8 V10.6 L5 10 L5.8 8.2 L4.4 5.8 L6.4 3.8 L8.8 5.2 L10 4.6 Z M12 8.4 A3.6 3.6 0 1 0 12 15.6 A3.6 3.6 0 1 0 12 8.4 Z", ""],
	"lock": ["M5 11 H19 V21 H5 Z", "M8 11 V7.5 A4 4 0 0 1 16 7.5 V11"],
	"map": ["", "M3.5 6 L9 4 L15 6.5 L20.5 4.5 V18 L15 20 L9 17.5 L3.5 19.5 Z M9 4 V17.5 M15 6.5 V20"],
	"terminal": ["", "M3.5 5 H20.5 V17 H3.5 Z M9 20.5 H15 M7 9 L10 11 L7 13 M12.5 13.5 H16.5"],
	"torch": ["M9 11 H15 V21 H9 Z", "M7.5 8 H16.5 L15 11 H9 Z M12 1.8 V4 M6 3.2 L7 4.8 M18 3.2 L17 4.8"],
	"help": ["M10.8 17.6 H13.2 V20 H10.8 Z", "M8 8.5 C8 3.5 16 3.5 16 8.5 C16 11.5 12 11.3 12 14.5"],
	"sound": ["M3.5 9 H7.5 L13 4.5 V19.5 L7.5 15 H3.5 Z", "M16.5 8.5 C18.5 10.5 18.5 13.5 16.5 15.5 M19 5.5 C22.5 9 22.5 15 19 18.5"],
	"mute": ["M3.5 9 H7.5 L13 4.5 V19.5 L7.5 15 H3.5 Z", "M16.5 9.5 L21.5 14.5 M21.5 9.5 L16.5 14.5"],
	"eye": ["M12 9 A3 3 0 1 0 12 15 A3 3 0 1 0 12 9 Z", "M2.5 12 C6.5 5.5 17.5 5.5 21.5 12 C17.5 18.5 6.5 18.5 2.5 12 Z"],
	"hand": ["", "M8 12.5 V5.5 H10.5 V11 M10.5 10.5 V3.5 H13 V10.5 M13 11 V5 H15.5 V12 M15.5 12 V7.5 H18 V15.5 L15.5 20.5 H9.5 L4.5 14 L6.2 12.3 L8 14"],
	"jump": ["", "M5.5 11.5 L12 5 L18.5 11.5 M12 6 V16 M6.5 20 H17.5"],
	"use": ["M12 10 A2 2 0 1 0 12 14 A2 2 0 1 0 12 10 Z", "M12 5.5 A6.5 6.5 0 1 0 12 18.5 A6.5 6.5 0 1 0 12 5.5 M12 2 V5.5 M12 18.5 V22 M2 12 H5.5 M18.5 12 H22"],
	"walk": ["M12.5 2 A2.1 2.1 0 1 0 12.5 6.2 A2.1 2.1 0 1 0 12.5 2 Z", "M12 8.5 L10.5 14 L14 17 L15 21.5 M10.5 14 L9 18 L6.5 21 M8 12 L9 9.5 L12 8.5 L14.5 11.5 L17.5 12"],
	"look": ["", "M3 8 V4 H7 M17 4 H21 V8 M21 16 V20 H17 M7 20 H3 V16 M8 12 H16 M12 8 V16"],
	"scan": ["", "M3.5 8 V3.5 H8 M16 3.5 H20.5 V8 M20.5 16 V20.5 H16 M8 20.5 H3.5 V16 M3.5 12 H20.5"],
	"pin": ["", "M12 21.5 L6 13.5 A7 7 0 1 1 18 13.5 Z M12 7.5 A2.2 2.2 0 1 0 12 11.9 A2.2 2.2 0 1 0 12 7.5"],
	"zoom": ["", "M10.5 4 A6.5 6.5 0 1 0 10.5 17 A6.5 6.5 0 1 0 10.5 4 M15.5 15.5 L20.5 20.5 M10.5 7.5 V13.5 M7.5 10.5 H13.5"],
	"zoom_out": ["", "M10.5 4 A6.5 6.5 0 1 0 10.5 17 A6.5 6.5 0 1 0 10.5 4 M15.5 15.5 L20.5 20.5 M7.5 10.5 H13.5"],
	"star": ["M12 2.5 L14.8 9 L21.5 9.6 L16.4 14.2 L18 21 L12 17.3 L6 21 L7.6 14.2 L2.5 9.6 L9.2 9 Z", ""],
	"bag": ["", "M5 8.5 H19 V20.5 H5 Z M8.5 8.5 V6.5 A3.5 3.5 0 0 1 15.5 6.5 V8.5 M9 13 H15"],
	"book": ["", "M4 4.5 H10.5 L12 6 L13.5 4.5 H20 V18.5 H13.5 L12 20 L10.5 18.5 H4 Z M12 6 V20"],
	"mission": ["M5 3 H7 V21 H5 Z", "M7 4.5 H18.5 L15.5 9 L18.5 13.5 H7"],
	"planet": ["M12 6.5 A5.5 5.5 0 1 0 12 17.5 A5.5 5.5 0 1 0 12 6.5 Z", "M6.5 13.5 C-0.5 18.5 4 20.5 13 15.5 C22 10.5 24.5 4.5 16.8 7.3"],
	"warp": ["", "M12 3 L16.5 10 V16 H7.5 V10 Z M7.5 13 L4 17.5 V19.5 L7.5 17.5 M16.5 13 L20 17.5 V19.5 L16.5 17.5 M10.5 19 V21.5 M13.5 19 V21.5"],
	"cap": ["", "M2.5 9.5 L12 5 L21.5 9.5 L12 14 Z M6.5 11.5 V16.5 C9 19.5 15 19.5 17.5 16.5 V11.5 M21.5 9.5 V15.5"],
	"talk": ["", "M3.5 4.5 H20.5 V16 H12 L7.5 20 V16 H3.5 Z M8 9 H16 M8 12 H13"],
	"cave": ["", "M2.5 20 L7 8 L12 4 L17.5 8.5 L21.5 20 Z M9 20 V14.5 C9 11 15 11 15 14.5 V20"],
	"wrench": ["", "M20 6.5 L16.5 10 L14 7.5 L17.5 4 C13.5 2.5 9.8 5.8 11 10 L4 17 L7 20 L14 13 C18.2 14.2 21.5 10.5 20 6.5 Z"],
	"warn": ["M10.9 9.5 H13.1 V15 H10.9 Z M10.9 16.4 H13.1 V18.4 H10.9 Z", "M12 3.5 L21.5 20.5 H2.5 Z"],
	"clock": ["", "M12 3.5 A8.5 8.5 0 1 0 12 20.5 A8.5 8.5 0 1 0 12 3.5 M12 7.5 V12.5 L15.5 14.5"],
	"joystick": ["M12 8.2 A3.8 3.8 0 1 0 12 15.8 A3.8 3.8 0 1 0 12 8.2 Z", "M12 2.5 A9.5 9.5 0 1 0 12 21.5 A9.5 9.5 0 1 0 12 2.5"],
	"pod": ["", "M5 15.5 C5 8 8.5 4.5 12 3 C15.5 4.5 19 8 19 15.5 Z M9.5 11 H14.5 M8 15.5 L6 21 M16 15.5 L18 21 M4 21 H8 M16 21 H20"],
	"film": ["", "M3.5 5 H20.5 V19 H3.5 Z M8 5 V19 M16 5 V19 M3.5 9.5 H8 M3.5 14.5 H8 M16 9.5 H20.5 M16 14.5 H20.5"],
}

static var _cache := {}

static func has(name: String) -> bool:
	return PATHS.has(name)

## The icon as a texture for `px` logical px (rasterised at twice that: a phone shows about 1.6 device
## pixels per logical one). An unknown name gives null.
static func tex(name: String, px: float = 28.0) -> Texture2D:
	if not PATHS.has(name):
		return null
	var side := maxi(16, int(ceilf(px / 8.0)) * 8)
	var key := "%s@%d" % [name, side]
	if _cache.has(key):
		return _cache[key]
	var p: Array = PATHS[name]
	var body := ""
	if p[0] != "":
		body += "<path d='%s' fill-rule='evenodd' %s/>" % [p[0], SOLID]
	if p[1] != "":
		body += "<path d='%s' %s/>" % [p[1], LINE]
	var img := Image.new()
	if img.load_svg_from_string("<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24' viewBox='0 0 24 24'>%s</svg>" % body, side * 2.0 / 24.0) != OK:
		return null
	var t := ImageTexture.create_from_image(img)
	_cache[key] = t
	return t

## The icon as a control `px` wide.
static func make(name: String, px: float, col: Color = Color.WHITE) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(name, px)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.custom_minimum_size = Vector2(px, px)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.modulate = col
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.set_meta("glyph", name)
	return r

## Puts the icon beside a styled button's words (`after`: behind them, for "다음 >"), drawn in the colour
## the words have now, so both change together when the button is pressed or shut. (A Button's own icon
## stands at the button's edge, far from centred words.) Call it after UIStyle.style_button.
static func on_button(b: Button, name: String, px: float = 26.0, after: bool = false) -> Button:
	var had: float = b.get_meta("glyph_pad", 0.0)
	var pad := px + 10.0
	var left_had: bool = not b.get_meta("glyph_after", false)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := b.get_theme_stylebox(st)
		if sb is StyleBoxFlat and b.has_theme_stylebox_override(st):   # room for it: the words' centre moves by half
			if left_had:
				sb.content_margin_left -= had
			else:
				sb.content_margin_right -= had
			if after:
				sb.content_margin_right += pad
			else:
				sb.content_margin_left += pad
	b.set_meta("glyph", name)
	b.set_meta("glyph_px", px)
	b.set_meta("glyph_pad", pad)
	b.set_meta("glyph_after", after)
	var paint := _paint.bind(b)
	if not b.draw.is_connected(paint):
		b.draw.connect(paint)
	b.update_minimum_size()
	b.queue_redraw()
	return b

## Puts the icon over a styled button's words, the two centred together. (The Button's own icon on top
## counts the height of the words twice: buttons grew into their neighbours.)
static func over_button(b: Button, name: String, px: float) -> Button:
	var had: float = b.get_meta("glyph_top", 0.0)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := b.get_theme_stylebox(st)
		if sb is StyleBoxFlat and b.has_theme_stylebox_override(st):
			sb.content_margin_top += px - had
	b.set_meta("glyph", name)
	b.set_meta("glyph_px", px)
	b.set_meta("glyph_top", px)
	var paint := _paint.bind(b)
	if not b.draw.is_connected(paint):
		b.draw.connect(paint)
	b.update_minimum_size()
	b.queue_redraw()
	return b

static func _paint(b: Button) -> void:
	var t := tex(b.get_meta("glyph"), b.get_meta("glyph_px"))
	if t == null:
		return
	var px: float = b.get_meta("glyph_px")
	if b.has_meta("glyph_top"):
		var high := px + b.get_theme_font("font").get_height(b.get_theme_font_size("font_size"))
		b.draw_texture_rect(t, Rect2((b.size.x - px) * 0.5, (b.size.y - high) * 0.5, px, px), false, _ink(b))
		return
	var after: bool = b.get_meta("glyph_after")
	var sb := b.get_theme_stylebox("normal")
	var room := Rect2(sb.get_margin(SIDE_LEFT), 0, b.size.x - sb.get_minimum_size().x, b.size.y)
	var w := 0.0
	if b.text != "":
		w = minf(b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x, room.size.x)
	var x0 := room.position.x + (room.size.x - w) * 0.5
	if b.alignment == HORIZONTAL_ALIGNMENT_LEFT:
		x0 = room.position.x
	var x := x0 + w + 10.0 if after else x0 - 10.0 - px
	b.draw_texture_rect(t, Rect2(x, (b.size.y - px) * 0.5, px, px), false, _ink(b))

## The colour of the button's words in its state now.
static func _ink(b: Button) -> Color:
	var col := "font_color"
	match b.get_draw_mode():
		BaseButton.DRAW_PRESSED:
			col = "font_pressed_color"
		BaseButton.DRAW_HOVER:
			col = "font_hover_color"
		BaseButton.DRAW_HOVER_PRESSED:
			col = "font_hover_pressed_color"
		BaseButton.DRAW_DISABLED:
			col = "font_disabled_color"
	return b.get_theme_color(col)

## Drops the cached pictures (the test runner's exit; nothing else needs it).
static func clear() -> void:
	_cache.clear()
