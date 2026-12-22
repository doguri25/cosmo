class_name HelpPanel
extends CanvasLayer
## Controls overlay (spec v3.1 §5). H, Esc or the close button closes it; while it is open the world
## ignores input (world.ui_open). v4.8 (U6): what the player uses, and only that — on a touch screen a
## drawing of the screen with its controls numbered and explained, on a computer the keys in three
## groups (이동 · 장비 · 메뉴).

## [key, what it does] by group. (KEYS: all of the keys used while exploring, one list.)
const GROUPS := [
	["이동", "walk", UIStyle.PRIMARY, [
		["WASD", "걷기"], ["Shift", "달리기"], ["Space", "점프 · 공중에서 누르고 있으면 로켓 슈트"],
		["← → ↑ ↓", "둘러보기 · 마우스 오른쪽 버튼으로 끌어도 돼요"], ["C", "마우스로 바로 둘러보기 켜기 · 끄기"],
		["아래를 보며 W", "물속에서 잠수 · 위를 보며 W는 떠오르기"]]],
	["장비", "use", UIStyle.GREEN, [
		["왼쪽 클릭 · Q", "장비 쓰기 · 누르고 있어요"], ["1 2 3", "스캐너 · 포획기 · 레이저"],
		["E", "상호작용 · 탐사정, 동굴, 사람 앞에서"], ["F", "손전등"], ["R", "보급 · 탐사정 옆에서"]]],
	["메뉴", "terminal", UIStyle.VIOLET, [
		["M", "지도"], ["T · Tab", "터미널"], ["O", "설정"], ["H", "조작법 · 이 화면"], ["Esc", "메뉴 닫기"],
		["U", "화면 정보 바꾸기 · 기본, 최소, 숨김"], ["I", "상태 정보 8초 동안 펼치기"],
		["Q · E", "터미널에서 탭 바꾸기"], ["↑ ↓ · Enter", "고르기 · 누르기"], ["1 ~ 4", "퀴즈와 비석 문제의 답"]]],
]
## The touch controls: [glyph, name, what it does], numbered as in the drawing.
const TOUCH := [
	["joystick", "걷기", "화면 왼쪽을 누른 채 밀어요. 많이 밀수록 빨리 걸어요."],
	["look", "둘러보기", "화면 오른쪽을 손가락으로 밀어요."],
	["use", "사용", "고른 장비를 써요. 누르고 있어요."],
	["hand", "상호", "탐사정, 동굴, 사람 앞에 서면 밝아져요. 그때 눌러요."],
	["jump", "점프", "공중에서 누르고 있으면 로켓 슈트, 물속에서는 떠올라요."],
	["scan", "장비", "톡 눌러 스캐너, 포획기, 레이저를 바꿔요."],
	["map", "메뉴", "지도, 터미널, 손전등, 조작법, 설정이 들어 있어요."],
	["star", "상태판", "톡 누르면 중력과 온도 같은 자세한 정보가 나와요."],
]

static var KEYS: Array = GROUPS[0][3] + GROUPS[1][3] + GROUPS[2][3]

var world: Node = null
var _panel: PanelContainer
var _scroll: ScrollContainer
var _body: BoxContainer
var _picture: Picture

func _ready() -> void:
	layer = 21
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.94)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_build()
	Events.open_help.connect(open)
	get_viewport().size_changed.connect(_build)
	GameState.text_size_changed.connect(_build)

