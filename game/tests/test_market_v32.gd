extends "res://tests/test_case.gd"
## v3.2 §5: drones fly freely, citizens face where they walk, animal-folk citizens.

const ANIMALS := ["raccoon", "fox", "rabbit"]

func _hub(seed_value: int = 1234) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.run_seed = seed_value
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

## Model-space centre of the feet (vertices of the leg parts below 9 cm): toes point forward.
func _toes(t: String) -> Vector3:
	var root: Node3D = (load(Crowd.MODEL % t) as PackedScene).instantiate()
	var sum := Vector3.ZERO
	var n := 0
	for mi in root.find_children("Shin_*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var node: Node = mi
		while node != root and node is Node3D:
			xf = (node as Node3D).transform * xf
			node = node.get_parent()
		for s in mi.mesh.get_surface_count():
			for v in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
				var p: Vector3 = xf * v
				if p.y < 0.09:
					sum += p
					n += 1
	root.free()
	return sum / maxf(n, 1)

func test_models_face_plus_z() -> void:
	for t in Crowd.TYPES:
		assert_true(_toes(t).z > 0.015, "%s: the toes point to +Z, the way the model faces (%s)" % [t, _toes(t)])

func test_citizens_face_where_they_walk() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	w.player.global_position = Vector3(60, 40, 60)   # out of the way
	for i in 30:
		c._process(1.0 / 30.0)
	var checked := 0
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if float(p["pause"]) > 0.0 or not c._mm.has(p["type"]):
			continue
		var xf: Transform3D = p["xf"]   # the root transform drawn this frame
		var front := xf.basis * Vector3(0, 0, 1)   # models face +Z (test_models_face_plus_z)
		var dir: Vector2 = p["dir"]
		var f2 := Vector2(front.x, front.z).normalized()
		assert_true(f2.dot(dir) > 0.7, "citizen %d (%s) faces its walking direction (front %s, walking %s)" % [i, p["type"], f2, dir])
		checked += 1
	assert_true(checked >= 12, "checked %d walking citizens (v4.2: most are busy at a spot)" % checked)
	await _free(w)

func test_vendors_face_the_street() -> void:
	var w = await _hub()
	var m: Market = w.find_child("Market", true, false)
	var checked := 0
	for v in m.vendors:
		var body: Node3D = v["node"]
		if body == null:
			continue
		var front := body.global_transform.basis * Vector3(0, 0, 1)
		var to_street := -signf(body.global_position.x)
		assert_true(front.x * to_street > 0.0, "vendor %s faces the street (front %s)" % [v["data"][0], front])
		checked += 1
	assert_true(checked >= 12, "checked %d vendors" % checked)
	var kinds: Array = m.vendors.map(func(v): return v["data"][2])
	for t in ANIMALS:
		assert_true(kinds.has(t), "a %s-folk vendor" % t)
	await _free(w)

func test_animal_folk_walk_the_market() -> void:
	for t in ANIMALS:
		assert_true(Crowd.TYPES.has(t), "%s-folk are a citizen type" % t)
		assert_true(ResourceLoader.exists(Crowd.MODEL % t), "%s model exists" % t)
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	var kinds := {}
	for p in c.people:
		kinds[p["type"]] = int(kinds.get(p["type"], 0)) + 1
	var animals := 0
	for t in ANIMALS:
		assert_true(kinds.get(t, 0) >= 2, "a few %s-folk in the crowd (%s)" % [t, kinds])
		animals += int(kinds.get(t, 0))
	assert_true(animals >= 12 and animals <= 26, "about 30%% of 60 are animal-folk (%d)" % animals)
	for t in ANIMALS:
		assert_true(c._mm[t].has("Tail"), "%s-folk have a tail part" % t)
	# tails swing while walking
	w.player.global_position = Vector3(60, 40, 60)
	var idx := -1
	for i in c.people.size():
		if c.people[i]["type"] == "fox" and float(c.people[i]["pause"]) <= 0.0:
			idx = i
			break
	assert_true(idx >= 0, "a walking fox-folk")
	if idx >= 0:
		var swing := []
		for k in 8:
			c._process(0.11)
			swing.append(float(c.people[idx]["tail"]))
		var lo: float = swing.min()
		var hi: float = swing.max()
		assert_true(hi - lo > 0.15, "the tail swings side to side (%.2f rad)" % (hi - lo))
	await _free(w)

func test_fur_colours_are_animal_colours() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	for p in c.people:
		if ANIMALS.has(p["type"]):
			assert_true(Crowd.FUR[p["type"]].has("#" + (p["color"] as Color).to_html(false)), "%s fur from its palette" % p["type"])
	await _free(w)

# ------------------------------------------------------------------ flyers
func _track(m: Market, sec: float, dt: float = 0.1) -> Array:
	var tracks := []
	for f in m.flyers:
		tracks.append([])
	for k in int(sec / dt):
		m._process(dt)
		for i in m.flyers.size():
			tracks[i].append((m.flyers[i]["node"] as Node3D).position)
	return tracks

func test_drones_wander_instead_of_circling() -> void:
	var w = await _hub()
	var m: Market = w.find_child("Market", true, false)
	var drones: Array = m.flyers.filter(func(f): return f["kind"] == "drone")
	assert_true(drones.size() >= 6, "cargo drones over the market (%d)" % drones.size())
	var tracks := _track(m, 60.0)
	var box: AABB = Market.DRONE_BOX.grow(1.5)
	var hovered := false
	for i in m.flyers.size():
		if m.flyers[i]["kind"] != "drone":
			continue
		var tr: Array = tracks[i]
		var centre := Vector3.ZERO
		for p in tr:
			centre += p
			assert_true(box.has_point(p), "drone %d stays over the market (%s)" % [i, p])
		centre /= tr.size()
		var d := []
		for p in tr:
			d.append(Vector2(p.x - centre.x, p.z - centre.z).length())
		var mean: float = d.reduce(func(a, b): return a + b, 0.0) / d.size()
		var var_d: float = d.reduce(func(a, b): return a + (b - mean) * (b - mean), 0.0) / d.size()
		assert_true(sqrt(var_d) > 2.5, "drone %d does not fly a circle (radius spread %.1f m)" % [i, sqrt(var_d)])
		for k in range(1, tr.size()):
			if (tr[k] - tr[k - 1]).length() < 0.02:
				hovered = true
	assert_true(hovered, "drones sometimes stop and hover")
	# faces where it flies
	var f0: Dictionary = drones[0]
	var v: Vector3 = f0["vel"]
	if Vector2(v.x, v.z).length() > 1.0:
		var yaw := atan2(v.x, v.z)
		assert_true(absf(angle_difference((f0["node"] as Node3D).rotation.y, yaw)) < 0.6, "drone heads where it flies")
	await _free(w)

func test_flights_repeat_within_a_run() -> void:
	var a = await _hub(42)
	var ta := _track(a.find_child("Market", true, false), 10.0)
	await _free(a)
	var b = await _hub(42)
	var tb := _track(b.find_child("Market", true, false), 10.0)
	await _free(b)
	assert_eq(ta[0][-1], tb[0][-1], "the same run seed flies the same routes")
	var c = await _hub(43)
	var tc := _track(c.find_child("Market", true, false), 10.0)
	await _free(c)
	assert_true(ta[0][-1] != tc[0][-1], "another run flies other routes")

func test_shuttles_cross_the_sky_on_straight_lines() -> void:
	var w = await _hub()
	var m: Market = w.find_child("Market", true, false)
	var sh: Array = m.flyers.filter(func(f): return f["kind"] == "shuttle")
	assert_true(sh.size() >= 2, "shuttles overhead")
	var tracks := _track(m, 90.0, 0.25)
	for i in m.flyers.size():
		if m.flyers[i]["kind"] != "shuttle":
			continue
		var tr: Array = tracks[i]
		var straight := 0
		for k in range(2, tr.size()):
			var a: Vector3 = tr[k - 1] - tr[k - 2]
			var b: Vector3 = tr[k] - tr[k - 1]
			if a.length() > 0.5 and b.length() > 0.5 and a.normalized().dot(b.normalized()) > 0.999:
				straight += 1
		assert_true(straight > tr.size() / 3, "shuttle %d flies straight legs (%d of %d steps)" % [i, straight, tr.size()])
		var heads := {}
		for k in range(1, tr.size()):
			var s: Vector3 = tr[k] - tr[k - 1]
			if s.length() > 0.5 and s.length() < 40.0:
				heads[int(round(rad_to_deg(atan2(s.x, s.z)) / 10.0))] = true
		assert_true(heads.size() >= 2, "shuttle %d takes new routes (%d headings)" % [i, heads.size()])
	await _free(w)
