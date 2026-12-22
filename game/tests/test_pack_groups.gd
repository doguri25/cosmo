extends "res://tests/test_case.gd"
## v4.8 P1: which pack each file goes into (tools/pack_rules.gd), worked out from the game's data.

const Rules = preload("res://tools/pack_rules.gd")
const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Regions = preload("res://data/regions.gd")

static var _built := {}

func _groups() -> Dictionary:
	if _built.is_empty():
		_built = Rules.build()
	return _built

func _pack_of(path: String) -> String:
	return _groups()["files"].get(path.trim_prefix("res://"), "core")

func test_the_games_own_data_groups_without_errors() -> void:
	var g := _groups()
	assert_eq(g["errors"], [], "grouping errors")
	assert_eq(g["planets"].keys().size(), Planets.ORDER.size(), "every planet has its packs")
	for f in g["files"]:
		assert_true(FileAccess.file_exists("res://" + f) or ResourceLoader.exists("res://" + f), "%s exists" % f)

func test_every_need_of_a_planet_is_in_core_or_its_packs() -> void:
	var g := _groups()
	for pid in Planets.ORDER:
		var mounted: Array = g["planets"][pid]
		assert_eq(mounted[0], "planet." + pid, "its own maps come first")
		for f in g["needs"][pid]:
			var pack: String = g["files"].get(f, "core")
			assert_true(pack == "core" or pack in mounted, "%s: %s is in %s" % [pid, f, pack])

func test_a_planet_has_every_model_its_species_can_show() -> void:
	# (independent of the rules' own walk: every species record, by the planets that name it)
	for sp in Species.all():
		var where: Array = [Species.GATE] + (sp.get("planets", [sp["planet"]]) as Array)
		for t in ["creature_%s.glb", "creature_%s_lod.glb", "creature_%s_far.glb"]:
			var f: String = "assets/models/creatures/" + t % sp["archetype"]
			if not ResourceLoader.exists("res://" + f):
				continue
			for pid in where:
				if sp.get("colossal", false) and pid == Species.GATE and not pid in sp.get("planets", []):
					continue
				assert_true(f in _groups()["needs"][pid], "%s needs %s (%s)" % [pid, f, sp["id"]])

func test_the_planted_horrors_travel_too() -> void:
	# the two v4.7 plants are species like the others (species_v47.gd); a model is told apart from one
	# whose name it starts with
	for m in ["eye_bloom", "maw_pitcher"]:
		var pack := _pack_of("assets/models/creatures/creature_%s.glb" % m)
		assert_true(pack.begins_with("fauna."), "%s is in a creature pack (%s)" % [m, pack])
		assert_eq(_pack_of("assets/models/creatures/creature_%s_lod.glb" % m), pack, "its far version travels with it")

func test_far_versions_and_textures_travel_with_their_model() -> void:
	var known := {}
	for sp in Species.all():
		known[sp["archetype"]] = true
	for f in _groups()["files"]:
		if not String(f).begins_with("assets/models/creatures/"):
			continue
		var m := Rules.owner_of(f, known.keys())
		assert_true(m != "", "%s has an owner" % f)
		var near := "assets/models/creatures/creature_%s.glb" % m
		if ResourceLoader.exists("res://" + near):
			assert_eq(_pack_of(f), _pack_of(near), "%s travels with %s" % [f, near])

func test_a_planet_downloads_no_animal_it_does_not_have() -> void:
	var g := _groups()
	for pid in Planets.ORDER:
		for pack in g["planets"][pid]:
			if String(pack).begins_with("fauna."):
				for f in g["packs"][pack]:
					assert_true(f in g["needs"][pid], "%s fetches %s for nothing" % [pid, f])

func test_what_the_core_scenes_show_stays_in_core() -> void:
	# the title, the planet info, the terminal (its map tab included), the codex, the picture cards and
	# the intro run before any add-on is there
	for pid in Planets.ORDER:
		for r in Regions.ids(pid):
			assert_eq(_pack_of("assets/terrain/%s_map.png" % Regions.stem(pid, r)), "core", "the map picture of %s" % pid)
	for f in _groups()["files"]:
		for dir in ["assets/icons", "assets/portraits", "assets/illustrations", "assets/murals", "assets/intro", "assets/story", "assets/fonts", "scripts", "data", "scenes", "ui", "shaders"]:
			assert_false(String(f).begins_with(dir + "/"), "%s is shown by a core scene" % f)
	assert_eq(_pack_of("assets/models/ship/lander.glb"), "core", "the lander stands on every planet")
	assert_eq(_pack_of("assets/thirdparty/beacon.glb"), "core", "every landing site has the beacon")
	assert_eq(_pack_of("assets/audio/music_intro.ogg"), "core", "the title's music")

func test_shared_things_are_shared_once() -> void:
	assert_eq(_pack_of("assets/models/ship/arcadia.glb"), "ship")
	assert_eq(_groups()["ship"], ["ship"])
	assert_eq(_pack_of("assets/textures/sky/pano_corvus.png"), "sky.corvus")
	assert_eq(_pack_of("assets/audio/market_murmur.ogg"), "city")
	assert_true("city" in _groups()["planets"]["novaterra"] and not "city" in _groups()["planets"]["pyro"], "the city is Nova Terra's")
	assert_eq(_pack_of("assets/audio/amb_pyro_cave.ogg"), "planet.pyro", "the cave's ambience comes with the planet")

