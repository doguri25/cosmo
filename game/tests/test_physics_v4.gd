extends "res://tests/test_case.gd"
## v4 T1: terrain-dependent movement and physics (spec v4 §1–§2): the surface table and lookup,
## friction-limited acceleration, slope limits and sliding, air drag by atmosphere, buoyancy,
## rolling boulders, and the "never stuck" checks (no endless ice slide, no wall climbing,
## no flicker on slope edges, every planet's cave reachable on foot).

const Surfaces = preload("res://data/surfaces.gd")
const Planets = preload("res://data/planets.gd")
const DT := 1.0 / 60.0
const G1 := 22.0

func before_each(_t) -> void:
	GameState.reset()

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

## A point whose slope stays within [lo, hi] degrees 3 m up and down the fall line too.
func _find_slope(hf: HeightField, lo: float, hi: float, min_h: float = 3.0) -> Dictionary:
	for r in range(30, 700, 9):
		for k in 48:
			var a := TAU * k / 48.0
			var p := Vector2(cos(a), sin(a)) * r
			var n: Vector3 = hf.normal_at(p.x, p.y)
			var deg := PlayerPhysics.slope_deg(n)
			if deg < lo or deg > hi or hf.height_at(p.x, p.y) - hf.water_level < min_h:
				continue
			var down := PlayerPhysics.downhill(n)
			var ok := true
			for s in [-4.5, -2.0, 2.0, 4.5]:
				var q: Vector2 = p + down * s
				var dq := PlayerPhysics.slope_deg(hf.normal_at(q.x, q.y))
				if dq < lo - 1.0 or dq > hi + 1.0:
					ok = false
			if ok:
				return {"p": p, "down": down, "deg": deg}
	return {}

func _face(pl: Player, dir: Vector2) -> void:
	pl.set_look(atan2(-dir.x, -dir.y), 0.0)

func _put(w: Node, p: Vector2) -> void:
	w.player.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT + 0.02, p.y)
	w.player.velocity = Vector3.ZERO

func _steps(pl: Player, n: int) -> void:
	for i in n:
		pl._physics_process(DT)

# ------------------------------------------------------------------ surfaces
func test_surface_table_matches_spec() -> void:
	var want := {"rock": [1.0, 0.8], "metal": [1.0, 0.8], "grass": [0.95, 0.7], "gravel": [0.9, 0.6], "sand": [0.78, 0.5],
		"snow": [0.7, 0.35], "mud": [0.65, 0.3], "ash": [0.8, 0.45], "ice": [1.0, 0.08], "shallow": [0.6, 0.5]}
	assert_eq(Surfaces.ALL.size(), want.size(), "ten surfaces")
	for id in want:
		assert_true(Surfaces.ALL.has(id), id)
		assert_near(float(Surfaces.ALL[id]["speed"]), want[id][0], 0.001, id + " speed")
		assert_near(float(Surfaces.ALL[id]["mu"]), want[id][1], 0.001, id + " mu")
		var snd: String = Surfaces.sound(id)
		assert_true(AudioRules.SURFACES.has(snd), id + " has a footstep sound")
		assert_true(ResourceLoader.exists("res://assets/audio/step_%s.ogg" % snd), "step_%s.ogg exists" % snd)
	assert_near(Surfaces.SWIM_SPEED, 0.45, 0.001, "deep water: swimming at 0.45")
	assert_eq(Surfaces.hud_text("ice", 1.0), "얼음 · 미끄러움", "HUD: ice is slippery")
	assert_eq(Surfaces.hud_text("sand", 0.78), "모래 · 이동 78%", "HUD: sand slows you to 78 %")

