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

## v4.2 §7: the crowd runs errands (Crowd: activity spots, grid paths); the v4 loop tests are
## adapted to it. Citizens are stepped by hand after their first update (which places them).
func _crowd(w: Node) -> Crowd:
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	w.player.global_position = Vector3(60, 40, 60)   # out of the way, but within the 120 m update range
	c._process(0.0)
	return c

## A citizen walking a route with at least `left` metres to go, or null.
func _walker(c: Crowd, left: float, skip: Array = []) -> Variant:
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if p["state"] == "walk" and float(p["len"]) - float(p["s"]) > left and not skip.has(i):
			return i
	return null

func test_crowd_stays_on_the_market_ground() -> void:
	var w = await _hub()
	var c := _crowd(w)
	for i in 300:
		c._process(0.1)
	var off := []
	for p in c.people:
		var q := Vector2(p["pos"].x, p["pos"].z)
		var seated: bool = p["slot"] >= 0 and c.slots[p["slot"]].has("seat")
		if not Market.NAV_AREA.has_point(q) or (not seated and c.clearance(q) < 0.3):
			off.append(q)
	assert_eq(off.size(), 0, "everyone stays on the deck and plaza, clear of props: %s" % [off.slice(0, 3)])
	w.queue_free()
	await tree.process_frame

func test_crowd_yields_to_player() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var idx = null
	for k in 40:
		idx = _walker(c, 4.0)
		if idx != null:
			break
		c._process(0.25)
	assert_true(idx != null, "a citizen on its way somewhere")
	if idx != null:
		var p: Dictionary = c.people[idx]
		c._process(0.05)
		var ahead: Vector3 = p["pos"] + Vector3(sin(p["yaw"]), 0, cos(p["yaw"])) * 1.0
		w.player.global_position = Vector3(ahead.x, p["pos"].y + 0.9, ahead.z)
		var s0: float = p["s"]
		for i in 10:
			c._process(0.05)
		assert_true(absf(p["s"] - s0) < 0.01, "a citizen waits when the player stands right in front")
	w.queue_free()
	await tree.process_frame

func test_crowd_clears_obstacles_and_walks_smoothly() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var area := Rect2(-30, 10, 60, 90)
	var rects := _ground_rects(w, c, area)
	assert_true(rects.size() > 10, "found the market's ground props (%d)" % rects.size())
	var hits := {}
	var browsed := {}
	var worst_step := 0.0
	var last := []
	var odo0 := []
	for p in c.people:
		last.append(p["pos"])
		odo0.append(p["odo"])
	for step in 400:
		c._process(0.25)
		for i in c.people.size():
			var p: Dictionary = c.people[i]
			var pos: Vector3 = p["pos"]
			worst_step = maxf(worst_step, Vector2(pos.x, pos.z).distance_to(Vector2(last[i].x, last[i].z)))
			if p["state"] == "act" and p["act"] in ["browse", "haggle"]:
				browsed[i] = true
			last[i] = pos
			if p["slot"] >= 0 and c.slots[p["slot"]].has("seat"):
				continue   # on a bench (the crowd's own furniture)
			for r in rects:
				if r.grow(0.3).has_point(Vector2(pos.x, pos.z)):
					hits["%d" % i] = "person %d at (%.1f, %.1f) inside %s" % [i, pos.x, pos.z, r]
					break
	var walked := 0.0
	for i in c.people.size():
		walked += c.people[i]["odo"] - odo0[i]
	assert_true(walked > c.people.size() * 25.0, "the crowd actually walks between errands (%.0f m in total)" % walked)
	assert_eq(hits.size(), 0, "nobody walks through props: %s" % [hits.values().slice(0, 3)])
	assert_true(worst_step <= 0.8, "no jumps (worst step %.2f m in 0.25 s)" % worst_step)
	assert_true(browsed.size() >= 8, "citizens stop to browse and haggle at the stalls (%d)" % browsed.size())
	w.queue_free()
	await tree.process_frame

