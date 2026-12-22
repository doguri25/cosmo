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
## High quality on a desktop draws with MSAA 2×; phones and low quality without.
## v4.8 P4: desktops too. Their 3D stays within DESK_BUDGET_PX (full HD at high is not scaled; a 4K or
## high-DPI window is) and the governor runs with a desktop's pace (DESK_*). A desktop that is still slow
## (FEATURE_MS) with the scale at its floor, or whose scale buys nothing, gives up a feature at a time:
## GameState.perf_step 1 = no MSAA, 2 = short shadows and half the ground cover (the world's
## apply_perf_step), 3 = low quality from the next landing, where the player left the quality on
## automatic (GameState.auto_quality). None of them changes a shader variant in play. The step is kept
## in the settings; a desktop that then runs fast at its full scale for EASE_MS gets one back (from the
## next landing), except the last, which only the settings screen takes back (no see-saw of qualities).

const BUDGET_PX := 900000.0   # 3D pixels on a phone (design goal: at most 1 MP)
const FLOOR_PX := 300000.0    # the lowest the governor goes (v4.9: about one pixel per CSS pixel of an upright phone; 200000 before)
const STEP := 0.08            # scale per governor step
const CRAWL := 2.0            # v4.9: a phone slower than this many times SLOW_MS goes CRAWL_STEPS down at once:
const CRAWL_STEPS := 3.0      #     at 5 frames a second a window is long, and one step at a time took half a minute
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

const DESK_BUDGET_PX := {"high": 2300000.0, "low": 1200000.0}
const DESK_FLOOR_PX := {"high": 700000.0, "low": 400000.0}
const DESK_SLOW_MS := 28.0    # (about 36 fps)
const DESK_FAST_MS := 19.0
const FEATURE_MS := 36.0      # slower than this (a 30 Hz display's own pace is not) with the scale
const FEATURE_WINDOWS := 5    #     spent, this many windows in a row: a feature goes
const LAST_WINDOWS := 30      #     (the last, the quality, does not come back by itself: a slow half minute)
const SETTLE_MS := 12000.0    # ... but not in the first seconds of a world (shaders, streaming)
const PHONE_SETTLE_MS := 8000.0   # v4.9: a phone's scale holds in the first seconds of a world, for the same reason
const EASE_MS := 120000.0
const MAX_STEP := 3

static var mobile_override := -1   # tests: 1 a phone, 0 not, -1 ask the device

var _words := Legible.new()   # the names and signs close to the camera keep within the screen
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
var _mobile := false
var _slow_ms := SLOW_MS
var _fast_ms := FAST_MS
var _down_hold := HOLD_MS     # how long the next undone steps down hold (desktops: doubling each time)
var _spent := false           # the last steps down bought nothing: the frame is not limited by its pixels
var _heavy := 0               # windows in a row slower than FEATURE_MS with the scale spent
var _eased_ms := 0.0          # ms in a row fast at the full scale
var _eased := false           # a step was given back in this world
var _settled_at := 0.0        # ms of play from which a slow window can cost a feature (a phone: sharpness)

static func is_mobile() -> bool:
	if mobile_override >= 0:
		return mobile_override == 1
	return InputMode.is_mobile_device()

## The 3D scale for a window of `size` physical pixels at this quality: v4.2's (high 1.0, low 0.75),
## capped so the 3D stays within BUDGET_PX on phones and DESK_BUDGET_PX on desktops.
static func base_scale(size: Vector2i, quality: String, mobile: bool) -> float:
	var s := 0.75 if quality == "low" else 1.0
	var px := float(maxi(size.x, 1) * maxi(size.y, 1))
	var most: float = BUDGET_PX if mobile else DESK_BUDGET_PX["low" if quality == "low" else "high"]
	if px * s * s > most:
		s = sqrt(most / px)
	return clampf(s, 0.05, 1.0)

static func floor_for(size: Vector2i, base_s: float, quality: String = "low", mobile: bool = true) -> float:
	var px := float(maxi(size.x, 1) * maxi(size.y, 1))
	var least: float = FLOOR_PX if mobile else DESK_FLOOR_PX["low" if quality == "low" else "high"]
	return minf(base_s, clampf(sqrt(least / px), 0.05, 1.0))

static func msaa_for(quality: String, mobile: bool) -> Viewport.MSAA:
	return Viewport.MSAA_2X if quality == "high" and not mobile and GameState.perf_step < 1 else Viewport.MSAA_DISABLED

## The scale and anti-aliasing for this quality on `vp` (a world, the cave, the warp, the title's warm-up).
static func apply_base(vp: Viewport, quality: String) -> float:
	var mobile := is_mobile()
	var s := _base_for(vp, quality, mobile)
	vp.scaling_3d_scale = s
	vp.msaa_3d = msaa_for(quality, mobile)
	return s

static func _base_for(vp: Viewport, quality: String, mobile: bool) -> float:
	return pinned if pinned > 0.0 else base_scale(_size_of(vp), quality, mobile)

static func _size_of(vp: Viewport) -> Vector2i:
	var w := vp as Window
	if w != null:
		return w.size
	var sv := vp as SubViewport
	return sv.size if sv != null else Vector2i(1280, 720)

## Tools (?scale=0.75): the 3D scale is this and stays (a measurement compares equal frames). 0: off.
static var pinned := 0.0

