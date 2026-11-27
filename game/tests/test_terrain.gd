extends "res://tests/test_case.gd"

const PLANETS := ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect"]

func test_height_matches_probe() -> void:
	for id in PLANETS:
		var hf := HeightField.load_planet(id)
		assert_true(hf != null, "loads " + id)
		for p in hf.meta["probe"]:
			assert_near(hf.height_at(p["x"], p["z"]), p["h"], 0.05, "%s probe %s,%s" % [id, p["x"], p["z"]])

func test_biome_and_water_level() -> void:
	var hf := HeightField.load_planet("aether")
	assert_eq(hf.biome_at(0.0, 0.0), HeightField.BIOME_LANDING, "landing biome at origin")
	assert_near(hf.water_level, -2.2, 0.001, "water level from meta")
	assert_true(hf.river_line.size() > 100, "river line loaded")

func test_normal_points_up_on_flat_landing() -> void:
	var hf := HeightField.load_planet("aether")
	assert_true(hf.normal_at(0.0, 0.0).y > 0.99, "flat landing normal")

func test_chunks_built_around_origin(tree: SceneTree = null) -> void:
	var hf := HeightField.load_planet("aether")
	var tc := TerrainChunks.new()
	tc.chunk_budget_ms = 1000.0
	tc.setup(hf, StandardMaterial3D.new(), "low")
	tc.update_focus(Vector3.ZERO)
	for i in 200:
		tc.build_step()
		if tc.is_complete():
			break
	assert_true(tc.is_ready_around(Vector3.ZERO), "chunks ready at origin")
	assert_true(tc.is_complete(), "all chunks built")
	assert_eq(tc.chunk_count(), TerrainChunks.CHUNKS * TerrainChunks.CHUNKS, "64 chunks")
	var shape: HeightMapShape3D = tc.collision_shape()
	assert_true(shape != null and shape.map_width == HeightField.N, "single heightmap collision")
	tc.free()
