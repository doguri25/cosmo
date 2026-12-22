extends "res://tests/test_case.gd"
## v4.8 bug hunt (spec v4.8 §B), one test per bug a player could see: hazards, tools, rewards, caves.
## Each says what the player saw before the fix.

const CaveWorld = preload("res://scripts/cave/cave_world.gd")
const Hazards = preload("res://data/hazards.gd")

var _notes: Array = []

func before_each(_t) -> void:
	GameState.reset()
	_notes = []
	if not Events.toast.is_connected(_hear):
		Events.toast.connect(_hear)

func after_each(_t) -> void:
	if Events.toast.is_connected(_hear):
		Events.toast.disconnect(_hear)
	GameState.reset()

func _hear(text: String) -> void:
	_notes.append(text)

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

func _director(w: Node) -> HazardDirector:
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	return hd

func _cave(id: String) -> Node:
	var cw = CaveWorld.new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build(id)
	return cw

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ hazard forces and the frame rate
## The frames as the engine runs them at `fps`: physics steps at 60 Hz between process frames. Returns what
## the explorer's own physics step got on average: the push (m/s) and the slow factor.
func _drive(hd: HazardDirector, pl: Player, fps: float, sec: float) -> Dictionary:
	var push := Vector3.ZERO
	var slow := 0.0
	var steps := 0
	var acc := 0.0
	for f in int(sec * fps):
		acc += 1.0 / fps
		while acc >= 1.0 / 60.0 - 0.0001:
			acc -= 1.0 / 60.0
			if hd.has_method("_physics_process"):
				hd.call("_physics_process", 1.0 / 60.0)
			push += pl._push
			slow += pl.slow_factor
			steps += 1
			pl._push = Vector3.ZERO   # what Player._physics_process does after its move
			pl.slow_factor = 1.0
		hd._process(1.0 / fps)
	return {"push": push / maxf(steps, 1), "slow": slow / maxf(steps, 1)}

## The terminator wind (8 m/s) blew 19 m/s on a 144 Hz screen and 4 m/s at 30 fps: the push was given once a
## drawn frame, but the explorer uses it up once a physics step.
func test_wind_blows_the_same_at_any_frame_rate() -> void:
	var w = await _fake("terminus")
	w.player.set_physics_process(false)
	var hd := _director(w)
	hd.set_process(false)
	hd.set_physics_process(false)
	for fps in [20.0, 60.0, 144.0]:
		hd.events["terminator_wind"].force_active()
		for i in 40:   # past the event's soft start
			hd._process(0.1)
		w.player._push = Vector3.ZERO
		var got := _drive(hd, w.player, fps, 3.0)
		assert_near((got["push"] as Vector3).length(), 8.0, 1.0, "the 8 m/s wind at %d fps" % int(fps))
	await _free(w)

## Quicksand hardly slowed anyone on a slow school tablet: one physics step in three.
func test_quicksand_slows_the_same_at_any_frame_rate() -> void:
	var w = await _fake("solaris")
	w.player.set_physics_process(false)
	var hd := _director(w)
	hd.set_process(false)
	hd.set_physics_process(false)
	var z: Dictionary = w.layout["hazard_zones"].filter(func(q): return q["type"] == "quicksand")[0]
	w.place_player(z["c"][0], z["c"][1])
	for fps in [20.0, 60.0, 144.0]:
		w.player.slow_factor = 1.0
		hd._process(0.01)
		var got := _drive(hd, w.player, fps, 2.0)
		assert_near(got["slow"], 0.35, 0.05, "quicksand's slowing at %d fps" % int(fps))
	await _free(w)

## The tsunami's current and backwash carried the explorer 2.4 times as far at 144 fps, half as far at 30.
func test_tsunami_current_is_the_same_at_any_frame_rate() -> void:
	var w = await _fake("aether")
	w.player.set_physics_process(false)
	var hd := _director(w)
	hd.set_process(false)
	hd.set_physics_process(false)
	var ts: Disaster = hd.disaster("aether_tsunami")
	var got := {}
	for fps in [20.0, 60.0, 144.0]:
		hd.events["aether_tsunami"].force_active()
		w.player.global_position = Vector3(0, w.base_water_level - 6.0, 0)
		w.player._push = Vector3.ZERO
		for i in 400:
			hd._process(0.1)
			w.player._push = Vector3.ZERO
			if ts.arrived:
				break
		assert_true(ts.arrived, "the wave arrived")
		got[fps] = (_drive(hd, w.player, fps, 1.0)["push"] as Vector3).length()
	assert_true(got[60.0] > 1.0, "the current carries a swimmer (%.1f m/s)" % got[60.0])
	assert_near(got[20.0], got[60.0], got[60.0] * 0.15, "current at 20 fps")
	assert_near(got[144.0], got[60.0], got[60.0] * 0.15, "current at 144 fps")
	await _free(w)

