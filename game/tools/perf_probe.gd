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
## v4.5 §1: scene changes too (spike = the press frame - baseline; PerfDrive's header): cave_in (from the
## landing), cave_out (the probe enters the cave first, unmeasured), title_start (from the title screen,
## PROBE_TITLE_MS of it, default 10000: its warm-up runs; no landing first).
## Env PROBE_SIZE=WxH sets the window (default 1280x720). PROBE_TIME=<slot> forces the time of day,
## PROBE_AWAY=<m> walks the explorer that far ahead before the use (out of the pod's light),
## PROBE_FLASH=1 turns the flashlight on. PROBE_FIRSTSET=1 prints, for the first three frames after the
## loading screen, what the engine draws there that the loading screen did not warm (its own frustum
## cull, its light pairing, the sun's shadow casters) — "FIRSTSET" lines.

var _frames := PackedFloat32Array()
var _last_t := 0
var _recording := false
var _last_idle: Node = null   # the last landing's background warm-up (WarmupIdle)

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var mode := a[0] if a.size() > 0 else "load"
	var sz := OS.get_environment("PROBE_SIZE").split("x")
	root.size = Vector2i(int(sz[0]), int(sz[1])) if sz.size() == 2 else Vector2i(1280, 720)
	process_frame.connect(_on_frame)
	var gs = root.get_node("GameState")
	gs.save_path = "user://perf_probe_save.json"
	if OS.get_environment("WARM_TRACE") == "1":   # each warm-up proxy and phase, stamped (tools/perf/gl_programs.py)
		load("res://scripts/world/warmup.gd").trace = true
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
	elif mode == "title":   # T7b: the title screen for dwell ms (its shader warm-up runs), then the landing
		var planet := a[1] if a.size() > 1 else "novaterra"
		var quality := a[2] if a.size() > 2 else "high"
		var dwell := int(a[3]) if a.size() > 3 else 10000
		var out := a[4] if a.size() > 4 else ""
		var pre_info := await _title(planet, quality, dwell)
		var res := await _load(planet, quality)
		res["title"] = pre_info
		_emit("PERF_LOAD", res, out)
	elif mode == "tour":   # T7b: first encounters with v4.2 content (GL compiles per stop: tools/perf/gl_programs.py)
		var planet := a[1] if a.size() > 1 else "novaterra"
		var quality := a[2] if a.size() > 2 else "high"
		var out := a[3] if a.size() > 3 else ""
		var res := await _load(planet, quality, false)   # (PROBE_IDLE=1: after the background warm-up is done)
		res["tour"] = await _tour(current_scene)
		_emit("PERF_TOUR", res, out)
	elif mode == "systems":   # v4.3 T2: each system's CPU per frame (process + physics), by switching it off
		var planet := a[1] if a.size() > 1 else "novaterra"
		var quality := a[2] if a.size() > 2 else "low"
		var out := a[3] if a.size() > 3 else ""
		await _load(planet, quality, false)
		var res := await _systems(current_scene)
		res["planet"] = planet
		res["quality"] = quality
		_emit("PERF_SYSTEMS", res, out)
	elif mode == "scripts":   # v4.8 P5: what each script's _process and _physics_process take, timed one by one
		var planet := a[1] if a.size() > 1 else "novaterra"
		var quality := a[2] if a.size() > 2 else "low"
		var out := a[3] if a.size() > 3 else ""
		await _load(planet, quality, false)
		var res := await _scripts(current_scene)
		res["planet"] = planet
		res["quality"] = quality
		_emit("PERF_SCRIPTS", res, out)
	elif mode == "use":
		var planet := a[1] if a.size() > 1 else "aether"
		var quality := a[2] if a.size() > 2 else "high"
		var action := a[3] if a.size() > 3 else "laser"
		var out := a[4] if a.size() > 4 else ""
		var pre_info := {}
		var res := {}
		if action == "title_start":   # v4.5: from the title screen into the game (title.gd's own scene change)
			pre_info = await _title(planet, quality, int(OS.get_environment("PROBE_TITLE_MS")) if OS.get_environment("PROBE_TITLE_MS") != "" else 10000)
		else:
			if OS.get_environment("PROBE_TITLE_MS") != "":   # T7b: through the title screen first
				pre_info = await _title(planet, quality, int(OS.get_environment("PROBE_TITLE_MS")))
			res = await _load(planet, quality, false)
		var w: Node = current_scene
		if OS.get_environment("PROBE_AWAY") != "":   # review B: the explorer walks this far from the pod (out of its light)
			var pl: Node3D = w.player
			var fwd := Vector3(-sin(pl.yaw), 0, -cos(pl.yaw))
			var p: Vector3 = pl.global_position + fwd * float(OS.get_environment("PROBE_AWAY"))
			pl.global_position = Vector3(p.x, w.hf.height_at(p.x, p.z) + 1.2, p.z)
			res["pod_dist_m"] = snappedf(Vector2(p.x - w._pod_pos.x, p.z - w._pod_pos.z).length(), 0.1)
		if OS.get_environment("PROBE_FLASH") == "1":   # the flashlight on (with PROBE_TIME=night)
			w.player.flashlight.visible = true
		if action == "cave_out":   # v4.5: into the cave first (not measured), until it shows
			w.enter_cave()
			var guard := 0
			while guard < 6000 and (current_scene == null or not current_scene.has_method("exit_cave") or current_scene.get("player") == null or root.get_node_or_null("SceneCover") != null):
				guard += 1
				await process_frame
		var drive = load("res://scripts/perf_drive.gd").new()   # loaded now: it needs the autoloads
		root.add_child(drive)   # outside the world: it lives on through a warp's scene change
		drive.start(current_scene, action)
		var r: Dictionary = await drive.finished
		r["load_total_ms"] = res.get("total_ms", -1)
		r["pod_dist_m"] = res.get("pod_dist_m", -1)
		r["time"] = OS.get_environment("PROBE_TIME")
		r["title"] = pre_info
		var idle = _last_idle
		if idle != null and is_instance_valid(idle):
			r["idle_steps"] = idle.steps
			r["idle_left"] = idle.queue.size()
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
	gs.forced_time = OS.get_environment("PROBE_TIME")   # review B: e.g. night (the flashlight's light states)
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
	if OS.get_environment("WARM_TRACE") == "1" and w.has_method("warm_context"):
		# the draws shown now that the loading screen did not warm (what the first frame may compile)
		var wu = load("res://scripts/world/warmup.gd")
		var eye: Vector3 = w.player.camera.global_position
		for e in wu.draws(w, w.warm_context()):
			if wu.is_drawn(e["sig"]):
				continue
			for n in e["nodes"]:
				if (n as Node3D).is_visible_in_tree() and not (n is CPUParticles3D and not n.emitting):
					print("UNWARM %s %.0f m %s" % [e["kind"], wu.distance_of(e, eye), str(n.get_path()).substr(0, 90)], " ", e["sig"].substr(0, 70))
					break
	_stamp("load_end")
	if OS.get_environment("PROBE_FIRSTSET") == "1" and w.has_method("first_frame_draws"):
		# what the first frames draw that is not warmed in that light state (the loading screen's set, again)
		var wu = load("res://scripts/world/warmup.gd")
		for f in 3:
			var draws: Array = wu.draws(w, w.warm_context())
			var cam: Camera3D = w.player.camera
			print("FIRSTSET frame %d cam %s yaw %.3f pitch %.3f" % [f, str(cam.global_position.snappedf(0.01)), w.player.yaw, cam.rotation.x])
			# the engine's own frustum cull (AABB) against the warm-up's: draws in view not warmed in any state
			var by_node := {}
			for e in draws:
				for n in e["nodes"]:
					by_node[n] = e
			var shadow_dist: float = w.sky.sun.directional_shadow_max_distance if w.sky.sun.shadow_enabled else 0.0
			var mine: Dictionary = wu.seen(cam, draws, w.sky.sun)
			for id in RenderingServer.instances_cull_convex(cam.get_frustum(), w.get_world_3d().scenario):
				var n = instance_from_id(id)
				if n != null and not by_node.has(n) and (n as Node3D).is_visible_in_tree() and not n.has_meta("warmup_proxy"):
					print("FIRSTSET frame %d engine-in-view NOT-LISTED %s %s" % [f, n.get_class(), str(n.get_path()).substr(0, 90)])
				if n == null or not by_node.has(n) or not (n as Node3D).is_visible_in_tree():
					continue
				var e: Dictionary = by_node[n]
				if not mine.has(e["sig"]) or not wu.is_drawn(e["sig"]):
					var g := n as GeometryInstance3D
					var box: AABB = wu._world_aabb(n)
					print("FIRSTSET frame %d engine-in-view %s seen=%s drawn=%s %.0f m %s  %s | far %.0f range %.0f-%.0f vparent %s in_range %s frustum %s" % [f, e["kind"], mine.has(e["sig"]), wu.is_drawn(e["sig"]), wu.distance_of(e, cam.global_position), str(n.get_path()).substr(0, 70), e["sig"].substr(0, 40), cam.far, g.visibility_range_begin, g.visibility_range_end, str(g.visibility_parent), wu._in_range(n, box, cam.global_position), wu._in_frustum(box, cam.get_frustum())])
			# light states: the warm-up's (sphere / cone reach) against the engine's light pairing (AABB overlap)
			var lights: Array = wu.lights_under(w)
			var paired := {}   # light -> {instance id: true}
			for l in lights:
				var ids := {}
				for id in RenderingServer.instances_cull_aabb(wu.light_box(l), w.get_world_3d().scenario):
					ids[id] = true
				paired[l] = ids
			for sig in mine:
				for n in mine[sig]:
					var o := false
					var sp := false
					for l in lights:
						if not (l as Node3D).is_visible_in_tree() or (l as Light3D).light_cull_mask & (n as VisualInstance3D).layers == 0:
							continue
						if paired[l].has(n.get_instance_id()):
							o = o or l is OmniLight3D
							sp = sp or l is SpotLight3D
					var eng := ("o" if o else "") + ("s" if sp else "")
					var me: String = wu.lit_state([n], lights)
					if eng != me:
						var lb := ""
						for l in lights:
							if paired[l].has(n.get_instance_id()):
								lb += "%s %s " % [l.name, str(wu.light_box(l))]
						print("FIRSTSET frame %d LIGHT mine=[%s] engine-aabb=[%s] drawn_in_engine_state=%s %s %s | box %s | lights %s" % [f, me, eng, wu.drawn_in(sig, eng), str(n.get_path()).substr(0, 70), sig.substr(0, 50), str(wu._world_aabb(n)), lb])
			# shadow casters near the eye the warm-up did not count (shadow only, or outside the view)
			for e in draws:
				if mine.has(e["sig"]) or wu.is_drawn(e["sig"]):
					continue
				for n in e["nodes"]:
					var g := n as GeometryInstance3D
					if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or not g.is_visible_in_tree():
						continue
					var dd: float = wu._distance_to(wu._world_aabb(n), cam.global_position)
					if dd < shadow_dist:
						print("FIRSTSET frame %d CASTER %s cast=%d %.0f m %s  %s" % [f, e["kind"], g.cast_shadow, dd, str(n.get_path()).substr(0, 70), e["sig"].substr(0, 50)])
						break
			var groups: Dictionary = w.first_frame_draws(draws)
			for st in groups:
				for e in groups[st]:
					print("FIRSTSET frame %d [%s] %s %.0f m %s  %s" % [f, st, e["kind"], wu.distance_of(e, cam.global_position), str(e["node"].get_path()).substr(0, 80), e["sig"].substr(0, 60)])
			await process_frame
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
	# T7b: PROBE_IDLE=1 waits for the background warm-up (WarmupIdle) and reports when it reached the
	# warp and when it was done (ms after landing), with the frame times meanwhile
	var idle = w.get("warm_idle")
	_last_idle = idle
	if OS.get_environment("PROBE_IDLE") == "1" and idle != null:
		_frames = PackedFloat32Array()
		_recording = true
		var frames := 0
		var by_kind := {}   # the longest frame after each kind of warm-up step (proxy, warp_build ...), and how many
		var quiet := 0.0    # the longest frame without a warm-up step
		while is_instance_valid(idle) and not idle.is_done() and frames < int(OS.get_environment("PROBE_IDLE_FRAMES") if OS.get_environment("PROBE_IDLE_FRAMES") != "" else "3000"):
			await process_frame
			frames += 1
			var ms: float = _frames[_frames.size() - 1] if _frames.size() > 0 else 0.0
			if is_instance_valid(idle) and idle.get("last_step_frame") == Engine.get_process_frames() - 1:
				var k: String = idle.last_kind
				if not by_kind.has(k):
					by_kind[k] = [0, 0.0]
				by_kind[k][0] += 1
				by_kind[k][1] = maxf(by_kind[k][1], snappedf(ms, 0.1))
			else:
				quiet = maxf(quiet, ms)
		if is_instance_valid(idle) and idle.is_done() and idle.done_ms < 0:
			await process_frame   # (done_ms is set in its next frame)
		_recording = false
		_stamp("idle_end")
		var ft := _frames.duplicate()
		ft.sort()
		res["idle"] = {"done_ms": idle.done_ms, "warp_reached_ms": idle.warp_reached_ms, "steps": idle.steps, "waits": idle.waits,
			"frames": frames, "frame_median_ms": ft[ft.size() / 2] if ft.size() > 0 else 0.0, "frame_peak_ms": _peak(ft),
			"left": idle.queue.size(), "by_kind": by_kind, "quiet_peak_ms": snappedf(quiet, 0.1),
			"over_100": Array(ft).filter(func(v): return v > 100.0).size(), "over_250": Array(ft).filter(func(v): return v > 250.0).size()}
	if free_after:
		w.queue_free()
		current_scene = null
		await process_frame
	return res

