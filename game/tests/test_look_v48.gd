extends "res://tests/test_case.gd"
## v4.8 §G4, §G5, §G7, §G8, §G9: the sky's clouds, light in the shade, the picture's grade, creatures on
## phones, the caves' rock and crystals, the shore of the sea — at both qualities, on every planet.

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

func _cave(id: String, q: String) -> Node:
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/cave/cave_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	w.build(id)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	GameState.reset()

# ------------------------------------------------------------------ G4 sky
func test_clouds_cost_one_more_read_on_phones() -> void:
	var code: String = load("res://shaders/sky.gdshader").code
	var clouds := code.substr(code.find("if (cloud_cover > 0.0 || cirrus > 0.0)"))
	var a := clouds.find("if (cloud_detail > 0.5) {")
	var fine := clouds.substr(a, clouds.find("\n\t\t\t}", a) - a)
	assert_eq(clouds.count("texture(cloud_tex") - fine.count("texture(cloud_tex"), 2, "two reads at low (v4.7.1: one)")
	assert_true(clouds.count("texture(cloud_tex") <= 4, "no more than before at high")
	assert_false(clouds.contains("noise3("), "no value noise per pixel in the clouds any more")

# ------------------------------------------------------------------ G5 light and colour
func test_shade_is_never_black() -> void:
	for id in Planets.ORDER:
		var p: Dictionary = Planets.get_planet(id)
		for slot in TimeOfDay.allowed(p):
			var w: Dictionary = TimeOfDay.grade(p["weather"]["clear"], slot)
			var fill := SkyWeather.shade_fill(Color(w.get("sky_mid", w["sky_top"])), Color(w["sky_bot"]), float(w["ambient"]),
				SkyWeather.FILL_NIGHT if TimeOfDay.is_night(slot) else SkyWeather.FILL_DAY)
			var got: float = fill.srgb_to_linear().get_luminance() * float(w["ambient"]) * (1.0 - SkyWeather.SKY_SHARE)
			var least := SkyWeather.FILL_NIGHT if TimeOfDay.is_night(slot) else SkyWeather.FILL_DAY
			assert_true(got >= least * 0.93, "%s %s: the fill %.3f" % [id, slot, got])
			assert_true(got < 0.35, "%s %s: a fill, not a second sun (%.3f)" % [id, slot, got])

func test_the_fill_is_on_at_both_qualities_without_a_post_pass() -> void:
	for q in ["high", "low"]:
		var w = await _world("pyro", q)
		var env: Environment = w.sky.env
		assert_near(env.ambient_light_sky_contribution, SkyWeather.SKY_SHARE, 0.001, q + ": part of the ambient light is the fill")
		if q == "high":
			assert_true(env.fog_sun_scatter > 0.0 and env.fog_sun_scatter < 0.2, "high: the haze takes the sun's colour a little")
		else:   # (worked out for every pixel: 6 % of a phone's frame)
			assert_near(env.fog_sun_scatter, 0.0, 0.0001, "low: plain haze")
		w.sky.set_time("noon")
		var day := env.ambient_light_color
		w.sky.set_time("night")
		assert_true(env.ambient_light_color.srgb_to_linear().get_luminance() * env.ambient_light_energy < day.srgb_to_linear().get_luminance() * 1.0, q + ": less of it at night")
		assert_true(float(w.terrain_mat.get_shader_parameter("mist_amount")) > 0.1, q + ": mist in the hollows")
		if q == "low":
			assert_false(env.glow_enabled or env.adjustment_enabled, "low: nothing that needs a post pass")
			assert_true(w.lighting.postfx == null, "low: no post-processing")
		await _free(w)
	var nova = await _world("novaterra", "high")
	nova.sky._apply(1.0)
	assert_true(nova.sky.env.ambient_light_color.is_equal_approx(load("res://scripts/world/novaterra.gd").FILM["ambient_day"]) or TimeOfDay.is_night(nova.sky.time_slot),
		"Nova Terra's city keeps its film light")
	await _free(nova)

func test_every_planet_has_its_grade() -> void:
	var seen := {}
	for id in Planets.ORDER:
		assert_true(Lighting.GRADE.has(id), id + ": a grade")
		var g: Array = Lighting.GRADE[id]
		for c in [g[0], g[1]]:
			assert_true(c.r > 0.85 and c.r < 1.15 and c.g > 0.85 and c.g < 1.15 and c.b > 0.85 and c.b < 1.15, id + ": a lean, not a filter")
		assert_true(g[2] <= 0.5, id + ": a soft curve")
		seen[str(g)] = true
	assert_true(seen.size() >= 12, "the planets differ")
	var w = await _world("solaris", "high")
	var m: ShaderMaterial = w.lighting.postfx.material
	assert_near(float(m.get_shader_parameter("curve")), Lighting.GRADE["solaris"][2], 0.001, "set for the planet")
	await _free(w)

