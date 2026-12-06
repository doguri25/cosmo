extends "res://tests/test_case.gd"
## v4 T3: the Lyra sector — three new worlds behind the Corvus gate (spec v4 §6).

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const CaveWorld = preload("res://scripts/cave/cave_world.gd")
const River = preload("res://scripts/river/river.gd")

const NEW := ["thalassia", "meteora", "nyx"]
## The binding planet table of the v4 plan (docs/superpowers/plans/2026-11-28-exolens-v4.md).
const TABLE := {
	"thalassia": {"name": "탈라시아-V", "short_name": "THALASSIA-V", "order": 10, "gravity_g": 0.85, "breathable": true,
		"liquid": "water", "river": "tidal", "cave_name": "해식 동굴",
		"ground": ["#2f6b5a", "#4f8f6a", "#9fbf8a", "#4a5560", "#d8cfa8"]},
	"meteora": {"name": "메테오라-III", "short_name": "METEORA-III", "order": 11, "gravity_g": 0.45, "breathable": false,
		"liquid": "water", "river": "flashflood", "cave_name": "충돌구 동굴",
		"ground": ["#5a4f4a", "#776a60", "#a89a8a", "#3e3836", "#8a7a68"]},
	"nyx": {"name": "닉스-0", "short_name": "NYX-0", "order": 12, "gravity_g": 1.1, "breathable": false,
		"liquid": "blackwater", "river": "blackwater", "cave_name": "리라 성소",
		"ground": ["#2a1830", "#3d2346", "#6b4a73", "#1c1222", "#4a3352"]},
}

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

func _clear_sector(sector: String) -> void:
	for id in Sectors.core_planets(sector):
		GameState.cores[id] = true
	GameState.cores[Sectors.gate_of(sector)] = true

func _texts(root: Node) -> String:
	var all := []
	for l in root.find_children("*", "Label", true, false):
		all.append(l.text)
	return "\n".join(all)

# ------------------------------------------------------------------ planet data
func test_lyra_planets_match_the_table() -> void:
	for id in NEW:
		var p: Dictionary = Planets.ALL.get(id, {})
		assert_false(p.is_empty(), id + " defined")
		if p.is_empty():
			continue
		var t: Dictionary = TABLE[id]
		assert_eq(p["id"], id, id + " id")
		assert_eq(p["sector"], "lyra", id + " in Lyra")
		assert_true(Planets.ORDER.has(id), id + " listed in ORDER")
		for k in ["name", "short_name", "order", "breathable", "cave_name"]:
			assert_eq(p[k], t[k], "%s %s" % [id, k])
		assert_near(float(p["gravity_g"]), float(t["gravity_g"]), 0.0001, id + " gravity")
		assert_eq(p["liquid"]["kind"], t["liquid"], id + " liquid kind")
		assert_eq(p["river"]["kind"], t["river"], id + " river kind")
		assert_true(River.KINDS.has(p["river"]["kind"]), id + " river kind exists")
		var g: Dictionary = p["ground"]
		assert_eq([g["low"], g["mid"], g["high"], g["rock"], g["sand"]], t["ground"], id + " ground colours")
		assert_false(p["is_hub"], id + " is a wild world")
		assert_false(p["unlocked_by_default"], id + " locked at start")
	assert_eq(Planets.ORDER.slice(-3), NEW, "Lyra worlds follow Corvus in warp order")