func _build() -> void:
	if _panel != null:
		remove_child(_panel)
		_panel.queue_free()
	var sz := get_viewport().get_visible_rect().size
	var touch := InputMode.by_touch()
	_panel = PanelContainer.new()
	var sb := UIStyle.panel(0.97)
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_panel.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	head.add_child(UIGlyph.make("help", UIStyle.fs(30), UIStyle.PRIMARY))
	var title := UIStyle.label("조작법", 28, UIStyle.TEXT, "heavy")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(title)
	if not touch:
		var hint := UIStyle.label("Esc 닫기", 17, UIStyle.MUTED)
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(hint)
	var close := UIKit.close_button(close_panel)
	close.focus_mode = Control.FOCUS_NONE
	head.add_child(close)
	v.add_child(head)
	# v4.4: the list scrolls when it is taller than the screen (a phone in landscape, finger-sized
	# close button)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	UIStyle.touch_scroll(_scroll)
	v.add_child(_scroll)
	var room := Vector2(minf(sz.x - 24.0, 1240.0), sz.y - 24.0)
	var inner := room - sb.get_minimum_size() - Vector2(0, head.get_combined_minimum_size().y + 12.0)
	_body = BoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 18)
	if touch:
		_fill_touch(inner, sz.x >= sz.y * 1.25)
	else:
		_fill_keys(inner)
	_scroll.add_child(_body)
	_panel.size = Vector2.ZERO
	_place.call_deferred()   # (wrapped words know their height after one layout)
	_place()

## The panel in the middle, as tall as its list or as the screen leaves room for (then it scrolls).
func _place() -> void:
	if _panel == null or not is_inside_tree():
		return
	var sz := get_viewport().get_visible_rect().size
	var w := minf(sz.x - 24.0, 1240.0)
	_scroll.custom_minimum_size.y = 0.0
	var rest := _panel.get_combined_minimum_size().y
	_panel.size = Vector2(w, minf(sz.y - 24.0, rest + _body.get_combined_minimum_size().y + 4.0))
	_panel.position = ((sz - _panel.size) * 0.5).round()

# ------------------------------------------------------------------ a touch screen
## The drawing beside the list on a wide screen (it stays while the list moves), else over it.
func _fill_touch(room: Vector2, side: bool) -> void:
	_picture = Picture.new(side)
	_body.vertical = not side
	if side:
		_picture.custom_minimum_size = Vector2(room.x * 0.46, minf(room.y, room.x * 0.46 * 0.52))
		_picture.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	else:
		_picture.custom_minimum_size = Vector2(minf(room.x, 640.0), minf(room.x, 640.0) * 0.62)
		_picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_body.add_child(_picture)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 12)
	_body.add_child(list)
	for i in TOUCH.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		row.add_child(Number.new(i + 1))
		row.add_child(UIGlyph.make(TOUCH[i][0], UIStyle.fs(26), UIStyle.PRIMARY))
		var w := VBoxContainer.new()
		w.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		w.add_theme_constant_override("separation", 0)
		w.add_child(UIStyle.label(TOUCH[i][1], 19, UIStyle.TEXT, "heavy"))
		w.add_child(UIStyle.para(TOUCH[i][2], 17, UIStyle.TEXT))
		row.add_child(w)
		list.add_child(row)

## A number in a disc: the same in the drawing and in the list.
class Number extends Control:
	var n := 0

	func _init(i: int) -> void:
		n = i
		var px := UIStyle.fs(18) * 1.6
		custom_minimum_size = Vector2(px, px)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		HelpPanel.draw_number(self, size * 0.5, size.x * 0.5, n)

