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
	w.player.global_position = Vector3(60, 40, 60)   # out of the way, but within the 120 m update range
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

## Footprints (XZ rectangles) of ground-level meshes near the market: stalls, signs, NPCs,
## the landing pod and colony props. Flying things, terrain and the crowd itself are left out.
func _ground_rects(w: Node, c: Crowd, area: Rect2) -> Array:
	var out := []
	for mi in w.find_children("*", "MeshInstance3D", true, false):
		if c.is_ancestor_of(mi) or not mi.is_visible_in_tree() or w.player.is_ancestor_of(mi):
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		if box.size.x > 40.0 or box.size.z > 40.0:
			continue
		var mid := box.get_center()
		if box.position.y > w.hf.height_at(mid.x, mid.z) + 2.0:
			continue
		var r := Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
		if r.intersects(area):
			out.append(r)
	return out

func test_crowd_clears_obstacles_and_walks_smoothly() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	w.player.global_position = Vector3(60, 40, 60)   # off the paths, within the update range
	var area := Rect2(-30, 10, 60, 90)
	var rects := _ground_rects(w, c, area)
	assert_true(rects.size() > 10, "found the market's ground props (%d)" % rects.size())
	var hits := {}
	var browsed := {}
	var worst_step := 0.0
	var last := []
	var s0 := []
	for p in c.people:
		last.append(p["pos"])
		s0.append(p["s"])
	for step in 400:
		c._process(0.25)
		for i in c.people.size():
			var pos: Vector3 = c.people[i]["pos"]
			worst_step = maxf(worst_step, Vector2(pos.x, pos.z).distance_to(Vector2(last[i].x, last[i].z)))
			if c.people[i]["pause"] > 0.0:
				browsed[i] = true
			last[i] = pos
			for r in rects:
				if r.grow(0.3).has_point(Vector2(pos.x, pos.z)):
					hits["%d" % i] = "person %d at (%.1f, %.1f) inside %s" % [i, pos.x, pos.z, r]
					break
	var walked := 0.0
	for i in c.people.size():
		walked += c.people[i]["s"] - s0[i]
	assert_true(walked > c.people.size() * 40.0, "the crowd actually walked (%.0f m in total)" % walked)
	assert_eq(hits.size(), 0, "nobody walks through props: %s" % [hits.values().slice(0, 3)])
	assert_true(worst_step <= 0.8, "no jumps at corners (worst step %.2f m in 0.25 s)" % worst_step)
	assert_true(browsed.size() >= 3, "some citizens stop to browse at the stalls (%d)" % browsed.size())
	w.queue_free()
	await tree.process_frame

## Spec v3 §12: citizens only update within 120 m of the player.
func test_crowd_idles_when_player_far() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	w.player.global_position = Vector3(700, 40, 700)
	var s0 := []
	for p in c.people:
		s0.append(p["s"])
	for i in 10:
		c._process(0.25)
	var moved := 0
	for i in c.people.size():
		if absf(c.people[i]["s"] - s0[i]) > 0.001:
			moved += 1
	assert_eq(moved, 0, "nobody is updated with the player 700 m away")
	w.player.global_position = Vector3(0, 40, 130)
	for i in 10:
		c._process(0.25)
	moved = 0
	for i in c.people.size():
		if absf(c.people[i]["s"] - s0[i]) > 0.001:
			moved += 1
	assert_true(moved > c.people.size() / 2, "the crowd walks again near the player (%d moved)" % moved)
	w.queue_free()
	await tree.process_frame

## v3 §9: a citizen steps aside around a player standing on its path and then returns to its
## lane — never through the player, never off the market paths, never into a stall.
func test_crowd_steps_aside_for_player() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	var rects := _ground_rects(w, c, Rect2(-30, 10, 60, 90))
	for idx in [0, 6, 12, 18, 24, 40, 46, 53]:   # each of the five loops, and lanes at the band edge
		var p: Dictionary = c.people[idx]
		p["pause"] = 0.0
		c._process(0.05)
		c._walk(p["loop"], p["len"], p["s"] + 2.5)   # stand on its own line, 2.5 m ahead
		var spot := Vector2(c._pt.x, c._pt.y)
		w.player.global_position = Vector3(spot.x, w.hf.height_at(spot.x, spot.y) + 0.9, spot.y)
		var s0: float = p["s"]
		var closest := INF
		var worst_off := 0.0
		var worst_step := 0.0
		var hit := ""
		var max_dodge := 0.0
		var last := Vector2(p["pos"].x, p["pos"].z)
		for i in 80:   # 8 s
			p["pause"] = 0.0   # no browsing stops during the test
			c._process(0.1)
			var pos := Vector2(p["pos"].x, p["pos"].z)
			closest = minf(closest, pos.distance_to(spot))
			worst_off = maxf(worst_off, Crowd.distance_to_path(pos, c.paths[p["path"]]))
			worst_step = maxf(worst_step, pos.distance_to(last))
			last = pos
			max_dodge = maxf(max_dodge, (p.get("dodge", Vector2.ZERO) as Vector2).length())
			for r in rects:
				if r.grow(0.1).has_point(pos):
					hit = "at (%.1f, %.1f) inside %s" % [pos.x, pos.y, r]
		var tag := "citizen %d (loop %d)" % [idx, p["path"]]
		assert_true(p["s"] - s0 > 4.0, "%s walks on past the player (%.1f m)" % [tag, p["s"] - s0])
		assert_true(max_dodge > 0.5, "%s steps aside (%.2f m)" % [tag, max_dodge])
		assert_true(closest >= 0.8, "%s never walks through the player (closest %.2f m)" % [tag, closest])
		assert_true(worst_off <= Crowd.MAX_OFFSET + 0.3, "%s stays on the market path (%.2f m off)" % [tag, worst_off])
		assert_eq(hit, "", tag + " keeps clear of the stalls")
		assert_true(worst_step <= 0.35, "%s moves smoothly (worst step %.2f m in 0.1 s)" % [tag, worst_step])
		assert_true((p.get("dodge", Vector2.ONE) as Vector2).length() < 0.05, "%s is back on its own line" % tag)
	w.queue_free()
	await tree.process_frame