func test_lyra_planets_complete() -> void:
	for id in NEW:
		var p: Dictionary = Planets.ALL.get(id, {})
		if p.is_empty():
			assert_true(false, id + " missing")
			continue
		for k in ["type_label", "designation", "desc", "arrival", "o2_status", "atmosphere", "landing_note"]:
			assert_true(String(p.get(k, "")).length() > 3, "%s %s" % [id, k])
		assert_true(String(p["arrival"]).length() > 40 and String(p["desc"]).length() > 40, id + " texts are real sentences")
		for k in ["pressure_atm", "base_radiation", "base_magnetic", "o2_drain", "difficulty"]:
			assert_true(p.has(k), "%s %s" % [id, k])
		assert_eq(p["breathable"], float(p["o2_drain"]) == 0.0, id + " drains oxygen only when the air is not breathable")
		assert_true(String(p["liquid"]["name"]) != "" and String(p["river"]["name"]) != "", id + " liquid and river names")
		assert_true(p["recommended"].size() >= 1, id + " recommends gear")
		for it in p["recommended"]:
			assert_false(Items.by_id(it).is_empty(), "%s recommends a real item %s" % [id, it])
		assert_true(ScienceNotes.ALL.has(p["landing_note"]), id + " landing note exists")
		# four weathers with Korean labels, temperatures and colours
		for w in ["clear", "rain", "dust", "spore"]:
			var wx: Dictionary = p["weather"].get(w, {})
			assert_false(wx.is_empty(), "%s weather %s" % [id, w])
			for k in ["label", "temp", "fog", "fog_density", "sky_top", "sky_mid", "sky_bot", "sun", "sun_color", "ambient", "rain"]:
				assert_true(wx.has(k), "%s %s %s" % [id, w, k])
			assert_true(RegEx.create_from_string("[가-힣]").search(String(wx.get("label", ""))) != null, "%s %s label is Korean" % [id, w])
		# science block
		var s: Dictionary = p["science"]
		for k in ["star_system", "dist_ly", "radius_km", "orbit_period", "rot_period", "escape_vel", "temp_range", "geology", "atmo_bars", "lore"]:
			assert_true(s.has(k), "%s science %s" % [id, k])
		var total := 0
		for bar in s["atmo_bars"]:
			total += int(bar[1])
		assert_eq(total, 100, id + " atmosphere bars add up to 100 %")
		assert_true(float(s["dist_ly"]) > float(Planets.ALL["lumen"]["science"]["dist_ly"]), id + " lies beyond Corvus")

func test_lyra_skies() -> void:
	var th: Dictionary = Planets.ALL["thalassia"]["sky"]
	var moons: Array = th.get("bodies", []).filter(func(b): return b["kind"] == "moon" and float(b["size"]) >= 8.0)
	assert_eq(moons.size(), 2, "Thalassia: huge twin moons")
	var me: Dictionary = Planets.ALL["meteora"]["sky"]
	assert_true(float(me.get("ring_amt", 0.0)) > 0.5, "Meteora: the broken ring across the sky")
	assert_true(me.get("bodies", []).any(func(b): return float(b.get("ring", 0.0)) > 0.5), "Meteora: the shattered moon wears its debris ring")
	assert_true(float(me.get("meteors", 0.0)) > 0.0, "Meteora: meteor streaks")
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL["meteora"], "high")
	assert_true(float(sky.sky_mat.get_shader_parameter("meteors")) > 0.0, "meteor streaks reach the sky shader")
	sky.queue_free()
	var ny: Dictionary = Planets.ALL["nyx"]["sky"]
	assert_true(float(ny.get("nebula_amt", 0.0)) >= 0.7, "Nyx: a dense dark nebula")
	var big: Array = ny.get("bodies", []).filter(func(b): return float(b["size"]) >= 15.0 and Color(b["color"]).get_luminance() < 0.1)
	assert_eq(big.size(), 1, "Nyx: a looming dark silhouette over the horizon")
	assert_eq(Planets.ALL["nyx"].get("times", []), ["fixed"], "Nyx: eternal dusk")
	var lo := SkyWeather.new()
	tree.root.add_child(lo)
	lo.setup(Planets.ALL["thalassia"], "low")
	lo.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ sector, chapters, ending
