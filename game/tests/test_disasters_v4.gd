extends "res://tests/test_case.gd"
## v4 T1: natural disasters (spec v4 §4): data fields, phases and precursors, the P–S distance,
## the tsunami's recession, flood height and push, meteor craters and delayed booms, a lava flow
## that runs downhill and spares the caves, shelter rules and phone (low quality) caps.

const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const KINDS := {"eruption": ["flow_len"], "quake": ["magnitude", "rocks"], "tsunami": ["flood_h"], "meteor": ["strike_every", "strike_radius", "crater_r"]}

func before_each(_t) -> void:
	GameState.reset()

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

## Runs the director for `sec` seconds in steps of dt.
func _run(hd: HazardDirector, sec: float, dt: float = 0.1) -> void:
	var n := int(round(sec / dt))
	for i in n:
		hd._process(dt)

# ------------------------------------------------------------------ data
func test_disaster_fields_on_the_planets() -> void:
	var by_planet := {}
	for d in Hazards.DEFS:
		if not d.has("disaster"):
			continue
		var k: String = d["disaster"]
		assert_true(KINDS.has(k), "%s: known disaster kind %s" % [d["id"], k])
		assert_eq(d["kind"], "event", d["id"] + " is an event")
		for f in KINDS.get(k, []):
			assert_true(d.has(f), "%s has %s" % [d["id"], f])
		if k == "quake":
			assert_true(float(d["magnitude"]) >= 0.0 and float(d["magnitude"]) <= 1.0, d["id"] + " magnitude 0..1")
		if k == "meteor":
			assert_true(HazardDirector.is_strikes(d), d["id"] + ": meteors fall as marked strikes")
		assert_true(ScienceNotes.ALL.has(d["note_id"]), d["id"] + " note")
		assert_true(float(d["warn_sec"]) >= 5.0, d["id"] + " warns for 5 s or more")
		assert_true(Education.HOOKS.has("hazard:" + d["id"]) or d["id"] in ["volcanic_bombs", "tidal_quake", "micrometeorites", "meteor_architect"], d["id"] + " has a lens quiz")
		by_planet[d["planet"] + ":" + k] = true
	for want in ["pyro:eruption", "abyssia:quake", "mnemosyne:quake", "aether:tsunami", "mnemosyne:tsunami", "glacies:meteor", "architect:meteor"]:
		assert_true(by_planet.has(want), want)
	for k in KINDS:
		assert_eq(Education.hooked("disaster:" + k, "middle").size(), 1, "a middle-school quiz for the first " + k)
	for n in ["friction_ice", "incline", "terminal_velocity", "buoyancy", "momentum", "plate_volcano", "ps_waves", "tsunami_recede", "meteor_terms"]:
		assert_true(ScienceNotes.ALL.has(n), "science note " + n)
		for lv in ["elementary", "middle", "high"]:
			assert_true(ScienceNotes.text(n, lv).length() > 40, "%s at %s" % [n, lv])
	for key in ["first:ice_slide", "first:steep_slope", "first:swim", "first:sink", "first:terminal", "first:boulder"]:
		for lv in Education.LEVELS:
			assert_eq(Education.hooked(key, lv).size(), 1, "%s has a %s quiz" % [key, lv])

func test_shelter_rules() -> void:
	assert_true(Disaster.safe("eruption", {"cave": true}), "eruption: a cave")
	assert_true(Disaster.safe("eruption", {"high": true}), "eruption: high ground off the flow")
	assert_false(Disaster.safe("eruption", {"high": true, "in_lava_path": true}), "but never in the lava's path")
	assert_false(Disaster.safe("eruption", {}), "out in the ash fall on low ground")
	assert_true(Disaster.safe("quake", {}), "quake: open flat ground")
	assert_false(Disaster.safe("quake", {"steep_above": true}), "not under a cliff")
	assert_false(Disaster.safe("quake", {"near_cave_mouth": true, "cave": true}), "not at the cave mouth")
	assert_true(Disaster.safe("tsunami", {"h": 12.0, "flood_h": 9.0}), "tsunami: above the flood height")
	assert_false(Disaster.safe("tsunami", {"h": 4.0, "flood_h": 9.0, "pod": true, "cave": true}), "the pod and caves do not help below it")
	assert_true(Disaster.safe("meteor", {"in_strike": false}), "meteor: outside the circles")
	assert_true(Disaster.safe("meteor", {"in_strike": true, "pod": true}), "or under the pod shield")
	assert_false(Disaster.safe("meteor", {"in_strike": true}), "not inside a circle")