# ------------------------------------------------------------------ cave hazards
## Thalassia's sea cave: "밀물이 동굴로 밀려듭니다", the air ran out in the pool rooms, but the water stayed a
## puddle on the floor — only Aether's flood moved the water.
func test_the_tide_rises_in_every_sea_cave() -> void:
	for pair in [["aether", "cave_flood"], ["thalassia", "sea_cave_surge"]]:
		var cw = await _cave(pair[0])
		var hd: HazardDirector = cw.hazards
		var pools := tree.get_nodes_in_group("flood_plane")
		assert_true(not pools.is_empty(), pair[0] + ": a tide pool room")
		if not pools.is_empty():
			var y0: float = pools[0].position.y
			hd.events[pair[1]].force_active()
			for i in 60:
				hd._process(0.1)
			assert_true(pools[0].position.y > y0 + 0.8, "%s: the water rises (%.2f m)" % [pair[0], pools[0].position.y - y0])
		await _free(cw)

## Icicles in Terminus's cave and impact glass in Meteora's fell on the explorer's head and did nothing:
## a cave shelters from the sky's impacts, and only Glacies's icicles were let through.
func test_what_falls_from_a_cave_roof_hurts() -> void:
	for pair in [["glacies", "icicles"], ["terminus", "terminus_icicles"], ["meteora", "crater_shards"]]:
		GameState.reset()
		var cw = await _cave(pair[0])
		var hd: HazardDirector = cw.hazards
		var pos: Vector3 = cw.player.global_position
		var d: Dictionary = Hazards.by_id(pair[1])
		var ring := Node3D.new()
		hd.add_child(ring)
		hd._impact({"def": d, "pos": pos, "t": 0.0, "marker": ring}, pos, true)   # sheltered: underground
		assert_true(GameState.suit < 100.0, "%s hits in the cave (suit %.0f)" % [pair[1], GameState.suit])
		await _free(cw)

## ... while the sky's own strikes still stop at the pod's shield.
func test_shelter_still_stops_strikes_from_the_sky() -> void:
	var w = await _fake("meteora")
	var hd := _director(w)
	hd.set_process(false)
	var pos: Vector3 = w.player.global_position
	for id in ["meteor_meteora", "eruption_meteora"]:
		var ring := Node3D.new()
		hd.add_child(ring)
		hd._impact({"def": Hazards.by_id(id), "pos": pos, "t": 0.0, "marker": ring, "from": pos + Vector3(0, 50, 0)}, pos, true)
	assert_near(GameState.suit, 100.0, 0.001, "sheltered from the sky")
	await _free(w)

# ------------------------------------------------------------------ hazard looks
## Meteora's volcano threw pale blue, icy balls that landed with a dull knock: the glowing bomb look was
## tied to Pyro's hazard id.
func test_every_volcano_throws_glowing_bombs() -> void:
	for pair in [["pyro", "volcanic_bombs", true], ["meteora", "eruption_meteora", true], ["glacies", "micrometeorites", false]]:
		var w = await _fake(pair[0])
		var hd := _director(w)
		hd.set_process(false)
		hd._spawn_strike(Hazards.by_id(pair[1]), w.player.global_position, w.player)
		var bomb: MeshInstance3D = hd._strikes[0]["bomb"]
		if pair[2]:
			var c: Color = (bomb.mesh.surface_get_material(0) as StandardMaterial3D).emission
			assert_true(c.r > c.b * 2.0, "%s: a glowing hot bomb (%s)" % [pair[1], c])
			hd._impact(hd._strikes[0], w.player.global_position, true)
			var flash: OmniLight3D = null
			for n in hd.get_children():
				if n is OmniLight3D and n.light_energy > 5.0:
					flash = n
			assert_true(flash != null and flash.light_color.r > flash.light_color.b * 2.0, pair[1] + ": a hot flash where it lands")
		await _free(w)

