extends "res://tests/test_case.gd"
## v3 W6: the Corvus sector — four new worlds behind the Boreas gate (spec v3 §2).

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const NEW := ["mnemosyne", "abyssia", "terminus", "lumen"]
const CaveWorld = preload("res://scripts/cave/cave_world.gd")

func test_corvus_opens_after_boreas_gate() -> void:
	GameState.reset()
	GameState.start_story(GameState.role_id)   # v4.6 §F: the sector locks are the story's (free exploration opens all)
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
	for want in ["boreas_gate", "corvus_core_1", "corvus_core_3", "corvus_gate", "lyra_core_1"]:
		assert_true(ids.has(want), "chapter " + want)
	assert_false(ids.has("corvus_signal"), "Corvus is no longer only a signal")
	assert_eq(Sectors.gate_of("corvus"), "lumen", "Lumen-0 is the Corvus gate")
	assert_eq(Sectors.core_total("corvus"), 3, "three Corvus core worlds")

func test_corvus_save_roundtrip() -> void:
	GameState.reset()
	GameState.start_story(GameState.role_id)   # (story: Corvus opens by the Boreas gate)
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

## v4.6 §F: free exploration may start on a Corvus world, never on its gate (the story starts at Nova Terra).
func test_title_offers_corvus_worlds_but_not_the_gate() -> void:
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	for id in NEW:
		assert_eq(t.planet_buttons.has(id), not Sectors.is_gate(id), id + (" is not a starting world" if Sectors.is_gate(id) else " is a starting world"))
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
		# out of the landing's shelter (v4.4: the respawn point is sheltered like the pod)
		var out: Vector3 = w.spawn_point() + (w.spawn_point() - w.pod_position()).normalized() * 30.0
		w.player.global_position = Vector3(out.x, w.hf.height_at(out.x, out.z) + 1.0, out.z)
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

func _clear_sector(sector: String) -> void:
	for id in Sectors.core_planets(sector):
		GameState.cores[id] = true
	GameState.cores[Sectors.gate_of(sector)] = true

func _texts(root: Node) -> String:
	var all := []
	for l in root.find_children("*", "Label", true, false):
		all.append(l.text)
	return "\n".join(all)

## Final review: clearing the Boreas gate must announce Corvus (now open), not an ending
## that points to Lyra; only the last open sector's gate is the ending.
func test_gate_screen_announces_next_sector() -> void:
	GameState.reset()
	_clear_sector("boreas")
	assert_eq(Progression.last_cleared_sector(), "boreas", "Boreas gate cleared")
	var r: Dictionary = Progression.gate_report("boreas")
	assert_eq(r["next"], "corvus", "next sector")
	assert_true(r["next_open"] and not r["final"], "Corvus is open; not the ending")
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("ending")
	await tree.process_frame
	var shown := _texts(term)
	assert_true(shown.contains("코르비스 성계"), "the gate screen names Corvus")
	assert_false(shown.contains("리라"), "and does not point to Lyra yet")
	assert_false(shown.contains("보레아스는 첫 구간"), "no Boreas-only text")
	assert_true(CaveWorld.core_message(true, 0, 0, "", "코르비스 성계").contains("코르비스 성계"), "the cave message names the new sector")
	var said := []
	var cb := func(t): said.append(t)
	Events.lens_say.connect(cb)
	GameState.claimed = {}
	for ch in Progression.chapters():
		if ch["id"] != "boreas_gate" and Progression.is_complete(ch):
			GameState.claimed[ch["id"]] = true
	Events.quest_changed.emit()
	Events.lens_say.disconnect(cb)
	assert_true(said.size() >= 1, "the next chapter's radio line still plays after a gate: %s" % [said])
	_clear_sector("corvus")
	r = Progression.gate_report("corvus")
	assert_eq(r["next"], "lyra", "after Corvus comes Lyra")
	assert_true(r["next_open"] and not r["final"], "v4: the Corvus gate opens Lyra; the ending moved to Nyx-0")
	term.open("ending")
	await tree.process_frame
	shown = _texts(term)
	assert_true(shown.contains("코르비스 성계") and shown.contains("리라"), "the gate screen names Corvus and Lyra")
	term.queue_free()
	GameState.reset()
