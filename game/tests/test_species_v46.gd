extends "res://tests/test_case.gd"
## v4.6 §C: every planet has twice the species of v4.5.2 and twice the animals. The new species
## (data/species_v46.gd) are variants of the planet's own species: the base's model, movement and
## behaviour, their own colour, size, speed, zone, numbers and Korean texts. They join the planet's
## pools, its regions, the codex and the counting conditions; the land animals of a map double.

const Species = preload("res://data/species.gd")
const V46 = preload("res://data/species_v46.gd")
const Regions = preload("res://data/regions.gd")
const Planets = preload("res://data/planets.gd")

## v4.5.2's own species per planet (Species.ALL without the colossi, by "planet": 94 in all).
const OWN_V452 := {"aether": 9, "verdant": 6, "solaris": 5, "pyro": 7, "glacies": 8, "architect": 2,
	"mnemosyne": 10, "abyssia": 12, "terminus": 7, "lumen": 6, "thalassia": 8, "meteora": 7, "nyx": 7}
## ... and how many of them are hostile.
const HOSTILE_V452 := {"aether": 1, "verdant": 1, "solaris": 2, "pyro": 3, "glacies": 1, "architect": 1,
	"mnemosyne": 3, "abyssia": 4, "terminus": 2, "lumen": 1, "thalassia": 3, "meteora": 2, "nyx": 2}
## v4.5.2's animals on some maps at run seed 1234 (CreatureSpawner.spawn, COUNT 96): land animals
## (colossi apart) and swimmers.
const LAND_V452 := {"novaterra:outskirts": 60, "aether:main": 93, "abyssia:main": 57, "verdant:main": 72}
const SWIM_V452 := {"thalassia:main": 28, "glacies:main": 8}

class Flat extends RefCounted:
	var water_level := -50.0
	func height_at(_x: float, _z: float) -> float:
		return 0.0
	func biome_at(_x: float, _z: float) -> int:
		return HeightField.BIOME_PLAIN

func _own(list: Array, pid: String) -> Array:
	return list.filter(func(s): return s["planet"] == pid and not s.get("colossal", false))

func _base(s: Dictionary) -> Dictionary:
	for b in Species.ALL:
		if b["id"] == s["base"]:
			return b
	return {}

func _entry(id: String) -> Dictionary:
	for v in V46.VARIANTS:
		if v["id"] == id:
			return v
	return {}

func test_every_planet_has_twice_its_v452_species() -> void:
	var total := 0
	for pid in OWN_V452:
		assert_eq(_own(Species.ALL, pid).size(), OWN_V452[pid], pid + ": the v4.5.2 table is unchanged")
		var v47 := _own(Species.v47(), pid).size()   # v4.7 adds its horror species (test_horror_v47)
		assert_eq(_own(Species.all(), pid).size(), 2 * OWN_V452[pid] + v47, pid + ": twice its own species (and v4.7's)")
		assert_eq(_own(Species.v46(), pid).size(), OWN_V452[pid], pid + ": as many new species as it had")
		total += OWN_V452[pid]
	assert_eq(total, 94, "94 own species in v4.5.2")
	assert_eq(Species.v46().size(), 94, "94 new species")
	assert_eq(Species.for_planet(Species.GATE).size(), 188 + Species.v47().size(), "the gate world hosts them all (v4.7's too)")
	for pid in Planets.ORDER:
		if not OWN_V452.has(pid):
			assert_eq(Species.for_planet(pid).size(), 0, pid + " has no species of its own")
	# Nova Terra has none of its own: its outskirts get two more region creatures (2 -> 4)
	var out := Regions.species_for("novaterra", "outskirts")
	assert_eq(out.size(), 4, "Nova Terra's outskirts: twice the region creatures")
	assert_eq(out.filter(func(s): return s.get("added", "") == "v4.6").size(), 2, "two of them new")
	assert_eq(Regions.variants().size(), 30, "28 region variants + the 2 new ones")

func test_each_new_species_is_a_variant_of_its_planets_own() -> void:
	for s in Species.v46():
		var b := _base(s)
		assert_false(b.is_empty(), s["id"] + ": its base exists")
		if b.is_empty():
			continue
		assert_false(b.get("colossal", false), s["id"] + ": not a colossus")
		assert_eq(s["planet"], b["planet"], s["id"] + ": lives on its base's planet")
		assert_eq(s["variant_of"], b["id"], s["id"] + ": variant_of names the base")
		assert_eq(s["added"], "v4.6", s["id"] + " added in v4.6")
		for k in ["archetype", "move", "swim", "aggressive", "horror", "attack", "temper"]:
			assert_eq(s.get(k), b.get(k), "%s: the base's %s" % [s["id"], k])
		assert_true(ResourceLoader.exists(Creature.MODEL_DIR % s["archetype"]), s["id"] + ": its model file exists")
		if b["move"] == "swim":
			assert_eq(s["zone"], b["zone"], s["id"] + ": a swimmer stays in its water")

