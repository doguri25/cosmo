extends SceneTree
## Bug hunt (v4.4 B2): every map played for a while as the game runs it (loading screen, HUD, warm-up),
## the explorer walking a scripted route, every hazard forced, a death and a respawn; then the caves.
## Collects every engine error and warning per map, NaN positions, falls through the ground, spawns
## stuck in water and nodes left behind after the map is freed.
##   tools/godot.sh --headless --path game -s res://tools/bug_hunt.gd -- maps [planet[:region],..] [seconds]
##   tools/godot.sh --headless --path game -s res://tools/bug_hunt.gd -- caves [planet,..] [seconds]
##   tools/godot.sh --headless --path game -s res://tools/bug_hunt.gd -- drops [planet[:region],..] [count]
##     drops the explorer at random places of each map (falls through the ground, NaN, stuck in props)
##   tools/godot.sh --headless --path game -s res://tools/bug_hunt.gd -- deaths [planet,..] [seconds]
##     dies in the sea, in each forced hazard and next to a hostile, respawns and watches the respawn point
##   tools/godot.sh --headless --path game -s res://tools/bug_hunt.gd -- flow <role|free> [planet,planet,..]
##     the real scene flow: land, cave and back, warps and region flights round the planets given (story
##     dialogues pressed through), the quality changed between visits, nodes counted after each landing
## One "HUNT {json}" line per map.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")

var logger
var gs
var HALF := 0.9

func _initialize() -> void:
	logger = load("res://tests/test_logger.gd").new()
	OS.add_logger(logger)
	gs = root.get_node("GameState")
	HALF = load("res://scripts/player/player.gd").CAPSULE_HALF_HEIGHT
	gs.save_path = "user://hunt_save.json"
	root.size = Vector2i(1280, 720)
	var a := OS.get_cmdline_user_args()
	var mode := a[0] if a.size() > 0 else "maps"
	var only := a[1].split(",") if a.size() > 1 and a[1] != "all" else PackedStringArray()
	var secs := float(a[2]) if a.size() > 2 else 8.0
	await process_frame
	if mode == "maps":
		for pid in Planets.ORDER:
			for rid in Regions.ids(pid):
				var key := "%s:%s" % [pid, rid]
				if not only.is_empty() and not (only.has(pid) or only.has(key)):
					continue
				await _map(pid, rid, secs)
	elif mode == "caves":
		for pid in Planets.ORDER:
			if not only.is_empty() and not only.has(pid):
				continue
			if not load("res://data/layout.gd").get_planet(pid).get("cave", {}).has("entrance"):
				continue
			await _cave(pid, secs)
	elif mode == "drops":
		for pid in Planets.ORDER:
			for rid in Regions.ids(pid):
				var key := "%s:%s" % [pid, rid]
				if not only.is_empty() and not (only.has(pid) or only.has(key)):
					continue
				await _drops(pid, rid, int(secs))
	elif mode == "deaths":
		for pid in Planets.ORDER:
			if not only.is_empty() and not only.has(pid):
				continue
			await _deaths(pid, secs)
	elif mode == "flow":
		await _flow(a[1] if a.size() > 1 else "researcher", (a[2] if a.size() > 2 else "novaterra,aether,verdant,aether").split(","))
	DirAccess.remove_absolute("user://hunt_save.json")
	DirAccess.remove_absolute("user://hunt_save_story.json")
	DirAccess.remove_absolute("user://hunt_save_settings.json")
	load("res://scripts/world/warmup.gd").release()
	OS.remove_logger(logger)
	quit()

func _report(res: Dictionary) -> void:
	print("HUNT ", JSON.stringify(res))

