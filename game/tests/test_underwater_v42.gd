extends "res://tests/test_case.gd"
## v4.2 §6.4: swimmers ("move": "swim") live 1-30 m under the sea or lake surface and never leave
## the water — schools by boids rules, solitary swimmers, seabed gardens; a swimming explorer draws
## curious ones and scares shy ones; a hostile one warns, then bites. The scanner and the capture
## tool work under water, the laser only reaches a short way through it. With the head under, the
## screen turns the liquid's colour (fog, tint, light shafts, motes) and the sound is muffled.

const Species = preload("res://data/species.gd")
const Underwater = preload("res://scripts/fx/underwater.gd")
const DT := 0.1

func _world(id: String) -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	w.player.set_physics_process(false)
	return w

## A sea spot at least `depth` m deep (and that deep in a ring of `ring` m round it).
func _sea(hf, depth: float, ring: float = 0.0) -> Vector2:
	for x in range(-700, 700, 11):
		for z in range(-700, 700, 11):
			var ok := true
			for d in ([Vector2.ZERO] if ring <= 0.0 else [Vector2.ZERO, Vector2(ring, 0), Vector2(-ring, 0), Vector2(0, ring), Vector2(0, -ring)]):
				var p: Vector2 = Vector2(x, z) + d
				if hf.water_level - hf.height_at(p.x, p.y) < depth or hf.biome_at(p.x, p.y) != HeightField.BIOME_OCEAN:
					ok = false
			if ok:
				return Vector2(x, z)
	return Vector2.INF

## The deepest water on the map (any biome).
func _deepest_water(hf) -> Vector2:
	var best := Vector2.INF
	var best_d := 0.0
	for x in range(-700, 700, 9):
		for z in range(-700, 700, 9):
			var d: float = hf.water_level - hf.height_at(x, z)
			if d > best_d:
				best_d = d
				best = Vector2(x, z)
	return best

## A spot 2-3 m deep within a few metres of dry land.
func _shore(hf) -> Vector2:
	for x in range(-700, 700, 7):
		for z in range(-700, 700, 7):
			var d: float = hf.water_level - hf.height_at(x, z)
			if d > 2.2 and d < 3.2 and hf.biome_at(x, z) == HeightField.BIOME_OCEAN:
				for k in 8:
					var a := k / 8.0 * TAU
					var q := Vector2(x, z) + Vector2(cos(a), sin(a)) * 8.0
					if hf.height_at(q.x, q.y) > hf.water_level + 0.2:
						return Vector2(x, z)
	return Vector2.INF

func _swimmer(w, id: String, at: Vector2, depth: float = 3.0, player: Node3D = null) -> Creature:
	var sp: Dictionary = Species.by_id(id)
	var c: Creature = SwimSchool.new() if sp["swim"] == "school" else Creature.new()
	c.player = player
	w.add_child(c)
	var y: float = w.hf.height_at(at.x, at.y) if sp["swim"] == "bottom" else w.hf.water_level - depth
	c.setup(sp, Vector3(at.x, y, at.y), w.hf, w.hf.water_level, 0.3)
	c.set_process(false)
	w.creatures.append(c)
	return c

## Every point a swimmer (or each fish of a school) is at: [position, ...].
func _points(c: Creature) -> Array:
	if c is SwimSchool:
		var out := []
		for i in c.count:
			out.append(c.fish_pos[i])
		return out
	return [c.global_position]

func _check_in_water(c: Creature, hf, worst: Dictionary) -> void:
	for p in _points(c):
		var below: float = hf.water_level - p.y
		var bed: float = hf.height_at(p.x, p.z)
		worst["min"] = minf(worst["min"], below)
		worst["max"] = maxf(worst["max"], below)
		worst["bed"] = minf(worst["bed"], p.y - bed)
		if Creature.water_band(hf, p.x, p.z, hf.water_level).is_empty():
			worst["dry"] += 1

