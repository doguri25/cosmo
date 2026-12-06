class_name PerfMarks
extends RefCounted
## Loading-stage timings (spec v4.2 §8): PlanetWorld.load_planet marks the end of each stage;
## tools/perf_probe.gd (desktop) and ?perf=1 (web, window.__exolens_perf) read them.
## Wall time between marks, so a stage spread over frames counts the frames it took (and the
## loading screen drawn in them). Cheap enough to stay on: one clock read per stage.

static var stages: Array = []      # [{"name", "ms", "frames", "t"}] of the last load, in order (t: unix ms at
                                   # the stage's end, to line stages up with outside logs: the GL shim's)
static var _t0 := 0
static var _last := 0
static var _frame0 := 0

static func begin() -> void:
	stages.clear()
	_t0 = Time.get_ticks_usec()
	_last = _t0
	_frame0 = Engine.get_process_frames()

## Ends the stage `stage_name` (it ran since the previous mark).
static func mark(stage_name: String) -> void:
	var now := Time.get_ticks_usec()
	var f := Engine.get_process_frames()
	stages.append({"name": stage_name, "ms": (now - _last) / 1000.0, "frames": f - _frame0, "t": Time.get_unix_time_from_system() * 1000.0})
	_last = now
	_frame0 = f

static func total_ms() -> float:
	var s := 0.0
	for st in stages:
		s += float(st["ms"])
	return s

static func ms_of(stage_name: String) -> float:
	var s := 0.0
	for st in stages:
		if st["name"] == stage_name:
			s += float(st["ms"])
	return s

## v4.6 P: a moment nothing on screen moves on purpose (the intro held black between two stills while
## shaders compile). On the web: window.__exolens_cover, so tools/perf_first_run.mjs counts its frames
## apart from the ones a person watches move.
static func cover(on: bool, why: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens_cover = {on: %s, why: '%s'}" % ["true" if on else "false", why])

## {"total_ms", "stages": [...]} (and on the web: window.__exolens_perf, for tools/perf_web.mjs).
static func report(extra: Dictionary = {}) -> Dictionary:
	var out := {"total_ms": total_ms(), "stages": stages.duplicate(true)}
	out.merge(extra)
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__exolens_perf = %s" % JSON.stringify(out))
	return out
