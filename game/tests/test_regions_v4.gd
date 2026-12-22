extends "res://tests/test_case.gd"
## v4 §7: several regions per planet — data, maps, loading, saves, warp and title choice,
## inter-region travel, caves and cores only in "main", the region log.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")

## The v4 plan's binding list (stories refer to these ids and names).
const PLAN := {
	"novaterra": [["main", "도시와 시장"], ["outskirts", "외곽 개척지"]],
	"aether": [["main", "수정 협곡"], ["tidal", "조석 평원"], ["highland", "폭풍 고원"]],
	"verdant": [["main", "거목 정글"], ["swamp", "흑수 늪지"], ["canopy", "포자 고지"]],
	"solaris": [["main", "쌍성 사막"], ["dunes", "노래하는 사구"], ["salt", "소금 평원"]],
	"pyro": [["main", "용암 계곡"], ["caldera", "칼데라"], ["ashfield", "화산재 들판"]],
	"glacies": [["main", "빙하 협곡"], ["icefall", "빙폭 지대"], ["aurora", "오로라 설원"]],
	"architect": [["main", "격자 평원"], ["spire", "첨탑 숲"], ["rift", "중력 균열"]],
	"mnemosyne": [["main", "매몰 신전 협곡"], ["tideflat", "조석 갯벌"], ["mesa", "벽화 고원"]],
	"abyssia": [["main", "박명 평원"], ["ossuary", "거신의 무덤"], ["shore", "흑수 해안"]],
	"terminus": [["main", "경계 협곡"], ["dayside", "낮 쪽 사막"], ["nightside", "밤 쪽 빙원"]],
	"lumen": [["main", "떠 있는 섬"], ["crystal", "수정 숲"], ["pulsar", "펄서 관측지"]],
	"thalassia": [["main", "군도 해협"], ["reef", "산호 초원"], ["abyss", "심연 해안"]],
	"meteora": [["main", "충돌구 평원"], ["ring", "고리 낙하지"], ["vents", "화산 분화구"]],
	"nyx": [["main", "맥동하는 땅"], ["strider", "보행자의 길"], ["sanctum", "리라 성소 입구"]],
}

## Planets of the plan that exist on this build (the Lyra worlds arrive with their own data).
func _planets() -> Array:
	return PLAN.keys().filter(func(id): return Planets.ALL.has(id))

func _world(id: String, region: String = "main") -> Node:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame

func _texts(n: Node) -> String:
	var out := ""
	for c in n.find_children("*", "", true, false):
		if c is Label or c is Button:
			out += c.text + "\n"
	return out

# ------------------------------------------------------------------ data
func test_region_lists_match_the_plan() -> void:
	assert_eq(Regions.REGIONS.keys().size(), PLAN.size(), "every planet of the plan has regions")
	for pid in PLAN:
		var got: Array = Regions.REGIONS.get(pid, []).map(func(r): return [r["id"], r["name"]])
		assert_eq(got, PLAN[pid], "regions of " + pid)
	for pid in Planets.ALL:
		assert_true(Regions.REGIONS.has(pid), "existing planet %s has a region list" % pid)
		assert_eq(Regions.ids(pid)[0], "main", "the first region of %s is main" % pid)
		assert_eq(Regions.ids(pid).size(), 2 if pid == "novaterra" else 3, "region count of " + pid)
		for r in Regions.list(pid):
			assert_true(String(r["desc"]).length() > 8, "description of %s:%s" % [pid, r["id"]])
	assert_eq(Regions.key("aether", "tidal"), "aether:tidal", "region key")
	assert_eq(Regions.stem("aether", "main"), "aether", "main map file stem")
	assert_eq(Regions.stem("aether", "tidal"), "aether__tidal", "region map file stem")
	assert_eq(Regions.seed_key("aether", "main"), "aether", "main keeps its run-seed keys")