func test_a_species_without_a_model_or_a_model_without_a_species_is_an_error() -> void:
	var dir := "res://assets/models/creatures/creature_"
	var got := Rules.fauna_groups({"moth": ["aether", "architect"], "ghost": ["aether"]}, [dir + "moth.glb", dir + "moth_lod.glb", dir + "stray.glb"])
	assert_eq(got["errors"].size(), 2, str(got["errors"]))
	assert_true(String(got["errors"][0]).contains("ghost") and String(got["errors"][1]).contains("stray"), str(got["errors"]))
	assert_eq(got["packs"], {"fauna.aether": [dir + "moth.glb", dir + "moth_lod.glb"]})

func test_models_with_the_same_planets_share_a_pack() -> void:
	var dir := "res://assets/models/creatures/creature_"
	var files := []
	for m in ["moth", "moth_queen", "worm", "eel", "strider"]:
		files += [dir + m + ".glb", dir + m + "_lod.glb"]
	var got := Rules.fauna_groups({"moth": ["aether", "architect"], "moth_queen": ["aether", "architect"],
		"worm": ["aether", "pyro", "architect"], "eel": ["architect"], "strider": ["aether"]}, files)
	assert_eq(got["errors"], [])
	assert_eq(got["packs"]["fauna.aether"].size(), 4)
	assert_eq(got["packs"]["fauna.worm"], [dir + "worm.glb", dir + "worm_lod.glb"])
	assert_eq(got["hosts"]["fauna.worm"], ["aether", "pyro", "architect"])
	assert_eq(got["packs"]["fauna.eel"].size(), 2, "the gate world's own")
	assert_eq(got["packs"]["fauna.strider"].size(), 2, "a colossus one planet has and the gate world does not")
	assert_eq(Rules.owner_of(dir + "moth_queen_lod.glb", ["moth", "moth_queen"]), "moth_queen")

func test_what_a_file_loads_by_itself_is_mounted_with_it() -> void:
	# ext_resource paths of scenes and models: in core, or in the same pack
	var g := _groups()
	for f in g["deps"]:
		var mine: String = g["files"].get(f, "core")
		for d in g["deps"][f]:
			var there: String = g["files"].get(d, "core")
			assert_true(there == "core" or there == mine, "%s (%s) loads %s (%s)" % [f, mine, d, there])

## A preload() or a scene's own resource is loaded with its script, which may be before any add-on is
## mounted (the title's scripts load most of the game's): such a file must be in core.
func test_no_script_or_scene_preloads_a_file_of_an_add_on() -> void:
	assert_eq(_pack_of("res://assets/models/ship/arcadia.glb"), "ship", "(it can tell)")
	var bad := []
	var seen := 0
	var dirs := ["res://"]
	var pre := RegEx.create_from_string("preload\\(\"(res://[^\"]+)\"")
	var ext := RegEx.create_from_string("ext_resource[^\\n]*path=\"(res://[^\"]+)\"")
	while not dirs.is_empty():
		var d: String = dirs.pop_back()
		for sub in DirAccess.get_directories_at(d):
			if not (sub.begins_with(".") or sub in ["tests", "tools"]):
				dirs.append(d.path_join(sub))
		for f in DirAccess.get_files_at(d):
			var re: RegEx = pre if f.ends_with(".gd") else (ext if f.ends_with(".tscn") or f.ends_with(".tres") else null)
			if re == null:
				continue
			for m in re.search_all(FileAccess.get_file_as_string(d.path_join(f))):
				seen += 1
				if _pack_of(m.get_string(1)) != "core":
					bad.append("%s -> %s" % [f, m.get_string(1)])
	assert_true(seen > 50, "looked at %d" % seen)
	assert_eq(bad, [])

## Every baked map file (heights, biomes, meta, the v4.8 shading and soft borders) leaves the core pack: a
## kind of file the rules do not name would go to everybody. Only the map's picture stays (the terminal).
func test_no_map_data_stays_in_the_core_pack() -> void:
	for f in DirAccess.get_files_at("res://assets/terrain"):
		if Planets.ALL.has(f.get_slice("_", 0)) and not f.ends_with("_map.png") and not f.ends_with(".import"):
			assert_eq(_pack_of("assets/terrain/" + f), "planet." + f.get_slice("_", 0), f)

## The same from the other side: what a planet's real world holds once it is built, in every region, is in
## core or in its packs (a file the data does not name would be missing on the web without a word: the
## game asks exists() and shows less). PACK_WORLDS=all looks at every planet (minutes).
func test_a_built_world_holds_only_files_of_core_and_its_packs() -> void:
	# (the headless renderer, on leaving Mnemosyne and Lumen: a material goes before its mesh)
	expect_error("Parameter \"material\" is null")
	var groups := _groups()
	var ids: Array = Planets.ORDER if OS.get_environment("PACK_WORLDS") == "all" else ["novaterra", "nyx", "architect"]
	for id in ids:
		for region in Regions.ids(id):
			GameState.reset()
			GameState.quality = "high"
			# (static caches keep some of an earlier world's models: only what this one brought counts)
			var before := {}
			for f in groups["files"]:
				if ResourceLoader.has_cached("res://" + f):
					before[f] = true
			var w = load("res://scripts/world/planet_world.gd").new()
			w.headless_fast = true
			tree.root.add_child(w)
			await tree.process_frame
			await w.load_planet(id, region)
			for _i in 5:
				await tree.process_frame
			var mine := {}
			for p in groups["planets"][id]:
				mine[p] = true
			var held := 0
			var bad := []
			for f in groups["files"]:
				if ResourceLoader.has_cached("res://" + f):
					held += 1
					if not before.has(f) and not mine.has(groups["files"][f]):
						bad.append("%s (%s)" % [f, groups["files"][f]])
			assert_true(held > 2, "%s:%s holds %d files of its packs" % [id, region, held])
			assert_eq(bad, [], "%s:%s" % [id, region])
			w.queue_free()
			for _i in 3:
				await tree.process_frame
			Warmup.release()
