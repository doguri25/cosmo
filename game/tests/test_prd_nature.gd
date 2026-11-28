extends "res://tests/test_case.gd"
## v1 spec §4.5–4.7 leftovers: river kinds and crossings, hazard tells, shelters and fire.

const Hazards = preload("res://data/hazards.gd")
const Items = preload("res://data/items.gd")
const Planets = preload("res://data/planets.gd")
const ScienceNotes = preload("res://data/science_notes.gd")

var _quality := ""

func before_each(_t) -> void:
	GameState.reset()
	_quality = GameState.quality
	GameState.quality = "high"   # other test files may leave "low" behind

func after_each(_t) -> void:
	GameState.quality = _quality

func _straight(kind: String) -> River:
	var r := River.new()
	r.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, kind)
	return r

# ------------------------------------------------------------------ 1. plasma river
## §4.5: the plasma river burns with radiation AND electric shock; each part has its own gear.
func test_plasma_river_burns_radiation_and_electric() -> void:
	var r := _straight("plasma")
	var p := Vector3(0, 3.5, 50)
	var fx: Dictionary = r.effects(p)
	assert_true(fx.get("dmgs", []).has("electric") and fx.get("dmgs", []).has("radiation"), "both channels: %s" % [fx.get("dmgs")])
	var base: float = fx["suit"]
	GameState.owned["insulated_suit"] = true
	var insulated: float = r.effects(p)["suit"]
	GameState.owned.erase("insulated_suit")
	GameState.owned["rad_shield"] = true
	var shielded: float = r.effects(p)["suit"]
	assert_true(insulated < base - 0.5 and insulated > base * Items.RESIST_FACTOR + 0.5, "insulation cuts only the shock (%.2f of %.2f)" % [insulated, base])
	assert_true(shielded < base - 0.5 and shielded > base * Items.RESIST_FACTOR + 0.5, "the rad shield cuts only the radiation (%.2f of %.2f)" % [shielded, base])
	GameState.owned["insulated_suit"] = true
	assert_near(r.effects(p)["suit"], base * Items.RESIST_FACTOR, 0.001, "both items cut both parts")
	r.free()

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup(id)
	await tree.physics_frame
	return w

func _director(w: Node) -> HazardDirector:
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	return hd

# ------------------------------------------------------------------ 2. geyser tell
## §4.6: "분출 전 지면 진동" — the ground shakes near a geyser while it is about to erupt.
func test_geyser_shakes_ground_before_eruption() -> void:
	var w = await _fake("glacies")
	var hd := _director(w)
	var gz: Dictionary = w.layout["hazard_zones"].filter(func(z): return z["type"] == "geyser")[0]
	w.place_player(gz["c"][0] + 4.0, gz["c"][1])
	hd.event("geyser").force_warning()
	hd._process(0.1)
	hd._process(0.1)
	assert_true(w.player.shake > 0.02, "the ground trembles at the geyser during the warning (%.3f)" % w.player.shake)
	w.player.shake = 0.0
	w.place_player(0.0, 12.0)
	hd._process(0.1)
	assert_near(w.player.shake, 0.0, 0.0001, "no tremor far from every geyser")
	w.queue_free()