func test_region_layout_summary_matches_the_baked_layout() -> void:
	var baked: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/region_layout.json"))["regions"]
	for pid in PLAN:
		for r in Regions.REGIONS[pid]:
			if r["id"] == "main":
				assert_false(r.has("layout"), "main uses world_layout.json")
				continue
			var L: Dictionary = baked[pid][r["id"]]
			for k in ["seed", "rot", "amp", "water_level"]:
				assert_near(float(r["layout"][k]), float(L[k]), 0.001, "%s:%s %s matches make_regions.py" % [pid, r["id"], k])
			assert_true(String(r["layout"].get("mix", "")) != "", "terrain summary of %s:%s" % [pid, r["id"]])

func test_region_maps_load_and_differ() -> void:
	for pid in _planets():
		var maps := []
		for rid in Regions.ids(pid):
			var hf := HeightField.load_planet(pid, rid)
			assert_true(hf != null, "map of %s:%s loads" % [pid, rid])
			if hf == null:
				continue
			assert_eq(hf.heights.size(), HeightField.N * HeightField.N, "same size as the main map: %s:%s" % [pid, rid])
			assert_eq(hf.region, rid, "height field knows its region")
			assert_eq(hf.planet_id, pid, "and its planet")
			var lay := Layout.get_region(pid, rid)
			assert_true(lay.has("landing") and lay.has("river"), "layout of %s:%s" % [pid, rid])
			maps.append(hf)
		assert_eq(Layout.get_region(pid, "main"), Layout.get_planet(pid), "main is world_layout.json's map")
		for i in maps.size():
			for j in range(i + 1, maps.size()):
				var d := 0.0
				for k in 400:
					var x := -560.0 + (k % 20) * 59.0
					var z := -560.0 + (k / 20) * 59.0
					d += absf(maps[i].height_at(x, z) - maps[j].height_at(x, z))
				assert_true(d / 400.0 > 3.0, "%s maps %d and %d differ (mean %.1f m)" % [pid, i, j, d / 400.0])
	assert_true(Layout.get_region("aether", "nowhere").is_empty(), "an unknown region has no layout")
	assert_true(Layout.get_region("thalassia", "reef").has("landing") or not Planets.ALL.has("thalassia"), "Lyra regions are baked")

func test_region_hazards_and_species_are_valid_subsets() -> void:
	for pid in _planets():
		assert_eq(Regions.hazards_for(pid, "main"), Hazards.for_planet(pid), "main keeps every hazard of " + pid)
		assert_eq(Regions.species_for(pid, "main"), Species.for_planet(pid), "main keeps its creatures: " + pid)
		var planet_haz := Hazards.for_planet(pid).map(func(h): return h["id"])
		var planet_sp := Species.for_planet(pid).map(func(s): return s["id"])
		var sets := []
		for r in Regions.list(pid):
			var rid: String = r["id"]
			if rid == "main":
				continue
			for id in r.get("hazards", []):
				assert_true(planet_haz.has(id), "%s:%s hazard %s belongs to the planet" % [pid, rid, id])
			var haz := Regions.hazards_for(pid, rid)
			for id in r.get("hazards", []):
				assert_true(haz.any(func(h): return h["id"] == id), "%s:%s listed hazard %s runs (zone hazards need zones)" % [pid, rid, id])
			var lay := Layout.get_region(pid, rid)
			var zone_types: Array = lay["hazard_zones"].map(func(z): return z["type"])
			for h in haz:
				if h["kind"] == "zone" or h.get("scope", "") == "zones":
					assert_true(zone_types.has(h["id"]), "%s:%s zone hazard %s has zones on the map" % [pid, rid, h["id"]])
			for t in zone_types:
				assert_true(haz.any(func(h): return h["id"] == t), "%s:%s zone %s is a hazard of the region" % [pid, rid, t])
			for id in r.get("species", []) + r.get("species_extra", []):
				var s := Species.by_id(id)
				if s.is_empty():
					assert_true(id in ["horizon_strider", "tide_chorister", "eye_cluster"], "%s:%s unknown creature %s" % [pid, rid, id])
					continue
				assert_true(planet_sp.has(id) or s.get("region", "") == Regions.key(pid, rid) or s.get("colossal", false),
					"%s:%s creature %s lives on the planet or only here" % [pid, rid, id])
			var sp := Regions.species_for(pid, rid)
			assert_true(sp.size() >= 2, "%s:%s has creatures" % [pid, rid])
			assert_true(Regions.exclusive_species(pid, rid).size() >= 1, "%s:%s has a creature of its own" % [pid, rid])
			assert_false(r.get("speciality", {}).is_empty(), "%s:%s has a speciality" % [pid, rid])
			sets.append([haz.map(func(h): return h["id"]), sp.map(func(s): return s["id"])])
		if pid != "novaterra":
			assert_true(sets[0] != sets[1], "the regions of %s differ in hazards or creatures" % pid)

