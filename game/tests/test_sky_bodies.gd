extends "res://tests/test_case.gd"
## v3 W5: alien skies — moons, gas giants, second suns, black holes, galaxy (spec v3 §5).

const Planets = preload("res://data/planets.gd")

func _sky(id: String, q: String = "high") -> SkyWeather:
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL[id], q)
	return sky

func test_every_planet_has_alien_sky() -> void:
	for id in Planets.ALL:
		var s: Dictionary = Planets.ALL[id].get("sky", {})
		var has: bool = not s.get("bodies", []).is_empty() or s.has("sun2") or s.has("black_hole")
		assert_true(has, "%s has moons, giants, a second sun or a black hole" % id)

func test_body_params_reach_shader() -> void:
	var sky := _sky("novaterra")
	var dirs: Array = sky.sky_mat.get_shader_parameter("body_dir")
	var cols: Array = sky.sky_mat.get_shader_parameter("body_color")
	assert_eq(dirs.size(), SkyWeather.MAX_BODIES, "fixed-size body arrays")
	var giant := -1
	for i in dirs.size():
		if int(round((cols[i] as Vector4).w)) == SkyWeather.KIND["giant"]:
			giant = i
	assert_true(giant >= 0, "Nova Terra shows its gas giant")
	var b: Dictionary = Planets.ALL["novaterra"]["sky"]["bodies"][0]
	assert_true((dirs[giant] as Vector4).w > deg_to_rad(5.0), "a big disc (angular radius %.3f rad)" % (dirs[giant] as Vector4).w)
	var want := SkyWeather.dir_from(float(b["az"]), float(b["el"]))
	var got := Vector3((dirs[0] as Vector4).x, (dirs[0] as Vector4).y, (dirs[0] as Vector4).z)
	assert_true(got.is_equal_approx(want), "direction from az/el")
	sky.queue_free()

func test_second_sun_and_black_hole() -> void:
	var s := _sky("solaris")
	assert_true((s.sky_mat.get_shader_parameter("sun2") as Vector4).w > 0.0, "Solaris has two suns")
	s.queue_free()
	var hole_planets := Planets.ALL.keys().filter(func(id): return Planets.ALL[id].get("sky", {}).has("black_hole"))
	for id in hole_planets:
		var k := _sky(id)
		assert_true((k.sky_mat.get_shader_parameter("black_hole") as Vector4).w > 0.0, id + " shows its black hole")
		k.queue_free()

func test_bodies_kept_at_low() -> void:
	var sky := _sky("novaterra", "low")
	var dirs: Array = sky.sky_mat.get_shader_parameter("body_dir")
	assert_true((dirs[0] as Vector4).w > 0.0, "discs stay at low quality (cheap, they define the planet)")
	assert_eq(float(sky.sky_mat.get_shader_parameter("galaxy")), 0.0, "galaxy band off at low")
	sky.queue_free()

func test_sun_position_from_data() -> void:
	var sky := _sky("novaterra")
	var s: Dictionary = Planets.ALL["novaterra"]["sky"]
	var to_sun := sky.sun.global_transform.basis.z.normalized()
	assert_true(to_sun.is_equal_approx(SkyWeather.dir_from(float(s["sun_az"]), float(s["sun_elev"]))), "sun placed from sun_az/sun_elev: %s" % to_sun)
	sky.queue_free()