func test_lyra_opens_after_the_corvus_gate() -> void:
	assert_eq(Sectors.ALL["lyra"]["status"], "open", "Lyra is open")
	assert_eq(Sectors.gate_of("lyra"), "nyx", "Nyx-0 is the Lyra gate")
	assert_eq(Sectors.core_planets("lyra"), ["thalassia", "meteora"], "two Lyra core worlds, in order")
	GameState.start_story(GameState.role_id)   # v4.6 §F: the sector locks are the story's
	_clear_sector("boreas")
	assert_false(Sectors.is_open("lyra"), "Lyra closed before the Corvus gate")
	assert_false(Travel.can_go("thalassia"), "no route to Thalassia yet")
	_clear_sector("corvus")
	assert_true(Sectors.is_open("lyra"), "the Corvus gate opens Lyra")
	assert_true(Travel.can_go("thalassia") and Travel.can_go("meteora"), "Lyra worlds reachable")
	assert_false(Travel.can_go("nyx"), "the Lyra gate still needs the Lyra cores")
	GameState.cores["thalassia"] = true
	assert_false(Travel.can_go("nyx"), "one core is not enough")
	GameState.cores["meteora"] = true
	assert_true(Travel.can_go("nyx"), "both Lyra cores open Nyx-0")
	for id in NEW:
		assert_true(Sectors.open_planets().has(id), id + " in the warp list")
		assert_false(Sectors.start_planets().has(id), id + " is not a starting world")

func test_lyra_chapters_and_gate_order() -> void:
	var ids := Progression.chapter_ids()
	assert_eq(ids.slice(-5), ["corvus_core_3", "corvus_gate", "lyra_core_1", "lyra_core_2", "lyra_gate"], "Lyra chapters follow the Corvus gate")
	assert_false(ids.has("lyra_signal"), "Lyra is no longer only a signal")
	var gate: Dictionary = Progression.chapters().filter(func(c): return c["id"] == "lyra_gate")[0]
	assert_true(gate["title"].contains("닉스-0"), "the gate chapter names Nyx-0")
	_clear_sector("boreas")
	_clear_sector("corvus")
	GameState.owned["heat_coat"] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "lyra_core_1", "after the Corvus gate the Lyra cores begin")
	assert_true(Progression.quest_line().contains("리라"), "quest line names Lyra")
	GameState.cores["meteora"] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "lyra_core_2", "any Lyra core counts")
	GameState.cores["thalassia"] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "lyra_gate", "then the gate")
	GameState.cores["nyx"] = true
	Progression.check()
	assert_true(Progression.is_finished(), "Nyx-0's sanctum ends the story")
	assert_true(GameState.claimed.has("lyra_gate"), "gate reward paid")

func test_ending_moves_to_nyx() -> void:
	_clear_sector("boreas")
	_clear_sector("corvus")
	var r: Dictionary = Progression.gate_report("corvus")
	assert_eq(r["next"], "lyra", "after Corvus comes Lyra")
	assert_true(r["next_open"] and not r["final"], "the Corvus gate now opens Lyra; it is not the ending")
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("ending")
	await tree.process_frame
	var shown := _texts(term)
	assert_true(shown.contains("코르비스 성계") and shown.contains("리라 성계"), "the Corvus gate screen announces Lyra")
	_clear_sector("lyra")
	assert_eq(Progression.last_cleared_sector(), "lyra", "the Lyra gate is the last one cleared")
	r = Progression.gate_report("lyra")
	assert_true(r["final"], "the Lyra gate is the ending")
	assert_eq(r["next"], "", "nothing after Lyra")
	assert_true(r["text"].contains(Quests.FINALE), "the finale text closes the Architect story")
	term.open("ending")
	await tree.process_frame
	shown = _texts(term)
	assert_true(shown.contains("리라 성계") and shown.contains("STARWAY"), "the ending names Lyra")
	assert_false(shown.contains("다음 신호"), "no further signal after the last sanctum")
	assert_true(CaveWorld.core_message(true, 0, 0, "", "").contains("별길"), "the Nyx core message is the ending line")
	term.queue_free()