# ------------------------------------------------------------------ eruption
func test_eruption_phases_and_precursors() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("pyro")
	var hd := _director(w)
	w.place_player(0, 12)
	var er: Eruption = hd.disaster("volcanic_bombs")
	assert_true(er != null, "Pyro's eruption module")
	var vent := Layout.v2(w.layout["craters"][0]["c"])
	assert_true(er.vent.distance_to(vent) < 0.1, "the vent is the volcano")
	var warned := []
	var cb := func(id, sec, text): warned.append([id, sec, text])
	Events.hazard_warning.connect(cb)
	hd.event("volcanic_bombs").force_warning()
	Events.hazard_warning.disconnect(cb)
	assert_true(warned.size() == 1 and String(warned[0][2]).contains("융기"), "the banner names the precursors")
	_run(hd, 5.0)
	assert_true(er.gas.emitting, "volcanic gas streams from the vent")
	assert_true(er.bulge_cm() > 2.0, "the ground bulges (%.1f cm)" % er.bulge_cm())
	assert_true(hd.shake_of(hd.event("volcanic_bombs").def, w.player.global_position) > 0.0, "micro-tremors")
	assert_true(hd.status_text().contains("융기"), "HUD: tiltmeter reading")
	assert_true(GameState.seen_notes.has("plate_volcano"), "plate tectonics note")
	hd.event("volcanic_bombs").force_active()
	_run(hd, 3.0)
	assert_true(er.column.emitting, "ash column")
	assert_true(er.ash_falling(), "ash falls")
	var res := hd.exposure(w.player.global_position, false)
	assert_true(res["visibility"] >= Eruption.ASH_VIS and res["suit"] > 0.0, "ash: lower visibility, suit wear (%s)" % [res])
	assert_near(hd.exposure(w.player.global_position, true)["suit"], 0.0, 0.0001, "no ash wear in shelter")
	assert_eq(TerrainSurface.at(w, w.player.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)), "ash", "the ground turns to ash")
	assert_true(er.flow != null and er.flow.covered() > 10, "a lava flow runs (%d cells)" % (er.flow.covered() if er.flow else 0))
	hd.event("volcanic_bombs").tick(float(hd.event("volcanic_bombs").def["active_sec"]))
	assert_eq(hd.event("volcanic_bombs").state, HazardEvent.COOLDOWN, "cooldown")
	_run(hd, 25.0, 0.5)
	assert_false(er.column.emitting, "the column dies")
	assert_true(er.flow.heat < 0.1, "the lava cools to a crust")
	assert_false(er.ash_falling(), "the ash settles")
	w.queue_free()

func test_eruption_flow_runs_downhill_and_spares_caves() -> void:
	var hf := HeightField.load_planet("pyro")
	var lay := Layout.get_planet("pyro")
	var v := Eruption.find_vent(Hazards.by_id("volcanic_bombs"), lay)
	var cave := Layout.v2(lay["cave"]["entrance"])
	var flow := LavaFlow.new()
	var flow_len := 280.0
	flow.setup(hf, v["c"], flow_len, v["r"], [{"c": cave, "r": LavaFlow.CAVE_CLEAR}, {"c": Layout.v2(lay["landing"]), "r": LavaFlow.POD_CLEAR}])
	assert_true(flow.spill > flow.h[flow.vent] + 1.0, "the caldera fills to its spill notch first (%.1f m deep)" % (flow.spill - flow.h[flow.vent]))
	for i in 175:
		flow.step(LavaFlow.EMIT)
	var top := flow.h[flow.vent] + flow.t[flow.vent]
	var high := -INF
	for i in flow.N * flow.N:
		if flow.t[i] > LavaFlow.SHOW:
			high = maxf(high, flow.h[i])
			var c := flow.centre(i % flow.N, i / flow.N)
			assert_true(c.distance_to(cave) >= LavaFlow.CAVE_CLEAR - flow.cell, "no lava at the cave mouth")
			assert_true(c.distance_to(v["c"]) <= flow_len + flow.cell, "no farther than flow_len")
	assert_true(high <= top + 0.01, "lava never stands on ground above its source surface (%.1f <= %.1f)" % [high, top])
	assert_true(flow.front() > flow_len * 0.4, "it runs a good way down the flank (%.0f m)" % flow.front())
	assert_true(flow.covered() < flow.N * flow.N / 6, "as a band, not a flood (%d cells)" % flow.covered())
	flow.free()