func test_ground_follows_the_shader_roles() -> void:
	var HF := HeightField
	var P := func(id): return Planets.get_planet(id)
	assert_eq(TerrainSurface.classify(P.call("pyro"), "pyro", HF.BIOME_PLAIN, 8.0, 0.02), "ash", "Pyro's lowland is volcanic ash")
	assert_eq(TerrainSurface.classify(P.call("pyro"), "pyro", HF.BIOME_PLAIN, 60.0, 0.02), "rock", "its high ground basalt")
	assert_eq(TerrainSurface.classify(P.call("aether"), "aether", HF.BIOME_PLAIN, 8.0, 0.02), "grass", "Aether's moss")
	assert_eq(TerrainSurface.classify(P.call("aether"), "aether", HF.BIOME_PLAIN, 70.0, 0.02), "gravel", "alt role gravel")
	assert_eq(TerrainSurface.classify(P.call("aether"), "aether", HF.BIOME_BEACH, 1.8, 0.02), "sand", "its beaches sand")
	assert_eq(TerrainSurface.classify(P.call("aether"), "aether", HF.BIOME_PLAIN, 8.0, 0.5), "rock", "a 60° cliff is bare rock")
	assert_eq(TerrainSurface.classify(P.call("aether"), "aether", HF.BIOME_PLAIN, 8.0, 0.2), "grass", "a 37° moss slope is still moss (as drawn)")
	assert_eq(TerrainSurface.classify(P.call("verdant"), "verdant", HF.BIOME_BEACH, 0.5, 0.02), "mud", "Verdant's wet soil shore is mud")
	assert_eq(TerrainSurface.classify(P.call("glacies"), "glacies", HF.BIOME_PLAIN, 8.0, 0.02), "snow", "Glacies' frosted lowland is snow")
	assert_eq(TerrainSurface.classify(P.call("glacies"), "glacies", HF.BIOME_BEACH, 0.5, 0.02), "ice", "its glossy frozen shore is ice")
	assert_eq(TerrainSurface.classify(P.call("terminus"), "terminus", HF.BIOME_NIGHT, 8.0, 0.02), "ice", "Terminus' night side is glazed ice")
	assert_eq(TerrainSurface.classify(P.call("terminus"), "terminus", HF.BIOME_DAY, 8.0, 0.02), "sand", "its day side desert")
	assert_eq(TerrainSurface.classify(P.call("solaris"), "solaris", HF.BIOME_PLAIN, 8.0, 0.02), "sand", "Solaris sand")
	assert_eq(TerrainSurface.classify(P.call("architect"), "architect", HF.BIOME_PLAIN, 8.0, 0.02), "gravel", "Architect grit")
	assert_eq(TerrainSurface.classify(P.call("novaterra"), "novaterra", HF.BIOME_LANDING, 3.0, 0.0), "metal", "the hub pad")
	for id in Planets.ORDER:
		for b in range(13):
			for h in [0.3, 1.2, 8.0, 40.0, 90.0]:
				var s := TerrainSurface.classify(P.call(id), id, b, h, 0.05)
				assert_true(Surfaces.ALL.has(s), "%s/%d/%.1f gives a surface (%s)" % [id, b, h, s])

func test_footstep_rules_delegate_to_the_surface() -> void:
	var HF := HeightField
	for id in Planets.ORDER:
		for b in [HF.BIOME_PLAIN, HF.BIOME_BEACH, HF.BIOME_HIGH, HF.BIOME_NIGHT, HF.BIOME_DAY]:
			var s1 := 1.0 - 1.0 / sqrt(1.0 + 0.2 * 0.2)
			assert_eq(AudioRules.surface(id, b, 0.2, false, false), Surfaces.sound(TerrainSurface.classify(Planets.get_planet(id), id, b, 8.0, s1)), "%s/%d" % [id, b])
	assert_eq(AudioRules.surface("aether", 0, 0.1, true, false), "water", "shallow water splashes")

func test_world_lookup_shallow_sea_and_ground() -> void:
	var w = await _fake("glacies")
	var hf: HeightField = w.hf
	var wet := Vector3.ZERO
	var dry := Vector3.ZERO
	for x in range(-700, 700, 6):
		for z in [-300.0, 0.0, 300.0]:
			var h := hf.height_at(x, z)
			if wet == Vector3.ZERO and h < hf.water_level - 0.3 and h > hf.water_level - 1.0:
				wet = Vector3(x, h, z)
			if dry == Vector3.ZERO and h > hf.water_level + 6.0 and h < hf.water_level + 14.0 and PlayerPhysics.slope_deg(hf.normal_at(x, z)) < 10.0:
				dry = Vector3(x, h, z)
	assert_true(wet != Vector3.ZERO and dry != Vector3.ZERO, "found a shallow and a dry spot")
	assert_eq(TerrainSurface.at(w, wet), "shallow", "knee-deep methane is shallow")
	assert_eq(TerrainSurface.at(w, dry), "snow", "Glacies lowland is frosted snow")
	assert_eq(TerrainSurface.at(w, dry + Vector3(0, 1.5, 0)), "rock", "standing on a prop (1.5 m up) is rock")
	w.queue_free()

