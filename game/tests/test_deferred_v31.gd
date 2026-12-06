extends "res://tests/test_case.gd"
## v3.1 T5: the 13 minors deferred by the v3 final review (spec v3.1 §6).

const Education = preload("res://data/education.gd")
const HazardDefs = preload("res://data/hazards.gd")
const DT := 1.0 / 60.0

func _key(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = pressed
	return ev

func _fake(id: String = "aether") -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

func _world(id: String) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

# 1 ---------------------------------------------------------------------------
func test_weather_resumes_forecast_after_hazard() -> void:
	var w = await _fake("solaris")
	var sky: SkyWeather = w.add_sky()
	sky.begin(false)
	sky.set_weather("dust")
	sky.locked = true
	sky._next = "rain"
	sky.resume_after_hazard()
	assert_false(sky.locked, "unlocked")
	assert_eq(sky.weather, "rain", "the forecast weather follows the hazard, not a forced clear sky")
	assert_true(sky._next != sky.weather, "a new forecast")
	var toasts := []
	var cb := func(t): toasts.append(t)
	Events.toast.connect(cb)
	sky._next = sky.weather
	sky._left = 0.0
	sky._process(0.1)
	Events.toast.disconnect(cb)
	assert_eq(toasts.filter(func(t): return String(t).begins_with("기상 변화")).size(), 0, "no 'weather changed' toast when nothing changes")
	w.queue_free()

# 2 ---------------------------------------------------------------------------
func test_corvus_saves_before_gate_and_v2() -> void:
	GameState.reset()
	GameState.start_story(GameState.role_id)   # v4.6 §F: the sector locks are the story's
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_false(Sectors.is_open("corvus"), "a save from before the Boreas gate keeps Corvus closed")
	assert_false(Travel.can_go("mnemosyne"), "no warp to Corvus yet")
	var v2 := {"version": 2, "credits": 900, "science": 400, "cores": ["aether", "verdant", "solaris", "pyro", "glacies", "architect"],
		"claimed": ["ch2_core1", "ch3_core2", "ch4_core3", "ch5_core4", "ch6_core5", "ch7_architect"], "visited": ["novaterra", "architect"]}
	GameState.from_dict(v2)
	assert_true(GameState.claimed.has("boreas_gate"), "v2 gate chapter migrates")
	assert_true(Sectors.unlocked_by_gates("corvus"), "a v2 save with the gate cleared opens Corvus")
	GameState.mode = "story"   # (a v2 save is free exploration, where every route is open: the story's locks)
	assert_true(Travel.can_go("mnemosyne"), "and can warp there after loading")
	assert_false(Travel.can_go("lumen"), "the Corvus gate still needs Corvus cores")
	GameState.reset()

# 3 ---------------------------------------------------------------------------
func test_no_auto_jump_after_rocket_landing() -> void:
	var w = await _fake("aether")
	GameState.owned["rocket_suit"] = true
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	floor_body.add_child(cs)
	w.add_child(floor_body)
	await tree.physics_frame
	var p: Player = w.player
	p.global_position = Vector3(0, 3.0 + Player.CAPSULE_HALF_HEIGHT, 0)
	p.velocity = Vector3.ZERO
	p._physics_process(DT)
	p.touch_jump_held = true
	var landed := false
	for i in 400:
		p._physics_process(DT)
		if p.is_on_floor():
			landed = true
			break
	assert_true(landed, "came down with jump held")
	for i in 5:
		p._physics_process(DT)
	assert_true(p.velocity.y <= 0.01, "holding jump through the landing does not jump again (vy %.2f)" % p.velocity.y)
	p.touch_jump_held = false
	p._physics_process(DT)
	p.touch_jump_held = true
	p._physics_process(DT)
	assert_true(p.velocity.y > 1.0, "a fresh press jumps")
	p.touch_jump_held = false
	w.queue_free()

# 4 ---------------------------------------------------------------------------
func test_shaders_have_ordered_smoothstep() -> void:
	var re := RegEx.create_from_string("smoothstep\\(\\s*([0-9.]+)\\s*,\\s*([0-9.]+)\\s*,")
	for f in DirAccess.get_files_at("res://shaders"):
		if not f.ends_with(".gdshader"):
			continue
		var src := FileAccess.get_file_as_string("res://shaders/" + f)
		for m in re.search_all(src):
			assert_true(float(m.get_string(1)) < float(m.get_string(2)), "%s: smoothstep(%s, %s) edges in order" % [f, m.get_string(1), m.get_string(2)])

# 5 ---------------------------------------------------------------------------
func test_vendor_bob_frame_rate_independent() -> void:
	var w = await _world("novaterra")
	var m: Market = w.find_child("Market", true, false)
	var node: Node3D = m.vendors[0]["node"]
	var base: float = m.vendors[0]["base_y"]
	for i in 600:
		m._process(1.0 / 144.0)
	assert_true(absf(node.position.y - base) <= 0.05, "the bob stays within its amplitude at 144 fps (%.3f)" % (node.position.y - base))
	w.queue_free()
	await tree.process_frame

# 6 ---------------------------------------------------------------------------
func test_hud_counters_throttled() -> void:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(w)
	hud._process(0.3)
	var before: String = hud.counters.text
	GameState.credits += 7
	hud._process(0.016)
	assert_eq(hud.counters.text, before, "counters wait for the 4 Hz refresh")
	hud._process(0.3)
	assert_true(hud.counters.text != before, "and then update")
	GameState.owned["rocket_suit"] = true
	hud._update_rocket()
	hud.rocket_twr.text = "SENTINEL"
	hud._update_rocket()
	assert_eq(hud.rocket_twr.text, "SENTINEL", "rocket text is rewritten only when it changes")
	hud.queue_free()
	w.queue_free()
	GameState.reset()

# 7 ---------------------------------------------------------------------------
func test_each_hazard_queues_its_own_quiz() -> void:
	GameState.reset()
	var shared := {}
	var pair := []
	for h in HazardDefs.DEFS:
		var n: String = h["note_id"]
		if shared.has(n) and not Education.hooked("hazard:" + h["id"], GameState.edu_level).is_empty() \
				and not Education.hooked("hazard:" + shared[n], GameState.edu_level).is_empty():
			pair = [shared[n], h["id"], n]
			break
		shared[n] = h["id"]
	assert_eq(pair.size(), 3, "two hazards share a science note")
	if pair.size() == 3:
		HazardDirector.first_meet(pair[0], pair[2])
		HazardDirector.first_meet(pair[1], pair[2])
		var want := Education.hooked("hazard:" + pair[1], GameState.edu_level)
		assert_true(GameState.pending_quiz.any(func(q): return want.has(q)) or want.all(func(q): return GameState.quiz_done.has(q)), "the second hazard queues its own quiz")
	GameState.reset()

# 8 ---------------------------------------------------------------------------
func test_lens_quiz_only_at_current_level() -> void:
	GameState.reset()
	for key in Education.HOOKS:
		for lv in Education.LEVELS:
			for qid in Education.hooked(key, lv):
				assert_eq(Education.question(qid)["level"], lv, "%s at %s gives %s" % [key, lv, qid])
	GameState.pending_quiz = ["q_daynight_e1", "q_daynight_m1"]
	GameState.set_edu_level("high")
	assert_eq(GameState.pending_quiz, [], "changing the level drops waiting quizzes of other levels")
	GameState.reset()

# 9 ---------------------------------------------------------------------------
func test_obelisk_retry_new_numerals_and_tab_reopen() -> void:
	GameState.reset()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("shop")
	term.open("puzzle:obelisk_retry_0")
	var first: Array = term._puzzle_qs.map(func(q): return q["answer"])
	term.open("puzzle:obelisk_retry_0")
	var second: Array = term._puzzle_qs.map(func(q): return q["answer"])
	assert_true(first != second, "a retry asks new numerals (%s vs %s)" % [first, second])
	term.close_terminal()
	term.open("")
	assert_eq(term.tab, "shop", "reopening with T/Tab shows the last regular tab, not the puzzle")
	term.queue_free()
	GameState.reset()

# 10 --------------------------------------------------------------------------
func test_corrupt_numbers_in_save() -> void:
	GameState.reset()
	var d := GameState.to_dict()
	d["quiz_correct"] = {"gravity": [1, 2], "tides": "x"}
	d["experiments"] = {"aether": {"t": [3], "g": 8.6}}
	d["pending_quiz"] = ["q_tides_e2", "q_tides_m1"]
	d["quiz_done"] = ["q_tides_e2"]
	d["quiz_tried"] = ["q_tides_m1"]
	GameState.from_dict(d)
	assert_eq(int(GameState.quiz_correct.get("gravity", 0)), 0, "a non-number count becomes 0")
	assert_true(GameState.experiments.has("aether") and is_zero_approx(float(GameState.experiments["aether"]["t"])), "a bad time becomes 0")
	assert_eq(GameState.pending_quiz, [], "waiting quizzes already answered are dropped")
	GameState.reset()

# 11, 12 ----------------------------------------------------------------------
func test_scaled_prop_collider_centred() -> void:
	var w = await _world("abyssia")
	var r: Ruins = w.find_child("Ruins", true, false)
	var fossil: Dictionary = r.sites.filter(func(s): return s["type"] == "rib_fossil")[0]
	var c: Vector2 = fossil["c"]
	var ground: float = w.hf.height_at(c.x, c.y)
	var best = null
	for b in w.find_children("*", "StaticBody3D", true, false):
		if Vector2(b.global_position.x, b.global_position.z).distance_to(c) < 0.5:
			best = b
	assert_true(best != null, "fossil collider")
	if best:
		var shape: BoxShape3D = best.get_child(0).shape
		var bottom: float = best.global_position.y - shape.size.y * 0.5
		assert_true(absf(bottom - (ground - 0.4)) < 0.05, "the box sits on the prop's base (bottom %.2f, base %.2f)" % [bottom, ground - 0.4])
	assert_false(FileAccess.get_file_as_string("res://scripts/world/ruins.gd").contains("claimed.has(\"poi:"), "no dead claimed check")
	w.queue_free()
	await tree.process_frame

# 13 --------------------------------------------------------------------------
func test_drone_rotors_spin() -> void:
	var w = await _world("novaterra")
	var m: Market = w.find_child("Market", true, false)
	var rotors: Array = m.find_children("Rotor_*", "Node3D", true, false)
	assert_true(rotors.size() >= 4, "drones have rotors (%d)" % rotors.size())
	var r0: float = rotors[0].rotation.y
	m._process(0.1)
	assert_true(absf(rotors[0].rotation.y - r0) > 0.5, "rotors spin")
	w.queue_free()
	await tree.process_frame
