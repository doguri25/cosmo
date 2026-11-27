extends "res://tests/test_case.gd"

const Planets = preload("res://data/planets.gd")

func _straight(kind: String) -> River:
	var r := River.new()
	r.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, kind)
	return r

func before_each(_t) -> void:
	GameState.reset()

func test_closest_point_on_straight_river() -> void:
	var r := _straight("tidal")
	var c := r.closest(Vector3(4, 0, 25))
	assert_near(c["dist"], 4.0, 0.001, "distance")
	assert_near(c["point"].z, 25.0, 0.001, "projected z")
	assert_near(c["point"].y, 4.5, 0.001, "interpolated surface")
	assert_near(c["t"], 0.25, 0.001, "parameter")
	r.free()

func test_push_follows_tangent() -> void:
	for kind in ["tidal", "blackwater", "methane", "plasma"]:
		var r := _straight(kind)
		var f := r.flow_force(Vector3(0, 3, 30), 0.0)
		assert_true(f.z > 0.5 and absf(f.x) < 0.01, "%s pushes downstream (+z): %s" % [kind, f])
		r.free()

func test_tidal_reverses_during_surge() -> void:
	var r := _straight("tidal")
	r.surge = 1.0
	assert_true(r.flow_force(Vector3(0, 3, 30), 0.0).z < -0.5, "surge pushes upstream")
	assert_near(r.surface_at(Vector3(0, 0, 50)), 4.0 + River.SURGE_HEIGHT, 0.01, "surge raises water")
	r.free()

func test_flashflood_dry_until_surge() -> void:
	var r := _straight("flashflood")
	assert_false(r.is_inside(Vector3(0, 3.5, 50)), "dry bed: not inside")
	r.surge = 1.0
	assert_true(r.is_inside(Vector3(0, 3.5, 50)), "flood: inside")
	assert_true(r.effects(Vector3(0, 3.5, 50))["suit"] > 0.0, "flood hurts")
	r.free()

func test_resist_item_reduces_damage() -> void:
	var r := _straight("lava")
	var base: float = r.effects(Vector3(0, 3.5, 50))["suit"]
	GameState.owned["heat_coat"] = true
	var resisted: float = r.effects(Vector3(0, 3.5, 50))["suit"]
	assert_near(resisted, base * 0.35, 0.001, "heat coat cuts lava damage to 35%")
	r.free()

func test_current_clamped_inside_world() -> void:
	for id in ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]:
		var hf := HeightField.load_planet(id)
		var r := River.new()
		r.setup(hf.river_line, float(Layout.get_planet(id)["river"]["width"]), Planets.ALL[id]["river"]["kind"])
		r.surge = 1.0 if r.kind == "flashflood" else 0.0
		var src: Array = hf.river_line[0]
		var p := Vector3(src[0], src[2] - 0.5, src[1])
		for i in 3000:
			var f := r.flow_force(p, 0.0) if r.is_inside(p) else Vector3.ZERO
			p += Vector3(f.x, 0, f.z) * 0.05
			p.x = clampf(p.x, -Player.WORLD_LIMIT, Player.WORLD_LIMIT)
			p.z = clampf(p.z, -Player.WORLD_LIMIT, Player.WORLD_LIMIT)
			p.y = r.surface_at(p) - 0.5
		assert_true(absf(p.x) <= 740.0 and absf(p.z) <= 740.0, "%s drift stays in world: %s" % [id, p])
		r.free()

func test_crossings_are_shallow_or_bridged() -> void:
	for id in ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]:
		var hf := HeightField.load_planet(id)
		var kind: String = Planets.ALL[id]["river"]["kind"]
		for c in Layout.get_planet(id)["river"]["crossings"]:
			var plan := RiverSystem.crossing_type(c[2], kind)
			if plan == "stones":
				var r := River.new()
				r.setup(hf.river_line, 18.0, kind)
				var depth: float = r.surface_at(Vector3(c[0], 0, c[1])) - hf.height_at(c[0], c[1])
				assert_true(depth < 1.0, "%s ford shallow at %s (depth %.2f)" % [id, c, depth])
				r.free()
			else:
				assert_eq(plan, "bridge", "%s crossing is bridge" % id)
		if kind in ["lava", "methane", "plasma"]:
			for c in Layout.get_planet(id)["river"]["crossings"]:
				assert_eq(RiverSystem.crossing_type(c[2], kind), "bridge", "%s deadly river only bridges" % id)
