extends "res://tests/test_case.gd"
## v3 W4: random weather with a forecast (spec v3 §8).

const Planets = preload("res://data/planets.gd")

func _sky(id: String = "aether") -> SkyWeather:
	var sky := SkyWeather.new()
	tree.root.add_child(sky)
	sky.setup(Planets.ALL[id], "high")
	return sky

func test_weights_distribution() -> void:
	var sky := _sky()
	var r := RandomNumberGenerator.new()
	r.seed = 42
	var n := {}
	for i in 4000:
		var k: String = sky.pick_next(r, "")
		n[k] = n.get(k, 0) + 1
	assert_eq(n.size(), 4, "all four weathers appear")
	var clear := float(n.get("clear", 0)) / 4000.0
	assert_true(absf(clear - 0.4) < 0.04, "clear ~40%% (got %.2f)" % clear)
	sky.queue_free()

func test_no_repeat() -> void:
	var sky := _sky()
	var r := RandomNumberGenerator.new()
	r.seed = 7
	var prev := "clear"
	for i in 500:
		var k: String = sky.pick_next(r, prev)
		assert_true(k != prev, "no weather twice in a row")
		prev = k
	sky.queue_free()

func test_duration_range() -> void:
	var sky := _sky()
	var r := RandomNumberGenerator.new()
	r.seed = 3
	for i in 300:
		var d: float = sky.roll_duration(r)
		assert_true(d >= SkyWeather.MIN_SEC and d <= SkyWeather.MAX_SEC, "duration %.1f in range" % d)
	sky.queue_free()

func test_first_landing_clear() -> void:
	var sky := _sky()
	sky.begin(true)
	assert_eq(sky.weather, "clear", "first landing starts clear")
	var seen_other := false
	for s in 20:
		sky.rng.seed = s
		sky.begin(false)
		if sky.weather != "clear":
			seen_other = true
	assert_true(seen_other, "later landings start with random weather")
	assert_true(sky.forecast()["key"] != sky.weather, "forecast names the next, different weather")
	sky.queue_free()

func test_weather_respects_lock() -> void:
	var sky := _sky()
	sky.begin(true)
	var next: String = sky.forecast()["key"]
	sky.locked = true
	sky._left = 0.5
	sky._process(1.0)
	assert_eq(sky.weather, "clear", "a hazard holding the weather keeps it")
	sky.locked = false
	sky._process(1.0)
	assert_eq(sky.weather, next, "after the hazard the forecast weather arrives")
	sky.queue_free()

func test_forecast_shown() -> void:
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	assert_true(w.biome_label().contains("예보"), "HUD line carries the forecast: " + w.biome_label())
	w.queue_free()
	await tree.process_frame