## Spec v3 §12: citizens only update within 120 m of the player.
func test_crowd_idles_when_player_far() -> void:
	var w = await _hub()
	var c := _crowd(w)
	w.player.global_position = Vector3(700, 40, 700)
	var snap := func() -> Array:
		var out := []
		for p in c.people:
			out.append([p["pos"], p["timer"]])
		return out
	var s0: Array = snap.call()
	for i in 10:
		c._process(0.25)
	var s1: Array = snap.call()
	var moved := 0
	for i in c.people.size():
		if s0[i] != s1[i]:
			moved += 1
	assert_eq(moved, 0, "nobody is updated with the player 700 m away")
	w.player.global_position = Vector3(0, 40, 130)
	for i in 10:
		c._process(0.25)
	var s2: Array = snap.call()
	moved = 0
	for i in c.people.size():
		if s1[i] != s2[i]:
			moved += 1
	assert_eq(moved, c.people.size(), "the whole crowd is busy again near the player (%d updated)" % moved)
	w.queue_free()
	await tree.process_frame

## v3 §9: a walking citizen steps aside around a player standing on its way and then returns
## to its path — never through the player, never into a stall or off the walkable ground.
func test_crowd_steps_aside_for_player() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var rects := _ground_rects(w, c, Rect2(-30, 10, 60, 90))
	var tried := []
	var checked := 0
	for attempt in 60:
		if checked >= 6:
			break
		var idx = _walker(c, 7.0, tried)
		if idx == null:
			c._process(0.25)
			continue
		tried.append(idx)
		var p: Dictionary = c.people[idx]
		c._along(p, float(p["s"]) + 2.5)   # the player stands on its path, 2.5 m ahead
		var spot := Vector2(c._pt.x, c._pt.y)
		var dir := c._dir
		var nrm := Vector2(-dir.y, dir.x)
		var room := false
		for sg in [-1.0, 1.0]:   # open ground beside the path, from 2.5 m before the player to 1 m past
			var ok := true
			for k in 8:
				var q: Vector2 = spot + dir * (-2.5 + k * 0.5)
				ok = ok and c.is_free(q + nrm * sg * 1.1) and c.is_free(q + nrm * sg * 0.55)
			room = room or ok
		c._along(p, float(p["s"]))
		if not room:
			continue   # a narrow passage: it would wait (test_crowd_yields_to_player)
		w.player.global_position = Vector3(spot.x, w.hf.height_at(spot.x, spot.y) + 0.9, spot.y)
		var o0: float = p["odo"]
		var closest := INF
		var worst_step := 0.0
		var hit := ""
		var max_dodge := 0.0
		var last := Vector2(p["pos"].x, p["pos"].z)
		for i in 80:   # 8 s
			c._process(0.1)
			var pos := Vector2(p["pos"].x, p["pos"].z)
			closest = minf(closest, pos.distance_to(spot))
			worst_step = maxf(worst_step, pos.distance_to(last))
			last = pos
			if p["state"] == "walk":
				max_dodge = maxf(max_dodge, (p.get("dodge", Vector2.ZERO) as Vector2).length())
			for r in rects:
				if r.grow(0.1).has_point(pos):
					hit = "at (%.1f, %.1f) inside %s" % [pos.x, pos.y, r]
		var tag := "citizen %d" % idx
		assert_true(p["odo"] - o0 > 4.0, "%s walks on past the player (%.1f m)" % [tag, p["odo"] - o0])
		assert_true(max_dodge > 0.5, "%s steps aside (%.2f m)" % [tag, max_dodge])
		assert_true(closest >= 0.8, "%s never walks through the player (closest %.2f m)" % [tag, closest])
		assert_eq(hit, "", tag + " keeps clear of the stalls")
		assert_true(worst_step <= 0.35, "%s moves smoothly (worst step %.2f m in 0.1 s)" % [tag, worst_step])
		assert_true((p.get("dodge", Vector2.ONE) as Vector2).length() < 0.05 or p["state"] != "walk", "%s is back on its path" % tag)
		checked += 1
		w.player.global_position = Vector3(60, 40, 60)
	assert_true(checked >= 4, "tried %d citizens" % checked)
	w.queue_free()
	await tree.process_frame
