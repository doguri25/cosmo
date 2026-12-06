extends "res://tests/test_case.gd"
## v4.6 §I: every gear effect measured in the system it acts on, at each level, and off when the gear
## is broken; and each use point wears its gear. (The tables themselves: test_items_v46.)

const Items = preload("res://data/items.gd")
const Hazards = preload("res://data/hazards.gd")
const Species = preload("res://data/species.gd")
const DT := 1.0 / 60.0

## A world that says whether the explorer is inside the pod's shield (HazardDirector reads it).
class PodWorld extends "res://tests/fake_world.gd":
	var pod_in := false
	var pod_ring := false   # in the ring only the shield extension covers (beyond the pod's own 8 m)
	func player_shelter_at(_p: Vector3) -> bool:
		return pod_in
	func in_pod_shelter(_p: Vector3) -> bool:
		return pod_in
	func in_pod_ring(_p: Vector3) -> bool:
		return pod_in and pod_ring
	func refresh_creature_labels(_sid: String) -> void:
		pass

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

## Runs `check` with the item at every level, then broken; `none` is what the system does without it.
func _levels(id: String) -> Array:
	return Items.by_id(id)["levels"]

func _fake(id: String, script: String = "res://tests/fake_world.gd") -> Node:
	var w = load(script).new() if script.begins_with("res://") else PodWorld.new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

func _steps(pl: Player, n: int) -> void:
	for i in n:
		pl._physics_process(DT)

# ------------------------------------------------------------------ air
func test_o2_tank_cuts_the_drain_per_level() -> void:
	for lv in range(0, 6):
		if lv > 0:
			GameState.set_item("o2_tank_2", lv)
		GameState.oxygen = 100.0
		GameState.apply_damage(0.0, 10.0)
		assert_near(100.0 - GameState.oxygen, 10.0 * Items.value("o2_tank_2", lv), 0.0001, "O₂ drain at Lv%d" % lv)
	GameState.set_item("o2_tank_2", 5, 0.0)
	GameState.oxygen = 100.0
	GameState.apply_damage(0.0, 10.0)
	assert_near(100.0 - GameState.oxygen, 10.0, 0.0001, "broken: the full drain")

func test_dive_kit_saves_air_under_water_and_swims_faster() -> void:
	var base: float = PlanetLiquid.effects("water", 3.0, true)["o2"]
	assert_near(base, PlanetLiquid.DROWN_O2, 0.0001, "the head under water drowns at the base rate")
	for lv in range(1, 6):
		GameState.set_item("dive_kit", lv)
		assert_near(PlanetLiquid.effects("water", 3.0, true)["o2"], base * _levels("dive_kit")[lv - 1], 0.0001, "under water at Lv%d" % lv)
		assert_near(PlanetLiquid.drown_o2(), PlanetLiquid.DROWN_O2 * _levels("dive_kit")[lv - 1], 0.0001, "the rivers' drowning at Lv%d" % lv)
	GameState.set_item("dive_kit", 5, 0.0)
	assert_near(PlanetLiquid.effects("water", 3.0, true)["o2"], base, 0.0001, "broken: the full drain")
	# swimming speed: the real player in the sea
	var speeds := []
	for lv in [0, 3, 5]:
		GameState.reset()
		if lv > 0:
			GameState.set_item("dive_kit", lv)
		var w = await _fake("abyssia")
		w.use_liquid = true
		var pl: Player = w.player
		var hf: HeightField = w.hf
		var spot := _deep_water(hf)
		pl.global_position = Vector3(spot.x, hf.water_level - 0.3, spot.y)
		_steps(pl, 120)
		pl.input_move = Vector2(0, 1)
		_steps(pl, 150)
		speeds.append(Vector2(pl.velocity.x, pl.velocity.z).length())
		if lv == 5:
			var d0 := GameState.durability("dive_kit")
			pl.input_move = Vector2.ZERO
			pl.set_look(0.0, -1.2)   # head down: keep the helmet under while it dives
			pl.input_move = Vector2(0, 1)
			var under := 0.0
			for i in 240:
				pl._physics_process(DT)
				if pl.head_under():
					under += DT
			assert_true(under > 1.0, "the helmet went under (%.1f s)" % under)
			assert_near(d0 - GameState.durability("dive_kit"), under / 20.0 * 0.7, 0.01, "wears 1 % per 20 s under water (Lv5: 0.7 ×)")
		w.queue_free()
		await tree.process_frame
	assert_near(speeds[1] / speeds[0], 1.15, 0.03, "Lv3 swims +15 %% (%.2f → %.2f)" % [speeds[0], speeds[1]])
	assert_near(speeds[2] / speeds[0], 1.25, 0.03, "Lv5 swims +25 %% (%.2f → %.2f)" % [speeds[0], speeds[2]])