# ------------------------------------------------------------------ 3. volcanic bombs
## §4.6: "용암 덩어리가 포물선으로 낙하" — bombs arc from the vent and land on the marker when
## the warning ends, under the planet's gravity.
func test_bomb_arc_is_a_gravity_parabola() -> void:
	var from := Vector3(110, 40, 0)
	var to := Vector3(0, 2, 0)
	var g := 24.0
	var t := 3.0
	assert_true(HazardDirector.bomb_arc(from, to, g, t, 0.0).distance_to(from) < 0.001, "starts at the launch point")
	assert_true(HazardDirector.bomb_arc(from, to, g, t, t).distance_to(to) < 0.001, "lands on the target when the warning ends")
	var mid := HazardDirector.bomb_arc(from, to, g, t, t * 0.5)
	assert_near(mid.x, 55.0, 0.01, "flies across, not straight down")
	var dt := 0.1
	var y0 := HazardDirector.bomb_arc(from, to, g, t, 1.0).y
	var y1 := HazardDirector.bomb_arc(from, to, g, t, 1.0 + dt).y
	var y2 := HazardDirector.bomb_arc(from, to, g, t, 1.0 + 2.0 * dt).y
	assert_near((y2 - 2.0 * y1 + y0) / (dt * dt), -g, 0.01, "falls with the planet's gravity")
	var apex := 0.0
	for i in 31:
		apex = maxf(apex, HazardDirector.bomb_arc(from, to, g, t, t * i / 30.0).y)
	assert_true(apex > from.y + 1.0, "rises before it falls (apex %.1f)" % apex)
	# the arc keeps the gravity-scaled drop: a heavier world throws a flatter, faster arc
	var vy_light := (HazardDirector.bomb_arc(from, to, 8.0, t, 0.01).y - from.y) / 0.01
	var vy_heavy := (HazardDirector.bomb_arc(from, to, 30.0, t, 0.01).y - from.y) / 0.01
	assert_near(vy_heavy - vy_light, (HazardDirector.drop_height(30.0, t) - HazardDirector.drop_height(8.0, t)) / t, 0.2, "launch speed carries drop_height(g, t)")

func test_volcanic_bombs_launch_from_the_volcano() -> void:
	var w = await _fake("pyro")
	var hd := _director(w)
	w.place_player(0.0, 12.0)
	var d: Dictionary = Hazards.by_id("volcanic_bombs")
	hd._spawn_strike(d, w.player.global_position, w.player)
	assert_eq(hd._strikes.size(), 1, "one bomb in the air")
	var s: Dictionary = hd._strikes[0]
	var bomb: Node3D = s["bomb"]
	var target: Vector3 = s["pos"]
	var start := Vector2(bomb.position.x, bomb.position.z)
	assert_true(start.distance_to(Vector2(target.x, target.z)) > 30.0, "the bomb starts away from its landing spot (%.1f m)" % start.distance_to(Vector2(target.x, target.z)))
	var vent := Layout.v2(w.layout["craters"][0]["c"])
	var to_vent := (vent - Vector2(target.x, target.z)).normalized()
	assert_true((start - Vector2(target.x, target.z)).normalized().dot(to_vent) > 0.99, "it comes from the volcano's side")
	hd._process(float(d["strike_warn"]) * 0.5)
	var half := Vector2(bomb.position.x, bomb.position.z).distance_to(Vector2(target.x, target.z))
	assert_true(half < start.distance_to(Vector2(target.x, target.z)) * 0.6 and half > 5.0, "halfway along its arc (%.1f m to go)" % half)
	w.queue_free()

# ------------------------------------------------------------------ 4. lava tube gas
## §4.7: Pyro's lava tube has heat AND toxic gas ("고열·가스(파이로)").
func _cave_hazards(L: Dictionary) -> Dictionary:
	var n := {}
	for k in L["cells"]:
		var hz: String = L["cells"][k]["hazard"]
		n[hz] = n.get(hz, 0) + 1
	return n

func test_pyro_lava_tube_has_heat_and_gas_pockets() -> void:
	for s in range(1, 41):
		var L := CaveGenerator.generate(s, "pyro")
		assert_true(_cave_hazards(L).get("cave_gas", 0) >= 1, "seed %d has a gas pocket: %s" % [s, _cave_hazards(L)])
		for k in L["cells"]:
			if L["cells"][k]["hazard"] == "cave_gas":
				assert_false(k == L["entrance"] or k == L["sanctum"], "no gas at the entrance or the core")
	var real := CaveGenerator.generate(int(Layout.get_planet("pyro")["seed"]) * 31 + 7, "pyro")
	var n := _cave_hazards(real)
	assert_true(n.get("cave_heat", 0) >= 1 and n.get("cave_gas", 0) >= 1, "Pyro's cave burns and chokes: %s" % [n])
	for theme in ["aether", "verdant", "solaris", "glacies"]:
		assert_eq(_cave_hazards(CaveGenerator.generate(7, theme)).get("cave_gas", 0), 0, theme + " caves have no lava-tube gas")
	var ids := Hazards.for_cave("pyro").map(func(h): return h["id"])
	assert_true(ids.has("cave_heat") and ids.has("cave_gas"), "both run in Pyro caves: %s" % [ids])
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_cave("pyro"), [{"type": "cave_gas", "c": [10.0, 10.0], "r": 7.0}])
	var fx: Dictionary = hd.exposure(Vector3(11, 0, 10), true)
	assert_true(fx["o2"] > 2.0, "the gas pocket chokes (o2 %.1f/s)" % fx["o2"])
	GameState.owned["gas_filter"] = true
	assert_true(hd.exposure(Vector3(11, 0, 10), true)["o2"] < fx["o2"], "the gas filter helps")
	hd.free()

