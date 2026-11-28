extends "res://tests/test_case.gd"
## Light FX (spec v2 §3): sky shader, god rays, creature rim light, glow pulse,
## screen post-processing that follows the quality setting, tool lights.

func _load_world(id: String, quality: String = "high") -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _load_cave(id: String, quality: String = "high") -> Node:
	GameState.reset()
	GameState.quality = quality
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build(id)
	return cw

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame

func _rays_near(root: Node, pos: Vector3, r: float) -> Array:
	return root.find_children("*", "MeshInstance3D", true, false).filter(func(m):
		return m.is_in_group("godray") and Vector2(m.global_position.x - pos.x, m.global_position.z - pos.z).length() < r)

func test_sky_shader_used() -> void:
	var w = await _load_world("glacies")
	var mat = w.sky.env.sky.sky_material
	assert_true(mat is ShaderMaterial, "sky is a ShaderMaterial")
	if mat is ShaderMaterial:
		assert_eq(mat.shader.resource_path, "res://shaders/sky.gdshader", "sky shader")
		assert_true(float(mat.get_shader_parameter("aurora")) > 0.0, "glacies shows an aurora")
		assert_eq(float(mat.get_shader_parameter("ring")), 0.0, "no ring on glacies")
	await _free(w)
	# headless dummy renderer logs this for one Architect-0 material (see test_world.gd)
	expect_error("material_get_instance_shader_parameters")
	var a = await _load_world("architect")
	assert_true(float(a.sky.sky_mat.get_shader_parameter("ring")) > 0.0, "architect shows a ring arc")
	assert_true(float(a.sky.sky_mat.get_shader_parameter("aurora")) > 0.0, "architect shows an aurora")
	await _free(a)
	var v = await _load_world("verdant")
	assert_eq(float(v.sky.sky_mat.get_shader_parameter("aurora")), 0.0, "no aurora on verdant")
	await _free(v)

func test_sky_follows_weather() -> void:
	var w = await _load_world("novaterra")
	w.sky.set_weather("spore", true)
	var top: Color = w.sky.sky_mat.get_shader_parameter("top_color")
	assert_true(top.is_equal_approx(Color(w.planet["weather"]["spore"]["sky_top"])), "top colour follows weather")
	var night_stars := float(w.sky.sky_mat.get_shader_parameter("stars"))
	w.sky.set_weather("clear", true)
	assert_true(float(w.sky.sky_mat.get_shader_parameter("stars")) < night_stars, "more stars when the sun is dim")
	await _free(w)

func test_postfx_follows_quality() -> void:
	var hi = await _load_world("aether", "high")
	var fx = hi.find_child("PostFX", true, false)
	assert_true(fx is CanvasLayer and fx.visible, "post FX on at high quality")
	assert_true(hi.find_child("LensFlare", true, false) != null, "lens flare on the surface at high quality")
	if fx is CanvasLayer:
		assert_true(fx.layer < 10, "post FX sits under the HUD (layer 10)")
	await _free(hi)
	var lo = await _load_world("aether", "low")
	assert_eq(lo.find_child("PostFX", true, false), null, "no post FX at low quality")
	assert_eq(lo.find_child("LensFlare", true, false), null, "no lens flare at low quality")
	await _free(lo)
	var cave = await _load_cave("pyro", "high")
	assert_true(cave.find_child("PostFX", true, false) != null, "post FX in caves too")
	assert_eq(cave.find_child("LensFlare", true, false), null, "no sun, no flare underground")
	await _free(cave)

