extends CanvasLayer
## Mobile controls: floating joystick (left half), drag-to-look (right half),
## and buttons for jump / interact / use tool. Shown only on touch devices.

var world: Node = null
var _move_id := -1
var _look_id := -1
var _origin := Vector2.ZERO
var _knob := Vector2.ZERO
var _last_look := Vector2.ZERO
var _pad: Control
const RADIUS := 90.0

func _ready() -> void:
	layer = 9
	visible = false   # shown after the first real touch (touch-screen laptops keep mouse play)
	_pad = Control.new()
	_pad.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad.draw.connect(_draw_pad)
	add_child(_pad)
	var box := VBoxContainer.new()
	box.anchor_left = 1.0
	box.anchor_right = 1.0
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.offset_left = -136
	box.offset_right = -14
	box.offset_top = -330
	box.offset_bottom = -84
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	for spec in [["사용", "use", UIStyle.GREEN], ["상호", "interact", UIStyle.AMBER], ["점프", "jump", UIStyle.CYAN]]:
		var b := UIStyle.style_button(Button.new(), spec[2])
		b.text = spec[0]
		b.custom_minimum_size = Vector2(118, 74)
		b.add_theme_font_size_override("font_size", 20)
		b.focus_mode = Control.FOCUS_NONE
		var act: String = spec[1]
		b.button_down.connect(func(): _button(act, true))
		b.button_up.connect(func(): _button(act, false))
		box.add_child(b)

func _button(act: String, down: bool) -> void:
	if world == null:
		return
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

## v4.4: lets go of the stick, the view finger and the held buttons (a story dialogue pauses the world: the
## releases made meanwhile never arrive here).
func release() -> void:
	_move_id = -1
	_look_id = -1
	if world != null and world.player != null:
		world.player.input_move = Vector2.ZERO
		world.player.touch_jump_held = false
	if _pad != null:
		_pad.queue_redraw()

func _input(event: InputEvent) -> void:
	if world == null or world.player == null:
		return
	var half := get_viewport().get_visible_rect().size.x * 0.5
	if event is InputEventScreenTouch and not visible:
		visible = true
	if event is InputEventScreenTouch:
		if event.pressed:
			if event.position.x < half and _move_id == -1:
				_move_id = event.index
				_origin = event.position
				_knob = event.position
			elif event.position.x >= half and _look_id == -1:
				_look_id = event.index
				_last_look = event.position
		else:
			if event.index == _move_id:
				_move_id = -1
				world.player.input_move = Vector2.ZERO
			elif event.index == _look_id:
				_look_id = -1
		_pad.queue_redraw()
	elif event is InputEventScreenDrag:
		if event.index == _move_id:
			var d: Vector2 = event.position - _origin
			if d.length() > RADIUS:
				d = d.normalized() * RADIUS
			_knob = _origin + d
			world.player.input_move = Vector2(d.x, -d.y) / RADIUS
			_pad.queue_redraw()
		elif event.index == _look_id:
			var dl: Vector2 = event.position - _last_look
			_last_look = event.position
			world.player.add_look(dl.x * 0.0055, dl.y * 0.0055)

func _draw_pad() -> void:
	if _move_id == -1:
		return
	_pad.draw_circle(_origin, RADIUS, Color(0.22, 0.88, 0.97, 0.12))
	_pad.draw_arc(_origin, RADIUS, 0, TAU, 40, Color(0.22, 0.88, 0.97, 0.5), 2.0)
	_pad.draw_circle(_knob, 36, Color(0.22, 0.88, 0.97, 0.45))
