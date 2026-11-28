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

func _built(q: String) -> TerrainChunks:
	var tc := TerrainChunks.new()
	tc.chunk_budget_ms = 1e9
	tc.setup(HeightField.load_planet("aether"), StandardMaterial3D.new(), q)
	tc.update_focus(Vector3.ZERO)
	tc.build_step()
	return tc

static func _verts(mi: MeshInstance3D) -> int:
	return (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()

## v1 §4.4: near chunks full resolution, far chunks decimated, switched by visibility range.
func test_chunks_have_near_and_far_lods() -> void:
	for q in ["high", "low"]:
		var tc := _built(q)
		assert_true(tc.is_complete(), q + ": all chunks built")
		var c := Vector2i(3, 4)
		var lods: Array = tc.lods(c)
		assert_eq(lods.size(), 2, q + ": two LOD meshes per chunk")
		var near: MeshInstance3D = lods[0]
		var far: MeshInstance3D = lods[1]
		assert_eq(near.visibility_range_begin, 0.0, q + ": near mesh from 0 m")
		assert_true(near.visibility_range_end > TerrainChunks.CHUNK_SIZE, q + ": near mesh covers the neighbouring chunks (%.0f m)" % near.visibility_range_end)
		assert_eq(far.visibility_range_begin, near.visibility_range_end, q + ": far mesh starts exactly where the near one ends")
		assert_eq(far.visibility_range_end, 0.0, q + ": far mesh has no end")
		for mi in lods:
			assert_eq(mi.visibility_range_begin_margin + mi.visibility_range_end_margin, 0.0, q + ": no hysteresis (never both or neither)")
			assert_eq(mi.visibility_range_fade_mode, GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED, q + ": no fade")
		assert_true(near.custom_aabb.is_equal_approx(far.custom_aabb) and near.custom_aabb.has_volume(), q + ": both LODs measure distance from the same box")
		assert_true(_verts(far) * 3 <= _verts(near), q + ": far mesh is decimated (%d vs %d vertices)" % [_verts(far), _verts(near)])
		assert_true(far.mesh.get_aabb().position.y < near.mesh.get_aabb().position.y - 1.0, q + ": far mesh has a skirt hiding LOD seams")
		tc.free()
	# the skirt is deeper than any seam: fine edge vertices never leave the far edge by more
	for id in load("res://data/planets.gd").ALL:
		var hf := HeightField.load_planet(id)
		var worst := 0.0
		for s in [1, 2]:   # near stride at high / low; the far mesh skips every other near vertex
			for line in range(0, HeightField.N, TerrainChunks.CHUNK_CELLS):
				for i in range(s, HeightField.N - s, 2 * s):
					worst = maxf(worst, absf(hf.sample(line, i) - (hf.sample(line, i - s) + hf.sample(line, i + s)) * 0.5))
					worst = maxf(worst, absf(hf.sample(i, line) - (hf.sample(i - s, line) + hf.sample(i + s, line)) * 0.5))
		assert_true(worst < TerrainChunks.SKIRT * 0.75, "%s: worst LOD seam %.2f m < skirt %.0f m" % [id, worst, TerrainChunks.SKIRT])

## The LODs make the frame cheaper: fewer vertices drawn, but full detail around the player.
func test_lod_draws_fewer_vertices() -> void:
	var tc := _built("high")
	var cam := Vector3(40.0, 10.0, 60.0)
	var drawn := 0
	var all_near := 0
	var near_chunks := 0
	for cz in TerrainChunks.CHUNKS:
		for cx in TerrainChunks.CHUNKS:
			var lods: Array = tc.lods(Vector2i(cx, cz))
			var near: MeshInstance3D = lods[0]
			var d := near.custom_aabb.get_center().distance_to(cam)
			var shown: MeshInstance3D = near if d < near.visibility_range_end else lods[1]
			drawn += _verts(shown)
			all_near += _verts(near)
			if shown == near:
				near_chunks += 1
				assert_true(d < near.visibility_range_end, "near mesh only inside its range")
	var here := Vector2i(int((cam.x + HeightField.HALF) / TerrainChunks.CHUNK_SIZE), int((cam.z + HeightField.HALF) / TerrainChunks.CHUNK_SIZE))
	var own: Array = tc.lods(here)
	assert_true((own[0] as MeshInstance3D).custom_aabb.get_center().distance_to(cam) < (own[0] as MeshInstance3D).visibility_range_end, "the player's own chunk is full detail")
	assert_true(near_chunks >= 4 and near_chunks <= 16, "a ring of full-detail chunks around the player (%d)" % near_chunks)
	assert_true(drawn * 2 < all_near, "far LODs at least halve the vertices drawn (%d vs %d)" % [drawn, all_near])
	tc.free()

## v1 §4.4: rock detail on slopes is projected triplanarly (no stretched streaks on cliffs),
## the planar biome / height colouring and the tidal-lock day/night uniforms stay.
func test_terrain_shader_triplanar_rock() -> void:
	var code: String = load("res://shaders/terrain.gdshader").code
	assert_false(code.contains("triplanar-free"), "header no longer says triplanar-free")
	assert_true(code.contains("triplanar_rock(") and code.contains("vec3(p.zy, layer)") and code.contains("vec3(p.xy, layer)"), "rock sampled on the YZ and XY planes too (v3.2: from the material array)")
	assert_true(code.contains("pow(abs(wnorm)"), "blend weights from the world normal")
	for u in ["biome_tex", "col_rock", "side_dir", "side_strength", "day_col", "night_col", "water_level"]:
		assert_true(code.contains("uniform") and code.contains(u), "keeps uniform " + u)
	assert_false(code.contains("textureGrad") or code.contains("for ("), "cheap: no loops, plain texture() fetches for WebGL 2")