func test_lava_only_flows_down_a_ramp() -> void:
	var ramp := _Ramp.new()
	var flow := LavaFlow.new()
	flow.setup(ramp, Vector2.ZERO, 120.0, 0.0, [])
	for i in 120:
		flow.step(LavaFlow.EMIT)
	var down := 0
	var up := 0
	for i in flow.N * flow.N:
		if flow.t[i] > LavaFlow.SHOW:
			var c := flow.centre(i % flow.N, i / flow.N)
			if c.x > flow.cell:
				down += 1
			elif c.x < -flow.cell * 1.5:
				up += 1
	assert_true(down > 10, "lava runs down the ramp (%d cells)" % down)
	assert_eq(up, 0, "never up it")
	flow.free()

class _Ramp:
	extends RefCounted
	func height_at(x: float, _z: float) -> float:
		return -0.25 * x   # falls toward +x

func test_lava_hurts_on_contact_only() -> void:
	var hf := HeightField.load_planet("pyro")
	var lay := Layout.get_planet("pyro")
	var v := Eruption.find_vent(Hazards.by_id("volcanic_bombs"), lay)
	var flow := LavaFlow.new()
	flow.setup(hf, v["c"], 280.0, v["r"], [])
	for i in 80:
		flow.step(LavaFlow.EMIT)
	var hot := -1
	for i in flow.N * flow.N:
		if flow.t[i] > 0.5:
			hot = i
			break
	var c := flow.centre(hot % flow.N, hot / flow.N)
	assert_true(flow.dps_at(Vector3(c.x, flow.h[hot], c.y)) > 20.0, "standing in hot lava burns")
	assert_eq(flow.dps_at(Vector3(c.x, flow.h[hot] + flow.t[hot] + 3.0, c.y)), 0.0, "a ledge above it does not")
	assert_eq(flow.dps_at(Vector3(v["c"].x + 2000.0, 0, v["c"].y)), 0.0, "far away nothing")
	flow.set_heat(0.1)
	assert_eq(flow.dps_at(Vector3(c.x, flow.h[hot], c.y)), 0.0, "cooled crust does not burn")
	flow.free()

# ------------------------------------------------------------------ quake
func test_ps_gap_and_distance_text() -> void:
	assert_near(Quake.ps_gap(84.0), 84.0 * (1.0 / 3.5 - 1.0 / 6.0), 0.001, "Δt = d (1/v_S - 1/v_P)")
	assert_near(Quake.distance_from_gap(10.0), 84.0, 0.1, "10 s gap ≈ 84 km")
	var line := Quake.warn_line(84.0, 10.0)
	assert_true(line.contains("P파") and line.contains("S파") and line.contains("84 km") and line.contains("10초"), line)

func test_quake_warning_lasts_the_ps_gap() -> void:
	var w = await _fake("abyssia")
	var hd := _director(w)
	w.place_player(0, 12)
	var q: Quake = hd.disaster("tidal_quake")
	var warned := []
	var cb := func(id, sec, text): warned.append([id, sec, text])
	Events.hazard_warning.connect(cb)
	hd.event("tidal_quake").force_warning()
	Events.hazard_warning.disconnect(cb)
	var ev := hd.event("tidal_quake")
	assert_near(ev.timer, q.gap, 0.001, "the warning is the P–S gap (%.1f s)" % q.gap)
	assert_true(q.gap >= 5.0, "at least 5 s")
	assert_near(q.distance_km, Quake.distance_from_gap(q.gap), 0.01, "distance and gap agree")
	assert_true(String(warned[0][2]).contains("%d km" % int(round(q.distance_km))), "banner: " + String(warned[0][2]))
	assert_near(float(warned[0][1]), q.gap, 0.01, "banner counts down the gap")
	assert_true(q.shake() > 0.0 and q.shake() < 0.1, "P wave: a small shake (%.3f)" % q.shake())
	assert_true(GameState.seen_notes.has("ps_waves"), "P/S wave note")
	hd._process(q.gap + 0.05)
	assert_eq(ev.state, HazardEvent.ACTIVE, "then the S wave")
	assert_true(q.shake() > 0.15, "a big shake (%.3f)" % q.shake())
	assert_true(q.cracks.size() > 0, "cracks open")
	assert_true(w.get_meta("cave_blocked", false), "the cave mouth is unsafe while it shakes")
	w.queue_free()