func _deep_water(hf: HeightField) -> Vector2:
	for x in range(-600, 600, 11):
		for z in range(-600, 600, 11):
			if hf.height_at(x, z) < hf.water_level - 8.0 and hf.height_at(x + 20, z) < hf.water_level - 8.0 and hf.height_at(x, z + 20) < hf.water_level - 8.0:
				return Vector2(x, z)
	return Vector2.ZERO

# ------------------------------------------------------------------ tools
func test_scanner_chip_rate_and_lens_range_per_level() -> void:
	var t := ExplorerTools.new()
	var base_rate := t.rate("scanner")
	for lv in range(1, 6):
		GameState.set_item("quantum_scan", lv)
		GameState.set_item("scan_lens", lv)
		assert_near(t.rate("scanner"), base_rate * _levels("quantum_scan")[lv - 1], 0.0001, "scan rate at Lv%d" % lv)
		assert_near(t.range_of("scanner"), _levels("scan_lens")[lv - 1], 0.0001, "scan range at Lv%d" % lv)
	GameState.set_item("quantum_scan", 5, 0.0)
	GameState.set_item("scan_lens", 5, 0.0)
	assert_near(t.rate("scanner"), base_rate, 0.0001, "broken chip: base rate")
	assert_near(t.range_of("scanner"), 30.0, 0.0001, "broken lens: 30 m")
	t.free()

func test_capture_core_rate_coil_range_and_laser_per_level() -> void:
	var t := ExplorerTools.new()
	var cap := t.rate("capture")
	var laser := t.rate("laser")
	for lv in range(1, 6):
		GameState.set_item("stasis_amp", lv)
		GameState.set_item("capture_coil", lv)
		GameState.set_item("plasma_core", lv)
		assert_near(t.rate("capture"), cap * _levels("stasis_amp")[lv - 1], 0.0001, "capture rate at Lv%d" % lv)
		assert_near(t.range_of("capture"), _levels("capture_coil")[lv - 1], 0.0001, "capture range at Lv%d" % lv)
		assert_near(t.rate("laser"), laser * _levels("plasma_core")[lv - 1], 0.0001, "laser power at Lv%d" % lv)
	for id in ["stasis_amp", "capture_coil", "plasma_core"]:
		GameState.set_item(id, 5, 0.0)
	assert_near(t.rate("capture"), cap, 0.0001, "broken core")
	assert_near(t.range_of("capture"), 16.0, 0.0001, "broken coil")
	assert_near(t.rate("laser"), laser, 0.0001, "broken laser")
	t.free()

func _creature(w: Node, sid: String, dist: float) -> Creature:
	var c := Creature.new()
	c.player = w.player
	w.add_child(c)
	var p: Vector3 = w.player.global_position
	c.setup(Species.by_id(sid), Vector3(p.x, w.hf.height_at(p.x, p.z - dist), p.z - dist), w.hf, w.hf.water_level, 0.0)
	w.creatures.append(c)
	return c

