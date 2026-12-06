extends "res://tests/test_case.gd"
## v4.2 §6.2-§6.4: new species (1-2 land animals per planet, 20+ in all), six or more new archetype
## models made with the creature kit, at least one hostile species on every planet but the hub,
## swimmers ("move": "swim") on the watery worlds — every one with a full codex entry and a science
## note whose lens quiz waits at every level.

const Species = preload("res://data/species.gd")
const Planets = preload("res://data/planets.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const DIR := "res://assets/models/creatures/creature_%s%s.glb"
## The archetypes that existed before v4.2 (gen_creatures.py, gen_v4_lyra.py, the colossi).
const OLD_ARCHETYPES := ["jelly", "mantis", "beetle", "manta", "flower", "mushroom", "cactus", "worm", "ooze", "drake",
	"leviathan", "eye_flower", "flesh_tree", "void_jelly", "sentinel", "lantern_crab", "sail_siphon", "spire_kelp", "reef_lancer",
	"crater_urchin", "shard_kite", "glass_bloom", "stilt_hunter", "dusk_lamp", "ground_maw", "veil_walker", "sanctum_hound",
	"horizon_strider", "tide_chorister", "eye_cluster"]
const FIELDS := ["id", "planet", "zone", "name", "latin", "biome", "wavelength", "biochem", "value_cr", "value_sp", "max_hp",
	"color", "dna", "desc", "deep_note", "archetype", "move", "aggressive", "scale", "note"]
## Watery worlds: a sea or lake of water, blackwater or liquid methane (Pyro's sea is lava).
const WATERY := ["aether", "verdant", "solaris", "glacies", "mnemosyne", "abyssia", "terminus", "lumen", "thalassia", "meteora", "nyx"]

static func new_species() -> Array:
	return Species.ALL.filter(func(s): return s.get("added", "") == "v4.2")

static func wild_planets() -> Array:
	return Planets.ALL.keys().filter(func(p): return not Planets.ALL[p].get("is_hub", false))

func test_twenty_new_land_species_one_or_two_per_planet() -> void:
	var land := new_species().filter(func(s): return s["move"] != "swim")
	assert_true(land.size() >= 20, "20+ new land species (%d)" % land.size())
	for pid in wild_planets():
		var n := land.filter(func(s): return s["planet"] == pid).size()
		assert_true(n >= 1 and n <= 2, "%s gets 1-2 new land species (%d)" % [pid, n])

func test_every_new_species_has_a_full_codex_entry() -> void:
	var names := {}
	for s in Species.codex():
		names[s["name"]] = names.get(s["name"], 0) + 1
	for s in new_species():
		for k in FIELDS:
			assert_true(s.has(k), "%s has %s" % [s["id"], k])
			if s.has(k) and s[k] is String:
				assert_true(String(s[k]).length() > 0, "%s %s is filled in" % [s["id"], k])
		assert_eq(names.get(s["name"], 0), 1, s["id"] + " has a unique name")
		assert_true(String(s["desc"]).length() >= 20 and String(s["deep_note"]).length() >= 20, s["id"] + " description and deep note")
		assert_true(RegEx.create_from_string("[가-힣]").search(s["name"]) != null, s["id"] + " Korean name")
		assert_true(RegEx.create_from_string("^[0-9~]+nm$").search(s["wavelength"]) != null, s["id"] + " wavelength")
		assert_true(Planets.ALL.has(s["planet"]), s["id"] + " planet")
		assert_true(Species.ARCHETYPES.has(s["archetype"]), s["id"] + " archetype listed")
		assert_true(ResourceLoader.exists(DIR % [s["archetype"], ""]) and ResourceLoader.exists(DIR % [s["archetype"], "_lod"]),
			s["id"] + " near and far model")
		assert_false(s.get("colossal", false), s["id"] + " is an ordinary creature")
		assert_true(Species.for_planet(s["planet"]).has(s), s["id"] + " lives on its planet")
		assert_true(Species.codex().has(s), s["id"] + " is in the codex")

func test_every_new_species_opens_a_note_with_a_lens_quiz() -> void:
	for s in new_species():
		var note: String = s.get("note", "")
		assert_true(ScienceNotes.ALL.has(note), "%s science note %s exists" % [s["id"], note])
		var n: Dictionary = ScienceNotes.get_note(note)
		assert_true(String(n.get("title", "")).length() > 3 and String(n.get("body", "")).length() > 40, note + " note has a title and body")
		for lv in Education.LEVELS:
			assert_true(Education.hooked("note:" + note, lv).size() >= 1, "%s: note %s has a %s quiz" % [s["id"], note, lv])
	for note in ["territory", "projectile", "group_rules", "gills_oxygen", "water_pressure", "deep_glow", "filter_feeding",
			"methane_life", "light_in_water"]:
		assert_true(ScienceNotes.ALL.has(note), "v4.2 note " + note)
		var lv_text: Dictionary = ScienceNotes.ALL[note].get("levels", {})
		assert_true(lv_text.has("elementary") and lv_text.has("high"), note + " has elementary and high school texts")
	for key in ["first:dive", "first:hostile"]:
		for lv in Education.LEVELS:
			assert_true(Education.hooked(key, lv).size() >= 1, "%s quiz at %s" % [key, lv])
	var ids := {}
	for q in Education.QUIZ:
		assert_false(ids.has(q["id"]), "unique quiz id " + q["id"])
		ids[q["id"]] = true
		assert_true(not Education.concept(q["concept"]).is_empty(), q["id"] + " concept exists")

func test_six_new_archetype_models() -> void:
	var v44 := Species.ALL.filter(func(s): return s.get("added", "") == "v4.4").map(func(s): return s["archetype"])   # test_horrors_v44
	var v47 := Species.V47.BASE.map(func(s): return s["archetype"])   # v4.7's plant horrors: test_horror_v47
	var fresh := Species.ARCHETYPES.filter(func(a): return not OLD_ARCHETYPES.has(a) and not v44.has(a) and not v47.has(a))
	assert_true(fresh.size() >= 6, "6+ new archetypes (%d)" % fresh.size())
	for a in fresh:
		assert_true(new_species().any(func(s): return s["archetype"] == a), a + " is used by a new species")
		var m: Node3D = (load(DIR % [a, ""]) as PackedScene).instantiate()
		var t := _tris(m)
		assert_true(t >= 2500 and t <= 8000, "%s: %d triangles (3-8k)" % [a, t])
		var tex := CreatureLook.atlas_of(m)
		assert_true(tex.get("albedo") is Texture2D and tex.get("normal") is Texture2D, a + " baked atlas")
		m.free()
		var far: Node3D = (load(DIR % [a, "_lod"]) as PackedScene).instantiate()
		assert_true(_tris(far) <= 1500 and _tris(far) > 100, "%s far model (%d)" % [a, _tris(far)])
		far.free()
	# the nodes the v4.2 animation drives
	var want := {"thorn_boar": ["Head", "Leg_0", "Leg_3"], "bloat_spitter": ["Head", "Pulse", "Leg_0", "Leg_3"],
		"crest_grazer": ["Head", "Leg_0", "Leg_3"], "shoal_fish": ["Tail"], "ribbon_eel": ["Head", "Seg_1", "Seg_2", "Seg_3"],
		"veil_ray": ["Wing_L", "Wing_R", "Tail"], "lantern_drifter": ["Pulse"], "reef_fan": ["Pulse"], "fang_pike": ["Jaw", "Tail"]}
	for a in want:
		var m: Node3D = (load(DIR % [a, ""]) as PackedScene).instantiate()
		for nm in want[a]:
			assert_true(m.find_child(nm, true, false) != null, "%s has %s" % [a, nm])
		m.free()
	# a school is drawn as a MultiMesh of the fish's far model: one mesh
	var fish: Node3D = (load(DIR % ["shoal_fish", "_lod"]) as PackedScene).instantiate()
	assert_eq(fish.find_children("*", "MeshInstance3D", true, false).size(), 1, "the school fish's far model is one mesh")
	fish.free()

func test_a_hostile_species_on_every_planet_but_the_hub() -> void:
	for pid in wild_planets():
		var hostile := Species.for_planet(pid).filter(func(s): return s["aggressive"])
		assert_true(hostile.size() >= 1, pid + " has a hostile species")
	assert_eq(Species.for_planet("novaterra").size(), 0, "the hub keeps no wild species")
	for s in new_species().filter(func(s): return s["aggressive"]):
		assert_true(s.get("attack", "bite") in ["bite", "charge", "spit"], s["id"] + " attack kind")
		assert_true(float(s.get("territory", 0.0)) >= 10.0, s["id"] + " defends a territory")
		assert_true(int(s.get("max", 99)) <= 4, s["id"] + " is rare (at most 4 per map)")
	var kinds := {}
	for s in new_species().filter(func(s): return s["aggressive"]):
		kinds[s.get("attack", "bite")] = true
	assert_true(kinds.has("charge") and kinds.has("spit") and kinds.has("bite"), "charging, spitting and biting hostiles")

func test_ten_swim_species_on_the_watery_worlds() -> void:
	var swim := new_species().filter(func(s): return s["move"] == "swim")
	assert_true(swim.size() >= 10, "10+ swim species (%d)" % swim.size())
	for pid in WATERY:
		var n := swim.filter(func(s): return s["planet"] == pid).size()
		assert_true(n >= 1 and n <= 3, "%s has 1-3 swimmers (%d)" % [pid, n])
	assert_eq(swim.filter(func(s): return s["planet"] == "pyro").size(), 0, "no swimmers in the lava sea")
	var styles := {}
	for s in swim:
		styles[s["swim"]] = true
		assert_true(s["swim"] in ["school", "solo", "bottom"], s["id"] + " swim style")
		assert_true(s["temper"] in ["curious", "shy", "hostile"], s["id"] + " temper")
		var d: Array = s["depth"]
		assert_true(float(d[0]) >= 1.0 and float(d[1]) <= 30.0 and float(d[0]) < float(d[1]), s["id"] + " lives 1-30 m down")
		assert_true(s["zone"] in ["ocean", "lake"], s["id"] + " in the sea or a lake")
		if s["swim"] == "school":
			assert_true(int(s["school"][0]) >= 8, s["id"] + " schools")
	assert_true(styles.size() == 3, "schools, solitary swimmers and seabed gardens")
	assert_true(swim.any(func(s): return s["temper"] == "hostile" and s["aggressive"]), "a hostile swimmer")
	assert_true(swim.any(func(s): return s["temper"] == "curious") and swim.any(func(s): return s["temper"] == "shy"), "curious and shy ones")

func _tris(node: Node) -> int:
	var n := 0
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var arr: Array = node.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	for c in node.get_children():
		n += _tris(c)
	return n
