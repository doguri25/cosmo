extends "res://tests/test_case.gd"
## v3.2 §1: the five minors deferred by the v3.1 final review.

const Planets = preload("res://data/planets.gd")

# 1 -------------------------------------------------------------------------------------
## When no site passes, the fallback is the least bad candidate seen — never a point in the sea.
## Synthetic world: the west half is sea, the east half a 45° ramp no footprint fits on.
func test_fallback_site_is_dry_ground() -> void:
	var hf := HeightField.new()
	hf.water_level = 0.0
	hf.heights.resize(HeightField.N * HeightField.N)
	hf.biome.resize(HeightField.N * HeightField.N)
	for iz in HeightField.N:
		for ix in HeightField.N:
			var i := iz * HeightField.N + ix
			var west := ix < HeightField.N / 2
			hf.heights[i] = -12.0 if west else 6.0 + float(ix - HeightField.N / 2) * 3.0   # a 45° ramp
			hf.biome[i] = HeightField.BIOME_OCEAN if west else HeightField.BIOME_ROCK
	var L := {"landing": [0.0, 0.0], "cave": {}}
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var f := Placement.find_site(hf, L, {"r": 8.0, "gap": 10.0, "near": 50.0, "far": 520.0, "fallback": Vector2(-300, 0)}, [], rng)
	assert_true(f["fallback"], "nothing fits on the ramp")
	var c: Vector2 = f["c"]
	assert_true(hf.height_at(c.x, c.y) >= hf.water_level + 1.0, "the fallback is dry ground, not the sea (%s)" % c)
	assert_false(Placement.BAD_BIOMES.has(hf.biome_at(c.x, c.y)), "the fallback is on allowed ground")

# 2 -------------------------------------------------------------------------------------
func test_v3_fossil_keys_migrate() -> void:
	GameState.reset()
	var d := GameState.to_dict()
	d["seen_notes"] = ["poi:fossil_120_-48", "poi:fossil_-300_95", "poi:mural_mnemosyne_0"]
	GameState.from_dict(d)
	assert_true(GameState.seen_notes.has("poi:fossil_abyssia_0") and GameState.seen_notes.has("poi:fossil_abyssia_1"), "two fossils scanned in v3 count as the first two")
	assert_false(GameState.seen_notes.has("poi:fossil_abyssia_2"), "a third is still new")
	assert_false(GameState.seen_notes.has("poi:fossil_120_-48"), "the old position keys are gone")
	assert_true(GameState.seen_notes.has("poi:mural_mnemosyne_0"), "other notes stay")
	GameState.reset()

# 3 -------------------------------------------------------------------------------------
func test_tidal_sun_single_source() -> void:
	var PW = load("res://scripts/world/planet_world.gd")
	for pid in Planets.ALL:
		var L := Layout.get_planet(pid)
		if not L.get("tidal_lock", false):
			continue
		assert_eq(float(PW.tidal_sun_az(Planets.ALL[pid], L)), float(L["sun_az"]), "%s: the ground bands use the baked sun azimuth" % pid)
		assert_eq(float(Planets.ALL[pid]["sky"]["sun_az"]), float(L["sun_az"]), "%s: sky and baked terrain agree on the sun" % pid)

# 4 -------------------------------------------------------------------------------------
func _sun(elev_deg: float) -> Vector3:
	return SkyWeather.dir_from(90.0, elev_deg)   # sun in the east (+X): shade falls to -X

func test_rock_shade_follows_sun_height() -> void:
	var rocks := [{"x": 0.0, "z": 0.0, "r": 3.0}]
	assert_true(HazardDirector.in_rock_shade(Vector3(-12, 0, 0), rocks, _sun(10.0)), "a low sun throws a long shadow (12 m behind a 3 m rock)")
	assert_false(HazardDirector.in_rock_shade(Vector3(-12, 0, 0), rocks, _sun(45.0)), "at 45° the shadow is short")
	assert_false(HazardDirector.in_rock_shade(Vector3(-5.2, 0, 0), rocks, _sun(75.0)), "a high sun leaves only a sliver of shade")
	assert_true(HazardDirector.in_rock_shade(Vector3(-3.6, 0, 0), rocks, _sun(75.0)), "but right behind the rock is still shade")
	assert_false(HazardDirector.in_rock_shade(Vector3(5, 0, 0), rocks, _sun(10.0)), "the sunny side never is")
	assert_true(HazardDirector.shade_length(3.0, 10.0) > HazardDirector.shade_length(3.0, 45.0), "lower sun, longer shade")