# ------------------------------------------------------------------ 5. rock shade
func _world(id: String) -> Node:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

## A big scattered rock with no other big rock, shelter or hazard zone close by.
func _lonely_rock(w: Node) -> Dictionary:
	for c in w.props.colliders:
		if float(c["r"]) < 2.0:
			continue
		var p := Vector3(c["x"], 0, c["z"])
		var ok := true
		for o in w.props.colliders:
			if o != c and Vector2(o["x"] - c["x"], o["z"] - c["z"]).length() < float(o["r"]) + float(c["r"]) + 12.0:
				ok = false
				break
		for s in w.extra_shelters:
			if Vector2(s["pos"].x - p.x, s["pos"].z - p.z).length() < float(s["r"]) + 20.0:
				ok = false
		for z in w.layout["hazard_zones"]:
			if Vector2(z["c"][0] - p.x, z["c"][1] - p.z).length() < float(z["r"]) + 20.0:
				ok = false
		if ok and Vector2(p.x, p.z).length() > 60.0:
			return c
	return {}

## §4.6 / Solaris arrival text: "플레어 경보가 울리면 바위 그늘이나 동굴로 피하세요".
func test_rock_shade_shelters_from_flares() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _world("solaris")
	var rock := _lonely_rock(w)
	assert_false(rock.is_empty(), "Solaris has a big lonely rock")
	if rock.is_empty():
		w.queue_free()
		return
	var to_sun: Vector3 = w.sky.sun.global_basis.z
	var away := -Vector2(to_sun.x, to_sun.z).normalized()
	var r := float(rock["r"])
	var c := Vector2(rock["x"], rock["z"])
	var shade := c + away * (r + 1.2)
	var sunny := c - away * (r + 1.2)
	var elev := rad_to_deg(asin(clampf(to_sun.y, -1.0, 1.0)))
	var far := c + away * (r + HazardDirector.shade_length(r, elev) + 1.5)   # v3.2: the shade's length follows the sun
	assert_true(w.rock_shade_at(Vector3(shade.x, 0, shade.y)), "right behind the rock, away from the sun, is shade")
	assert_false(w.rock_shade_at(Vector3(sunny.x, 0, sunny.y)), "the sunny side is not")
	assert_false(w.rock_shade_at(Vector3(far.x, 0, far.y)), "beyond the shadow's tip is too far")
	var side := c + away.orthogonal() * (r + 2.0)
	assert_false(w.rock_shade_at(Vector3(side.x, 0, side.y)), "beside the rock is not")
	var hd: HazardDirector = w.find_child("HazardDirector", true, false)
	for id in hd.events:
		hd.events[id].state = HazardEvent.IDLE
		hd.events[id].timer = 999.0
	hd.event("solar_flare").force_active()
	w.player.global_position = Vector3(shade.x, w.hf.height_at(shade.x, shade.y) + Player.CAPSULE_HALF_HEIGHT, shade.y)
	GameState.suit = 100.0
	for i in 10:
		hd._process(0.1)
	assert_near(GameState.suit, 100.0, 0.001, "no flare damage in the rock's shade")
	assert_true(hd.status_text().contains("바위 그늘"), "the HUD says the rock shades you: " + hd.status_text())
	w.player.global_position = Vector3(sunny.x, w.hf.height_at(sunny.x, sunny.y) + Player.CAPSULE_HALF_HEIGHT, sunny.y)
	for i in 10:
		hd._process(0.1)
	assert_true(GameState.suit < 99.0, "the flare burns on the sunny side (suit %.1f)" % GameState.suit)
	w.queue_free()
	await tree.process_frame

