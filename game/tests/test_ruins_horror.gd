extends "res://tests/test_case.gd"
## v3 W9: Architect ruins, cosmic-horror giants, floating islands (spec v3 §3, §4, §2).

func _world(id: String) -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise (see test_world.gd)
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func test_base6_puzzle() -> void:
	assert_eq(Ruins.decode_base6([1, 3]), 9, "13 (base 6) = 9")
	assert_eq(Ruins.decode_base6([2, 0, 5]), 77, "205 (base 6) = 77")
	assert_eq(Ruins.encode_base6(77), [2, 0, 5], "77 = 205 (base 6)")
	assert_eq(Ruins.encode_base6(0), [0], "zero")
	for level in ["elementary", "middle", "high"]:
		var qs: Array = Ruins.puzzle(level, 7)
		assert_eq(qs.size(), 3, "three questions at " + level)
		for q in qs:
			assert_true(q["choices"].has(q["answer"]), "answer among the choices")
			assert_eq(q["choices"].size(), 4, "four choices")
	var easy: Array = Ruins.puzzle("elementary", 3)
	var hard: Array = Ruins.puzzle("high", 3)
	assert_true(easy[0]["digits"].size() <= hard[0]["digits"].size(), "harder levels use longer numerals")

func test_murals_scannable() -> void:
	var w = await _world("mnemosyne")
	var murals: Array = w.scan_targets().filter(func(t): return String(t.get("title", "")).contains("벽화"))
	assert_true(murals.size() >= 4, "four murals to scan (%d)" % murals.size())
	var sp := GameState.science
	murals[0]["on_scan"].call()
	assert_true(GameState.science > sp, "deciphering a mural pays science points")
	var sp2 := GameState.science
	murals[0]["on_scan"].call()
	assert_eq(GameState.science, sp2, "only once")
	var obelisks: Array = w.interactables.filter(func(it): return String(it["prompt"]).contains("오벨리스크"))
	assert_true(obelisks.size() >= 3, "obelisk puzzles")
	w.queue_free()
	await tree.process_frame

func test_leviathan_tremor() -> void:
	var w = await _world("abyssia")
	var giants: Array = w.creatures.filter(func(c): return c.species["id"] == "leviathan")
	assert_true(giants.size() >= 1 and giants.size() <= 3, "a few giants (%d)" % giants.size())
	var g: Creature = giants[0]
	w.player.global_position = g.global_position + Vector3(20, 2, 0)
	w.player.shake = 0.0
	for i in 20:
		g._process(0.1)
	assert_true(w.player.shake > 0.0, "the ground shakes near a walking giant")
	w.queue_free()
	await tree.process_frame

func test_eye_flower_tracks_player() -> void:
	var w = await _world("abyssia")
	var flowers: Array = w.creatures.filter(func(c): return c.species["id"] == "oculus_bloom")
	assert_true(flowers.size() > 0, "eye flowers")
	var f: Creature = flowers[0]
	assert_true(f.head != null, "flower has a head to turn")
	w.player.global_position = f.global_position + Vector3(6, 1, 0)
	for i in 30:
		f._process(0.1)
	var to_player: Vector3 = w.player.global_position - f.head.global_position
	var look: Vector3 = f.head.global_transform.basis.z
	assert_true(Vector2(look.x, look.z).normalized().dot(Vector2(to_player.x, to_player.z).normalized()) > 0.8, "the eye turns toward the player")
	w.queue_free()
	await tree.process_frame

func test_floating_islands_solid() -> void:
	var w = await _world("lumen")
	var islands: Array = get_tree_nodes(w, "floating_island")
	assert_true(islands.size() >= 10, "floating islands (%d)" % islands.size())
	for r in islands:
		assert_true(r is CollisionObject3D, "islands can be stood on")
	w.queue_free()
	await tree.process_frame

func get_tree_nodes(root: Node, group: String) -> Array:
	return root.get_tree().get_nodes_in_group(group).filter(func(n): return root.is_ancestor_of(n))
