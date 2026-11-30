extends "res://tests/test_case.gd"

const Species = preload("res://data/species.gd")

func _load_world(id: String) -> Node:
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func test_spawn_counts() -> void:
	var w = await _load_world("pyro")
	var n: int = w.creatures.size()
	assert_true(n >= 60, "pyro creatures %d >= 60" % n)
	var allowed := {}
	for s in Species.for_planet("pyro"):
		allowed[s["id"]] = true
	for c in w.creatures:
		assert_true(allowed.has(c.species["id"]), "only pyro species")
	w.queue_free()
	# Godot's headless dummy renderer logs this for one Architect-0 material; the real
	# GL renderer does not (verified with tools/shot.gd under Xvfb).
	expect_error("material_get_instance_shader_parameters")
	var a = await _load_world("architect")
	var kinds := {}
	for c in a.creatures:
		kinds[c.species["planet"]] = true
	assert_true(kinds.size() >= 5, "architect hosts species from all planets")
	a.queue_free()

func test_spawn_not_in_water_or_river() -> void:
	var w = await _load_world("aether")
	for c in w.creatures:
		if c.species["move"] in ["water", "fly", "swim"]:   # v4.2 swimmers live under the sea (test_underwater_v42.gd)
			continue
		var p: Vector3 = c.home
		assert_false(w.hf.is_water(p.x, p.z), "%s not in water at %s" % [c.species["id"], p])
		assert_true(w.hf.biome_at(p.x, p.z) != HeightField.BIOME_RIVER, "%s not in river" % c.species["id"])
	w.queue_free()

func test_scan_completes_and_registers() -> void:
	var w = await _load_world("aether")
	var target = w.creatures[0]
	var sid: String = target.species["id"]
	assert_false(GameState.discovered.has(sid), "not yet discovered")
	var t := 0.0
	while t < 6.0 and not GameState.discovered.has(sid):
		w.tools.apply_tool_to("scanner", target, 0.1)
		t += 0.1
	assert_true(GameState.discovered.has(sid), "discovered after scanning")
	assert_true(t > 1.5 and t < 4.5, "scan takes ~3 s (took %.1f)" % t)
	w.queue_free()

func test_landing_pod_is_shelter() -> void:
	var w = await _load_world("solaris")
	assert_true(w.player_shelter_at(w.pod_position() + Vector3(3, 0, 0)), "near pod sheltered")
	assert_false(w.player_shelter_at(w.pod_position() + Vector3(60, 0, 0)), "far from pod exposed")
	w.queue_free()