# ------------------------------------------------------------------ thin ice
## On Glacies a quarter of the thin-ice circle is the shore, up to 10 m above the ice: standing still on that
## dry ground "broke the ice" and dunked the explorer in methane, again every 3 s.
func test_thin_ice_breaks_only_on_the_ice() -> void:
	var w = await _fake("glacies")
	var hd := _director(w)
	hd.set_process(false)
	var z: Dictionary = w.layout["hazard_zones"].filter(func(q): return q["type"] == "thin_ice")[0]
	var spot := Vector3.INF
	for i in 72 * 9:
		var p := Vector2(z["c"][0], z["c"][1]) + Vector2.from_angle(i * TAU / 72.0) * float(z["r"]) * (0.95 - 0.1 * (i / 72))
		if w.hf.height_at(p.x, p.y) > w.hf.water_level + 2.0 and w.hf.normal_at(p.x, p.y).y > 0.94:
			spot = Vector3(p.x, 0, p.y)
			break
	assert_true(spot != Vector3.INF, "there is land inside the circle")
	w.place_player(spot.x, spot.z)
	for i in 30:
		await tree.physics_frame
	assert_true(w.player.is_on_floor(), "standing on the ground")
	for i in 60:
		hd._process(0.1)
	assert_eq(hd.ice_breaks, 0, "no ice breaks on dry land")
	assert_near(GameState.suit, 100.0, 0.01, "nobody falls into methane on dry land")
	assert_near(hd.exposure(w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0), false)["slow"], 1.0, 0.001, "no careful steps on dry land")
	await _free(w)

# ------------------------------------------------------------------ rewards as they are paid
## The toast of a downed hostile and of a finished chapter showed the plain reward, not what the role is
## paid (commercial ×2 CR, researcher ×1.5 SP …): the wallet moved by another number.
func test_toasts_show_the_reward_that_is_paid() -> void:
	for role in ["commercial", "mercenary", "researcher"]:
		GameState.reset()
		GameState.role_id = role
		_notes = []
		var tools := ExplorerTools.new()
		var c := Creature.new()
		tree.root.add_child(c)
		var hf := HeightField.load_planet("aether")
		c.setup(load("res://data/species.gd").by_id("volt_mantis"), Vector3(0, hf.height_at(0, 0), 0), hf, hf.water_level, 0.0)
		var before := GameState.credits
		tools.apply_tool_to("laser", c, 1000.0)
		var paid := GameState.credits - before
		assert_true(_notes.any(func(t): return t.contains("제압") and t.contains("(+%d CR)" % paid)), "%s bounty: paid %d, said %s" % [role, paid, _notes])
		c.queue_free()
		tools.free()
		# a chapter with a reward: the first core of Boreas
		GameState.reset()
		GameState.role_id = role
		Progression.check()
		Story._on_changed()
		_notes = []
		GameState.cores["aether"] = true
		var cr := GameState.credits
		var sp := GameState.science
		Story._on_changed()
		var want := "(+%d CR · +%d SP)" % [GameState.credits - cr, GameState.science - sp]
		var said: Array = _notes.filter(func(t): return t.contains("완료"))
		assert_true(said.size() == 1 and said[0].contains(want), "%s chapter: want %s, said %s" % [role, want, said])
	await tree.process_frame