## Sets the viewport for the world's quality and starts the governor over.
func setup(w: Node) -> void:
	world = w
	name = "RenderBudget"
	var vp := w.get_viewport()
	_mobile = is_mobile()
	_slow_ms = SLOW_MS if _mobile else DESK_SLOW_MS
	_fast_ms = FAST_MS if _mobile else DESK_FAST_MS
	base = apply_base(vp, str(GameState.quality))
	scale = base
	floor_scale = floor_for(_size_of(vp), base, str(GameState.quality), _mobile)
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
	_down_hold = HOLD_MS
	_spent = false
	_heavy = 0
	_eased_ms = 0.0
	_eased = false
	_settled_at = _played_ms + (PHONE_SETTLE_MS if _mobile else SETTLE_MS)
	set_process(pinned <= 0.0)
	Legible.fit_all(w.get_tree())
	if not vp.size_changed.is_connected(_on_resized):
		vp.size_changed.connect(_on_resized)
	_publish()

func _on_resized() -> void:
	if world == null or not is_instance_valid(world):
		return
	var vp := world.get_viewport()
	var share := scale / maxf(base, 0.001)   # (what the governor left of the budget: all of it stays all of it)
	base = _base_for(vp, str(GameState.quality), _mobile)
	floor_scale = floor_for(_size_of(vp), base, str(GameState.quality), _mobile)
	_spent = false
	_set_scale(clampf(base * share, floor_scale, base))

## Whether the governor holds still now: a menu, the terminal, the map, help or a paused tree.
func frozen() -> bool:
	if world == null or not is_instance_valid(world):
		return true
	return bool(world.get("ui_open")) or get_tree().paused

func _process(_dt: float) -> void:
	_words.follow(get_viewport().get_camera_3d())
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
	if not _mobile:
		_weigh_features(pace)
	var fast_ms := maxf(_fast_ms, Array(_fastest).min() * FAST_OF_DISPLAY)   # (relative to the display's pace)
	if _since_up > 0:   # a step up: if it brought slowness back, down again and no step up for a while
		_since_up += 1
		if pace > _slow_ms:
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
			_down_hold = HOLD_MS
		elif _probe < 2 and pace > _slow_ms and scale > floor_scale + 0.001:
			_probe = 2   # one more step before judging: the shown interval moves in vsync steps (M7)
			_set_scale(maxf(scale - STEP, floor_scale))
			steps_down += 1
			return
		else:
			_probe = 0   # two steps bought nothing: the frame is not limited by its pixels
			_set_scale(_probe_from)
			_hold_until = _played_ms + _down_hold
			_spent = true
			if not _mobile:
				_down_hold = minf(_down_hold * 2.0, HOLD_MS * 16.0)   # (a 30 Hz display is slow for good)
			return
	if pace > _slow_ms:
		_fast = 0
		if scale > floor_scale + 0.001 and _played_ms >= _hold_until and (not _mobile or _played_ms >= _settled_at):
			_before_ms = pace
			_probe_from = scale
			_probe = 1
			_set_scale(maxf(scale - STEP * (CRAWL_STEPS if _mobile and pace > _slow_ms * CRAWL else 1.0), floor_scale))
			steps_down += 1
	elif pace < fast_ms:
		_fast += 1
		_spent = false
		if _fast >= UP_WINDOWS and scale < base - 0.001 and _played_ms >= _hold_up_until:
			_fast = 0
			_since_up = 1
			_set_scale(minf(scale + STEP, base))
			steps_up += 1
	else:
		_fast = 0

## v4.8 P4: a desktop's feature steps (see above), judged a window at a time beside the scale.
func _weigh_features(pace: float) -> void:
	if scale >= base - 0.001 and pace < maxf(_fast_ms, Array(_fastest).min() * FAST_OF_DISPLAY):
		_eased_ms += WINDOW_MS
		if _eased_ms >= EASE_MS and not _eased and GameState.perf_step in range(1, MAX_STEP):
			_eased = true
			GameState.set_perf_step(GameState.perf_step - 1)   # (the next world starts with it)
	else:
		_eased_ms = 0.0
	var out_of_scale := scale <= floor_scale + 0.001 or _spent
	if pace <= FEATURE_MS or not out_of_scale or _played_ms < _settled_at or _probe > 0:
		_heavy = 0
		return
	_heavy += 1
	var need := LAST_WINDOWS if GameState.perf_step == MAX_STEP - 1 else FEATURE_WINDOWS
	if _heavy < need or GameState.perf_step >= MAX_STEP or _eased:
		return
	_heavy = 0
	GameState.set_perf_step(GameState.perf_step + 1)
	if world != null and is_instance_valid(world):
		world.get_viewport().msaa_3d = msaa_for(str(GameState.quality), _mobile)
		if world.has_method("apply_perf_step"):
			world.apply_perf_step(GameState.perf_step)

func _set_scale(s: float) -> void:
	scale = s
	if world != null and is_instance_valid(world):
		world.get_viewport().scaling_3d_scale = s
		if world.is_inside_tree():
			Legible.fit_all(world.get_tree())

## The 3D size now (perf tools: window.__exolens_render on the web).
func render_info() -> Dictionary:
	var size := Vector2i(1280, 720)
	if world != null and is_instance_valid(world):
		size = _size_of(world.get_viewport())
	return {"w": size.x, "h": size.y, "scale": snappedf(scale, 0.001), "base": snappedf(base, 0.001),
		"px": int(size.x * scale * size.y * scale), "msaa": int(world.get_viewport().msaa_3d) if world != null and is_instance_valid(world) else 0,
		"down": steps_down, "up": steps_up, "step": GameState.perf_step, "warm": Warmup.idle_proxies}

func _publish() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens_render = %s" % JSON.stringify(render_info()))
