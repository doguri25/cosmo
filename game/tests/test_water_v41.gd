extends "res://tests/test_case.gd"
## v4.1 waterways (spec §4): baked textures, the 7-point ribbon, the river material and the bank dressing.

const Planets = preload("res://data/planets.gd")
const TEX := "res://assets/textures/water/"

func before_each(_t) -> void:
	GameState.reset()
	GameState.quality = "high"

func _river(id: String) -> River:
	var r := River.new()
	r.setup(HeightField.load_planet(id).river_line, float(Layout.get_planet(id)["river"]["width"]), Planets.ALL[id]["river"]["kind"])
	return r

func _plan(id: String) -> Array:
	var kind: String = Planets.ALL[id]["river"]["kind"]
	var out := []
	for c in Layout.get_planet(id)["river"]["crossings"]:
		out.append([Vector2(c[0], c[1]), RiverSystem.crossing_type(c[2], kind)])
	return out

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup(id)
	await tree.physics_frame
	return w

## A straight river along +z over a planar valley: the ground rises 0.25 m per metre from the channel.
## The surface falls gently for z < 0 and steeply (rapids) for z > 0.
func _valley() -> Array:
	var hf := HeightField.new()
	hf.heights.resize(HeightField.N * HeightField.N)
	hf.biome.resize(HeightField.N * HeightField.N)
	var surf := func(z: float) -> float:
		return 20.0 - 0.004 * (minf(z, 0.0) + 300.0) - 0.07 * maxf(z, 0.0)
	for iz in HeightField.N:
		var z := -HeightField.HALF + iz * HeightField.STEP
		var s: float = surf.call(z)
		for ix in HeightField.N:
			var x := -HeightField.HALF + ix * HeightField.STEP
			hf.heights[iz * HeightField.N + ix] = s - 2.0 + 0.25 * absf(x)
	var line := []
	for i in 61:
		var z := -300.0 + i * 10.0
		line.append([0.0, z, surf.call(z)])
	var r := River.new()
	r.setup(line, 18.0, "tidal")
	return [hf, r]

# ------------------------------------------------------------------ textures
## The imported texture's full-size pixels (lossless import, so the bake itself).
func _img(f: String) -> Image:
	var tex: Texture2D = load(TEX + f)
	if tex == null:
		return null
	var img := tex.get_image()
	if img.has_mipmaps():
		img.clear_mipmaps()
	if img.is_compressed():
		img.decompress()
	return img

func _edge_vs_inner(img: Image, ch: int, horizontal: bool) -> Vector2:
	var n := img.get_width()
	var wrap := 0.0
	var inner := 0.0
	for k in range(0, n, 4):
		var a := img.get_pixel(0, k) if horizontal else img.get_pixel(k, 0)
		var b := img.get_pixel(n - 1, k) if horizontal else img.get_pixel(k, n - 1)
		var c := img.get_pixel(1, k) if horizontal else img.get_pixel(k, 1)
		wrap += absf(a[ch] - b[ch])
		inner += absf(a[ch] - c[ch])
	return Vector2(wrap, inner) / (n / 4.0)

func test_water_textures_tile_seamlessly() -> void:
	for f in ["water_normal.png", "water_foam.png"]:
		var img := _img(f)
		assert_true(img != null and img.get_width() == 1024 and img.get_height() == 1024, f + " is a 1024² tile")
		if img == null:
			continue
		for ch in 4:
			for horiz in [true, false]:
				var d := _edge_vs_inner(img, ch, horiz)
				# across the wrap the step is no bigger than between two neighbouring pixels inside
				assert_true(d.x <= d.y * 1.6 + 0.01, "%s channel %d wraps %s (edge %.4f, inner %.4f)" % [f, ch, "left-right" if horiz else "top-bottom", d.x, d.y])
	var nm := _img("water_normal.png")
	var sum := Vector3.ZERO
	var cnt := 0
	for y in range(0, 1024, 16):
		for x in range(0, 1024, 16):
			var c := nm.get_pixel(x, y)
			sum += Vector3(c.r, c.g, c.b) * 2.0 - Vector3.ONE
			cnt += 1
	sum /= cnt
	assert_true(sum.z > 0.8, "a tangent-space normal map points up on average (%.2f)" % sum.z)
	assert_true(absf(sum.x) < 0.08 and absf(sum.y) < 0.08, "ripples lean every way evenly (%.3f, %.3f)" % [sum.x, sum.y])
	var reeds := _img("reed_atlas.png")
	assert_true(reeds != null and reeds.detect_alpha() != Image.ALPHA_NONE, "the reed atlas is alpha cut")

