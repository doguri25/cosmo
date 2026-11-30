extends "res://tests/test_case.gd"
## v4.2 §7: market citizens run errands — they walk to a stall, a bench, a chat circle, a sign,
## the landing pad or the cargo piles, stop there facing what they came for, do it for a while
## with small motions, and go somewhere else. Detailed models near the camera, LOD models far.

const JOINTS := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R"]
const ANIMALS := ["raccoon", "fox", "rabbit"]
const NEAR_TRIS := [2500, 5000]   # v4.2 §7c: the MultiMesh model of the middle distance (up close: the skinned film model)
const LOD_TRIS := 1800            # spec: about 1.5k beyond 25 m and at low quality

func _hub(seed_value: int = 1234, q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.run_seed = seed_value
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

func _crowd(w: Node) -> Crowd:
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)   # the tests step it themselves
	w.player.global_position = Vector3(60, 40, 60)   # out of the way, within the update range
	c._process(0.0)
	return c

## Footprints the citizens must keep clear of: the market's ground props and the benches.
func _obstacles(w: Node, c: Crowd) -> Array:
	return Crowd.ground_rects(w, w.hf, Market.NAV_AREA.grow(2.0), c)

func _seated(c: Crowd, p: Dictionary) -> bool:
	return float(p.get("lowv", 0.0)) > 0.0 and int(p["slot"]) >= 0 and c.slots[p["slot"]].has("seat")

func test_citizens_stop_to_do_things() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var busy := []
	busy.resize(c.people.size())
	busy.fill(0)
	var acts := {}
	var steps := 600
	for k in steps:   # 60 s
		c._process(0.1)
		for i in c.people.size():
			var p: Dictionary = c.people[i]
			if p["state"] == "act":
				busy[i] += 1
				acts[p["act"]] = int(acts.get(p["act"], 0)) + 1
	var stoppers := 0
	for i in c.people.size():
		if busy[i] >= steps * 0.3:
			stoppers += 1
	assert_true(stoppers >= c.people.size() * 0.4, "%d of %d citizens spend 30%%+ of a minute doing something" % [stoppers, c.people.size()])
	for a in ["browse", "haggle", "sit", "chat", "watch"]:
		assert_true(acts.has(a), "someone does '%s' (%s)" % [a, acts.keys()])
	assert_true(acts.size() >= 7, "many kinds of errands (%s)" % [acts.keys()])
	await _free(w)

func test_no_fixed_cycles_and_run_seed() -> void:
	var w = await _hub(1234)
	var c := _crowd(w)
	for k in 1200:   # 5 minutes
		c._process(0.25)
	var seqs := []
	var long := 0
	for p in c.people:
		var v: Array = p["visits"]
		seqs.append(v.duplicate())
		for j in range(1, v.size()):
			assert_true(v[j] != v[j - 1], "a citizen goes somewhere else after a stop (%s)" % [v])
		if v.size() < 6:
			continue
		long += 1
		for period in range(1, 5):   # the same spots in the same order over and over = a loop
			var same := true
			for j in range(v.size() - period):
				if v[j] != v[j + period]:
					same = false
					break
			assert_false(same, "no citizen walks a fixed cycle of %d spots (%s)" % [period, v])
	assert_true(long >= c.people.size() / 3, "%d citizens did 6+ errands in 5 minutes" % long)
	var distinct := {}
	for s in seqs:
		distinct[str(s.slice(0, 4))] = true
	assert_true(distinct.size() >= c.people.size() * 0.8, "citizens keep different schedules (%d distinct)" % distinct.size())
	await _free(w)
	# the same run seed repeats the day, another seed changes it
	var runs := []
	for sd in [77, 77, 78]:
		var w2 = await _hub(sd)
		var c2 := _crowd(w2)
		for k in 240:
			c2._process(0.25)
		var v := []
		for p in c2.people:
			v.append([p["visits"].duplicate(), Vector2(p["pos"].x, p["pos"].z).snapped(Vector2(0.01, 0.01))])
		runs.append(str(v))
		await _free(w2)
	assert_eq(runs[0], runs[1], "the same run seed gives the same errands")
	assert_true(runs[0] != runs[2], "another run seed gives other errands")

func test_stopped_citizens_face_their_target() -> void:
	var w = await _hub()
	var c := _crowd(w)
	for k in 300:
		c._process(0.1)
	var checked := 0
	var chats := {}
	for p in c.people:
		if p["state"] != "act":
			continue
		var xf: Transform3D = p["xf"]
		var front := xf.basis * Vector3(0, 0, 1)
		var f2 := Vector2(front.x, front.z).normalized()
		var here := Vector2(p["pos"].x, p["pos"].z)
		var to: Vector2 = (p["face"] as Vector2) - here
		assert_true(f2.dot(to.normalized()) > 0.8, "a citizen doing '%s' faces it (front %s, target %s)" % [p["act"], f2, to.normalized()])
		checked += 1
		if p["act"] == "chat":
			var sp: int = c.slots[p["slot"]]["spot"]
			if not chats.has(sp):
				chats[sp] = []
			chats[sp].append([here, f2])
	assert_true(checked >= 15, "checked %d busy citizens" % checked)
	var pairs := 0
	for sp in chats:
		var g: Array = chats[sp]
		if g.size() < 2:
			continue
		for a in g:
			for b in g:
				if a != b:
					assert_true((a[1] as Vector2).dot(((b[0] as Vector2) - a[0]).normalized()) > 0.3, "people in a chat circle face each other")
		pairs += 1
	assert_true(pairs >= 1, "at least one conversation going (%d)" % pairs)
	await _free(w)

