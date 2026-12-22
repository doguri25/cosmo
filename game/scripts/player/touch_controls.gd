extends CanvasLayer
## Mobile controls: floating joystick (a finger that lands on the left half of the game view),
## drag-to-look (one that lands on the right half), and the buttons 사용 / 상호 / 점프. Shown only
## on touch devices, after the first real touch (touch-screen laptops keep mouse play).
## v4.4 (B1):
## - Each finger is followed by its index: moving, looking and pressing work at the same time, and a
##   finger keeps its job when it crosses the middle of the screen.
## - A touch that lands on any control (these buttons, the HUD's menu buttons and hotbar, an open
##   menu) belongs to that control and never becomes the joystick or the view finger: the GUI takes
##   it before _unhandled_input. A finger that starts on 사용 aims while it slides (hold to fire,
##   slide to aim); 상호 and 점프 never turn the view.
## - A menu, a pause (story dialogue), death, a lost focus (the browser may never send the lift) and a
##   size or orientation change let go of every finger and held button.
## - Phones and tablets show the buttons from the start (InputMode.is_mobile_device); touch-screen
##   laptops still wait for the first touch.
## - The HUD places the buttons clear of its panels (HUD.attach_touch / layout()); each is at least
##   UIStyle.TOUCH_CSS CSS px on the screen.
## v4.8 (U4): every button has its icon over its name; 상호 lights up and takes the name of what stands
## there (set_prompt); a faint ring at the lower left shows where the walking thumb goes.

const RADIUS := 90.0
const LOOK := 0.0055               # radians per logical px of drag
const DESIGN := Vector2(118, 74)   # the button's size where that is big enough on the screen
const GAP := 10.0
const MARGIN := 16.0
const SPECS := [["사용", "use", UIStyle.GREEN, "use"], ["상호", "interact", UIStyle.AMBER, "hand"], ["점프", "jump", UIStyle.CYAN, "jump"]]
const REST_R := 62.0               # the ring at rest (smaller than the stick under a thumb)
## What 상호 is called where it does something: [a word of the world's prompt, name, icon], first match.
const THINGS := [["탐사정", "탐사정", "pod"], ["진입", "동굴", "cave"], ["나가기", "나가기", "back"], ["오벨리스크", "비석", "look"],
	["정비소", "정비소", "wrench"], ["분석소", "분석소", "look"], ["상점", "상점", "bag"], ["임무", "대화", "talk"],
	["이야기", "대화", "talk"], ["대화", "대화", "talk"], ["실험", "실험", "look"]]

var world: Node = null
var buttons := {}                  # act -> Button
var hud: Node = null               # the HUD that places the buttons (attach_touch)
var _move_id := -1
var _look_id := -1
var _origin := Vector2.ZERO
var _knob := Vector2.ZERO
var _last_look := Vector2.ZERO
var _use_fingers := {}             # v4.5.2: index -> last spot on the canvas of each finger on 사용, in press order
var _held := {}                    # act -> true while its button is down
var _pad: Control
var _prompt := ""                  # the world's prompt 상호 is named by now
var _rest := Vector2.ZERO          # the middle of the resting ring

func _ready() -> void:
	layer = 9
	visible = false   # shown after the first real touch (touch-screen laptops keep mouse play)
	_pad = Control.new()
	_pad.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad.draw.connect(_draw_pad)
	add_child(_pad)
	for spec in SPECS:
		var b := UIStyle.style_button(Button.new(), spec[2])
		var act: String = spec[1]
		b.name = act
		b.text = spec[0]
		for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:   # the button's height is the icon's and the name's
			var sb: StyleBox = b.get_theme_stylebox(st)
			sb.content_margin_top = 2.0
			sb.content_margin_bottom = 2.0
			sb.content_margin_left = 4.0
			sb.content_margin_right = 4.0
		UIGlyph.over_button(b, spec[3], 40.0)
		b.custom_minimum_size = DESIGN
		b.size = DESIGN
		b.add_theme_font_size_override("font_size", 20)
		b.focus_mode = Control.FOCUS_NONE
		b.button_down.connect(func(): _button(act, true))
		if act == "use":   # v4.5.2 (D5): held while any finger is on it
			b.button_up.connect(func(): if _use_fingers.is_empty(): _button(act, false))
			b.gui_input.connect(_aim)
		else:
			b.button_up.connect(func(): _button(act, false))
		add_child(b)
		buttons[act] = b
	Events.interact_prompt.connect(set_prompt)
	get_viewport().size_changed.connect(_on_resize)
	_on_resize()
	if InputMode.is_mobile_device():   # v4.4: a phone or tablet shows them at once (a laptop waits for a touch)
		show_controls.call_deferred()

