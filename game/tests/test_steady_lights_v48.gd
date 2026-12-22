extends "res://tests/test_case.gd"
## v4.8 P3: at high quality every 3D scene holds a dim omni and a dim spot light that reach all of it
## (SteadyLights), so each draw has one light variant whatever light comes near; at low quality there are
## none, and the light states are warmed as before.

func _world(id: String, quality: String, fast := false) -> Node:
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
	GameState.quality = "high"
	Warmup.release()

## Every draw of a high world, near and far, in view and out: lit by both kinds of light, always.
func test_a_high_world_has_one_light_state() -> void:
	var w = await _world("aether", "high", true)
	assert_true(w.has_node("SteadyLights"), "the steady lights are there")
	var lights := Warmup.lights_under(w)
	var seen := {}
	for e in Warmup.draws(w, w.warm_context()):
		for n in e["nodes"]:
			if (n as Node3D).is_visible_in_tree():
				seen[Warmup.lit_state([n], lights)] = str(n.get_path())
	assert_eq(seen.keys(), ["os"], "one state for all (%s)" % seen)
	# and whatever the explorer switches on or walks past
	for l in lights:
		if not SteadyLights.among([l]):
			(l as Light3D).visible = not (l as Light3D).visible
	var again := {}
	for e in Warmup.draws(w, w.warm_context()):
		for n in e["nodes"]:
			if (n as Node3D).is_visible_in_tree():
				again[Warmup.lit_state([n], lights)] = true
	assert_eq(again.keys(), ["os"], "every lamp switched over: still one")
	assert_eq(Warmup.states_near(w.player.global_position, 30.0, lights), ["os"])
	assert_eq(Warmup.states_of(lights), ["os"])
	await _free(w)

## They light nothing one can see, cast no shadow, and the warm-up's own draws never take them for theirs.
func test_the_steady_lights_do_not_show() -> void:
	var s := SteadyLights.new()
	tree.root.add_child(s)
	var omni: OmniLight3D = s.get_node("SteadyOmni")
	var spot: SpotLight3D = s.get_node("SteadySpot")
	for l in [omni, spot]:
		assert_true(l.light_energy <= 0.001 and l.light_specular == 0.0, "%s is too dim to see" % l.name)
		assert_false(l.shadow_enabled, "%s casts no shadow" % l.name)
	for p in [Vector3.ZERO, Vector3(1500, -200, -1500), Vector3(-1500, Warmup.STAGE_UP, 1500)]:
		var box := AABB(p, Vector3.ONE)
		assert_true(Warmup.light_box(omni).intersects(box) and Warmup.light_box(spot).intersects(box), "both reach %s" % p)
	s.free()
	var host := Node3D.new()
	SteadyLights.add(host, "low")
	assert_eq(host.get_child_count(), 0, "low: none")
	SteadyLights.add(host, "high")
	SteadyLights.add(host, "high")
	assert_eq(host.get_child_count(), 1, "high: once")
	host.free()

## A low world is lit as it was: its draws keep their light states, and all of them are warmed.
func test_a_low_world_keeps_its_light_states() -> void:
	var w = await _world("aether", "low", true)
	assert_false(w.has_node("SteadyLights"), "no steady lights on a phone")
	assert_eq(Warmup.states_for("low"), ["", "o", "s", "os"])
	assert_eq(Warmup.states_for("high"), ["os"])
	await _free(w)

## The cave and the warp too.
func test_the_cave_and_the_warp_have_them() -> void:
	for q in ["high", "low"]:
		GameState.reset()
		GameState.quality = q
		var cave = load("res://scripts/cave/cave_world.gd").new()
		cave.headless_fast = true
		tree.root.add_child(cave)
		await tree.process_frame
		cave.build("aether")
		assert_eq(cave.has_node("SteadyLights"), q == "high", "%s: the cave" % q)
		await _free(cave)
		tree.set_meta("warp_target", "verdant")
		var ws = load("res://scenes/warp.tscn").instantiate()
		ws.change_scene = false
		var vp := SubViewport.new()
		tree.root.add_child(vp)
		vp.add_child(ws)
		await tree.process_frame
		assert_eq(ws.has_node("SteadyLights"), q == "high", "%s: the warp" % q)
		assert_eq(Warmup.states_of(Warmup.lights_under(ws)), ["os"] if q == "high" else ["", "o"], "%s: the states its draws meet" % q)
		vp.queue_free()
		tree.remove_meta("warp_target")
		await tree.process_frame

## The point of it: what a high landing's loading screen draws. One step per draw and its shadow pass; no
## draw twice in different light, and what is at hand done whole.
func test_a_high_landing_warms_each_draw_once() -> void:
	Warmup.release()
	var w = await _world("aether", "high")
	assert_eq(w.warm_counts.keys().filter(func(st): return not st in ["os", "shadow"]), [], "one light state (%s)" % w.warm_counts)
	for e in Warmup.draws(w.tools.fx, w.warm_context()) + Warmup.draws(w.player, w.warm_context()):
		assert_true(Warmup.is_done(e["sig"]), "%s (at hand) is done" % e["node"].name)
	for item in w.warm_idle.queue:
		if item.has("e"):
			assert_true(item["state"] in ["os", "shadow"], "the idle warm-up too")
	await _free(w)

## A draw keeps its eight real lights of each kind: the steady ones have places of their own.
func test_the_per_object_light_limit_makes_room() -> void:
	assert_true(int(ProjectSettings.get_setting("rendering/limits/opengl/max_lights_per_object")) >= 9)
	assert_true(int(ProjectSettings.get_setting("rendering/limits/opengl/max_renderable_lights")) >= 33)
