extends SceneTree
## Performance probe (spec v4.2 §8): planet loading time per stage and first-use frame spikes.
##
## Loading (headless measures the CPU work; a real render adds drawing and shader compiles):
##   tools/godot.sh --headless --path game -s res://tools/perf_probe.gd -- load <planet[,planet..]> <low|high> [repeats] [out.jsonl]
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/perf_probe.gd -- load ...
## Every planet is loaded `repeats` times in a row in this process (the first is a cold landing, the
## next ones a revisit). One "PERF_LOAD {json}" line per load: total, the stages (PerfMarks), the
## loading frames (count, longest) and the first frames in the world.
##
## First use (PerfDrive: laser | capture | scanner | terminal | warp), in a real render:
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/perf_probe.gd -- use <planet> <low|high> <action> [out.jsonl]
## One "PERF_USE {json}" line: baseline frame median, the frames after the action, spike = peak - baseline.
## Env PROBE_SIZE=WxH sets the window (default 1280x720).

var _frames := PackedFloat32Array()
var _last_t := 0
var _recording := false

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var mode := a[0] if a.size() > 0 else "load"
	var sz := OS.get_environment("PROBE_SIZE").split("x")
	root.size = Vector2i(int(sz[0]), int(sz[1])) if sz.size() == 2 else Vector2i(1280, 720)
	process_frame.connect(_on_frame)
	var gs = root.get_node("GameState")
	gs.save_path = "user://perf_probe_save.json"
	if mode == "load":
		var planets := (a[1] if a.size() > 1 else "aether").split(",")
		var quality := a[2] if a.size() > 2 else "high"
		var repeats := int(a[3]) if a.size() > 3 else 1
		var out := a[4] if a.size() > 4 else ""
		for p in planets:
			for r in repeats:
				var res := await _load(p, quality)
				res["repeat"] = r
				_emit("PERF_LOAD", res, out)
	elif mode == "use":
		var planet := a[1] if a.size() > 1 else "aether"
		var quality := a[2] if a.size() > 2 else "high"
		var action := a[3] if a.size() > 3 else "laser"
		var out := a[4] if a.size() > 4 else ""
		var res := await _load(planet, quality, false)
		var drive = load("res://scripts/perf_drive.gd").new()   # loaded now: it needs the autoloads
		root.add_child(drive)   # outside the world: it lives on through a warp's scene change
		drive.start(current_scene, action)
		var r: Dictionary = await drive.finished
		r["load_total_ms"] = res["total_ms"]
		_emit("PERF_USE_RESULT", r, out)
	var wu = load("res://scripts/world/warmup.gd")
	if wu.has_method("release"):
		wu.release()   # the session's kept shaders (no resources reported in use at exit)
	DirAccess.remove_absolute("user://perf_probe_save.json")
	DirAccess.remove_absolute("user://perf_probe_save_story.json")
	quit()

func _on_frame() -> void:
	var now := Time.get_ticks_usec()
	if _recording and _last_t > 0:
		_frames.append((now - _last_t) / 1000.0)
	_last_t = now

func _emit(tag: String, res: Dictionary, out: String) -> void:
	res["load_avg"] = _loadavg()
	var line := JSON.stringify(res)
	print(tag, " ", line)
	if out != "":
		var f := FileAccess.open(out, FileAccess.READ_WRITE if FileAccess.file_exists(out) else FileAccess.WRITE)
		if f:
			f.seek_end()
			f.store_line(line)

static func _loadavg() -> String:
	var f := FileAccess.open("/proc/loadavg", FileAccess.READ)
	return f.get_line() if f else ""

## Loads planet (a fresh game state, quality, run seed 1234) as the current scene; free_after: the
## world is freed again (load mode).
func _load(planet: String, quality: String, free_after: bool = true) -> Dictionary:
	if current_scene != null:
		current_scene.queue_free()
		await process_frame
		await process_frame
	var gs = root.get_node("GameState")
	gs.reset()
	gs.quality = quality
	gs.run_seed = 1234
	var w = load("res://scripts/world/planet_world.gd").new()
	w.name = "World"
	root.add_child(w)
	current_scene = w
	await process_frame
	_frames = PackedFloat32Array()
	_recording = true
	var t0 := Time.get_ticks_usec()
	_stamp("load_start")
	await w.load_planet(planet.get_slice(":", 0), planet.get_slice(":", 1) if planet.contains(":") else "main")
	var total := (Time.get_ticks_usec() - t0) / 1000.0
	_on_frame()   # closes the last loading frame (the work after the last await)
	_stamp("load_end")
	var load_frames := _frames.duplicate()
	_frames = PackedFloat32Array()
	var split := []   # [process ms, physics ms] of the first frames (Performance monitors)
	for i in 30:
		await process_frame
		if i < 8:
			split.append([snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.1), snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.1)])
	_stamp("first_frames_end")
	var first := _frames.duplicate()
	_recording = false
	var res := {"planet": planet, "quality": quality, "total_ms": total, "stages": load("res://scripts/perf_marks.gd").stages.duplicate(true),
		"load_frames": load_frames.size(), "load_frame_peak_ms": _peak(load_frames),
		"first_frames_ms": Array(first).slice(0, 8), "first_frames_peak_ms": _peak(first), "first_split": split,
		"nodes": _count(w)}
	if free_after:
		w.queue_free()
		current_scene = null
		await process_frame
	return res

## Wall-clock stamp (ms since the epoch) to line the probe up with outside logs (GL call timings).
static func _stamp(label: String) -> void:
	print("PROBE_T %s %.1f" % [label, Time.get_unix_time_from_system() * 1000.0])

static func _peak(a: PackedFloat32Array) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, v)
	return m

static func _count(n: Node) -> int:
	var c := 1
	for k in n.get_children():
		c += _count(k)
	return c