func test_swimmers_spawn_in_the_water_and_never_leave_it() -> void:
	var w = await _world("thalassia")
	var list: Array = CreatureSpawner.spawn(w, "thalassia", w.hf, w.layout, w.player)
	var swimmers := list.filter(func(c): return c.species["move"] == "swim")
	var ids := {}
	for c in swimmers:
		ids[c.species["id"]] = true
		c.player = null   # nobody near: they roam on their own
		c.set_process(false)
	for sp in Species.for_planet("thalassia").filter(func(s): return s["move"] == "swim"):
		assert_true(ids.has(sp["id"]), "%s spawned in the sea" % sp["id"])
	assert_true(swimmers.any(func(c): return c is SwimSchool and c.count >= 8), "schools of fish")
	var worst := {"min": INF, "max": -INF, "bed": INF, "dry": 0}
	# a solitary swimmer at the shore, sent toward the land again and again
	var sh := _shore(w.hf)
	assert_true(sh != Vector2.INF, "found a shore")
	var eel := _swimmer(w, "jungle_eel", sh, 1.5)
	swimmers.append(eel)
	var land := Vector3.ZERO
	for k in 16:
		var a := k / 16.0 * TAU
		var q := sh + Vector2(cos(a), sin(a)) * 8.0
		if w.hf.height_at(q.x, q.y) > w.hf.water_level:
			land = Vector3(q.x, w.hf.water_level + 1.0, q.y)
	for i in 1800:   # 3 minutes
		if i % 20 == 0:
			eel._target = land
		for c in swimmers:
			c._process(DT)
		if i % 5 == 0:
			for c in swimmers:
				_check_in_water(c, w.hf, worst)
	assert_true(worst["min"] >= Creature.SWIM_MIN_DEPTH - 0.001, "always at least 1 m under the surface (closest %.2f m)" % worst["min"])
	assert_true(worst["max"] <= Creature.SWIM_MAX_DEPTH, "never deeper than 30 m (%.1f m)" % worst["max"])
	assert_true(worst["bed"] >= -0.001, "never in the seabed (%.2f m above it at the lowest)" % worst["bed"])
	assert_eq(worst["dry"], 0, "never over dry or too-shallow ground")
	var moved := swimmers.filter(func(c): return c.species["swim"] != "bottom" and c.global_position.distance_to(c.home) > 1.0)
	assert_true(moved.size() >= 3, "they do swim about (%d moved)" % moved.size())
	w.queue_free()
	await tree.process_frame

func test_a_school_keeps_its_spacing_and_stays_together() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 7.0, 15.0)
	var s: SwimSchool = _swimmer(w, "twin_shoal", at, 3.0)
	assert_true(s.count >= 16, "a school of %d" % s.count)
	var worst_sep := INF
	var worst_spread := 0.0
	for i in 600:
		s.step(DT)
		if i > 100 and i % 10 == 0:
			worst_sep = minf(worst_sep, s.min_separation)
			var c := Vector3.ZERO
			for k in s.count:
				c += s.fish_pos[k]
			c /= s.count
			for k in s.count:
				worst_spread = maxf(worst_spread, s.fish_pos[k].distance_to(c))
	assert_true(worst_sep >= 0.3, "separation: no two fish closer than 0.3 m (%.2f)" % worst_sep)
	assert_true(worst_spread <= 9.0, "cohesion: the school stays within 9 m of its centre (%.1f)" % worst_spread)
	var aligned := 0
	var mean := Vector3.ZERO
	for k in s.count:
		mean += s.fish_vel[k].normalized()
	mean = mean.normalized()
	for k in s.count:
		if s.fish_vel[k].normalized().dot(mean) > 0.5:
			aligned += 1
	assert_true(aligned >= s.count * 0.7, "alignment: most fish swim the same way (%d/%d)" % [aligned, s.count])
	var mm: MultiMeshInstance3D = s.get_node("School")
	assert_true(mm != null and mm.multimesh.instance_count == s.count, "drawn as one MultiMesh")
	w.queue_free()
	await tree.process_frame

