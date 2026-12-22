extends "res://tests/test_case.gd"
## v3.2 §2 terrain graphics: material textures, shader uniforms per quality, vertex AO,
## ground cover (MultiMesh cells around the player) and the optional planet ground fields.

const Planets = preload("res://data/planets.gd")

func _world(id: String, q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame
	GameState.quality = "high"   # reset() keeps the graphics setting
	GameState.reset()

# ------------------------------------------------------------------ textures + shader
func test_ground_texture_array_has_five_layers() -> void:
	var t = load(GroundLook.TEXTURE)
	assert_true(t is TextureLayered and t.get_layered_type() == TextureLayered.LAYERED_TYPE_2D_ARRAY, "ground materials load as a 2D texture array (%s)" % str(t))
	if t is TextureLayered:
		assert_eq(t.get_layers(), 5, "sand, soil, gravel, rock, snow")
		assert_true(t.get_width() >= 1024 and t.get_width() == t.get_height(), "square tiles of 1024 or more")
	assert_eq(GroundLook.MATERIALS, ["sand", "soil", "gravel", "rock", "snow"], "layer order = tools/terrain/make_ground_textures.py")
	assert_eq(GroundLook.layer("dust"), 0, "dust is the sand layer")
	assert_eq(GroundLook.layer("moss"), 1, "moss is the soil layer")
	assert_eq(GroundLook.layer("ice"), 4, "ice is the snow layer")

func test_material_uniforms_per_quality() -> void:
	var w = await _world("glacies", "high")
	var m: ShaderMaterial = w.terrain_mat
	assert_true(m.get_shader_parameter("ground_tex") is TextureLayered, "material texture array bound")
	assert_eq(float(m.get_shader_parameter("ground_detail")), 1.0, "high: two materials, two scales, normal maps")
	assert_eq(float(m.get_shader_parameter("rock_detail")), 1.0, "high: triplanar rock")
	var layers: Vector4 = m.get_shader_parameter("mat_layers")
	var want: Array = GroundLook.materials_for(w.planet)
	assert_eq(layers, Vector4(GroundLook.layer(want[0]), GroundLook.layer(want[1]), GroundLook.layer(want[2]), GroundLook.layer(want[3])), "role layers from the planet's materials")
	assert_true(float(m.get_shader_parameter("snow_amount")) > 0.3, "glacies gets snow on high gentle ground")
	assert_true(float(m.get_shader_parameter("wet_strength")) > 0.0, "methane shore darkens wet ground")
	await _free(w)
	var lo = await _world("glacies", "low")
	var ml: ShaderMaterial = lo.terrain_mat
	assert_eq(float(ml.get_shader_parameter("ground_detail")), 0.0, "low: one material sample, no normal map")
	assert_eq(float(ml.get_shader_parameter("rock_detail")), 0.0, "low: no triplanar")
	await _free(lo)
	var py = await _world("pyro", "high")
	assert_eq(float(py.terrain_mat.get_shader_parameter("wet_strength")), 0.0, "no wet band beside a lava sea")
	assert_eq(float(py.terrain_mat.get_shader_parameter("snow_amount")), 0.0, "no snow on pyro")
	await _free(py)

func test_terrain_shader_v32_features() -> void:
	var code: String = load("res://shaders/terrain.gdshader").code
	assert_true(code.contains("sampler2DArray ground_tex"), "materials sampled from one texture array")
	assert_true(code.contains("near_period") and code.contains("far_period") and code.contains("CAMERA_POSITION_WORLD"), "two tiling scales blended by distance")
	assert_true(code.contains("NORMAL ="), "material normals perturb the surface normal")
	assert_true(code.contains("water_level") and code.contains("1.5") and code.contains("wet_strength"), "wet shore band up to 1.5 m")
	assert_true(code.contains("snow_amount") and code.contains("col_snow"), "snow / frost")
	assert_true(code.contains("COLOR") and code.contains("AO ="), "vertex AO from the chunk colours")
	assert_true(code.contains("ground_detail > 0.5"), "quality switch")
	for u in ["side_dir", "side_strength", "day_col", "night_col", "blend_tex", "col_zone"]:
		assert_true(code.contains(u), "keeps " + u)
	assert_false(code.contains("textureGrad") or code.contains("for ("), "no loops, no textureGrad (WebGL 2)")

func test_default_ground_section_values() -> void:
	assert_eq(float(GroundLook.ROLE_PERIOD["near"]), 2.0, "near tiling about 2 m")
	assert_eq(float(GroundLook.ROLE_PERIOD["far"]), 23.0, "far tiling about 23 m")

# ------------------------------------------------------------------ planet ground fields
func test_planet_ground_fields_parse_with_defaults() -> void:
	for id in Planets.ALL:
		var p: Dictionary = Planets.ALL[id]
		var mats: Array = GroundLook.materials_for(p)
		assert_eq(mats.size(), 4, id + ": four roles (base, alt, shore, slope)")
		for name in mats:
			assert_true(GroundLook.layer(name) >= 0, "%s: known material %s" % [id, name])
		var s := GroundLook.snow_for(p)
		assert_true(s >= 0.0 and s <= 1.0, id + ": snow 0..1")
	assert_true(GroundLook.snow_for(Planets.ALL["glacies"]) >= 0.5, "glacies is snowy")
	assert_eq(GroundLook.snow_for(Planets.ALL["verdant"]), 0.0, "verdant has no snow")
	# a planet without the optional fields: materials from its colours, snow from its climate
	var green := {"ground": {"low": "#2f6b2a", "mid": "#3a7a33", "high": "#6a7a6a", "rock": "#555555", "sand": "#b0a080"},
		"weather": {"clear": {"temp": 20.0}}}
	assert_eq(GroundLook.materials_for(green), ["soil", "gravel", "sand", "rock"], "green lowland -> soil")
	assert_eq(GroundLook.snow_for(green), 0.0, "warm -> no snow")
	var desert := {"ground": {"low": "#c09060", "mid": "#c89a66", "high": "#a07050", "rock": "#7a5030", "sand": "#d0a070"},
		"weather": {"clear": {"temp": 40.0}}}
	assert_eq(GroundLook.materials_for(desert)[0], "sand", "warm bright lowland -> sand")
	var frozen := {"ground": {"low": "#c8d8e8", "mid": "#d8e4ee", "high": "#f0f4f8", "rock": "#506070", "sand": "#c0ccd8"},
		"weather": {"clear": {"temp": -120.0}}}
	assert_eq(GroundLook.materials_for(frozen)[0], "snow", "white lowland -> snow")
	assert_true(GroundLook.snow_for(frozen) > 0.4, "a frozen world without the field still gets snow")
	var partial := {"ground": {"low": "#2f6b2a", "mid": "#3a7a33", "high": "#6a7a6a", "rock": "#555555", "sand": "#b0a080",
		"materials": ["gravel", "bogus"]}, "weather": {"clear": {"temp": 20.0}}}
	assert_eq(GroundLook.materials_for(partial), ["gravel", "gravel", "sand", "rock"], "unknown names and missing roles fall back to defaults")

# ------------------------------------------------------------------ vertex AO
## Synthetic field: a V valley running along z at x < 0 and a ridge at x > 0, flat elsewhere.
func _synthetic() -> HeightField:
	var hf := HeightField.new()
	hf.heights.resize(HeightField.N * HeightField.N)
	for iz in HeightField.N:
		for ix in HeightField.N:
			var x := -HeightField.HALF + ix * HeightField.STEP
			var h := 20.0
			if absf(x + 300.0) < 40.0:
				h -= (40.0 - absf(x + 300.0)) * 0.7        # valley floor 28 m below
			if absf(x - 300.0) < 40.0:
				h += (40.0 - absf(x - 300.0)) * 0.7        # ridge crest 28 m above
			hf.heights[iz * HeightField.N + ix] = h
	hf.biome.resize(HeightField.N * HeightField.N)
	hf.water_level = -50.0
	return hf

func test_ao_range_and_valley_darker_than_ridge() -> void:
	var hf := _synthetic()
	var g := TerrainAO.grid(hf)
	assert_eq(g.size(), TerrainAO.M * TerrainAO.M, "one value per AO grid point")
	var lo := INF
	var hi := -INF
	for v in g:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	assert_true(lo >= -PI * 0.5 and hi <= PI * 0.5, "mean horizon angles stay within +-90 deg (%.2f..%.2f)" % [lo, hi])
	var valley := TerrainAO.color(TerrainAO.at(g, hf, -300.0, 0.0))
	var ridge := TerrainAO.color(TerrainAO.at(g, hf, 300.0, 0.0))
	var flat := TerrainAO.color(TerrainAO.at(g, hf, 0.0, 0.0))
	for c in [valley, ridge, flat]:
		assert_true(c.r >= 0.0 and c.r <= 1.0 and c.g >= 0.0 and c.g <= 1.0, "colour channels 0..1")
	assert_true(valley.r < flat.r - 0.2, "valley floor is darker than open flat ground (%.2f vs %.2f)" % [valley.r, flat.r])
	assert_true(ridge.r >= flat.r - 0.01, "ridge is not darkened")
	assert_true(ridge.g < flat.g - 0.2, "ridge crest gets the lift (g %.2f vs flat %.2f)" % [ridge.g, flat.g])
	assert_near(flat.r, 1.0, 0.01, "flat ground neutral")
	assert_near(flat.g, 1.0, 0.01, "flat ground neutral")

func test_chunks_carry_ao_on_both_lods_and_skirts() -> void:
	for q in ["high", "low"]:
		var tc := TerrainChunks.new()
		tc.chunk_budget_ms = 1e9
		tc.setup(HeightField.load_planet("aether"), StandardMaterial3D.new(), q)
		tc.update_focus(Vector3.ZERO)
		tc.build_step()
		assert_true(tc.is_complete(), q + ": built")
		var lods: Array = tc.lods(Vector2i(2, 5))
		for mi in lods:
			var arr: Array = (mi as MeshInstance3D).mesh.surface_get_arrays(0)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var cols = arr[Mesh.ARRAY_COLOR]
			assert_true(cols is PackedColorArray and (cols as PackedColorArray).size() == verts.size(), q + ": one AO colour per vertex (skirts included)")
			if cols is PackedColorArray:
				var dark := 0
				for c in cols:
					if c.r < 0.0 or c.r > 1.0 or c.g < 0.0 or c.g > 1.0:
						dark = -100000
						break
					if c.r < 0.95:
						dark += 1
				assert_true(dark >= 0, q + ": colours within 0..1")
		# the chunk's inlined AO read equals TerrainAO.color(TerrainAO.sample()) on even and odd samples
		var g := TerrainAO.grid(tc.hf)
		var near_arr: Array = (lods[0] as MeshInstance3D).mesh.surface_get_arrays(0)
		var stride := 1 if q == "high" else 2
		var n := TerrainChunks.CHUNK_CELLS / stride + 1
		for v in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(3, 5), Vector2i(n - 1, n - 2)]:
			var gx: int = 2 * TerrainChunks.CHUNK_CELLS + v.x * stride
			var gz: int = 5 * TerrainChunks.CHUNK_CELLS + v.y * stride
			var want := TerrainAO.color(TerrainAO.sample(g, gx, gz))
			var got: Color = (near_arr[Mesh.ARRAY_COLOR] as PackedColorArray)[v.y * n + v.x]
			assert_true(absf(got.r - want.r) < 0.01 and absf(got.g - want.g) < 0.01, "%s: vertex %s AO matches TerrainAO" % [q, str(v)])
		tc.free()