func test_texts_are_korean_and_complete() -> void:
	var hangul := RegEx.create_from_string("[가-힣]")
	var binomial := RegEx.create_from_string("^[A-Z][a-z]+ [a-z]+$")
	for s in Species.v46() + Regions.variants().filter(func(v): return v.get("added", "") == "v4.6"):
		for k in ["name", "biome", "desc", "deep_note"]:
			assert_true(String(s.get(k, "")).length() >= 2 and hangul.search(String(s[k])) != null, "%s: %s in Korean" % [s["id"], k])
		assert_true(binomial.search(String(s.get("latin", ""))) != null, "%s: a two-word Latin name (%s)" % [s["id"], s.get("latin", "")])
		assert_true(String(s["desc"]).length() >= 15 and String(s["deep_note"]).length() >= 30, s["id"] + ": a description and a deep note that explain")

func test_ids_names_and_latin_names_are_unique() -> void:
	var every: Array = Species.all() + Regions.variants()
	for k in ["id", "name", "latin"]:
		var seen := {}
		var dup := []
		for s in every:
			if seen.has(s[k]):
				dup.append(s[k])
			seen[s[k]] = true
		assert_eq(dup, [], "every %s is unique across species, region variants and v4.6" % k)

func test_size_speed_and_colour() -> void:
	for v in V46.VARIANTS:
		var m := float(v.get("scale_mult", 1.0))
		var sm := float(v.get("speed_mult", 1.0))
		assert_true(m >= 0.6 and m <= 1.6, "%s: size x%.2f within 0.6-1.6" % [v["id"], m])
		assert_true(sm >= 0.6 and sm <= 1.5, "%s: speed x%.2f within 0.6-1.5" % [v["id"], sm])
		assert_true(Color.html_is_valid(String(v["color"])), v["id"] + ": its colour parses")
	for s in Species.v46():
		var b := _base(s)
		var v := _entry(s["id"])
		assert_near(float(s["scale"]), float(b.get("scale", 1.0)) * float(v.get("scale_mult", 1.0)), 0.006, s["id"] + ": scale = base x scale_mult")
		assert_eq(float(s["speed_mult"]), float(v.get("speed_mult", 1.0)), s["id"] + ": speed_mult reaches the species")
		assert_true(Color(s["color"]) != Color(b["color"]), s["id"] + ": its own colour, not the base's")
		if b.get("aggressive", false):
			assert_true(float(s["speed_mult"]) <= 1.1, s["id"] + ": a hostile at most 1.1x as fast (a chase stays fair)")
		if float(b.get("scale", 1.0)) >= Creature.GIANT_SCALE:
			assert_true(float(s["scale"]) >= Creature.GIANT_SCALE, s["id"] + ": a giant's variant is still a giant")
		if s.has("school"):
			assert_true(int(s["school"][0]) >= 8 and int(s["school"][1]) >= int(s["school"][0]), s["id"] + ": a school of fish")

func test_values_and_health_follow_the_base() -> void:
	for s in Species.v46():
		var b := _base(s)
		var m := float(_entry(s["id"]).get("scale_mult", 1.0))
		assert_eq(int(s["value_cr"]), int(b["value_cr"]), s["id"] + ": the base's CR")
		assert_eq(int(s["value_sp"]), int(b["value_sp"]), s["id"] + ": the base's SP")
		assert_eq(int(s["max_hp"]), maxi(20, roundi(float(b["max_hp"]) * m)), s["id"] + ": health follows the size")
		assert_true(String(s["dna"]).length() == String(b["dna"]).length() and s["dna"] != b["dna"], s["id"] + ": its own DNA line")

func test_each_planet_keeps_its_hostile_share_and_zones() -> void:
	for pid in OWN_V452:
		var news := _own(Species.v46(), pid)
		var olds := _own(Species.ALL, pid)
		var h := news.filter(func(s): return s.get("aggressive", false)).size()
		assert_eq(h, HOSTILE_V452[pid], "%s: as many hostile new species as old (%d of %d)" % [pid, h, news.size()])
		assert_eq(olds.filter(func(s): return s.get("aggressive", false)).size(), HOSTILE_V452[pid], pid + ": v4.5.2 hostiles pinned")
		var zones := {}
		for s in news:
			zones[s["zone"]] = true
		for s in olds:
			assert_true(zones.has(s["zone"]), "%s: the new species live in its %s zone too" % [pid, s["zone"]])