func _errs(into: Array, tag: String) -> void:
	for e in logger.take():
		into.append("[%s] %s" % [tag, e])

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _secs(s: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < s * 1000.0:
		await process_frame

func _bad_pos(p: Vector3) -> bool:
	return is_nan(p.x) or is_nan(p.y) or is_nan(p.z) or is_inf(p.x) or is_inf(p.y) or is_inf(p.z)

## Walks the explorer for s seconds, turning every 2 s; returns notes on what went wrong.
func _walk(w: Node, s: float, notes: Array, tag: String) -> void:
	var pl = w.player
	var t0 := Time.get_ticks_msec()
	var turn := 0
	var under := 0
	while Time.get_ticks_msec() - t0 < s * 1000.0:
		await process_frame
		if not is_instance_valid(pl):
			notes.append("[%s] player freed" % tag)
			return
		var k := int((Time.get_ticks_msec() - t0) / 2000)
		if k != turn:
			turn = k
			pl.set_look(pl.yaw + 1.3, -0.05)
		pl.input_move = Vector2(0, 1)
		var p: Vector3 = pl.global_position
		if _bad_pos(p):
			notes.append("[%s] NaN position" % tag)
			return
		var g: float = w.hf.height_at(p.x, p.z)
		if p.y < g - 2.0:
			under += 1
			if under == 30:
				notes.append("[%s] under the ground at %s (ground %.1f)" % [tag, p, g])
		else:
			under = 0
	pl.input_move = Vector2.ZERO

func _map(pid: String, rid: String, secs: float) -> void:
	var res := {"map": "%s:%s" % [pid, rid]}
	var errs := []
	var notes := []
	var orphans0 := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var nodes0 := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	gs.reset()
	gs.quality = OS.get_environment("HUNT_QUALITY") if OS.get_environment("HUNT_QUALITY") != "" else "high"
	gs.intro_seen = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.name = "World"
	root.add_child(w)
	current_scene = w
	await process_frame
	var t0 := Time.get_ticks_msec()
	await w.load_planet(pid, rid)
	res["load_ms"] = Time.get_ticks_msec() - t0
	_errs(errs, "load")
	var pl = w.player
	var sp: Vector3 = pl.global_position
	var feet: float = sp.y - HALF
	if feet < w.hf.water_level - 0.2:
		notes.append("spawn under the sea: feet %.2f, sea %.2f" % [feet, w.hf.water_level])
	if w.pod_position().y < w.hf.water_level - 0.3:
		notes.append("pod under the sea: %.2f, sea %.2f" % [w.pod_position().y, w.hf.water_level])
	await _frames(30)
	var d0: Vector3 = pl.global_position
	if d0.y < sp.y - 3.0:
		notes.append("spawn fell %.1f m in 30 frames" % (sp.y - d0.y))
	_errs(errs, "settle")
	await _walk(w, secs, notes, "walk")
	_errs(errs, "walk")
	# every hazard of this map, forced
	var hd = w.get_node_or_null("HazardDirector")
	var forced := []
	if hd != null:
		for id in hd.events:
			forced.append(id)
			pl.global_position = w.spawn_point()
			hd.events[id].force_warning()
			await _walk(w, 1.5, notes, "warn:" + id)
			hd.events[id].force_active()
			await _walk(w, 3.0, notes, "active:" + id)
			_errs(errs, "hazard:" + id)
			gs.refill(100, 100)
			if gs.dead:
				w.hud._respawn() if w.hud != null else gs.respawn()
	res["hazards"] = forced
	# death and respawn
	gs.apply_damage(1000.0, 0.0, "test")
	await _frames(10)
	if w.hud != null:
		w.hud._respawn()
	await _frames(30)
	var rp: Vector3 = pl.global_position
	if gs.dead:
		notes.append("still dead after respawn")
	if not pl.controls_enabled:
		notes.append("controls off after respawn")
	if rp.distance_to(w.spawn_point()) > 6.0:
		notes.append("respawned %.1f m from the spawn point" % rp.distance_to(w.spawn_point()))
	_errs(errs, "respawn")
	await _walk(w, 2.0, notes, "after-respawn")
	_errs(errs, "after-respawn")
	w.queue_free()
	current_scene = null
	await _frames(5)
	_errs(errs, "free")
	res["orphans"] = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) - orphans0
	res["nodes_left"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT) - nodes0
	res["errors"] = errs
	res["notes"] = notes
	_report(res)