## Saves that finished Corvus before v4 saw the old ending: on their next landing the gate screen
## comes back once, now announcing Lyra, and they continue with the Lyra chapters.
func test_finished_corvus_save_continues_into_lyra() -> void:
	var d := {"version": 3, "cores": ["aether", "verdant", "solaris", "pyro", "glacies", "architect", "mnemosyne", "abyssia", "terminus", "lumen"],
		"owned": ["heat_coat"], "visited": ["novaterra", "lumen"],
		"claimed": ["ch1_ready", "boreas_core_1", "boreas_core_2", "boreas_core_3", "boreas_core_4", "boreas_core_5", "boreas_gate",
			"corvus_core_1", "corvus_core_2", "corvus_core_3", "corvus_gate", "lyra_signal"]}
	GameState.from_dict(d)
	assert_true(GameState.claimed.has("corvus_gate"), "Corvus gate reward kept")
	assert_false(GameState.claimed.has("lyra_signal"), "the old signal chapter id is dropped")
	assert_eq(Progression.current_chapter()["id"], "lyra_core_1", "the story goes on in Lyra")
	assert_eq(Progression.unannounced_sector(), "lyra", "Lyra opened since this save was made")
	var tabs := []
	var said := []
	var cb_tab := func(t): tabs.append(t)
	var cb_say := func(t): said.append(t)
	Events.open_terminal.connect(cb_tab)
	Events.lens_say.connect(cb_say)
	Story.announce_open_sectors()
	Story.announce_open_sectors()
	Events.open_terminal.disconnect(cb_tab)
	Events.lens_say.disconnect(cb_say)
	assert_eq(tabs, ["ending"], "the gate screen shows once")
	assert_true(said.size() == 1 and said[0].contains(Progression.current_chapter()["transmission"]), "and the next chapter's radio line: %s" % [said])
	assert_eq(Progression.unannounced_sector(), "", "announced")
	# a fresh game never gets the catch-up screen; clearing the Corvus gate in play shows the gate
	# screen right away, which already announces Lyra
	GameState.reset()
	assert_eq(Progression.unannounced_sector(), "", "nothing to announce at the start")
	_clear_sector("boreas")
	_clear_sector("corvus")
	for ch in Progression.chapters():
		if ch["id"] != "corvus_gate" and Progression.is_complete(ch):
			GameState.claimed[ch["id"]] = true
	tabs.clear()
	Events.open_terminal.connect(cb_tab)
	Events.quest_changed.emit()
	Events.open_terminal.disconnect(cb_tab)
	assert_eq(tabs, ["ending"], "the gate screen in play")
	assert_eq(Progression.unannounced_sector(), "", "so no catch-up screen later")

# ------------------------------------------------------------------ terrain
func _water_share(hf: HeightField) -> float:
	var wet := 0
	var n := 0
	for iz in range(0, HeightField.N, 4):
		for ix in range(0, HeightField.N, 4):
			var x := -HeightField.HALF + ix * HeightField.STEP
			var z := -HeightField.HALF + iz * HeightField.STEP
			if absf(x) > 640.0 or absf(z) > 640.0:
				continue
			n += 1
			if hf.sample(ix, iz) < hf.water_level:
				wet += 1
	return float(wet) / float(n)