## T7b: walks the explorer to v4.2 content met for the first time — Nova Terra's city characters near
## (≤ 20 m) and at their mid / far detail, Elena and Victor, the shops; elsewhere a rock, a cliff (rock
## strata), the sky bodies overhead, a school of swimmers under water, a hostile that alerts and
## attacks. "PROBE_T tour:<stop>" starts each stop (the GL compiles after it belong to that stop).
func _tour(w: Node) -> Array:
	var stops := []
	var nt: Node = w.get_node_or_null("NovaTerra")
	var pl: Node3D = w.player
	var hf = w.hf
	if nt != null:
		var market: Node3D = nt.get_node_or_null("Market")
		if market != null:
			var c := market.global_position
			for st in [["crowd_far", 140.0], ["crowd_mid", 55.0], ["crowd_near", 14.0]]:
				stops.append([st[0], c + Vector3(st[1], 0, 0), c])
		for n in nt.get_children():
			if n is Node3D and (str(n.name) in ["Elena", "Victor"] or str(n.name).begins_with("Shop_")):
				var p: Vector3 = (n as Node3D).global_position
				stops.append([str(n.name), p + Vector3(0, 0, 5.0), p])
	else:
		for mmi in w.find_children("rock_*", "MultiMeshInstance3D", true, false):
			var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
			if mm != null and mm.instance_count > 0:
				var rp: Vector3 = (mmi as Node3D).global_transform * mm.get_instance_transform(0).origin
				stops.append(["rock", rp + Vector3(6, 0, 0), rp])
				break
		var best := Vector3.ZERO
		var steep := 1.0
		var o: Vector3 = pl.global_position
		for i in range(-8, 9):
			for j in range(-8, 9):
				var q := o + Vector3(i * 20.0, 0, j * 20.0)
				var ny: float = hf.normal_at(q.x, q.z).y
				if ny < steep:
					steep = ny
					best = Vector3(q.x, hf.height_at(q.x, q.z), q.z)
		stops.append(["strata", best + Vector3(25, 0, 0), best])
		stops.append(["sky", o, o + Vector3(0, 100, -40)])
		for c in w.creatures:
			if c.species.get("move", "") in ["swim", "water"] and c.is_alive():
				stops.append(["underwater_school", c.global_position + Vector3(0, 0.5, 3), c.global_position])
				break
		for c in w.creatures:
			if c.get("brain") != null and c.is_alive():
				stops.append(["hostile", Vector3.INF, c])
				break
	var done := []
	for s in stops:
		_stamp("tour:" + str(s[0]))
		if s[1] == Vector3.INF:   # a hostile 7 m ahead, warned and let loose (its attack's effects)
			var c = s[2]
			var fwd := Vector3(-sin(pl.yaw), 0, -cos(pl.yaw))
			var p: Vector3 = pl.global_position + fwd * 7.0
			c.global_position = Vector3(p.x, hf.height_at(p.x, p.z), p.z)
			c.set("home", c.global_position)
			for i in 150:
				await process_frame
				root.get_node("GameState").oxygen = 100.0
				if root.get_node("GameState").dead:
					root.get_node("GameState").respawn()
		else:
			var p: Vector3 = s[1]
			if not p.is_finite():
				continue
			var ground: float = hf.height_at(p.x, p.z)
			pl.global_position = Vector3(p.x, maxf(ground, p.y) + 1.2, p.z)
			var d: Vector3 = s[2] - pl.global_position
			pl.set_look(atan2(-d.x, -d.z), atan2(d.y, Vector2(d.x, d.z).length()))
			for i in 12:
				await process_frame
		done.append(str(s[0]))
	_stamp("tour_end")
	return done

