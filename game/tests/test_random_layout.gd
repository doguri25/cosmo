extends "res://tests/test_case.gd"
## v3.1 T1: objects are placed at random each run (spec v3.1 §2).

func _world(id: String, seed_value: int) -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	GameState.reset()
	GameState.run_seed = seed_value
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

## Positions of creatures and the first instance of every prop MultiMesh.
func _snapshot(w: Node) -> Array:
	var out := []
	for c in w.creatures.slice(0, 12):
		out.append(c.global_position.snapped(Vector3.ONE * 0.01))
	for mmi in w.find_children("*", "MultiMeshInstance3D", true, false):
		var mm: MultiMesh = mmi.multimesh
		if mm and mm.instance_count > 0 and not String(mmi.get_path()).contains("Crowd"):
			out.append((mmi.global_transform * mm.get_instance_transform(0)).origin.snapped(Vector3.ONE * 0.01))
	return out

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

func test_seed_for_stable() -> void:
	var keep := GameState.run_seed
	GameState.run_seed = 5
	var a := GameState.seed_for("aether:props")
	assert_eq(GameState.seed_for("aether:props"), a, "same key, same seed")
	assert_true(GameState.seed_for("aether:creatures") != a, "different purpose, different seed")
	assert_true(a >= 0, "non-negative seed")
	GameState.run_seed = 6
	assert_true(GameState.seed_for("aether:props") != a, "a new run gives a new seed")
	GameState.reset()
	assert_eq(GameState.run_seed, 6, "reset (new game) keeps the run seed")
	GameState.run_seed = keep

func test_props_and_creatures_differ_by_seed() -> void:
	var w1 = await _world("aether", 101)
	var s1 := _snapshot(w1)
	await _free(w1)
	var w2 = await _world("aether", 202)
	var s2 := _snapshot(w2)
	await _free(w2)
	assert_true(s1.size() > 10, "snapshot has creatures and props (%d)" % s1.size())
	assert_true(s1 != s2, "another run places creatures and props elsewhere")

func test_same_run_same_layout() -> void:
	var w1 = await _world("aether", 303)
	var s1 := _snapshot(w1)
	await _free(w1)
	var w2 = await _world("aether", 303)   # back from the cave in the same run
	var s2 := _snapshot(w2)
	await _free(w2)
	assert_eq(s1, s2, "the same run seed reproduces the layout")

func test_ruins_differ_by_seed() -> void:
	var hf := HeightField.load_planet("mnemosyne")
	var L := Layout.get_planet("mnemosyne")
	var a: Array = Ruins.plan_sites(hf, L, "mnemosyne", 11)
	var b: Array = Ruins.plan_sites(hf, L, "mnemosyne", 22)
	var a2: Array = Ruins.plan_sites(hf, L, "mnemosyne", 11)
	assert_eq(a.size(), L["ruins"].size(), "one site per ruin")
	assert_eq(a, a2, "same seed, same sites")
	assert_true(a.map(func(s): return s["c"]) != b.map(func(s): return s["c"]), "another seed moves the ruins")
	var types := a.map(func(s): return s["type"])
	assert_eq(types, L["ruins"].map(func(r): return r["type"]), "the same set of ruins")

func test_sites_valid_across_seeds() -> void:
	for pid in ["mnemosyne", "verdant", "solaris", "abyssia", "lumen"]:
		var hf := HeightField.load_planet(pid)
		var L := Layout.get_planet(pid)
		var land := Layout.v2(L["landing"])
		var cave := Layout.v2(L["cave"]["entrance"]) if L["cave"].has("entrance") else Vector2(1e6, 1e6)
		for sd in [1, 2, 3, 4]:
			var fallbacks := 0
			for s in Ruins.plan_sites(hf, L, pid, sd):
				var c: Vector2 = s["c"]
				if s.get("fallback", false):
					fallbacks += 1
					continue
				assert_true(absf(c.x) <= 640.0 and absf(c.y) <= 640.0, "%s/%d %s inside the world" % [pid, sd, s["type"]])
				assert_true(c.distance_to(land) >= 40.0, "%s/%d %s away from the landing pod" % [pid, sd, s["type"]])
				assert_true(c.distance_to(cave) >= 40.0, "%s/%d %s away from the cave entrance" % [pid, sd, s["type"]])
				if s["type"] == "floating_rock":
					continue
				var b := hf.biome_at(c.x, c.y)
				assert_true(b != HeightField.BIOME_RIVER and b != HeightField.BIOME_CAVE and b != HeightField.BIOME_LANDING and b != HeightField.BIOME_ZONE,
					"%s/%d %s not on a river, cave, landing or hazard zone" % [pid, sd, s["type"]])
				assert_true(hf.height_at(c.x, c.y) >= hf.water_level + 1.0, "%s/%d %s above water" % [pid, sd, s["type"]])
				assert_true(Placement.flat_enough(hf, c, float(s["r"]), Placement.tolerance(float(s["r"]))), "%s/%d %s on flat ground" % [pid, sd, s["type"]])
			assert_true(fallbacks <= 1, "%s/%d found its own sites (%d fell back)" % [pid, sd, fallbacks])

func test_world_uses_planned_sites() -> void:
	var w = await _world("mnemosyne", 404)
	var r: Ruins = w.find_child("Ruins", true, false)
	var expected: Array = Ruins.plan_sites(w.hf, w.layout, "mnemosyne", GameState.seed_for("mnemosyne:ruins"))
	assert_eq(r.sites.map(func(s): return s["c"]), expected.map(func(s): return s["c"]), "the world builds the ruins at the planned sites")
	await _free(w)

func test_url_seed_param() -> void:
	var keep := GameState.run_seed
	var Boot = load("res://scripts/boot.gd")
	Boot.apply_args({"seed": "42"})
	assert_eq(GameState.run_seed, 42, "?seed= fixes the run")
	Boot.apply_args({"seed": "abc"})
	assert_eq(GameState.run_seed, 42, "a bad seed is ignored")
	GameState.run_seed = keep

## Rewards must not depend on where a run put the site: a fossil scanned in one run pays
## nothing in the next run, even though it stands somewhere else.
func test_fossil_reward_once_across_runs() -> void:
	var w1 = await _world("abyssia", 601)
	var f1: Array = w1.scan_targets().filter(func(t): return String(t.get("title", "")).contains("늑골"))
	assert_true(f1.size() >= 1, "fossils to scan")
	var sp := GameState.science
	f1[0]["on_scan"].call()
	assert_true(GameState.science > sp, "first scan pays")
	var d := GameState.to_dict()
	await _free(w1)
	GameState.run_seed = 602
	var w2 = load("res://scripts/world/planet_world.gd").new()
	w2.headless_fast = true
	GameState.from_dict(d)
	tree.root.add_child(w2)
	await tree.process_frame
	await w2.load_planet("abyssia")
	var f2: Array = w2.scan_targets().filter(func(t): return String(t.get("title", "")).contains("늑골"))
	var sp2 := GameState.science
	f2[0]["on_scan"].call()
	assert_eq(GameState.science, sp2, "the same fossil in a new run pays nothing")
	await _free(w2)
