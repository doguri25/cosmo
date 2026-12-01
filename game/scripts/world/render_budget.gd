class_name RenderBudget
extends Node
## v4.3 T2: the 3D resolution and anti-aliasing for the device. A phone's canvas is its CSS size × its
## device pixel ratio (an iPhone in landscape: 2532×1170, 3 MP); the 3D is drawn at a scale of that
## (`scaling_3d_scale`) so it stays near BUDGET_PX, and the UI keeps the full resolution (it is 2D,
## drawn after the 3D is scaled up). On phones a governor then follows the frame time: a slow second
## (its pace: the mean of at least MIN_FRAMES frames, the slowest tenth left out) steps the 3D scale
## down, a few fast ones step it back up toward the budget's — "fast" is below FAST_MS or near the
## display's own pace (a 30 Hz Low Power Mode never shows a frame under 33.3 ms). Frames are shown at
## whole vsync intervals, so a step down is judged together with a second one; if both bought nothing
## (the frame is not limited by its pixels) both are taken back and it waits; a step up that brings
## slowness back is taken back and the next try waits longer. It holds still while a menu or the
## terminal is open, during dialogue (the director stops the world) and when the game is paused.
## Desktops keep v4.2's fixed scale (high 1.0, low 0.75) and MSAA 2× at high quality; phones and low
## quality draw without MSAA.

const BUDGET_PX := 900000.0   # 3D pixels on a phone (design goal: at most 1 MP)
const FLOOR_PX := 200000.0    # the lowest the governor goes (a phone: 0.26 of its 2532×1170 canvas, below one pixel per CSS pixel)
const STEP := 0.08            # scale per governor step
const WINDOW_MS := 1000.0     # frame time is judged over windows this long ...
const MIN_FRAMES := 8         # ... and at least this many frames (a single long frame is no window)
const TRIM := 0.1             # a window's slowest tenth is left out of its pace
const SLOW_MS := 45.0         # a window's pace above this: step down (about 22 fps)
const FAST_MS := 28.0         # ... below this (or near the display's own pace, FAST_OF_DISPLAY) for
const FAST_OF_DISPLAY := 1.2  #     UP_WINDOWS windows in a row: step back up
const UP_WINDOWS := 3
const NO_GAIN := 0.92         # up to two steps down that leave the pace above this share of before: undone
const HOLD_MS := 20000.0      # after undone steps, no step down for this long; after a step up that
                              # brought slowness back, no step up for this long (doubling each time)

static var mobile_override := -1   # tests: 1 a phone, 0 not, -1 ask the device

var world: Node = null
var scale := 1.0              # the 3D scale now
var base := 1.0               # the scale the budget allows (the governor's ceiling)
var floor_scale := 0.5
var steps_down := 0
var steps_up := 0
var _frames := PackedFloat32Array()
var _window_ms := 0.0
var _fast := 0
var _last_us := 0
var _before_ms := 0.0         # the pace before the steps down being judged
var _probe := 0               # steps down being judged (0: none, 1, 2)
var _probe_from := 1.0        # the scale before them
var _since_up := 0            # windows since a step up (0: none being watched)
var _hold_up_until := 0.0     # ms of play until which no step up
var _up_hold := HOLD_MS
var _fastest := PackedFloat32Array()   # recent windows' fastest frames (the display's pace)
var _hold_until := 0.0        # ms of play (the windows' sum) until which no step down
var _played_ms := 0.0
var _publish_ms := 0.0

static func is_mobile() -> bool:
	if mobile_override >= 0:
		return mobile_override == 1
	return InputMode.is_mobile_device()

## The 3D scale for a window of `size` physical pixels at this quality: v4.2's (high 1.0, low 0.75),
## capped on phones so the 3D stays within BUDGET_PX.
static func base_scale(size: Vector2i, quality: String, mobile: bool) -> float:
	var s := 0.75 if quality == "low" else 1.0
	var px := float(maxi(size.x, 1) * maxi(size.y, 1))
	if mobile and px * s * s > BUDGET_PX:
		s = sqrt(BUDGET_PX / px)
	return clampf(s, 0.05, 1.0)

static func floor_for(size: Vector2i, base_s: float) -> float:
	var px := float(maxi(size.x, 1) * maxi(size.y, 1))
	return minf(base_s, clampf(sqrt(FLOOR_PX / px), 0.05, 1.0))

static func msaa_for(quality: String, mobile: bool) -> Viewport.MSAA:
	return Viewport.MSAA_2X if quality == "high" and not mobile else Viewport.MSAA_DISABLED

## The scale and anti-aliasing for this quality on `vp` (a world, the cave, the warp, the title's warm-up).
static func apply_base(vp: Viewport, quality: String) -> float:
	var mobile := is_mobile()
	var s := base_scale(_size_of(vp), quality, mobile)
	vp.scaling_3d_scale = s
	vp.msaa_3d = msaa_for(quality, mobile)
	return s

static func _size_of(vp: Viewport) -> Vector2i:
	var w := vp as Window
	if w != null:
		return w.size
	var sv := vp as SubViewport
	return sv.size if sv != null else Vector2i(1280, 720)