func test_bank_models_carry_their_weights() -> void:
	for m in RiverSystem.ROCKS:
		var parts := ModelLib.parts("res://assets/models/props/%s.glb" % m)
		assert_true(parts.size() >= 1, m + " loads")
		if parts.is_empty():
			continue
		var arr: Array = (parts[0]["mesh"] as Mesh).surface_get_arrays(0)
		var cols = arr[Mesh.ARRAY_COLOR]
		assert_true(cols is PackedColorArray and cols.size() > 0, m + " has wet / moss / cavity vertex colours")
		if cols is PackedColorArray and cols.size() > 0:
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var lo_wet := 0.0
			var hi_wet := 0.0
			var lo_n := 0
			var hi_n := 0
			for i in verts.size():
				if verts[i].y < 0.0:
					lo_wet += cols[i].r
					lo_n += 1
				elif verts[i].y > 0.25:
					hi_wet += cols[i].r
					hi_n += 1
			assert_true(lo_n > 0 and hi_n > 0 and lo_wet / lo_n > hi_wet / hi_n + 0.3, m + ": the lower part is wet, the top dry")
	var reed_parts := ModelLib.parts("res://assets/models/props/reeds.glb")
	assert_true(reed_parts.size() == 2, "reeds: cards and cattails (%d parts)" % reed_parts.size())
	for part in reed_parts:
		var arr: Array = (part["mesh"] as Mesh).surface_get_arrays(0)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols = arr[Mesh.ARRAY_COLOR]
		assert_true(cols is PackedColorArray and cols.size() == verts.size(), "reed sway weights in the vertex colour")
		if not (cols is PackedColorArray) or cols.size() != verts.size():
			continue
		for i in verts.size():
			if verts[i].y < 0.05:
				assert_true(cols[i].r < 0.05, "roots stay put (%.2f at %.2f m)" % [cols[i].r, verts[i].y])
			elif verts[i].y > 1.2:
				assert_true(cols[i].r > 0.5, "tips sway (%.2f at %.2f m)" % [cols[i].r, verts[i].y])