static func draw_number(on: CanvasItem, at: Vector2, r: float, n: int) -> void:
	on.draw_circle(at, r, UIStyle.BG)
	on.draw_circle(at, r - 1.5, UIStyle.HIGHLIGHT)
	var font := UIStyle.font("heavy")
	var fs := int(r * 1.25)
	var w := font.get_string_size(str(n), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	on.draw_string(font, at + Vector2(-w * 0.5, (font.get_ascent(fs) - font.get_descent(fs)) * 0.5), str(n), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UIStyle.BG)

## The screen as the player holds it, with every control in its place and its number.
class Picture extends Control:
	func _init(_side: bool) -> void:
		name = "TouchPicture"
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_style_box(_box(Color("#17263a"), UIStyle.MUTED, size.y * 0.09, 4), r)
		var s := r.grow(-size.y * 0.055)   # the glass
		draw_style_box(_box(Color("#23384f"), Color(UIStyle.PRIMARY, 0.35), size.y * 0.05, 1), s)
		var hill := PackedVector2Array()   # a horizon: a world behind the controls
		for i in 13:
			var x := i / 12.0
			hill.append(s.position + Vector2(s.size.x * x, s.size.y * (0.52 + 0.06 * sin(x * 9.0) + 0.03 * sin(x * 23.0))))
		hill.append(s.end - Vector2(2, 2))
		hill.append(Vector2(s.position.x + 2, s.end.y - 2))
		draw_colored_polygon(hill, Color("#1b4a4a"))
		var u := s.size.y / 100.0
		var nr := maxf(6.5 * u, UIStyle.fs(15) * 0.72)
		var at := func(x: float, y: float) -> Vector2:   # (from the left / right edge for x < 0, in hundredths of the height)
			return Vector2(s.end.x + x * u if x < 0.0 else s.position.x + x * u, s.position.y + y * u)
		# 1: the walking thumb
		var j: Vector2 = at.call(26.0, 72.0)
		draw_circle(j, 17.0 * u, Color(UIStyle.TEXT, 0.16))
		draw_arc(j, 17.0 * u, 0, TAU, 48, UIStyle.TEXT, 1.2 * u, true)
		draw_circle(j + Vector2(5, -5) * u, 8.0 * u, UIStyle.PRIMARY)
		HelpPanel.draw_number(self, j + Vector2(-17, -17) * u, nr, 1)
		# 2: a swipe on the right half
		var m := Vector2(s.position.x + s.size.x * 0.6, s.position.y + 40.0 * u)
		draw_line(m - Vector2(14, 0) * u, m + Vector2(14, 0) * u, UIStyle.TEXT, 1.4 * u, true)
		for d in [-1.0, 1.0]:
			draw_polyline(PackedVector2Array([m + Vector2(9.0 * d, -5) * u, m + Vector2(15.0 * d, 0) * u, m + Vector2(9.0 * d, 5) * u]), UIStyle.TEXT, 1.4 * u, true)
		_icon("hand", m + Vector2(0, 11) * u, 14.0 * u, UIStyle.TEXT)
		HelpPanel.draw_number(self, m + Vector2(0, -12) * u, nr, 2)
		# 3 4 5: the column of buttons
		var cols := [UIStyle.GREEN, UIStyle.HIGHLIGHT, UIStyle.PRIMARY]
		for i in 3:
			var b := Rect2(at.call(-27.0, 36.0 + i * 20.5), Vector2(23.0, 18.0) * u)
			draw_style_box(_box(Color(cols[i], 0.4), cols[i], 2.0 * u, maxi(1, int(u * 0.8))), b)
			_icon(TOUCH[2 + i][0], b.get_center(), 13.0 * u, UIStyle.TEXT)
			HelpPanel.draw_number(self, b.position + Vector2(-nr * 0.7, b.size.y * 0.5), nr, 3 + i)
		# 6: the tools
		var tx := s.get_center().x - 21.0 * u
		for i in 3:
			var b := Rect2(Vector2(tx + i * 14.5 * u, s.end.y - 19.0 * u), Vector2(13.0, 15.0) * u)
			draw_style_box(_box(Color(UIStyle.PRIMARY, 0.7) if i == 0 else Color(UIStyle.PANEL, 0.9), UIStyle.PRIMARY, 2.0 * u, 1), b)
			if i == 0:
				_icon("scan", b.get_center(), 10.0 * u, UIStyle.BG)
		HelpPanel.draw_number(self, Vector2(tx + 21.0 * u, s.end.y - 24.0 * u), nr, 6)
		# 7: the menu button, under the radar
		draw_circle(at.call(-15.0, 13.0), 9.0 * u, Color(UIStyle.PANEL, 0.9))
		draw_arc(at.call(-15.0, 13.0), 9.0 * u, 0, TAU, 32, UIStyle.PRIMARY, 0.9 * u, true)
		var mb := Rect2(at.call(-24.0, 24.0), Vector2(18.0, 9.5) * u)
		draw_style_box(_box(Color(UIStyle.PRIMARY, 0.3), UIStyle.PRIMARY, 2.0 * u, 1), mb)
		for i in 3:
			draw_line(mb.get_center() + Vector2(-4, (i - 1) * 2.4) * u, mb.get_center() + Vector2(4, (i - 1) * 2.4) * u, UIStyle.TEXT, 0.9 * u)
		HelpPanel.draw_number(self, mb.position + Vector2(-nr * 0.7, mb.size.y * 0.5), nr, 7)
		# 8: the status panel
		var st := Rect2(at.call(5.0, 5.0), Vector2(44.0, 17.0) * u)
		draw_style_box(_box(Color(UIStyle.PANEL, 0.92), UIStyle.PRIMARY, 2.0 * u, 1), st)
		draw_line(st.position + Vector2(4, 6) * u, st.position + Vector2(38, 6) * u, UIStyle.PRIMARY, 2.0 * u)
		draw_line(st.position + Vector2(4, 11.5) * u, st.position + Vector2(33, 11.5) * u, UIStyle.VIOLET, 2.0 * u)
		HelpPanel.draw_number(self, Vector2(st.end.x, st.get_center().y), nr, 8)

	func _icon(glyph: String, at: Vector2, px: float, col: Color) -> void:
		draw_texture_rect(UIGlyph.tex(glyph, px), Rect2(at - Vector2(px, px) * 0.5, Vector2(px, px)), false, col)

	static func _box(fill: Color, border: Color, radius: float, bw: int) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill
		sb.border_color = border
		sb.set_border_width_all(bw)
		sb.set_corner_radius_all(int(radius))
		return sb

# ------------------------------------------------------------------ a computer
## Three groups side by side where they fit, else one under another.
func _fill_keys(room: Vector2) -> void:
	var cols := clampi(int(room.x / (360.0 * UIStyle.fs(18) / 18.0)), 1, 3)
	_body.vertical = cols < 3
	for g in GROUPS:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UIStyle.panel(0.85, g[2]))
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.add_child(card)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 10)
		card.add_child(v)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		h.add_child(UIGlyph.make(g[1], UIStyle.fs(24), g[2]))
		h.add_child(UIStyle.label(g[0], 22, g[2], "heavy"))
		v.add_child(h)
		for r in g[3]:
			v.add_child(_key_row(r[0], r[1], cols >= 3))

