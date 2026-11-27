extends "res://tests/test_case.gd"
## v3 W6: the Corvus sector — four new worlds behind the Boreas gate (spec v3 §2).

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const NEW := ["mnemosyne", "abyssia", "terminus", "lumen"]

func test_corvus_opens_after_boreas_gate() -> void:
	GameState.reset()
	assert_true(Sectors.is_open("boreas"), "first sector always open")
	assert_false(Sectors.is_open("corvus"), "Corvus closed before the Boreas gate")
	assert_false(Travel.can_go("mnemosyne"), "cannot warp to Corvus yet")
	GameState.cores["architect"] = true
	assert_true(Sectors.is_open("corvus"), "Boreas gate cleared opens Corvus")
	assert_true(Travel.can_go("mnemosyne"), "Corvus worlds reachable")
	assert_false(Travel.can_go("lumen"), "the Corvus gate still needs Corvus cores")
	for id in ["mnemosyne", "abyssia", "terminus"]:
		GameState.cores[id] = true
	assert_true(Travel.can_go("lumen"), "all Corvus cores open Lumen-0")
	GameState.reset()

func test_chapters_include_corvus() -> void:
	var ids := Progression.chapter_ids()
	for want in ["boreas_gate", "corvus_core_1", "corvus_core_3", "corvus_gate", "lyra_signal"]:
		assert_true(ids.has(want), "chapter " + want)
	assert_false(ids.has("corvus_signal"), "Corvus is no longer only a signal")
	assert_eq(Sectors.gate_of("corvus"), "lumen", "Lumen-0 is the Corvus gate")
	assert_eq(Sectors.core_total("corvus"), 3, "three Corvus core worlds")

func test_corvus_save_roundtrip() -> void:
	GameState.reset()
	GameState.cores["architect"] = true
	GameState.cores["mnemosyne"] = true
	Progression.check()
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_true(GameState.cores.has("mnemosyne"), "Corvus core kept")
	assert_true(GameState.claimed.has("corvus_core_1"), "Corvus chapter reward kept")
	assert_true(Sectors.is_open("corvus"), "Corvus still open after loading")
	GameState.reset()

func test_title_starts_in_first_sector_only() -> void:
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	for id in NEW:
		assert_false(t.planet_buttons.has(id), id + " is not a starting world")
	t.queue_free()

func test_new_planets_complete() -> void:
	var River = load("res://scripts/river/river.gd")
	var CaveWorld = load("res://scripts/cave/cave_world.gd")
	var CaveGenerator = load("res://scripts/cave/cave_generator.gd")
	for id in NEW:
		var p: Dictionary = Planets.ALL.get(id, {})
		assert_false(p.is_empty(), id + " defined")
		if p.is_empty():
			continue
		assert_eq(p["sector"], "corvus", id + " in Corvus")
		assert_true(Planets.ORDER.has(id), id + " listed in ORDER")
		assert_true(Hazards.for_planet(id).size() >= 2, id + " has 2+ hazards")
		for h in Hazards.for_planet(id) + Hazards.for_cave(id):
			assert_true(ScienceNotes.ALL.has(h["note_id"]), "%s note %s" % [h["id"], h["note_id"]])
		assert_true(Species.for_planet(id).size() >= 3, id + " has 3+ species")
		assert_true(River.KINDS.has(p["river"]["kind"]), id + " river kind")
		assert_true(CaveWorld.ROCK.has(id), id + " cave rock colour")
		assert_true(CaveGenerator.THEME_HAZARD.has(id), id + " cave hazard theme")
		assert_true(PropsScatter.STYLE.has(id) and PropsScatter.SETS.has(id), id + " props")
		assert_true(ResourceLoader.exists("res://assets/audio/amb_%s.ogg" % id), id + " ambience")
		assert_true(FileAccess.file_exists("res://assets/terrain/%s_h.bin" % id), id + " terrain baked")
		assert_false(Layout.get_planet(id).is_empty(), id + " layout")
	for sp in Species.ALL:
		assert_true(ResourceLoader.exists("res://assets/models/creatures/creature_%s.glb" % sp["archetype"]), sp["id"] + " model")

func test_new_worlds_load_and_hazards_run() -> void:
	# headless dummy renderer noise also seen on Architect-0 (see test_world.gd)
	expect_error("material_get_instance_shader_parameters")
	for id in NEW:
		GameState.reset()
		var w = load("res://scripts/world/planet_world.gd").new()
		w.headless_fast = true
		tree.root.add_child(w)
		await tree.process_frame
		await w.load_planet(id)
		assert_true(w.creatures.size() > 10, "%s creatures (%d)" % [id, w.creatures.size()])
		var hd: HazardDirector = w.find_child("HazardDirector", true, false)
		assert_true(hd != null, id + " hazards")
		if hd:
			for hid in hd.events:
				hd.events[hid].force_active()
			for i in 20:
				hd._process(0.05)
		if id == "terminus":
			assert_true(w.player.get("_push") != null, "player exists")
			assert_true(hd.wind_now().length() > 1.0, "terminator wind pushes")
		if id == "abyssia":
			assert_true(w.player.shake > 0.0, "infrasound / tidal quake shake the view")
		w.queue_free()
		await tree.process_frame

func test_tidal_lock_terrain() -> void:
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("terminus")
	var m: ShaderMaterial = w.terrain.material
	assert_true(float(m.get_shader_parameter("side_strength")) > 0.0, "day side / night side colouring")
	w.queue_free()
	await tree.process_frame
