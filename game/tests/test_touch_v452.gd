extends "res://tests/test_case.gd"
## v4.5.2 — the touch 사용 button's fingers (the small problems the v4.5.1 review left, spec
## docs/superpowers/specs/2026-12-06-exolens-v4.5.2-design.md): D3 a finger whose lift was lost
## came back with its old spot, D5 two fingers on 사용 (Godot's button lets go when the finger that
## pressed it lifts, whoever else still holds it).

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

func _drag(index: int, to: Vector2, relative: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = to
	e.relative = relative
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

func _use_centre(tc) -> Vector2:
	return (tc.buttons["use"] as Button).get_global_rect().get_center()

# D3: the finger on 사용 loses its lift, comes down again on the joystick's side and moves a little.
# The GUI still sends that finger's drags to 사용 (its last press there never ended): the view must
# not swing by the gap between the button and the new spot.
func test_a_lost_lift_starts_the_finger_afresh() -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	var use := _use_centre(tc)
	await _touch(1, use, true)
	assert_true(w.tool_on, "scanning")
	var p := Vector2(200, 500)   # the same index, down again away from the button (its lift lost)
	await _touch(1, p, true)
	await _drag(1, p + Vector2(0, 3), Vector2(0, 3))
	assert_near(w.player.yaw, 0.0, 1e-4, "the view does not swing sideways (yaw %.3f)" % w.player.yaw)
	assert_near(w.player.pitch, 0.0, 1e-4, "nor tip (pitch %.3f)" % w.player.pitch)
	await _touch(1, p + Vector2(0, 3), false)
	await _done(w)

## Two fingers on 사용, `first` pressing first; `thumb` keeps a finger on the joystick before them (then
## neither of them stands in for the mouse). Lifts `lift_first` before the other.
func _two_fingers(thumb: bool, lift_first: int) -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	var use := _use_centre(tc)
	var what := "%s, finger %d lifts first" % ["thumb on the stick" if thumb else "no thumb", lift_first]
	if thumb:
		await _touch(0, Vector2(200, 500), true)
	var spot := {1: use + Vector2(-8, 0), 2: use + Vector2(8, 0)}
	await _touch(1, spot[1], true)
	await _touch(2, spot[2], true)
	assert_true(w.tool_on, "%s: scanning" % what)
	var stay := 3 - lift_first
	await _touch(lift_first, spot[lift_first], false)
	assert_true(w.tool_on, "%s: still scanning while finger %d holds" % [what, stay])
	var pitch0: float = w.player.pitch
	var yaw0: float = w.player.yaw
	var to: Vector2 = spot[stay] + Vector2(-4, 5)
	await _drag(stay, to, Vector2(-4, 5))
	assert_near(w.player.pitch - pitch0, -5.0 * TouchScript.LOOK, 1e-4, "%s: finger %d aims from its own spot (pitch %.4f)" % [what, stay, w.player.pitch - pitch0])
	assert_near(w.player.yaw - yaw0, 4.0 * TouchScript.LOOK, 1e-4, "%s: and turns by its own slide (yaw %.4f)" % [what, w.player.yaw - yaw0])
	await _touch(stay, to, false)
	assert_false(w.tool_on, "%s: both lifted, the scan stops" % what)
	if thumb:
		await _touch(0, Vector2(200, 500), false)
	await _done(w)

# D5: with two fingers on 사용 the scan lasts until the last lifts, and the one left aims.
func test_two_fingers_on_use_hold_it_until_the_last_lifts() -> void:
	for thumb in [false, true]:
		for first in [1, 2]:
			await _two_fingers(thumb, first)

# D5: the later finger aims while both hold (the earlier one is still).
func test_the_later_finger_aims() -> void:
	var got: Array = await _touch_world()
	var w = got[0]
	var tc = got[1]
	var use := _use_centre(tc)
	await _touch(1, use + Vector2(-8, 0), true)
	await _touch(2, use + Vector2(8, 0), true)
	await _drag(2, use + Vector2(8, 6), Vector2(0, 6))
	assert_near(w.player.pitch, -6.0 * TouchScript.LOOK, 1e-4, "the later finger aims (pitch %.4f)" % w.player.pitch)
	await _drag(1, use + Vector2(-8, 4), Vector2(0, 4))
	assert_near(w.player.pitch, -6.0 * TouchScript.LOOK, 1e-4, "the earlier one does not while it holds (pitch %.4f)" % w.player.pitch)
	await _touch(2, use + Vector2(8, 6), false)
	await _touch(1, use + Vector2(-8, 4), false)
	assert_false(w.tool_on, "both lifted")
	await _done(w)