## A map without a baked grid (a hand-made field) still gets one, in rows within the budget.
func test_ao_grid_cached_per_planet_and_budgeted() -> void:
	TerrainAO.clear_cache()
	var mine := func() -> HeightField:
		var f := HeightField.load_planet("verdant")
		f.map_id = "handmade"
		return f
	var tc := TerrainChunks.new()
	tc.chunk_budget_ms = 2.0
	tc.setup(mine.call(), StandardMaterial3D.new(), "low")
	tc.update_focus(Vector3.ZERO)
	var steps := 0
	var worst := 0.0
	while not tc.is_complete() and steps < 5000:
		var t0 := Time.get_ticks_usec()
		tc.build_step()
		worst = maxf(worst, (Time.get_ticks_usec() - t0) / 1000.0)
		steps += 1
	assert_true(tc.is_complete(), "finished")
	assert_true(steps > 5, "AO grid + chunks spread over several steps (%d)" % steps)
	assert_true(worst < 40.0, "no single step stalls a frame (worst %.1f ms)" % worst)
	assert_true(TerrainAO.cached("handmade"), "AO grid kept for the next landing")
	tc.free()
	var again := TerrainChunks.new()
	again.setup(mine.call(), StandardMaterial3D.new(), "low")
	assert_true(again.ao_ready(), "second landing reuses the cached grid")
	again.free()
	TerrainAO.clear_cache()