func test_lyra_terrain_baked_and_loadable() -> void:
	for id in NEW:
		assert_true(FileAccess.file_exists("res://assets/terrain/%s_h.bin" % id), id + " heights baked")
		assert_true(FileAccess.file_exists("res://assets/terrain/%s_biome.bin" % id), id + " biomes baked")
		assert_true(ResourceLoader.exists("res://assets/terrain/%s_map.png" % id), id + " map baked")
		var L := Layout.get_planet(id)
		assert_false(L.is_empty(), id + " layout")
		assert_true(L["cave"].has("entrance"), id + " cave entrance")
		var hf := HeightField.load_planet(id)
		assert_true(hf != null and hf.heights.size() == HeightField.N * HeightField.N, id + " loads")
		if hf == null:
			continue
		assert_true(hf.river_line.size() > 20, id + " river line")
		var l := Layout.v2(L["landing"])
		assert_true(hf.height_at(l.x, l.y) > hf.water_level + 1.0, id + " landing above the sea")
		var c := Layout.v2(L["cave"]["entrance"])
		assert_true(hf.height_at(c.x, c.y) > hf.water_level + 0.5, id + " cave mouth above the sea")
	var th := HeightField.load_planet("thalassia")
	var share := _water_share(th)
	assert_true(share > 0.55, "Thalassia is mostly sea (%.0f %% under water)" % (share * 100.0))
	for other in ["aether", "meteora", "nyx"]:
		assert_true(_water_share(HeightField.load_planet(other)) < 0.4, other + " is mostly land")
	var ocean := 0
	for b in th.biome:
		if b == HeightField.BIOME_OCEAN:
			ocean += 1
	assert_true(ocean > th.biome.size() / 3, "the archipelago's sea is ocean biome (creatures and props keep off it)")
	var me := HeightField.load_planet("meteora")
	var craters: Array = Layout.get_planet("meteora")["craters"]
	assert_true(craters.size() >= 10, "Meteora is full of craters (%d)" % craters.size())
	var dug := 0
	for cr in craters:
		var cc := Layout.v2(cr["c"])
		var r := float(cr["r"])
		if float(cr["depth"]) > 0.0 and me.height_at(cc.x + r, cc.y) > me.height_at(cc.x, cc.y) + 2.0:
			dug += 1
	assert_true(dug >= 8, "the impact craters are bowls with rims (%d)" % dug)
	assert_true(Layout.get_planet("meteora").get("volcano", false), "an impact-woken volcano for the eruptions")
	var ny := Layout.get_planet("nyx")
	assert_true(ny.get("formations", []).size() >= 8, "Nyx has strange formations")

# ------------------------------------------------------------------ caves and cores
func test_lyra_caves_and_cores() -> void:
	expect_error("material_get_instance_shader_parameters")
	for id in NEW:
		assert_true(CaveGenerator.THEME_HAZARD.has(id), id + " cave theme hazard")
		assert_false(Hazards.by_id(CaveGenerator.THEME_HAZARD.get(id, "")).is_empty(), id + " theme hazard defined")
		assert_true(Hazards.for_cave(id).size() >= 2, id + " cave hazards")
		assert_true(CaveWorld.ROCK.has(id), id + " cave rock colour")
	_clear_sector("boreas")
	_clear_sector("corvus")
	for id in NEW:
		var cw = load("res://scripts/cave/cave_world.gd").new()
		cw.headless_fast = true
		tree.root.add_child(cw)
		await tree.process_frame
		cw.build(id)
		assert_true(cw.player != null, id + " cave player")
		assert_true(cw.scan_targets().size() >= 1, id + " core altar")
		cw.collect_core()
		assert_true(GameState.cores.has(id), id + " core collected")
		cw.queue_free()
		await tree.process_frame
	assert_true(Progression.gate_cleared("lyra"), "Nyx-0's sanctum core is the Lyra gate")

