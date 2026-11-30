extends "res://tests/test_case.gd"
## v4.1 T2: the lava look (spec v4.1 §3): the Blender-baked crust tiles tile seamlessly; LavaLook
## builds the flow, river and sea materials with heat / flow_speed and a phone branch; the lava
## flow's surface hugs the terrain, falls to zero thickness at its outline, carries the downhill
## flow in its vertex colour and is lighter on phones; the advancing front smokes (not on phones);
## the lava sea uses the new material.

const TILES := ["lava_crust_albedo", "lava_heat", "lava_normal"]
const VENT := Vector2(-183.5, 558.9)   # Pyro's volcano (the deepest crater)

# ------------------------------------------------------------------ textures
func _png(name: String) -> Image:
	var img := Image.new()
	var bytes := FileAccess.get_file_as_bytes("res://assets/textures/lava/%s.png" % name)
	assert_eq(img.load_png_from_buffer(bytes), OK, name + " decodes")
	return img

## Mean absolute byte difference between row (or column) a and b of an image.
func _line_diff(data: PackedByteArray, w: int, bpp: int, a: int, b: int, rows: bool) -> float:
	var sum := 0
	for k in w:
		var ia := (a * w + k) * bpp if rows else (k * w + a) * bpp
		var ib := (b * w + k) * bpp if rows else (k * w + b) * bpp
		for c in bpp:
			sum += absi(data[ia + c] - data[ib + c])
	return float(sum) / float(w * bpp) / 255.0

func test_lava_textures_tile_seamlessly() -> void:
	for n in TILES:
		var img := _png(n)
		assert_eq(img.get_size(), Vector2i(1024, 1024), n + " is 1024²")
		var w := img.get_width()
		var data := img.get_data()
		var bpp := data.size() / (w * w)
		for rows in [true, false]:
			var seam := _line_diff(data, w, bpp, w - 1, 0, rows)   # the wrap: last line next to the first
			var worst := 0.0
			var mean := 0.0
			for k in 64:
				var a := 7 + k * 15
				var d := _line_diff(data, w, bpp, a, a + 1, rows)
				worst = maxf(worst, d)
				mean += d / 64.0
			var apart := _line_diff(data, w, bpp, 0, w / 2, rows)   # two unrelated lines
			var axis := "rows" if rows else "columns"
			assert_true(seam <= worst * 1.1, "%s %s: the wrap seam (%.4f) is like any neighbouring pair (up to %.4f)" % [n, axis, seam, worst])
			assert_true(seam < apart * 0.5, "%s %s: opposite edges match (%.4f vs unrelated %.4f)" % [n, axis, seam, apart])
			assert_true(mean > 0.0005, "%s %s has detail" % [n, axis])

func test_lava_textures_are_shaped_for_the_shader() -> void:
	var heat := _png("lava_heat")
	assert_eq(heat.get_format(), Image.FORMAT_L8, "the molten mask is one grey channel")
	var hot := 0
	var cold := 0
	for i in 4096:
		var v := heat.get_pixel((i * 37) % 1024, (i * 101) % 1024).r
		if v > 0.9:
			hot += 1
		elif v < 0.3:
			cold += 1
	assert_true(hot > 40 and hot < 800, "glowing crack cores are a minority (%d of 4096)" % hot)
	assert_true(cold > 2048, "most of the crust is cool: plate middles (%d of 4096)" % cold)
	var albedo := _png("lava_crust_albedo")
	assert_eq(albedo.get_format(), Image.FORMAT_RGBA8, "albedo + roughness in alpha")
	var normal := _png("lava_normal")
	var up := 0.0
	for i in 256:
		up += normal.get_pixel((i * 53) % 1024, (i * 29) % 1024).b / 256.0
	assert_true(up > 0.8, "a tangent-space normal map points mostly up (mean z %.2f)" % up)

# ------------------------------------------------------------------ materials
func test_lava_materials_and_parameters() -> void:
	var code: String = (load(LavaLook.SHADER) as Shader).code
	for u in ["uniform float heat", "uniform float flow_speed", "uniform bool low_quality", "uniform int mode"]:
		assert_true(code.contains(u), "lava.gdshader has " + u)
	for banned in ["SCREEN_TEXTURE", "hint_screen_texture", "DEPTH_TEXTURE", "hint_depth_texture"]:
		assert_false(code.contains(banned), "Compatibility-safe: no " + banned)
	var modes := {"flow": LavaLook.MODE_FLOW, "river": LavaLook.MODE_RIVER, "sea": LavaLook.MODE_SEA}
	for k in modes:
		for low in [false, true]:
			var m: ShaderMaterial = _material(k, low)
			var tag := "%s (%s)" % [k, "low" if low else "high"]
			assert_true(m is ShaderMaterial and m.shader.resource_path == LavaLook.SHADER, tag + ": the lava shader")
			assert_eq(m.get_shader_parameter("mode"), modes[k], tag + " mode")
			assert_eq(m.get_shader_parameter("low_quality"), low, tag + " phone branch")
			var heat = m.get_shader_parameter("heat")
			assert_true(heat != null and float(heat) > 0.5 and float(heat) <= 1.0, tag + ": starts hot (%s)" % str(heat))
			assert_true(float(m.get_shader_parameter("flow_speed")) > 0.0, tag + ": flows")
			assert_true(m.get_shader_parameter("crust_albedo") is Texture2D and m.get_shader_parameter("heat_mask") is Texture2D, tag + ": crust tiles")
			assert_eq(m.get_shader_parameter("crust_normal") is Texture2D, not low, tag + ": normal map only on high quality")
	var a := LavaLook.flow_material(false)
	var b := LavaLook.flow_material(false)
	a.set_shader_parameter("heat", 0.2)
	assert_eq(float(b.get_shader_parameter("heat")), 1.0, "each flow cools on its own material")