func test_godrays_at_cave_and_pod() -> void:
	var w = await _load_world("pyro", "high")
	assert_true(_rays_near(w, w.pod_position(), 10.0).size() >= 1, "beacon beam at the pod")
	assert_true(_rays_near(w, w.cave_position(), 16.0).size() >= 1, "light column at the cave mouth")
	for r in w.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.is_in_group("godray")):
		var m = r.mesh.material
		assert_eq(m.shader.resource_path, "res://shaders/godray.gdshader", "god-ray shader")
		assert_true(float(m.get_shader_parameter("dust_amount")) > 0.0, "dust motes at high quality")
	await _free(w)
	var lo = await _load_world("pyro", "low")
	for r in lo.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.is_in_group("godray")):
		assert_eq(float(r.mesh.material.get_shader_parameter("dust_amount")), 0.0, "no dust at low quality")
	await _free(lo)
	var cw = await _load_cave("pyro")
	assert_true(_rays_near(cw, cw._core_pos, 4.0).size() >= 1, "light shaft on the core altar")
	assert_true(_rays_near(cw, cw._exit_pos, 4.0).size() >= 1, "daylight shaft at the cave exit")
	await _free(cw)

func test_creatures_have_rim() -> void:
	var w = await _load_world("aether")
	assert_true(w.creatures.size() > 0, "creatures spawned")
	for c in w.creatures.slice(0, 6):
		var checked := 0
		for mi in c.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var mat = mi.get_surface_override_material(s)
				assert_true(mat != null and mat.next_pass is ShaderMaterial, "rim pass on %s" % c.species["id"])
				if mat != null and mat.next_pass is ShaderMaterial:
					assert_eq(mat.next_pass.shader.resource_path, "res://shaders/rim.gdshader", "rim shader")
					checked += 1
		assert_true(checked > 0, "creature has rim-lit surfaces")
	await _free(w)

func test_glow_materials_pulse() -> void:
	var w = await _load_world("aether")
	var lit = w.find_child("Lighting", true, false)
	assert_true(lit != null and lit.pulse_count() > 0, "emissive props pulse")
	var m: StandardMaterial3D = lit.pulse_material(0)
	var before := m.emission_energy_multiplier
	lit._process(0.9)
	assert_true(not is_equal_approx(before, m.emission_energy_multiplier), "emission changes over time")
	await _free(w)

func test_tool_lights() -> void:
	var w = await _load_world("aether")
	var t = w.tools
	t.select("laser")
	t.holding = true
	t._process(0.016)
	assert_true(t.muzzle_light.visible and t.muzzle_light.light_energy > 0.0, "laser flash light while firing")
	t.holding = false
	t._process(0.016)
	assert_true(not t.muzzle_light.visible, "flash off when not firing")
	t.select("scanner")
	t.holding = true
	t._process(0.016)
	assert_true(t.scan_light.visible, "scanner light while scanning")
	t.holding = false
	t._process(0.016)
	assert_true(not t.scan_light.visible, "scanner light off when idle")
	await _free(w)

## v1 §4.11 mobile quality: 'low' has denser fog (shorter fog distance) and a shorter draw distance.
func test_low_quality_fog_and_draw_distance() -> void:
	var hi = await _load_world("aether", "high")
	var fog_hi: float = hi.sky.env.fog_density
	var far_hi: float = hi.player.camera.far
	await _free(hi)
	var lo = await _load_world("aether", "low")
	var fog_lo: float = lo.sky.env.fog_density
	var far_lo: float = lo.player.camera.far
	assert_true(fog_lo >= fog_hi * 1.5, "denser fog at low (%.4f vs %.4f)" % [fog_lo, fog_hi])
	assert_true(far_lo <= far_hi * 0.75, "shorter draw distance at low (%.0f m vs %.0f m)" % [far_lo, far_hi])
	# the far plane sits deep in the fog, so the cut-off edge is hidden
	assert_true(1.0 - exp(-fog_lo * far_lo) > 0.95, "fog hides the low-quality far plane (%.3f)" % (1.0 - exp(-fog_lo * far_lo)))
	lo.sky.visibility_mult = 2.0
	lo.sky._apply(1.0)
	assert_true(lo.sky.env.fog_density > fog_lo * 1.9, "hazard fog still thickens on top of the low-quality fog")
	await _free(lo)