# ------------------------------------------------------------------ ground cover
func test_ground_cover_count_high_vs_low() -> void:
	var w = await _world("verdant", "high")
	assert_true(w.ground_cover != null, "high: ground cover created")
	w.ground_cover.fill_all(w.player.global_position)
	var n: int = w.ground_cover.instance_count()
	assert_true(n > 1500, "high: dense cover around the player (%d)" % n)
	assert_true(w.ground_cover.kinds.size() <= 3, "at most 3 MultiMeshes (draw calls)")
	for k in w.ground_cover.kinds:
		var mmi: MultiMeshInstance3D = k["node"]
		assert_eq(mmi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "cover casts no shadows")
	await _free(w)
	var lo = await _world("verdant", "low")
	lo.ground_cover.fill_all(lo.player.global_position)
	assert_true(lo.ground_cover.kinds.size() == 1 and lo.ground_cover.instance_count() * 4 < n, "low (v4.8): one light kind (phones)")
	await _free(lo)

func _check_cover(w: Node) -> void:
	var hf: HeightField = w.hf
	var gc = w.ground_cover
	gc.fill_all(w.player.global_position)
	var pod: Vector3 = w.pod_position()
	var zones: Array = w.layout.get("hazard_zones", [])
	var bad := [HeightField.BIOME_RIVER, HeightField.BIOME_OCEAN, HeightField.BIOME_LAKE, HeightField.BIOME_CRATER,
		HeightField.BIOME_CAVE, HeightField.BIOME_ZONE]
	var count := 0
	for p in gc.live_positions():
		count += 1
		var id: String = w.planet_id
		assert_true(hf.height_at(p.x, p.z) > hf.water_level + 0.3, "%s: none on water (%.0f, %.0f)" % [id, p.x, p.z])
		assert_false(bad.has(hf.biome_at(p.x, p.z)), "%s: none on river/sea/lake/crater/cave/zone (%.0f, %.0f) biome %d" % [id, p.x, p.z, hf.biome_at(p.x, p.z)])
		assert_true(Vector2(p.x - pod.x, p.z - pod.z).length() > GroundCover.POD_CLEAR, "%s: none on the landing pad" % id)
		assert_true(hf.normal_at(p.x, p.z).y >= GroundCover.MAX_SLOPE_Y, "%s: none on steep slopes" % id)
		for z in zones:
			assert_true(Vector2(p.x, p.z).distance_to(Layout.v2(z["c"])) > float(z["r"]), "%s: none in hazard zone %s" % [id, z["type"]])
		if w.layout.has("city"):
			assert_true(Vector2(p.x, p.z).distance_to(Layout.v2(w.layout["city"]["c"])) > float(w.layout["city"]["r"]), "%s: none in the city / market paths" % id)
		if w.planet_id == "novaterra":
			for path in Market.paths():
				assert_true(Crowd.distance_to_path(Vector2(p.x, p.z), path) > 3.0, "novaterra: none on the market paths")
		if count > 6000:
			break