## The lens is what the scanner really reaches with: a creature 40 m off is out of reach without it.
func test_the_lens_reaches_a_far_creature_and_scans_wear_the_gear() -> void:
	var w = await _fake("aether", "pod")
	w.place_player(0, 12)
	for i in 5:
		await tree.physics_frame
	var c := _creature(w, "nebula_spire", 40.0)
	w.player.set_look(0.0, 0.0)
	var t := ExplorerTools.new()
	t.world = w
	w.add_child(t)
	await tree.physics_frame
	await tree.physics_frame
	assert_true(t._find_target() == null, "40 m is out of the bare scanner's 30 m")
	GameState.set_item("scan_lens", 5)
	assert_true(t._find_target() == c, "the Lv5 lens (45 m) reaches it")
	GameState.set_item("scan_lens", 5, 0.0)
	assert_true(t._find_target() == null, "a broken lens does not")
	GameState.set_item("scan_lens", 1)
	GameState.set_item("quantum_scan", 1)
	GameState.set_item("stasis_amp", 1)
	GameState.set_item("capture_coil", 1)
	var done := false
	for i in 400:
		done = t.apply_tool_to("scanner", c, 0.1) or done
		if done:
			break
	assert_true(done, "scanned")
	assert_near(GameState.durability("quantum_scan"), 98.0, 0.001, "a scan wears the chip 2 %")
	assert_near(GameState.durability("scan_lens"), 99.0, 0.001, "and the lens 1 %")
	var c2 := _creature(w, "helio_lotus", 6.0)
	done = false
	for i in 400:
		done = t.apply_tool_to("capture", c2, 0.1) or done
		if done:
			break
	assert_true(done, "captured")
	assert_near(GameState.durability("stasis_amp"), 97.0, 0.001, "a capture wears the core 3 %")
	assert_near(GameState.durability("capture_coil"), 98.0, 0.001, "and the coil 2 %")
	GameState.set_item("plasma_core", 1)
	t._wear_tools(3.0, true)
	assert_near(GameState.durability("plasma_core"), 99.0, 0.001, "3 s of firing wears the laser 1 %")
	t._wear_tools(3.0, false)
	assert_near(GameState.durability("plasma_core"), 99.0, 0.001, "not firing: no wear")
	w.queue_free()

# ------------------------------------------------------------------ falls
func test_shock_legs_raise_the_safe_speed_and_cut_fall_damage() -> void:
	assert_near(Player.safe_fall_speed(), Player.FALL_SAFE_SPEED, 0.0001, "15 m/s bare")
	assert_near(Player.fall_damage(30.0), (30.0 - 15.0) * 3.0, 0.0001, "the v4.5 fall damage bare")
	for lv in range(1, 6):
		GameState.set_item("shock_legs", lv)
		var safe: float = _levels("shock_legs")[lv - 1]
		var cut: float = Items.by_id("shock_legs")["sub"]["fall"]["levels"][lv - 1]
		assert_near(Player.safe_fall_speed(), safe, 0.0001, "safe speed at Lv%d" % lv)
		assert_near(Player.fall_damage(30.0), (30.0 - safe) * 3.0 * cut, 0.0001, "fall damage at Lv%d" % lv)
		assert_near(Player.fall_damage(safe - 0.5), 0.0, 0.0001, "no damage under the safe speed at Lv%d" % lv)
	GameState.set_item("shock_legs", 5, 0.0)
	assert_near(Player.fall_damage(30.0), 45.0, 0.0001, "broken: the bare damage")
	# a hard landing: the damage, and 3 % of wear (Lv1) for each landing above 15 m/s
	GameState.set_item("shock_legs", 1)
	GameState.suit = 100.0
	var dmg := Player.hard_landing(25.0)
	assert_near(dmg, (25.0 - 17.0) * 3.0 * 0.85, 0.0001, "the landing's damage")
	assert_near(GameState.suit, 100.0 - dmg, 0.0001, "taken by the suit")
	assert_near(GameState.durability("shock_legs"), 97.0, 0.0001, "a hard landing wears the legs 3 %")
	Player.hard_landing(16.0)
	assert_near(GameState.durability("shock_legs"), 94.0, 0.0001, "a landing the legs made safe wears them too")