# ------------------------------------------------------------------ friction
func test_acceleration_and_braking_limited_by_grip() -> void:
	var g := G1
	var v := Vector2.ZERO
	for i in 60:
		v = PlayerPhysics.approach(v, Vector2(7, 0), PlayerPhysics.traction(0.08, g), DT)
	assert_near(v.x, 0.08 * g, 0.05, "on ice one second of pushing gives μ·g = %.2f m/s" % (0.08 * g))
	v = Vector2.ZERO
	for i in 30:
		v = PlayerPhysics.approach(v, Vector2(7, 0), PlayerPhysics.traction(0.8, g), DT)
	assert_true(v.x > 6.5, "rock: up to walking speed in half a second (%.2f)" % v.x)
	var t_ice := 0.0
	v = Vector2(7, 0)
	while v.x > 0.01 and t_ice < 20.0:
		v = PlayerPhysics.approach(v, Vector2.ZERO, PlayerPhysics.traction(0.08, g), DT)
		t_ice += DT
	var t_rock := 0.0
	v = Vector2(7, 0)
	while v.x > 0.01 and t_rock < 20.0:
		v = PlayerPhysics.approach(v, Vector2.ZERO, PlayerPhysics.traction(0.8, g), DT)
		t_rock += DT
	assert_true(t_ice > 3.5 and t_ice < 6.0, "ice brakes in about 4 s (%.1f)" % t_ice)
	assert_true(t_rock < 0.8, "rock brakes almost at once (%.2f)" % t_rock)
	assert_near(PlayerPhysics.traction(0.8, G1 * 0.35) / PlayerPhysics.traction(0.8, G1), 0.35, 0.001, "low gravity: less grip, longer stops")

func test_slope_speed_factors() -> void:
	var n := Vector3(sin(deg_to_rad(20.0)), cos(deg_to_rad(20.0)), 0.0)   # falls toward +x
	assert_near(PlayerPhysics.slope_factor(Vector2(-1, 0), n), 1.0 - 0.9 * sin(deg_to_rad(20.0)), 0.001, "uphill 1 - 0.9 sin θ")
	var down := PlayerPhysics.slope_factor(Vector2(1, 0), n)
	assert_true(down > 1.0 and down <= 1.15 + 0.0001, "downhill faster, at most +15 %% (%.3f)" % down)
	assert_near(PlayerPhysics.slope_factor(Vector2(0, 1), n), 1.0, 0.001, "across the slope: level")
	var steep := Vector3(sin(deg_to_rad(40.0)), cos(deg_to_rad(40.0)), 0.0)
	assert_near(PlayerPhysics.slope_factor(Vector2(1, 0), steep), 1.15, 0.001, "never more than +15 %")
	assert_eq(PlayerPhysics.steep_target(Vector2(-5, 2), n), Vector2(0, 2), "too steep: the uphill part of the stick is lost")
	assert_eq(PlayerPhysics.steep_target(Vector2(5, 2), n), Vector2(5, 2), "going down is still allowed")

func test_climb_limits_and_hysteresis() -> void:
	assert_true(PlayerPhysics.too_steep(36.0, "rock"), "rock: 36° is too steep")
	assert_false(PlayerPhysics.too_steep(34.0, "rock"), "34° is climbable")
	assert_true(PlayerPhysics.too_steep(16.0, "ice"), "ice: from 15°")
	assert_false(PlayerPhysics.too_steep(14.0, "ice"), "14° ice holds")
	assert_true(PlayerPhysics.too_steep(34.0, "rock", true), "once sliding, 34° keeps sliding (hysteresis)")
	assert_false(PlayerPhysics.too_steep(32.5, "rock", true), "below 33° the slide stops")
	for id in Surfaces.ALL:
		var lim := PlayerPhysics.climb_limit(id)
		var a := PlayerPhysics.slide_accel(lim + 0.5, float(Surfaces.ALL[id]["mu"]), G1)
		assert_true(a > 0.0, "%s: past its limit the slope pulls you down (%.2f)" % [id, a])
	assert_true(PlayerPhysics.slide_accel(40.0, 0.08, G1) > PlayerPhysics.slide_accel(40.0, 0.8, G1) * 2.0, "ice slides much faster than rock")