## The key on a cap, what it does beside it (`narrow`: under it).
func _key_row(key: String, what: String, narrow: bool) -> Control:
	var row: BoxContainer = VBoxContainer.new() if narrow and key.length() > 9 else HBoxContainer.new()
	row.add_theme_constant_override("separation", 2 if row is VBoxContainer else 12)
	var cap := UIStyle.label(key, 17, UIStyle.TEXT, "heavy")
	var sb := UIStyle.slant(Color(UIStyle.TEXT, 0.1), Color(UIStyle.TEXT, 0.45), 1, 10.0, 3.0)
	sb.skew = Vector2.ZERO
	sb.set_corner_radius_all(5)
	cap.add_theme_stylebox_override("normal", sb)
	cap.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cap.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(cap)
	var l := UIStyle.para(what, 17, UIStyle.TEXT)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	return row

func open() -> void:
	visible = true
	_build()   # (a finger may have played since)
	if world:
		world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	WebHooks.mark("help", "open")

func close_panel() -> void:
	visible = false
	WebHooks.mark("help", "closed")
	if world:
		world.ui_open = false

func _unhandled_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey and event.pressed):
		return
	if event.physical_keycode in [KEY_UP, KEY_DOWN]:   # a list taller than the screen
		_scroll.scroll_vertical += 60 if event.physical_keycode == KEY_DOWN else -60
		get_viewport().set_input_as_handled()
	elif not event.echo and event.physical_keycode in [KEY_H, KEY_ESCAPE]:
		close_panel()
		get_viewport().set_input_as_handled()