func test_both_worlds_land_through_the_legs() -> void:
	GameState.set_item("shock_legs", 5)
	var pw = load("res://scripts/world/planet_world.gd").new()
	pw._on_landed_hard(25.0)
	assert_near(GameState.suit, 100.0, 0.0001, "the surface: 25 m/s is safe with Lv5 legs")
	pw.free()
	var src := FileAccess.get_file_as_string("res://scripts/cave/cave_world.gd")
	assert_true(src.contains("Player.hard_landing"), "the cave lands through the legs too")
	assert_false(src.contains("Player.FALL_SAFE_SPEED) * 3.0"), "no fall rule of its own")

# ------------------------------------------------------------------ resistances
func test_resist_suits_through_the_hazard_director() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("solaris"), [])
	hd.event("solar_flare").force_active()
	var base: float = hd.exposure(Vector3.ZERO, false)["suit"]
	assert_true(base > 0.0, "the flare burns")
	for lv in range(1, 6):
		GameState.set_item("rad_shield", lv)
		assert_near(hd.exposure(Vector3.ZERO, false)["suit"], base * _levels("rad_shield")[lv - 1], 0.0001, "rad shield Lv%d" % lv)
	GameState.set_item("rad_shield", 5, 0.0)
	assert_near(hd.exposure(Vector3.ZERO, false)["suit"], base, 0.0001, "broken: the full burn")
	# wear: 1 % for every 2 s it cuts damage, while it does
	GameState.set_item("rad_shield", 1)
	hd.exposure(Vector3.ZERO, false)
	GameState.tick_gear(1.0)
	assert_near(GameState.durability("rad_shield"), 99.5, 0.0001, "1 s of cutting a flare: 0.5 %")
	await tree.process_frame
	await tree.process_frame
	GameState.tick_gear(1.0)
	assert_near(GameState.durability("rad_shield"), 99.5, 0.0001, "no wear once it stops cutting")
	hd.free()
	# a single blow counts as 2 s
	GameState.set_item("heat_coat", 1)
	assert_near(GameState.resist_factor("heat", true), 0.8, 0.0001, "the blow is cut")
	assert_near(GameState.durability("heat_coat"), 99.0, 0.0001, "a blow wears 1 %")

func test_resist_suits_in_rivers_and_seas() -> void:
	var r := River.new()
	r.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, "lava")
	var p := Vector3(0, 3.5, 50)
	var base: float = r.effects(p)["suit"]
	var sea: float = PlanetLiquid.effects("lava", 2.0, false)["suit"]
	var cold: float = PlanetLiquid.effects("methane", 2.0, false)["suit"]
	for lv in range(1, 6):
		GameState.set_item("heat_coat", lv)
		GameState.set_item("cold_heater", lv)
		var f: float = _levels("heat_coat")[lv - 1]
		assert_near(r.effects(p)["suit"], base * f, 0.001, "lava river Lv%d" % lv)
		assert_near(PlanetLiquid.effects("lava", 2.0, false)["suit"], sea * f, 0.001, "lava sea Lv%d" % lv)
		assert_near(PlanetLiquid.effects("methane", 2.0, false)["suit"], cold * f, 0.001, "methane sea Lv%d" % lv)
	GameState.set_item("heat_coat", 5, 0.0)
	assert_near(r.effects(p)["suit"], base, 0.001, "broken coat: the full river")
	assert_near(PlanetLiquid.effects("lava", 2.0, false)["suit"], sea, 0.001, "broken coat: the full sea")
	r.free()

