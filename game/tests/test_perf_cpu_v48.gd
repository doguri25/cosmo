extends "res://tests/test_case.gd"
## v4.8 P5 (docs/perf/v4.8.md): what the game's scripts do every frame, less of it. Measured with
## tools/perf_probe.sh scripts: a river's centreline was searched several times a frame however far it was,
## the reticle asked every animal of the planet for its aim point, the city posed the people behind the
## camera as often as those in front, animals far away moved every frame, the radar was drawn every frame.

const PW := preload("res://scripts/world/planet_world.gd")
const Planets := preload("res://data/planets.gd")
const Regions := preload("res://data/regions.gd")

func before_each(_t) -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")

func after_each(_t) -> void:
	GameState.reset()
	GameState.quality = "high"

func _world(id: String, quality: String) -> Node:
	GameState.reset()
	GameState.quality = quality
	GameState.run_seed = 1234
	var w = PW.new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	for i in 2:
		await tree.process_frame

# ------------------------------------------------------------------ rivers
func _river() -> River:
	var r := River.new()
	var line := []
	for i in 200:
		line.append([-600.0 + i * 6.0, sin(i * 0.1) * 30.0, 2.0])
	r.setup(line, 18.0, "tidal")
	return r

## Nobody searches the centreline of a river that is nowhere near.
func test_a_far_river_is_not_searched() -> void:
	var r := _river()
	r.searches = 0
	for k in 20:
		var p := Vector3(-500.0 + k * 50.0, 0.5, 200.0)
		assert_false(r.is_inside(p), "200 m off the river is not in it")
		assert_false(r.in_edge(p, 0.5), "200 m off the river is not at its edge")
	assert_eq(r.searches, 0, "searches for places far from the river")
	r.free()

## The quick no is never wrong: everywhere round the river the answers are the centreline's.
func test_near_a_river_the_answers_are_the_centrelines() -> void:
	var r := _river()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var inside := 0
	var edge := 0
	for k in 1500:
		var p := Vector3(rng.randf_range(-700, 700), rng.randf_range(-1.0, 4.0), rng.randf_range(-120, 120))
		var g := p.y - 0.1
		var c: Dictionary = r._closest(p)
		var d: float = c["dist"]
		var want_in: bool = d < r.width * 0.5 and p.y < float(c["point"].y) + 0.2
		var want_edge: bool = d >= r.width * 0.5 and d <= r.width * 0.5 + River.EDGE_REACH and g < float(c["point"].y) - 0.05 and p.y < float(c["point"].y) + 0.2
		assert_eq(r.is_inside(p), want_in, "inside at %s" % p)
		assert_eq(r.in_edge(p, g), want_edge, "edge at %s" % p)
		inside += int(want_in)
		edge += int(want_edge)
	assert_true(inside > 20 and edge > 20, "places in the river (%d) and at its edge (%d) are among them" % [inside, edge])
	r.free()

## The feet and the head ask in turn, many times a frame: one search each.
func test_feet_and_head_asked_in_turn_are_searched_once_each() -> void:
	var r := _river()
	var feet := Vector3(10, 0.5, 20)
	var head := feet + Vector3(0, 1.6, 0)
	r.searches = 0
	for k in 6:
		r.closest(feet)
		r.closest(head)
	assert_eq(r.searches, 2, "searches for two places asked in turn")
	assert_true(absf(float(r.closest(feet)["dist"]) - float(r._closest(feet)["dist"])) < 1e-6, "the kept answer is the right one")
	r.free()

# ------------------------------------------------------------------ the reticle
class CountedCreature extends Creature:
	var asked := 0
	func aim_point() -> Vector3:
		asked += 1
		return super()