## T7b: the title screen for `dwell` ms as the current scene (its shader warm-up, WarmupPre, runs);
## what the warm-up got done.
func _title(planet: String, quality: String, dwell: int) -> Dictionary:
	var gs = root.get_node("GameState")
	gs.reset()
	gs.quality = quality
	gs.run_seed = 1234
	gs.intro_seen = true
	var t = load("res://scenes/title.tscn").instantiate()
	t.selected_planet = planet
	root.add_child(t)
	current_scene = t
	_stamp("title_start")
	var t0 := Time.get_ticks_msec()
	var title_frames := 0
	while Time.get_ticks_msec() - t0 < dwell:
		await process_frame
		title_frames += 1
	var pre = t.find_child("WarmupPre", true, false)
	_stamp("title_end")
	return {"dwell_ms": dwell, "frames": title_frames, "steps": pre.steps if pre else -1,
		"done_ms": pre.done_ms if pre else -1, "left": pre.queue.size() if pre else -1}

## v4.3 T2: the CPU a frame spends in each system (its _process and _physics_process, children included):
## the frame's process + physics time with the system on, minus with it switched off (process_mode
## DISABLED), averaged over FRAMES frames each, every system twice in alternation. Systems: each child of
## the world, the creatures, the swim schools, the city crowd and characters, the autoloads.
func _systems(w: Node) -> Dictionary:
	const FRAMES := 240
	const CYCLES := 5
	var idle = w.get("warm_idle")
	if idle != null:
		idle.process_mode = Node.PROCESS_MODE_DISABLED   # (its work changes over time: not a system's cost)
	for i in 300:
		await process_frame   # settle (the terrain, the ground cover, the first AI ticks)
	# by script path: this tool compiles before the autoloads, so it names no game class
	var schools: Array = _by_script(w, "res://scripts/creatures/swim_school.gd")
	var groups := {}
	var still: Node = null   # a child that runs nothing: its "cost" is the measurement's noise
	for c in w.get_children():
		if not (c in w.get("creatures")) and not (c in schools) and c != idle:
			if _runs(c):
				groups[str(c.name)] = [c]
			elif still == null:
				still = c
	if still != null:
		groups["noise (%s)" % still.name] = [still]
	groups["creatures"] = w.get("creatures").filter(func(c): return is_instance_valid(c) and not (c in schools))
	groups["swim_schools"] = schools
	groups["crowd"] = _by_script(w, "res://scripts/world/crowd.gd")
	groups["city_npcs"] = _by_script(w, "res://scripts/world/city_npc.gd")
	for n in ["StoryDirector", "GameState", "Events", "Audio", "Music"]:
		if root.has_node(n):
			groups["autoload:" + n] = [root.get_node(n)]
	var cost := {}
	var frame := 0.0
	for g in groups:   # on, off, on, off ... (the shared machine's load drifts): the median difference
		var nodes: Array = groups[g].filter(func(n): return is_instance_valid(n))
		if nodes.is_empty():
			continue
		var diffs := PackedFloat32Array()
		for cycle in CYCLES:
			var on: float = await _cpu_ms(FRAMES)
			var modes := []
			for n in nodes:
				modes.append(n.process_mode)
				n.process_mode = Node.PROCESS_MODE_DISABLED
			var off: float = await _cpu_ms(FRAMES)
			for i in nodes.size():
				nodes[i].process_mode = modes[i]
			diffs.append(on - off)
			frame += on / CYCLES
		diffs.sort()
		cost[g] = snappedf((diffs[(CYCLES - 1) / 2] + diffs[CYCLES / 2]) * 0.5, 0.01)
	var counts := {}
	for g in groups:
		counts[g] = groups[g].size()
	return {"frame_ms": snappedf(frame / maxf(1.0, cost.size()), 0.01), "cost_ms": cost, "counts": counts}

