extends "res://tests/test_case.gd"
## v4.2 §5b: skies and planets from Blender — textured sky bodies (2–4 per planet), night-sky
## panoramas per sector, weather-driven cloud layers, the 14 worlds' globe maps on the warp
## arrival planet and in the planet icons; smaller textures and fewer samples at low quality.

const Planets = preload("res://data/planets.gd")
const Globes = preload("res://data/globes.gd")
const SECTORS := ["boreas", "corvus", "lyra"]

func _tex(path: String) -> Texture2D:
	assert_true(ResourceLoader.exists(path), "exists: " + path)
	return load(path) if ResourceLoader.exists(path) else null

func _check(path: String, size: Vector2i) -> void:
	var t := _tex(path)
	if t == null:
		return
	assert_eq(Vector2i(t.get_width(), t.get_height()), size, "size of " + path)
	assert_true(t.get_image().is_compressed(), "VRAM-compressed: " + path)

func _sky(id: String, q: String = "high") -> SkyWeather:
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL[id], q)
	return sky

func _path_of(v) -> String:
	return (v as Resource).resource_path if v is Resource else ""

func test_textures_exist_and_are_compressed() -> void:
	var maps := {}
	for id in Planets.ALL:
		for b in Planets.ALL[id]["sky"].get("bodies", []):
			if b.has("map"):
				maps[b["map"]] = true
	assert_true(maps.size() >= 12, "many different body maps in use (%d)" % maps.size())
	for m in maps:
		_check(SkyWeather.SKY_TEX + "body_%s.png" % m, Vector2i(1024, 512))
	_check(SkyWeather.SKY_TEX + "rings.png", Vector2i(1024, 16))
	for s in SECTORS:
		_check(SkyWeather.SKY_TEX + "pano_%s.png" % s, Vector2i(2048, 1024))
		_check(SkyWeather.SKY_TEX + "pano_%s_low.png" % s, Vector2i(1024, 512))
	_check(SkyWeather.SKY_TEX + "clouds.png", Vector2i(1024, 1024))
	_check(SkyWeather.SKY_TEX + "clouds_low.png", Vector2i(512, 512))
	for id in Planets.ORDER:
		_check(Globes.path(id), Vector2i(1024, 512))
	_check(Globes.CLOUDS, Vector2i(1024, 512))

func test_every_planet_has_two_to_four_textured_bodies() -> void:
	var kinds := {}
	for id in Planets.ALL:
		var bodies: Array = Planets.ALL[id]["sky"].get("bodies", [])
		assert_true(bodies.size() >= 2 and bodies.size() <= SkyWeather.MAX_BODIES, "%s has 2–4 bodies (%d)" % [id, bodies.size()])
		for b in bodies:
			assert_true(b.has("map"), "%s: every body wears a Blender map" % id)
			kinds[b.get("kind", "moon")] = true
	assert_eq(SkyWeather.MAX_BODIES, 4, "up to four bodies in the shader arrays")
	for k in ["moon", "giant", "lattice"]:
		assert_true(kinds.has(k), "the skies still use the %s kind" % k)
	var code: String = SkyWeather.SKY_SHADER.code
	for u in ["body_tex3", "body_map[4]", "body_ring[4]", "ring_tex", "pano", "cloud_tex", "star_dir"]:
		assert_true(code.contains(u), "sky shader has " + u)