# ------------------------------------------------------------------ inputs held when the window loses focus
## Holding the laser (or Q) while switching the window: the release never comes, and back in the game the
## tool kept firing on its own.
func test_losing_focus_lets_go_of_the_tool() -> void:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	var cw = await _cave("aether")
	for world in [w, cw]:
		for what in [Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
			world.set_tool_active(true)
			world.player.input_move = Vector2(0, 1)
			world.notification(what)
			assert_false(world.tools.holding, "%s: the tool is let go" % world.name)
			assert_eq(world.player.input_move, Vector2.ZERO, "%s: and the stick" % world.name)
	await _free(cw)
	await _free(w)

# ------------------------------------------------------------------ the core that was already taken
## Coming back to a cave whose core is in the bag: the core glowed on its altar again under its "봉인 코어"
## sign and asked to be scanned, only to say it had been taken.
func test_a_taken_core_is_gone_from_its_altar() -> void:
	var cw = await _cave("pyro")
	var core = cw._core_node.find_child("Core", true, false)
	assert_true(core != null and core.visible, "the core waits on its altar")
	assert_eq(cw.scan_targets().size(), 1, "and can be scanned")
	cw.collect_core()
	assert_true(cw.scan_targets().is_empty(), "nothing left to scan once it is taken")
	await _free(cw)
	cw = await _cave("pyro")
	core = cw._core_node.find_child("Core", true, false)
	assert_true(core == null or not core.visible, "the altar is empty when the explorer comes back")
	assert_true(cw.scan_targets().is_empty(), "and has nothing to scan")
	var signs := cw.find_children("*", "Label3D", true, false).filter(func(l): return l.visible and l.text == "봉인 코어")
	assert_true(signs.is_empty(), "no sign over an empty altar")
	await _free(cw)

# ------------------------------------------------------------------ texts
## The academy's glossary listed 쓰나미, 충돌구 and 수렴 진화 twice, each time with another text.
func test_the_glossary_has_each_word_once() -> void:
	var seen := {}
	var twice := []
	for e in load("res://data/education.gd").GLOSSARY:
		if seen.has(e["term"]):
			twice.append(e["term"])
		seen[e["term"]] = true
	assert_eq(twice, [], "every word once")

## The deep scan of the crystal jellyfish ended in a verb form that does not exist ("떠 있는다").
func test_no_text_uses_a_verb_form_that_does_not_exist() -> void:
	var bad := []
	for f in DirAccess.get_files_at("res://data"):
		if f.ends_with(".gd") and FileAccess.get_file_as_string("res://data/" + f).contains("있는다"):
			bad.append(f)
	assert_eq(bad, [], "있다, not 있는다")

## The candle quiz told children the flame uses up all the oxygen under the glass: it goes out while
## most of it is still there (about 16 of the 21 %).
func test_the_candle_goes_out_before_the_oxygen_is_used_up() -> void:
	for q in load("res://data/education.gd").QUIZ:
		if q["concept"] == "fire_needs":
			assert_false(String(q["why"]).contains("산소를 다 쓰"), q["id"] + ": the oxygen runs short, not out")

# ------------------------------------------------------------------ creatures
## Floating animals (the sail jellyfish, the lotuses) ride the water: when a tide or a tsunami lifts the
## sea they lay under it, at the height the sea had when they were made.
func test_floating_animals_ride_the_rising_sea() -> void:
	var w = await _fake("thalassia")
	var at := Vector3.INF
	for r in range(200, 900, 20):
		if at == Vector3.INF and w.hf.height_at(float(r), 0.0) < w.hf.water_level - 4.0:
			at = Vector3(r, w.hf.water_level, 0.0)
	assert_true(at != Vector3.INF, "open sea")
	var c := Creature.new()
	w.add_child(c)
	c.setup(load("res://data/species.gd").by_id("sail_siphon"), at, w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	c._process(0.05)
	assert_near(c.position.y, w.hf.water_level, 0.3, "afloat")
	w.hf.water_level += 2.0   # the tide comes in
	for i in 60:
		c._process(0.05)
	assert_near(c.position.y, w.hf.water_level, 0.3, "still afloat at high tide")
	w.hf.water_level -= 2.0
	await _free(w)

## A creature turned by a tenth of the way per drawn frame: on a slow machine (10 fps) it slid
## sideways for seconds before it looked where it was going, on a fast one it snapped round.
func test_creatures_turn_as_fast_at_any_frame_rate() -> void:
	var w = await _fake("aether")
	var turned := {}
	for fps in [10, 60, 144]:
		var c := Creature.new()
		w.add_child(c)
		c.setup(load("res://data/species.gd").by_id("aether_drifter"), Vector3(0, w.hf.height_at(0, 0), 0), w.hf, w.hf.water_level, 0.0)
		c.set_process(false)
		assert_eq(c.species["move"], "fly", "a calm flier")
		c.position = c.home + Vector3(14, 5, -60)   # it has to fly +Z to its circle
		c.rotation.y = PI * 0.5
		for i in int(0.3 * fps):
			c._process(1.0 / fps)
		turned[fps] = PI * 0.5 - c.rotation.y
		c.queue_free()
	assert_true(turned[60] > 0.4, "it turns (%.2f rad in 0.3 s)" % turned[60])
	assert_near(turned[10], turned[60], 0.15, "as far at 10 fps")
	assert_near(turned[144], turned[60], 0.15, "as far at 144 fps")
	await _free(w)

## A school whose fish are all gone comes back full, but the capture tool still said "이 떼에서는 표본을
## 충분히 얻었습니다" for the two fish taken from the old one.
func test_a_school_that_came_back_can_be_sampled_again() -> void:
	var w = await _fake("thalassia")
	var s := SwimSchool.new()
	w.add_child(s)
	s.setup(load("res://data/species.gd").by_id("twin_shoal"), Vector3(400, w.hf.water_level - 3.0, 0), w.hf, w.hf.water_level, 0.3)
	s.set_process(false)
	for i in SwimSchool.SPECIMENS:
		s.receive_capture(1.0)
	assert_true(s.capture_refusal() != "", "enough from this school")
	while s.count > 0:
		s.receive_laser(9999.0)
	assert_false(s.visible, "the school is gone")
	s.revive()
	assert_true(s.count > 0 and s.visible, "a new school")
	assert_eq(s.capture_refusal(), "", "and it gives specimens again")
	await _free(w)

# ------------------------------------------------------------------ scene changes
## Dying in the moment between E at a cave mouth (or the warp button) and the change of the scene cost
## half the cargo with no word about it: the next scene brought the explorer back to life by itself.
func test_nothing_hurts_while_the_scene_changes() -> void:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	for how in ["cave", "warp"]:
		GameState.respawn()
		if how == "cave":
			w.enter_cave()
		else:
			w.request_warp("pyro")
		assert_true(SceneCover.is_up(tree), how + ": the screen is covered")
		GameState.apply_damage(500.0, 0.0, "시험", true)
		assert_false(GameState.dead, how + ": safe behind the cover")
		SceneCover.drop(tree)
		await tree.process_frame
		w.ui_open = false
	await _free(w)
	assert_false(GameState.menu_open, "the next world starts with its rules on")
	var cw = await _cave("aether")
	GameState.respawn()
	cw.exit_cave()
	GameState.apply_damage(500.0, 0.0, "시험", true)
	assert_false(GameState.dead, "out of the cave: safe behind the cover")
	SceneCover.drop(tree)
	await _free(cw)
	for k in ["next_planet", "next_region", "spawn_at", "cave_planet", "warp_target", "warp_region", "warp_time"]:
		if tree.has_meta(k):
			tree.remove_meta(k)

## Nyx warns "빛나는 땅에서 벗어나세요" before the ground bursts, but nothing on the ground glowed.
func test_the_heaving_ground_glows_before_it_bursts() -> void:
	var w = await _fake("nyx")
	var hd := _director(w)
	var z: Dictionary = {}
	for q in hd.zones:
		if q["type"] == "ground_heave" and z.is_empty():
			z = q
	assert_false(z.is_empty(), "a heaving zone")
	var glow := func() -> float:
		var e := 0.0
		for l in hd.find_children("*", "OmniLight3D", true, false):
			if Vector2(l.global_position.x, l.global_position.z).distance_to(z["c"]) < float(z["r"]):
				e = maxf(e, l.light_energy)
		return e
	hd._update_fx()
	assert_near(glow.call(), 0.0, 0.01, "dark while it rests")
	var ev: HazardEvent = hd.events["ground_heave"]
	var guard := 0
	while not ev.is_warning() and guard < 5000:
		ev.tick(0.1)
		guard += 1
	assert_true(ev.is_warning(), "the warning")
	for i in 30:
		ev.tick(0.1)
	hd._update_fx()
	assert_true(glow.call() > 0.5, "the ground glows during the warning (%.2f)" % glow.call())
	await _free(w)

## Pyro's air said "SO₂ 12%" in the warp's fact card and 17 % on the planet page's bars (and the card's
## parts made 95 %).
func test_a_planets_air_adds_up_and_agrees_on_both_pages() -> void:
	var re := RegEx.create_from_string("(\\d+)%")
	for id in load("res://data/planets.gd").ALL:
		var p: Dictionary = load("res://data/planets.gd").ALL[id]
		var sum := 0
		for m in re.search_all(p["atmosphere"]):
			sum += int(m.get_string(1))
		assert_eq(sum, 100, id + ": the parts of the air")
		var bars := 0
		for b in p["science"]["atmo_bars"]:
			bars += int(b[1])
		assert_eq(bars, 100, id + ": the bars")

## Nyx (−1 °C) drizzled liquid methane, which cannot exist above −83 °C at any pressure; the game's own
## note says it is a liquid below −162 °C.
func test_methane_rains_only_where_it_is_cold_enough() -> void:
	for id in load("res://data/planets.gd").ALL:
		var ws: Dictionary = load("res://data/planets.gd").ALL[id]["weather"]
		for k in ws:
			if String(ws[k]["label"]).contains("메탄"):
				assert_true(float(ws[k]["temp"]) < -83.0, "%s %s at %s °C" % [id, ws[k]["label"], ws[k]["temp"]])

## A calm flier circles 14 m round its home at a fixed height: beside a slope it flew into the hillside
## and out again on the other side (nearly one spot in five on Verdant's shore).
func test_calm_fliers_do_not_fly_through_hills() -> void:
	var sp: Dictionary = load("res://data/species.gd").by_id("canopy_glider")
	var w = await _fake("verdant")
	var layout: Dictionary = Layout.get_region("verdant", "main")
	var tried := 0
	for s in 200:
		if tried >= 3:
			break
		var rng := RandomNumberGenerator.new()
		rng.seed = 1000 + s
		var pos = CreatureSpawner._find_spot(sp, w.hf, layout, rng, false, [])
		if pos == null:
			continue
		var hill := -INF
		for a in 24:
			hill = maxf(hill, w.hf.height_at(pos.x + cos(a * TAU / 24.0) * 14.0, pos.z + sin(a * TAU / 24.0) * 14.0) - pos.y)
		if hill < 5.0:
			continue
		tried += 1
		var c := Creature.new()
		w.add_child(c)
		c.setup(sp, pos, w.hf, w.hf.water_level, 0.0)
		c.set_process(false)
		var low := INF
		for i in 700:   # more than one round
			c._process(0.05)
			low = minf(low, c.position.y - w.hf.height_at(c.position.x, c.position.z))
		assert_true(low > 0.3, "spot %d, a slope %.1f m high beside it: it stays over the ground (lowest %.1f m)" % [s, hill, low])
		c.queue_free()
	assert_true(tried > 0, "a spot beside a slope")
	await _free(w)

## The log of "보행자의 길" (Nyx) asked for four animals of the black sea, and that region has no sea: it
## stopped at 12 of 16 however long one searched there.
func test_every_animal_of_a_region_log_lives_in_the_region() -> void:
	var Regions = load("res://data/regions.gd")
	var nowhere := []
	for pid in load("res://data/planets.gd").ALL:
		for rid in Regions.ids(pid):
			var sea: Array = Regions.species_for(pid, rid).filter(func(sp): return sp["move"] == "swim")
			if rid == "main" or sea.is_empty():
				continue
			var hf := HeightField.load_planet(pid, rid)
			for sp in sea:
				var ok := false
				for s in 12:
					var rng := RandomNumberGenerator.new()
					rng.seed = 1000 + s
					if CreatureSpawner.find_water_spot(sp, hf, Layout.get_region(pid, rid), rng) != null:
						ok = true
						break
				if not ok:
					nowhere.append("%s/%s %s" % [pid, rid, sp["id"]])
	assert_eq(nowhere, [], "every swimmer of a region has water to swim in")

## The name over an animal sat 2.6 × its scale above its feet: in the cap of a giant mushroom, in the
## crown of a cactus, on a crab's back — half of the letters were hidden by the animal's own body.
func test_a_name_floats_clear_of_the_animals_own_body() -> void:
	var w = await _fake("aether")
	var hidden := []
	for sp in load("res://data/species.gd").all():
		if sp.get("colossal", false):
			continue
		var c: Creature = SwimSchool.new() if sp.get("swim", "") == "school" else CreatureSpawner.new_creature(sp)
		w.add_child(c)
		c.setup(sp, Vector3(0, w.hf.height_at(0, 0), 0), w.hf, w.hf.water_level, 0.0)
		c.set_process(false)
		if c is SwimSchool:
			c.queue_free()
			continue
		var top := -INF
		for mi in c._model.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh != null and (c._far == null or not c._far.is_ancestor_of(mi)):
				top = maxf(top, (c.global_transform.affine_inverse() * mi.global_transform * mi.mesh.get_aabb()).end.y)
		var under: float = c._label.position.y - 0.01 * c._label.font_size * 0.5   # the letters' lower edge
		if under < top:
			hidden.append("%s %.1f m" % [sp["id"], top - under])
		c.queue_free()
	assert_eq(hidden, [], "no name inside a body (how deep)")
	await _free(w)

## "미확인 생체 신호" over a far animal: letters 5 px high whose strokes dropped out and came back with
## every step. From 14 m on the name keeps its size on the screen, and its letters have mipmaps.
func test_the_name_of_a_far_animal_stays_readable() -> void:
	var w = await _fake("aether")
	for id in ["aether_drifter", "lumina_mycelia"]:
		var pl := Node3D.new()
		w.add_child(pl)
		var c := Creature.new()
		c.player = pl
		w.add_child(c)
		c.setup(load("res://data/species.gd").by_id(id), Vector3(0, w.hf.height_at(0, 0), 0), w.hf, w.hf.water_level, 0.0)
		c.set_process(false)
		var size := {}
		for d in [2.0, 5.0, 14.0, 30.0]:
			pl.global_position = c.global_position + Vector3(0, 0, d)
			c._process(0.001)
			size[d] = c._label.scale.y * c._label.font_size * c._label.pixel_size / c.global_position.distance_to(pl.global_position)
		assert_near(size[30.0], size[14.0], size[14.0] * 0.1, id + ": as big on the screen at 30 m as at 14 m")
		assert_true(size[5.0] > size[14.0] * 1.5, id + ": and bigger close by")
		var share: float = size[2.0] / (0.36 * 2.0 * tan(deg_to_rad(37.0))) * Legible.size_of(c._label).x   # (a square window)
		assert_true(share < 0.8, id + ": v4.9: but not wider than the screen at 2 m (%.0f %%)" % (share * 100.0))
		assert_true((c._label.font as FontFile).generate_mipmaps, id + ": letters with mipmaps")
		c.queue_free()
		pl.queue_free()
	await _free(w)

## Everyone in the city looked over the explorer's head: the point they looked at was 1.5 m above the
## middle of the explorer, not above the feet.
func test_people_look_the_explorer_in_the_eyes() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("instance_set_shader_parameter")
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	var victor: CityNpc = w.find_child("Victor", true, false)
	w.player.global_position = Vector3(14, w.hf.height_at(14, 38) + Player.CAPSULE_HALF_HEIGHT, 38)
	var eyes: Vector3 = w.player.global_position + Vector3(0, Player.EYE_HEIGHT, 0)
	for k in 240:
		victor._process(1.0 / 30.0)
	var head: Vector3 = victor.skel.global_transform * victor.skel.get_bone_global_pose(victor.skel.find_bone("Head")).origin + Vector3(0, 0.1, 0)
	var pitch := atan2(eyes.y - head.y, Vector2(eyes.x - head.x, eyes.z - head.z).length())
	assert_near(-victor._gz.y, pitch, 0.06, "Victor looks into the explorer's eyes, 2 m away (up, rad)")
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	w.player.global_position = Vector3(0, w.hf.height_at(0, 58) + Player.CAPSULE_HALF_HEIGHT, 58)
	for k in 30:
		c._process(1.0 / 30.0)
	var met := 0
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if int(p["skin"]) < 0 or not p["type"] in ["colonist", "trader", "porter"] or p["state"] != "act" or p["pose"] != "stand":
			continue
		p["timer"] = 60.0   # it stays, the explorer comes to 2 m in front
		var at: Vector3 = p["pos"] + Vector3(sin(p["yaw"]), 0, cos(p["yaw"])) * 2.0
		w.player.global_position = Vector3(at.x, w.hf.height_at(at.x, at.z) + Player.CAPSULE_HALF_HEIGHT, at.z)
		for k in 60:
			c._process(1.0 / 30.0)
		if int(p["skin"]) >= 0 and float(p["gw"]) > 0.5:
			met += 1
			assert_true(absf(p["gz"].y) < 0.2, "a %s of about the explorer's height looks straight ahead (%.2f rad)" % [p["type"], p["gz"].y])
	assert_true(met > 0, "met %d people" % met)
	await _free(w)

## In the volcano picture "분화구" (마그마가 나오는 구멍) pointed deep under the ground, at the foot of the
## conduit beside the magma chamber.
func test_the_crater_label_points_at_the_top_of_the_volcano() -> void:
	var a: Dictionary = load("res://data/illustrations.gd").anchors("volcanoes")
	assert_true(a["vent"].y < a["lava"].y, "the crater is above the lava running down (%.2f, %.2f)" % [a["vent"].y, a["lava"].y])
	assert_true(a["vent"].y > a["ash"].y, "and under the ash cloud")