## The size of a button on this screen: DESIGN, or bigger where that is under UIStyle.TOUCH_CSS.
static func button_size(vp: Viewport) -> Vector2:
	return Vector2(UIStyle.touch_px(vp, DESIGN.x), UIStyle.touch_px(vp, DESIGN.y))

## Where the buttons go: the first of these that stays clear of what is above it, at the right edge.
## Landscape (the radar column's foot): one column (사용, 상호, 점프 top-down) under the radar with its
## full map (`col_top`); two rows (상호 over 점프, 사용 left of 점프); one row of three (`top`: the radar
## with its smallest map, a Galaxy Z Fold outer screen in landscape). Portrait: a column, then two rows,
## above the hotbar and below the panels and the alert strip (`top`); else (v4.4 review I2: near-square
## screens such as foldables and split views) a column in the bottom corner beside the hotbar, under
## the radar alone (`side_top`). None fits: the last. -> {act: Rect2, "bounds": Rect2, "shape": String}
static func layout(sz: Vector2, portrait: bool, btn: Vector2, top: float, hotbar_top: float, col_top: float = -1.0, side_top: float = -1.0) -> Dictionary:
	var floor_y := sz.y - MARGIN
	var tries: Array = []   # [shape, bottom, highest top it may reach]
	if portrait:
		tries = [["column", hotbar_top - 12.0, top], ["rows", hotbar_top - 12.0, top], ["column", floor_y, side_top if side_top >= 0.0 else top]]
	else:
		tries = [["column", floor_y, col_top if col_top >= 0.0 else top], ["rows", floor_y, top], ["row", floor_y, top]]
	var pick: Array = tries[tries.size() - 1]
	for t in tries:
		if t[1] - _height(t[0], btn) >= t[2]:
			pick = t
			break
	var out := _place(pick[0], sz.x - MARGIN, pick[1], btn)
	var bounds: Rect2 = out["jump"]
	for k in ["use", "interact"]:
		bounds = bounds.merge(out[k])
	out["bounds"] = bounds
	out["shape"] = pick[0]
	return out

static func _height(shape: String, btn: Vector2) -> float:
	return {"column": btn.y * 3.0 + GAP * 2.0, "rows": btn.y * 2.0 + GAP, "row": btn.y}[shape]

## The buttons of a shape whose right edge is `right` and bottom `bottom`.
static func _place(shape: String, right: float, bottom: float, btn: Vector2) -> Dictionary:
	var x := right - btn.x
	var out := {}
	match shape:
		"column":
			var y := bottom - _height("column", btn)
			for i in 3:
				out[SPECS[i][1]] = Rect2(x, y + i * (btn.y + GAP), btn.x, btn.y)
		"rows":
			out["jump"] = Rect2(x, bottom - btn.y, btn.x, btn.y)
			out["use"] = Rect2(x - GAP - btn.x, bottom - btn.y, btn.x, btn.y)
			out["interact"] = Rect2(x, bottom - 2.0 * btn.y - GAP, btn.x, btn.y)
		_:   # one row: 사용 · 상호 · 점프
			for i in 3:
				out[SPECS[i][1]] = Rect2(right - (3 - i) * btn.x - (2 - i) * GAP, bottom - btn.y, btn.x, btn.y)
	return out

## Puts the buttons where `rects` says (from layout()).
func place(rects: Dictionary) -> void:
	for act in buttons:
		var b: Button = buttons[act]
		var r: Rect2 = rects[act]
		var big := clampf(r.size.y / DESIGN.y, 1.0, 1.5)
		b.add_theme_font_size_override("font_size", int(roundf(20.0 * big * (1.0 + (UIStyle.text_scale - 1.0) * 0.5))))   # larger words: as far as the button holds them
		UIGlyph.over_button(b, b.get_meta("glyph"), floorf(r.size.y - 6.0 - b.get_theme_font("font").get_height(b.get_theme_font_size("font_size"))))
		b.custom_minimum_size = r.size   # (after the icon and the words shrank: a button is never smaller than those)
		b.position = r.position
		b.size = r.size