## v4.8 P5: every running script's _process and _physics_process, called here in place of the engine and
## timed: {"file.gd": [ms a frame, nodes]}, the dearest first. A minute less than `systems` (which switches
## whole systems off and compares) and per script, but it misses what a script makes the engine do later in
## the frame (a label laid out, a buffer uploaded).
func _scripts(w: Node) -> Dictionary:
	const FRAMES := 240
	for i in 120:
		await process_frame
	var runs := []
	for n in [root] + root.find_children("*", "", true, false):
		var sc: Script = n.get_script()
		if sc == null or n == self or (w.get("warm_idle") == n):
			continue
		for m in [["_process", n.is_processing()], ["_physics_process", n.is_physics_processing()]]:
			if m[1] and n.has_method(m[0]) and n.can_process():
				runs.append([n, m[0], sc.resource_path.get_file()])
	for x in runs:   # the engine leaves them to this loop
		if x[1] == "_process":
			x[0].set_process(false)
		else:
			x[0].set_physics_process(false)
	var us := {}
	var count := {}
	for x in runs:
		us[x[2]] = 0
		count[x[2]] = count.get(x[2], 0) + 1
	for f in FRAMES:
		await process_frame
		for x in runs:
			if not is_instance_valid(x[0]) or not x[0].is_inside_tree():
				continue
			var t := Time.get_ticks_usec()
			x[0].call(x[1], 1.0 / 60.0)
			us[x[2]] += Time.get_ticks_usec() - t
	var rows := us.keys()
	rows.sort_custom(func(p, q): return us[p] > us[q])
	var out := {}
	var total := 0.0
	for k in rows:
		var ms: float = us[k] / 1000.0 / FRAMES
		total += ms
		if ms >= 0.005:
			out[k] = [snappedf(ms, 0.001), count[k]]
	return {"scripts_ms": snappedf(total, 0.01), "scripts": out}

## Whether the node or one under it has a _process or _physics_process running.
func _runs(n: Node) -> bool:
	if n.is_processing() or n.is_physics_processing():
		return true
	for c in n.get_children():
		if _runs(c):
			return true
	return false

func _by_script(w: Node, path: String) -> Array:
	return w.find_children("*", "", true, false).filter(func(n): return n.get_script() != null and (n.get_script() as Script).resource_path == path)

## The mean process + physics CPU (ms) over the next n frames.
## (Trimmed: the slowest 15% of the frames left out — other work on a shared machine, GC.)
func _cpu_ms(n: int) -> float:
	var v := PackedFloat32Array()
	for i in n:
		await process_frame
		v.append(Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))
	v.sort()
	var t := 0.0
	var k := int(n * 0.85)
	for i in k:
		t += v[i]
	return t / maxf(1.0, k) * 1000.0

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