## The reticle asks only animals within the tool's reach for their aim point, and still finds them.
func test_the_reticle_asks_only_animals_in_reach() -> void:
	var w = await _world("verdant", "low")
	var cam: Camera3D = w.player.camera
	var fwd := -cam.global_transform.basis.z
	var made := []
	for d in [12.0, 300.0, 500.0, 800.0]:
		var c := CountedCreature.new()
		var sp: Dictionary = w.creatures[0].species.duplicate()
		sp["move"] = "ground"
		c.species = sp
		c.radius = 1.0
		w.add_child(c)
		c.set_process(false)
		c.global_position = cam.global_position + fwd * d + Vector3(0, 6.0 if d > 100.0 else 0.0, 0)
		made.append(c)
	var had: Array = w.creatures
	w.creatures = made.duplicate()
	w.tools.select("scanner")
	for c in made:
		c.asked = 0
	w.tools._find_target()
	assert_true(made[0].asked > 0, "the animal 12 m ahead is asked")
	for i in [1, 2, 3]:
		assert_eq(made[i].asked, 0, "the animal %d m away is not asked" % int(made[i].global_position.distance_to(cam.global_position)))
	# a frame of the tool looks through the animals near the explorer only, gathered POOL_HZ times a second;
	# one that comes near is found within that time
	w.creatures = had + made
	w.tools._process(1.0)
	assert_true(w.tools._pool.size() < had.size() * 0.5, "a frame looks through %d of %d animals" % [w.tools._pool.size(), had.size()])
	assert_true(w.tools._pool.has(made[0]) and not w.tools._pool.has(made[3]), "the near one is among them, the far one is not")
	made[3].global_position = cam.global_position + fwd * 9.0
	made[0].global_position = cam.global_position - fwd * 20.0
	for i in ceili(60.0 / w.tools.POOL_HZ) + 1:
		w.tools._process(1.0 / 60.0)
	assert_true(w.tools.target == made[3], "an animal that came near is found")
	w.creatures = had
	await _free(w)

# ------------------------------------------------------------------ animals far away
## An animal beyond Creature.HALF_RATE_R is moved every other frame, one beyond QUARTER_RATE_R every fourth,
## with the time of all of them, so it goes as far; one near is moved every frame.
func test_far_animals_move_less_often_and_as_far() -> void:
	var w = await _world("verdant", "high")
	var walkers: Array = w.creatures.filter(func(c): return c.get_script() == Creature and c.species["move"] == "fly" and c.brain == null)
	if walkers.is_empty():
		walkers = w.creatures.filter(func(c): return c.get_script() == Creature and c.species["move"] in ["ground", "fly"])
	assert_true(walkers.size() > 0, "an animal that moves")
	var c: Creature = walkers[0]
	c.set_process(false)
	var pp: Vector3 = w.player.global_position
	var steps := {}
	var big := maxf(1.0, float(c.species.get("scale", 1.0)) / 1.5)
	for d in [20.0, Creature.HALF_RATE_R * big + 25.0, Creature.QUARTER_RATE_R * big + 30.0]:
		c.home = pp + Vector3(d, 0, 0)
		c.global_position = c.home
		var moved := 0
		for i in 40:
			var a: float = c._t
			var at := c.global_position
			c._process(1.0 / 60.0)
			assert_true(c._t > a, "its clock runs every frame")
			moved += int(c.global_position != at)
		steps[d] = moved
	var ks := steps.keys()
	assert_true(steps[ks[0]] >= 38, "near: moved on %d of 40 frames" % steps[ks[0]])
	assert_true(steps[ks[1]] >= 18 and steps[ks[1]] <= 22, "far: moved on %d of 40 frames" % steps[ks[1]])
	assert_true(steps[ks[2]] >= 9 and steps[ks[2]] <= 11, "farther: moved on %d of 40 frames" % steps[ks[2]])
	await _free(w)