func test_rock_shade_only_blocks_sunlight() -> void:
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("pyro"), [])
	hd.event("acid_rain").force_active()
	assert_true(hd.exposure(Vector3.ZERO, false, true)["suit"] > 0.0, "shade is no roof: acid rain still falls")
	hd.free()
	var sd := HazardDirector.new()
	sd.configure(Hazards.for_planet("terminus"), [])
	sd.event("red_dwarf_flare").force_active()
	assert_near(sd.exposure(Vector3.ZERO, false, true)["suit"], 0.0, 0.0001, "the red dwarf's flare is blocked by shade")
	sd.free()

# ------------------------------------------------------------------ 6. burning trees
func _bolt(hd: HazardDirector, d: Dictionary, at: Vector3, ppos: Vector3) -> void:
	var marker := Node3D.new()
	hd.add_child(marker)
	hd._impact({"def": d, "pos": at, "t": 0.0, "marker": marker}, ppos, false)

## §4.6: "번개 맞은 거목은 불탄다" — Verdant's warning says to keep away from giant trees.
func test_lightning_sets_giant_trees_on_fire() -> void:
	var w = await _fake("verdant")
	var hd := _director(w)
	var t2 := Vector2(30.0, 40.0)
	hd.trees = [t2]
	var d: Dictionary = Hazards.by_id("lightning")
	w.place_player(0.0, 12.0)
	_bolt(hd, d, Vector3(t2.x + 14.0, w.hf.height_at(t2.x + 14.0, t2.y), t2.y), w.player.global_position)
	assert_eq(hd.fires.size(), 0, "a strike far from any tree starts no fire")
	_bolt(hd, d, Vector3(t2.x + 2.0, w.hf.height_at(t2.x + 2.0, t2.y), t2.y), w.player.global_position)
	assert_eq(hd.fires.size(), 1, "a strike beside the giant tree sets it burning")
	if hd.fires.is_empty():
		w.queue_free()
		return
	var fire: Dictionary = hd.fires[0]
	assert_true(Vector2(fire["pos"].x, fire["pos"].z).distance_to(t2) < 0.01, "the tree burns, not the strike point")
	assert_true(fire["light"] is OmniLight3D, "the fire glows")
	assert_true(fire["fx"].size() >= 2, "flames and smoke on high quality")
	_bolt(hd, d, Vector3(t2.x - 1.0, w.hf.height_at(t2.x - 1.0, t2.y), t2.y), w.player.global_position)
	assert_eq(hd.fires.size(), 1, "a burning tree does not catch fire twice")
	var e0: float = fire["light"].light_energy
	hd._process(0.05)
	hd._process(0.05)
	assert_true(absf(fire["light"].light_energy - e0) > 0.001, "the firelight flickers")
	assert_near(GameState.suit, 100.0, 0.001, "the fire doesn't reach the player 50 m away")
	w.place_player(t2.x + 3.0, t2.y)
	for i in 10:
		hd._process(0.1)
	assert_true(GameState.suit < 97.0, "standing 3 m from the burning tree hurts (suit %.1f)" % GameState.suit)
	for i in 80:
		hd._process(0.1)
	assert_eq(hd.fires.size(), 0, "the fire burns out after ~8 s")
	var hurt := GameState.suit
	hd._process(0.5)
	assert_near(GameState.suit, hurt, 0.001, "no more burning once it's out")
	w.queue_free()

func test_low_quality_fire_has_no_particles() -> void:
	GameState.quality = "low"
	var w = await _fake("verdant")
	var hd := _director(w)
	hd.trees = [Vector2(30.0, 40.0)]
	_bolt(hd, Hazards.by_id("lightning"), Vector3(31.0, w.hf.height_at(31.0, 40.0), 40.0), Vector3(0, 0, 12))
	assert_eq(hd.fires.size(), 1, "the tree still burns")
	if not hd.fires.is_empty():
		assert_eq(hd.fires[0]["fx"].size(), 0, "low quality skips the particles")
	w.queue_free()