func test_quake_rocks_fall_from_slopes_not_on_open_ground() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("abyssia")
	var hd := _director(w)
	var q: Quake = hd.disaster("tidal_quake")
	var hf: HeightField = w.hf
	var flat := Vector2.INF
	var below := Vector2.INF
	for r in range(40, 600, 15):
		for k in 24:
			var p := Vector2(cos(TAU * k / 24.0), sin(TAU * k / 24.0)) * r
			if hf.height_at(p.x, p.y) < hf.water_level + 2.0:
				continue
			var at := Vector3(p.x, hf.height_at(p.x, p.y), p.y)
			var src = q.rock_source(at)
			if src == null and flat == Vector2.INF:
				flat = p
			elif src != null and below == Vector2.INF:
				below = p
	assert_true(flat != Vector2.INF and below != Vector2.INF, "found open ground and a spot under a slope")
	w.place_player(flat.x, flat.y)
	assert_eq(q.spawn_rock(w.player.global_position), null, "open flat ground: nothing to fall")
	w.place_player(below.x, below.y)
	var b := q.spawn_rock(w.player.global_position)
	assert_true(b != null, "under a slope a boulder breaks loose")
	assert_true(b.global_position.y > w.player.global_position.y + Quake.SOURCE_RISE - 0.1, "from above")
	var n := 0
	for i in 20:
		if q.spawn_rock(w.player.global_position) != null:
			n += 1
	assert_true(Boulder.live_count(tree) <= Boulder.cap(GameState.quality), "never more than the cap (%d)" % Boulder.live_count(tree))
	w.queue_free()

# ------------------------------------------------------------------ tsunami
func test_tsunami_recedes_floods_and_pushes() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("aether")
	var hd := _director(w)
	var ts: Tsunami = hd.disaster("aether_tsunami")
	var base: float = w.hf.water_level
	var fh := ts.flood_h()
	w.place_player(0, 12)   # the landing, ~4 m above the sea
	var h0 := ts.height_above_sea()
	assert_true(h0 < fh, "the landing is below the flood height (%.1f < %.1f)" % [h0, fh])
	hd.event("aether_tsunami").force_warning()
	assert_true(GameState.seen_notes.has("tsunami_recede"), "why the sea recedes")
	_run(hd, float(hd.event("aether_tsunami").def["warn_sec"]) - 0.5)
	assert_true(w.hf.water_level < base - 1.0, "the sea draws back (%.1f m)" % (w.hf.water_level - base))
	assert_true(hd.status_text().contains("해발 %d m" % int(ceil(fh))), "HUD: height to reach — " + hd.status_text())
	var suit := GameState.suit
	hd.event("aether_tsunami").force_active()
	assert_true(ts.wall.visible, "a wave wall comes in")
	var d0 := ts.front_d
	_run(hd, 2.0)
	assert_true(ts.front_d < d0, "it advances")
	_run(hd, float(hd.event("aether_tsunami").def["active_sec"]) * Tsunami.ARRIVE_AT)
	assert_true(ts.arrived, "and arrives")
	assert_true(w.hf.water_level < base + fh - 1.0, "the sea starts rising behind the front")
	_run(hd, Tsunami.FLOOD_RISE_SEC + 0.2)
	assert_near(w.hf.water_level, base + fh, 0.01, "the sea stands flood_h higher")
	assert_eq(ts.hit_count, 1, "the low explorer is hit")
	assert_true(GameState.suit < suit, "and hurt")
	assert_true(Tsunami.flooded(h0, fh) and not Tsunami.flooded(fh + 1.0, fh), "flooded below flood_h only")
	hd.event("aether_tsunami").tick(float(hd.event("aether_tsunami").def["active_sec"]))
	_run(hd, 40.0, 0.5)
	assert_near(w.hf.water_level, base, 0.05, "the water drains back")
	w.queue_free()

