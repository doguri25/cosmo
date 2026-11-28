extends "res://tests/test_case.gd"
## v4 §5: cosmic-horror colossi, 100x the 1.75 m explorer or more: seen over the fog from 3 km,
## scanned from 1.5 km, immune to lasers, opening the square-cube science note.

const Species = preload("res://data/species.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const IDS := ["horizon_strider", "tide_chorister", "eye_cluster"]
const PLAYER_H := 1.75

## A world stand-in: a heightfield, a player with a camera, an optional quake hook.
class QuakeWorld:
	extends Node3D
	var hf
	var player: Node3D
	var creatures: Array = []
	var quakes: Array = []
	var ui_open := false
	func quake_at(pos: Vector3, magnitude: float) -> void:
		quakes.append([pos, magnitude])
	func refresh_creature_labels(_id: String) -> void:
		pass

class PlainWorld:
	extends Node3D
	var hf
	var player: Node3D
	var creatures: Array = []
	var ui_open := false
	func refresh_creature_labels(_id: String) -> void:
		pass

class FakePlayer:
	extends CharacterBody3D
	var shake := 0.0
	var camera: Camera3D

func _world(with_hook: bool, planet: String = "abyssia") -> Node3D:
	var w: Node3D = QuakeWorld.new() if with_hook else PlainWorld.new()
	w.hf = HeightField.load_planet(planet)
	tree.root.add_child(w)
	var p := FakePlayer.new()
	p.camera = Camera3D.new()
	p.add_child(p.camera)
	w.add_child(p)
	w.player = p
	return w

func _spawn(w: Node3D, id: String) -> Colossus:
	var c := Colossus.new()
	c.player = w.player
	w.add_child(c)
	c.setup(Species.by_id(id), Colossus.start_position(Species.by_id(id), w.hf, Layout.get_planet(w.hf.planet_id)), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)   # the tests drive step() and update_view() themselves
	w.creatures.append(c)
	return c

func _model_box(path: String) -> AABB:
	var root: Node3D = (load(path) as PackedScene).instantiate()
	var box := AABB()
	var first := true
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b: AABB = xf * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	root.free()
	return box

func test_species_entries() -> void:
	var want := {"horizon_strider": ["nyx", "abyssia"], "tide_chorister": ["thalassia"], "eye_cluster": ["meteora", "nyx"]}
	for id in IDS:
		var sp: Dictionary = Species.by_id(id)
		assert_false(sp.is_empty(), id + " is a species")
		if sp.is_empty():
			continue
		assert_true(sp.get("colossal", false), id + " is colossal")
		assert_true(float(sp.get("height_m", 0.0)) >= 100.0 * PLAYER_H, "%s is %s m (>= 175 m)" % [id, sp.get("height_m")])
		assert_eq(sp.get("planets", []), want[id], id + " planets")
		assert_eq(sp["note"], "square_cube", id + " opens the square-cube note")
		assert_false(sp["aggressive"], id + " does not attack")
		assert_true(Species.ARCHETYPES.has(sp["archetype"]), id + " archetype")
	for pid in ["abyssia", "pyro", "architect"]:
		for sp in Species.for_planet(pid):
			assert_false(sp.get("colossal", false), "%s: colossi are not in the ordinary spawn pool (%s)" % [pid, sp["id"]])
	assert_eq(Species.colossi_for("abyssia").map(func(s): return s["id"]), ["horizon_strider"], "abyssia has the strider")
	assert_eq(Species.colossi_for("nyx").map(func(s): return s["id"]), ["horizon_strider", "eye_cluster"], "nyx has two colossi")

func test_models_are_a_hundred_times_the_explorer() -> void:
	for id in IDS:
		var sp: Dictionary = Species.by_id(id)
		for lod in ["", "_far"]:
			var path := "res://assets/models/creatures/creature_%s%s.glb" % [id, lod]
			assert_true(ResourceLoader.exists(path), path)
			if not ResourceLoader.exists(path):
				continue
			var box := _model_box(path)
			var s := float(sp.get("scale", 1.0))
			var size := box.size * s
			var tall := size.y if id != "eye_cluster" else maxf(size.x, maxf(size.y, size.z))
			assert_true(tall >= 175.0, "%s%s is %.0f m (>= 175 m, 100x the explorer)" % [id, lod, tall])
			assert_near(tall, float(sp["height_m"]), float(sp["height_m"]) * 0.12, "%s%s matches height_m" % [id, lod])

func test_visible_over_the_fog_from_3km() -> void:
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	var centre := c.view_centre()
	for d in [3000.0, 3400.0]:
		var cam := centre + Vector3(d, -100.0, 0.0)
		c.update_view(cam, 1400.0)
		assert_eq(c.lod, "far", "at %.0f m the far model is drawn" % d)
		var far_root: Node3D = c.lod_root("far")
		assert_true(far_root != null and far_root.visible, "the far model is visible at %.0f m" % d)
		var drawn := cam.distance_to(c.drawn_centre())
		assert_true(drawn + c.bound_radius() * c.view_k <= 1400.0, "drawn inside the 1400 m far plane (%.0f m)" % drawn)
		var screen := (c.bound_radius() * c.view_k) / drawn
		assert_near(screen, c.bound_radius() / cam.distance_to(centre), 0.002, "the drawn copy keeps its true apparent size")
	assert_true(Colossus.VIEW_RANGE >= 3000.0, "view range %.0f m" % Colossus.VIEW_RANGE)
	var mat: ShaderMaterial = c.body_material()
	assert_true(mat != null and mat.shader.code.contains("fog_disabled"), "a material that skips the planet fog")
	assert_true(float(mat.get_shader_parameter("fog_keep")) < 0.5, "and fogs itself much less")
	c.update_view(centre + Vector3(600, 0, 0), 1400.0)
	assert_eq(c.lod, "near", "the near model up close")
	c.update_view(centre + Vector3(Colossus.VIEW_RANGE + 500.0, 0, 0), 1400.0)
	assert_eq(c.lod, "hidden", "nothing beyond the view range")
	w.queue_free()
	await tree.process_frame

func test_phones_use_the_cheap_model() -> void:
	GameState.quality = "low"
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	c.update_view(c.view_centre() + Vector3(500, 0, 0), 1000.0)
	assert_eq(c.lod, "far", "low quality draws the cheap model even up close")
	assert_true(c.lod_root("near") == null, "and never loads the detailed one")
	GameState.quality = "high"
	w.queue_free()
	await tree.process_frame

func test_scanner_reaches_colossi_only() -> void:
	GameState.reset()
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	var tools := ExplorerTools.new()
	tools.world = w
	w.add_child(tools)
	assert_eq(tools.range_for("scanner", c), Colossus.SCAN_RANGE, "scanner reach for a colossus")
	assert_true(Colossus.SCAN_RANGE >= 1500.0, "1.5 km")
	assert_eq(tools.range_for("scanner", null), ExplorerTools.RANGE["scanner"], "ordinary creatures keep the 30 m scanner")
	# aim at the body from 1.2 km: the colossus is the target
	var body := c.view_centre()
	var cam: Camera3D = w.player.camera
	var eye := body + Vector3(1200.0, 0, 0)
	eye.y = maxf(w.hf.height_at(eye.x, eye.z) + 2.0, body.y - 40.0)
	cam.global_position = eye
	cam.look_at(c.aim_point(), Vector3.UP)
	assert_true(c.hit_distance(eye, -cam.global_transform.basis.z, 1500.0) > 0.0, "the aim ray hits the colossus")
	assert_true(c.hit_distance(eye, Vector3.UP, 1500.0) < 0.0, "looking up misses")
	tools.active = "scanner"
	assert_true(tools._find_target() == c, "the scanner locks on from 1.2 km")
	tools.target = c
	var imp: Dictionary = tools._laser_impact(cam)
	var hit := c.hit_distance(eye, -cam.global_transform.basis.z, 1500.0)
	assert_true(absf((imp["to"] as Vector3).distance_to(eye) - hit) < 1.0, "a beam would stop on its skin, not at its centre")
	assert_true(imp["kind"] != "creature", "and scores no hits")
	tools.active = "laser"
	assert_true(tools._find_target() != c, "the laser does not reach 1.2 km")
	tools.queue_free()
	w.queue_free()
	await tree.process_frame

func test_lasers_do_nothing() -> void:
	GameState.reset()
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	var tools := ExplorerTools.new()
	tools.world = w
	w.add_child(tools)
	var hp := c.hp
	for i in 50:
		assert_false(tools.apply_tool_to("laser", c, 0.1), "a laser never finishes a colossus")
	assert_eq(c.hp, hp, "no damage")
	assert_true(c.is_alive(), "still walking")
	assert_false(tools.apply_tool_to("capture", c, 5.0), "it cannot be captured")
	assert_eq(Colossus.LASER_TEXT, "거리 측정 불가", "the readout")
	var seen := []
	var cb := func(title, sub, prog): seen.append(sub)
	Events.target_info.connect(cb)
	tools.active = "laser"
	tools.target = c
	tools._readout(c)
	Events.target_info.disconnect(cb)
	assert_true(seen.size() > 0 and String(seen[-1]).contains("거리 측정 불가"), "the laser readout says the distance cannot be measured: %s" % [seen])
	tools.queue_free()
	w.queue_free()
	await tree.process_frame

func test_square_cube_note_on_first_scan() -> void:
	GameState.reset()
	GameState.edu_level = "middle"
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	var tools := ExplorerTools.new()
	tools.world = w
	w.add_child(tools)
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	var done := false
	for i in 40:
		done = tools.apply_tool_to("scanner", c, 0.25) or done
	Events.science_note.disconnect(cb)
	assert_true(done and GameState.discovered.has("horizon_strider"), "scanned into the codex")
	assert_true(notes.has("square_cube"), "the square-cube note opens: %s" % [notes])
	assert_true(GameState.pending_quiz.any(func(q): return String(q).begins_with("q_square_cube")), "a square-cube quiz waits: %s" % [GameState.pending_quiz])
	var n: Dictionary = ScienceNotes.ALL.get("square_cube", {})
	assert_false(n.is_empty(), "the note exists")
	if not n.is_empty():
		assert_true(String(n["body"]).contains("1000") or String(n["body"]).contains("1,000"), "10x size -> 1000x weight")
		assert_true(String(n["body"]).contains("100"), "100x bone cross-section")
		for lv in ["elementary", "high"]:
			assert_true(String(n["levels"].get(lv, "")).length() > 40, "note text at " + lv)
	for lv in Education.LEVELS:
		var qs: Array = Education.hooked("note:square_cube", lv)
		assert_true(qs.size() >= 1, "a square-cube quiz at " + lv)
		for q in qs:
			assert_eq(Education.question(q)["concept"], "square_cube", q + " concept")
	assert_false(Education.concept("square_cube").is_empty(), "a concept card")
	tools.queue_free()
	w.queue_free()
	await tree.process_frame
	GameState.reset()

func test_strider_walks_slowly_along_the_edge() -> void:
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	var start := c.global_position
	var path := 0.0
	var last := start
	var lo := INF
	for i in 240:   # 2 minutes
		c.step(0.5)
		var p := c.global_position
		path += Vector2(p.x - last.x, p.z - last.z).length()
		last = p
		assert_true(absf(p.x) < HeightField.HALF and absf(p.z) < HeightField.HALF, "on the map (%s)" % p)
		lo = minf(lo, Vector2(p.x, p.z).length())
		for f in c.feet():
			assert_true(absf(f.x) < HeightField.HALF and absf(f.z) < HeightField.HALF, "feet on the map (%s)" % f)
	var per_min := path / 2.0
	assert_true(per_min > 240.0 and per_min < 360.0, "about 300 m per minute (%.0f)" % per_min)
	assert_true(lo > 450.0, "it keeps to the edge of the map (closest %.0f m from the centre)" % lo)
	w.queue_free()
	await tree.process_frame

func test_steps_shake_the_ground_through_the_hook() -> void:
	var w := _world(true)
	var c := _spawn(w, "horizon_strider")
	w.player.global_position = c.global_position + Vector3(200, 0, 0)
	for i in 120:
		c.step(0.25)
	var near: Array = (w as QuakeWorld).quakes.duplicate()
	assert_true(near.size() >= 3, "footfalls call world.quake_at (%d)" % near.size())
	if near.size() > 0:
		assert_true(float(near[0][1]) > 0.0 and float(near[0][1]) <= 1.0, "with a magnitude in 0..1 (%s)" % near[0][1])
	(w as QuakeWorld).quakes.clear()
	w.player.global_position = c.global_position + Vector3(9000, 0, 0)
	for i in 120:
		c.step(0.25)
	assert_eq((w as QuakeWorld).quakes.size(), 0, "nothing felt 9 km away")
	w.queue_free()
	await tree.process_frame

func test_steps_shake_the_camera_without_the_hook() -> void:
	var w := _world(false)
	var c := _spawn(w, "horizon_strider")
	w.player.global_position = c.global_position + Vector3(150, 0, 0)
	var shook := 0.0
	for i in 120:
		c.step(0.25)
		shook = maxf(shook, w.player.shake)
	assert_true(shook > 0.05, "the view shakes at its footfalls (%.2f)" % shook)
	w.queue_free()
	await tree.process_frame

func test_abyssia_has_a_strider_on_the_horizon() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("abyssia")
	var giants: Array = w.creatures.filter(func(c): return c is Colossus)
	assert_eq(giants.size(), 1, "one colossus on Abyssia")
	if giants.size() == 1:
		var c: Colossus = giants[0]
		assert_eq(c.species["id"], "horizon_strider", "the horizon strider")
		assert_true(Vector2(c.global_position.x, c.global_position.z).length() > 450.0, "far out at the edge")
		c.update_view(w.player.camera.global_position, w.player.camera.far)
		assert_true(c.lod != "hidden", "visible from the landing site (%s)" % c.lod)
		for i in 30:
			await tree.process_frame
		assert_true(c.is_alive(), "alive after a few frames")
	w.queue_free()
	await tree.process_frame

func test_eye_cluster_watches_and_glitches() -> void:
	var w := _world(true)
	var c := _spawn(w, "eye_cluster")
	var glitch := []
	var cb := func(a): glitch.append(a)
	Events.hud_glitch.connect(cb)
	var centre := c.view_centre()
	var cam: Camera3D = w.player.camera
	w.player.global_position = centre + Vector3(700, -300, 200)
	cam.look_at(centre, Vector3.UP)
	c.step(0.1)
	c.update_view(cam.global_position, 1400.0)
	assert_true(glitch.size() > 0 and glitch[-1] == true, "looking at it glitches the HUD")
	var dirs: Array = c.eye_directions()
	assert_true(dirs.size() >= 24, "dozens of eyes (%d)" % dirs.size())
	var looking := 0
	for e in dirs:
		var to: Vector3 = (w.player.global_position - (e[0] as Vector3)).normalized()
		if (e[1] as Vector3).dot(to) > 0.97:
			looking += 1
	assert_eq(looking, dirs.size(), "every eye follows the explorer (%d of %d)" % [looking, dirs.size()])
	cam.look_at(cam.global_position - (centre - cam.global_position).normalized() * 10.0, Vector3.UP)
	c.step(0.1)
	assert_true(glitch[-1] == false, "looking away clears it")
	Events.hud_glitch.disconnect(cb)
	var sh: MeshInstance3D = c.shadow
	assert_true(sh != null and sh.visible, "it casts a shadow on the ground")
	if sh:
		var mid: Vector3 = sh.get_aabb().get_center() + sh.global_position
		assert_true(Vector2(mid.x - centre.x, mid.z - centre.z).length() < 400.0, "the shadow lies under the mass")
		assert_true(absf(mid.y - w.hf.height_at(mid.x, mid.z)) < 40.0, "on the ground")
	assert_true(c.view_centre().y - w.hf.height_at(centre.x, centre.z) > 250.0, "it drifts high under the clouds")
	w.queue_free()
	await tree.process_frame

func test_chorister_rises_and_sings_at_set_times() -> void:
	var w := _world(true)
	var c := _spawn(w, "tide_chorister")
	var sang := []
	c.sang.connect(func(p): sang.append(p))
	var states := {}
	var top := -INF
	var low := INF
	for i in int(Colossus.SONG_PERIOD / 0.5) + 2:
		c.step(0.5)
		states[c.song_state()] = true
		var up: float = c.global_position.y - w.hf.water_level
		top = maxf(top, up)
		low = minf(low, up)
	for s in ["submerged", "rising", "singing", "sinking"]:
		assert_true(states.has(s), "goes through '%s'" % s)
	assert_true(sang.size() == 1, "sings once per cycle (%d)" % sang.size())
	assert_true(top >= -1.0 and top < 5.0, "sings from the waterline: 120 m of it above the sea")
	assert_true(low < -100.0, "and sinks away between songs (%.0f)" % low)
	w.queue_free()
	await tree.process_frame