func test_jet_boots_hold_against_currents_per_level() -> void:
	var flood := River.new()
	flood.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, "flashflood")
	flood.surge = 1.0
	var tidal := River.new()
	tidal.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, "acid")
	var p := Vector3(0, 3.5, 50)
	var fpush: float = (flood.effects(p)["push"] as Vector3).length()
	var tpush: float = (tidal.effects(p)["push"] as Vector3).length()
	assert_true(fpush > 0.0 and tpush > 0.0, "both push (a flood's surge, an acid stream's current)")
	var sub: Dictionary = Items.by_id("jet_boots")["sub"]
	for lv in range(1, 6):
		GameState.set_item("jet_boots", lv)
		assert_near((flood.effects(p)["push"] as Vector3).length(), fpush * sub["resist"]["levels"][lv - 1], 0.001, "a push river Lv%d" % lv)
		assert_near((tidal.effects(p)["push"] as Vector3).length(), tpush * sub["current"]["levels"][lv - 1], 0.001, "another current Lv%d" % lv)
	GameState.set_item("jet_boots", 4, 0.0)
	assert_near((tidal.effects(p)["push"] as Vector3).length(), tpush, 0.001, "broken boots: the full current")
	flood.free(); tidal.free()

func test_armour_plate_cuts_every_suit_damage() -> void:
	for lv in range(1, 6):
		GameState.set_item("armor_plate", lv)
		GameState.suit = 100.0
		GameState.apply_damage(10.0, 0.0)
		assert_near(100.0 - GameState.suit, 10.0 * _levels("armor_plate")[lv - 1], 0.0001, "armour Lv%d" % lv)
	GameState.role_id = "engineer"
	GameState.set_item("armor_plate", 5)
	GameState.suit = 100.0
	GameState.apply_damage(10.0, 0.0)
	assert_near(100.0 - GameState.suit, 10.0 * 0.75 * 0.7, 0.0001, "after the mechanic's own −25 %")
	GameState.role_id = "researcher"
	GameState.set_item("armor_plate", 1)
	GameState.suit = 100.0
	GameState.apply_damage(80.0, 0.0)
	assert_near(GameState.durability("armor_plate"), 100.0 - 80.0 * 0.06 / 8.0, 0.0001, "1 % per 8 damage stopped")
	GameState.set_item("armor_plate", 5, 0.0)
	GameState.suit = 100.0
	GameState.apply_damage(10.0, 0.0)
	assert_near(100.0 - GameState.suit, 10.0, 0.0001, "broken: the full damage")

# ------------------------------------------------------------------ the suit mends
func test_nano_mend_heals_after_five_quiet_seconds() -> void:
	for lv in range(1, 6):
		GameState.reset()
		GameState.set_item("nano_mend", lv)
		GameState.apply_damage(20.0, 0.0)
		GameState.tick_gear(4.9)
		assert_near(GameState.suit, 80.0, 0.0001, "nothing in the first 5 s (Lv%d)" % lv)
		GameState.tick_gear(1.0)
		assert_near(GameState.suit, 80.0 + _levels("nano_mend")[lv - 1], 0.0001, "then +%.2f a second (Lv%d)" % [_levels("nano_mend")[lv - 1], lv])
	GameState.reset()
	GameState.set_item("nano_mend", 1)
	GameState.apply_damage(20.0, 0.0)
	GameState.tick_gear(6.0)
	GameState.apply_damage(1.0, 0.0)
	var s := GameState.suit
	GameState.tick_gear(2.0)
	assert_near(GameState.suit, s, 0.0001, "a new hit restarts the wait")
	GameState.tick_gear(25.0)
	assert_near(GameState.durability("nano_mend"), 100.0 - (GameState.suit - 79.0) / 5.0, 0.001, "1 % per 5 suit mended")
	GameState.menu_open = true
	var s2 := GameState.suit
	GameState.tick_gear(10.0)
	assert_near(GameState.suit, s2, 0.0001, "nothing behind a menu")
	GameState.menu_open = false
	GameState.set_item("nano_mend", 5, 0.0)
	GameState.tick_gear(10.0)
	assert_near(GameState.suit, s2, 0.0001, "broken: no mending")

# ------------------------------------------------------------------ moving
func _flat(hf: HeightField) -> Vector2:
	for r in range(20, 600, 7):
		for k in 24:
			var a := TAU * k / 24.0
			var p := Vector2(cos(a), sin(a)) * r
			var ok := hf.height_at(p.x, p.y) > hf.water_level + 2.0
			for q in [Vector2(0, 0), Vector2(0, -12), Vector2(0, -24), Vector2(4, -12), Vector2(-4, -12)]:
				ok = ok and PlayerPhysics.slope_deg(hf.normal_at(p.x + q.x, p.y + q.y)) < 3.0
			if ok:
				return p
	return Vector2.ZERO