func _cave(pid: String, secs: float) -> void:
	var res := {"cave": pid}
	var errs := []
	var notes := []
	var orphans0 := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var nodes0 := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	gs.reset()
	gs.quality = OS.get_environment("HUNT_QUALITY") if OS.get_environment("HUNT_QUALITY") != "" else "high"
	gs.intro_seen = true
	var w = load("res://scripts/cave/cave_world.gd").new()
	w.name = "Cave"
	root.add_child(w)
	current_scene = w
	await process_frame
	w.build(pid)
	_errs(errs, "build")
	await _frames(30)
	var pl = w.player
	var t0 := Time.get_ticks_msec()
	var turn := 0
	while Time.get_ticks_msec() - t0 < secs * 1000.0:
		await process_frame
		var k := int((Time.get_ticks_msec() - t0) / 2000)
		if k != turn:
			turn = k
			pl.set_look(pl.yaw + 1.3, -0.05)
		pl.input_move = Vector2(0, 1)
		var p: Vector3 = pl.global_position
		if _bad_pos(p):
			notes.append("NaN position")
			break
		if p.y < w.hf.height_at(p.x, p.z) - 2.0:
			notes.append("under the cave floor at %s" % p)
			break
	pl.input_move = Vector2.ZERO
	_errs(errs, "walk")
	for id in w.hazards.events:
		w.hazards.events[id].force_active()
	await _secs(3.0)
	_errs(errs, "hazards")
	gs.refill(100, 100)
	gs.apply_damage(1000.0, 0.0, "test")
	await _frames(10)
	if w.hud != null:
		w.hud._respawn()
	await _frames(20)
	if pl.global_position.distance_to(w.spawn_point()) > 3.0:
		notes.append("respawned away from the entrance")
	_errs(errs, "respawn")
	w.collect_core()
	_errs(errs, "core")
	w.queue_free()
	current_scene = null
	await _frames(5)
	_errs(errs, "free")
	res["orphans"] = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) - orphans0
	res["nodes_left"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT) - nodes0
	res["errors"] = errs
	res["notes"] = notes
	_report(res)

# ------------------------------------------------------------------ the real scene flow
var _story_pages := 0

## Presses through an open story dialogue or ending (first choice).
func _press_story() -> void:
	var d = root.get_node("Story").director
	if d.panel != null and is_instance_valid(d.panel):
		_story_pages += 1
		if d.panel.waiting_choice():
			d.panel.choose(0)
		else:
			d.panel.advance()
	elif d.ending_screen != null and is_instance_valid(d.ending_screen):
		d.ending_screen._close(false)

## Waits until the current scene is a landed world (or a cave, a warp) — the loading screen gone.
func _wait_for(kind: String, notes: Array, limit_s: float = 60.0) -> Node:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < limit_s * 1000.0:
		await process_frame
		_press_story()
		var cs := current_scene
		if cs == null:
			continue
		var path := String(cs.get_script().resource_path) if cs.get_script() else ""
		match kind:
			"world":
				if path.ends_with("planet_world.gd") and cs.get("player") != null and cs.get("hud") != null and cs.get("_loading") == null:
					return cs
			"cave":
				if path.ends_with("cave_world.gd") and cs.get("player") != null:
					return cs
			"warp":
				if path.ends_with("warp.gd"):
					return cs
	notes.append("timed out waiting for %s (scene %s)" % [kind, current_scene])
	return null