# ------------------------------------------------------------------ creatures
func test_lyra_species() -> void:
	var names := {}
	for id in NEW:
		var sp: Array = Species.for_planet(id).filter(func(s): return not s.get("colossal", false) and not s.get("added", "") in ["v4.2", "v4.6"])
		assert_eq(sp.size(), 4, id + " has four new species")   # (v4.2 species: test_species_v42.gd, v4.6: test_species_v46.gd)
		var zones := {}
		var guard := false
		for s in sp:
			for k in ["id", "planet", "zone", "name", "latin", "biome", "wavelength", "biochem", "value_cr", "value_sp", "max_hp",
					"color", "dna", "desc", "deep_note", "archetype", "move", "aggressive", "scale"]:
				assert_true(s.has(k), "%s %s" % [s.get("id", "?"), k])
			assert_true(Species.ARCHETYPES.has(s["archetype"]), s["id"] + " archetype listed")
			assert_true(ResourceLoader.exists("res://assets/models/creatures/creature_%s.glb" % s["archetype"]), s["id"] + " model")
			assert_true(s["move"] in ["ground", "patrol", "fly", "water", "static"], s["id"] + " move")
			assert_true(s["zone"] in ["shore", "ocean", "canyon", "cave", "basin", "plains", "volcano"], s["id"] + " zone")
			assert_false(names.has(s["name"]), s["id"] + " unique name")
			names[s["name"]] = true
			zones[s["zone"]] = true
			if s["zone"] == "cave" and s["aggressive"]:
				guard = true
			if s.has("note"):
				assert_true(ScienceNotes.ALL.has(s["note"]), s["id"] + " first-scan note exists")
		assert_true(guard, id + " has a cave guardian")
		assert_true(zones.size() >= 3, id + " species live in different places")
		assert_true(sp.any(func(s): return s.has("note")), id + " has a first-scan science note")
	# every Lyra model is new (no reuse of an older archetype)
	var old := ["jelly", "mantis", "beetle", "manta", "flower", "mushroom", "cactus", "worm", "ooze", "drake",
		"leviathan", "eye_flower", "flesh_tree", "void_jelly", "sentinel"]
	for id in NEW:
		for s in Species.for_planet(id):
			if not s.get("colossal", false) and not s.get("added", "") in ["v4.2", "v4.6"]:
				assert_false(old.has(s["archetype"]), s["id"] + " has its own model")

# ------------------------------------------------------------------ hazards
func test_lyra_hazards_valid() -> void:
	var want := {"thalassia": ["tsunami", "quake"], "meteora": ["meteor", "eruption", "quake"], "nyx": ["quake"]}
	for id in NEW:
		var hz: Array = Hazards.for_planet(id)
		assert_true(hz.size() >= want[id].size(), id + " hazards")
		var kinds := []
		for h in hz:
			for k in ["id", "name", "planet", "kind", "dmg", "suit", "o2", "note_id", "warn_text"]:
				assert_true(h.has(k), "%s %s" % [h.get("id", "?"), k])
			assert_true(ScienceNotes.ALL.has(h["note_id"]), h["id"] + " note")
			assert_false(Education.hooked("hazard:" + h["id"], "middle").is_empty(), h["id"] + " lens quiz")
			if h["kind"] == "event":
				for k in ["scope", "warn_sec", "active_sec", "period_sec"]:
					assert_true(h.has(k), "%s %s" % [h["id"], k])
				assert_true(h["scope"] in ["global", "zones", "strikes", "river"], h["id"] + " scope")
				assert_true(float(h["warn_sec"]) >= 5.0, h["id"] + " warns 5 s ahead")
				if h["scope"] == "strikes":
					for k in ["strike_warn", "strike_every", "strike_radius"]:
						assert_true(h.has(k), "%s %s" % [h["id"], k])
				if h["scope"] == "zones":
					assert_true(Layout.get_planet(id)["hazard_zones"].any(func(z): return z["type"] == h["id"]), h["id"] + " has zones on the map")
			if h.has("disaster"):   # plan shared interface: a kind string plus flat parameters
				var k: String = h["disaster"]
				kinds.append(k)
				match k:
					"eruption": assert_true(h.has("flow_len") or h.has("vent"), h["id"] + " flow_len / vent")
					"quake": assert_true(h.has("magnitude") and h.has("rocks") and float(h["magnitude"]) <= 1.0, h["id"] + " magnitude, rocks")
					"tsunami": assert_true(h.has("flood_h") and h.has("from_deg"), h["id"] + " flood_h, from_deg")
					"meteor": assert_true(h.has("strike_every") and h.has("strike_radius") and h.has("crater_r"), h["id"] + " meteor fields")
					_: assert_true(false, h["id"] + " unknown disaster " + k)
		for k in want[id]:
			assert_true(kinds.has(k), "%s has a %s" % [id, k])
	assert_true(Hazards.for_planet("nyx").any(func(h): return h["id"].contains("infrasound")), "Nyx infrasound")
	assert_true(Hazards.for_planet("nyx").size() >= 3, "Nyx: quake, infrasound and its own hazard")