func test_a_swimming_explorer_draws_curious_ones_and_scares_shy_ones() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 8.0, 25.0)
	assert_true(at != Vector2.INF, "found open sea")
	var pl: Player = w.player
	pl.global_position = Vector3(at.x, w.hf.water_level - 2.0, at.y)   # in the water, under the surface
	var cases := {"photon_ray": "curious", "tide_ray": "shy", "twin_shoal": "curious", "brine_shoal": "shy"}
	var d0 := {}
	var cs := {}
	var k := 0
	for id in cases:
		var a := k * PI / 2.0
		k += 1
		var c := _swimmer(w, id, at + Vector2(cos(a), sin(a)) * 11.0, 3.0, pl)
		cs[id] = c
		d0[id] = c.global_position.distance_to(pl.global_position)
		assert_true(c.explorer_in_water(), id + " senses the explorer in the water")
	for i in 100:
		for id in cs:
			cs[id]._process(DT)
	for id in cases:
		var d: float = cs[id].global_position.distance_to(pl.global_position)
		if cases[id] == "curious":
			assert_true(d < d0[id] - 3.0, "%s (curious) comes closer: %.1f -> %.1f m" % [id, d0[id], d])
		else:
			assert_true(d > d0[id] + 3.0, "%s (shy) swims away: %.1f -> %.1f m" % [id, d0[id], d])
	# out of the water the explorer is ignored
	var c: Creature = cs["tide_ray"]
	pl.global_position = Vector3(at.x, w.hf.water_level + 30.0, at.y)
	assert_false(c.explorer_in_water(), "high above the sea the explorer is not in the water")
	w.queue_free()
	await tree.process_frame

func test_the_hostile_swimmer_warns_then_bites_but_only_in_the_water() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 8.0, 20.0)
	var pl: Player = w.player
	var c := _swimmer(w, "strait_pike", at, 4.0, pl)
	assert_true(c.is_hostile(), "the pike is hostile")
	# the explorer floats above it but outside the water? no: high in the air, it cannot reach
	pl.global_position = Vector3(at.x + 6.0, w.hf.water_level + 8.0, at.y)
	for i in 60:
		c._process(DT)
	assert_eq(c.brain.state, "wander", "an explorer out of the water is out of its reach")
	var alert := -1.0
	var windup := -1.0
	var hit := -1.0
	var t := 0.0
	var suit0 := GameState.suit
	for i in 400:
		var to := Vector3(c.global_position.x + 1.6, w.hf.water_level - 3.0, c.global_position.z)   # swimming close
		pl.global_position = to if i > 10 else Vector3(at.x + 9.0, w.hf.water_level - 3.0, at.y)
		c._process(DT / 2.0)
		t += DT / 2.0
		if c.brain.state == "alert" and alert < 0.0:
			alert = t
		if c.brain.phase == "windup" and windup < 0.0:
			windup = t
		if GameState.suit < suit0 - 0.01:
			hit = t
			break
	assert_true(alert >= 0.0 and windup > alert, "it warns (jaw open, stripes flashing) before it attacks")
	assert_true(c._warn_glow != null, "with a warning glow")
	assert_true(hit > 0.0 and hit - windup >= 0.6 - 0.001, "the bite comes %.2f s after the windup began" % (hit - windup))
	w.queue_free()
	await tree.process_frame