func _run(lv: int) -> Array:
	GameState.reset()
	if lv > 0:
		GameState.set_item("jet_boots", lv)
	var w = await _fake("aether")
	w.force_surface = "rock"
	var spot := _flat(w.hf)
	var pl: Player = w.player
	w.place_player(spot.x, spot.y)
	pl.set_look(0.0, 0.0)
	_steps(pl, 20)
	var start := pl.global_position
	pl.input_move = Vector2(0, 1)
	_steps(pl, 90)
	var hv := Vector2(pl.velocity.x, pl.velocity.z).length()
	var dist := Vector2(pl.global_position.x - start.x, pl.global_position.z - start.z).length()
	pl.input_move = Vector2.ZERO
	_steps(pl, 60)
	pl.touch_jump_held = true
	pl._physics_process(DT)
	var vy := pl.velocity.y
	pl.touch_jump_held = false
	w.queue_free()
	await tree.process_frame
	return [hv, vy, dist, GameState.durability("jet_boots")]

func test_jet_boots_walk_faster_and_jump_higher_and_wear_by_distance() -> void:
	var bare := await _run(0)
	var lv2 := await _run(2)
	var lv5 := await _run(5)
	assert_near(lv2[0] / bare[0], 1.15, 0.02, "Lv2 walks +15 %% (%.2f → %.2f m/s)" % [bare[0], lv2[0]])
	assert_near(lv5[0] / bare[0], 1.35, 0.02, "Lv5 walks +35 %% (%.2f → %.2f m/s)" % [bare[0], lv5[0]])
	assert_near(lv2[1] / bare[1], 1.12, 0.02, "Lv2 jumps ×1.12")
	assert_near(lv5[1] / bare[1], 1.3, 0.02, "Lv5 jumps ×1.3")
	assert_near(100.0 - lv2[3], lv2[2] / 150.0 * Items.wear_level_factor(2), 0.02, "1 %% per 150 m (walked %.1f m)" % lv2[2])
	GameState.set_item("jet_boots", 5, 0.0)
	var pl := Player.new()
	assert_near(pl.speed_factor(), 1.0, 0.0001, "broken boots: the bare speed")
	pl.free()

func test_rocket_suit_thrust_per_level() -> void:
	var rs := RocketSuit.new()
	assert_false(RocketSuit.enabled(), "no suit, no thrust")
	for lv in range(1, 6):
		GameState.set_item("rocket_suit", lv)
		rs.fuel = RocketSuit.FUEL_MAX
		rs.step(0.2, true, false)   # armed after ARM_TIME in the air
		assert_near(rs.step(DT, true, false), RocketSuit.THRUST * _levels("rocket_suit")[lv - 1], 0.0001, "thrust at Lv%d" % lv)
		rs.step(DT, false, true)
	GameState.set_item("rocket_suit", 1)
	rs.step(DT, false, true)
	rs.step(0.2, true, false)
	var d0 := GameState.durability("rocket_suit")
	rs.step(2.0, true, false)
	assert_near(d0 - GameState.durability("rocket_suit"), 1.0, 0.0001, "1 % per 2 s of thrust")
	GameState.set_item("rocket_suit", 5, 0.0)
	assert_false(RocketSuit.enabled(), "a broken suit does not fire")
	assert_near(rs.step(DT, true, false), 0.0, 0.0001, "no thrust")
	rs.free()

