extends Control
## v4.5 §3: an illustration with its labels drawn over it — a dot on each label point, a leader line
## and a rounded chip with the words of the chosen level (Illustrations.label). The chips are placed
## apart from each other and inside the picture; a picture question hides one label ("?").
## The picture loads without waiting (Illustrations.ready_texture): until it is in, a quiet frame with
## "그림을 불러오는 중…" stands in its place and the labels are already there.

const Illustrations = preload("res://data/illustrations.gd")

const CHIP_GAP := 6.0          # free space kept between two chips
const DOT := 6.0               # the label point's dot

var pic_id := ""
var level := "elementary"
var hidden_key := ""           # a picture question: this label shows "?"
var _tex: Texture2D = null
var _chips := {}               # key -> Rect2 (local)
var _lines := {}               # key -> Array of the chip's lines
var _points := {}              # key -> Vector2 (local)
var _laid := Vector2(-1, -1)   # the size the chips were placed for
var _fs := 17
var _pad := Vector2(10, 5)

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)

func setup(id: String, lv: String, hide: String = "") -> void:
	pic_id = id
	level = lv
	hidden_key = hide
	_tex = Illustrations.ready_texture(id)
	_relayout()
	set_process(_tex == null)

## Hides one label behind "?" (a picture question), or shows them all again ("").
func hide_label(key: String) -> void:
	if key != hidden_key:
		hidden_key = key
		_relayout()

func _relayout() -> void:
	_laid = Vector2(-1, -1)
	queue_redraw()

func _process(_dt: float) -> void:
	if _tex == null:
		_tex = Illustrations.ready_texture(pic_id)
	if _tex != null:
		set_process(false)
		queue_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_relayout()

## The labels' font size: 17 on a computer; on a phone at least 12.5 CSS px.
func label_font_size() -> int:
	if UIStyle.finger <= UIStyle.TOUCH:
		return 17
	var css := maxf(UIStyle.css_per_px(get_viewport()), 0.01)
	return int(maxf(17.0, ceilf(12.5 / css)))

## Where the picture is drawn: as big as fits, its own shape, centred.
func image_rect() -> Rect2:
	var aspect := 1.6
	if _tex != null and _tex.get_height() > 0:
		aspect = float(_tex.get_width()) / float(_tex.get_height())
	var w := minf(size.x, size.y * aspect)
	var h := w / aspect
	return Rect2(((size - Vector2(w, h)) * 0.5).floor(), Vector2(w, h))

## The words on each label point as shown now ("?" for the hidden one).
func shown_labels() -> Dictionary:
	var out := {}
	for k in Illustrations.anchors(pic_id):
		out[k] = "?" if k == hidden_key else Illustrations.label(pic_id, k, level)
	return out

## Each label's chip in this control's coordinates.
func chip_rects() -> Dictionary:
	_layout()
	return _chips.duplicate()

# ------------------------------------------------------------------ placing the chips
func _layout() -> void:
	if _laid == size:
		return
	_laid = size
	_chips.clear()
	_lines.clear()
	_points.clear()
	var img := image_rect()
	if img.size.x < 60.0 or img.size.y < 40.0:
		return
	_fs = label_font_size()
	var font := UIStyle.font("heavy")
	_pad = Vector2(roundf(_fs * 0.6), roundf(_fs * 0.28))
	var line_h := font.get_height(_fs)
	var inner := img.grow(-4.0)
	var anchors := Illustrations.anchors(pic_id)
	for k in anchors:
		_points[k] = img.position + (anchors[k] as Vector2) * img.size
	var keys: Array = _points.keys()
	keys.sort_custom(func(a, b): return _points[a].y < _points[b].y if _points[a].y != _points[b].y else _points[a].x < _points[b].x)
	var dots: Array = []
	for k in keys:
		dots.append(Rect2(_points[k] - Vector2(DOT + 4.0, DOT + 4.0), Vector2(DOT + 4.0, DOT + 4.0) * 2.0))
	var placed: Array = []
	var leaders: Array = []   # [anchor point, chip] of the placed chips: their leader lines
	var shown := shown_labels()
	for k in keys:
		var lines := _wrap(String(shown[k]), font, maxf(inner.size.x * 0.55, _fs * 5.0))   # one line where it fits: low chips place easier
		var w := 0.0
		for l in lines:
			w = maxf(w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs).x)
		var sz := Vector2(ceilf(w + _pad.x * 2.0), ceilf(line_h * lines.size() + _pad.y * 2.0)).min(inner.size)
		var r := _place(_points[k], sz, inner, placed, leaders, dots)
		placed.append(r)
		leaders.append([_points[k], r])
		_chips[k] = r
		_lines[k] = lines