# ------------------------------------------------------------------ air and liquids
func test_terminal_speed_by_atmosphere() -> void:
	var earth := PlayerPhysics.terminal_speed(1.0, G1)
	assert_near(earth, PlayerPhysics.V_TERMINAL, 0.01, "reference: 1 atm, 1 G")
	var pyro: Dictionary = Planets.get_planet("pyro")
	var terminus: Dictionary = Planets.get_planet("terminus")
	var abyssia: Dictionary = Planets.get_planet("abyssia")
	var solaris: Dictionary = Planets.get_planet("solaris")
	for p in [terminus, abyssia, pyro]:
		var vt := PlayerPhysics.terminal_speed(float(p["pressure_atm"]), G1 * float(p["gravity_g"]))
		assert_true(vt < earth, "%s's thick air: slower fall (%.1f < %.1f)" % [p["id"], vt, earth])
	var thin := PlayerPhysics.terminal_speed(float(solaris["pressure_atm"]), G1 * float(solaris["gravity_g"]))
	assert_true(thin > earth, "Solaris' thin air: faster fall (%.1f)" % thin)
	# a long fall converges on the terminal speed
	var v := Vector3.ZERO
	var g := G1 * float(pyro["gravity_g"])
	for i in 60 * 30:
		v.y -= g * DT
		v += PlayerPhysics.drag(v, float(pyro["pressure_atm"]), g) * DT
	var vt_pyro := PlayerPhysics.terminal_speed(float(pyro["pressure_atm"]), g)
	assert_near(-v.y, vt_pyro, vt_pyro * 0.02, "falling settles at v_t")

func test_buoyancy_floats_or_sinks() -> void:
	assert_true(PlayerPhysics.floats("water") and PlayerPhysics.floats("blackwater") and PlayerPhysics.floats("acid") and PlayerPhysics.floats("lava"), "denser than the suit: float")
	assert_false(PlayerPhysics.floats("methane"), "liquid methane (0.42) cannot hold the suit (0.95)")
	var fw := PlayerPhysics.float_depth("water")
	assert_true(fw < Player.CAPSULE_HALF_HEIGHT + Player.EYE_HEIGHT, "floating in water the eyes stay out (feet %.2f m down)" % fw)
	assert_true(PlayerPhysics.float_depth("blackwater") < fw and PlayerPhysics.float_depth("lava") < PlayerPhysics.float_depth("acid"), "denser liquids float you higher")
	assert_true(PlanetLiquid.effects("lava", PlayerPhysics.float_depth("lava"), false)["suit"] > 20.0, "riding on lava still burns")
	var g := G1
	assert_near(PlayerPhysics.buoyancy("water", 10.0, g), g / 0.95, 0.01, "fully under water: lifted g ρ/ρ_suit")
	assert_true(PlayerPhysics.buoyancy("methane", 10.0, g) < g, "in methane the lift is less than the weight")

func test_player_floats_and_swims_in_water() -> void:
	var w = await _fake("aether")
	w.use_liquid = true
	var hf: HeightField = w.hf
	var spot := Vector2.INF
	for x in range(-700, 700, 9):
		for z in range(-700, 700, 9):
			if hf.height_at(x, z) < hf.water_level - 6.0:
				spot = Vector2(x, z)
				break
		if spot != Vector2.INF:
			break
	assert_true(spot != Vector2.INF, "found deep water")
	var pl: Player = w.player
	pl.global_position = Vector3(spot.x, hf.water_level - 1.0, spot.y)
	_steps(pl, 240)
	var feet_depth := hf.water_level - (pl.global_position.y - Player.CAPSULE_HALF_HEIGHT)
	assert_true(pl.swimming, "swimming")
	assert_near(feet_depth, PlayerPhysics.float_depth("water"), 0.2, "floats at its rest depth")
	assert_true(pl.camera.global_position.y > hf.water_level, "head above water")
	var y0 := pl.global_position.y
	pl.touch_jump_held = true
	_steps(pl, 30)
	pl.touch_jump_held = false
	assert_true(pl.global_position.y > y0 + 0.15, "Space swims up (%.2f)" % (pl.global_position.y - y0))
	_steps(pl, 180)
	pl.input_move = Vector2(0, 1)
	_steps(pl, 120)
	pl.input_move = Vector2.ZERO
	var hv := Vector2(pl.velocity.x, pl.velocity.z).length()
	assert_true(hv > 1.0 and hv <= pl.move_speed * Surfaces.SWIM_SPEED + 0.05, "swims at 0.45 of walking speed (%.2f)" % hv)
	w.queue_free()

