extends "res://tests/test_case.gd"

const THEMES := ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]

func _rooms(L: Dictionary) -> Array:
	var out := []
	for k in L["cells"]:
		if L["cells"][k]["room"]:
			out.append(k)
	return out

func test_deterministic() -> void:
	var a := CaveGenerator.generate(42, "pyro")
	var b := CaveGenerator.generate(42, "pyro")
	assert_eq(a["cells"].keys(), b["cells"].keys(), "same cells")
	assert_eq(a["sanctum"], b["sanctum"], "same sanctum")

func test_room_count_6_to_10() -> void:
	for s in range(1, 40):
		var n := _rooms(CaveGenerator.generate(s, "aether")).size()
		assert_true(n >= 6 and n <= 10, "seed %d rooms %d" % [s, n])

func test_all_cells_reachable_from_entrance() -> void:
	for s in range(1, 25):
		var L := CaveGenerator.generate(s, "verdant")
		var seen := {L["entrance"]: true}
		var q := [L["entrance"]]
		while not q.is_empty():
			var c: Vector2i = q.pop_front()
			for d in L["cells"][c]["conn"]:
				var n: Vector2i = c + d
				assert_true(L["cells"].has(n), "connection leads to a cell")
				if not seen.has(n):
					seen[n] = true
					q.append(n)
		assert_eq(seen.size(), L["cells"].size(), "seed %d all reachable" % s)

func test_sanctum_is_farthest_room() -> void:
	for s in range(1, 25):
		var L := CaveGenerator.generate(s, "glacies")
		var sd: int = L["cells"][L["sanctum"]]["depth"]
		for r in _rooms(L):
			assert_true(L["cells"][r]["depth"] <= sd, "sanctum deepest")
		assert_true(L["cells"][L["sanctum"]]["room"], "sanctum is a room")

func test_co2_in_lowest_rooms() -> void:
	for s in range(1, 25):
		var L := CaveGenerator.generate(s, "solaris")
		var co2 := []
		var others := []
		for r in _rooms(L):
			if r == L["sanctum"] or r == L["entrance"]:
				continue
			if L["cells"][r]["hazard"] == "co2_pool":
				co2.append(L["cells"][r]["depth"])
			else:
				others.append(L["cells"][r]["depth"])
		assert_eq(co2.size(), 2, "two CO2 rooms")
		for o in others:
			assert_true(o <= co2.min(), "CO2 rooms are the deepest non-sanctum rooms")

func test_cave_world_builds() -> void:
	for theme in ["pyro", "aether"]:
		GameState.reset()
		var cw = load("res://scripts/cave/cave_world.gd").new()
		cw.headless_fast = true
		tree.root.add_child(cw)
		await tree.process_frame
		cw.build(theme)
		assert_true(cw.player != null, "player spawned")
		assert_true(cw.scan_targets().size() >= 1, "core is a scan target")
		var floor_y: float = cw.hf.height_at(cw.player.global_position.x, cw.player.global_position.z)
		assert_true(cw.player.global_position.y > floor_y, "player above floor")
		cw.collect_core()
		assert_true(GameState.cores.has(theme), "core collected")
		cw.queue_free()
		await tree.process_frame