func test_lightning_seeks_nearby_giant_trees() -> void:
	var w = await _fake("verdant")
	var hd := _director(w)
	w.place_player(0.0, 12.0)
	var t2 := Vector2(6.0, 18.0)
	hd.trees = [t2, Vector2(300.0, 300.0)]
	var d: Dictionary = Hazards.by_id("lightning")
	var at_tree := 0
	for i in 40:
		hd._spawn_strike(d, w.player.global_position, w.player)
		var s: Dictionary = hd._strikes[-1]
		if Vector2(s["pos"].x, s["pos"].z).distance_to(t2) < HazardDirector.TREE_IGNITE_R:
			at_tree += 1
	assert_true(at_tree >= 8, "tall trees draw the lightning (%d of 40 strikes)" % at_tree)
	w.queue_free()

# ------------------------------------------------------------------ 7. methane bubbles
## §4.5: "흑수 늪강: 메탄 거품 지점은 레이저 사용 시 폭발" (the plasma_core text promises it too).
func test_methane_bubbles_explode_under_the_laser() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _world("verdant")
	var rs = w.get_node_or_null("RiverSystem")
	assert_true(rs != null and rs.bubbles.size() >= 4, "bubble spots along the blackwater (%d)" % (rs.bubbles.size() if rs else 0))
	if rs == null or rs.bubbles.size() < 2:
		w.queue_free()
		return
	var river: River = w.get_meta("river")
	for b in rs.bubbles:
		assert_true(float(river.closest(b["pos"])["dist"]) < river.width * 0.5, "a bubble spot is in the river")
		assert_true(b["fx"] is CPUParticles3D and b["fx"].emitting, "bubbles visibly rise")
	var b0: Dictionary = rs.bubbles[0]
	var bp: Vector3 = b0["pos"]
	var cl: Dictionary = river.closest(bp)
	var nrm := Vector3(-cl["tangent"].z, 0, cl["tangent"].x)
	var out := 1.0 if (bp - cl["point"]).dot(nrm) >= 0.0 else -1.0
	var stand: Vector3 = bp + nrm * out * 6.0
	w.player.global_position = Vector3(stand.x, w.hf.height_at(stand.x, stand.z) + Player.CAPSULE_HALF_HEIGHT, stand.z)
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	w.on_laser(bp + (bp - w.player.camera.global_position).normalized() * 20.0)
	var hurt := GameState.suit
	assert_true(hurt < 95.0, "the blast 6 m away hurts the suit (%.1f)" % hurt)
	assert_true(w.player._impulse.length() > 3.0, "and knocks the explorer back")
	assert_true(w.player._impulse.dot(stand - bp) > 0.0, "away from the blast")
	assert_true(notes.has("methane_bubble"), "a science note on methane: %s" % [notes])
	assert_false(b0["fx"].emitting, "the spot is spent")
	assert_true(rs.find_child("MethaneBlast*", true, false) != null, "a flash of light")
	w.on_laser(bp)
	assert_near(GameState.suit, hurt, 0.001, "a spent spot doesn't blow twice")
	# a blast far from the explorer does no harm
	var b1: Dictionary = rs.bubbles[1]
	var far: Vector3 = b1["pos"] + Vector3(0, 0, 40)
	w.player.global_position = Vector3(far.x, w.hf.height_at(far.x, far.z) + 30.0, far.z)
	w.player._impulse = Vector3.ZERO
	w.on_laser(b1["pos"])
	assert_false(b1["fx"].emitting, "the far spot still ignites")
	assert_near(GameState.suit, hurt, 0.001, "but 40 m away nothing reaches the explorer")
	# the laser line has to pass the bubble: aiming elsewhere does nothing
	var b2: Dictionary = rs.bubbles[2]
	w.on_laser(b2["pos"] + Vector3(15, 0, 15))
	assert_true(b2["fx"].emitting, "a miss leaves the spot alone")
	for i in 30:
		rs._tick_bubbles(1.0)
	assert_true(b0["fx"].emitting, "bubbles build up again")
	Events.science_note.disconnect(cb)
	w.queue_free()
	await tree.process_frame