## v4.8 U4: 상호 lights up and is called what it does here ("E · 탐사정 …" -> 탐사정); "" lets it rest.
## (The world says its prompt every frame: only a new one changes anything.)
func set_prompt(t: String) -> void:
	if t == _prompt:
		return
	_prompt = t
	var b: Button = buttons["interact"]
	var is_on := t != ""
	var thing := thing_of(t) if is_on else ["", SPECS[1][0], SPECS[1][3]]
	b.text = thing[1]
	UIGlyph.over_button(b, thing[2], b.get_meta("glyph_px"))
	var sb := b.get_theme_stylebox("normal") as StyleBoxFlat
	sb.bg_color = Color(UIStyle.AMBER, 0.62 if is_on else 0.14)
	sb.border_color = UIStyle.HIGHLIGHT if is_on else Color(UIStyle.AMBER, 0.75)

static func thing_of(prompt: String) -> Array:
	for th in THINGS:
		if prompt.contains(th[0]):
			return th
	return ["", "조사", "look"]

## Where the ring rests: the lower left corner, or over the tool bar where that reaches the corner.
func set_rest(sz: Vector2, tools: Rect2) -> void:
	var r := REST_R
	_rest = Vector2(MARGIN + r, sz.y - MARGIN - r)
	if Rect2(_rest - Vector2(r, r), Vector2(r, r) * 2.0).grow(4.0).intersects(tools):
		_rest.y = tools.position.y - 12.0 - r
	_pad.queue_redraw()

func rest_rect() -> Rect2:
	return Rect2(_rest - Vector2(REST_R, REST_R), Vector2(REST_R, REST_R) * 2.0)

func shows_rest() -> bool:
	return _move_id == -1 and _rest != Vector2.ZERO

## The whole cluster on screen (the HUD keeps its panels out of it).
func bounds() -> Rect2:
	var r := Rect2()
	for b in buttons.values():
		r = (b as Button).get_rect() if r.size == Vector2.ZERO else r.merge((b as Button).get_rect())
	return r

func _on_resize() -> void:
	release_all()   # the phone turned or the window changed: the old finger spots mean nothing now
	if hud == null:   # no HUD to ask (tests): its default radar and hotbar
		var sz := get_viewport().get_visible_rect().size
		place(layout(sz, sz.y > sz.x, button_size(get_viewport()), 452.0, sz.y - 124.0))
		set_rest(sz, Rect2())

func show_controls() -> void:
	if visible:
		return
	visible = true
	InputMode.fingers = true
	if world != null and world.get("hud") != null and world.hud.has_method("attach_touch"):
		world.hud.attach_touch(self)

func _button(act: String, down: bool) -> void:
	if world == null:
		return
	_held[act] = down
	match act:
		"jump":
			if down:
				world.player.touch_jump = true
			world.player.touch_jump_held = down   # hold to fire the rocket suit
		"use":
			world.set_tool_active(down)
		"interact":
			if down:
				world.interact()

## Hold 사용 and slide to aim (the fingers belong to the button, the GUI sends their drags here).
## v4.5.1: only a finger that pressed 사용 aims (the GUI also sends here the drags of a finger with no
## control of its own that slides over the button, such as the walking thumb), and by how far it really
## moved since its last spot. Never by the drag's `relative`: the web build measures that from the last
## spot of whichever finger came in the same place of the browser's list of changed touches, so with a
## thumb on the joystick a twitch of the 사용 finger came as the gap between the two fingers.
## The spots are kept on the canvas, not in the button's own space: the HUD may move the button while it
## is held (a long hazard band re-lays the touch buttons out), and that must not count as a slide.
## v4.5.2 (D5): every finger on 사용 is kept. Godot's button lets go when the finger that pressed it
## lifts, even with another still on it: 사용 stays held until the last one lifts, and the latest finger
## still down aims (the one left takes over from its own spot).
func _aim(event: InputEvent) -> void:
	var at: Vector2 = (buttons["use"] as Control).get_global_transform_with_canvas() * event.position
	if event is InputEventScreenTouch:
		if event.pressed:
			_use_fingers.erase(event.index)   # to the end of the order
			_use_fingers[event.index] = at
		else:
			_lift_use(event.index)
	elif event is InputEventScreenDrag and _use_fingers.has(event.index):
		var d: Vector2 = at - _use_fingers[event.index]
		_use_fingers[event.index] = at
		if event.index == _use_fingers.keys().back() and _held.get("use", false) and _can_steer():
			var turn := GameState.look_by(d * LOOK, true)   # v4.8 U2: the settings
			world.player.add_look(turn.x, turn.y)

## A finger on 사용 lifted (or came down somewhere else: its lift was lost). The last one lets go of
## 사용 once the button itself is up (the button's own release comes before or after this one).
func _lift_use(index: int) -> void:
	if not _use_fingers.has(index):
		return
	_use_fingers.erase(index)
	if _use_fingers.is_empty() and _held.get("use", false) and not (buttons["use"] as BaseButton).button_pressed:
		_button("use", false)

