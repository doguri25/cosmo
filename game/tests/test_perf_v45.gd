extends "res://tests/test_case.gd"
## v4.5 §1: no hitch on the first use of a tool or at a scene change.
##  * the tool effects (and what the explorer carries) are warmed behind the landing's loading screen in
##    every light state, not in idle frames after it (a tool used in the first second, while moving);
##  * on a phone (low quality) the tool lights light no world draw: the first scan or shot gives no
##    terrain, water or rock a light variant it never had (the scanner's 1.2 s stall in software GL);
##  * the background warm-up leaves the first seconds after a loading screen alone, and on a phone a
##    menu moment is not stuck behind a world item at the head of its queue (deferred v4.4 #5);
##  * the warp builds its scene behind a cover, and the loading screens are up before the heavy work.
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func _world(id: String, quality: String = "low", fast: bool = false) -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = fast
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.release()

## What the explorer has at hand: the tool effects and the explorer's own draws.
func _at_hand(w: Node) -> Array:
	return Warmup.draws(w.tools.fx, w.warm_context()) + Warmup.draws(w.player, w.warm_context())

# ------------------------------------------------------------------ the first use of a tool
func test_tool_effects_are_built_during_loading() -> void:
	for q in ["low", "high"]:
		Warmup.release()
		var w = await _world("aether", q)
		var hand := _at_hand(w)
		assert_true(Warmup.draws(w.tools.fx, w.warm_context()).size() >= 6, "%s: the tool effects are listed (%d)" % [q, hand.size()])
		for e in hand:
			assert_true(Warmup.is_done(e["sig"]), "%s: %s warmed in every light state behind the loading screen (left: %s)" % [q, e["node"].name, Warmup.states_left(e["sig"])])
		var sigs := {}
		for e in hand:
			sigs[e["sig"]] = true
		for item in w.warm_idle.queue:
			assert_false(item.has("e") and sigs.has(item["e"]["sig"]), "%s: %s is not left for the idle frames" % [q, item.get("e", {}).get("node", "?")])
		await _free(w)

## A creature 7 m in front of the explorer, the view on it.
func _creature_ahead(w: Node) -> Creature:
	var c: Creature = null
	for k in w.creatures:
		if not (k is Colossus) and not k.species["aggressive"] and k.species["move"] in ["ground", "static"]:
			c = k
			break
	if c == null:
		return null
	var fwd := Vector3(-sin(w.player.yaw), 0, -cos(w.player.yaw))
	var p: Vector3 = w.player.global_position + fwd * 7.0
	c.set_process(false)
	c.global_position = Vector3(p.x, w.hf.height_at(p.x, p.z), p.z)
	var aim: Vector3 = c.aim_point() - w.player.camera.global_position
	w.player.set_look(w.player.yaw, atan2(aim.y, Vector2(aim.x, aim.z).length()))
	return c

## Every material and mesh the world's draws use (instance ids).
func _resources(w: Node) -> Dictionary:
	var out := {}
	for n in w.find_children("*", "GeometryInstance3D", true, false):
		if n.has_meta("warmup_proxy"):
			continue
		var g := n as GeometryInstance3D
		if g.material_override:
			out[g.material_override.get_instance_id()] = "mat " + str(n.name)
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		elif n is CPUParticles3D:
			mesh = (n as CPUParticles3D).mesh
		if mesh != null:
			out[mesh.get_instance_id()] = "mesh " + str(n.name)
			for s in mesh.get_surface_count():
				var m := mesh.surface_get_material(s)
				if m != null:
					out[m.get_instance_id()] = "mat " + str(n.name)
	return out

## The light state each world draw near the explorer is in now ({sig: state}).
func _world_states(w: Node) -> Dictionary:
	var out := {}
	var lights: Array = Warmup.lights_under(w)
	var eye: Vector3 = w.player.camera.global_position
	for e in Warmup.draws(w, w.warm_context()):
		var near: Array = e["nodes"].filter(func(n): return Warmup.distance_of({"nodes": [n]}, eye) < 80.0 and not w.tools.fx.is_ancestor_of(n))
		if not near.is_empty():
			out[e["sig"]] = Warmup.lit_state(near, lights)
	return out