func test_lyra_worlds_load_and_hazards_run() -> void:
	expect_error("material_get_instance_shader_parameters")
	for id in NEW:
		GameState.reset()
		var w = load("res://scripts/world/planet_world.gd").new()
		w.headless_fast = true
		tree.root.add_child(w)
		await tree.process_frame
		await w.load_planet(id)
		assert_true(w.creatures.size() > 10, "%s creatures (%d)" % [id, w.creatures.size()])
		assert_true(w.props.instance_count > 100, "%s props (%d)" % [id, w.props.instance_count])
		var hd: HazardDirector = w.find_child("HazardDirector", true, false)
		assert_true(hd != null, id + " hazards")
		if hd:
			for hid in hd.events:
				hd.events[hid].force_active()
			for i in 20:
				hd._process(0.05)
			assert_true(w.player.shake > 0.0, id + " quakes shake the view")
		assert_true(w.find_child("RiverSystem", true, false) != null, id + " river")
		w.queue_free()
		await tree.process_frame

# ------------------------------------------------------------------ education, sound, smoke
func test_lyra_notes_and_quizzes() -> void:
	for note in ["giant_tides", "impact_craters", "chemosynthesis"]:
		assert_true(ScienceNotes.ALL.has(note), note + " note")
		for lv in ["elementary", "middle", "high"]:
			assert_true(ScienceNotes.text(note, lv).length() > 40, "%s at %s" % [note, lv])
	assert_eq(Planets.ALL["thalassia"]["landing_note"], "giant_tides", "Thalassia teaches the tides on landing")
	assert_eq(Planets.ALL["meteora"]["landing_note"], "impact_craters", "Meteora teaches impact craters")
	assert_eq(Planets.ALL["nyx"]["landing_note"], "chemosynthesis", "Nyx teaches life in the dark")
	for cid in ["ocean_tides", "impact_cratering", "dark_life"]:
		var c := Education.concept(cid)
		assert_false(c.is_empty(), cid + " concept card")
		if c.is_empty():
			continue
		for lv in Education.LEVELS:
			assert_true(String(c["text"].get(lv, "")).length() > 40, "%s text at %s" % [cid, lv])
			var qs: Array = Education.quiz(lv).filter(func(q): return q["concept"] == cid)
			assert_true(qs.size() >= 2, "%s: two quiz questions at %s" % [cid, lv])
			for q in qs:
				assert_eq(q["choices"].size(), 4, q["id"] + " four choices")
				assert_true(int(q["answer"]) >= 0 and int(q["answer"]) < 4, q["id"] + " answer index")
				assert_true(String(q["why"]).length() > 10, q["id"] + " explanation")
		assert_true(c["planets"].any(func(p): return NEW.has(p)), cid + " points to a Lyra world")
	for id in NEW:
		for lv in Education.LEVELS:
			assert_eq(Education.hooked("planet:" + id, lv).size(), 1, "%s lens quiz at %s" % [id, lv])
	var ids := {}
	for q in Education.QUIZ:
		assert_false(ids.has(q["id"]), "unique quiz id " + q["id"])
		ids[q["id"]] = true

func test_lyra_ambience() -> void:
	for id in NEW:
		assert_true(load("res://assets/audio/amb_%s.ogg" % id) is AudioStream, id + " ambience")
		assert_true(load("res://assets/audio/amb_%s_cave.ogg" % id) is AudioStream, id + " cave ambience")

func test_smoke_list_has_lyra() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../tools/smoke_test.mjs")
	var txt := FileAccess.get_file_as_string(path)
	assert_true(txt.length() > 100, "smoke test script found")
	var m := RegEx.create_from_string("const PLANETS = \\[([^\\]]*)\\]").search(txt)
	assert_true(m != null, "planet list in the smoke test")
	if m:
		for id in NEW:
			assert_true(m.get_string(1).contains("\"%s\"" % id), id + " in the web smoke test")