func test_sky_material_gets_body_maps_panorama_and_clouds() -> void:
	var sky := _sky("novaterra")
	var bodies: Array = Planets.ALL["novaterra"]["sky"]["bodies"]
	var maps: Array = sky.sky_mat.get_shader_parameter("body_map")
	for i in bodies.size():
		var t = sky.sky_mat.get_shader_parameter("body_tex%d" % i)
		assert_eq(_path_of(t), SkyWeather.SKY_TEX + "body_%s.png" % bodies[i]["map"], "body %d gets its map" % i)
		assert_eq((maps[i] as Vector4).x, 1.0, "body %d is drawn textured" % i)
	assert_true((maps[0] as Vector4).w > 0.0, "the giant's map is a height map too (bump at high quality)")
	var rings: Array = sky.sky_mat.get_shader_parameter("body_ring")
	assert_near((rings[0] as Vector4).x, (SkyWeather.RING_STYLE["icy"] * 4.0 + 2.0) / 16.0, 0.001, "Nova Terra's giant has icy rings from rings.png")
	assert_eq(_path_of(sky.sky_mat.get_shader_parameter("ring_tex")), SkyWeather.SKY_TEX + "rings.png", "ring texture")
	assert_eq(_path_of(sky.sky_mat.get_shader_parameter("pano")), SkyWeather.SKY_TEX + "pano_boreas.png", "Boreas panorama")
	assert_eq(_path_of(sky.sky_mat.get_shader_parameter("cloud_tex")), SkyWeather.SKY_TEX + "clouds.png", "cloud texture")
	assert_eq(float(sky.sky_mat.get_shader_parameter("cloud_detail")), 1.0, "full cloud detail at high quality")
	var basis: Basis = sky.sky_mat.get_shader_parameter("pano_basis")
	assert_true(basis.y.is_equal_approx(SkyWeather.dir_from(60.0, 35.0)), "the panorama's galactic pole is the galaxy axis")
	assert_true(float(sky.sky_mat.get_shader_parameter("pano_spin")) > 0.0, "the fixed stars turn slowly")
	# the panorama fades in at night, out by day; clouds follow the weather
	sky.set_time("noon")
	var day_pano := float(sky.sky_mat.get_shader_parameter("pano_amt"))
	var clear_cloud := float(sky.sky_mat.get_shader_parameter("cloud_cover"))
	assert_true(clear_cloud > 0.0, "a few clouds on a clear day")
	assert_eq(sky.sky_mat.get_shader_parameter("star_dir"), Vector3.ZERO, "by day the bodies are lit by the sun itself")
	sky.set_time("night")
	var night_pano := float(sky.sky_mat.get_shader_parameter("pano_amt"))
	assert_true(night_pano > day_pano + 0.4, "panorama bright at night (%.2f), faint by day (%.2f)" % [night_pano, day_pano])
	var sd: Vector3 = sky.sky_mat.get_shader_parameter("star_dir")
	assert_true(sd.y < 0.0 and sd.length() > 0.9, "at night the bodies are lit from the sun below the horizon")
	sky.set_weather("rain", true)
	assert_true(float(sky.sky_mat.get_shader_parameter("cloud_cover")) > clear_cloud + 0.3, "overcast in the rain")
	assert_true(float(sky.sky_mat.get_shader_parameter("pano_amt")) < night_pano, "rain clouds hide the panorama")
	sky.queue_free()
	# each sector has its own panorama
	for id in ["mnemosyne", "nyx"]:
		var s := _sky(id)
		var want := SkyWeather.SKY_TEX + "pano_%s.png" % Planets.ALL[id]["sector"]
		assert_eq(_path_of(s.sky_mat.get_shader_parameter("pano")), want, id + " shows its sector's panorama")
		s.queue_free()
	await tree.process_frame

func test_low_quality_uses_small_textures_and_fewer_samples() -> void:
	var sky := _sky("verdant", "low")
	assert_eq(_path_of(sky.sky_mat.get_shader_parameter("pano")), SkyWeather.SKY_TEX + "pano_boreas_low.png", "small panorama")
	assert_eq(_path_of(sky.sky_mat.get_shader_parameter("cloud_tex")), SkyWeather.SKY_TEX + "clouds_low.png", "small cloud texture")
	assert_eq(float(sky.sky_mat.get_shader_parameter("cloud_detail")), 0.0, "one cloud sample, no self-shadow")
	var maps: Array = sky.sky_mat.get_shader_parameter("body_map")
	for i in Planets.ALL["verdant"]["sky"]["bodies"].size():
		assert_eq((maps[i] as Vector4).x, 1.0, "bodies stay textured at low (body %d)" % i)
		assert_eq((maps[i] as Vector4).w, 0.0, "no bump samples at low (body %d)" % i)
	assert_eq(float(sky.sky_mat.get_shader_parameter("stars")), 0.0, "procedural stars off at low")
	sky.set_time("night")
	assert_true(float(sky.sky_mat.get_shader_parameter("pano_amt")) > 0.3, "the cheap panorama still makes the night sky at low")
	sky.queue_free()
	var a := (load(SkyWeather.SKY_TEX + "pano_boreas_low.png") as Texture2D).get_image().get_data_size()
	var b := (load(SkyWeather.SKY_TEX + "pano_boreas.png") as Texture2D).get_image().get_data_size()
	assert_true(a * 3 < b, "the low panorama is a quarter of the memory (%d vs %d bytes)" % [a, b])
	await tree.process_frame