## CPU (headless): the first scan creates no material or mesh, and on a phone (low) it switches on no
## light that reaches a world draw — no terrain / water / rock light variant is new on first use.
func test_first_scanner_use_builds_nothing_new() -> void:
	var w = await _world("verdant", "low", true)
	var c := _creature_ahead(w)
	assert_true(c != null, "a calm creature to scan")
	for i in 3:
		await tree.process_frame
	var before := _resources(w)
	var states := _world_states(w)
	for tool in ["scanner", "laser"]:
		w.tools.select(tool)
		w.tools.holding = true
		for i in 4:
			await tree.process_frame
		assert_eq(_world_states(w), states, "%s held: every world draw stays in the light state it had" % tool)
		for l in [w.tools.muzzle_light, w.tools.impact_light, w.tools.scan_light]:
			assert_false((l as Light3D).visible, "%s held on a phone: the tool light %s stays off" % [tool, l.get_class()])
		w.tools.holding = false
		await tree.process_frame
	var created := []
	var after := _resources(w)
	for id in after:
		if not before.has(id):
			created.append(after[id])
	assert_eq(created, [], "the first scan and shot create no material or mesh")
	await _free(w)

func test_tool_lights_stay_at_high_quality() -> void:
	var w = await _world("verdant", "high", true)
	_creature_ahead(w)
	w.tools.select("scanner")
	w.tools.holding = true
	await tree.process_frame
	assert_true(w.tools.scan_light.visible, "the scanner's light at high quality")
	w.tools.select("laser")
	await tree.process_frame
	assert_true(w.tools.muzzle_light.visible, "the laser's flash light at high quality")
	w.tools.holding = false
	await _free(w)

# ------------------------------------------------------------------ the background warm-up
## Review focus 1: the background warm-up leaves the first seconds after a loading screen to the explorer
## (≤ 3 links in the 3 s after it: the first-frame draws were warmed behind it).
func test_idle_warmup_waits_after_the_loading_screen() -> void:
	WarmupIdle.mobile_override = 0
	Warmup.release()
	var w = await _world("aether", "low")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	assert_true(not idle.queue.is_empty(), "something is left for the idle frames")
	var t0 := Time.get_ticks_msec()
	var first := -1
	while Time.get_ticks_msec() - t0 < WarmupIdle.START_DELAY_MS + 2500:
		await tree.process_frame
		if idle.steps > 0:
			first = Time.get_ticks_msec() - idle.started_ms
			break
	assert_true(first >= WarmupIdle.START_DELAY_MS - 50, "the first idle warm frame comes %d ms after the loading screen (at least %d)" % [first, WarmupIdle.START_DELAY_MS])
	await _free(w)

## Deferred v4.4 #5: on a phone a menu moment warms what is at hand and the warp, even when a world
## item (a draw the world made after the landing) heads the queue: the queue is not stuck behind it.
func test_idle_warmup_is_not_stuck_behind_its_first_item() -> void:
	WarmupIdle.mobile_override = 1
	WarmupIdle.start_delay_ms = 0
	Warmup.release()
	var w = await _world("aether", "low")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)
	for i in 40:
		await tree.process_frame
	var rest: Array = idle.queue.filter(func(it): return it.has("e") and not it.get("hand", false))
	assert_true(rest.size() >= 2, "world items queued (%d)" % rest.size())
	var hand_e: Dictionary = rest[1]["e"]
	var hand := {"e": hand_e, "state": rest[1]["state"], "aside": false, "hand": true}   # what is at hand, behind a world item
	idle.queue = [rest[0], hand]
	var head: Dictionary = rest[0]
	w.player.add_look(0.01, 0.0)   # in play the phone would wait 1.5 s
	w.ui_open = true                 # the terminal opens
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and idle.queue.has(hand):
		await tree.process_frame
	assert_false(idle.queue.has(hand), "the at-hand item behind it warmed during the menu moment")
	assert_true(idle.queue.has(head), "the world item at the head still waits for play")
	w.ui_open = false
	await _free(w)
