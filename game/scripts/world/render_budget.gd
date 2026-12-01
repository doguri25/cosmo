class_name RenderBudget
extends Node
## v4.3 T2: the 3D resolution and anti-aliasing for the device. A phone's canvas is its CSS size × its
## device pixel ratio (an iPhone in landscape: 2532×1170, 3 MP); the 3D is drawn at a scale of that
## (`scaling_3d_scale`) so it stays near BUDGET_PX, and the UI keeps the full resolution (it is 2D,
## drawn after the 3D is scaled up). On phones a governor then follows the frame time: a second of slow
## frames steps the 3D scale down, a few seconds of fast ones step it back up toward the budget's. It
## holds still while a menu or the terminal is open, during dialogue (the director stops the world) and
## when the game is paused, and a step down that bought nothing (the frame is not limited by the pixels)
## is taken back. Desktops keep v4.2's fixed scale (high 1.0, low 0.75) and MSAA 2× at high quality;
## phones and low quality draw without MSAA.

const BUDGET_PX := 900000.0   # 3D pixels on a phone (design goal: at most 1 MP)
const FLOOR_PX := 200000.0    # the lowest the governor goes (a phone: 0.26 of its 2532×1170 canvas, below one pixel per CSS pixel)
const STEP := 0.08            # scale per governor step
const WINDOW_MS := 1000.0     # frame time is judged over windows this long
const SLOW_MS := 45.0         # a window's median frame above this: step down (about 22 fps)
const FAST_MS := 28.0         # ... below this for UP_WINDOWS windows in a row: step back up
const UP_WINDOWS := 3
const NO_GAIN := 0.92         # a step down that leaves the median above this share of before: undone
const HOLD_MS := 20000.0      # after an undone step, no step down for this long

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
var _before_ms := 0.0         # the median before the last step down (0: none to judge)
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
	_hold_until = _played_ms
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
	if _window_ms < WINDOW_MS:
		return
	var s := _frames.duplicate()
	s.sort()
	var median: float = s[s.size() / 2]
	_frames.clear()
	_window_ms = 0.0
	_judge(median)

func _judge(median: float) -> void:
	if _before_ms > 0.0:   # the window after a step down: did it buy anything?
		var before := _before_ms
		_before_ms = 0.0
		if median > before * NO_GAIN:
			_set_scale(minf(scale + STEP, base))   # no: the frame is not limited by the pixels
			_hold_until = _played_ms + HOLD_MS
			return
	if median > SLOW_MS:
		_fast = 0
		if scale > floor_scale + 0.001 and _played_ms >= _hold_until:
			_before_ms = median
			_set_scale(maxf(scale - STEP, floor_scale))
			steps_down += 1
	elif median < FAST_MS:
		_fast += 1
		if _fast >= UP_WINDOWS and scale < base - 0.001:
			_fast = 0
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