func _material(k: String, low: bool) -> ShaderMaterial:
	match k:
		"flow":
			return LavaLook.flow_material(low)
		"river":
			return LavaLook.river_material(low)
	return LavaLook.sea_material(low)

func test_lava_sea_uses_the_lava_material() -> void:
	var Planets = load("res://data/planets.gd")
	var sea := Water.sea_plane(Planets.get_planet("pyro"), -2.8)
	var m = (sea.mesh as PlaneMesh).material
	assert_true(m is ShaderMaterial and (m as ShaderMaterial).shader.resource_path == LavaLook.SHADER, "Pyro's lava sea: the crust shader")
	assert_eq((m as ShaderMaterial).get_shader_parameter("mode"), LavaLook.MODE_SEA, "in convection-cell mode")
	sea.free()
	var water := Water.sea_plane(Planets.get_planet("novaterra"), 0.0)
	var wm = (water.mesh as PlaneMesh).material
	assert_true(wm is ShaderMaterial and (wm as ShaderMaterial).shader.resource_path == "res://shaders/water.gdshader", "a water sea keeps the water shader")
	water.free()

# ------------------------------------------------------------------ the flow's surface
func _pyro_flow(low: bool, steps: int = 140) -> LavaFlow:
	var hf := HeightField.load_planet("pyro")
	var lay := Layout.get_planet("pyro")
	var flow := LavaFlow.new()
	flow.setup(hf, VENT, 280.0, 110.0, [{"c": Layout.v2(lay["cave"]["entrance"]), "r": LavaFlow.CAVE_CLEAR},
		{"c": Layout.v2(lay["landing"]), "r": LavaFlow.POD_CLEAR}], low)
	for i in steps:
		flow.step(LavaFlow.EMIT)
	flow.rebuild_mesh()
	return flow

func _arrays(flow: LavaFlow) -> Array:
	var mesh := flow._mesh.mesh as ArrayMesh
	assert_true(mesh != null and mesh.get_surface_count() == 1, "the lava surface is one mesh")
	return mesh.surface_get_arrays(0)

func test_flow_surface_hugs_the_terrain_and_rounds_off() -> void:
	expect_error("material_get_instance_shader_parameters")
	var hf := HeightField.load_planet("pyro")
	for low in [false, true]:
		var flow := _pyro_flow(low)
		var arr := _arrays(flow)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		assert_eq(cols.size(), verts.size(), "a colour per vertex")
		var below := 0
		var rim := 0
		var rim_high := 0
		var thick := 0.0
		for k in verts.size():
			var p := verts[k]
			var ground := hf.height_at(p.x, p.z)
			if p.y < ground - 0.001:
				below += 1
			if cols[k].a == 0.0:
				rim += 1
				if p.y - ground > LavaFlow.LIFT + 0.02 or cols[k].b < 0.99:
					rim_high += 1
			thick = maxf(thick, p.y - ground)
		var tag := "low" if low else "high"
		assert_eq(below, 0, tag + ": no vertex sinks below the terrain")
		assert_true(rim > 20, tag + ": an outline of rim vertices (%d)" % rim)
		assert_eq(rim_high, 0, tag + ": at the outline the thickness falls to 0, on the ground, edge weight 1")
		assert_true(thick > 1.0, tag + ": thick inside (%.1f m)" % thick)
		flow.free()