func test_paths_never_enter_obstacles() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var rects := _obstacles(w, c)
	assert_true(rects.size() > 40, "the market's ground props (%d)" % rects.size())
	var hits := {}
	var outside := 0
	var worst := 0.0
	var last := []
	var sat := 0
	var carried := 0
	for p in c.people:
		last.append(Vector2(p["pos"].x, p["pos"].z))
	for k in 600:   # 2 minutes
		c._process(0.2)
		for i in c.people.size():
			var p: Dictionary = c.people[i]
			var pos := Vector2(p["pos"].x, p["pos"].z)
			worst = maxf(worst, pos.distance_to(last[i]))
			last[i] = pos
			if not Market.NAV_AREA.grow(0.5).has_point(pos):
				outside += 1
			if _seated(c, p):
				if float(p["lowv"]) > 0.95:
					sat += 1
				continue   # on a bench, not in the walkway
			if p["carry"] and p["state"] == "walk":
				carried += 1
			for r in rects + c._bench_rects:
				if (r as Rect2).grow(0.3).has_point(pos):
					hits[i] = "person %d (%s) at %s inside %s" % [i, p["state"], pos, r]
					break
	assert_eq(hits.size(), 0, "nobody walks into a stall, sign, crate, bench or the pod: %s" % [hits.values().slice(0, 3)])
	assert_eq(outside, 0, "everyone stays on the market deck and plaza")
	assert_true(worst <= 0.7, "smooth walking, no jumps (worst %.2f m in 0.2 s)" % worst)
	assert_true(sat > 0, "people sit on the benches")
	assert_true(carried > 0, "people carry crates between the pad and the stalls")
	# every route keeps clear too (sampled at 0.25 m)
	for p in c.people:
		var rt: PackedVector2Array = p["route"]
		for j in range(1, rt.size()):
			var n := int(rt[j - 1].distance_to(rt[j]) / 0.25) + 1
			for s in n + 1:
				var q := rt[j - 1].lerp(rt[j], float(s) / n)
				for r in rects + c._bench_rects:
					assert_false((r as Rect2).grow(0.3).has_point(q), "route point %s inside %s" % [q, r])
	await _free(w)

func test_update_cost_stays_in_budget() -> void:
	var w = await _hub()
	var c := _crowd(w)
	w.player.global_position = Vector3(0, w.hf.height_at(0, 60) + 0.9, 60)   # in the middle of it
	# the v4 loop crowd of the same size is the budget (spec: about the same cost as before). Both
	# are timed in alternating rounds so a busy machine slows both alike; medians of the rounds.
	var loops := Crowd.new()
	w.add_child(loops)
	loops.set_process(false)
	loops.setup(Market.paths(), c.people.size(), w.hf, w.player, [], 77)
	for k in 120:
		c._process(1.0 / 60.0)
		loops._process(1.0 / 60.0)
	var ta := []
	var tb := []
	for rnd in 8:
		var t0 := Time.get_ticks_usec()
		for k in 40:
			c._process(1.0 / 60.0)
		ta.append(float(Time.get_ticks_usec() - t0) / 40.0 / 1000.0)
		t0 = Time.get_ticks_usec()
		for k in 40:
			loops._process(1.0 / 60.0)
		tb.append(float(Time.get_ticks_usec() - t0) / 40.0 / 1000.0)
	ta.sort()
	tb.sort()
	var errands: float = (ta[3] + ta[4]) * 0.5
	var v4: float = (tb[3] + tb[4]) * 0.5
	print("    crowd update: errands %.3f ms, v4 loops %.3f ms per frame (%d people, medians of 8 rounds)" % [errands, v4, c.people.size()])
	assert_true(errands <= maxf(v4 * 1.5, v4 + 0.6), "errands cost about what the loops did (%.2f vs %.2f ms)" % [errands, v4])
	var t1 := Time.get_ticks_usec()
	# far from the market nothing is updated
	w.player.global_position = Vector3(700, 40, 700)
	t1 = Time.get_ticks_usec()
	for k in 100:
		c._process(1.0 / 60.0)
	var idle := float(Time.get_ticks_usec() - t1) / 100.0 / 1000.0
	assert_true(idle < 0.05, "no work beyond 120 m (%.3f ms)" % idle)
	await _free(w)

