extends "res://tests/test_case.gd"
## v4.1 T4: Blender trees (spec v4.1 §5): bark / leaf / glow surfaces with sway weights,
## variants mixed in the forests, colliders kept, LOD models beyond LOD_NEAR, ferns.

const P := "res://assets/models/props/"
const TREES := ["alien_tree_jungle", "alien_tree_jungle_b", "alien_tree_jungle_c", "alien_tree_mushroom", "alien_tree_mushroom_b"]

func _world(id: String, q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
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

## {"bark"|"leaf"|"glow": {mesh, colors, verts, tris}} of a model's parts (by material name).
static func _surfaces(path: String) -> Dictionary:
	var out := {}
	for part in ModelLib.parts(path):
		var mesh: Mesh = part["mesh"]
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			var n := mat.resource_name if mat else ""
			var kind := "bark" if n.begins_with("Bark") else ("leaf" if n.begins_with("Leaf") else ("glow" if n.begins_with("Glow") else n))
			var arr: Array = mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			out[kind] = {"mesh": mesh, "surfaces": mesh.get_surface_count(), "colors": arr[Mesh.ARRAY_COLOR], "verts": verts,
				"tris": (idx.size() if idx != null else verts.size()) / 3}
	return out

static func _tris(path: String) -> int:
	var n := 0
	for k in _surfaces(path).values():
		n += int(k["tris"])
	return n

# ------------------------------------------------------------------ models
func test_tree_models_have_bark_leaf_glow_and_vertex_colours() -> void:
	for m in TREES + ["fern_bush"]:
		for suffix in (["", "_lod"] if m != "fern_bush" else [""]):
			var path: String = P + m + suffix + ".glb"
			assert_true(ResourceLoader.exists(path), path + " exists")
			if not ResourceLoader.exists(path):
				continue
			var s := _surfaces(path)
			for kind in ["bark", "leaf", "glow"]:
				assert_true(s.has(kind), "%s has a %s surface (%s)" % [path, kind, s.keys()])
				if not s.has(kind):
					continue
				assert_eq(int(s[kind]["surfaces"]), 1, "%s %s: one surface per mesh node (one material override)" % [path, kind])
				var cols = s[kind]["colors"]
				assert_true(cols != null and cols.size() == s[kind]["verts"].size(), "%s %s has vertex colours" % [path, kind])

func test_sway_weight_rises_from_trunk_base_to_leaves() -> void:
	for m in TREES:
		var s := _surfaces(P + m + ".glb")
		var bark: PackedColorArray = s["bark"]["colors"]
		var bv: PackedVector3Array = s["bark"]["verts"]
		var base_max := 0.0
		for i in bv.size():
			if bv[i].y < 0.05:   # at and below the ground
				base_max = maxf(base_max, bark[i].g)
		assert_true(base_max < 0.1, "%s: the trunk base is still (%.2f)" % [m, base_max])
		var leaf: PackedColorArray = s["leaf"]["colors"]
		var lmean := 0.0
		for c in leaf:
			lmean += c.g
		lmean /= maxf(1.0, leaf.size())
		var bmean := 0.0
		for c in bark:
			bmean += c.g
		bmean /= maxf(1.0, bark.size())
		assert_true(lmean > bmean, "%s: leaves sway more than the bark (%.2f > %.2f)" % [m, lmean, bmean])
		if m.begins_with("alien_tree_jungle"):
			var lmax := 0.0
			for c in leaf:
				lmax = maxf(lmax, c.g)
			assert_true(lmax > 0.9 and lmean > 0.5, "%s: leaf tips reach full sway (max %.2f, mean %.2f)" % [m, lmax, lmean])
		# ambient occlusion: some vertices are shaded, none black
		var ao_min := 1.0
		var ao_max := 0.0
		for c in bark + leaf:
			ao_min = minf(ao_min, c.r)
			ao_max = maxf(ao_max, c.r)
		assert_true(ao_min > 0.05 and ao_min < 0.6 and ao_max > 0.9, "%s: vertex AO %.2f..%.2f" % [m, ao_min, ao_max])

func test_triangle_budgets_and_lod_is_lighter() -> void:
	for m in TREES:
		var near := _tris(P + m + ".glb")
		var far := _tris(P + m + "_lod.glb")
		assert_true(near >= 1500 and near <= 6500, "%s: %d triangles (detailed, MultiMesh forests)" % [m, near])
		assert_true(far * 3 <= near, "%s: LOD %d triangles <= a third of %d" % [m, far, near])
		var nl: int = _surfaces(P + m + ".glb")["leaf"]["tris"]
		var fl: int = _surfaces(P + m + "_lod.glb")["leaf"]["tris"]
		assert_true(fl * 2 <= nl, "%s: LOD has far fewer leaf cards (%d vs %d triangles)" % [m, fl, nl])
	assert_true(_tris(P + "fern_bush.glb") <= 1200, "fern bush is light (%d)" % _tris(P + "fern_bush.glb"))

func test_models_keep_the_old_size() -> void:
	# the scatter scale ranges and collider radii were tuned for these heights (old: ~15 m, ~8.7 m)
	var want := {"alien_tree_jungle": [12.0, 17.0], "alien_tree_jungle_b": [11.0, 17.0], "alien_tree_jungle_c": [12.0, 17.0],
		"alien_tree_mushroom": [7.0, 10.0], "alien_tree_mushroom_b": [7.0, 10.0], "fern_bush": [0.8, 2.2]}
	for m in want:
		var top := 0.0
		for k in _surfaces(P + m + ".glb").values():
			for v in k["verts"]:
				top = maxf(top, v.y)
		assert_true(top >= want[m][0] and top <= want[m][1], "%s top at %.1f m" % [m, top])

func test_tree_shaders() -> void:
	var inc := FileAccess.get_file_as_string("res://shaders/tree_sway.gdshaderinc")
	for key in ["uniform vec3 skin", "uniform vec3 glow_color", "uniform float wind", "COLOR.g", "ALPHA_SCISSOR_THRESHOLD", "MAIN_CAM_INV_VIEW_MATRIX", "lod_mode"]:
		assert_true(inc.contains(key), "tree_sway.gdshaderinc has " + key)
	assert_true(load("res://shaders/tree_sway.gdshader") is Shader, "bark shader loads")
	assert_true(load("res://shaders/tree_sway_leaf.gdshader") is Shader, "leaf shader loads")
	assert_true(FileAccess.get_file_as_string("res://shaders/tree_sway_leaf.gdshader").contains("cull_disabled"), "leaf cards are two-sided")
	for t in ["bark_albedo", "bark_normal", "stalk_albedo", "stalk_normal", "leaf_atlas"]:
		assert_true(load("res://assets/textures/trees/%s.png" % t) is Texture2D, t + " loads")
	var bark := PropsScatter.tree_material("Bark", Color.GREEN, Color.CYAN, 1, 150.0)
	assert_eq(bark.get_shader_parameter("lod_mode"), 1, "near model mode")
	assert_true(bark.get_shader_parameter("albedo_tex") != null, "bark texture set")
	var leaf := PropsScatter.tree_material("Leaf", Color.GREEN, Color.CYAN)
	assert_true(leaf.shader.resource_path.ends_with("tree_sway_leaf.gdshader") and leaf.get_shader_parameter("leaf_tex") != null, "leaf material")
	assert_eq(PropsScatter.tree_material("Glow", Color.GREEN, Color.CYAN).get_shader_parameter("part"), 1, "glow part")

# ------------------------------------------------------------------ scatter
func test_verdant_mixes_variants_and_keeps_colliders() -> void:
	var w = await _world("verdant")
	var p: PropsScatter = w.props
	for m in TREES:
		assert_true(int(p.placed_by_model.get(m, 0)) > 20, "Verdant grows %s (%d)" % [m, int(p.placed_by_model.get(m, 0))])
	var jungle := 0
	var mush := 0
	for m in p.placed_by_model:
		if m.begins_with("alien_tree_jungle"):
			jungle += int(p.placed_by_model[m])
		elif m.begins_with("alien_tree_mushroom"):
			mush += int(p.placed_by_model[m])
	# v4.2 N8: a spot in a river keeps its turn (and its share of the count) but grows nothing
	var wet_j := int(p.wet_dropped.get("alien_tree_jungle", 0))
	var wet_m := int(p.wet_dropped.get("alien_tree_mushroom", 0))
	assert_eq(jungle + wet_j, 520, "the jungle entry keeps its count (variants share it; %d in the river)" % wet_j)
	assert_eq(mush + wet_m, 200, "the mushroom entry keeps its count (%d in the river)" % wet_m)
	var tree_cols := 0
	for c in p.colliders:
		var m: String = c["model"]
		assert_false(m == PropsScatter.FERN, "ferns have no colliders")
		if m.begins_with("alien_tree_jungle"):
			tree_cols += 1
			assert_true(float(c["r"]) >= 0.9 * 0.7 - 0.001 and float(c["r"]) <= 0.9 * 1.5 + 0.001, "jungle collider radius %.2f" % c["r"])
		elif m.begins_with("alien_tree_mushroom"):
			tree_cols += 1
			assert_true(float(c["r"]) >= 0.7 * 0.6 - 0.001 and float(c["r"]) <= 0.7 * 1.4 + 0.001, "mushroom collider radius %.2f" % c["r"])
	assert_eq(tree_cols, 720 - wet_j - wet_m, "every tree keeps its collider")
	assert_true(p.fern_count > 300, "ferns under the jungle trees (%d)" % p.fern_count)
	await _free(w)

func test_variant_choice_is_deterministic() -> void:
	var a = await _world("verdant")
	var ca: Array = a.props.colliders.duplicate(true)
	var fa: int = a.props.fern_count
	await _free(a)
	var b = await _world("verdant")
	assert_eq(b.props.colliders, ca, "same run seed: same trees, variants and colliders")
	assert_eq(b.props.fern_count, fa, "same ferns")
	await _free(b)

func test_lod_instances_exist() -> void:
	var w = await _world("verdant")
	var p: PropsScatter = w.props
	var near := 0
	var far := 0
	var ferns := 0
	for mmi in p.find_children("*", "MultiMeshInstance3D", false, false):
		var n := String(mmi.name)
		if not (n.begins_with("alien_tree") or n.begins_with("fern")):
			continue
		# v4.2 N3: one node per cell; the parts are surfaces of one mesh, each with its material
		var mesh: Mesh = mmi.multimesh.mesh
		assert_true(mesh.get_surface_count() >= 2, n + " draws the merged parts (%d surfaces)" % mesh.get_surface_count())
		var mat: ShaderMaterial = mesh.surface_get_material(0)
		for s in mesh.get_surface_count():
			var sm: ShaderMaterial = mesh.surface_get_material(s)
			assert_true(sm != null and sm.shader.resource_path.contains("tree_sway"), n + " uses a tree_sway shader")
			assert_eq(sm.get_shader_parameter("lod_mode"), mat.get_shader_parameter("lod_mode"), n + " one LOD mode per node")
		var mode: int = mat.get_shader_parameter("lod_mode")
		if n.begins_with("fern"):
			ferns += 1
			assert_eq(mode, 3, n + " fades out")
			assert_eq(mmi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, n + " casts no shadow")
		elif n.contains("_lod_"):
			far += 1
			assert_eq(mode, 2, n + " LOD shows beyond lod_near")
			assert_near(float(mat.get_shader_parameter("lod_near")), p.lod_near, 0.01, n + " switch distance")
			assert_eq(mmi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, n + " LOD casts no shadow")
			assert_true(mmi.visibility_range_end >= 500.0, n + " far trees stay visible")
		else:
			near += 1
			assert_eq(mode, 1, n + " detailed model only near")
			assert_true(mmi.visibility_range_end <= p.lod_near + PropsScatter.LOD_BAND * 0.5 + PropsScatter.TREE_REACH + 0.01, n + " cell culled beyond its reach")
			assert_true(mmi.visibility_range_end >= p.lod_near + PropsScatter.TREE_CELL * 0.7, n + " cell reaches every instance within lod_near")
	assert_true(near > 20 and far > 20, "near and LOD cells (%d, %d)" % [near, far])
	assert_true(ferns > 0, "fern cells")
	assert_near(p.lod_near, PropsScatter.LOD_NEAR["high"], 0.01, "high quality switch distance")
	await _free(w)

func test_low_quality_uses_lod_sooner_and_fewer_ferns() -> void:
	var hi = await _world("verdant", "high")
	var hi_ferns: int = hi.props.fern_count
	var hi_near: float = hi.props.lod_near
	var hi_range: float = hi.props.fern_range
	await _free(hi)
	var lo = await _world("verdant", "low")
	assert_true(lo.props.lod_near < hi_near, "low: LOD sooner (%.0f < %.0f m)" % [lo.props.lod_near, hi_near])
	assert_true(lo.props.fern_count * 3 < hi_ferns, "low: far fewer ferns (%d vs %d)" % [lo.props.fern_count, hi_ferns])
	assert_true(lo.props.fern_range < hi_range, "low: ferns fade sooner (%.0f < %.0f m)" % [lo.props.fern_range, hi_range])
	await _free(lo)

func test_ferns_only_on_jungle_planets() -> void:
	for id in ["novaterra", "nyx"]:
		var w = await _world(id)
		var jungle: bool = id in PropsScatter.FERN_PLANETS
		assert_eq(w.props.fern_count > 0, jungle, "%s ferns: %d" % [id, w.props.fern_count])
		await _free(w)

func test_wind_follows_the_weather() -> void:
	var w = await _world("verdant")
	var p: PropsScatter = w.props
	assert_true(p.sway_materials.size() >= 6, "tree materials get the wind (%d)" % p.sway_materials.size())
	w.sky.weather = "dust"
	for i in 40:
		p._process(0.5)
	var m: ShaderMaterial = p.sway_materials[0]
	assert_near(float(m.get_shader_parameter("wind")), GroundCover.WIND["dust"], 0.05, "a dust storm bends the trees")
	assert_eq(m.get_shader_parameter("wind_dir"), p.wind_dir, "the trees bend with the grass")
	await _free(w)
