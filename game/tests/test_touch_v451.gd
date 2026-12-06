extends "res://tests/test_case.gd"
## v4.5.1 — iPhone: walking with the left thumb while holding 사용 (scan) with the right one turned the
## view to the ground. The web build works out a drag's `relative` from the last spot of whichever
## finger came first in the browser's list of changed touches, not from the same finger: a twitch of
## the 사용 finger arrived with the gap between the two fingers as its `relative`, and aiming used it.
## Aiming now follows each finger's own last spot, and only the finger that pressed 사용 aims.

const Screens = preload("res://tests/test_screens_v44.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")

var _old_size := Vector2i.ZERO

func _touch_world() -> Array:
	_old_size = tree.root.size
	tree.root.size = Vector2i(1280, 720)
	await tree.process_frame
	var w = Screens.StubWorld.new()
	tree.root.add_child(w)
	var tc = TouchScript.new()
	tc.world = w
	w.add_child(tc)
	await tree.process_frame
	tc.visible = true
	await tree.process_frame
	return [w, tc]

func _done(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	tree.root.size = _old_size
	await tree.process_frame

func _touch(index: int, pos: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = pos
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

## A drag as the web build sends it: the right position, and `relative` as given.
func _drag_web(index: int, to: Vector2, relative: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = to
	e.relative = relative
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

func _use_centre(tc) -> Vector2:
	return (tc.buttons["use"] as Button).get_global_rect().get_center()

# The thumb walks forward (high on the screen), the 사용 finger twitches 3 px down: the web reports the
# twitch with the gap from the thumb as `relative`. The view moves by the 3 px, not to the ground.
func test_aiming_follows_the_finger_not_the_reported_relative() -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	var thumb := Vector2(200, 380)
	await _touch(0, Vector2(200, 500), true)
	await _drag_web(0, thumb, thumb - Vector2(200, 500))
	assert_true(w.player.input_move.y > 0.5, "walking forward (%s)" % w.player.input_move)
	var use := _use_centre(tc)
	await _touch(1, use, true)
	assert_true(w.tool_on, "scanning")
	var to := use + Vector2(0, 3)
	await _drag_web(1, to, to - thumb)   # the web's relative: from the thumb's last spot
	assert_near(w.player.pitch, -3.0 * TouchScript.LOOK, 1e-4, "the view tips by the finger's 3 px (pitch %.3f)" % w.player.pitch)
	assert_near(w.player.yaw, 0.0, 1e-4, "and does not swing sideways (yaw %.3f)" % w.player.yaw)
	var to2 := to + Vector2(-4, 0)
	await _drag_web(1, to2, to2 - thumb)
	assert_near(w.player.yaw, 4.0 * TouchScript.LOOK, 1e-4, "a later slide turns by its own 4 px (yaw %.3f)" % w.player.yaw)
	assert_true(w.player.input_move.y > 0.5, "still walking")
	await _touch(1, to2, false)
	await _touch(0, thumb, false)
	await _done(w)

# The walking thumb slides onto the 사용 button while another finger holds it: the thumb keeps walking
# and never aims (only the finger that pressed 사용 aims).
func test_only_the_finger_on_use_aims() -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	await _touch(0, Vector2(200, 500), true)
	await _drag_web(0, Vector2(200, 440), Vector2(0, -60))
	var use := _use_centre(tc)
	await _touch(1, use, true)
	assert_true(w.tool_on, "scanning")
	var over := use + Vector2(-10, 6)
	await _drag_web(0, over, over - Vector2(200, 440))
	await _drag_web(0, over + Vector2(0, 30), Vector2(0, 30))
	assert_near(w.player.yaw, 0.0, 1e-6, "the thumb over 사용 does not turn the view (yaw %.3f)" % w.player.yaw)
	assert_near(w.player.pitch, 0.0, 1e-6, "nor tip it (pitch %.3f)" % w.player.pitch)
	assert_true(w.player.input_move.length() > 0.9, "the thumb still walks (%s)" % w.player.input_move)
	await _touch(1, use, false)
	await _touch(0, over + Vector2(0, 30), false)
	await _done(w)

# A finger that holds 사용 from before a lost lift (the same index lands again) starts aiming from its
# new spot, not from where the old one was.
func test_a_new_press_on_use_aims_from_its_own_spot() -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	var use := _use_centre(tc)
	await _touch(2, use + Vector2(20, 0), true)
	await _touch(2, use + Vector2(20, 0), false)
	await _touch(2, use - Vector2(20, 0), true)
	var to := use - Vector2(20, 0) + Vector2(5, 0)
	await _drag_web(2, to, Vector2(400, 0))
	assert_near(w.player.yaw, -5.0 * TouchScript.LOOK, 1e-4, "aims by the 5 px from the new press (yaw %.3f)" % w.player.yaw)
	await _touch(2, to, false)
	await _done(w)