func test_flow_colours_point_downhill() -> void:
	expect_error("material_get_instance_shader_parameters")
	# a plain ramp: every vertex must flow down it
	var ramp := _Ramp.new()
	var flow := LavaFlow.new()
	flow.setup(ramp, Vector2.ZERO, 120.0, 0.0, [])
	for i in 100:
		flow.step(LavaFlow.EMIT)
	flow.rebuild_mesh()
	var cols: PackedColorArray = _arrays(flow)[Mesh.ARRAY_COLOR]
	var down := 0
	for c in cols:
		var d := Vector2(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0)
		if d.dot(Vector2(-0.25, 0.0)) < 0.0:   # against the terrain gradient (rising toward -x)
			down += 1
	assert_eq(down, cols.size(), "on a ramp all %d vertices flow downhill" % cols.size())
	flow.free()
	# Pyro's volcano: the crater lake stands still, the flow below it runs down the flank
	var hf := HeightField.load_planet("pyro")
	var pf := _pyro_flow(false)
	var arr := _arrays(pf)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var pcols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var slope := 0
	var ok := 0
	for k in verts.size():
		var p := verts[k]
		if Vector2(p.x, p.z).distance_to(VENT) < 115.0:   # the crater lake: level, it spills through its notch
			continue
		var g := Vector2(hf.height_at(p.x + 1.0, p.z) - hf.height_at(p.x - 1.0, p.z), hf.height_at(p.x, p.z + 1.0) - hf.height_at(p.x, p.z - 1.0))
		if g.length() < 0.2:   # flat ground: no fall line to follow
			continue
		slope += 1
		if Vector2(pcols[k].r * 2.0 - 1.0, pcols[k].g * 2.0 - 1.0).dot(g) < 0.0:
			ok += 1
	# (the lava follows its own surface: where it piles against a bank the fall line of the ground
	# beneath can point elsewhere, so a few vertices may disagree)
	assert_true(slope > 30 and ok >= slope * 0.75, "below the crater the flow colours run downhill (%d of %d sloped vertices)" % [ok, slope])
	pf.free()

class _Ramp:
	extends RefCounted
	func height_at(x: float, _z: float) -> float:
		return -0.25 * x   # falls toward +x

func test_flow_mesh_is_lighter_on_phones() -> void:
	expect_error("material_get_instance_shader_parameters")
	# the same lava (a disc around the vent) on both grids
	var hf := HeightField.load_planet("pyro")
	var counts := []
	for low in [false, true]:
		var flow := LavaFlow.new()
		flow.setup(hf, VENT, 280.0, 0.0, [], low)
		for i in flow.N * flow.N:
			if flow.centre(i % flow.N, i / flow.N).distance_to(VENT + Vector2(60, -40)) < 90.0:
				flow.t[i] = 2.0
		flow.rebuild_mesh()
		counts.append((_arrays(flow)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
		assert_true(flow._mat is ShaderMaterial and flow._mat.get_shader_parameter("low_quality") == low, "the flow's material follows the quality")
		flow.free()
	# (v4.2 N6: phones' nodes are 9.6 m apart, not 19 m — at 19 m the flat triangles let the terrain
	# poke through — so a third of the vertices, not a sixteenth)
	assert_true(counts[1] * 3 < counts[0], "phones draw far fewer lava vertices (%d vs %d)" % [counts[1], counts[0]])

func test_flow_cools_through_its_material() -> void:
	expect_error("material_get_instance_shader_parameters")
	var flow := _pyro_flow(false, 40)
	var m := flow._mat as ShaderMaterial
	assert_near(float(m.get_shader_parameter("heat")), 1.0, 0.001, "a fresh flow is hot")
	flow.set_heat(0.3)
	assert_near(float(m.get_shader_parameter("heat")), 0.3, 0.001, "cooling darkens the lava (shader heat)")
	assert_eq(flow.covered() > 0, true, "the lava is still there")
	flow.free()

# ------------------------------------------------------------------ the front
func _fake_pyro() -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup("pyro")
	await tree.physics_frame
	return w

func test_front_smoke_on_high_off_on_phones() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var quality: String = GameState.quality
	var w = await _fake_pyro()
	for q in ["high", "low"]:
		GameState.quality = q
		var hd := HazardDirector.new()
		w.add_child(hd)
		hd.setup(w)
		var er: Eruption = hd.disaster("volcanic_bombs")
		hd.event("volcanic_bombs").force_active()
		for i in 120:
			hd._process(0.1)
		var flow: LavaFlow = er.flow
		assert_true(flow != null and flow.covered() > 10, q + ": the lava runs")
		if q == "high":
			assert_true(flow.smoke != null and flow.haze != null, "high: smoke and heat haze at the front")
			assert_true(flow.front_active(), "high: the advancing front smokes")
			assert_true(flow.smoke.emission_points.size() > 0, "high: emitted along the front")
			var far := 0.0
			for p in flow.smoke.emission_points:
				far = maxf(far, Vector2(p.x, p.z).distance_to(er.vent))
			assert_true(far > flow.front() * 0.6, "high: at the far end of the flow (%.0f of %.0f m)" % [far, flow.front()])
			flow.set_heat(0.2)
			assert_false(flow.front_active(), "high: cooled lava stops smoking")
		else:
			assert_true(flow.smoke == null and flow.haze == null, "phones: no front particles")
			assert_false(flow.front_active(), "phones: nothing smokes")
		hd.queue_free()
		await tree.process_frame
	GameState.quality = quality
	w.queue_free()