func test_player_sinks_and_walks_on_the_methane_seabed() -> void:
	var w = await _fake("glacies")
	w.use_liquid = true
	var hf: HeightField = w.hf
	var spot := Vector2.INF
	for x in range(-700, 700, 9):
		for z in range(-700, 700, 9):
			var h := hf.height_at(x, z)
			if h < hf.water_level - 4.0 and PlayerPhysics.slope_deg(hf.normal_at(x, z)) < 10.0:
				spot = Vector2(x, z)
				break
		if spot != Vector2.INF:
			break
	assert_true(spot != Vector2.INF, "found a methane sea floor")
	var pl: Player = w.player
	pl.global_position = Vector3(spot.x, hf.water_level - 0.5, spot.y)
	_steps(pl, 300)
	assert_true(pl.sinking, "sank (depth %.1f)" % (hf.water_level - pl.global_position.y))
	assert_near(pl.global_position.y - Player.CAPSULE_HALF_HEIGHT, hf.height_at(pl.global_position.x, pl.global_position.z), 0.4, "on the bottom")
	pl.input_move = Vector2(0, 1)
	_steps(pl, 120)
	var hv := Vector2(pl.velocity.x, pl.velocity.z).length()
	assert_true(hv > 0.5 and hv <= pl.move_speed * PlayerPhysics.SEABED_SPEED * 1.16, "walks slowly on the bottom (%.2f)" % hv)
	w.queue_free()

# ------------------------------------------------------------------ never stuck
func test_no_endless_slide_on_gentle_ice() -> void:
	var w = await _fake("aether")
	var s := _find_slope(w.hf, 6.0, 12.0)
	assert_false(s.is_empty(), "found a gentle slope")
	w.force_surface = "ice"
	var pl: Player = w.player
	_put(w, s["p"])
	_steps(pl, 4)
	pl.velocity = Vector3(s["down"].x, 0, s["down"].y) * 8.0
	var start := pl.global_position
	_steps(pl, 60 * 12)
	var hv := Vector2(pl.velocity.x, pl.velocity.z).length()
	assert_true(hv < 0.3, "a slide on gentle ice dies out (%.2f m/s)" % hv)
	assert_true(start.distance_to(pl.global_position) < 70.0, "after a finite run (%.1f m)" % start.distance_to(pl.global_position))
	assert_false(pl.sliding, "not counted as a too-steep slide")
	w.queue_free()

func test_no_wall_climbing() -> void:
	var w = await _fake("aether")
	var s := _find_slope(w.hf, 40.0, 50.0)
	assert_false(s.is_empty(), "found a 40–50° slope")
	var pl: Player = w.player
	_put(w, s["p"])
	_face(pl, -s["down"])
	_steps(pl, 2)
	var y0 := pl.global_position.y
	pl.input_move = Vector2(0, 1)
	pl.touch_jump_held = true
	var top := y0
	for i in 240:
		pl._physics_process(DT)
		if pl.is_on_floor():
			top = maxf(top, pl.global_position.y)
	pl.input_move = Vector2.ZERO
	pl.touch_jump_held = false
	assert_true(top < y0 + 0.6, "running and jumping at a %.0f° slope gains no height (%.2f m)" % [s["deg"], top - y0])
	# ice: 20° is already too steep to climb
	var ice := _find_slope(w.hf, 19.0, 24.0)
	w.force_surface = "ice"
	_put(w, ice["p"])
	_face(pl, -ice["down"])
	_steps(pl, 2)
	y0 = pl.global_position.y
	pl.input_move = Vector2(0, 1)
	_steps(pl, 180)
	pl.input_move = Vector2.ZERO
	assert_true(pl.global_position.y < y0 + 0.3, "nor a 20° ice slope (%.2f m)" % (pl.global_position.y - y0))
	w.queue_free()

func test_slides_down_a_steep_slope_and_stops_below() -> void:
	var w = await _fake("aether")
	var s := _find_slope(w.hf, 38.0, 46.0)
	var pl: Player = w.player
	_put(w, s["p"])
	_steps(pl, 2)
	var y0 := pl.global_position.y
	_steps(pl, 90)
	assert_true(pl.global_position.y < y0 - 0.8, "a %.0f° rock slope slides you down (%.2f m)" % [s["deg"], y0 - pl.global_position.y])
	_steps(pl, 60 * 8)
	assert_true(Vector2(pl.velocity.x, pl.velocity.z).length() < 0.5, "and you come to rest on gentler ground")
	w.queue_free()