# ------------------------------------------------------------------ ribbon
func test_ribbon_has_seven_points_across() -> void:
	var hf := HeightField.load_planet("aether")
	var r := _river("aether")
	var secs := RiverSystem.ribbon_sections(r, hf, 1.5)
	assert_eq(secs.size(), r.pts.size(), "a cross-section per centreline point")
	var arrays := RiverSystem.ribbon_arrays(secs)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	assert_eq(verts.size(), RiverSystem.RIBBON_POINTS * secs.size(), "7 vertices per cross-section")
	assert_eq(RiverSystem.RIBBON_POINTS, 7, "seven points")
	assert_eq((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size(), (secs.size() - 1) * 6 * 6, "six quads between two sections")
	for key in [Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
		assert_eq(arrays[key].size(), verts.size(), "an attribute per vertex (%d)" % key)
	assert_eq((arrays[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size(), verts.size() * 4, "tangents for the ripple normals")
	var crowned := 0
	for s in secs:
		var lat: PackedFloat32Array = s["lat"]
		var ys: PackedFloat32Array = s["y"]
		for k in 6:
			assert_true(lat[k + 1] > lat[k], "offsets run bank to bank")
		assert_near(lat[2], -r.width * 0.5, 0.01, "channel edge at half the width (left)")
		assert_near(lat[4], r.width * 0.5, 0.01, "channel edge at half the width (right)")
		if ys[3] > ys[2] + 0.02 and ys[3] > ys[4] + 0.02:
			crowned += 1
	assert_eq(crowned, secs.size(), "the centre stands a little higher than the channel edges")
	r.free()

func test_ribbon_edges_tuck_under_the_bank() -> void:
	for id in ["aether", "verdant", "glacies", "pyro", "architect", "solaris"]:
		var hf := HeightField.load_planet(id)
		var r := _river(id)
		var secs := RiverSystem.ribbon_sections(r, hf, 1.5)
		var bad := 0
		var met := 0
		for s in secs:
			var p: Vector3 = s["p"]
			var acr: Vector3 = s["acr"]
			var lat: PackedFloat32Array = s["lat"]
			var ys: PackedFloat32Array = s["y"]
			var dep: PackedFloat32Array = s["depth"]
			for k in [0, 6]:
				var q := p + acr * lat[k]
				if ys[k] > hf.height_at(q.x, q.z) + 0.001:
					bad += 1
			for k in [1, 5]:
				if dep[k] == 0.0:
					# the waterline vertex sits where the ground first reaches the surface
					var q := p + acr * lat[k]
					assert_true(hf.height_at(q.x, q.z) >= p.y - 0.001, "%s waterline on the bank" % id)
					met += 1
		assert_eq(bad, 0, "%s: every outer edge is at or under the ground" % id)
		assert_true(met > secs.size(), "%s: the surface meets its banks (%d of %d sides)" % [id, met, secs.size() * 2])
		# the waterline swings out no faster than SHORE_TURN per metre along the river (no spikes)
		for i in range(1, secs.size()):
			var a: Dictionary = secs[i - 1]
			var b: Dictionary = secs[i]
			var run := Vector2(b["p"].x - a["p"].x, b["p"].z - a["p"].z).length()
			for k in [1, 5]:
				var grow := absf((b["lat"] as PackedFloat32Array)[k]) - absf((a["lat"] as PackedFloat32Array)[k])
				assert_true(absf(grow) <= run * RiverSystem.SHORE_TURN + 0.01 or (b["depth"] as PackedFloat32Array)[k] == 0.0 and (a["depth"] as PackedFloat32Array)[k] == 0.0,
					"%s: the waterline turns gently at %d (%.1f m over %.1f m)" % [id, i, grow, run])
		r.free()

func test_ribbon_width_holds_on_bends() -> void:
	for id in ["aether", "glacies", "nyx"]:
		var r := _river(id)
		var secs := RiverSystem.ribbon_sections(r, HeightField.load_planet(id), 1.5)
		var verts: PackedVector3Array = RiverSystem.ribbon_arrays(secs)[Mesh.ARRAY_VERTEX]
		var m := RiverSystem.RIBBON_POINTS
		var folds := 0
		for i in secs.size() - 1:
			var t: Vector3 = secs[i]["t"]
			for k in m:
				var d := verts[(i + 1) * m + k] - verts[i * m + k]
				if Vector2(d.x, d.z).dot(Vector2(t.x, t.z)) <= 0.0:
					folds += 1
			# the channel is as wide on a bend as on a straight
			var w := Vector2(verts[i * m + 4].x - verts[i * m + 2].x, verts[i * m + 4].z - verts[i * m + 2].z).length()
			assert_near(w, r.width, 0.05, "%s channel width at %d" % [id, i])
		assert_eq(folds, 0, "%s: the ribbon never folds back on a bend" % id)
		r.free()

func test_rapids_grow_with_the_slope() -> void:
	var last := -1.0
	for k in 21:
		var v := RiverSystem.rapids_for_slope(k * 0.01)
		assert_true(v >= last, "rapids never fall as the slope steepens")
		last = v
	assert_eq(RiverSystem.rapids_for_slope(0.0), 0.0, "a flat river has no rapids")
	assert_eq(RiverSystem.rapids_for_slope(0.2), 1.0, "a steep one is all rapids")
	var v := _valley()
	var hf: HeightField = v[0]
	var r: River = v[1]
	var secs := RiverSystem.ribbon_sections(r, hf, 1.5)
	var cols: PackedColorArray = RiverSystem.ribbon_arrays(secs)[Mesh.ARRAY_COLOR]
	var gentle := cols[RiverSystem.RIBBON_POINTS * 10 + 3].r     # z = -200
	var steep := cols[RiverSystem.RIBBON_POINTS * 50 + 3].r      # z = +200
	assert_true(steep > gentle + 0.5, "the steep reach churns into rapids (%.2f vs %.2f)" % [steep, gentle])
	# the valley's ground is above the surface past the channel: the waterline is the first sample
	# beyond it, and the hidden edge reaches past the surge height
	var lat: PackedFloat32Array = secs[10]["lat"]
	assert_true(lat[5] > 9.0 and lat[5] < 11.0 and lat[6] > lat[5], "waterline just past the channel, hidden edge beyond (%.2f, %.2f)" % [lat[5], lat[6]])
	r.free()

func test_churn_marks_fords_and_stepping_stones() -> void:
	var hf := HeightField.load_planet("aether")
	var r := _river("aether")
	var plan := _plan("aether")
	var churn := RiverSystem.churn_points(plan)
	assert_true(churn.size() >= 2, "aether has stepping stones and a ford")
	var secs := RiverSystem.ribbon_sections(r, hf, 1.5)
	var cols: PackedColorArray = RiverSystem.ribbon_arrays(secs, churn)[Mesh.ARRAY_COLOR]
	for i in secs.size():
		var p: Vector3 = secs[i]["p"]
		var near := 1e9
		for q in churn:
			near = minf(near, Vector2(p.x, p.z).distance_to(q))
		var c := cols[i * RiverSystem.RIBBON_POINTS + 3].b
		if near < 5.0:
			assert_true(c > 0.8, "churning water at a crossing (%.2f)" % c)
		elif near > RiverSystem.CHURN_R:
			assert_eq(c, 0.0, "calm water away from crossings")
	r.free()

# ------------------------------------------------------------------ material
func test_river_material_per_kind() -> void:
	for kind in ["tidal", "methane", "acid", "plasma", "blackwater", "flashflood"]:
		var r := River.new()
		r.setup([[0.0, 0.0, 1.0], [0.0, 50.0, 0.5]], 18.0, kind)
		var m: ShaderMaterial = RiverSystem.liquid_material(r, false, Planets.ALL["aether"])
		assert_eq(m.shader, load("res://shaders/river.gdshader"), kind + ": the river shader")
		assert_eq(int(m.get_shader_parameter("kind")), RiverSystem.SHADER_KIND[kind], kind + " look")
		assert_true(m.get_shader_parameter("normal_tex") is Texture2D and m.get_shader_parameter("foam_tex") is Texture2D, kind + ": ripple and foam tiles")
		assert_near(float(m.get_shader_parameter("channel_half")), 9.0, 0.001, kind + ": the current's half width")
		assert_false(bool(m.get_shader_parameter("low_quality")), kind + ": full quality")
		var lo: ShaderMaterial = RiverSystem.liquid_material(r, true, Planets.ALL["aether"])
		assert_true(bool(lo.get_shader_parameter("low_quality")), kind + ": the phone look is cheaper")
		r.free()

func test_lava_river_uses_lava_look_when_present() -> void:
	var r := River.new()
	r.setup([[0.0, 0.0, 1.0], [0.0, 50.0, 0.5]], 18.0, "lava")
	var m := RiverSystem.liquid_material(r, false, Planets.ALL["pyro"])
	assert_true(m != null, "lava gets a material")
	if ResourceLoader.exists(RiverSystem.LAVA_LOOK):
		assert_false(RiverSystem._is_river_shader(m), "LavaLook draws the lava river")
	else:
		assert_true(RiverSystem._is_river_shader(m) and int(m.get_shader_parameter("kind")) == 1, "without LavaLook the river shader's lava")
	r.free()

func test_speed_and_surge_reach_the_shader() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("aether")
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	w.place_player(600.0, 600.0)
	rs._physics_process(0.1)
	var m: ShaderMaterial = rs.mat
	assert_true(float(m.get_shader_parameter("speed")) > 0.0, "the tide runs downstream")
	rs.river.surge = 1.0
	rs._physics_process(0.1)
	assert_true(float(m.get_shader_parameter("speed")) < 0.0, "a surge reverses the drawn flow")
	assert_near(float(m.get_shader_parameter("surge")), 1.0, 0.001, "and churns the water")
	assert_near(rs.mesh_inst.position.y, River.SURGE_HEIGHT, 0.001, "the surface rises with the surge")
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ bank dressing
func _all(d: Dictionary) -> Array:
	var out := []
	for k in d:
		for xf in d[k]:
			out.append([k, xf])
	return out

func test_bank_dressing_rules() -> void:
	for id in ["aether", "verdant", "glacies", "pyro", "architect", "solaris"]:
		var hf := HeightField.load_planet(id)
		var r := _river(id)
		var plan := _plan(id)
		var secs := RiverSystem.ribbon_sections(r, hf, 1.5)
		var lay := Layout.get_planet(id)
		var d := RiverSystem.bank_plan(r, secs, hf, plan, lay, 1.0, 77)
		var rocks := 0
		for m in RiverSystem.ROCKS:
			rocks += d[m].size()
		assert_true(rocks > 60, "%s: stones along the banks (%d)" % [id, rocks])
		if r.kind in RiverSystem.REED_KINDS:
			assert_true(d["reeds"].size() > 60, "%s: reeds by the water (%d)" % [id, d["reeds"].size()])
		else:
			assert_eq(d["reeds"].size(), 0, "%s: no reeds by %s" % [id, r.kind])
		var reach := r.width * 0.5 + RiverSystem.FILL_REACH + 10.0   # waterline (or the foot of its face) + the bank band
		for item in _all(d):
			var o: Vector3 = (item[1] as Transform3D).origin
			var c := r.closest(o)
			assert_true(float(c["dist"]) >= r.width * 0.5, "%s: %s not in the channel (%.1f m)" % [id, item[0], c["dist"]])
			assert_true(float(c["dist"]) <= reach, "%s: %s on the bank band (%.1f m)" % [id, item[0], c["dist"]])
			for pc in plan:
				assert_true(Vector2(o.x, o.z).distance_to(pc[0]) >= float(RiverSystem.CLEAR_R[pc[1]]), "%s: %s keeps the %s clear" % [id, item[0], pc[1]])
			assert_near(o.y, hf.height_at(o.x, o.z), 0.1, "%s: %s stands on the ground" % [id, item[0]])
			if item[0] == "reeds":
				var surf: float = c["point"].y
				assert_true(o.y > surf - 0.75 and o.y < surf + 1.2, "%s: reeds at the waterline (%.2f vs %.2f)" % [id, o.y, surf])
		# fewer on phones, the same layout for the same run seed, another for another
		var low := RiverSystem.bank_plan(r, secs, hf, plan, lay, RiverSystem.LOW_DENSITY, 77)
		assert_true(_all(low).size() < _all(d).size() * 0.6, "%s: phones get fewer (%d vs %d)" % [id, _all(low).size(), _all(d).size()])
		var again := RiverSystem.bank_plan(r, secs, hf, plan, lay, 1.0, 77)
		assert_eq(_all(again), _all(d), "%s: deterministic for a seed" % id)
		var other := RiverSystem.bank_plan(r, secs, hf, plan, lay, 1.0, 78)
		assert_true(_all(other) != _all(d), "%s: another run, another bank" % id)
		r.free()

func test_world_dresses_the_banks() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.run_seed = 1234
	var w = await _fake("verdant")
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	var mesh: MeshInstance3D = rs.find_child("RiverMesh", true, false)
	assert_true(mesh != null and mesh.mesh.get_surface_count() == 1, "the river ribbon")
	if mesh:
		var verts: PackedVector3Array = mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		assert_eq(verts.size(), rs.river.pts.size() * RiverSystem.RIBBON_POINTS, "7 points per section")
	var banks := rs.find_child("RiverBanks", true, false)
	assert_true(banks != null and banks.get_child_count() > 4, "bank dressing MultiMeshes")
	assert_true(int(rs.bank_counts.get("reeds", 0)) > 0 and int(rs.bank_counts.get("river_rock_a", 0)) > 0, "reeds and stones: %s" % [rs.bank_counts])
	var reed_shader := load("res://shaders/river_reeds.gdshader")
	var rock_shader := load("res://shaders/river_rock.gdshader")
	var shaders := {}
	for mmi in banks.get_children():
		assert_true(mmi is MultiMeshInstance3D and mmi.visibility_range_end > 0.0, "culled by distance")
		shaders[(mmi.material_override as ShaderMaterial).shader] = true
	assert_true(shaders.has(reed_shader) and shaders.has(rock_shader), "reed and stone shaders")
	var high: Dictionary = rs.bank_counts.duplicate()
	w.queue_free()
	await tree.process_frame
	GameState.quality = "low"
	var w2 = await _fake("verdant")
	var rs2 := RiverSystem.new()
	w2.add_child(rs2)
	rs2.setup(w2)
	var total_hi := 0
	var total_lo := 0
	for k in high:
		total_hi += int(high[k])
		total_lo += int(rs2.bank_counts.get(k, 0))
	assert_true(total_lo < total_hi * 0.6, "fewer on low quality (%d vs %d)" % [total_lo, total_hi])
	assert_true(bool((rs2.mat as ShaderMaterial).get_shader_parameter("low_quality")), "the cheap water on low quality")
	GameState.quality = "high"
	w2.queue_free()
	await tree.process_frame

func test_pyro_lava_and_acid_banks_have_no_reeds() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("pyro")
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	assert_true(rs.creek != null, "pyro's acid creek")
	assert_eq(int(rs.bank_counts.get("reeds", 0)), 0, "no reeds by lava or acid")
	assert_true(int(rs.bank_counts.get("river_rock_a", 0)) + int(rs.bank_counts.get("river_rock_b", 0)) > 20, "but stones: %s" % [rs.bank_counts])
	var cm: MeshInstance3D = rs.find_child("CreekMesh", true, false)
	assert_true(cm != null, "the creek ribbon")
	if cm:
		var verts: PackedVector3Array = cm.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		assert_eq(verts.size(), rs.creek.pts.size() * RiverSystem.RIBBON_POINTS, "the creek gets the same cross-section")
	w.queue_free()
	await tree.process_frame

func test_crossings_reach_the_bank() -> void:
	expect_error("material_get_instance_shader_parameters")
	var hf := HeightField.load_planet("aether")
	var r := _river("aether")
	for c in Layout.get_planet("aether")["river"]["crossings"]:
		if c[2] != "stones":
			continue
		var cl := r.closest(Vector3(c[0], 0, c[1]))
		var t: Vector3 = cl["tangent"]
		var nrm := Vector3(-t.z, 0, t.x)
		var centre: Vector3 = cl["point"]
		var offs := RiverSystem.approach_offsets(r, hf, centre, nrm, (r.width + 4.0) * 0.5 + RiverSystem.APPROACH_STEP)
		assert_true(offs.size() >= 2, "stones carry the crossing over the deeper water (%d)" % offs.size())
		for side in [-1.0, 1.0]:
			# from the last stone (or the crossing itself) one step reaches ground near the surface
			var last := (r.width + 4.0) * 0.5
			for o in offs:
				if signf(o) == side:
					last = maxf(last, absf(o))
			var q: Vector3 = centre + nrm * side * (last + RiverSystem.APPROACH_STEP)
			assert_true(hf.height_at(q.x, q.z) > centre.y - 0.5, "the next step is the bank (%.2f below the surface)" % (centre.y - hf.height_at(q.x, q.z)))
	var lava := River.new()
	lava.setup(hf.river_line, 18.0, "lava")
	assert_eq(RiverSystem.approach_offsets(lava, hf, lava.pts[60], Vector3.RIGHT, 13.0).size(), 0, "lava rivers keep their bridges only")
	lava.free()
	r.free()
	var w = await _fake("aether")
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	assert_true(rs.find_children("ApproachStone*", "", true, false).size() >= 2, "approach stones are built")
	w.queue_free()
	await tree.process_frame