func test_tsunami_spares_high_ground() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("aether")
	var hd := _director(w)
	var ts: Tsunami = hd.disaster("aether_tsunami")
	var hf: HeightField = w.hf
	var hi := Vector2.INF
	for r in range(30, 400, 10):
		for k in 24:
			var p := Vector2(cos(TAU * k / 24.0), sin(TAU * k / 24.0)) * r
			if hf.height_at(p.x, p.y) - hf.water_level > ts.flood_h() + 4.0:
				hi = p
				break
		if hi != Vector2.INF:
			break
	w.place_player(hi.x, hi.y)
	hd.event("aether_tsunami").force_active()
	_run(hd, float(hd.event("aether_tsunami").def["active_sec"]) * 0.6)
	assert_true(ts.arrived, "the wave arrived")
	assert_eq(ts.hit_count, 0, "high ground is safe")
	assert_eq(Tsunami.level_offset(HazardEvent.WARNING, 1.0, 9.0, false), -minf(Tsunami.RECEDE_MAX, 3.6), "fully receded at the end of the warning")
	assert_true(absf(Tsunami.bearing(Vector2.ZERO, Vector2(-430, 340)) - 232.0) < 1.0, "Aether's sea lies at 232°")
	w.queue_free()

# ------------------------------------------------------------------ meteors
func test_meteor_crater_shockwave_and_late_boom() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("glacies")
	var hd := _director(w)
	var m: MeteorShower = hd.disaster("micrometeorites")
	w.place_player(60, 60)
	var pod := m.pod_xz()
	assert_true(MeteorShower.safe_site(pod + Vector2(3, 0), m._avoid()).distance_to(pod) >= MeteorShower.CLEAR - 0.01, "never on the pod")
	var cave: Vector2 = m.cave_xz()
	assert_true(MeteorShower.safe_site(cave, m._avoid()).distance_to(cave) >= MeteorShower.CLEAR - 0.01, "nor on the cave mouth")
	var d: Dictionary = Hazards.by_id("micrometeorites")
	hd.event("micrometeorites").force_active()
	hd._spawn_strike(d, w.player.global_position, w.player)
	var s: Dictionary = hd._strikes[-1]
	assert_true(s.has("line") and (s["from"] as Vector3).y > s["pos"].y + 100.0, "a fireball comes in on a slanted path from high up")
	var before := Audio.pending().size()
	var at: Vector3 = s["pos"]
	w.player.global_position = Vector3(at.x + 8.0, w.hf.height_at(at.x + 8.0, at.z) + Player.CAPSULE_HALF_HEIGHT, at.z)
	var v0: Vector3 = w.player._impulse
	hd._impact(s, w.player.global_position, false)
	hd._strikes.erase(s)
	assert_eq(m.craters.size(), 1, "a new crater")
	var cr: Dictionary = m.craters[0]
	assert_near(cr["pos"].y, w.hf.height_at(at.x, at.z), 0.05, "lying on the ground")
	assert_near(cr["r"], float(d["crater_r"]), 0.001, "crater_r from the data")
	assert_true(w.player._impulse.length() > v0.length() + 1.0, "the shockwave shoves (%.1f m/s)" % w.player._impulse.length())
	assert_true(MeteorShower.shock_push(8.0, 5.0) > 0.0 and MeteorShower.shock_push(16.0, 5.0) == 0.0, "out to 3 × the marker radius")
	var booms: Array = Audio.pending().filter(func(e): return e["name"] == "meteor_boom")
	assert_true(Audio.pending().size() > before and booms.size() > 0, "a boom is on its way")
	var dist := Audio.listener_transform().origin.distance_to(at)
	assert_near(float(booms[-1]["t"]), MeteorShower.boom_delay(dist), 0.05, "light first, sound d / 343 s later")
	assert_true(GameState.seen_notes.has("meteor_terms"), "meteoroid / meteor / meteorite note")
	w.queue_free()

func test_meteor_warning_streaks_and_crater_cap() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("architect")
	GameState.quality = "low"
	var hd := _director(w)
	var m: MeteorShower = hd.disaster("meteor_architect")
	assert_true(m.low, "phone quality")
	w.place_player(0, 12)
	hd.event("meteor_architect").force_warning()
	_run(hd, 5.0)
	assert_true(m._streaks.size() > 0 or Audio.pending().any(func(e): return e["name"] == "meteor_boom"), "fireballs in the sky, booms on the way")
	assert_true(hd.status_text().contains("화구"), "HUD: fireballs")
	for i in 12:
		m.add_crater(Vector3(100 + i * 12, 0, 100))
	assert_eq(m.craters.size(), MeteorShower.CRATERS_LOW, "phones keep fewer craters")
	w.queue_free()