func test_the_underwater_screen_follows_the_head() -> void:
	for id in ["thalassia", "glacies"]:
		var w = await _world(id)
		w.use_liquid = true
		w.add_sky()
		var uw = Underwater.new()
		w.add_child(uw)
		uw.setup(w)
		var at := _sea(w.hf, 6.0)
		var pl: Player = w.player
		var env: Environment = w.sky.env
		pl.global_position = Vector3(at.x, w.hf.water_level + 1.0, at.y)
		uw.update(0.1)
		assert_false(uw.active, id + ": head above the surface: no underwater screen")
		assert_false(uw._layer.visible, "overlay hidden")
		assert_false(Underwater.lowpass_on(), "sound clear")
		var fog0 := env.fog_light_color
		var dens0 := env.fog_density
		pl.global_position = Vector3(at.x, w.hf.water_level - 3.0, at.y)
		uw.update(0.1)
		assert_true(uw.active, id + ": head under: the underwater screen")
		var want := Color(w.planet["liquid"]["color"])
		assert_true(uw.liquid_color.is_equal_approx(want), "%s: the liquid's colour (%s)" % [id, uw.liquid_color.to_html()])
		var fc := env.fog_light_color
		assert_true(absf(fc.h - want.h) < 0.08 or want.s < 0.1, "%s: fog in the liquid's hue (%.2f vs %.2f)" % [id, fc.h, want.h])
		assert_true(env.fog_density >= Underwater.FOG[w.planet["liquid"]["kind"]] - 0.001, "thick fog under water (%.3f)" % env.fog_density)
		assert_true(uw._layer.visible and uw._motes.emitting, "tint, light shafts and drifting motes")
		assert_true(Underwater.lowpass_on(), "muffled sound (low-pass on the effect buses)")
		pl.global_position = Vector3(at.x, w.hf.water_level + 1.0, at.y)
		uw.update(0.1)
		assert_false(uw.active, id + ": back up")
		assert_true(env.fog_light_color.is_equal_approx(fog0) and is_equal_approx(env.fog_density, dens0), "the sky's fog is back")
		assert_false(Underwater.lowpass_on(), "the sound is clear again")
		assert_true(GameState.seen_notes.has("first:dive"), "the first dive opens its note and quiz")
		uw.queue_free()
		w.queue_free()
		await tree.process_frame
	var w2 = await _world("thalassia")
	var u2 = Underwater.new()
	w2.add_child(u2)
	u2.setup(w2)
	assert_false(Underwater.KIND_COLOR["blackwater"].is_equal_approx(Underwater.KIND_COLOR["methane"]), "each liquid has its colour")
	u2.queue_free()
	w2.queue_free()
	await tree.process_frame

func test_scanner_capture_and_a_short_laser_under_water() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 8.0, 20.0)
	var pl: Player = w.player
	pl.global_position = Vector3(at.x, w.hf.water_level - 2.0, at.y)
	var tools := ExplorerTools.new()
	add_child_safe(tools)
	var ray := _swimmer(w, "photon_ray", at + Vector2(5, 0), 3.0, pl)
	var done := false
	for i in 100:
		done = tools.apply_tool_to("scanner", ray, 0.5) or done
	assert_true(done and GameState.discovered.has("photon_ray"), "the scanner registers a swimmer under water")
	var school: SwimSchool = _swimmer(w, "twin_shoal", at + Vector2(-5, 0), 3.0, pl)
	var n0 := school.count
	var caught := false
	for i in 100:
		if tools.apply_tool_to("capture", school, 0.5):
			caught = true
			break
	assert_true(caught, "the capture tool takes a fish from the school")
	assert_eq(school.count, n0 - 1, "one fish fewer")
	assert_true(GameState.captured.has("twin_shoal"), "recorded as captured")
	assert_true(school.is_alive(), "the rest of the school swims on")
	var far := _swimmer(w, "tide_ray", at + Vector2(0, 16), 3.0, pl)
	var hp0 := far.hp
	assert_false(far.receive_laser(10.0), "16 m of water")
	assert_eq(far.hp, hp0, "absorbs the laser")
	var near := _swimmer(w, "glyph_ray", at + Vector2(0, -6), 3.0, pl)
	near.receive_laser(10.0)
	assert_true(near.hp < float(near.species["max_hp"]), "6 m away it still reaches")
	assert_near(Creature.water_path(Vector3(0, 5, 0), Vector3(0, -5, 0), 0.0), 5.0, 0.001, "only the wet part of the path counts")
	tools.queue_free()
	w.queue_free()
	await tree.process_frame

func add_child_safe(n: Node) -> void:
	tree.root.add_child(n)

