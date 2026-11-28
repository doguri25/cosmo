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

## v3 §5 / v3.1 §7.2: Lumen-0's pulsar — a small star with two opposite beams sweeping with anim_time.
func test_lumen_pulsar_reaches_shader() -> void:
	var s: Dictionary = Planets.ALL["lumen"]["sky"]
	assert_true(s.has("pulsar"), "Lumen-0 has a pulsar in its sky data")
	var sky := _sky("lumen")
	var p := sky.sky_mat.get_shader_parameter("pulsar") as Vector4
	var want := SkyWeather.dir_from(float(s["pulsar"]["az"]), float(s["pulsar"]["el"]))
	assert_true(Vector3(p.x, p.y, p.z).is_equal_approx(want), "pulsar direction from az/el")
	assert_near(p.w, float(s["pulsar"]["period"]), 0.001, "beam rotation period (s)")
	assert_true(p.w >= 6.0, "a slow sweep, not a strobe (%.1f s)" % p.w)
	sky.queue_free()
	var lo := _sky("lumen", "low")
	assert_eq((lo.sky_mat.get_shader_parameter("pulsar") as Vector4).w, 0.0, "pulsar beams off at low quality")
	lo.queue_free()
	var other := _sky("novaterra")
	assert_eq((other.sky_mat.get_shader_parameter("pulsar") as Vector4).w, 0.0, "no pulsar where the data has none")
	other.queue_free()

## Architect-0's moon is a lattice satellite (격자 위성): its own body kind with a glowing grid.
func test_architect_lattice_satellite() -> void:
	assert_true(SkyWeather.KIND.has("lattice"), "lattice is a body kind")
	var b: Dictionary = Planets.ALL["architect"]["sky"]["bodies"][0]
	assert_eq(b["kind"], "lattice", "Architect-0's satellite is a lattice")
	var sky := _sky("architect", "low")
	var cols: Array = sky.sky_mat.get_shader_parameter("body_color")
	assert_eq(int(round((cols[0] as Vector4).w)), SkyWeather.KIND.get("lattice", -1), "kind reaches the shader (kept at low, like discs)")
	sky.queue_free()
	var code: String = SkyWeather.SKY_SHADER.code
	assert_true(code.contains("lattice"), "the sky shader draws the lattice kind")

## Glacies-VII: a small, distant sun.
func test_glacies_small_distant_sun() -> void:
	var sky := _sky("glacies")
	var size := float(sky.sky_mat.get_shader_parameter("sun_size"))
	assert_true(size >= 0.45 and size <= 0.65, "Glacies' sun is small (sun_size %.2f)" % size)
	var halo := float(sky.sky_mat.get_shader_parameter("sun_halo"))
	var other := _sky("verdant")
	var normal_halo := float(other.sky_mat.get_shader_parameter("sun_halo"))
	assert_true(halo < normal_halo * 0.7, "a distant sun has a tighter, fainter halo (%.2f vs %.2f)" % [halo, normal_halo])
	assert_near(normal_halo, 0.6, 0.001, "other skies keep the default halo")
	other.queue_free()
	sky.queue_free()
	var flare = load("res://scripts/world/lens_flare.gd")
	assert_true(flare.glow_scale(SkyWeather.sky_fx(Planets.ALL["glacies"])) < 0.7, "the lens flare glow shrinks for a small sun")
	assert_eq(flare.glow_scale(SkyWeather.sky_fx(Planets.ALL["novaterra"])), 1.0, "normal suns keep their flare")
	assert_eq(flare.glow_scale(SkyWeather.sky_fx(Planets.ALL["pyro"])), 1.0, "big suns are not blown up further")
