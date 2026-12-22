class_name MouseLock
extends RefCounted
## Mouse look with a locked pointer (spec v3.1 §4: C toggles it; the cursor is free by default).
## Kept out of the worlds so it can be tested. On the web the browser grants pointer lock a
## moment after the request and drops it on Esc, so the wish to look with the mouse is cleared
## only once the lock was really held and then lost, or when it never arrives within GRACE.
## Menus and the death screen free the cursor; closing one asks for the lock again. A cave entered with the
## pointer held (it stays held through the change of scene) goes on looking.

const GRACE := 1.5   # seconds to wait for the browser to grant the lock

static var pointer := func() -> int: return Input.mouse_mode   # tests: stands in for the pointer (headless never holds it)

var locked := false
var _seen := false
var _wait := 0.0
var _ui_was_open := false

func _init() -> void:
	if pointer.call() == Input.MOUSE_MODE_CAPTURED:
		set_locked(true)

## C pressed: returns the mouse mode to set.
func toggle() -> int:
	set_locked(not locked)
	return Input.MOUSE_MODE_CAPTURED if locked else Input.MOUSE_MODE_VISIBLE

func set_locked(on: bool) -> void:
	locked = on
	_seen = false
	_wait = GRACE

## Once a frame: whether a menu (or the death screen) is open and the current mouse mode. Returns a mode to set, or -1.
func sync(dt: float, ui_open: bool, mode: int) -> int:
	if ui_open != _ui_was_open:
		_ui_was_open = ui_open
		if not ui_open and locked:
			set_locked(true)
			return Input.MOUSE_MODE_CAPTURED
		return -1
	if not locked or ui_open:
		return -1
	if mode == Input.MOUSE_MODE_CAPTURED:
		_seen = true
	elif _seen:
		locked = false   # the lock was held and then lost (Esc in the browser)
	else:
		_wait -= dt
		if _wait <= 0.0:
			locked = false   # the browser never granted it
	return -1