func test_no_flicker_on_a_slope_edge() -> void:
	var w = await _fake("aether")
	var s := _find_slope(w.hf, 34.0, 37.0)
	assert_false(s.is_empty(), "found a slope at the 35° edge")
	var pl: Player = w.player
	_put(w, s["p"])
	_steps(pl, 2)
	pl.steep_flips = 0
	var cam_y := []
	for i in 180:
		pl._physics_process(DT)
		cam_y.append(pl.global_position.y)
	assert_true(pl.steep_flips <= 2, "the too-steep state changes at most twice (%d)" % pl.steep_flips)
	var jitter := 0
	for i in range(2, cam_y.size()):
		if (cam_y[i] - cam_y[i - 1]) * (cam_y[i - 1] - cam_y[i - 2]) < -0.0004:
			jitter += 1
	assert_true(jitter <= 4, "no up-down jitter (%d reversals)" % jitter)
	w.queue_free()

## Spec §10.4: on every planet the cave mouth can be walked to from the landing and back, and
## nearly every place you can walk (or slide) into you can walk out of again.
func test_every_planet_walkable_to_its_cave_and_back() -> void:
	for id in Planets.ORDER:
		var lay: Dictionary = Layout.get_planet(id)
		if not lay.get("cave", {}).has("entrance"):
			continue
		var hf := HeightField.load_planet(id)
		var r := _reach(hf, Planets.get_planet(id), id, Layout.v2(lay["landing"]) + Vector2(0, 12), Layout.v2(lay["cave"]["entrance"]))
		assert_true(r["cave"], "%s: cave reachable on foot" % id)
		assert_true(r["back"], "%s: and the way back" % id)
		assert_true(r["trap"] < 0.004, "%s: hardly any pits you cannot leave (%.4f of the reachable land)" % [id, r["trap"]])

## Flood fill over the heightfield at 6 m: a step uphill is allowed when its slope is within the
## climb limit of the surface you stand on; downhill always.
func _reach(hf: HeightField, p: Dictionary, id: String, start: Vector2, goal: Vector2) -> Dictionary:
	var n := 257
	var step := 6.0
	var hh := PackedFloat32Array()
	hh.resize(n * n)
	var lim := PackedFloat32Array()
	lim.resize(n * n)
	for iz in n:
		for ix in n:
			var x := -768.0 + ix * step
			var z := -768.0 + iz * step
			var h := hf.height_at(x, z)
			hh[iz * n + ix] = h
			var surf := TerrainSurface.classify(p, id, hf.biome_at(x, z), h - hf.water_level, 1.0 - hf.normal_at(x, z).y)
			lim[iz * n + ix] = tan(deg_to_rad(PlayerPhysics.climb_limit(surf))) * step
	var wet := hf.water_level - 1.5
	# v4 integration: where the sea floats you (water, blackwater, acid) you swim at its surface,
	# so deep water is passable at sea level and you climb out where the shore allows
	var kind: String = p.get("liquid", {}).get("kind", "water")
	if PlayerPhysics.floats(kind) and kind != "lava":
		for i in n * n:
			if hh[i] < wet:
				hh[i] = hf.water_level
				lim[i] = 1e6
		wet = -1e9
	var fwd := _flood(hh, lim, n, _cell(start, n, step), wet, false)
	var back := _flood(hh, lim, n, _cell(start, n, step), wet, true)
	var gi := _cell(goal, n, step)
	var reach := 0
	var trap := 0
	for i in n * n:
		if fwd[i] == 1:
			reach += 1
			if back[i] == 0:
				trap += 1
	return {"cave": fwd[gi] == 1, "back": back[gi] == 1, "trap": float(trap) / maxf(1.0, float(reach))}

func _cell(p: Vector2, n: int, step: float) -> int:
	return clampi(int(round((p.y + 768.0) / step)), 0, n - 1) * n + clampi(int(round((p.x + 768.0) / step)), 0, n - 1)