func test_the_codex_lists_each_new_species_after_its_base() -> void:
	var all := Species.all()
	var codex := Species.codex()
	assert_eq(codex.size(), 188 + Species.v47().size() + 3 + Regions.variants().size(), "the codex: 188 species, v4.7's, 3 colossi, the region variants")
	for s in Species.v46():
		var i := all.find(s)
		assert_true(i > 0, s["id"] + " is in the codex")
		var j := i - 1
		while j >= 0 and all[j].get("added", "") == "v4.6":
			j -= 1
		assert_eq(all[j]["id"], s["base"], s["id"] + " follows its base")
		assert_eq(Species.by_id(s["id"]), s, s["id"] + " found by id")
		assert_true(codex.has(s), s["id"] + " in the codex")

func test_region_pools_bring_the_new_species() -> void:
	for pid in Planets.ORDER:
		for rid in Regions.ids(pid):
			var pool := Regions.species_for(pid, rid)
			var ids := pool.map(func(s): return s["id"])
			for s in pool:
				for n in Species.v46_of(String(s["id"])):
					assert_true(ids.has(n["id"]), "%s:%s: %s comes with %s" % [pid, rid, n["id"], s["id"]])
	for pid in OWN_V452:
		var main := Regions.species_for(pid, "main").map(func(s): return s["id"])
		for s in _own(Species.v46(), pid):
			assert_true(main.has(s["id"]), pid + ": " + s["id"] + " in the planet's pool")

## The quiz hooks of a first scan: "species_first" for any species (tools.gd), the base's science note
## (kept), and the base's field cards.
func test_a_first_scan_brings_the_base_species_hooks() -> void:
	var FieldCards = load("res://scripts/ui/field_cards.gd")
	GameState.reset()
	FieldCards.reset()
	var w := Node.new()
	tree.root.add_child(w)
	FieldCards._look(w)   # a fresh look at this world
	GameState.discovered["vine_grazer"] = true   # the vine-neck variant of fern_grazer
	FieldCards._look(w)
	assert_true(FieldCards.queue.has("food_chain"), "fern_grazer's field card (food chain) comes with its variant: %s" % [FieldCards.queue])
	assert_eq(Species.by_id("vine_grazer").get("note", ""), Species.by_id("fern_grazer").get("note", ""), "the base's science note too")
	FieldCards.reset()
	w.queue_free()
	GameState.reset()
	await tree.process_frame

func test_the_new_species_count_toward_the_story() -> void:
	assert_eq(StoryCond.species().size(), Species.all().size(), "the counting conditions see every species")
	GameState.reset()
	GameState.discovered["vine_grazer"] = true
	assert_true(StoryCond.species_by_id("vine_grazer").get("planet", "") == "verdant", "a new species is found by the story")

func test_speed_mult_moves_a_variant_at_its_own_speed() -> void:
	var field := Flat.new()
	var target := Node3D.new()
	tree.root.add_child(target)
	target.global_position = Vector3(30, 0, 0)
	var moved := {}
	for id in ["emerald_beetle", "rhino_beetle"]:   # rhino_beetle: the same beetle at 0.8x speed
		var c := Creature.new()
		c.player = target
		tree.root.add_child(c)
		c.setup(Species.by_id(id), Vector3.ZERO, field, field.water_level, 0.0)
		c.set_process(false)
		assert_eq(c.speed_mult, float(Species.by_id(id).get("speed_mult", 1.0)), id + ": setup reads speed_mult")
		c.state = "chase"
		for i in 30:
			c._walk(1.0 / 30.0, c.position.distance_to(target.global_position))
		moved[id] = Vector2(c.position.x, c.position.z).length()
		c.queue_free()
	assert_true(moved["emerald_beetle"] > 1.0, "the base walks toward the explorer (%.2f m)" % moved["emerald_beetle"])
	assert_near(moved["rhino_beetle"] / moved["emerald_beetle"], 0.8, 0.05, "the variant covers 0.8x the ground")
	target.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ animals: twice as many
func _census(key: String) -> Dictionary:
	var pid: String = key.get_slice(":", 0)
	var rid: String = key.get_slice(":", 1)
	var hf := HeightField.load_planet(pid, rid)
	var lay := Layout.get_region(pid, rid)
	var parent := Node3D.new()
	tree.root.add_child(parent)
	var list: Array = CreatureSpawner.spawn(parent, pid, hf, lay, null, rid)
	var land := 0
	var swim := 0
	var hostile := 0
	var seen := {}
	for c in list:
		seen[c.species["id"]] = true
		if c.species.get("colossal", false):
			continue
		if c.species["move"] == "swim":
			swim += 1
		else:
			land += 1
			if c.is_hostile():
				hostile += 1
	parent.free()
	return {"land": land, "swim": swim, "hostile": hostile, "seen": seen}