func test_ground_cover_avoids_water_landing_and_zones() -> void:
	# glacies: geysers, crevasses, thin ice next to the landing; verdant: river and lake;
	# novaterra: the city with the market paths around the spawn point
	for spot in [["glacies", Vector2(0, 30)], ["glacies", Vector2(-190, -280)], ["verdant", Vector2(-52, 196)], ["novaterra", Vector2(0, 100)], ["pyro", Vector2(131, 244)]]:
		var w = await _world(spot[0], "high")
		var p: Vector2 = spot[1]
		w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + 1.0, p.y)
		_check_cover(w)
		await _free(w)

func test_ground_cover_cells_recycle_when_the_player_moves() -> void:
	var w = await _world("verdant", "high")
	var gc = w.ground_cover
	var start: Vector3 = w.player.global_position
	gc.fill_all(start)
	var cells_before: Array = gc.active_cells()
	var slots: int = gc.slot_count()
	var total: int = gc.capacity()
	var far := start + Vector3(160.0, 0.0, 40.0)
	far.y = w.hf.height_at(far.x, far.z) + 1.0
	# one budgeted update only rebuilds a few cells (no frame stall) ...
	var t0 := Time.get_ticks_usec()
	gc.update(far, GroundCover.BUDGET_MS)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	assert_true(ms < GroundCover.BUDGET_MS + 6.0, "a budgeted update stays short (%.1f ms)" % ms)
	assert_true(gc.pending() > 0, "the rest of the new cells wait for the next frames")
	# ... and after enough frames every slot follows the player
	for i in 400:
		if gc.pending() == 0:
			break
		gc.update(far, GroundCover.BUDGET_MS)
	assert_eq(gc.pending(), 0, "all cells rebuilt")
	assert_eq(gc.slot_count(), slots, "same number of cells (recycled, not added)")
	assert_eq(gc.capacity(), total, "MultiMesh sizes unchanged")
	var cells_after: Array = gc.active_cells()
	var moved := 0
	for c in cells_after:
		if not cells_before.has(c):
			moved += 1
	assert_true(moved > slots / 2, "cells moved to the new place (%d of %d)" % [moved, slots])
	for p in gc.live_positions():
		# cells within RADIUS + 0.75 CELL of the player's cell centre; both points may sit 0.71 CELL off centre
		assert_true(Vector2(p.x - far.x, p.z - far.z).length() < GroundCover.RADIUS + GroundCover.CELL * 2.2, "instances around the new position")
	await _free(w)