# ------------------------------------------------------------------ the city's people
## People behind the camera are updated every fourth frame, with the time of all four: as far as the others.
func test_people_out_of_view_are_updated_less_often() -> void:
	var w = await _world("novaterra", "high")
	var crowd: Node = w.find_children("Crowd", "", true, false)[0]
	crowd.set_process(false)
	var cam: Camera3D = w.player.camera
	var P: Array = crowd.people
	crowd._process(1.0 / 60.0)   # (the first errands)
	var mid := Vector3.ZERO
	for p in P:
		mid += p["pos"]
	mid /= P.size()
	# stand outside the crowd, first looking at it, then away from it
	w.player.set_physics_process(false)
	w.player.global_position = mid + Vector3(0, 2, 20)
	var waits := {}
	for look in ["at", "away"]:
		cam.look_at(mid if look == "at" else cam.global_position * 2.0 - mid)
		for i in 8:
			crowd._process(1.0 / 60.0)
		var n := 0
		for i in 8:
			crowd._process(1.0 / 60.0)
			for p in P:
				n += int(float(p.get("ddt", 0.0)) > 0.0)
		waits[look] = n / 8.0
	assert_true(waits["away"] >= P.size() * 0.6, "behind the camera most wait their turn (%.1f of %d a frame)" % [waits["away"], P.size()])
	assert_true(waits["at"] < waits["away"], "in view fewer wait (%.1f)" % waits["at"])
	# out of view they walk as far as they should
	var went := []
	for p in P:
		if p["state"] == "walk":
			went.append([p, float(p["s"]), float(p["speed"])])
	for i in 30:
		crowd._process(1.0 / 60.0)
	var checked := 0
	for x in went:
		var p: Dictionary = x[0]
		if p["state"] != "walk" or float(p["s"]) < x[1] or float(p["blocked"]) > 0.0 or float(p["walk"]) < 0.99:
			continue
		checked += 1
		assert_true(absf(float(p["s"]) - x[1] - x[2] * 0.5) < x[2] * 0.09, "walked %.2f m in 0.5 s at %.2f m/s" % [float(p["s"]) - x[1], x[2]])
	assert_true(checked > 0, "somebody walked behind the camera")
	await _free(w)

# ------------------------------------------------------------------ the radar
## The radar is drawn RADAR_HZ times a second, not every frame.
func test_the_radar_is_drawn_at_its_own_rate() -> void:
	var m = load("res://scripts/ui/minimap.gd").new()
	m.size = Vector2(180, 180)
	tree.root.add_child(m)
	m.set_process(false)
	await tree.process_frame
	var draws := [0]
	m.draw.connect(func(): draws[0] += 1)
	for i in 60:
		m._process(1.0 / 60.0)
		await tree.process_frame
	assert_true(draws[0] >= 14 and draws[0] <= m.RADAR_HZ + 2, "%d draws in a second" % draws[0])
	m.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ the terrain's shading, worked out before
## Every map ships its occlusion grid (game/tools/bake_ao.gd): over a second of the first landing on a
## planet in a browser. Rebake after a map changes: this fails when a grid is missing or older than its map.
func test_every_map_ships_its_occlusion_grid() -> void:
	TerrainAO.clear_cache()
	for id in Planets.ALL:
		for r in Regions.ids(id):
			var hf := HeightField.load_planet(id, r)
			var g := TerrainAO.cached_grid(hf)
			assert_eq(g.size(), TerrainAO.M * TerrainAO.M, "%s: a baked grid" % hf.map_id)
			if g.size() != TerrainAO.M * TerrainAO.M:
				continue
			var want := TerrainAO.new_grid()
			var off := 0.0
			for row in [3, 70, 128, 199, 250]:
				TerrainAO.compute_row(hf, want, row)
				for i in range(row * TerrainAO.M, (row + 1) * TerrainAO.M):
					off = maxf(off, absf(g[i] - want[i]))
			assert_true(off < 0.001, "%s: the grid of this very map (off by %.4f)" % [hf.map_id, off])
	TerrainAO.clear_cache()

## The first landing on a map computes no grid at all.
func test_first_landing_computes_no_occlusion() -> void:
	TerrainAO.clear_cache()
	var tc := TerrainChunks.new()
	tc.setup(HeightField.load_planet("verdant"), StandardMaterial3D.new(), "low")
	assert_true(tc.ao_ready(), "the grid is there before the first chunk")
	tc.free()
	TerrainAO.clear_cache()

## The grids earlier versions wrote into the browser's storage (up to 12 of 264 KB, read into memory at
## every start) go; nothing else in that folder does.
func test_old_occlusion_files_leave_the_storage() -> void:
	var dir := "user://test_old_ao"
	DirAccess.make_dir_recursive_absolute(dir)
	for n in ["ao1_verdant_00000000.bin", "ao1_pyro_00000001.bin", "notes.bin"]:
		var f := FileAccess.open(dir + "/" + n, FileAccess.WRITE)
		f.store_32(1)
		f.close()
	TerrainAO.sweep_old_files(dir)
	assert_eq(Array(DirAccess.get_files_at(dir)), ["notes.bin"], "only the old grids are removed")
	DirAccess.remove_absolute(dir + "/notes.bin")
	DirAccess.remove_absolute(dir)
