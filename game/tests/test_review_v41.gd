extends "res://tests/test_case.gd"
## Regression tests for the v4.1 final review findings (river edges, crossings, lava ribbon UV,
## river query cost, ash science).

const DT := 1.0 / 60.0

func _world(pid: String, rid: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(pid, rid)
	await tree.physics_frame
	return w

func _drop(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# A-C1: at a river mouth the sea's rules win — the explorer swims there, not "wades" on the bottom
func test_sea_wins_at_river_mouths() -> void:
	var w = await _world("aether", "tidal")
	var r: River = w.get_meta("river")
	var p := Vector2(-330.5, -101.4)
	var g: float = w.hf.height_at(p.x, p.y)
	assert_true(g < w.hf.water_level - 2.0, "the spot is under the sea (ground %.1f, sea %.1f)" % [g, w.hf.water_level])
	var feet := Vector3(p.x, w.hf.water_level - 1.0, p.y)
	assert_false(r.in_edge(feet, g, w.hf.water_level), "the sea is not a river edge")
	var lq: Dictionary = w.liquid_at(feet)
	assert_eq(lq.get("kind", ""), w.planet["liquid"]["kind"], "the sea's liquid holds the explorer up")
	assert_false(w.in_shallow_river(feet), "and it is not 'shallow water'")
	await _drop(w)

# A-I2: in a deep water-like edge the explorer floats and swims instead of drowning on the bottom
func test_deep_water_edge_is_swimmable() -> void:
	var w = await _world("aether")
	var r: River = w.get_meta("river")
	var p := Vector2(442.6, -372.7)
	var g: float = w.hf.height_at(p.x, p.y)
	var feet := Vector3(p.x, g, p.y)
	assert_true(r.in_edge(feet, g, w.hf.water_level), "a deep part of the drawn edge (%.1f m)" % (r.surface_at(feet) - g))
	var lq: Dictionary = w.liquid_at(feet)
	assert_true(lq.get("kind", "") != "" and float(lq.get("depth", 0.0)) > 3.0, "the edge water holds the explorer up: %s" % [lq])
	w.player.global_position = feet + Vector3(0, Player.CAPSULE_HALF_HEIGHT + 0.05, 0)
	w.player.velocity = Vector3.ZERO
	for i in 240:   # from the bottom the suit floats the explorer up
		await tree.physics_frame
	assert_true(w.player.swimming, "swimming in the deep edge")
	var o2: float = GameState.oxygen
	for i in 120:
		await tree.physics_frame
	assert_true(GameState.oxygen > o2 - 0.5, "floating at the surface: no drowning (o2 %.1f → %.1f)" % [o2, GameState.oxygen])
	await _drop(w)

# A-C2: every bridge and arch leads from dry ground to dry ground — walking it never steps into a
# deadly or drowning edge
func test_crossings_land_on_dry_ground() -> void:
	for key in ["pyro:main", "pyro:caldera", "glacies:main", "lumen:main", "mnemosyne:main", "mnemosyne:mesa"]:
		var pr: PackedStringArray = key.split(":")
		var w = await _world(pr[0], pr[1])
		var rs = w.get_node_or_null("RiverSystem")
		if rs == null:
			await _drop(w)
			continue
		var r: River = rs.river
		var space: PhysicsDirectSpaceState3D = w.get_world_3d().direct_space_state
		var checked := 0
		for c in rs.crossings:
			if not c["kind"] in ["bridge", "arch"]:
				continue
			var centre: Vector3 = c["centre"]
			var nrm: Vector3 = c["nrm"]
			for side in [-1.0, 1.0]:
				var wet := []
				for d in range(0, int(r.width * 0.5 + River.EDGE_REACH) + 1):
					var q: Vector3 = centre + nrm * side * float(d)
					var g: float = w.hf.height_at(q.x, q.z)
					var surf := r.surface_at(Vector3(q.x, g, q.z))
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(q.x, surf + 40.0, q.z), Vector3(q.x, g - 1.0, q.z)))
					var walk_y: float = maxf(float(hit["position"].y) if not hit.is_empty() else g, g)
					if g >= surf:
						break   # reached dry ground
					if walk_y < surf - 0.05:
						wet.append(d)
				assert_true(wet.is_empty(), "%s %s at %s side %d: the way off the crossing stays out of the liquid (wet at %s m)" % [key, c["kind"], Vector2(centre.x, centre.z), side, wet])
				checked += 1
		assert_true(checked > 0, "%s has a bridge or arch to check" % key)
		await _drop(w)

# A-I1: the lava river's crust is laid out in metres across the whole ribbon, centre included
func test_lava_river_uses_the_ribbon_attributes() -> void:
	var m: ShaderMaterial = LavaLook.river_material(false)
	assert_eq(m.get_shader_parameter("ribbon_attrs"), true, "the ribbon's UV2 metres and depth colour are always used")
	var code := m.shader.code
	assert_false(code.contains("abs(UV2.x) > 0.0001"), "no per-vertex guess that fails on the centreline (lat 0)")

# A-I3: one position, one centreline search, however many river questions are asked
func test_river_answers_one_position_with_one_search() -> void:
	var r := River.new()
	var line := []
	for i in 200:
		line.append([-600.0 + i * 6.0, sin(i * 0.1) * 30.0, 2.0])
	r.setup(line, 18.0, "tidal")
	var p := Vector3(10, 0.5, 20)
	r.searches = 0
	r.is_inside(p)
	r.in_edge(p, 0.5)
	r.surface_at(p)
	r.effects(p)
	r.edge_effects(p, 1.0)
	assert_eq(r.searches, 1, "the same feet position is searched once")
	r.is_inside(p + Vector3(3, 0, 0))
	assert_eq(r.searches, 2, "a new position searches again")
	r.free()

# A-M5 (re-graded Important: wrong science in an education game): high ground is safe from the lava,
# not from the ash — ash falls everywhere; only a shelter (cave, pod) keeps it off the suit
func test_high_ground_does_not_stop_ash() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup("pyro")
	await tree.physics_frame
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	await tree.process_frame
	var er: Eruption = hd.disaster("volcanic_bombs")
	hd.event("volcanic_bombs").force_active()
	var hf: HeightField = w.hf
	var high := Vector2.INF
	for r in range(40, 600, 20):
		for k in 16:
			var q := Vector2(cos(TAU * k / 16.0), sin(TAU * k / 16.0)) * r
			if hf.height_at(q.x, q.y) - hf.water_level > Eruption.HIGH_M + 4.0:
				high = q
				break
		if high != Vector2.INF:
			break
	w.place_player(high.x, high.y)
	er.tick(0.6, w.player, false)
	var feet: Vector3 = w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	assert_true(float(er.exposure(feet, false).get("suit", 0.0)) > 0.0, "ash still wears the suit on high ground")
	assert_eq(float(er.exposure(feet, true).get("suit", 0.0)), 0.0, "a shelter keeps the ash off")
	for line in er.status_lines():
		assert_false(String(line).contains("화산재") and String(line).contains("고지대"), "the HUD never says high ground protects from ash: " + String(line))
	w.queue_free()
	await tree.process_frame
	GameState.reset()