func test_lod_follows_the_camera() -> void:
	var w = await _hub()
	var c := _crowd(w)
	for k in 10:
		c._process(0.1)
	var cam: Camera3D = w.get_viewport().get_camera_3d()
	assert_true(cam != null, "the player's camera")
	var cp := cam.global_position
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		var d := cp.distance_to(p["pos"])
		if d < Crowd.LOD_NEAR - Crowd.LOD_HYST:
			assert_eq(p["lod"], 0, "citizen %d at %.0f m uses the detailed model" % [i, d])
		elif d > Crowd.LOD_NEAR + Crowd.LOD_HYST:
			assert_eq(p["lod"], 1, "citizen %d at %.0f m uses the LOD model" % [i, d])
	# every person is drawn exactly once
	for t in c._sets:
		var n := 0
		for p in c.people:
			if p["type"] == t:
				n += 1
		var near: Dictionary = c._sets[t][0]
		var far: Dictionary = c._sets[t][1]
		# v4.2 §7c: the nearest people are drawn as skinned bodies instead of near-set slots
		assert_eq(near["Body"].visible_instance_count + far["Body"].visible_instance_count + c.skinned_count(t), n, "%s: each citizen in one set" % t)
	# walk the camera into the crowd: people near it switch to the detailed model
	w.player.global_position = Vector3(c.people[5]["pos"].x + 2.0, w.hf.height_at(0, 60) + 0.9, c.people[5]["pos"].z)
	c._process(0.05)
	assert_eq(c.people[5]["lod"], 0, "the citizen next to the player is detailed")
	await _free(w)
	var lo = await _hub(1234, "low")
	var c2 := _crowd(lo)
	c2._process(0.1)
	for t in c2._sets:
		assert_true(c2._sets[t][0] == null, "%s: low quality builds only the LOD set" % t)
	for p in c2.people:
		assert_eq(p["lod"], 1, "low quality draws the LOD model")
	await _free(lo)

# ------------------------------------------------------------------ models
func _parts(root: Node) -> Dictionary:
	var out := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		out[String(mi.name)] = {"mi": mi, "xf": xf}
	return out

func _tris(root: Node) -> int:
	var n := 0
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var a: Array = mi.mesh.surface_get_arrays(s)
			n += (a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX] != null else a[Mesh.ARRAY_VERTEX].size()) / 3
	return n

func test_models_have_parts_and_stay_in_budget() -> void:
	for t in Crowd.TYPES:
		assert_true(ResourceLoader.exists(Crowd.MODEL_LOD % t), "%s has a LOD model" % t)
		if not ResourceLoader.exists(Crowd.MODEL_LOD % t):
			continue
		var near: Node3D = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		var far: Node3D = (load(Crowd.MODEL_LOD % t) as PackedScene).instantiate()
		var pn := _parts(near)
		var pf := _parts(far)
		for j in JOINTS + (["Tail"] if ANIMALS.has(t) else []):
			assert_true(pn.has(j) and pf.has(j), "%s: %s in both models" % [t, j])
			if pn.has(j) and pf.has(j):
				var o0: Vector3 = (pn[j]["xf"] as Transform3D).origin
				var o1: Vector3 = (pf[j]["xf"] as Transform3D).origin
				assert_true(o0.distance_to(o1) < 0.002, "%s: %s pivots match (%s vs %s)" % [t, j, o0, o1])
		var tn := _tris(near)
		var tf := _tris(far)
		print("    %s: %d triangles near, %d LOD" % [t, tn, tf])
		assert_true(tn >= NEAR_TRIS[0] and tn <= NEAR_TRIS[1], "%s: %d triangles in the middle distance (%s)" % [t, tn, NEAR_TRIS])
		assert_true(tf <= LOD_TRIS and tf >= 700, "%s: %d triangles in the LOD model" % [t, tf])
		# fingers: the hand (forearm part, below the wrist) has separate digits -> many vertices
		near.free()
		far.free()

## The crowd shader reads the vertex colour (baked shading x class colour) and its alpha class.
func test_models_bake_shading_into_vertex_colours() -> void:
	for t in ["colonist", "fox"]:
		var root: Node3D = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		var dark := 0
		var total := 0
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var cols = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_COLOR]
				assert_true(cols != null and (cols as PackedColorArray).size() > 0, "%s %s: vertex colours" % [t, mi.name])
				if cols == null:
					continue
				for col in cols:
					total += 1
					if col.r < 0.75:
						dark += 1
		assert_true(dark > total * 0.05 and dark < total * 0.8, "%s: folds and creases are shaded (%d of %d)" % [t, dark, total])
		var merged := Crowd.merge_surfaces((root.find_child("Body*", true, false) as MeshInstance3D).mesh, Color(0.8, 0.6, 0.5))
		var mc: PackedColorArray = merged.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var classes := {}
		for col in mc:
			classes[snappedf(col.a, 0.1)] = true
		assert_true(classes.size() >= 3, "%s: the merged body keeps its material classes (%s)" % [t, classes.keys()])
		root.free()