func _warp(target: String, from: String, quality: String = "high") -> Array:
	GameState.reset()
	GameState.quality = quality
	GameState.current_planet = from
	GameState.current_region = "main"
	tree.set_meta("warp_target", target)
	tree.set_meta("warp_region", "main")
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	tree.root.add_child(vp)
	vp.add_child(w)
	await tree.process_frame
	w.set_process(false)
	return [w, vp]

func _done(r: Array) -> void:
	r[1].queue_free()
	await tree.process_frame
	tree.remove_meta("warp_region")
	GameState.reset()

func test_warp_planet_wears_the_destination_globe() -> void:
	expect_error("material_get_instance_shader_parameters")
	var r = await _warp("pyro", "novaterra")
	var w = r[0]
	var m: ShaderMaterial = w._dest["mat"]
	assert_eq(_path_of(m.get_shader_parameter("globe")), Globes.path("pyro"), "the arrival planet wears Pyro's globe map")
	assert_eq(_path_of(m.get_shader_parameter("clouds_tex")), Globes.CLOUDS, "and the shared cloud map")
	assert_eq(m.get_shader_parameter("cloud_ch"), Globes.cloud_mask(int(Globes.look("pyro")["cloud"])), "Pyro's cloud style")
	assert_true(float(m.get_shader_parameter("glow")) > 1.0, "lava glows")
	assert_eq(_path_of(w._orig["mat"].get_shader_parameter("globe")), Globes.path("novaterra"), "the departure world wears its own map")
	assert_eq(float(m.get_shader_parameter("detail")), 1.0, "cloud shadows at high quality")
	w.advance(3.5)
	assert_true(float(m.get_shader_parameter("spin")) > 0.0, "the world turns")
	await _done(r)
	# a tidally locked world keeps its day side (u = 0.5) under the sun
	r = await _warp("terminus", "novaterra", "low")
	w = r[0]
	m = w._dest["mat"]
	assert_eq(float(m.get_shader_parameter("detail")), 0.0, "fewer samples at low quality")
	w.advance(3.5)
	var s: Vector3 = (m.get_shader_parameter("sun_dir") as Vector3).normalized()
	assert_near(fposmod(atan2(s.x, s.z) / TAU + float(m.get_shader_parameter("lon0")), 1.0), 0.5, 0.001, "Terminus' day side faces the sun")
	assert_eq(float(m.get_shader_parameter("spin")), 0.0, "and does not turn")
	await _done(r)

func test_icons_rendered_from_the_globe_maps() -> void:
	var src := "res://assets/icons/planets/icon_sources.json"
	assert_true(FileAccess.file_exists(src), "the icon tool wrote its sources")
	var sources: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(src)) if FileAccess.file_exists(src) else {}
	for id in Planets.ORDER:
		var t: Texture2D = load(Planets.icon_path(id))
		assert_eq(Vector2i(t.get_width(), t.get_height()), Vector2i(256, 256), "256² icon " + id)
		assert_eq(String(sources.get(id, "")), FileAccess.get_md5(Globes.path(id)), "%s's icon is rendered from its current globe map" % id)
	for id in Planets.ORDER:
		assert_true(Globes.LOOK.has(id), id + " has a globe look")