## Sets the viewport for the world's quality; the governor runs on phones only.
func setup(w: Node) -> void:
	world = w
	name = "RenderBudget"
	var vp := w.get_viewport()
	base = apply_base(vp, str(GameState.quality))
	scale = base
	floor_scale = floor_for(_size_of(vp), base)
	_frames.clear()   # (a new world, or another quality: the steps start over)
	_window_ms = 0.0
	_fast = 0
	_before_ms = 0.0
	_probe = 0
	_since_up = 0
	_fastest.clear()
	_hold_until = _played_ms
	_hold_up_until = _played_ms
	_up_hold = HOLD_MS
	set_process(is_mobile())
	if not vp.size_changed.is_connected(_on_resized):
		vp.size_changed.connect(_on_resized)
	_publish()

func _on_resized() -> void:
	if world == null or not is_instance_valid(world):
		return
	var vp := world.get_viewport()
	base = base_scale(_size_of(vp), str(GameState.quality), is_mobile())
	floor_scale = floor_for(_size_of(vp), base)
	_set_scale(clampf(scale, floor_scale, base))

## Whether the governor holds still now: a menu, the terminal, the map, help or a paused tree.
func frozen() -> bool:
	if world == null or not is_instance_valid(world):
		return true
	return bool(world.get("ui_open")) or get_tree().paused

func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - _last_us) / 1000.0 if _last_us > 0 else 0.0
	_last_us = now
	if ms <= 0.0 or ms > 2000.0:
		return   # the first frame, or back from a stop (dialogue, loading): not a frame time
	observe(ms)

## One frame of `ms` (tests feed these directly).
func observe(ms: float) -> void:
	if frozen():
		_frames.clear()
		_window_ms = 0.0
		_fast = 0
		return
	_frames.append(ms)
	_window_ms += ms
	_played_ms += ms
	_publish_ms += ms
	if _publish_ms >= 1000.0:
		_publish_ms = 0.0
		_publish()
	if _window_ms < WINDOW_MS or _frames.size() < MIN_FRAMES:
		return   # (a hitch alone is not a window: M8)
	var s := _frames.duplicate()
	s.sort()
	var keep := s.size() - maxi(1, int(s.size() * TRIM))   # the slowest tenth left out (hitches)
	var sum := 0.0
	for i in keep:
		sum += s[i]
	_frames.clear()
	_window_ms = 0.0
	_judge(sum / keep, s[0])

## A window's pace (the mean of its frames, the slowest tenth left out: with frames shown at whole
## vsync intervals a mean follows how many fall in each, where a median jumps from one to the next)
## and its fastest frame (what the display allows: 16.7 ms at 60 Hz, 33.3 ms in Low Power Mode).
func _judge(pace: float, fastest: float) -> void:
	_fastest.append(fastest)
	if _fastest.size() > 8:
		_fastest.remove_at(0)
	var fast_ms := maxf(FAST_MS, Array(_fastest).min() * FAST_OF_DISPLAY)   # (relative to the display's pace)
	if _since_up > 0:   # a step up: if it brought slowness back, down again and no step up for a while
		_since_up += 1
		if pace > SLOW_MS:
			_since_up = 0
			_fast = 0
			_set_scale(maxf(scale - STEP, floor_scale))
			_hold_up_until = _played_ms + _up_hold
			_up_hold = minf(_up_hold * 2.0, HOLD_MS * 8.0)   # longer each time: no see-saw
			return
		if _since_up > 2:
			_since_up = 0
	if _probe > 0:   # judging the step(s) down
		if pace <= _before_ms * NO_GAIN:
			_probe = 0   # it bought something: kept
		elif _probe < 2 and pace > SLOW_MS and scale > floor_scale + 0.001:
			_probe = 2   # one more step before judging: the shown interval moves in vsync steps (M7)
			_set_scale(maxf(scale - STEP, floor_scale))
			steps_down += 1
			return
		else:
			_probe = 0   # two steps bought nothing: the frame is not limited by its pixels
			_set_scale(_probe_from)
			_hold_until = _played_ms + HOLD_MS
			return
	if pace > SLOW_MS:
		_fast = 0
		if scale > floor_scale + 0.001 and _played_ms >= _hold_until:
			_before_ms = pace
			_probe_from = scale
			_probe = 1
			_set_scale(maxf(scale - STEP, floor_scale))
			steps_down += 1
	elif pace < fast_ms:
		_fast += 1
		if _fast >= UP_WINDOWS and scale < base - 0.001 and _played_ms >= _hold_up_until:
			_fast = 0
			_since_up = 1
			_set_scale(minf(scale + STEP, base))
			steps_up += 1
	else:
		_fast = 0

func _set_scale(s: float) -> void:
	scale = s
	if world != null and is_instance_valid(world):
		world.get_viewport().scaling_3d_scale = s

## The 3D size now (perf tools: window.__exolens_render on the web).
func render_info() -> Dictionary:
	var size := Vector2i(1280, 720)
	if world != null and is_instance_valid(world):
		size = _size_of(world.get_viewport())
	return {"w": size.x, "h": size.y, "scale": snappedf(scale, 0.001), "base": snappedf(base, 0.001),
		"px": int(size.x * scale * size.y * scale), "msaa": int(world.get_viewport().msaa_3d) if world != null and is_instance_valid(world) else 0,
		"down": steps_down, "up": steps_up, "warm": Warmup.idle_proxies}

func _publish() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens_render = %s" % JSON.stringify(render_info()))
