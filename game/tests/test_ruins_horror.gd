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

## The observatory's open slot must face sunrise (the lesson says so).
func test_observatory_gap_faces_sun() -> void:
	var w = await _world("mnemosyne")
	var r: Ruins = w.find_child("Ruins", true, false)
	var obs: Array = r.sites.filter(func(st): return st["type"] == "observatory")
	assert_eq(obs.size(), 1, "one observatory")
	var c: Vector2 = obs[0]["c"]   # placed at random each run (spec v3.1 §2)
	var az := []
	for n in w.find_children("*", "Node3D", true, false):
		if String(n.scene_file_path).ends_with("observatory_stone.glb") and not n.has_meta("solstice"):
			var d := Vector2(n.global_position.x, n.global_position.z) - c
			az.append(fposmod(rad_to_deg(atan2(d.x, -d.y)), 360.0))
	assert_eq(az.size(), 8, "eight standing stones")
	az.sort()
	var best := 0.0
	var mid := 0.0
	for i in az.size():
		var a: float = az[i]
		var b: float = az[(i + 1) % az.size()] + (360.0 if i == az.size() - 1 else 0.0)
		if b - a > best:
			best = b - a
			mid = fposmod((a + b) * 0.5, 360.0)
	var sun := TimeOfDay.sunrise_az(w.planet)   # spec v3.1 §3.3: the gap marks sunrise
	var off := absf(wrapf(mid - sun, -180.0, 180.0))
	assert_true(off < 2.0, "the open slot faces sunrise (gap centre %.1f°, sunrise %.1f°)" % [mid, sun])
	w.queue_free()
	await tree.process_frame

## Final review: head tracking reached the v2 animals too, whose heads could spin 180°.
## Walking creatures turn their head at most 70° from the body; rooted plants may swivel.
func test_walking_creature_head_turn_is_limited() -> void:
	var found: Creature = null
	var w = null
	for pid in ["mnemosyne", "verdant", "glacies"]:
		w = await _world(pid)
		for c in w.creatures:
			if c.head != null and c.species["move"] != "static" and not c.species["aggressive"]:
				found = c
				break
		if found:
			break
		w.queue_free()
		await tree.process_frame
	assert_true(found != null, "a walking creature with a head")
	if found:
		var worst := 0.0
		for i in 40:
			var back: Vector3 = -found.global_transform.basis.z.normalized()   # models face +Z
			w.player.global_position = found.global_position + back * 6.0 + Vector3(0, 1, 0)
			found._process(0.1)
			worst = maxf(worst, absf(wrapf(found.head.rotation.y, -PI, PI)))
		assert_true(worst <= deg_to_rad(70.0) + 0.01, "head turned at most 70° (%.0f°)" % rad_to_deg(worst))
	w.queue_free()
	await tree.process_frame

## v3 §12: giants (leviathan, void jelly) are seen from afar — drawn and animated to ~600 m;
## ordinary creatures keep the short ranges.
func test_giants_seen_and_animated_from_afar() -> void:
	var w = await _world("abyssia")
	var giants: Array = w.creatures.filter(func(c): return c.is_giant())
	var ids := {}
	for g in giants:
		ids[g.species["id"]] = true
	assert_true(ids.has("leviathan") and ids.has("void_jelly"), "leviathans and void jellies are giants: %s" % [ids.keys()])
	var small: Array = w.creatures.filter(func(c): return not c.is_giant())
	assert_true(small.size() > 0, "ordinary creatures too")
	for g in giants:
		for mi in g.find_children("*", "MeshInstance3D", true, false):
			if mi.visibility_range_end > 0.0 and mi.visibility_range_end < 100.0:
				continue   # name label
			assert_true(mi.visibility_range_end >= 580.0, "%s drawn to ~600 m (%.0f)" % [g.species["id"], mi.visibility_range_end])
	for c in small:
		for mi in c.find_children("*", "MeshInstance3D", true, false):
			assert_true(mi.visibility_range_end <= 260.0, "%s keeps the short range (%.0f)" % [c.species["id"], mi.visibility_range_end])
	# keep walking / bobbing 500 m away
	for id in ["leviathan", "void_jelly"]:
		var g: Creature = giants.filter(func(c): return c.species["id"] == id)[0]
		var p0: Vector3 = g.position
		w.player.global_position = g.global_position + Vector3(500, 0, 0)
		for i in 30:
			g._process(0.1)
		assert_true(g.position.distance_to(p0) > 0.3, "%s keeps moving 500 m away (%.2f m)" % [id, g.position.distance_to(p0)])
	var c0: Creature = small.filter(func(c): return c.species["move"] != "static")[0] if small.any(func(c): return c.species["move"] != "static") else small[0]
	var q0: Vector3 = c0.position
	var r0: Vector3 = c0.rotation
	w.player.global_position = c0.global_position + Vector3(500, 0, 0)
	for i in 30:
		c0._process(0.1)
	assert_true(c0.position.is_equal_approx(q0) and c0.rotation.is_equal_approx(r0), "an ordinary creature 500 m away stays idle")
	w.queue_free()
	await tree.process_frame
