class_name InputMode
extends RefCounted
## Decide per input event (not per device) whether the player is using a mouse or touch,
## so touch-screen laptops still get pointer capture and mouse look.

static var web_probe := Callable()   # tests: stands in for the page's report (_page_hints)
static var _handheld := -1           # the cached answer (-1: not asked yet)
static var fingers := false          # v4.8 U4: the touch controls came up (TouchControls.show_controls)

static func is_real_mouse(event: InputEvent) -> bool:
	return event is InputEventMouse and event.device != InputEvent.DEVICE_ID_EMULATION

## Phones and tablets: the default graphics quality, the 3D pixel budget, MSAA, the phone warm-up
## policy and update rates (RenderBudget, WarmupIdle, SkyWeather ...) all ask here. On the web the
## engine's web_ios feature reads the user agent, and iPadOS Safari sends a Mac one; so the page is
## asked the way the shell picks the phone pack (web/src/packs.ts: the browser says "mobile", or a
## coarse pointer with more than one touch point). Asked once and kept.
static func is_mobile_device() -> bool:
	if _handheld < 0:
		_handheld = 1 if _detect() else 0
	return _handheld == 1

## v4.8 U4: the player plays with fingers — a phone or tablet, or a touch laptop once a finger has
## played: hints then name buttons, not keys.
static func by_touch() -> bool:
	return fingers or is_mobile_device()

static func _detect() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	if web_probe.is_valid():
		return handheld_from(web_probe.call())
	if OS.has_feature("web"):
		return handheld_from(_page_hints())
	return false

## The shell's rule on the page's report: {"shell": bool or null (window.__exolens_handheld, when the
## shell sets it), "touch_points": int, "coarse": bool, "ua_mobile": bool or null}.
static func handheld_from(r: Dictionary) -> bool:
	if r.get("shell") is bool:
		return r["shell"]
	return r.get("ua_mobile") == true or (bool(r.get("coarse", false)) and int(r.get("touch_points", 0)) > 1)

static func _page_hints() -> Dictionary:
	var js := "JSON.stringify({shell: typeof window.__exolens_handheld === 'boolean' ? window.__exolens_handheld : null, " + \
		"touch_points: navigator.maxTouchPoints || 0, coarse: !!(window.matchMedia && window.matchMedia('(pointer: coarse)').matches), " + \
		"ua_mobile: navigator.userAgentData && typeof navigator.userAgentData.mobile === 'boolean' ? navigator.userAgentData.mobile : null})"
	var got = JavaScriptBridge.eval(js, true)
	var d = JSON.parse_string(str(got)) if got != null else null
	return d if d is Dictionary else {}

## Forget the cached answer (tests).
static func reset() -> void:
	_handheld = -1
	fingers = false