func test_region_variants_join_the_codex() -> void:
	var codex := Species.codex()
	var ids := {}
	for s in codex:
		assert_false(ids.has(s["id"]), "unique codex id " + s["id"])
		ids[s["id"]] = true
		assert_true(Planets.ALL.has(s["planet"]), "codex planet exists: " + s["id"])
		assert_true(Species.ARCHETYPES.has(s["archetype"]), "model exists: " + s["id"])
	var v := Regions.variants()
	assert_true(v.size() >= 21, "a region creature for every region of the existing planets (%d)" % v.size())
	assert_eq(codex.size(), Species.all().size() + v.size(), "codex = species (with the v4.6 ones) + region variants")
	var tide := Species.by_id("tide_mycelia")
	assert_eq(tide.get("region", ""), "aether:tidal", "a variant lives in its region")
	assert_eq(tide.get("planet", ""), "aether", "on its planet")
	assert_eq(tide.get("archetype", ""), "mushroom", "with its base species' model")
	assert_false(Species.for_planet("aether").any(func(s): return s["id"] == "tide_mycelia"), "and never in the main map")
	assert_false(Species.for_planet("architect").any(func(s): return s.has("region")), "the gate world keeps its list")
	if not Planets.ALL.has("thalassia"):
		assert_true(Species.by_id("reef_lantern").is_empty(), "Lyra variants wait for their planet")

func test_caves_and_cores_only_in_main() -> void:
	for pid in _planets():
		for rid in Regions.ids(pid):
			var lay := Layout.get_region(pid, rid)
			if rid != "main":
				assert_true(lay["cave"].is_empty(), "no cave in %s:%s" % [pid, rid])
				assert_false(lay.get("ruins", []).any(func(x): return x["type"] == "obelisk"), "no temple obelisks in %s:%s" % [pid, rid])
			elif not Planets.ALL[pid].get("is_hub", false):
				assert_true(lay["cave"].has("entrance"), "the main map of %s keeps its cave" % pid)
	var w = await _world("glacies", "aurora")
	assert_false(w.interactables.any(func(it): return String(it["prompt"]).contains("진입")), "no cave entrance to use")
	assert_eq(w.cave_position(), Vector3.ZERO, "no cave mouth")
	assert_false(w.compass_markers().size() > 1, "no cave on the compass")
	await _free(w)

# ------------------------------------------------------------------ saves
func test_save_migration_to_main() -> void:
	GameState.reset()
	GameState.from_dict({"version": 3, "current_planet": "pyro", "visited": ["novaterra", "pyro", "aether"], "credits": 900})
	assert_eq(GameState.current_region, "main", "an old save lands in the main region")
	for pid in ["novaterra", "pyro", "aether"]:
		assert_true(GameState.visited_regions.has(pid + ":main"), "visited %s -> its main region" % pid)
	assert_eq(GameState.visited_regions.size(), 3, "only the main regions")
	GameState.current_planet = "aether"
	GameState.current_region = "tidal"
	GameState.visited_regions["aether:tidal"] = true
	var d := GameState.to_dict()
	assert_eq(d["current_region"], "tidal", "saved region")
	GameState.from_dict(JSON.parse_string(JSON.stringify(d)))
	assert_eq(GameState.current_region, "tidal", "region round trip")
	assert_true(GameState.visited_regions.has("aether:tidal"), "visited regions round trip")
	GameState.from_dict({"current_planet": "aether", "current_region": "caldera", "visited_regions": ["aether:nowhere", 5, "pyro:caldera", "mars:main"]})
	assert_eq(GameState.current_region, "main", "a region of another planet falls back to main")
	assert_eq(GameState.visited_regions.keys(), ["pyro:caldera"], "unknown region keys are dropped")
	GameState.reset()
	assert_eq(GameState.current_region, "main", "reset -> main")
	assert_true(GameState.visited_regions.is_empty(), "reset clears visited regions")