func test_methane_note_has_all_levels() -> void:
	var n: Dictionary = ScienceNotes.ALL.get("methane_bubble", {})
	assert_false(n.is_empty(), "methane bubble note exists")
	if n.is_empty():
		return
	assert_true(String(n["body"]).contains("메탄"), "about methane")
	for lv in ["elementary", "high"]:
		assert_true(String(n.get("levels", {}).get(lv, "")).length() > 40, lv + " text")

# ------------------------------------------------------------------ 8. arches and fords
func _river_system(w: Node) -> RiverSystem:
	var rs := RiverSystem.new()
	w.add_child(rs)
	rs.setup(w)
	return rs

func _crossings(id: String, type: String) -> Array:
	return Layout.get_planet(id)["river"]["crossings"].filter(func(c): return c[2] == type)

## §4.5: "건널 곳: 자연 아치·설계자 다리·징검돌·좁은 여울".
func test_layout_has_arches_and_fords() -> void:
	var arches := 0
	var fords := 0
	for id in Planets.ORDER:
		var kind: String = Planets.ALL[id]["river"]["kind"]
		for c in Layout.get_planet(id)["river"]["crossings"]:
			if c[2] == "arch":
				arches += 1
			if c[2] == "ford":
				fords += 1
				assert_false(kind in ["lava", "methane", "plasma"], id + ": no wading into a deadly river")
	assert_true(arches >= 2, "natural arches on %d planets" % arches)
	assert_true(fords >= 2, "fords on %d planets" % fords)

func test_ford_is_shallow_and_safe() -> void:
	var w = await _fake("verdant")
	var rs := _river_system(w)
	var list := _crossings("verdant", "ford")
	assert_false(list.is_empty(), "Verdant's blackwater has a ford")
	if list.is_empty():
		w.queue_free()
		return
	var river: River = rs.river
	var centre: Vector3 = river.closest(Vector3(list[0][0], 0, list[0][1]))["point"]
	var depth: float = river.surface_at(centre) - w.hf.height_at(centre.x, centre.z)
	assert_true(depth > 0.05 and depth < 0.6, "the ford is shallow water (%.2f m)" % depth)
	w.place_player(centre.x, centre.z)
	var feet: Vector3 = w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	assert_true(river.is_inside(feet) and river.in_ford(feet), "wading in the ford")
	var o2 := GameState.oxygen
	var suit := GameState.suit
	rs._physics_process(0.5)
	assert_near(GameState.oxygen, o2, 0.001, "the ford takes no air")
	assert_near(GameState.suit, suit, 0.001, "nor suit")
	# v4: the ford is a "shallow" surface (× 0.6) on top of the river's own wading slow-down
	var wade: float = w.player.slow_factor * float(load("res://data/surfaces.gd").get_surface(TerrainSurface.at(w, feet))["speed"])
	assert_true(wade <= 0.6, "wading is slow (%.2f)" % wade)
	# deep water away from every crossing still chokes
	var deep := Vector3.ZERO
	for p in river.pts:
		var ok := true
		for c in Layout.get_planet("verdant")["river"]["crossings"]:
			if Vector2(p.x, p.z).distance_to(Vector2(c[0], c[1])) < 50.0:
				ok = false
		if ok and p.distance_to(river.pts[0]) > 200.0:
			deep = p
			break
	w.place_player(deep.x, deep.z)
	rs._physics_process(0.5)
	assert_true(GameState.oxygen < o2, "the deep blackwater still takes the air")
	river.surge = 0.6
	assert_false(river.in_ford(feet), "a surge floods the ford")
	w.queue_free()

