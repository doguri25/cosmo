extends "res://tests/test_case.gd"
## v3 W2: gravity effects (spec v3 §6).

const Planets = preload("res://data/planets.gd")

func test_jump_height_inverse_to_g() -> void:
	assert_true(is_equal_approx(Player.gravity_for(1.0), 22.0), "1 G = 22 game units")
	assert_true(is_equal_approx(Player.jump_height(0.5) / Player.jump_height(1.0), 2.0), "half the gravity, twice the jump")
	var p := Player.new()
	p.configure(Planets.ALL["glacies"])
	assert_true(is_equal_approx(p.gravity, 22.0 * float(Planets.ALL["glacies"]["gravity_g"])), "gravity derived from gravity_g")
	assert_true(is_equal_approx(p.jump_vel, Player.JUMP_VEL), "same leg push on every planet")
	p.free()

func test_stride_scales_with_sqrt_g() -> void:
	assert_true(is_equal_approx(Player.stride_scale(0.25), 0.5), "stride frequency ~ sqrt(g)")
	assert_true(is_equal_approx(Player.stride_scale(4.0), 2.0), "heavy worlds: quick short steps")

func test_rain_falls_with_planet_gravity() -> void:
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL["glacies"], "high")
	sky.set_weather("rain", true)
	var g := float(Planets.ALL["glacies"]["gravity_g"])
	assert_true(is_equal_approx(sky.particles.gravity.y, -24.0 * g), "rain accelerates with the planet's gravity")
	sky.queue_free()

func test_weight_readout() -> void:
	assert_eq(GravityLab.weight_kg(1.6), 112, "70 kg person weighs like 112 kg at 1.6 G")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro")
	assert_true(w.telemetry_text().contains("%d kg" % GravityLab.weight_kg(1.22)), "telemetry shows the weight: " + w.telemetry_text())
	w.queue_free()
	await tree.process_frame

func test_drop_experiment_time() -> void:
	assert_true(absf(GravityLab.fall_time(10.0, 1.0) - sqrt(20.0 / 9.81)) < 0.001, "t = sqrt(2h/g)")
	assert_true(absf(GravityLab.measured_g(10.0, GravityLab.fall_time(10.0, 0.62)) - 0.62 * 9.81) < 0.01, "g = 2h/t^2")

func test_experiment_saved() -> void:
	GameState.reset()
	GameState.current_planet = "aether"
	var lab := GravityLab.new()
	tree.root.add_child(lab)
	lab.setup(Planets.ALL["aether"], Vector3.ZERO)
	lab.start()
	assert_true(lab.running, "experiment runs")
	for i in 40:
		lab._process(0.1)
	assert_false(lab.running, "ball landed")
	var e: Dictionary = GameState.experiments.get("aether", {})
	assert_true(absf(float(e.get("g", 0.0)) - 0.88 * 9.81) < 0.05, "measured g saved: %s" % e)
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_true(GameState.experiments.has("aether"), "experiment survives save/load")
	lab.queue_free()

func test_strike_drop_height() -> void:
	assert_true(is_equal_approx(HazardDirector.drop_height(22.0, 2.0), 44.0), "falls 0.5 g t^2 during the warning")
	assert_true(HazardDirector.drop_height(7.7, 2.0) < HazardDirector.drop_height(35.2, 2.0), "slower fall on light worlds")