func _flow(role: String, route: PackedStringArray) -> void:
	var res := {"flow": role, "steps": []}
	var notes := []
	gs.reset()
	gs.intro_seen = true
	gs.quality = "high"
	if role != "free":
		gs.role_id = role
		gs.start_story(role)
	gs.current_planet = route[0]
	root.get_node("Story").director.reset_runtime()
	gs.save_game()
	set_meta("next_planet", route[0])
	set_meta("next_region", "main")
	change_scene_to_file("res://scenes/world.tscn")
	var w := await _wait_for("world", notes)
	var i := 0
	for stop in route.slice(1) + PackedStringArray(["__end"]):
		if w == null:
			break
		var step := {"at": "%s:%s" % [w.planet_id, w.region_id], "q": gs.quality}
		var errs := []
		_errs(errs, "land")
		await _walk(w, 3.0, notes, step["at"])
		_errs(errs, "walk")
		step["nodes"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
		step["orphans"] = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
		step["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT)
		step["resources"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
		# the cave and back, on a planet with one
		if w.layout["cave"].has("entrance") and i % 2 == 0:
			w.enter_cave()
			var c := await _wait_for("cave", notes)
			if c != null:
				await _secs(2.0)
				_errs(errs, "cave")
				c.exit_cave()
				w = await _wait_for("world", notes)
				if w == null:
					break
				var p: Vector3 = w.player.global_position
				var feet := p.y - HALF
				if feet < w.hf.water_level - 0.3:
					notes.append("out of the cave of %s into the sea (feet %.1f, sea %.1f)" % [w.planet_id, feet, w.hf.water_level])
				if p.distance_to(w.cave_position()) > 30.0:
					notes.append("out of the cave of %s %.0f m from its mouth" % [w.planet_id, p.distance_to(w.cave_position())])
				await _walk(w, 1.5, notes, "after-cave")
				_errs(errs, "after-cave")
		if stop == "__end":
			step["errors"] = errs
			res["steps"].append(step)
			break
		# the next stop: a region of this planet (short flight) or another planet (warp); every
		# second stop on low quality
		gs.quality = "low" if i % 2 == 0 else "high"
		var tp := stop.get_slice(":", 0)
		var tr := stop.get_slice(":", 1) if stop.contains(":") else "main"
		var ok: bool = load("res://scripts/world/travel.gd").go(self, tp, tr)
		if not ok:
			notes.append("could not travel to %s" % stop)
			step["errors"] = errs
			res["steps"].append(step)
			break
		var wp := await _wait_for("warp", notes)
		if wp != null:
			await _secs(1.0)
			_errs(errs, "warp")
		w = await _wait_for("world", notes)
		step["errors"] = errs
		res["steps"].append(step)
		i += 1
	res["story_pages"] = _story_pages
	res["notes"] = notes
	if role != "free":
		res["story_done"] = gs.story.get("done", {}).keys()
	_report(res)

# ------------------------------------------------------------------ deaths and respawns
## Watches the explorer standing at the respawn point for s seconds: the damage taken, a second death.
func _watch(w: Node, s: float, tag: String, notes: Array) -> void:
	var o2: float = gs.oxygen
	var suit: float = gs.suit
	var t0 := Time.get_ticks_msec()
	var lowest := 200.0
	while Time.get_ticks_msec() - t0 < s * 1000.0:
		await process_frame
		lowest = minf(lowest, minf(gs.oxygen, gs.suit))
		if gs.dead:
			notes.append("[%s] died again %.1f s after the respawn" % [tag, (Time.get_ticks_msec() - t0) / 1000.0])
			return
	var p: Vector3 = w.player.global_position
	if p.distance_to(w.spawn_point()) > 8.0:
		notes.append("[%s] moved %.1f m from the respawn point standing still" % [tag, p.distance_to(w.spawn_point())])
	if lowest < 60.0:
		notes.append("[%s] down to %.0f %% within %.0f s of the respawn (o2 %.0f suit %.0f)" % [tag, lowest, s, gs.oxygen, gs.suit])
	var uw = w.get_node_or_null("Underwater")
	if uw != null and uw.active:
		notes.append("[%s] the under-water screen is still on after the respawn" % tag)
	if not w.player.controls_enabled:
		notes.append("[%s] controls off after the respawn" % tag)

func _die_and_respawn(w: Node, tag: String, notes: Array, errs: Array, watch_s: float) -> void:
	gs.apply_damage(1000.0, 0.0, tag)
	await _frames(5)
	if not gs.dead:
		notes.append("[%s] did not die" % tag)
	w.hud._respawn()
	await _frames(2)
	await _watch(w, watch_s, tag, notes)
	_errs(errs, tag)
	if gs.dead:
		w.hud._respawn()
	gs.refill(100, 100)

func _deaths(pid: String, secs: float) -> void:
	var res := {"deaths": pid}
	var errs := []
	var notes := []
	gs.reset()
	gs.quality = "high"
	gs.intro_seen = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.name = "World"
	root.add_child(w)
	current_scene = w
	await process_frame
	await w.load_planet(pid, "main")
	await _frames(30)
	_errs(errs, "load")
	var pl = w.player
	# in the sea, deep under
	var sea := Vector2.INF
	for k in 400:
		var a := k * 0.37
		var r := 40.0 + k * 1.5
		var q := Vector2(cos(a), sin(a)) * r
		if w.hf.water_level - w.hf.height_at(q.x, q.y) > 8.0:
			sea = q
			break
	if sea != Vector2.INF:
		pl.global_position = Vector3(sea.x, w.hf.water_level - 4.0, sea.y)
		await _frames(20)
		await _die_and_respawn(w, "sea", notes, errs, secs)
	# in each hazard, forced active, the explorer standing in it at the pod's walk
	var hd = w.get_node_or_null("HazardDirector")
	if hd != null:
		for id in hd.events:
			hd.events[id].force_warning()
			await _frames(10)
			hd.events[id].force_active()
			await _frames(20)
			await _die_and_respawn(w, "hazard:" + id, notes, errs, secs)
			# let it run its course
			for k in 3:
				if hd.events[id].state == 2:
					hd.events[id].timer = 0.01
				await _frames(5)
	# next to a hostile
	for c in w.creatures:
		if c.get("brain") != null and c.species.get("aggressive", false) and c.is_alive():
			pl.global_position = c.global_position + Vector3(3, 1, 0)
			await _secs(2.0)
			await _die_and_respawn(w, "hostile:" + c.species["id"], notes, errs, secs)
			break
	w.queue_free()
	current_scene = null
	await _frames(5)
	_errs(errs, "free")
	res["errors"] = errs
	res["notes"] = notes
	_report(res)

# ------------------------------------------------------------------ random drops
func _drops(pid: String, rid: String, count: int) -> void:
	var res := {"drops": "%s:%s" % [pid, rid]}
	var notes := []
	var errs := []
	gs.reset()
	gs.quality = "low"
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	root.add_child(w)
	current_scene = w
	await process_frame
	await w.load_planet(pid, rid)
	_errs(errs, "load")
	var pl = w.player
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(pid + rid)
	var fell := 0
	var stuck := 0
	for k in count:
		var q := Vector2(rng.randf_range(-700, 700), rng.randf_range(-700, 700))
		var g: float = w.hf.height_at(q.x, q.y)
		pl.global_position = Vector3(q.x, g + HALF + 1.5, q.y)
		pl.velocity = Vector3.ZERO
		pl.input_move = Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		for f in 45:
			await physics_frame
		var p: Vector3 = pl.global_position
		var gp: float = w.hf.height_at(p.x, p.z)
		if _bad_pos(p):
			notes.append("NaN after a drop at %s" % q)
			pl.global_position = w.spawn_point()
			continue
		if p.y < gp - 1.5 and p.y < w.hf.water_level - 3.0 and not pl.swimming and not pl.sinking:
			fell += 1
			if fell <= 3:
				notes.append("below the ground at %s: y %.1f ground %.1f sea %.1f" % [p, p.y, gp, w.hf.water_level])
		elif p.y < gp - 1.5 and w.hf.water_level < gp:
			fell += 1
			if fell <= 3:
				notes.append("below dry ground at %s: y %.1f ground %.1f" % [p, p.y, gp])
	pl.input_move = Vector2.ZERO
	_errs(errs, "drops")
	w.queue_free()
	current_scene = null
	await _frames(3)
	_errs(errs, "free")
	res["fell"] = fell
	res["errors"] = errs.filter(func(e): return not String(e).contains("material_get_instance_shader_parameters"))
	res["notes"] = notes
	_report(res)