func _arch_tops(w: Node, a: Dictionary, id: String) -> void:
	var centre: Vector3 = a["centre"]
	var nrm: Vector3 = a["nrm"]
	var half: float = a["half"]
	var space: PhysicsDirectSpaceState3D = w.get_world_3d().direct_space_state
	var tops := []
	for i in 21:
		var p: Vector3 = centre + nrm * half * (-0.95 + 1.9 * i / 20.0)
		var hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3(0, 80, 0), p - Vector3(0, 80, 0)))
		assert_false(hit.is_empty(), "%s: solid underfoot at step %d" % [id, i])
		tops.append(hit.get("position", Vector3(0, -999, 0)).y)
	var step := half * 1.9 / 20.0
	for i in 20:
		assert_true(absf(tops[i + 1] - tops[i]) / step < 1.1, "%s: walkable slope at step %d (%.2f)" % [id, i, absf(tops[i + 1] - tops[i]) / step])
	var high := centre.y + River.SURGE_HEIGHT + 1.0
	assert_true(tops[10] > high, "%s: the arch top clears even a flood (%.1f > %.1f)" % [id, tops[10], high])

func test_arch_has_a_walkable_top() -> void:
	for id in ["mnemosyne", "terminus"]:
		var wa = await _fake(id)
		var ra := _river_system(wa)
		assert_true(ra.arches.size() >= 1, id + " has a natural arch")
		await tree.physics_frame
		await tree.physics_frame
		for a in ra.arches:
			_arch_tops(wa, a, id)
		wa.queue_free()
	var w = await _fake("solaris")
	var rs := _river_system(w)
	assert_true(rs.arches.size() >= 1, "Solaris' wadi has a natural arch")
	if rs.arches.is_empty():
		w.queue_free()
		return
	var a: Dictionary = rs.arches[0]
	var river: River = rs.river
	var centre: Vector3 = a["centre"]
	var nrm: Vector3 = a["nrm"]
	var half: float = a["half"]
	await tree.physics_frame
	await tree.physics_frame
	_arch_tops(w, a, "solaris")
	# walk across on foot
	var start: Vector3 = centre - nrm * (half + 1.0)
	w.place_player(start.x, start.z)
	w.player.set_look(atan2(-nrm.x, -nrm.z), 0.0)
	w.player.input_move = Vector2(0, 1)
	var low := 1e9
	var crossed := false
	for i in 900:
		await tree.physics_frame
		var pp: Vector3 = w.player.global_position
		if float(river.closest(pp)["dist"]) < river.width * 0.5:
			low = minf(low, pp.y - Player.CAPSULE_HALF_HEIGHT)
		if (pp - centre).dot(nrm) > half + 0.5:
			crossed = true
			break
	assert_true(crossed, "the explorer walks over the arch to the far bank")
	assert_true(low > centre.y + 1.0, "and stays above the river bed on the way (lowest %.1f, surface %.1f)" % [low, centre.y])
	w.queue_free()

# ------------------------------------------------------------------ 9. acid creek
## §4.5: "용암 강 / 황산 개울(파이로)" — Pyro has a second, small river of pH 1 acid.
func test_pyro_acid_creek() -> void:
	var hf := HeightField.load_planet("pyro")
	assert_true(hf.creek_line.size() >= 15, "Pyro's terrain carries its acid creek (%d pts)" % hf.creek_line.size())
	assert_eq(HeightField.load_planet("aether").creek_line.size(), 0, "other worlds have one river")
	var w = await _fake("pyro")
	var rs := _river_system(w)
	var creek: River = rs.creek
	assert_true(creek != null and creek.kind == "acid", "a second river, of acid")
	if creek == null:
		w.queue_free()
		return
	assert_true(creek.width < rs.river.width * 0.5, "a narrow creek (%.0f m)" % creek.width)
	assert_true(w.get_meta("creek", null) == creek, "the world knows its creek")
	var cm: MeshInstance3D = rs.find_child("CreekMesh", true, false)
	assert_true(cm != null, "the creek is drawn")
	if cm:
		var m: ShaderMaterial = cm.mesh.surface_get_material(0)
		assert_eq(m.shader, load("res://shaders/river.gdshader"), "with the river shader")
		assert_eq(int(m.get_shader_parameter("kind")), RiverSystem.SHADER_KIND["acid"], "in its acid look")
		assert_true((m.get_shader_parameter("liquid_color") as Color).is_equal_approx(Color(RiverSystem.LIQUID["acid"][0])), "acid colours")
	var mid: Array = hf.creek_line[hf.creek_line.size() / 2]
	w.place_player(float(mid[0]), float(mid[1]))
	var feet: Vector3 = w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	assert_true(creek.is_inside(feet), "standing in the creek")
	assert_false(rs.river.is_inside(feet), "not in the lava river")
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	rs._physics_process(1.0)
	var bare := 100.0 - GameState.suit
	assert_true(bare > 4.0, "pH 1 acid corrodes the suit (%.1f in 1 s)" % bare)
	assert_true(notes.has("acid"), "the acid science note: %s" % [notes])
	Events.science_note.disconnect(cb)
	GameState.suit = 100.0
	GameState.owned["acid_seal"] = true
	rs._physics_process(1.0)
	assert_near(100.0 - GameState.suit, bare * Items.RESIST_FACTOR, 0.01, "the acid seal cuts it")
	w.queue_free()