# ------------------------------------------------------------------ the pod, the warp, the radar, the lab
func test_pod_shelter_radius_per_level() -> void:
	var pw = load("res://scripts/world/planet_world.gd").new()
	pw._pod_pos = Vector3.ZERO
	var radii := [8.0] + _levels("pod_shield")
	for lv in range(0, 6):
		if lv > 0:
			GameState.set_item("pod_shield", lv)
		var r: float = radii[lv]
		assert_true(pw.player_shelter_at(Vector3(r - 0.1, 0, 0)), "inside %.0f m at Lv%d" % [r, lv])
		assert_false(pw.player_shelter_at(Vector3(r + 0.1, 0, 0)), "outside %.0f m at Lv%d" % [r, lv])
		assert_eq(pw.in_pod_shelter(Vector3(r - 0.1, 0, 0)), true, "the pod's own cover at Lv%d" % lv)
	GameState.set_item("pod_shield", 5, 0.0)
	assert_false(pw.player_shelter_at(Vector3(9.0, 0, 0)), "broken: back to 8 m")
	pw.free()

func test_sheltering_at_the_pod_in_a_hazard_wears_the_shield() -> void:
	GameState.set_item("pod_shield", 1)
	var w = await _fake("solaris", "pod")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	hd.set_process(false)
	w.pod_in = true
	w.pod_ring = true
	hd._process(0.1)
	assert_near(GameState.durability("pod_shield"), 100.0, 0.0001, "no hazard: no wear")
	w.pod_in = false
	hd._process(0.1)
	var flare: HazardEvent = hd.event("solar_flare")
	flare.force_active()
	w.pod_in = true
	w.pod_ring = false
	hd._process(0.1)
	assert_near(GameState.durability("pod_shield"), 100.0, 0.0001, "inside the pod's own 8 m the extension is not used")
	w.pod_ring = true
	hd._process(0.1)
	hd._process(0.1)
	assert_near(GameState.durability("pod_shield"), 96.0, 0.0001, "taking shelter in the extension in a flare: 4 %")
	for i in 5:   # stepping in and out at the shield's edge in the same flare
		w.pod_in = false
		hd._process(0.1)
		w.pod_in = true
		hd._process(0.1)
	assert_near(GameState.durability("pod_shield"), 96.0, 0.0001, "once a hazard, however often the explorer crosses the edge")
	flare.state = HazardEvent.IDLE
	hd._process(0.1)
	flare.force_active()
	hd._process(0.1)
	assert_near(GameState.durability("pod_shield"), 92.0, 0.0001, "the next hazard: 4 % again")
	w.queue_free()

func test_warp_drive_shortens_both_flights_and_a_warp_wears_it() -> void:
	assert_near(Travel.duration(), 4.0, 0.0001, "bare warp")
	assert_near(Travel.duration(true), Travel.SHORT_FLIGHT, 0.0001, "bare short flight")
	for lv in range(1, 6):
		GameState.set_item("warp_mk2", lv)
		assert_near(Travel.duration(), 4.0 * _levels("warp_mk2")[lv - 1], 0.0001, "warp at Lv%d" % lv)
		assert_near(Travel.duration(true), Travel.SHORT_FLIGHT * _levels("warp_mk2")[lv - 1], 0.0001, "short flight at Lv%d" % lv)
	GameState.set_item("warp_mk2", 1)
	Travel.leaving("aether")
	assert_near(GameState.durability("warp_mk2"), 95.0, 0.0001, "a warp wears the drive 5 %")
	Travel.leaving(GameState.current_planet)
	assert_near(GameState.durability("warp_mk2"), 95.0, 0.0001, "a short flight does not")
	GameState.set_item("warp_mk2", 5, 0.0)
	assert_near(Travel.duration(), 4.0, 0.0001, "broken: the bare warp")

func test_radar_range_and_warning_per_level() -> void:
	var mm = load("res://scripts/ui/minimap.gd").new()
	var base: float = mm.range_m
	assert_near(mm.radar_range(), base, 0.0001, "bare radar")
	assert_near(HazardDirector.warning_lead(10.0), 0.0, 0.0001, "no early warning bare")
	for lv in range(1, 6):
		GameState.set_item("exp_radar", lv)
		var f: float = _levels("exp_radar")[lv - 1]
		assert_near(mm.radar_range(), base * f, 0.0001, "radar range Lv%d" % lv)
		assert_near(HazardDirector.warning_lead(10.0), 5.0 * (f - 1.0), 0.0001, "earlier warning Lv%d (Lv4 = the old 5 s)" % lv)
	GameState.set_item("exp_radar", 5, 0.0)
	assert_near(mm.radar_range(), base, 0.0001, "broken: the bare range")
	assert_near(HazardDirector.warning_lead(10.0), 0.0, 0.0001, "broken: no early warning")
	mm.free()