func test_a_landed_map_has_twice_the_animals() -> void:
	var seed0 := GameState.run_seed
	GameState.run_seed = 1234
	for key in LAND_V452:
		var c := _census(key)
		var r := float(c["land"]) / float(LAND_V452[key])
		print("    %s: %d land animals (v4.5.2 %d, x%.2f)" % [key, c["land"], LAND_V452[key], r])
		assert_true(r >= 1.85 and r <= 2.15, "%s: twice v4.5.2's land animals (%d -> %d)" % [key, LAND_V452[key], c["land"]])
		var pid: String = key.get_slice(":", 0)
		var rid: String = key.get_slice(":", 1)
		for s in Regions.species_for(pid, rid):
			if s["move"] != "swim":
				assert_true(c["seen"].has(s["id"]), "%s: %s is out there (its region log can be completed)" % [key, s["id"]])
	for key in SWIM_V452:
		var c := _census(key)
		var r := float(c["swim"]) / float(SWIM_V452[key])
		print("    %s: %d swimmers (v4.5.2 %d, x%.2f)" % [key, c["swim"], SWIM_V452[key], r])
		assert_true(r >= 1.7 and r <= 2.3, "%s: about twice v4.5.2's swimmers (%d -> %d)" % [key, SWIM_V452[key], c["swim"]])
	var g := _census("architect:main")
	var share := float(g["hostile"]) / maxf(1.0, float(g["land"]))
	print("    architect:main: %d of %d land animals hostile (%.2f)" % [g["hostile"], g["land"], share])
	assert_true(g["land"] >= 180, "the gate world: twice the land animals too (%d)" % g["land"])
	assert_true(share >= 0.15 and share <= 0.30, "the gate world's hostile share stays within v4.3's bound (%.2f)" % share)
	GameState.run_seed = seed0

## Perf fallbacks for twice the creatures, low quality only (docs §4.v46b): the far ones stop animating
## sooner (1) and the far model takes over sooner, giants with a far model included (2).
func test_low_quality_fallbacks_for_twice_the_creatures() -> void:
	var lev := Species.by_id("leviathan")
	var beetle := Species.by_id("emerald_beetle")
	var fish: Dictionary = Species.all().filter(func(s): return s["move"] == "swim")[0]
	assert_eq(Creature.anim_range_for(lev, "high"), Creature.GIANT_RANGE, "high: giants animate to 600 m as before")
	assert_eq(Creature.anim_range_for(beetle, "high"), Creature.ANIM_RANGE, "high: the others to 260 m as before")
	assert_eq(Creature.anim_range_for(fish, "high"), Creature.SWIM_RANGE, "high: swimmers to 160 m as before")
	assert_eq(Creature.anim_range_for(lev, "low"), Creature.GIANT_ANIM_LOW, "low: giants stop sooner")
	assert_eq(Creature.anim_range_for(beetle, "low"), Creature.ANIM_RANGE_LOW, "low: the others stop sooner")
	assert_eq(Creature.anim_range_for(fish, "low"), Creature.ANIM_RANGE_LOW, "low: swimmers too")
	assert_true(Creature.ANIM_RANGE_LOW < Creature.DRAW_RANGE, "(they are still drawn, standing still)")
	assert_eq(Creature.lod_near_for(lev, "high"), 0.0, "high: giants keep the full model")
	assert_true(Creature.lod_near_for(lev, "low") > 0.0, "low: the leviathan's far model takes over too")
	var s := float(beetle.get("scale", 1.0))
	assert_near(Creature.lod_near_for(beetle, "high"), Creature.LOD_NEAR * maxf(1.0, s / 1.5), 0.01, "high: as before")
	assert_near(Creature.lod_near_for(beetle, "low"), 14.0 * maxf(1.0, s / 1.5), 0.01, "low: 14 m (was 20)")
	var c := Creature.new()
	var q := GameState.quality
	GameState.quality = "low"
	tree.root.add_child(c)
	c.setup(lev, Vector3.ZERO, Flat.new(), -100.0, 0.0)
	c.set_process(false)
	assert_eq(c.anim_range, Creature.GIANT_ANIM_LOW, "a low-quality giant animates to 300 m")
	assert_true(c._far != null, "and has its far model")
	GameState.quality = q
	c.queue_free()
	await tree.process_frame