# ------------------------------------------------------------------ world
func test_world_loads_a_region() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _world("aether", "tidal")
	assert_eq(w.region_id, "tidal", "world region")
	assert_eq(GameState.current_planet, "aether", "planet")
	assert_eq(GameState.current_region, "tidal", "GameState.current_region")
	assert_true(GameState.visited_regions.has("aether:tidal"), "visited region recorded")
	assert_true(GameState.visited.has("aether"), "and the planet counts as visited")
	assert_eq(w.layout, Layout.get_region("aether", "tidal"), "region layout")
	assert_eq(w.hf.region, "tidal", "region height field")
	assert_true(w.biome_label().contains("조석 평원"), "the HUD location line names the region: " + w.biome_label())
	var hd = w.get_node_or_null("HazardDirector")
	assert_true(hd != null, "hazards run in the region")
	if hd:
		var want: Array = Regions.hazards_for("aether", "tidal").filter(func(h): return h["kind"] == "event").map(func(h): return h["id"])
		assert_eq(hd.events.keys(), want, "only the region's hazards (its list plus its disaster kinds)")
		assert_true(want.has("tidal_surge") and want.size() < Hazards.for_planet("aether").size(), "a subset of the planet's")
	var ids := {}
	for c in w.creatures:
		ids[c.species["id"]] = true
	assert_true(ids.has("tide_mycelia"), "the region's own creature lives here")
	for id in ids:
		assert_true(Regions.species_for("aether", "tidal").any(func(s): return s["id"] == id), "creature %s belongs to the region" % id)
	assert_true(w.props.instance_count > 0, "props scattered on the region map")
	await _free(w)
	var m = await _world("aether")
	assert_eq(m.region_id, "main", "main by default")
	var all_events: int = Hazards.for_planet("aether").filter(func(h): return h["kind"] == "event").size()
	assert_eq(m.get_node("HazardDirector").events.size(), all_events, "main runs every hazard")
	await _free(m)

func test_scene_change_reads_next_region() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	tree.set_meta("next_planet", "lumen")
	tree.set_meta("next_region", "pulsar")
	tree.set_meta("spawn_at", "")
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	w.auto_load = true
	tree.root.add_child(w)   # headless_fast: the planet loads inside _ready
	await tree.process_frame
	assert_eq([w.planet_id, w.region_id], ["lumen", "pulsar"], "the world lands in next_region")
	await _free(w)
	tree.set_meta("next_planet", "pyro")
	tree.set_meta("next_region", "caldera")
	tree.set_meta("spawn_at", "cave")   # back from the cave: always the main region
	var c = load("res://scripts/world/planet_world.gd").new()
	c.headless_fast = true
	c.auto_load = true
	tree.root.add_child(c)
	await tree.process_frame
	assert_eq(c.region_id, "main", "leaving a cave lands in the main region")
	await _free(c)
	tree.remove_meta("next_region")
	tree.remove_meta("next_planet")

func test_region_props_and_ruins_follow_the_region() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _world("abyssia", "ossuary")
	var ruins = w.get_node_or_null("Ruins")
	assert_true(ruins != null, "fossils placed in the ossuary")
	if ruins:
		assert_eq(ruins.sites.filter(func(s): return s["type"] == "rib_fossil").size(), 8, "eight rib fossils")
	var keys: Array = w.poi_targets.map(func(t): return t["title"])
	assert_true(keys.has("거대 늑골 화석"), "fossils can be scanned")
	await _free(w)
	var outskirts = await _world("novaterra", "outskirts")
	assert_true(outskirts.get_node_or_null("NovaTerra") == null or not outskirts.get_node("NovaTerra").has_node("Market"), "no city market in the outskirts")
	assert_false(outskirts.on_market_deck(Vector3(0, 0, 60)), "no market deck in the outskirts")
	assert_true(outskirts.creatures.size() > 0, "native creatures in the outskirts")
	await _free(outskirts)