func test_analysis_reward_per_level_and_wear() -> void:
	var cr := []
	for lv in range(0, 6):
		GameState.reset()
		GameState.claimed["ch1_ready"] = true   # (owning gear finishes the first chapter: keep its reward out)
		if lv > 0:
			GameState.set_item("field_analyzer", lv)
		GameState.captured = ["volt_mantis", "helio_lotus"]
		var c0 := GameState.credits
		Shop.analyze_all()
		cr.append(GameState.credits - c0)
		if lv > 0:
			# (v4.7 B2: by the specimens analysed — two here)
			assert_near(GameState.durability("field_analyzer"), 100.0 - 2.0 * 2.0 * Items.wear_level_factor(lv), 0.0001, "two specimens wear it 2 × 2 %% × the level factor (Lv%d)" % lv)
	var raw := int(Species.by_id("volt_mantis")["value_cr"]) + int(Species.by_id("helio_lotus")["value_cr"])
	assert_eq(cr[0], raw, "bare: the species' value")
	for lv in range(1, 6):
		assert_near(float(cr[lv]), raw * _levels("field_analyzer")[lv - 1], 1.0, "reward at Lv%d" % lv)
	GameState.reset()
	GameState.claimed["ch1_ready"] = true
	GameState.set_item("field_analyzer", 5, 0.0)
	GameState.captured = ["volt_mantis", "helio_lotus"]
	var c1 := GameState.credits
	Shop.analyze_all()
	assert_eq(GameState.credits - c1, raw, "broken: no bonus")

## A landing on a planet wears the radar 2 %; on the hub it does not. Outside the pod on an airless
## planet the O₂ tank wears 1 % in 30 s.
func test_landing_wears_the_radar_and_the_air_wears_the_tank() -> void:
	GameState.set_item("exp_radar", 1)
	GameState.set_item("o2_tank_2", 1)
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("solaris")
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "a landing: 2 %")
	var far: Vector3 = w.pod_position() + Vector3(60, 0, 60)
	w.player.global_position = Vector3(far.x, w.hf.height_at(far.x, far.z) + 2.0, far.z)
	w._drain_air(30.0)
	assert_near(GameState.durability("o2_tank_2"), 99.0, 0.0001, "30 s of thin air: 1 %")
	w.player.global_position = w.pod_position() + Vector3(1, 1, 0)
	w._drain_air(30.0)
	assert_near(GameState.durability("o2_tank_2"), 99.0, 0.0001, "in the pod's shelter the tank rests")
	w.queue_free()
	await tree.process_frame
	var hub = load("res://scripts/world/planet_world.gd").new()
	hub.headless_fast = true
	tree.root.add_child(hub)
	await tree.process_frame
	await hub.load_planet("novaterra")
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "the hub is no landing for the radar")
	hub.queue_free()

## Review (v4.6): the science card's worked example quotes the rocket suit's TWR at 1 G; with levels it
## names the level it quotes, and the Lv1 suit's (which the HUD shows a new explorer).
func test_rocket_card_quotes_the_levelled_suit() -> void:
	var text: String = load("res://data/education.gd").CONCEPTS.filter(func(c): return c["id"] == "rocket")[0]["text"]["high"]
	for lv in [1, 4]:
		GameState.set_item("rocket_suit", lv)
		var twr := RocketSuit.twr(22.0)
		assert_true(text.contains("Lv%d" % lv) and text.contains("%.2f" % twr), "Lv%d: TWR %.2f quoted (%s)" % [lv, twr, text])
