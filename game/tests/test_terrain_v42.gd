extends "res://tests/test_case.gd"
## v4.2 T3: terrain variety, detailed rocks and grounded structures (spec v4.2 §4, §5, §9 N3/N8):
## landforms on every planet, strata on cliffs, Blender rocks with variants and LODs, no structure
## standing above the ground on any map, lighter low-quality forests, v4.0 prop places off rivers.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const P := "res://assets/models/props/"
const LANDFORMS := ["mesas", "canyons", "terraces", "sinkholes", "karst", "dune_sea", "columns"]
const GAP := 0.15   # m: the most a structure's foot may stand above the ground

func after_each(_t) -> void:
	PropsScatter.record_all = false
	GameState.quality = "high"
	GameState.reset()

func _world(id: String, region: String = "main", q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame

static func _tris(path: String) -> int:
	var n := 0
	for part in ModelLib.parts(path):
		var mesh: Mesh = part["mesh"]
		for s in mesh.get_surface_count():
			var arr: Array = mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return n

static func _aabb(path: String) -> AABB:
	var out := AABB()
	var first := true
	for part in ModelLib.parts(path):
		var a: AABB = (part["xform"] as Transform3D) * (part["mesh"] as Mesh).get_aabb()
		out = a if first else out.merge(a)
		first = false
	return out

# ------------------------------------------------------------------ landforms (spec §5)
func test_every_planet_gains_two_landform_kinds() -> void:
	for pid in Planets.ORDER:
		var kinds := {}
		for rid in Regions.ids(pid):
			var lay: Dictionary = Layout.get_planet(pid) if rid == "main" else Layout.get_region(pid, rid)
			for k in LANDFORMS:
				if not lay.get(k, []).is_empty():
					kinds[k] = true
		assert_true(kinds.size() >= 2, "%s has at least two new landforms (%s)" % [pid, ", ".join(kinds.keys())])
	var all := {}
	for pid in Planets.ORDER:
		for rid in Regions.ids(pid):
			var lay: Dictionary = Layout.get_planet(pid) if rid == "main" else Layout.get_region(pid, rid)
			for k in LANDFORMS:
				if not lay.get(k, []).is_empty():
					all[k] = true
	assert_eq(all.size(), LANDFORMS.size(), "every kind of landform is used somewhere")

func test_landforms_show_in_the_baked_ground() -> void:
	# a mesa stands flat-topped above its foot; a canyon floor lies well below its rims; a sinkhole is a pit
	var hf := HeightField.load_planet("mnemosyne", "mesa")
	var lay := Layout.get_region("mnemosyne", "mesa")
	var m: Dictionary = lay["mesas"][0]
	var c := Layout.v2(m["c"])
	var top := hf.height_at(c.x, c.y)
	var r := float(m["r"])
	var spread := 0.0
	for i in 8:
		spread = maxf(spread, absf(hf.height_at(c.x + cos(i * TAU / 8.0) * r * 0.25, c.y + sin(i * TAU / 8.0) * r * 0.25) - top))
	var foot := INF
	for i in 8:
		var d := r * (2.2 if float(m.get("e", 1.0)) > 0.0 else 2.0)
		foot = minf(foot, hf.height_at(c.x + cos(i * TAU / 8.0) * d, c.y + sin(i * TAU / 8.0) * d))
	assert_true(spread < 2.5, "the mesa's top is a flat table (%.1f m)" % spread)
	assert_true(top > foot + float(m["h"]) * 0.6, "the mesa stands %.0f m over its foot" % (top - foot))
	var hc := HeightField.load_planet("glacies", "main")
	var cn: Dictionary = Layout.get_planet("glacies")["canyons"][0]
	var pts: Array = cn["points"]
	var mid := Layout.v2(pts[pts.size() / 2])
	var nxt := Layout.v2(pts[pts.size() / 2 + 1])
	var side := (nxt - mid).normalized().orthogonal()
	var floor_h := hc.height_at(mid.x, mid.y)
	var rim := maxf(hc.height_at(mid.x + side.x * 45.0, mid.y + side.y * 45.0), hc.height_at(mid.x - side.x * 45.0, mid.y - side.y * 45.0))
	assert_true(rim > floor_h + 8.0, "the canyon floor lies %.0f m below its rim" % (rim - floor_h))
	var hs := HeightField.load_planet("verdant", "main")
	var sk: Dictionary = Layout.get_planet("verdant")["sinkholes"][0]
	var sc := Layout.v2(sk["c"])
	assert_true(hs.height_at(sc.x, sc.y) < hs.water_level, "Verdant's sinkholes are cenotes: water stands in them")

func test_strata_colours_from_the_planet() -> void:
	for pid in ["solaris", "mnemosyne", "pyro"]:
		var p: Dictionary = Planets.get_planet(pid)
		var st := GroundLook.strata_colors(p)
		assert_eq(st.size(), 3, pid + " has three bed colours")
		assert_true(st[0].get_luminance() > st[1].get_luminance(), pid + ": a pale and a dark bed")
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/terrain.gdshader")
		GroundLook.apply(m, p, "low")
		assert_eq(m.get_shader_parameter("strata_a"), st[0], pid + " strata reach the terrain shader")
		assert_near(float(m.get_shader_parameter("strata_strength")), 1.0, 0.001, pid + " strata on")
	var src := FileAccess.get_file_as_string("res://shaders/terrain.gdshader")
	assert_true(src.contains("strata_col(wpos, rn, n2)"), "both quality paths draw the beds")
	assert_eq(src.count("strata_col(wpos"), 2, "high and low quality both use the strata (ALU only, no extra fetch)")

# ------------------------------------------------------------------ rocks (spec §4)
func test_rock_models_variants_lods_and_sizes() -> void:
	var old_size := {"rock_a": Vector3(2.82, 1.94, 2.46), "rock_b": Vector3(4.41, 3.0, 3.19), "rock_c": Vector3(2.07, 3.58, 2.13)}
	for fam in PropsScatter.ROCK_VARIANTS:
		var variants: Array = PropsScatter.ROCK_VARIANTS[fam]
		assert_true(variants.size() >= 2 and variants.size() <= 3, fam + " has 2-3 shape variants")
		for v in variants:
			var path: String = P + v[0] + ".glb"
			var lod: String = P + v[0] + "_lod.glb"
			assert_true(ResourceLoader.exists(path) and ResourceLoader.exists(lod), v[0] + " and its LOD exist")
			var t := _tris(path)
			var tl := _tris(lod)
			assert_true(t >= 800 and t <= 2500, "%s: %d triangles" % [v[0], t])
			assert_true(tl * 4 < t, "%s LOD is much lighter (%d < %d / 4)" % [v[0], tl, t])
			var s := _aabb(path).size
			var o: Vector3 = old_size[fam]
			for k in 3:
				assert_true(s[k] > o[k] * 0.55 and s[k] < o[k] * 1.6, "%s keeps about the old size on axis %d (%.2f vs %.2f)" % [v[0], k, s[k], o[k]])
			var mesh: Mesh = ModelLib.parts(path)[0]["mesh"]
			var arr: Array = mesh.surface_get_arrays(0)
			assert_true(arr[Mesh.ARRAY_COLOR] is PackedColorArray and (arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() > 0, v[0] + " carries moss / dust / AO vertex colours")
			assert_true(arr[Mesh.ARRAY_TEX_UV] is PackedVector2Array, v[0] + " has UVs into the baked atlas")
			assert_eq(mesh.surface_get_material(0).resource_name, "RockBaked", v[0] + " material")
	for name in ["stepping_stone", "stepping_stone_2", "stepping_stone_3", "boulder", "basalt_columns"]:
		assert_true(ResourceLoader.exists(P + name + ".glb"), name + " exists")
	var st := _aabb(P + "stepping_stone.glb")
	assert_near(st.end.y, 0.6, 0.05, "the stepping stone's tread stays at +0.6 m")
	assert_true(st.size.x > 2.2 and st.size.x < 3.2, "the stepping stone keeps its 2.8 m width")
	for name in ["cave_pillar", "cave_stalactites"]:
		var mesh: Mesh = ModelLib.parts("res://assets/models/cave/%s.glb" % name)[0]["mesh"]
		assert_eq(mesh.surface_get_material(0).resource_name, "RockBaked", name + " is a detailed rock too")
	assert_eq(Boulder.MODEL, P + "boulder.glb", "the rolling boulder has its own model")
	for tex in ["rocks_normal", "rocks_ao"]:
		var t: Texture2D = load("res://assets/textures/rocks/%s.png" % tex)
		assert_true(t != null and t.get_width() == 1024, tex + " atlas")
		var imp := ConfigFile.new()
		imp.load("res://assets/textures/rocks/%s.png.import" % tex)
		assert_eq(int(imp.get_value("params", "compress/mode", 0)), 2, tex + " is VRAM-compressed")

func test_rock_material_tints_like_before() -> void:
	var base: Mesh = ModelLib.parts(P + "rock_a.glb")[0]["mesh"]
	var m := ModelLib.tinted(base.surface_get_material(0), Color("#a35a32"), Color("#fde047"))
	assert_true(m is ShaderMaterial and (m as ShaderMaterial).shader.resource_path.ends_with("rock.gdshader"), "rocks get the rock shader")
	assert_eq((m as ShaderMaterial).get_shader_parameter("skin"), Color("#a35a32"), "tinted with the planet's rock colour")
	assert_true((m as ShaderMaterial).get_shader_parameter("normal_atlas") != null, "baked normals")
	assert_true((m as ShaderMaterial).get_shader_parameter("ao_atlas") != null, "baked occlusion")
	# other models' plain "Rock" materials (floating islands, fossils) keep their colour
	var plain := StandardMaterial3D.new()
	plain.resource_name = "Rock"
	plain.albedo_color = Color(0.4, 0.3, 0.3)
	assert_true(ModelLib.tinted(plain, Color.RED, Color.WHITE) is StandardMaterial3D, "a plain Rock slot is not the baked rock")

func test_rock_variants_mix_without_moving_the_rocks() -> void:
	var w = await _world("aether")
	var p: PropsScatter = w.props
	for v in PropsScatter.ROCK_VARIANTS["rock_a"]:
		assert_true(int(p.placed_by_model.get(v[0], 0)) > 20, "Aether shows %s (%d)" % [v[0], int(p.placed_by_model.get(v[0], 0))])
	var cols: Array = p.colliders.duplicate(true)
	await _free(w)
	var w2 = await _world("aether")
	assert_eq(w2.props.colliders, cols, "same run seed: the same rocks in the same places")
	var lod := 0
	var near := 0
	for mmi in w2.props.find_children("rock_*", "MultiMeshInstance3D", false, false):
		var mat: ShaderMaterial = (mmi as MultiMeshInstance3D).multimesh.mesh.surface_get_material(0)
		var mode: int = mat.get_shader_parameter("lod_mode")
		if String(mmi.name).contains("_lod_"):
			lod += 1
			assert_eq(mode, 2, "%s: the rock LOD shows beyond the switch" % mmi.name)
			assert_true(mat.get_shader_parameter("pick_variant"), "%s: one mesh for the family's variants" % mmi.name)
		else:
			near += 1
			assert_eq(mode, 1, "%s: the detailed rock only near" % mmi.name)
	assert_true(lod > 0 and near > 0, "rocks near and far (%d, %d)" % [near, lod])
	await _free(w2)

# ------------------------------------------------------------------ grounding (spec §4)
func _gaps(w: Node, label: String) -> int:
	var hf: HeightField = w.hf
	var checked := 0
	for n in w.find_children("*", "Node3D", true, false):
		if not n.has_meta("footprint"):
			continue
		var base: float = n.get_meta("footprint_base")
		var bottom_of_model: float = (n as Node3D).global_position.y + Placement.model_bottom(n)
		if n.find_children("*", "MeshInstance3D", true, false).size() > 0:
			assert_true(absf(bottom_of_model - base) < 0.05, "%s %s: the model's foot is on its base (%.2f vs %.2f)" % [label, n.name, bottom_of_model, base])
		for f in n.get_meta("footprint"):
			var c: Vector2 = f["c"]
			var r: float = f["r"]
			var worst := -INF
			for i in 13:
				var p := c if i == 12 else c + Vector2.from_angle(i / 12.0 * TAU + 0.13) * r * 0.97
				worst = maxf(worst, float(f["bottom"]) - hf.height_at(p.x, p.y))
			assert_true(worst <= GAP, "%s %s: no foot stands over %.2f m above the ground (%.2f m)" % [label, n.name, GAP, worst])
			checked += 1
	return checked

func test_no_structure_floats_on_any_map() -> void:
	var feet := 0
	for pid in Planets.ORDER:
		if pid == "novaterra":
			continue   # no Architect ruins in the city maps
		for rid in Regions.ids(pid):
			var w = await _world(pid, rid)
			feet += _gaps(w, "%s:%s" % [pid, rid])
			await _free(w)
	assert_true(feet > 200, "every map's ruins and Architect sites checked (%d feet)" % feet)

func test_props_sit_on_their_lowest_ground() -> void:
	PropsScatter.record_all = true
	for id in ["meteora", "pyro:caldera", "mnemosyne:mesa"]:
		var w = await _world(id.get_slice(":", 0), id.get_slice(":", 1) if id.contains(":") else "main")
		var hf: HeightField = w.hf
		var n := 0
		for g in w.props.grounded:
			var c: Vector2 = g["c"]
			var worst := -INF
			for i in 12:
				var p := c + Vector2.from_angle(i / 12.0 * TAU + 0.2) * float(g["r"]) * 0.97
				worst = maxf(worst, float(g["y"]) - hf.height_at(p.x, p.y))
			assert_true(worst <= GAP, "%s %s at (%.0f, %.0f) stands %.2f m over the ground" % [id, g["model"], c.x, c.y, worst])
			n += 1
		assert_true(n > 100, "%s props checked (%d)" % [id, n])
		await _free(w)

func test_slope_arch_gets_footings() -> void:
	# Meteora's arch stands across a slope (a pillar used to float 8 m up): one foot now has a plinth
	var w = await _world("meteora")
	var footings := 0
	for n in w.find_children("Footing", "MeshInstance3D", true, false):
		footings += 1
		assert_true(n.has_meta("footing_bottom"), "a footing knows its bottom")
	assert_true(footings >= 1, "footings under the feet over falling ground (%d)" % footings)
	await _free(w)

# ------------------------------------------------------------------ N3 (spec §9)
func test_low_quality_forest_is_light_again() -> void:
	var w = await _world("verdant", "main", "low")
	var p: PropsScatter = w.props
	var nodes := p.get_child_count()
	assert_true(nodes <= 333, "low quality Verdant props back at the v4.0 level (%d nodes <= 333)" % nodes)
	for mmi in p.find_children("*", "MultiMeshInstance3D", false, false):
		var n := String(mmi.name)
		var parts := n.split("_")
		var cx := int(parts[-2])
		var cz := int(parts[-1])
		assert_true(cx < PropsScatter.REGIONS and cz < PropsScatter.REGIONS, n + ": low quality uses the 384 m regions only")
		if n.begins_with("alien_tree"):
			var mat: ShaderMaterial = (mmi as MultiMeshInstance3D).multimesh.mesh.surface_get_material(0)
			assert_eq(int(mat.get_shader_parameter("lod_mode")), 0, n + ": no near / LOD switch to pop on phones")
	await _free(w)
	var hi = await _world("verdant")
	var bands := 0
	for m in hi.props.sway_materials:
		var mode := int((m as ShaderMaterial).get_shader_parameter("lod_mode"))
		if mode == 1 or mode == 2:
			bands += 1
			assert_near(float((m as ShaderMaterial).get_shader_parameter("lod_band")), PropsScatter.LOD_BAND, 0.01, "the switch cross-fades")
	assert_true(bands > 0, "high quality keeps the near / LOD switch, dithered")
	var src := FileAccess.get_file_as_string("res://shaders/tree_sway.gdshaderinc")
	assert_true(src.contains("lod_dropped") and src.contains("discard"), "the tree shaders dither the switch")
	await _free(hi)

# ------------------------------------------------------------------ N8 (spec §9)
## v4.0's placement loop (props_scatter.gd at v4.0.0) for one SETS entry: [x, z] of every placed prop.
static func _v40_places(planet_id: String, hf: HeightField, layout: Dictionary, entry: Array, density: float) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:props" % planet_id)
	var zones: Array = layout.get("hazard_zones", [])
	var land: Vector2 = Layout.v2(layout["landing"])
	var cave: Vector2 = Layout.v2(layout["cave"]["entrance"]) if layout["cave"].has("entrance") else Vector2(99999, 99999)
	var city_r: float = float(layout["city"]["r"]) if layout.has("city") else 0.0
	var out := []
	var count := int(entry[1] * density)
	var rule: String = entry[4]
	var tries := 0
	var placed := 0
	while placed < count and tries < count * 12:
		tries += 1
		var x := rng.randf_range(-700, 700)
		var z := rng.randf_range(-700, 700)
		if rule == "zone":
			if zones.is_empty():
				continue
			var zz: Dictionary = zones[rng.randi() % zones.size()]
			var a := rng.randf() * TAU
			var d := sqrt(rng.randf()) * float(zz["r"])
			x = zz["c"][0] + cos(a) * d
			z = zz["c"][1] + sin(a) * d
		var p2 := Vector2(x, z)
		if p2.distance_to(land) < 40.0 or p2.distance_to(cave) < 30.0 or (city_r > 0.0 and p2.length() < city_r + 10.0):
			continue
		var h := hf.height_at(x, z)
		if h < hf.water_level + 0.4:
			continue
		var b := hf.biome_at(x, z)
		if b == HeightField.BIOME_RIVER or b == HeightField.BIOME_LANDING or b == HeightField.BIOME_CAVE:
			continue
		var n := hf.normal_at(x, z)
		if rule == "slope" and n.y > 0.85:
			continue
		if rule == "flat" and n.y < 0.9:
			continue
		if rule == "zone" and b != HeightField.BIOME_ZONE:
			continue
		rng.randf_range(entry[2], entry[3])
		rng.randf()
		rng.randf_range(0.85, 1.2)
		out.append(Vector2(x, z))
		placed += 1
	return out

func test_props_off_the_river_keep_their_v40_places() -> void:
	for id in ["verdant", "aether", "pyro"]:
		GameState.reset()
		var hf := HeightField.load_planet(id, "main")
		var lay := Layout.get_planet(id)
		var ref := PropsScatter.new()
		ref.river_exclusion = false   # the v4.0 placement: nothing kept off the rivers
		ref.record = true
		ref.build(id, hf, lay, 1.0)
		var now := PropsScatter.new()
		now.record = true
		now.build(id, hf, lay, 1.0)
		# the reference is v4.0's own loop: its first entry, place by place
		var first: Array = PropsScatter.SETS[id][0]
		var v40 := _v40_places(id, hf, lay, first, 1.0)
		var ref_first := []
		for p in ref.placements:
			if p["model"] == first[0]:
				ref_first.append(Vector2(p["x"], p["z"]))
		assert_eq(ref_first.size(), v40.size(), "%s: the reference places as many %s as v4.0" % [id, first[0]])
		var same := 0
		for i in mini(ref_first.size(), v40.size()):
			if ref_first[i].distance_to(v40[i]) < 0.001:
				same += 1
		assert_eq(same, v40.size(), "%s: the reference puts every %s where v4.0 did" % [id, first[0]])
		# now: the reference minus the spots in the river, every other prop in its v4.0 place
		var keys := {}
		for p in ref.placements:
			keys["%s|%.3f|%.3f" % [p["model"], p["x"], p["z"]]] = true
		var moved := 0
		for p in now.placements:
			if not keys.has("%s|%.3f|%.3f" % [p["model"], p["x"], p["z"]]):
				moved += 1
		var wet := 0
		for m in now.wet_dropped:
			wet += int(now.wet_dropped[m])
		assert_eq(moved, 0, "%s: no prop off the river moved from its v4.0 place" % id)
		assert_eq(now.placements.size() + wet, ref.placements.size(), "%s: only the river spots are left out (%d)" % [id, wet])
		assert_true(wet > 0, "%s: something would have grown in the river (%d)" % [id, wet])
		for p in now.placements:
			if now._wet(p["x"], p["z"], hf.height_at(p["x"], p["z"])):
				assert_true(false, "%s: %s stands in the river" % [id, p["model"]])
				break
		ref.free()
		now.free()
