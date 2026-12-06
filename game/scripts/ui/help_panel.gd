class_name HelpPanel
extends CanvasLayer
## Controls overlay (spec v3.1 §5): every key on one screen. H, Esc or the close button
## closes it; while it is open the world ignores input (world.ui_open).

const KEYS := [
	["WASD", "이동"], ["← → ↑ ↓", "시점 돌리기 (마우스 오른쪽 버튼 드래그도 가능)"],
	["C", "마우스 시점 고정 / 풀기"], ["왼쪽 클릭 · Q", "장비 사용 (누르고 있기)"],
	["1 2 3", "스캐너 · 포획기 · 레이저"], ["Space", "점프 · 공중에서 누르고 있으면 로켓 슈트"],
	["아래를 보며 W", "물속에서 잠수 (위를 보며 W는 위로)"], ["Shift", "질주"], ["E", "상호작용 (탐사정·동굴·NPC)"], ["F", "손전등"], ["M", "지도"],
	["T · Tab", "터미널"], ["R", "보급 (탐사정 근처)"], ["H", "조작법 (이 화면)"], ["Esc", "메뉴 닫기"],
	["U", "HUD 모드 바꾸기 (기본 → 최소 → 숨김)"], ["I", "상태 정보 펼치기 (8초)"],
]
const MENU_KEYS := [["Q · E", "터미널 탭 바꾸기"], ["↑ ↓ · Enter", "버튼 고르기 · 누르기"], ["1 ~ 4", "퀴즈·오벨리스크 답"], ["Enter", "다음 문제 · 사망 화면에서 다시 시작"]]
const TOUCH := "휴대폰: 왼쪽 조이스틱으로 이동, 화면 오른쪽을 끌어 시점, 버튼으로 점프·사용·상호작용. '메뉴' 버튼: 지도·터미널·손전등·조작·HUD 모드. 상태판을 누르면 자세한 정보"

var world: Node = null
var _panel: PanelContainer
var _scroll: ScrollContainer
var _body: VBoxContainer

func _ready() -> void:
	layer = 21
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.8)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIStyle.panel(0.97))
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_panel.add_child(v)
	var head := HBoxContainer.new()
	head.add_child(UIStyle.plate("CONTROLS", UIStyle.PRIMARY, 22, "display"))
	var title := UIStyle.label("조작법", 26, UIStyle.TEXT, "heavy")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := UIStyle.style_button(Button.new(), UIStyle.ACCENT)
	var handheld := InputMode.is_mobile_device()
	close.text = "닫기" if handheld else "닫기 H"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_panel)
	head.add_child(close)
	v.add_child(head)
	# v4.4: the list scrolls when it is taller than the screen (a phone in landscape, finger-sized
	# close button), and a phone or tablet reads its touch controls first
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	UIStyle.touch_scroll(_scroll)
	v.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	_scroll.add_child(_body)
	var t := UIStyle.para(TOUCH, 18 if handheld else 16, UIStyle.HIGHLIGHT if handheld else UIStyle.MUTED)
	t.custom_minimum_size.x = 560
	if handheld:
		_body.add_child(t)
	_body.add_child(_grid(KEYS))
	_body.add_child(UIStyle.kicker("메뉴 안에서", UIStyle.GREEN))
	_body.add_child(_grid(MENU_KEYS))
	if not handheld:
		_body.add_child(t)
	Events.open_help.connect(open)
	get_viewport().size_changed.connect(_fit)
	_fit()

## The list as tall as it is, or as the screen leaves room for (then it scrolls).
func _fit() -> void:
	var sz := get_viewport().get_visible_rect().size
	var sb: StyleBox = _panel.get_theme_stylebox("panel")
	var head_h: float = _panel.get_child(0).get_child(0).get_combined_minimum_size().y
	var room := sz.y - 32.0 - sb.get_minimum_size().y - head_h - 10.0
	var want := _body.get_combined_minimum_size()
	_scroll.custom_minimum_size = Vector2(want.x, minf(want.y, maxf(120.0, room)))
	var ps := _panel.get_combined_minimum_size()   # centred at its new size
	_panel.offset_left = -ps.x * 0.5
	_panel.offset_right = ps.x * 0.5
	_panel.offset_top = -ps.y * 0.5
	_panel.offset_bottom = ps.y * 0.5

func _grid(rows: Array) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 6)
	for r in rows:
		g.add_child(UIStyle.label(r[0], 18, UIStyle.HIGHLIGHT, "heavy"))
		g.add_child(UIStyle.label(r[1], 17, UIStyle.TEXT))
	return g

func open() -> void:
	visible = true
	_fit()
	if world:
		world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func close_panel() -> void:
	visible = false
	if world:
		world.ui_open = false

func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and not event.echo \
			and (event.physical_keycode == KEY_H or event.physical_keycode == KEY_ESCAPE):
		close_panel()
		get_viewport().set_input_as_handled()