func test_inter_region_travel_keeps_progress() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.credits = 1234
	GameState.discovered["helio_lotus"] = true
	GameState.cores["aether"] = true
	GameState.set_item("jet_boots", 4)
	var w = await _world("aether")
	await _free(w)
	tree.set_meta("warp_target", "aether")
	tree.set_meta("warp_region", "highland")
	var warp = load("res://scripts/warp.gd").new()
	warp.change_scene = false
	tree.root.add_child(warp)
	await tree.process_frame
	assert_true(warp.short, "same planet: a short flight")
	assert_true(warp.duration() < Travel.duration(), "shorter than a warp")
	assert_true(_texts(warp.ui).contains("폭풍 고원"), "the route card names the region")
	assert_true(_texts(warp.ui).contains("수정 협곡"), "and where it came from")
	warp.advance(warp.duration() + 0.1)
	assert_eq(warp.loads, 1, "lands once")
	assert_eq(tree.get_meta("next_planet", ""), "aether", "same planet")
	assert_eq(tree.get_meta("next_region", ""), "highland", "next region set for the world")
	await _free(warp)
	var h = await _world("aether", "highland")
	assert_eq(GameState.credits, 1234, "credits kept")
	assert_true(GameState.discovered.has("helio_lotus") and GameState.cores.has("aether") and GameState.has_item("jet_boots"), "codex, cores and gear kept")
	assert_true(GameState.visited_regions.has("aether:main") and GameState.visited_regions.has("aether:highland"), "both regions visited")
	assert_eq(GameState.current_region, "highland", "now in the highland")
	assert_true(GameState.load_game(), "saved on landing")
	assert_eq(GameState.current_region, "highland", "the save keeps the region")
	await _free(h)
	tree.remove_meta("warp_region")

func test_travel_rules_for_regions() -> void:
	GameState.reset()
	GameState.start_story(GameState.role_id)   # v4.6 §F: a locked planet is a story lock
	GameState.current_planet = "aether"
	GameState.current_region = "main"
	assert_true(Travel.can_go("aether", "tidal"), "another region of this planet")
	assert_true(Travel.can_go("aether", "main"), "this planet stays open")
	assert_false(Travel.go(tree, "aether", "main"), "but there is no flight to where we stand")
	assert_false(Travel.can_go("aether", "caldera"), "not a region of another planet")
	assert_true(Travel.can_go("pyro", "caldera"), "a region of an open planet")
	assert_false(Travel.can_go("architect", "spire"), "a locked planet's regions stay locked")
	assert_true(Travel.is_short("aether"), "same planet = short flight")
	assert_false(Travel.is_short("pyro"), "another planet = warp")
	GameState.reset()

# ------------------------------------------------------------------ UI
class PodWorld extends Node:
	var requests := []
	var ui_open := false
	var player = null
	func near_pod() -> bool:
		return true
	func request_warp(pid: String, rid: String = "main") -> void:
		requests.append([pid, rid])
	func in_cave() -> bool:
		return false