# ------------------------------------------------------------------ 10. tidal-lock bands
func _band(hf: HeightField, to_sun: Vector3, d: float) -> Dictionary:
	var dir := Vector2(to_sun.x, to_sun.z).normalized()
	var counts := {}
	for i in 101:
		var t := -500.0 + i * 10.0
		var p := dir * d + dir.orthogonal() * t
		var b := hf.biome_at(p.x, p.y)
		counts[b] = counts.get(b, 0) + 1
	return counts

## v3 §2 Terminus: "낮 쪽은 그을린 사막, 밤 쪽은 얼음 벌판, 그 경계에서만 생명이 산다" — baked biomes.
func test_tidal_lock_biome_bands() -> void:
	var L: Dictionary = Layout.get_planet("terminus")
	assert_true(L.get("tidal_lock", false), "Terminus is tidally locked")
	assert_near(float(L.get("sun_az", -1.0)), float(Planets.ALL["terminus"]["sky"]["sun_az"]), 0.001, "the baker's fixed sun is the sky's sun")
	var hf := HeightField.load_planet("terminus")
	var to_sun := SkyWeather.dir_from(float(Planets.ALL["terminus"]["sky"]["sun_az"]), 0.0)
	var day := _band(hf, to_sun, 450.0)
	var night := _band(hf, to_sun, -450.0)
	var belt := _band(hf, to_sun, 60.0)
	assert_true(day.get(HeightField.BIOME_DAY, 0) > 50, "scorched desert on the day side: %s" % [day])
	assert_eq(day.get(HeightField.BIOME_NIGHT, 0), 0, "no ice under the sun")
	assert_true(night.get(HeightField.BIOME_NIGHT, 0) > 50, "ice on the night side: %s" % [night])
	assert_eq(night.get(HeightField.BIOME_DAY, 0), 0, "no desert in the dark")
	assert_eq(belt.get(HeightField.BIOME_DAY, 0) + belt.get(HeightField.BIOME_NIGHT, 0), 0, "the terminator belt is neither: %s" % [belt])
	assert_true(belt.get(HeightField.BIOME_PLAIN, 0) > 20, "the habitable belt is open plain")
	var aether := HeightField.load_planet("aether")
	assert_false(aether.biome.has(HeightField.BIOME_DAY) or aether.biome.has(HeightField.BIOME_NIGHT), "only tidally locked worlds get the bands")
	var PW = load("res://scripts/world/planet_world.gd")
	assert_true(PW.biome_name(HeightField.BIOME_DAY, true).contains("사막"), "the HUD names the day side")
	assert_true(PW.biome_name(HeightField.BIOME_NIGHT, true).contains("얼음"), "and the night side")
	assert_true(PW.biome_name(HeightField.BIOME_PLAIN, true).contains("경계"), "and the terminator belt")
	assert_eq(PW.biome_name(HeightField.BIOME_PLAIN, false), "평원", "plains elsewhere stay plains")

func test_world_knows_its_giant_trees() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _world("verdant")
	var hd: HazardDirector = w.find_child("HazardDirector", true, false)
	assert_true(hd.trees.size() > 100, "Verdant's giant trees are known to the storm (%d)" % hd.trees.size())
	w.queue_free()
	await tree.process_frame