# ------------------------------------------------------------------ G7 creatures
func test_creatures_have_a_lit_edge_in_one_pass_on_phones() -> void:
	var w = await _world("verdant", "low")
	var checked := 0
	for c in w.creatures:
		for mi in c.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var m = mi.get_surface_override_material(s)
				if m is StandardMaterial3D and m.albedo_texture != null:
					checked += 1
					assert_true(m.rim_enabled, "a rim in the material itself")
					assert_true(m.next_pass == null, "and no second pass")
	assert_true(checked > 0, "textured creatures looked at")
	await _free(w)

# ------------------------------------------------------------------ G8 caves
func test_cave_rock_crystals_and_stalagmites() -> void:
	for spec in [["glacies", "high"], ["pyro", "low"]]:
		var w = await _cave(spec[0], spec[1])
		var rock := {}
		var crystal := {}
		for mi in w.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var m = mi.get_surface_override_material(s)
				if m == null:
					m = mi.mesh.surface_get_material(s)
				if m is ShaderMaterial and m.shader.resource_path == "res://shaders/cave_rock.gdshader":
					rock[m] = true
				if m is ShaderMaterial and m.shader.resource_path == "res://shaders/crystal.gdshader":
					crystal[m] = true
		assert_eq(rock.size(), 3, "%s: floor, wall and ceiling rock, shared" % spec[0])
		assert_eq(crystal.size(), 1, "%s: one crystal material" % spec[0])
		for m in rock:
			assert_eq(float(m.get_shader_parameter("detail")), 1.0 if spec[1] == "high" else 0.0, "one axis on phones")
			assert_true(m.get_shader_parameter("ground_tex") != null, "the terrain's rock")
		var env: Environment = w.find_children("*", "WorldEnvironment", true, false)[0].environment
		assert_true(env.background_color.is_equal_approx(env.fog_light_color), "passages fade into the same dark")
		assert_true(env.fog_light_color.get_luminance() > 0.015 and env.fog_light_color.get_luminance() < 0.2, "a dark with a hue (%.3f)" % env.fog_light_color.get_luminance())
		var rooms: int = w.layout["cells"].values().filter(func(c): return c["room"]).size()
		var st: Array = w.get_children().filter(func(n): return String(n.name).begins_with("Stalagmites"))
		assert_eq(st.size(), rooms * 2, "%s: two groups of stalagmites a room" % spec[0])
		for n in st:
			assert_true(n.position.distance_to(w.spawn_point()) > 5.0, "clear of where the explorer starts")
			for k in w.layout["cells"]:
				var c := CaveHeight.cell_center(k)
				assert_true(Vector2(n.position.x, n.position.z).distance_to(c) > 6.0, "in the corners, not in the way")
		await _free(w)

func test_surface_crystals_share_the_material() -> void:
	var w = await _world("lumen", "low")
	var mats := {}
	for n in w.props.get_children():
		var m = n.get("material_override")
		if m is ShaderMaterial and m.shader.resource_path == "res://shaders/crystal.gdshader":
			mats[m] = true
	assert_eq(mats.size(), 1, "every crystal of the planet in one material")
	await _free(w)

# ------------------------------------------------------------------ G9 the shore
func test_the_sea_knows_its_shore() -> void:
	for q in ["high", "low"]:
		var w = await _world("thalassia", q)
		var m: ShaderMaterial = (w.get_node("Sea").mesh as PlaneMesh).material
		assert_eq(int(m.get_shader_parameter("shore")), 2 if q == "high" else 1, q + ": depth per pixel / per vertex")
		assert_true(is_same(m.get_shader_parameter("height_tex"), w.contact_shadows.mat.get_shader_parameter("height_tex")), q + ": one height texture for all")
		assert_true(float(m.get_shader_parameter("foam")) > 0.5, "foam on water")
		await _free(w)
	var pool := Water.material(Color.RED, Color.BLACK, "acid")
	assert_true(pool.get_shader_parameter("shore") == null, "a hazard's pool stays as it was")

# ------------------------------------------------------------------ G7 trees
func test_shared_far_models_keep_their_vertex_colours() -> void:
	for q in ["high", "low"]:
		var w = await _world("verdant", q)
		var checked := 0
		for n in w.props.get_children():
			if n is MultiMeshInstance3D and n.multimesh.use_custom_data:
				checked += 1
				assert_true(n.multimesh.use_colors, "%s %s: custom data without instance colours blacks out the vertex colours" % [q, n.name])
				assert_true(n.multimesh.get_instance_color(0).is_equal_approx(Color.WHITE) or w.headless_fast, "white: the model's own")
		assert_true(checked > 0, q + ": families looked at")
		await _free(w)