# ------------------------------------------------------------------ low quality, any planet
func test_low_quality_caps_and_simple_looks() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("pyro")
	GameState.quality = "low"
	var hd := _director(w)
	var er: Eruption = hd.disaster("volcanic_bombs")
	GameState.quality = "high"
	var hd2 := _director(w)
	var er_hi: Eruption = hd2.disaster("volcanic_bombs")
	assert_true(er.column.amount < er_hi.column.amount and er.ash.amount < er_hi.ash.amount, "fewer ash particles on phones (%d < %d)" % [er.column.amount, er_hi.column.amount])
	hd.event("volcanic_bombs").force_active()
	hd2.event("volcanic_bombs").force_active()
	assert_true(er.flow._mat is ShaderMaterial and er.flow._mat.get_shader_parameter("low_quality") == true, "phones: the lava shader's light branch (v4.1)")
	assert_true(er_hi.flow._mat is ShaderMaterial and er_hi.flow._mat.get_shader_parameter("low_quality") == false, "high: the full lava shader")
	assert_eq(Boulder.cap("low"), 6, "6 boulders on phones")
	w.queue_free()

## A Lyra world adds only data: a disaster on a planet without a volcano or an explicit sea
## bearing still finds its vent (highest peak) and its sea (layout ocean).
func test_disasters_work_from_data_alone() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("glacies")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.world = w
	var defs := [
		{"id": "test_eruption", "name": "분화", "planet": "glacies", "kind": "event", "scope": "global", "dmg": "heat", "suit": 0.0, "o2": 0.0,
			"disaster": "eruption", "flow_len": 150.0, "warn_sec": 6.0, "active_sec": 10.0, "period_sec": 100.0, "note_id": "plate_volcano", "warn_text": "분화"},
		{"id": "test_tsunami", "name": "해일", "planet": "glacies", "kind": "event", "scope": "global", "dmg": "push", "suit": 0.0, "o2": 0.0,
			"disaster": "tsunami", "flood_h": 6.0, "warn_sec": 10.0, "active_sec": 20.0, "period_sec": 200.0, "note_id": "tsunami_recede", "warn_text": "해일"},
		{"id": "test_meteor", "name": "운석", "planet": "glacies", "kind": "event", "scope": "global", "dmg": "impact", "suit": 20.0, "o2": 0.0, "burst": true,
			"disaster": "meteor", "strike_every": 1.0, "strike_radius": 4.0, "crater_r": 4.0,
			"warn_sec": 6.0, "active_sec": 20.0, "period_sec": 100.0, "note_id": "meteor_terms", "warn_text": "운석"},
	]
	hd.configure(defs, [])
	var er: Eruption = hd.disaster("test_eruption")
	var peaks: Array = w.layout["peaks"]
	var top: Dictionary = peaks[0]
	for p in peaks:
		if float(p["h"]) > float(top["h"]):
			top = p
	assert_true(er.vent.distance_to(Layout.v2(top["c"])) < 0.1, "no volcano: the highest peak erupts")
	var ts: Tsunami = hd.disaster("test_tsunami")
	var want := Tsunami.bearing(Layout.v2(w.layout["landing"]), Layout.v2(w.layout["ocean"]["c"]))
	assert_near(ts.from_deg, want, 0.01, "the wave comes from the layout's ocean")
	w.place_player(0, 12)
	hd.event("test_eruption").force_active()
	_run(hd, 2.0)
	assert_true(er.flow.covered() > 0, "and its lava flows")
	var before: float = hd.exposure(w.player.global_position, false)["suit"]
	hd.event("test_meteor").force_active()
	assert_near(hd.exposure(w.player.global_position, false)["suit"], before, 0.0001, "a meteor shower is no global damage")
	_run(hd, 4.0)
	var m: MeteorShower = hd.disaster("test_meteor")
	assert_true(m.craters.size() > 0, "a meteor entry without strike scope still drops marked impacts (%d craters)" % m.craters.size())
	w.queue_free()