func test_the_same_run_seed_gives_the_same_sea() -> void:
	var runs := []
	for r in 2:
		var w = await _world("thalassia")
		var list: Array = CreatureSpawner.spawn(w, "thalassia", w.hf, w.layout, w.player)
		var sig := []
		for c in list:
			if c.species["move"] == "swim":
				sig.append([c.species["id"], snappedf(c.home.x, 0.01), snappedf(c.home.y, 0.01), snappedf(c.home.z, 0.01), c.count if c is SwimSchool else 1])
		runs.append(sig)
		w.queue_free()
		await tree.process_frame
	assert_true(runs[0].size() > 5, "swimmers spawned (%d)" % runs[0].size())
	assert_eq(runs[0], runs[1], "run seed 1234: the same swimmers in the same places")

func test_looking_down_and_swimming_forward_dives() -> void:
	var w = await _world("thalassia")
	w.use_liquid = true
	var at := _sea(w.hf, 9.0, 6.0)
	var pl: Player = w.player
	pl.set_physics_process(true)
	pl.global_position = Vector3(at.x, w.hf.water_level - 1.0, at.y)
	for i in 120:
		pl._physics_process(1.0 / 60.0)
	assert_true(pl.swimming and pl.camera.global_position.y > w.hf.water_level, "floating, head out")
	pl.set_look(0.0, -0.8)
	pl.input_move = Vector2(0, 1)
	for i in 150:
		pl._physics_process(1.0 / 60.0)
	assert_true(pl.camera.global_position.y < w.hf.water_level - 0.5, "looking down and swimming forward takes the head under (%.2f m)" %
		(w.hf.water_level - pl.camera.global_position.y))
	pl.input_move = Vector2.ZERO
	pl.set_look(0.0, 0.0)
	var t := 0.0
	while pl.camera.global_position.y < w.hf.water_level and t < 12.0:
		pl._physics_process(1.0 / 60.0)
		t += 1.0 / 60.0
	assert_true(t < 12.0, "let go, the suit floats the head back up (%.1f s)" % t)
	w.queue_free()
	await tree.process_frame

## T8 (v4.2 integration): the status line follows what the explorer does in the water: how to dive at the
## surface, "잠수 중" while diving — never "슈트가 떠오르는 중" then — and the suit's float once they let go.
func test_the_status_line_says_diving_while_diving() -> void:
	var w = await _world("thalassia")
	w.use_liquid = true
	var at := _sea(w.hf, 9.0, 6.0)
	var pl: Player = w.player
	pl.set_physics_process(true)
	pl.global_position = Vector3(at.x, w.hf.water_level - 1.0, at.y)
	for i in 120:
		pl._physics_process(1.0 / 60.0)
	assert_true(pl.swim_status().contains("아래를 보며"), "floating at the surface, the line tells how to dive: %s" % pl.swim_status())
	pl.set_look(0.0, -0.8)
	pl.input_move = Vector2(0, 1)
	for i in 90:
		pl._physics_process(1.0 / 60.0)
	assert_true(pl.camera.global_position.y < w.hf.water_level, "the head is under")
	var s: String = pl.swim_status()
	assert_true(s.contains("잠수 중"), "diving says so: %s" % s)
	assert_false(s.contains("떠오르는 중"), "and not that the suit is floating up: %s" % s)
	pl.input_move = Vector2.ZERO
	pl.set_look(0.0, 0.0)
	pl._physics_process(1.0 / 60.0)
	assert_true(pl.swim_status().contains("떠오르는 중"), "let go under water, the suit floats up: %s" % pl.swim_status())
	w.queue_free()
	await tree.process_frame

## Review: a school is not a money press — the capture tool takes at most SwimSchool.SPECIMENS fish
## from one school; after that it takes none (the readout says why) and the school stays.
func test_a_school_gives_only_a_few_specimens() -> void:
	var w = await _world("thalassia")
	var at := _sea(w.hf, 8.0, 20.0)
	var pl: Player = w.player
	pl.global_position = Vector3(at.x, w.hf.water_level - 2.0, at.y)
	var tools := ExplorerTools.new()
	add_child_safe(tools)
	var school: SwimSchool = _swimmer(w, "twin_shoal", at + Vector2(-5, 0), 3.0, pl)
	var n0 := school.count
	var caught := 0
	for i in 2000:
		if tools.apply_tool_to("capture", school, 0.5):
			caught += 1
	assert_eq(caught, SwimSchool.SPECIMENS, "only %d fish from one school (caught %d)" % [SwimSchool.SPECIMENS, caught])
	assert_eq(school.count, n0 - SwimSchool.SPECIMENS, "the rest of the school stays")
	assert_eq(GameState.captured.count("twin_shoal"), SwimSchool.SPECIMENS, "and only those are in the hold")
	assert_true(school.capture_refusal() != "", "the readout says why it takes no more")
	w.queue_free()
	await tree.process_frame

