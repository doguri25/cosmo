extends "res://tests/test_case.gd"

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Roles = preload("res://data/roles.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")


const WILD := ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]

func test_planets_v3() -> void:
	assert_eq(Planets.ALL.size(), 14, "planet count (Boreas 7 + Corvus 4 + Lyra 3)")
	for id in ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect", "mnemosyne", "abyssia", "terminus", "lumen"]:
		assert_true(Planets.ALL.has(id), "has planet " + id)
	assert_false(Planets.ALL["architect"]["unlocked_by_default"], "architect locked")

func test_species_have_valid_planet() -> void:
	assert_eq(Species.ALL.filter(func(s): return not s.get("colossal", false) and not s.get("added", "") in ["v4.2", "v4.4"]).size(), 48, "species count (20 + 16 Corvus + 12 Lyra)")
	assert_true(Species.ALL.filter(func(s): return s.get("added", "") == "v4.2").size() >= 30, "v4.2: 20+ new land species and 10+ swimmers")
	assert_eq(Species.ALL.filter(func(s): return s.get("colossal", false)).size(), 3, "v4: three colossi")
	var lyra := ["thalassia", "meteora", "nyx"]   # v4 Lyra planets
	var ids := {}
	for s in Species.ALL:
		assert_true(Planets.ALL.has(s["planet"]) or (s.get("colossal", false) and lyra.has(s["planet"])), "species planet valid: " + s["id"])
		assert_false(ids.has(s["id"]), "unique id " + s["id"])
		ids[s["id"]] = true
		assert_true(Species.ARCHETYPES.has(s["archetype"]), "archetype valid: " + s["id"])
	assert_eq(Species.by_id("volt_mantis")["value_cr"], 420, "original values kept")

func test_wild_planets_have_river_cave_and_two_hazards() -> void:
	for id in WILD:
		var lay: Dictionary = Layout.get_planet(id)
		assert_true(lay["river"]["points"].size() >= 4, "river points " + id)
		assert_true(lay["cave"].has("entrance"), "cave entrance " + id)
		var n := 0
		for h in Hazards.DEFS:
			if h["planet"] == id:
				n += 1
		assert_true(n >= 2, "two hazards on " + id)
		assert_true(Planets.ALL[id]["river"]["kind"] != "", "river kind " + id)

func test_every_planet_has_a_sector() -> void:
	for id in Planets.ALL:
		assert_true(Sectors.ALL.has(Planets.ALL[id].get("sector", "")), "sector of " + id)

func test_every_hazard_has_science_note() -> void:
	for h in Hazards.DEFS:
		assert_true(ScienceNotes.ALL.has(h["note_id"]), "note for " + h["id"])
		if h["kind"] == "event":
			assert_true(h["warn_sec"] >= 5.0, "warning >= 5s for " + h["id"])
	for id in WILD:
		var kind: String = Planets.ALL[id]["river"]["kind"]
		assert_true(ScienceNotes.ALL.has("river_" + kind), "river note " + kind)

func test_layout_points_inside_world() -> void:
	for id in Planets.ALL.keys():
		var lay: Dictionary = Layout.get_planet(id)
		var pts: Array = []
		pts.append(lay["landing"])
		pts.append_array(lay["river"]["points"])
		if lay["cave"].has("entrance"):
			pts.append(lay["cave"]["entrance"])
		for z in lay["hazard_zones"]:
			pts.append(z["c"])
		for p in pts:
			assert_true(absf(p[0]) <= 700.0 and absf(p[1]) <= 700.0, "point inside world on %s: %s" % [id, str(p)])

func test_roles_and_items() -> void:
	assert_eq(Roles.ALL.size(), 6, "role count")
	assert_near(Roles.ALL["explorer"]["o2_mult"], 0.65, 0.001, "explorer o2")
	for id in ["heat_coat", "cold_heater", "rad_shield", "acid_seal", "gas_filter", "jet_boots", "o2_tank_2"]:
		assert_true(Items.by_id(id).size() > 0, "item " + id)
