extends "res://tests/test_case.gd"
## v3.1 T2: a random time of day each run (spec v3.1 §3).

const Planets = preload("res://data/planets.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")

func _world(id: String, seed_value: int, visited: bool = true) -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	GameState.reset()
	GameState.run_seed = seed_value
	GameState.run_times = {}
	if visited:
		GameState.visited[id] = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

func _rng(s: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = s
	return r

func test_slots_and_sun_path() -> void:
	assert_eq(TimeOfDay.SLOTS, ["dawn", "morning", "noon", "afternoon", "dusk", "night"], "six slots")
	var p: Dictionary = Planets.ALL["aether"]
	var az0 := float(p["sky"]["sun_az"])
	var noon := TimeOfDay.sun_dir(p, "noon")
	assert_near(noon.x, az0, 0.01, "noon sun at the data azimuth")
	for s in ["dawn", "morning", "afternoon", "dusk"]:
		assert_true(TimeOfDay.sun_dir(p, s).y < noon.y, "%s sun lower than noon" % s)
	assert_true(TimeOfDay.sun_dir(p, "dawn").y < 10.0 and TimeOfDay.sun_dir(p, "dusk").y < 10.0, "dawn and dusk near the horizon")
	assert_true(wrapf(TimeOfDay.sun_dir(p, "morning").x - az0, -180, 180) < 0.0 and wrapf(TimeOfDay.sun_dir(p, "afternoon").x - az0, -180, 180) > 0.0, "the sun moves from east of noon to west of it")
	assert_near(TimeOfDay.sunrise_az(p), fposmod(az0 - 75.0, 360.0), 0.01, "sunrise azimuth")
	assert_true(TimeOfDay.is_night("night") and not TimeOfDay.is_night("noon"), "night flag")

func test_fixed_time_planets() -> void:
	for pid in ["terminus", "abyssia"]:
		var p: Dictionary = Planets.ALL[pid]
		for s in 20:
			assert_eq(TimeOfDay.pick(p, _rng(s), false), "fixed", "%s keeps its time" % pid)
		var d := TimeOfDay.sun_dir(p, "fixed")
		assert_near(d.x, float(p["sky"]["sun_az"]), 0.01, "%s sun where the data puts it" % pid)
		assert_near(d.y, float(p["sky"]["sun_elev"]), 0.01, "%s sun elevation from data" % pid)

func test_first_landing_daytime() -> void:
	var p: Dictionary = Planets.ALL["aether"]
	var seen := {}
	for s in 60:
		assert_true(TimeOfDay.pick(p, _rng(s), true) in ["morning", "noon", "afternoon"], "first look is in daylight")
		seen[TimeOfDay.pick(p, _rng(s), false)] = true
	assert_eq(seen.size(), 6, "later landings can be any time (%s)" % [seen.keys()])

func test_time_stable_in_run() -> void:
	var w1 = await _world("aether", 501)
	var t1: String = w1.sky.time_slot
	await _free(w1)
	var w2 = await _world("aether", 501)
	GameState.run_times = {}   # _world clears it; same seed must give the same pick
	assert_eq(w2.sky.time_slot, t1, "same run seed, same time of day")
	await _free(w2)
	var slots := {}
	for sd in [1, 2, 3, 4, 5, 6, 7, 8]:
		var w = await _world("aether", sd)
		slots[w.sky.time_slot] = true
		await _free(w)
	assert_true(slots.size() >= 3, "different runs bring different times (%s)" % [slots.keys()])

func test_time_kept_after_cave_in_same_run() -> void:
	var w1 = await _world("aether", 9, false)   # first landing: daylight
	var t1: String = w1.sky.time_slot
	await _free(w1)
	GameState.visited["aether"] = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")   # back from the cave: no longer the first landing
	assert_eq(w.sky.time_slot, t1, "the time stays the same for the rest of the run")
	await _free(w)

func test_night_lighting() -> void:
	var w = await _world("aether", 12)
	w.sky.set_time("noon")
	w.sky._apply(1.0)
	w.sky._push_sky()
	var day_sun: float = w.sky.sun.light_energy
	var day_stars: float = w.sky._stars
	assert_eq(w.sky.sky_mat.get_shader_parameter("sun_disc"), 1.0, "sun disc at noon")
	w.sky.set_time("night")
	w.sky._apply(1.0)
	w.sky._push_sky()
	assert_true(w.sky.sun.light_energy < 0.45 and w.sky.sun.light_energy < day_sun, "moonlight is dimmer than day (%.2f)" % w.sky.sun.light_energy)
	assert_true(w.sky.env.ambient_light_energy >= TimeOfDay.NIGHT_AMBIENT_MIN - 0.001, "the ground stays visible at night")
	assert_eq(w.sky.sky_mat.get_shader_parameter("sun_disc"), 0.0, "no sun disc at night")
	assert_true(w.sky._stars > day_stars, "more stars at night")
	await _free(w)

func test_grade_temperature() -> void:
	var wx: Dictionary = Planets.ALL["aether"]["weather"]["clear"]
	assert_near(float(TimeOfDay.grade(wx, "night")["temp"]), float(wx["temp"]) - 6.0, 0.01, "night is colder")
	assert_near(float(TimeOfDay.grade(wx, "dawn")["temp"]), float(wx["temp"]) - 8.0, 0.01, "just before sunrise is coldest")
	assert_near(float(TimeOfDay.grade(wx, "noon")["temp"]), float(wx["temp"]) + 2.0, 0.01, "noon is warmer")
	assert_near(float(TimeOfDay.grade(wx, "fixed")["temp"]), float(wx["temp"]), 0.01, "fixed time leaves it")
	assert_true(Color(TimeOfDay.grade(wx, "night")["sky_top"]).get_luminance() < Color(wx["sky_top"]).get_luminance(), "night sky is darker")

func test_weather_labels_time_neutral() -> void:
	for pid in Planets.ALL:
		var p: Dictionary = Planets.ALL[pid]
		if TimeOfDay.allowed(p) == ["fixed"]:
			continue
		for k in p["weather"]:
			var label: String = p["weather"][k]["label"]
			for word in ["황혼", "노을", "야경", "밤", "낮", "새벽", "월광"]:
				assert_false(label.contains(word), "%s %s weather '%s' names a time of day" % [pid, k, label])

func test_hud_shows_time() -> void:
	var w = await _world("aether", 13)
	w.sky.set_time("dusk")
	assert_true(w.biome_label().contains("노을"), "location line names the time: %s" % w.biome_label())
	await _free(w)

func test_night_note_and_quiz() -> void:
	assert_false(ScienceNotes.get_note("day_night").is_empty(), "a day-and-night science note")
	for lv in Education.LEVELS:
		assert_true(ScienceNotes.text("day_night", lv).length() > 20, "note text at " + lv)
		assert_false(Education.hooked("time:night", lv).is_empty(), "a night quiz at " + lv)

func test_url_time_param() -> void:
	var Boot = load("res://scripts/boot.gd")
	GameState.forced_time = ""
	Boot.apply_args({"time": "night"})
	assert_eq(GameState.forced_time, "night", "?time=night forces the slot")
	Boot.apply_args({"time": "teatime"})
	assert_eq(GameState.forced_time, "night", "unknown slots are ignored")
	var w = await _world("aether", 14)
	assert_eq(w.sky.time_slot, "night", "the world uses the forced slot")
	await _free(w)
	GameState.forced_time = ""

## The web smoke shot of a night landing was nearly black: the ground and the horizon line must
## stay readable without the flashlight (spec v3.1 §1).
func test_night_readable() -> void:
	for pid in ["aether", "verdant", "glacies", "lumen"]:
		var wx: Dictionary = Planets.ALL[pid]["weather"]["clear"]
		var g := TimeOfDay.grade(wx, "night")
		assert_true(float(g["ambient"]) >= 0.35, "%s night ambient %.2f" % [pid, float(g["ambient"])])
		assert_true(float(g["sun"]) >= 0.3, "%s moonlight %.2f" % [pid, float(g["sun"])])
		assert_true(Color(g["sky_bot"]).get_luminance() >= 0.09, "%s horizon is lighter than the ground (%.3f)" % [pid, Color(g["sky_bot"]).get_luminance()])

func test_long_location_line_wraps() -> void:
	var fw = load("res://tests/fake_world.gd").new()
	tree.root.add_child(fw)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(fw)
	hud.biome_label.text = "착륙지 · 노을 · 호박빛 맑음 · 예보 · 조석안개비 (1분 46초 후)"
	await tree.process_frame
	await tree.process_frame
	assert_true(hud.biome_label.autowrap_mode != TextServer.AUTOWRAP_OFF, "the location line wraps")
	assert_true(hud._left.size.x <= hud.LEFT_W, "the left panel keeps its width (%.0f)" % hud._left.size.x)
	hud.queue_free()
	fw.queue_free()