func test_ground_cover_wind_from_weather_and_style_per_planet() -> void:
	var w = await _world("verdant", "high")
	var gc = w.ground_cover
	w.sky.set_weather("clear", true)
	gc.sync_wind(10.0)
	var calm: float = gc.wind
	w.sky.set_weather("dust", true)
	gc.sync_wind(10.0)
	assert_true(gc.wind > calm + 0.3, "dust storm bends the grass more than clear weather (%.2f vs %.2f)" % [gc.wind, calm])
	await _free(w)
	for id in Planets.ALL:
		assert_true(GroundCover.STYLES.has(id), id + ": has a ground cover style")
		assert_true(GroundCover.STYLES[id].size() >= 1 and GroundCover.STYLES[id].size() <= 3, id + ": 1..3 kinds")
	assert_eq(GroundCover.STYLES["glacies"][0][0], "shard", "glacies: ice shards")
	assert_eq(GroundCover.STYLES["verdant"][0][0], "grass", "verdant: tall grass")
	assert_eq(GroundCover.STYLES["lumen"][0][0], "shard", "lumen: crystals")
	assert_eq(GroundCover.STYLES["architect"][0][0], "grit", "architect: metal grit")

func test_ground_cover_meshes_and_shader() -> void:
	for kind in GroundCover.KINDS:
		var m: ArrayMesh = GroundCover.make_mesh(kind, 7)
		assert_true(m != null and m.get_surface_count() == 1, kind + ": one surface")
		var arr: Array = m.surface_get_arrays(0)
		assert_true((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() >= 6, kind + ": has geometry")
		assert_true(arr[Mesh.ARRAY_COLOR] is PackedColorArray, kind + ": vertex colours (alpha = sway weight)")
	var code: String = load("res://shaders/ground_cover.gdshader").code
	assert_true(code.contains("wind") and code.contains("TIME"), "wind sway")
	assert_true(code.contains("radius") and code.contains("fade"), "shrinks toward the edge")

func test_no_ground_cover_in_caves() -> void:
	assert_false(FileAccess.get_file_as_string("res://scripts/cave/cave_world.gd").contains("GroundCover"), "caves build no ground cover")
