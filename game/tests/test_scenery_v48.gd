extends "res://tests/test_case.gd"
## v4.8 §G2, §G3, §G6: ground cover on phones too, the land beyond the map, shadows under things —
## what each quality builds, its limits, and where nothing may stand.

const Planets = preload("res://data/planets.gd")

func _world(id: String, q: String = "high", region: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	GameState.reset()

static func _tris(m: Mesh) -> int:
	var n := 0
	for s in m.get_surface_count():
		var arr: Array = m.surface_get_arrays(s)
		n += (arr[Mesh.ARRAY_INDEX].size() if arr[Mesh.ARRAY_INDEX] != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	return n

# ------------------------------------------------------------------ G2 ground cover
func test_cover_on_phones_is_one_light_draw() -> void:
	for id in Planets.ORDER:
		assert_true(GroundCover.STYLES_LOW.has(id), id + ": a phone style")
	for id in ["verdant", "pyro", "glacies"]:
		var w = await _world(id, "low")
		var gc = w.ground_cover
		assert_true(gc != null and gc.kinds.size() == 1, id + ": one kind, one draw call")
		if gc == null or gc.kinds.is_empty():
			await _free(w)
			continue
		var p := Vector2(60, -70)
		gc.fill_all(Vector3(p.x, 0, p.y))
		assert_true(gc.instance_count() > 25, "%s: some cover (%d)" % [id, gc.instance_count()])
		var mm: MultiMesh = gc.kinds[0]["mm"]
		assert_true(mm.instance_count * _tris(mm.mesh) < 26000, "%s: light (%d triangles at most)" % [id, mm.instance_count * _tris(mm.mesh)])
		for q in gc.live_positions():
			if Vector2(q.x, q.z).distance_to(p) > GroundCover.RADIUS_LOW + GroundCover.CELL * 2.2:
				failures.append("cover beyond the phones' radius")
				break
		await _free(w)

func test_cover_is_denser_reaches_further_and_clumps() -> void:
	assert_true(GroundCover.RADIUS >= 55.0, "55 m on a computer")
	var w = await _world("verdant", "high")
	var gc = w.ground_cover
	var at := Vector3(90, 0, -60)
	gc.fill_all(at)
	var counts := {}   # plants per 3 m square: clumps leave some squares bare and fill others
	for p in gc.live_positions():
		var k := Vector2i(floori(p.x / 3.0), floori(p.z / 3.0))
		counts[k] = counts.get(k, 0) + 1
	var full := 0
	for k in counts:
		if counts[k] >= 9:
			full += 1
	assert_true(full > 40, "clumps: many crowded squares (%d)" % full)
	assert_true(gc.instance_count() > 4500, "denser than v4.7.1 (%d)" % gc.instance_count())
	assert_true(gc.kinds.size() <= 3, "at most three draws")
	for k in gc.kinds:
		assert_eq((k["mat"] as ShaderMaterial).get_shader_parameter("patch_a"), GroundLook.patches_for(w.planet)[0], "the plants know the ground's patches")
	await _free(w)

func test_cover_share_thins_every_cell_and_survives_walking() -> void:
	var w = await _world("verdant", "high")
	var gc = w.ground_cover
	gc.fill_all(Vector3(90, 0, -60))
	var meshes := []
	for k in gc.kinds:
		meshes.append([k["mm"].mesh, k["node"].material_override, k["mm"].instance_count])
		assert_true(k["mm"].visible_instance_count in [-1, k["mm"].instance_count], "all drawn by default")
	assert_eq(gc.share(), 1.0, "the default share")
	gc.set_share(0.5)
	for i in gc.kinds.size():
		var k: Dictionary = gc.kinds[i]
		var mm: MultiMesh = k["mm"]
		assert_near(float(mm.visible_instance_count) / mm.instance_count, 0.5, 0.5 / k["per"] + 0.01, "half of %s" % k["spec"][0])
		assert_true(is_same(mm.mesh, meshes[i][0]) and is_same(k["node"].material_override, meshes[i][1]) and mm.instance_count == meshes[i][2], "nothing rebuilt")
	_even(gc)
	gc.fill_all(Vector3(-140, 0, 40))   # the cells are refilled: the share holds, and stays even
	assert_near(float(gc.kinds[0]["mm"].visible_instance_count) / gc.kinds[0]["mm"].instance_count, 0.5, 0.02, "still half after a walk")
	_even(gc)
	gc.set_share(0.0)
	assert_eq(gc.kinds[0]["mm"].visible_instance_count, 0, "none")
	gc.set_share(1.0)
	assert_true(gc.kinds[0]["mm"].visible_instance_count in [-1, gc.kinds[0]["mm"].instance_count], "all again")
	await _free(w)

## Every cell keeps the same number of its instances in the drawn part (a headless MultiMesh keeps no
## transforms to look at: the index each cell's instances are written to says it).
func _even(gc: Node) -> void:
	for k in gc.kinds:
		var mm: MultiMesh = k["mm"]
		var per_slot := {}
		var taken := {}
		for slot in gc.slot_count():
			var n := 0
			for i in k["per"]:
				var at: int = gc.instance_index(i, slot, k["per"])
				taken[at] = true
				if at < mm.visible_instance_count:
					n += 1
			per_slot[n] = true
		assert_eq(taken.size(), mm.instance_count, "every instance has its own place")
		assert_eq(per_slot.size(), 1, "every cell thinned alike: %s" % str(per_slot.keys()))

func test_cover_keeps_clear_on_phones_too() -> void:
	for spot in [["verdant", Vector2(-52, 196)], ["novaterra", Vector2(0, 100)], ["glacies", Vector2(-190, -280)]]:
		var w = await _world(spot[0], "low")
		var gc = w.ground_cover
		gc.fill_all(Vector3(spot[1].x, 0, spot[1].y))
		for p in gc.live_positions():
			if w.hf.height_at(p.x, p.z) < w.hf.water_level + 0.3 or w.props._wet(p.x, p.z, w.hf.height_at(p.x, p.z)):
				failures.append("%s: cover on water at %s" % [spot[0], p])
				break
			if w.layout.has("city") and Vector2(p.x, p.z).distance_to(Layout.v2(w.layout["city"]["c"])) < float(w.layout["city"]["r"]):
				failures.append("%s: cover in the city" % spot[0])
				break
		await _free(w)

# ------------------------------------------------------------------ G3 horizon
func test_horizon_ring_on_every_planet() -> void:
	var shapes := {}
	for id in Planets.ORDER:
		assert_true(Horizon.STYLE.has(id), id + ": a style")
		for q in ["high", "low"]:
			var m := Horizon.ring(id, Planets.get_planet(id), q)
			assert_eq(m.get_surface_count(), 1, id + ": one surface, one draw")
			assert_true(_tris(m) <= (10000 if q == "high" else 4000), "%s %s: %d triangles" % [id, q, _tris(m)])
			var arr: Array = m.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var inside := 0
			var peak := 0.0
			var sides := [0.0, 0.0, 0.0, 0.0]
			for p in v:
				if maxf(absf(p.x), absf(p.z)) <= HeightField.HALF:
					inside += 1
				peak = maxf(peak, p.y)
				var s := (0 if p.x > 0 else 1) if absf(p.x) > absf(p.z) else (2 if p.z > 0 else 3)
				sides[s] = maxf(sides[s], p.y)
			assert_eq(inside, 0, "%s %s: nothing inside the playable map" % [id, q])
			assert_true(peak > 140.0 and peak < 330.0, "%s %s: its highest point %.0f m" % [id, q, peak])
			for h in sides:
				assert_true(h > 115.0, "%s %s: it stands over the map's rim on every side (%.0f m)" % [id, q, h])
			var w: int = Horizon.SIZE[q].x + 1
			assert_near(v[0].distance_to(v[w - 1]), 0.0, 0.01, id + ": the ring closes")
			assert_true(is_same(m, Horizon.ring(id, Planets.get_planet(id), q)), "kept for the next landing")
			if q == "high":
				shapes[hash(v)] = true
	assert_eq(shapes.size(), Planets.ORDER.size(), "no two planets have the same horizon")

func test_horizon_in_the_world() -> void:
	for q in ["high", "low"]:
		var w = await _world("pyro", q)
		var h = w.get_node_or_null("Horizon")
		assert_true(h is Horizon and h == w.horizon, q + ": found from the world by name")
		assert_eq(h.find_children("*", "CollisionObject3D", true, false).size(), 0, "nothing to bump into")
		assert_eq(h.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "no shadow pass")
		assert_eq(float(h.mat.get_shader_parameter("far_plane")), w.sky.draw_distance, q + ": drawn in before this quality's far plane")
		var clear: float = h.mat.get_shader_parameter("clear_air")
		assert_true(clear > 0.4, "seen on a clear day (%.2f)" % clear)
		w.sky.set_time("noon")
		h.sync()
		var noon: Color = h.mat.get_shader_parameter("sun_light")
		w.sky.set_weather("dust", true)
		h.sync()
		assert_true(float(h.mat.get_shader_parameter("clear_air")) < 0.2, "gone in a dust storm")
		w.sky.set_weather("clear", true)
		w.sky.set_time("night")
		h.sync()
		var night: Color = h.mat.get_shader_parameter("sun_light")
		assert_true(night.get_luminance() < noon.get_luminance() * 0.5, "dark at night")
		await _free(w)

# ------------------------------------------------------------------ G6 contact shadows
func test_contact_shadows_one_draw_under_things() -> void:
	for q in ["high", "low"]:
		var w = await _world("verdant", q)
		var cs = w.get_node_or_null("ContactShadows")
		assert_true(cs is ContactShadows and cs == w.contact_shadows, q + ": found from the world by name")
		assert_eq(cs.get_child_count(), 0, "one draw call")
		assert_true(cs.multimesh.instance_count <= 100 and cs.multimesh.instance_count * _tris(cs.multimesh.mesh) < 8000, "%s: %d instances" % [q, cs.multimesh.instance_count])
		assert_eq(cs.multimesh.visible_instance_count, cs.shown(), "only what is near is drawn")
		var pod: Vector3 = w.pod_position()
		assert_true(_has(cs, pod, 0.1), q + ": one under the pod")
		var here: Vector3 = w.player.global_position
		var near := 0
		var missing := 0
		for f in w.props.feet:
			if Vector2(f[0] - here.x, f[1] - here.z).length() < 45.0 and w.hf.height_at(f[0], f[1]) > w.hf.water_level + 0.2:
				near += 1
				if not _has(cs, Vector3(f[0], 0, f[1]), 0.1):
					missing += 1
		assert_eq(w.props.feet.size(), w.props.instance_count, "every prop has a foot")
		assert_true(missing == 0, "%s: under every prop near (%d, %d missing)" % [q, near, missing])
		assert_eq(cs.material_override.shader.resource_path, "res://shaders/contact_shadow.gdshader", "one shared shader")
		assert_eq(float(cs.mat.get_shader_parameter("cell")), 6.0 if q == "low" else 3.0, q + ": lies on this quality's terrain mesh")
		await _free(w)

func _has(cs: Node, p: Vector3, eps: float) -> bool:
	for i in cs.shown():
		if Vector2(cs.spots[i].x - p.x, cs.spots[i].y - p.z).length() < eps:
			return true
	return false

func test_contact_shadows_follow_animals_and_the_explorer() -> void:
	var w = await _world("verdant", "low")
	var cs = w.contact_shadows
	var c = null
	for cc in w.creatures:
		if not cc is Colossus and not cc.is_swimmer() and cc.species.get("move", "") == "ground":
			c = cc
			break
	assert_true(c != null, "a walker on Verdant")
	c.global_position = Vector3(w.player.global_position.x + 6.0, 0, w.player.global_position.z)
	c.global_position.y = w.hf.height_at(c.global_position.x, c.global_position.z)
	cs._process(0.016)
	assert_true(_has(cs, c.global_position, 0.05), "under the animal")
	assert_true(cs.shown_alive() >= 1, "counted as alive")
	c.global_position.y += 40.0
	cs._process(0.016)
	assert_false(_has(cs, c.global_position, 0.05), "none under one high in the air")
	c.global_position = Vector3(500, 0, 500)
	w.player.global_position += Vector3(80, 0, -60)
	cs._process(0.016)
	for i in cs.shown():
		var o: Vector3 = cs.spots[i]
		assert_true(Vector2(o.x - w.player.global_position.x, o.y - w.player.global_position.z).length() < 130.0, "round the explorer after a walk")
	await _free(w)

func test_contact_shadows_not_on_water_and_lit_by_the_sky() -> void:
	var w = await _world("thalassia", "low")
	var cs = w.contact_shadows
	for s in cs.still:
		if w.hf.height_at(s[0], s[1]) < w.hf.water_level:
			failures.append("a shadow on the sea")
			break
	w.sky.set_weather("clear", true)
	w.sky.set_time("noon")
	cs.sync_light()
	var clear: float = cs.mat.get_shader_parameter("streak_strength")
	w.sky.set_weather("spore", true)
	cs.sync_light()
	assert_true(float(cs.mat.get_shader_parameter("streak_strength")) < clear * 0.5, "no cast shadow under a storm")
	assert_true(float(cs.mat.get_shader_parameter("core_strength")) > 0.3, "the foot stays dark")
	await _free(w)

# ------------------------------------------------------------------ materials
func test_no_material_per_instance() -> void:
	for q in ["high", "low"]:
		var w = await _world("aether", q)
		var mats := {}
		for n in [w.horizon, w.contact_shadows]:
			mats[n.material_override] = true
		for k in w.ground_cover.kinds:
			mats[k["node"].material_override] = true
		assert_true(mats.size() <= 5, "%s: %d materials for all the new draws" % [q, mats.size()])
		await _free(w)