## The best free spot for a chip of `sz` near its point `p`: around the point first (eight ways, three
## distances), then anywhere on the picture, nearest first. Overlapping another chip costs the most,
## then covering a label point or crossing a leader line, the distance from the point least.
func _place(p: Vector2, sz: Vector2, inner: Rect2, placed: Array, lines: Array, dots: Array) -> Rect2:
	var best := Rect2(p - sz * 0.5, sz)
	var best_score := INF
	var cands: Array = []
	for dist in [_fs * 0.9, _fs * 2.2, _fs * 4.0]:
		for d in [Vector2(0, -1), Vector2(1, -1), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1), Vector2(-1, 1), Vector2(-1, 0), Vector2(-1, -1)]:
			var c: Vector2 = p + Vector2(d.x * (sz.x * 0.5 + dist), d.y * (sz.y * 0.5 + dist))
			cands.append(Rect2(c - sz * 0.5, sz))
	for pass_i in 2:
		for r0 in cands:
			var r := _clamp(r0, inner)
			var score := _cost(r, p, placed, lines, dots)
			if score < best_score:
				best_score = score
				best = r
		if best_score < 1000.0:   # no chip overlapped: done
			break
		cands.clear()   # crowded: try the whole picture on a grid
		var step := Vector2(maxf(sz.x / 3.0, 8.0), maxf(sz.y / 2.0, 8.0))
		var y := inner.position.y
		while y <= inner.end.y - sz.y + 0.5:
			var x := inner.position.x
			while x <= inner.end.x - sz.x + 0.5:
				cands.append(Rect2(Vector2(x, y), sz))
				x += step.x
			y += step.y
	return best

func _cost(r: Rect2, p: Vector2, placed: Array, lines: Array, dots: Array) -> float:
	var score := r.get_center().distance_to(p) * 0.5
	var g := r.grow(CHIP_GAP)
	for o in placed:
		var ov: Rect2 = g.intersection(o)
		if ov.has_area():
			score += 1000.0 + ov.get_area()
	for o in dots:
		var ov: Rect2 = r.intersection(o)
		if ov.has_area():
			score += 300.0 + ov.get_area() * 0.5
	var q := _attach(p, r)
	for l in lines:   # this chip's line through another chip, or another chip's line through this one
		if _crosses(p, q, l[1]) or _crosses(l[0], _attach(l[0], l[1]), r):
			score += 250.0
	return score

## Where a leader line from `p` meets the chip `r` (its nearest point).
static func _attach(p: Vector2, r: Rect2) -> Vector2:
	return Vector2(clampf(p.x, r.position.x, r.end.x), clampf(p.y, r.position.y, r.end.y))

static func _crosses(a: Vector2, b: Vector2, r: Rect2) -> bool:
	if a.distance_to(b) < DOT:
		return false
	for i in range(1, 12):
		if r.has_point(a.lerp(b, i / 12.0)):
			return true
	return false

static func _clamp(r: Rect2, inner: Rect2) -> Rect2:
	var pos := r.position
	pos.x = clampf(pos.x, inner.position.x, maxf(inner.position.x, inner.end.x - r.size.x))
	pos.y = clampf(pos.y, inner.position.y, maxf(inner.position.y, inner.end.y - r.size.y))
	return Rect2(pos.round(), r.size)

## One line, or two split at the space nearest the middle when it is too wide.
func _wrap(t: String, font: Font, max_w: float) -> Array:
	if font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs).x <= max_w or t.length() < 4:
		return [t]
	var mid := t.length() / 2
	var cut := -1
	for i in t.length():
		if t[i] == " " and (cut < 0 or absi(i - mid) < absi(cut - mid)):
			cut = i
	if cut <= 0:
		return [t.substr(0, mid), t.substr(mid)]
	return [t.substr(0, cut), t.substr(cut + 1)]

# ------------------------------------------------------------------ drawing
func _draw() -> void:
	_layout()
	var img := image_rect()
	if img.size.x < 4.0:
		return
	if _tex != null:
		draw_texture_rect(_tex, img, false)
	else:
		draw_rect(img, Color(UIStyle.PANEL, 0.95))
		var f := UIStyle.font("body")
		draw_string(f, Vector2(img.position.x, img.get_center().y), "그림을 불러오는 중…", HORIZONTAL_ALIGNMENT_CENTER, img.size.x, 18, UIStyle.MUTED)
	draw_rect(img, Color(UIStyle.GREEN, 0.55), false, 2.0)
	var font := UIStyle.font("heavy")
	var asc := font.get_ascent(_fs)
	var line_h := font.get_height(_fs)
	for k in _chips:
		var p: Vector2 = _points[k]
		var r: Rect2 = _chips[k]
		var hid: bool = k == hidden_key
		var col := UIStyle.HIGHLIGHT if hid else UIStyle.PRIMARY
		var q := _attach(p, r)
		if q.distance_to(p) > DOT:
			draw_line(p, q, Color(0, 0, 0, 0.7), 5.0, true)
			draw_line(p, q, col, 2.5, true)
		draw_circle(p, DOT + 2.5, Color(0, 0, 0, 0.75))
		draw_circle(p, DOT, col)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(UIStyle.HIGHLIGHT, 0.95) if hid else Color(UIStyle.BG, 0.88)
		sb.border_color = col
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(int(minf(12.0, r.size.y * 0.5)))
		sb.anti_aliasing = true
		draw_style_box(sb, r)
		var lines: Array = _lines[k]
		for i in lines.size():
			var y := r.position.y + _pad.y + asc + i * line_h
			draw_string(font, Vector2(r.position.x, y), lines[i], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, _fs, UIStyle.BG if hid else UIStyle.TEXT)