## Review: a dive by the on-screen rules is never an oxygen trap. Diving as long as the suit lets the
## explorer, then holding Space (what the line says), brings the head out with oxygen left — on a
## normal-gravity sea and on low-gravity Lumen, from a full tank and from half. Under water the line
## shows the breath left.
func test_a_dive_by_the_on_screen_rules_comes_back_up_alive() -> void:
	var dt := 1.0 / 60.0
	for id in ["thalassia", "lumen"]:
		for o2 in [100.0, 50.0]:
			var w = await _world(id)
			w.use_liquid = true
			var at := _sea(w.hf, 24.0, 6.0)
			if at == Vector2.INF:
				at = _deepest_water(w.hf)   # Lumen has lakes, not an ocean
			assert_true(at != Vector2.INF and w.hf.water_level - w.hf.height_at(at.x, at.y) > 6.0, "%s: water deeper than 6 m" % id)
			var pl: Player = w.player
			pl.set_physics_process(true)
			pl.global_position = Vector3(at.x, w.hf.water_level - 1.0, at.y)
			for i in 120:
				pl._physics_process(dt)
			GameState.oxygen = o2
			var drain := float(w.planet["o2_drain"])
			var low := 1e9
			var said_breath := false
			var stopped := false
			pl.set_look(0.0, -0.8)
			pl.input_move = Vector2(0, 1)
			var t := 0.0
			var depth := 0.0
			while t < 40.0:
				pl._physics_process(dt)
				t += dt
				GameState.oxygen -= (drain + (PlanetLiquid.DROWN_O2 if pl.head_under() else 0.0)) * dt
				low = minf(low, GameState.oxygen)
				depth = maxf(depth, w.hf.water_level - pl.camera.global_position.y)
				if pl.head_under():
					said_breath = said_breath or pl.swim_status().contains("숨")
				if pl.head_under() and pl.stroke == 0:
					stopped = true   # the suit stopped the dive: not enough breath to go deeper and back
					break
			assert_true(stopped, "%s (O₂ %d): the suit stops the dive before the breath runs out (%.1f m, %.1f s)" % [id, int(o2), depth, t])
			assert_true(said_breath, "%s: under water the line shows the breath left" % id)
			pl.input_move = Vector2.ZERO
			pl.set_look(0.0, 0.0)
			pl.touch_jump_held = true   # Space held, as the line says
			t = 0.0
			while pl.head_under() and t < 30.0:
				pl._physics_process(dt)
				t += dt
				GameState.oxygen -= (drain + (PlanetLiquid.DROWN_O2 if pl.head_under() else 0.0)) * dt
				low = minf(low, GameState.oxygen)
			pl.touch_jump_held = false
			assert_false(pl.head_under(), "%s (O₂ %d): Space brings the head out (%.1f s from %.1f m)" % [id, int(o2), t, depth])
			assert_true(low > 0.0, "%s (O₂ %d): with oxygen left (lowest %.1f)" % [id, int(o2), low])
			w.queue_free()
			await tree.process_frame

## T8: the controls screen (H) tells how to dive.
func test_the_help_screen_tells_how_to_dive() -> void:
	var help = load("res://scripts/ui/help_panel.gd").new()
	tree.root.add_child(help)
	var lines := ""
	for k in help.KEYS:
		lines += "%s %s\n" % [k[0], k[1]]
	assert_true(lines.contains("잠수"), "the key list has diving")
	help.queue_free()
