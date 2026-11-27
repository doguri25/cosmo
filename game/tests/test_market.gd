extends "res://tests/test_case.gd"
## v3 W8: a crowded market street in Nova Terra (spec v3 §9).

func _hub(q: String = "high") -> Node:
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func test_market_stalls_and_vendors() -> void:
	var w = await _hub()
	var m: Market = w.find_child("Market", true, false)
	assert_true(m != null, "market district built")
	if m:
		assert_true(m.stalls.size() >= 12, "12+ stalls (%d)" % m.stalls.size())
		assert_true(m.vendors.size() >= 12, "12+ vendors (%d)" % m.vendors.size())
		var talk: Array = w.interactables.filter(func(it): return String(it["prompt"]).contains("상인") or String(it["prompt"]).contains("노점"))
		assert_true(talk.size() >= 12, "vendors can be talked to")
	w.queue_free()
	await tree.process_frame

func test_crowd_count_by_quality() -> void:
	var w = await _hub("high")
	var c: Crowd = w.find_child("Crowd", true, false)
	assert_true(c != null and c.count() == Market.CROWD_HIGH, "60 people at high quality")
	w.queue_free()
	await tree.process_frame
	var lo = await _hub("low")
	var c2: Crowd = lo.find_child("Crowd", true, false)
	assert_true(c2 != null and c2.count() == Market.CROWD_LOW, "half the crowd at low quality")
	lo.queue_free()
	await tree.process_frame

func test_crowd_stays_on_paths() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	w.player.global_position = Vector3(300, 40, 300)   # out of the way
	for i in 300:
		c._process(0.1)
	var worst := 0.0
	for p in c.people:
		worst = maxf(worst, Crowd.distance_to_path(Vector2(p["pos"].x, p["pos"].z), c.paths[p["path"]]))
	assert_true(worst <= Crowd.MAX_OFFSET + 0.3, "everyone stays on the market paths (worst %.2f m)" % worst)
	w.queue_free()
	await tree.process_frame

func test_crowd_yields_to_player() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	var p: Dictionary = c.people[0]
	p["pause"] = 0.0
	c._process(0.05)
	var ahead: Vector3 = p["pos"] + Vector3(sin(p["yaw"]), 0, cos(p["yaw"])) * 1.0
	w.player.global_position = Vector3(ahead.x, p["pos"].y + 0.9, ahead.z)
	var s0: float = p["s"]
	for i in 10:
		c._process(0.05)
	assert_true(absf(p["s"] - s0) < 0.01, "a citizen waits when the player stands in front")
	w.queue_free()
	await tree.process_frame

func test_vendor_talk() -> void:
	var w = await _hub()
	var m: Market = w.find_child("Market", true, false)
	var said := []
	var cb := func(t): said.append(t)
	Events.lens_say.connect(cb)
	m.talk(1)
	Events.lens_say.disconnect(cb)
	assert_true(said.size() == 1 and said[0].length() > 10, "vendor shares a line: %s" % [said])
	w.queue_free()
	await tree.process_frame