## The world takes steering only with no menu open, no pause, alive.
func _can_steer() -> bool:
	if world == null or world.get("player") == null:
		return false
	if world.get("ui_open") == true or GameState.dead or not is_inside_tree() or get_tree().paused:
		return false
	return true

## Lets go of every finger and every held button.
func release_all() -> void:
	if _move_id != -1 and world != null and world.get("player") != null:
		world.player.input_move = Vector2.ZERO
	_move_id = -1
	_look_id = -1
	_use_fingers.clear()
	for act in _held.keys():
		if _held[act]:
			_button(act, false)
	if _pad != null:
		_pad.queue_redraw()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_PAUSED]:
		release_all()

func _process(_dt: float) -> void:
	if (_move_id != -1 or _look_id != -1 or _held.values().has(true)) and not _can_steer():
		release_all()

## v4.4 (B2): a story dialogue pauses the world, so the releases made meanwhile never arrive here: the
## director lets go of the stick, the view finger and the held buttons (release_all, and the player's
## pad and rocket hold even when no finger is known).
func release() -> void:
	release_all()
	if world != null and world.get("player") != null:
		world.player.input_move = Vector2.ZERO
		world.player.touch_jump_held = false

## Lifts and drags of the fingers this owns (whatever is under them now).
func _input(event: InputEvent) -> void:
	if world == null or world.get("player") == null:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			show_controls()
			# v4.5.2 (D3): the same index down again before its lift arrived starts afresh (on 사용 the
			# button takes it again; anywhere else it does not aim)
			_lift_use(event.index)
		elif event.index == _move_id:
			_move_id = -1
			world.player.input_move = Vector2.ZERO
			_pad.queue_redraw()
		elif event.index == _look_id:
			_look_id = -1
		if not event.pressed:   # lifted, on 사용 or off it
			_lift_use(event.index)
	elif event is InputEventScreenDrag:
		if event.index == _move_id:
			var d: Vector2 = event.position - _origin
			if d.length() > RADIUS:
				d = d.normalized() * RADIUS
			_knob = _origin + d
			if _can_steer():
				world.player.input_move = Vector2(d.x, -d.y) / RADIUS
			_pad.queue_redraw()
		elif event.index == _look_id:
			var dl: Vector2 = event.position - _last_look
			_last_look = event.position
			if _can_steer():
				var turn := GameState.look_by(dl * LOOK, true)
				world.player.add_look(turn.x, turn.y)

## A touch that no control took: the joystick on the left half, the view on the right half.
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventScreenTouch and event.pressed) or world == null or world.get("player") == null:
		return
	# the same index again before its lift arrived: that finger starts fresh
	if event.index == _move_id:
		_move_id = -1
		world.player.input_move = Vector2.ZERO
	if event.index == _look_id:
		_look_id = -1
	if not _can_steer():
		return
	var half := get_viewport().get_visible_rect().size.x * 0.5
	if event.position.x < half and _move_id == -1:
		_move_id = event.index
		_origin = event.position
		_knob = event.position
	elif event.position.x >= half and _look_id == -1:
		_look_id = event.index
		_last_look = event.position
	_pad.queue_redraw()

func _draw_pad() -> void:
	if shows_rest():   # faint: where to put the thumb
		var c := Color(UIStyle.TEXT, 0.34)
		_pad.draw_circle(_rest, REST_R, Color(UIStyle.BG, 0.14))
		_pad.draw_arc(_rest, REST_R - 1.5, 0, TAU, 48, c, 3.0, true)
		_pad.draw_circle(_rest, 20.0, Color(UIStyle.TEXT, 0.2))
		for a in 4:
			var d := Vector2.UP.rotated(a * PI * 0.5)
			var n := Vector2(-d.y, d.x)
			var tip := _rest + d * (REST_R - 12.0)
			_pad.draw_polyline(PackedVector2Array([tip - d * 9.0 + n * 9.0, tip, tip - d * 9.0 - n * 9.0]), c, 3.0, true)
	if _move_id == -1:
		return
	_pad.draw_circle(_origin, RADIUS, Color(0.22, 0.88, 0.97, 0.12))
	_pad.draw_arc(_origin, RADIUS, 0, TAU, 40, Color(0.22, 0.88, 0.97, 0.5), 2.0)
	_pad.draw_circle(_knob, 36, Color(0.22, 0.88, 0.97, 0.45))
