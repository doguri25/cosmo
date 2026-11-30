extends "res://tests/test_case.gd"
## v4.1 integration: the river surface now fills its baked valley to the bank line, wider than the
## 18 m channel. Where that visible liquid lies over the ground, it acts like the liquid: wading
## slows, lava burns, acid corrodes — scaled by depth, with almost no current.

const DT := 1.0 / 60.0

func _straight(kind: String) -> River:
	var r := River.new()
	var line := []
	for i in 11:
		line.append([-100.0 + i * 20.0, 0.0, 2.0])   # x, z, surface 2 m
	r.setup(line, 18.0, kind)
	return r

func test_edge_is_the_visible_liquid_past_the_channel() -> void:
	var r := _straight("lava")
	assert_true(r.in_edge(Vector3(0, 0.5, 14), 0.5), "14 m out, ground 1.5 m under the surface: in the edge")
	assert_false(r.in_edge(Vector3(0, 2.6, 14), 2.6), "ground above the surface: dry bank")
	assert_false(r.in_edge(Vector3(0, 0.5, 9 + River.EDGE_REACH + 2), 0.5), "beyond the reach of the surface")
	assert_false(r.in_edge(Vector3(0, 0.5, 4), 0.5), "in the channel it is the river itself, not the edge")
	r.free()

func test_edge_effects_scale_with_depth() -> void:
	var r := _straight("lava")
	var full: Dictionary = r.effects(Vector3(0, 0, 0))
	var deep: Dictionary = r.edge_effects(Vector3(0, 0, 14), 1.6)
	var shallow: Dictionary = r.edge_effects(Vector3(0, 1.8, 14), 0.2)
	assert_true(shallow["suit"] > 0.0, "even a thin edge of lava burns")
	assert_true(shallow["suit"] < deep["suit"] and deep["suit"] <= full["suit"], "more in deeper lava (%.1f < %.1f ≤ %.1f)" % [shallow["suit"], deep["suit"], full["suit"]])
	assert_true((deep["push"] as Vector3).length() < (full["push"] as Vector3).length() * 0.3, "the current is weak outside the channel")
	r.free()

func test_lava_edge_burns_in_the_world() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro")
	var r: River = w.get_meta("river")
	var spot := Vector3.INF
	for i in range(4, r.pts.size() - 4, 3):
		var a := r.pts[i]
		var tan := (r.pts[i + 1] - r.pts[i - 1])
		var side := Vector2(-tan.z, tan.x).normalized()
		for s in [-1.0, 1.0]:
			for d in range(int(r.width * 0.5) + 3, int(r.width * 0.5) + 20, 2):
				var p: Vector2 = Vector2(a.x, a.z) + side * float(s) * d
				var g: float = w.hf.height_at(p.x, p.y)
				var q := Vector3(p.x, g, p.y)
				if not r.is_inside(q) and r.surface_at(q) - g > 0.6 and w.hf.biome_at(p.x, p.y) != HeightField.BIOME_LANDING:
					spot = q
					break
			if spot != Vector3.INF:
				break
		if spot != Vector3.INF:
			break
	assert_true(spot != Vector3.INF, "pyro's lava river has a visible edge over low ground")
	if spot != Vector3.INF:
		w.player.global_position = spot + Vector3(0, Player.CAPSULE_HALF_HEIGHT + 0.05, 0)
		var suit0 := GameState.suit
		for i in 30:
			await tree.physics_frame
		assert_true(GameState.suit < suit0 - 1.0, "standing in the lava's edge burns the suit (%.1f → %.1f)" % [suit0, GameState.suit])
		var feet: Vector3 = w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
		assert_false(w.in_shallow_river(feet), "lava is never 'shallow water' underfoot")
	w.queue_free()
	await tree.process_frame
	GameState.reset()

func test_water_edge_is_shallow_wading() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	var r: River = w.get_meta("river")
	var found := false
	for i in range(4, r.pts.size() - 4, 3):
		var a := r.pts[i]
		var tan := (r.pts[i + 1] - r.pts[i - 1])
		var side := Vector2(-tan.z, tan.x).normalized()
		for d in range(int(r.width * 0.5) + 3, int(r.width * 0.5) + 20, 2):
			var p: Vector2 = Vector2(a.x, a.z) + side * d
			var g: float = w.hf.height_at(p.x, p.y)
			var q := Vector3(p.x, g, p.y)
			var dep := r.surface_at(q) - g
			if not r.is_inside(q) and dep > 0.3 and dep < PlayerPhysics.SWIM_DEPTH and g > w.hf.water_level:
				assert_true(r.in_edge(q, g, w.hf.water_level), "visible water over the ground is the river's edge")
				assert_true(w.in_shallow_river(q), "a shallow edge is shallow water underfoot (wading, splashes)")
				found = true
				break
		if found:
			break
	assert_true(found, "aether's tidal river has a shallow visible edge")
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# props (trees, rocks, ferns) never stand in a river's channel or its visible edge
func test_props_keep_out_of_the_river_and_its_edge() -> void:
	var Planets = load("res://data/planets.gd")
	for pid in ["aether", "verdant", "thalassia", "nyx", "architect", "pyro"]:
		var hf := HeightField.load_planet(pid)
		var lay := Layout.get_region(pid, "main")
		var rivers := []
		if hf.river_line.size() >= 2:
			var r := River.new()
			r.setup(hf.river_line, float(lay["river"]["width"]), "tidal")
			rivers.append(r)
		if hf.creek_line.size() >= 2 and lay.has("creek"):
			var c := River.new()
			c.setup(hf.creek_line, float(lay["creek"]["width"]), "tidal")
			rivers.append(c)
		var ps := PropsScatter.new()
		ps.build(pid, hf, lay, 1.0)
		var wet := 0
		for col in ps.colliders:
			var g := hf.height_at(col["x"], col["z"])
			var p := Vector3(col["x"], g, col["z"])
			for r in rivers:
				if r.is_inside(p) or r.in_edge(p, g):
					wet += 1
		assert_eq(wet, 0, "%s: no tree or rock in the river or its edge" % pid)
		for r in rivers:
			r.free()
		ps.free()

# the lava cracks in Pyro's lava-tube caves use the v4.1 lava look, like the flows and rivers
func test_cave_heat_cracks_use_the_lava_look() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup("pyro")
	var hd := HazardDirector.new()
	hd.world = w
	hd.configure(load("res://data/hazards.gd").for_cave("pyro"), [{"type": "cave_heat", "c": [0.0, 0.0], "r": 5.0}])
	w.add_child(hd)
	hd._build_zone_visuals()
	var lava := 0
	for mi in hd.find_children("*", "MeshInstance3D", true, false):
		var m = (mi as MeshInstance3D).mesh.surface_get_material(0) if (mi as MeshInstance3D).mesh else null
		if m is ShaderMaterial and String((m as ShaderMaterial).shader.resource_path).ends_with("lava.gdshader"):
			lava += 1
	assert_true(lava >= 1, "the heat crack glows with the lava shader")
	w.queue_free()
	await tree.process_frame