func test_terminal_warp_tab_region_choice() -> void:
	GameState.reset()
	GameState.current_planet = "aether"
	GameState.current_region = "main"
	var fw := PodWorld.new()
	tree.root.add_child(fw)
	var term = load("res://scripts/ui/terminal.gd").new()
	term.world = fw
	tree.root.add_child(term)
	await tree.process_frame
	term.open("warp")
	var txt := ""
	for pid in ["aether", "pyro"]:   # v4.8: only the chosen planet's card shows its regions
		term._warp_cards[pid].set_open(true)
		txt += _texts(term)
	term.select_warp_region("aether", "highland")
	term._warp_cards["aether"].set_open(true)
	txt += _texts(term)
	term.select_warp_region("aether", "main")
	for want in ["조석 평원", "폭풍 고원", "칼데라", "화산재 들판", "지역 이동"]:
		assert_true(txt.contains(want), "warp tab shows '%s'" % want)
	assert_eq(term.warp_region("pyro"), "main", "a planet starts on its main region")
	term.select_warp_region("pyro", "caldera")
	assert_eq(term.warp_region("pyro"), "caldera", "region chosen")
	term.warp_to("pyro")
	assert_eq(fw.requests, [["pyro", "caldera"]], "warps to the chosen region")
	term.open("warp")
	term.select_warp_region("aether", "highland")
	term.warp_to("aether")
	assert_eq(fw.requests[-1], ["aether", "highland"], "a region of this planet: a short flight from the pod")
	term.open("warp")
	term.select_warp_region("aether", "main")
	term.warp_to("aether")
	assert_eq(fw.requests.size(), 2, "no flight to where we stand")
	term.queue_free()
	fw.queue_free()
	await tree.process_frame

func test_terminal_planet_tab_and_map_name_the_region() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _world("verdant", "swamp")
	var term = load("res://scripts/ui/terminal.gd").new()
	term.world = w
	tree.root.add_child(term)
	await tree.process_frame
	term.open("planet")
	var txt := _texts(term)
	for want in ["흑수 늪지", "거목 정글", "포자 고지", "지역 탐사 기록", "흑수 이탄"]:
		assert_true(txt.contains(want), "planet tab shows '%s'" % want)
	assert_true(WorldMap.legend_text(w).contains("흑수 늪지"), "map heading names the region")
	var m = load("res://scripts/ui/world_map.gd").new()
	m.world = w
	tree.root.add_child(m)
	await tree.process_frame
	m.toggle()
	assert_eq(m.map_path(), "res://assets/terrain/verdant__swamp_map.png", "the region's map")
	m.toggle()
	m.queue_free()
	term.queue_free()
	await _free(w)

func test_title_start_region_choice() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	assert_eq(t.selected_region, "main", "starts on the main region")
	t.select_planet("aether")
	assert_eq(t.region_buttons.keys(), ["main", "tidal", "highland"], "region choice for the chosen planet")
	t.select_region("highland")
	assert_eq(t.selected_region, "highland", "region chosen")
	t.select_planet("pyro")
	assert_eq(t.selected_region, "main", "another planet starts on its main region")
	assert_eq(t.region_buttons.keys(), ["main", "caldera", "ashfield"], "and lists its regions")
	t.select_region("ashfield")
	t.new_game()
	if t.confirm_pending:   # an earlier test left a save: the first press asks to overwrite it
		t.new_game()
	assert_eq(GameState.current_planet, "pyro", "new game planet")
	assert_eq(GameState.current_region, "ashfield", "new game region")
	t.queue_free()
	await tree.process_frame
	GameState.reset()

# ------------------------------------------------------------------ region log
func test_region_log_speciality_and_completion() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _world("solaris", "salt")
	var log = w.get_node_or_null("RegionLog")
	assert_true(log != null, "region log in a region")
	if log == null:
		await _free(w)
		return
	var site: Dictionary = {}
	for t in w.poi_targets:
		if t["title"] == "쌍성 소금 결정":
			site = t
	assert_false(site.is_empty(), "the speciality can be scanned")
	var sp0 := GameState.science
	site["on_scan"].call()
	assert_true(GameState.seen_notes.has("speciality:solaris:salt"), "speciality recorded")
	assert_true(GameState.science > sp0, "speciality pays SP")
	assert_false(Regions.log_progress("solaris", "salt")["done"], "the log needs every region creature")
	for s in Regions.species_for("solaris", "salt"):
		GameState.discovered[s["id"]] = true
	var sp1 := GameState.science
	log.check()
	assert_true(Regions.log_progress("solaris", "salt")["done"], "log complete")
	assert_true(GameState.science > sp1, "completion pays once")
	var sp2 := GameState.science
	log.check()
	assert_eq(GameState.science, sp2, "only once")
	await _free(w)
	var m = await _world("solaris")
	assert_true(m.get_node_or_null("RegionLog") == null, "the main region has its cave instead of a log")
	await _free(m)