func _flood(hh: PackedFloat32Array, lim: PackedFloat32Array, n: int, start: int, wet: float, reverse: bool) -> PackedByteArray:
	var seen := PackedByteArray()
	seen.resize(n * n)
	seen[start] = 1
	var q := PackedInt32Array([start])
	var head := 0
	while head < q.size():
		var c := q[head]
		head += 1
		var cx := c % n
		var cz := c / n
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = cx + d.x
			var nz: int = cz + d.y
			if nx < 0 or nz < 0 or nx >= n or nz >= n:
				continue
			var o := nz * n + nx
			if seen[o] == 1 or hh[o] < wet:
				continue
			# forward: step from c to o; reverse: o must be able to step to c
			var rise := (hh[o] - hh[c]) if not reverse else (hh[c] - hh[o])
			var from := c if not reverse else o
			if rise <= lim[from]:
				seen[o] = 1
				q.append(o)
	return seen

# ------------------------------------------------------------------ boulders
func test_boulder_momentum_damage_and_caps() -> void:
	assert_near(Boulder.mass_for(2.0) / Boulder.mass_for(1.0), 8.0, 0.001, "mass grows with the volume")
	var a := Boulder.hit(2000.0, 5.0)
	var b := Boulder.hit(4000.0, 5.0)
	var c := Boulder.hit(2000.0, 10.0)
	assert_near(b["dmg"], a["dmg"] * 2.0, 0.01, "twice the mass, twice the damage")
	assert_near(c["dmg"], a["dmg"] * 2.0, 0.01, "twice the speed, twice the damage")
	assert_eq(Boulder.hit(20000.0, 1.0)["dmg"], 0.0, "a slow nudge does not hurt")
	assert_near(Boulder.hit(1e6, 30.0)["dmg"], Boulder.MAX_DMG, 0.001, "damage capped")
	assert_true(Boulder.hit(1e6, 30.0)["push"] <= Boulder.MAX_PUSH, "push capped")
	assert_true(a["push"] < 5.0 and a["push"] > 3.0, "a 2 t boulder at 5 m/s shoves a 120 kg explorer at ~4.7 m/s (%.2f)" % a["push"])
	assert_eq(Boulder.cap("high"), 12, "12 boulders at once")
	assert_eq(Boulder.cap("low"), 6, "6 on phones")

func test_boulders_respect_the_cap_and_hit_the_explorer() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("aether")
	GameState.quality = "low"
	var pl: Player = w.player
	_put(w, Vector2(0, 12))
	var made := 0
	for i in 10:
		if Boulder.spawn(w, w, pl.global_position + Vector3(40 + i * 3, 30, 0), Vector3.ZERO, 0.6) != null:
			made += 1
	assert_eq(made, 6, "low quality: only 6 boulders")
	for b in tree.get_nodes_in_group(Boulder.GROUP):
		b.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	var suit := GameState.suit
	var bo := Boulder.spawn(w, w, pl.global_position + Vector3(4, 0.4, 0), Vector3(-9, 0, 0), 0.9)
	for i in 40:
		await tree.physics_frame
	assert_true(GameState.suit < suit, "a rolling boulder hurts (%.1f -> %.1f)" % [suit, GameState.suit])
	if is_instance_valid(bo):
		bo.queue_free()
	w.queue_free()

## Sunk in a methane sea on a seabed steeper than 35° you can still climb out (no slide underwater).
func test_never_trapped_on_a_steep_seabed() -> void:
	var w = await _fake("glacies")
	w.use_liquid = true
	var hf: HeightField = w.hf
	var spot := {}
	for r in range(200, 760, 6):
		for k in 64:
			var p := Vector2(cos(TAU * k / 64.0), sin(TAU * k / 64.0)) * r
			var h := hf.height_at(p.x, p.y)
			var n := hf.normal_at(p.x, p.y)
			var deg := PlayerPhysics.slope_deg(n)
			if h < hf.water_level - 3.0 and deg > 37.0 and deg < 50.0:
				spot = {"p": p, "down": PlayerPhysics.downhill(n)}
				break
		if not spot.is_empty():
			break
	assert_false(spot.is_empty(), "found a steep methane seabed")
	var pl: Player = w.player
	_put(w, spot["p"])
	_face(pl, -spot["down"])
	_steps(pl, 30)
	var y0 := pl.global_position.y
	pl.input_move = Vector2(0, 1)
	_steps(pl, 120)
	pl.input_move = Vector2.ZERO
	assert_false(pl.sliding, "no too-steep slide under the liquid")
	assert_true(pl.global_position.y > y0 + 0.5, "walking up the steep seabed works (%.2f m)" % (pl.global_position.y - y0))
	w.queue_free()
