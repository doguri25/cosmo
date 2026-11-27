class_name InputMode
extends RefCounted
## Decide per input event (not per device) whether the player is using a mouse or touch,
## so touch-screen laptops still get pointer capture and mouse look.

static func is_real_mouse(event: InputEvent) -> bool:
	return event is InputEventMouse and event.device != InputEvent.DEVICE_ID_EMULATION

## Phones/tablets only (used for the default graphics quality).
static func is_mobile_device() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
