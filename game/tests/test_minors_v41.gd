extends "res://tests/test_case.gd"
## v4.1 T1: the minor problems deferred from the v4.0.0 final review (spec v4.1 §2, M1–M10):
## the quake countdown beside the early warning, ash only on dry ground, shelter decisions
## through Disaster.safe and footsteps from real walking, no trap hollow over 150 m² on any map,
## meteor showers that fall in clusters, a story director that skips unchanged state, one cast
## list, sound settings shared by both save slots, region-aware obelisk keys, and tsunami wave
## colours that stay in range.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const Surfaces = preload("res://data/surfaces.gd")
const Characters = preload("res://data/characters.gd")
const Common = preload("res://data/story/common.gd")
const DT := 1.0 / 60.0

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()
	GameState.quality = "high"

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

func _planet_world(pid: String, rid: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(pid, rid)
	return w

## Feet of the explorer (the point the surface rules look at).
func _feet(pl: Player) -> Vector3:
	return pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)

## A flat dry spot whose height above the sea lies in [lo, hi] (searched in rings around the landing).
func _flat_spot(hf: HeightField, lo: float, hi: float, max_deg: float = 6.0) -> Vector2:
	for r in range(20, 700, 6):
		for k in 36:
			var p := Vector2(cos(TAU * k / 36.0), sin(TAU * k / 36.0)) * r
			var h := hf.height_at(p.x, p.y) - hf.water_level
			if h < lo or h > hi:
				continue
			var ok := true
			for q in [p, p + Vector2(4, 0), p + Vector2(-4, 0), p + Vector2(0, 4), p + Vector2(0, -4)]:
				if PlayerPhysics.slope_deg(hf.normal_at(q.x, q.y)) > max_deg:
					ok = false
			if ok:
				return p
	return Vector2.INF

# ------------------------------------------------------------------ M1
## An early warning (archaeologist, AI radar) and then the quake's own P–S countdown: the hazard
## panel shows both, the countdown first, and the banner moves on to the countdown.
func test_quake_countdown_stays_visible() -> void:
	var w = await _fake("abyssia")
	GameState.role_id = "archaeologist"   # senses hazards 50% earlier
	var hd := _director(w)
	w.place_player(0, 12)
	for id in hd.events:   # only the quake runs
		hd.events[id].timer = 1.0e6
	var ev := hd.event("tidal_quake")
	var lead := HazardDirector.warning_lead(float(ev.def["warn_sec"]))
	assert_true(lead > 0.0, "the archaeologist gets an early warning")
	ev.timer = lead - 0.5
	var banners := []
	var cb := func(_id, _sec, text): banners.append(String(text))
	Events.hazard_warning.connect(cb)
	hd._process(0.1)
	assert_true(banners.size() == 1 and banners[0].contains("조기 경보"), "an early warning: %s" % [banners])
	assert_true(hd.status_text().contains("조기 경보"), "the panel says so too: " + hd.status_text())
	hd._process(ev.timer + 0.05)   # the P wave arrives
	hd._process(0.1)
	Events.hazard_warning.disconnect(cb)
	assert_eq(ev.state, HazardEvent.WARNING, "the quake warns")
	var lines: PackedStringArray = hd.status_text().split("\n")
	var cd := -1
	var early := -1
	for i in lines.size():
		if cd < 0 and lines[i].contains("P파 감지 — S파까지"):
			cd = i
		if early < 0 and lines[i].contains("조기 경보"):
			early = i
	assert_eq(cd, 0, "the countdown is the first line: %s" % [lines])
	assert_true(early > cd, "the early warning stays on the panel below it: %s" % [lines])
	var q: Quake = hd.disaster("tidal_quake")
	assert_true(lines[0].contains("%d초" % int(ceil(ev.timer))) and lines[0].contains("%d km" % int(round(q.distance_km))), "seconds to the S wave and the distance: " + lines[0])
	assert_true(banners.size() >= 2 and banners[-1].contains("P파 감지 — S파까지"), "the banner shows the countdown, not the early warning: %s" % [banners])
	w.queue_free()

# ------------------------------------------------------------------ M2
## Ash coats dry ground only: not the sea or a lake, not a river or creek, not a rock you stand on.
func test_ash_only_on_dry_ground() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("pyro")
	var hd := _director(w)
	w.place_player(0, 12)
	var creek := River.new()
	creek.setup(w.hf.meta["creek_line"], 7.0, "acid")
	w.add_child(creek)
	w.set_meta("creek", creek)
	var er: Eruption = hd.disaster("volcanic_bombs")
	hd.event("volcanic_bombs").force_active()
	assert_true(er.ash_falling(), "ash falls")
	var dry := _feet(w.player)
	assert_eq(er.surface_override(dry), "ash", "dry ground turns to ash")
	assert_eq(TerrainSurface.at(w, dry), "ash", "and the surface rules say so")
	var hf: HeightField = w.hf
	var sea := Vector3.INF
	for r in range(40, 700, 10):
		for k in 24:
			var p := Vector2(cos(TAU * k / 24.0), sin(TAU * k / 24.0)) * r
			if sea == Vector3.INF and hf.height_at(p.x, p.y) < hf.water_level - 1.0:
				sea = Vector3(p.x, hf.water_level - 0.4, p.y)
	assert_true(sea != Vector3.INF, "found the lava sea")
	assert_eq(er.surface_override(sea), "", "no ash in the sea")
	var mid: Array = w.hf.meta["creek_line"][w.hf.meta["creek_line"].size() / 2]
	var wade := Vector3(float(mid[0]), hf.height_at(float(mid[0]), float(mid[1])) + 0.1, float(mid[1]))
	assert_true(creek.is_inside(wade), "standing in the creek")
	assert_eq(er.surface_override(wade), "", "no ash in a creek")
	assert_eq(TerrainSurface.at(w, wade), "shallow", "it is shallow water")
	var on_rock := dry + Vector3(0, 1.5, 0)
	assert_eq(er.surface_override(on_rock), "", "no ash on a prop")
	assert_eq(TerrainSurface.at(w, on_rock), "rock", "a rock is rock")
	hd.event("volcanic_bombs").force_warning()
	assert_eq(er.surface_override(dry), "", "no ash before the eruption")
	w.queue_free()

# ------------------------------------------------------------------ M3a
## Each disaster decides "safe" (HUD and damage) through Disaster.safe on its own shelter context.
func test_disaster_shelter_uses_safe() -> void:
	expect_error("material_get_instance_shader_parameters")
	# eruption: safe from the lava off its path on high ground; ash wears the suit unless under a roof
	var w = await _fake("pyro")
	var hd := _director(w)
	var er: Eruption = hd.disaster("volcanic_bombs")
	hd.event("volcanic_bombs").force_active()
	var hf: HeightField = w.hf
	var high := _flat_spot(hf, Eruption.HIGH_M + 2.0, 200.0, 25.0)
	assert_true(high != Vector2.INF, "found high ground")
	var cases := [[Vector2(0, 12), false], [high, false], [Vector2(0, 12), true]]
	var seen := {}
	for c in cases:
		w.place_player(c[0].x, c[0].y)
		w.cave = c[1]
		er.tick(0.6, w.player, false)   # refreshes the module's shelter decision
		var ctx: Dictionary = er.shelter_ctx(w.player)
		var safe := Disaster.safe("eruption", ctx)
		assert_eq(er.safe_now, safe, "eruption at %s (cave %s): the module's decision is Disaster.safe" % [c[0], c[1]])
		var wear: float = er.exposure(_feet(w.player), bool(c[1])).get("suit", 0.0)
		assert_eq(wear > 0.0, not bool(c[1]), "ash wear unless under a roof (%s, ctx %s)" % [c[0], ctx])
		seen[safe] = true
	w.cave = false
	assert_true(seen.has(true) and seen.has(false), "both safe and unsafe places were checked")
	w.place_player(0, 12)
	assert_false(er.shelter_ctx(w.player)["high"], "the landing is low ground")
	w.place_player(high.x, high.y)
	assert_true(er.shelter_ctx(w.player)["high"], "high ground counts as high")
	w.queue_free()
	# tsunami: hit by the wave unless safe (above the flood height)
	w = await _fake("aether")
	hd = _director(w)
	var ts: Tsunami = hd.disaster("aether_tsunami")
	hd.event("aether_tsunami").force_active()
	var above := _flat_spot(w.hf, ts.flood_h() + 3.0, ts.flood_h() + 30.0, 20.0)
	for p in [Vector2(0, 12), above]:
		w.place_player(p.x, p.y)
		var ctx: Dictionary = ts.shelter_ctx(w.player)
		assert_near(float(ctx["h"]), ts.height_above_sea(), 0.01, "ctx height above the sea")
		assert_near(float(ctx["flood_h"]), ts.flood_h(), 0.001, "ctx flood height")
		var hits := ts.hit_count
		ts._arrive(w.player)
		assert_eq(ts.hit_count > hits, not Disaster.safe("tsunami", ctx), "tsunami at %s: hit only when not safe" % p)
	w.queue_free()
	# quake: rock fall and the cave mouth only where Disaster.safe says no
	w = await _fake("abyssia")
	hd = _director(w)
	var q: Quake = hd.disaster("tidal_quake")
	hd.event("tidal_quake").force_active()
	var mouth: Vector2 = q.cave_xz() + Vector2(4, 0)
	var open := Vector2.INF
	var below := Vector2.INF
	for r in range(40, 600, 15):
		for k in 24:
			var p := Vector2(cos(TAU * k / 24.0), sin(TAU * k / 24.0)) * r
			if w.hf.height_at(p.x, p.y) < w.hf.water_level + 2.0 or p.distance_to(q.cave_xz()) < 60.0:
				continue
			var steep: bool = q.shelter_ctx(_at(w, p))["steep_above"]
			if not steep and open == Vector2.INF:
				open = p
			elif steep and below == Vector2.INF:
				below = p
	assert_true(open != Vector2.INF and below != Vector2.INF, "found open ground and a spot under a slope")
	for p in [open, below, mouth]:
		w.place_player(p.x, p.y)
		q.tick(0.6, w.player, false)
		var ctx: Dictionary = q.shelter_ctx(w.player)
		var safe := Disaster.safe("quake", ctx)
		assert_eq(q.safe_now, safe, "quake at %s: the module's decision is Disaster.safe (%s)" % [p, ctx])
		var suit := GameState.suit
		q.tick(0.5, w.player, false)
		if bool(ctx["near_cave_mouth"]):
			assert_true(GameState.suit < suit, "falling rock at the cave mouth")
	assert_true(q.shelter_ctx(_at(w, mouth))["near_cave_mouth"], "the cave mouth is near the cave mouth")
	assert_true(q.status_lines()[0].contains("절벽") or q.status_lines()[0].contains("평지"), "the HUD guides to open ground")
	w.queue_free()
	# meteor: the shockwave shoves only when Disaster.safe says the impact reaches you
	w = await _fake("glacies")
	hd = _director(w)
	var m: MeteorShower = hd.disaster("micrometeorites")
	hd.event("micrometeorites").force_active()
	w.place_player(60, 60)
	var r := float(m.def["strike_radius"])
	for d in [r * 0.5, r * 2.0, r * 3.5]:
		var at: Vector3 = w.player.global_position + Vector3(d, 0, 0)
		var ctx: Dictionary = m.shelter_ctx(w.player, at)
		var v0: Vector3 = w.player._impulse
		m.on_impact({"pos": at}, w.player.global_position, false)
		var shoved: bool = (w.player._impulse - v0).length() > 0.01
		assert_eq(shoved, not Disaster.safe("meteor", ctx), "meteor %.1f m away: shoved only when not safe (%s)" % [d, ctx])
	w.queue_free()

## A stand-in explorer at a ground point (shelter_ctx reads only its position).
func _at(w: Node, p: Vector2) -> Node3D:
	var n := Node3D.new()
	w.add_child(n)
	n.global_position = Vector3(p.x, w.hf.height_at(p.x, p.y) + Player.CAPSULE_HALF_HEIGHT, p.y)
	n.queue_free()
	return n

# ------------------------------------------------------------------ M3b
## Walking on a real planet: every footstep Audio plays is the sound of the ground under the boots
## (frosted snow on Glacies' lowland, a splash in its shallow methane).
func test_footsteps_play_the_ground_underfoot() -> void:
	var w = await _planet_world("glacies")
	var pl: Player = w.player
	var hf: HeightField = w.hf
	var dry := _flat_spot(hf, 6.0, 14.0, 8.0)
	var wet := Vector2.INF   # knee-deep methane for 10 m toward +z (wading, not swimming), off the thin-ice lake
	for x in range(-660, 660, 6):
		for z in range(-660, 660, 6):
			if wet != Vector2.INF:
				break
			var ok := true
			for zone in w.layout["hazard_zones"]:
				if Vector2(x, z).distance_to(Layout.v2(zone["c"])) < float(zone["r"]) + 20.0:
					ok = false
			for s in [0.0, 3.0, 6.0, 9.0, 12.0]:
				var d: float = hf.water_level - hf.height_at(x, z + s)
				if not ok or d < 0.2 or d > 0.8:
					ok = false
					break
			if ok:
				wet = Vector2(x, z)
	assert_true(dry != Vector2.INF and wet != Vector2.INF, "found dry lowland and shallow methane")
	if dry == Vector2.INF or wet == Vector2.INF:
		w.queue_free()
		return
	var played := {}
	for spot in [dry, wet]:
		pl.global_position = Vector3(spot.x, hf.height_at(spot.x, spot.y) + Player.CAPSULE_HALF_HEIGHT + 0.05, spot.y)
		pl.velocity = Vector3.ZERO
		pl.set_look(PI, 0.0)   # face +z
		for i in 20:
			pl._physics_process(DT)
		pl.input_move = Vector2(0, 1)
		var n0: int = Audio.footsteps
		for i in 90:
			pl._physics_process(DT)
			if Audio.footsteps != n0:
				n0 = Audio.footsteps
				var want: String = Surfaces.sound(TerrainSurface.at(w, _feet(pl)))
				assert_eq(Audio.last_footstep, want, "the step at %s sounds like its ground" % _feet(pl))
				played[Audio.last_footstep] = true
		pl.input_move = Vector2.ZERO
	assert_true(played.has("snow"), "snow steps on the lowland (%s)" % [played])
	assert_true(played.has("water"), "splashes in the shallows (%s)" % [played])
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ M4
## No map (main and every region) keeps a hollow you can walk into but not out of that is bigger
## than 150 m² (6 m grid, 35° climb limit, 15° on ice; floating seas can be swum).
func test_no_traps_over_150_m2() -> void:
	var step := 6.0
	var n := 257
	var maps := 0
	for pid in Planets.ORDER:
		for rid in Regions.ids(pid):
			var hf := HeightField.load_planet(pid, rid)
			if hf == null or hf.heights.is_empty():
				continue
			maps += 1
			var lay: Dictionary = Layout.get_planet(pid) if rid == "main" else Layout.get_region(pid, rid)
			var start := Layout.v2(lay["landing"]) + Vector2(0, 12)
			var clusters := _trap_clusters(hf, Planets.get_planet(pid), pid, start, n, step)
			var biggest: float = clusters.max() * step * step if not clusters.is_empty() else 0.0
			assert_true(biggest <= 150.0, "%s:%s — no trap bigger than 150 m² (biggest %.0f m²)" % [pid, rid, biggest])
	assert_true(maps >= 41, "every map checked (%d)" % maps)

func _trap_clusters(hf: HeightField, p: Dictionary, id: String, start: Vector2, n: int, step: float) -> Array:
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
	var kind: String = p.get("liquid", {}).get("kind", "water")
	if PlayerPhysics.floats(kind) and kind != "lava":
		for i in n * n:
			if hh[i] < wet:
				hh[i] = hf.water_level
				lim[i] = 1e6
		wet = -1e9
	var s := clampi(int(round((start.y + 768.0) / step)), 0, n - 1) * n + clampi(int(round((start.x + 768.0) / step)), 0, n - 1)
	var fwd := _flood(hh, lim, n, s, wet, false)
	var back := _flood(hh, lim, n, s, wet, true)
	var trapped := PackedByteArray()
	trapped.resize(n * n)
	for i in n * n:
		trapped[i] = 1 if fwd[i] == 1 and back[i] == 0 else 0
	var sizes := []
	var seen := PackedByteArray()
	seen.resize(n * n)
	for i in n * n:
		if trapped[i] == 0 or seen[i] == 1:
			continue
		var q := PackedInt32Array([i])
		seen[i] = 1
		var head := 0
		while head < q.size():
			var c := q[head]
			head += 1
			for d in [1, -1, n, -n]:
				var o: int = c + d
				if o < 0 or o >= n * n or (absi(d) == 1 and o / n != c / n):
					continue
				if trapped[o] == 1 and seen[o] == 0:
					seen[o] = 1
					q.append(o)
		sizes.append(q.size())
	return sizes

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
			var rise := (hh[o] - hh[c]) if not reverse else (hh[c] - hh[o])
			var from := c if not reverse else o
			if rise <= lim[from]:
				seen[o] = 1
				q.append(o)
	return seen

# ------------------------------------------------------------------ M5
## A meteor shower falls in clusters: strikes gather (Gaussian) around a centre that drifts slowly,
## so 200 strikes aimed anywhere over a 200 m square lie much closer together than 200 strikes
## spread evenly over that square, and none lands on the pod or the cave mouth.
func test_meteor_strikes_cluster() -> void:
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("glacies")
	var hd := _director(w)
	var m: MeteorShower = hd.disaster("micrometeorites")
	var pod := m.pod_xz()
	w.place_player(pod.x + 10.0, pod.y)
	hd.event("micrometeorites").force_active()
	var every := float(m.def["strike_every"])
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var me := Vector2(w.player.global_position.x, w.player.global_position.z)
	var pts: Array[Vector2] = []
	var even: Array[Vector2] = []
	for i in 200:
		pts.append(m.place_strike(me + Vector2(rng.randf_range(-100, 100), rng.randf_range(-100, 100))))
		even.append(me + Vector2(rng.randf_range(-100, 100), rng.randf_range(-100, 100)))
		m.tick(every, w.player, false)   # the time between two strikes: the cluster drifts
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
		assert_true(p.distance_to(pod) >= MeteorShower.CLEAR - 0.01, "never on the pod (%s)" % p)
		assert_true(p.distance_to(m.cave_xz()) >= MeteorShower.CLEAR - 0.01, "never on the cave mouth (%s)" % p)
	var nn_c := _mean_nn(pts)
	var nn_u := _mean_nn(even)
	assert_true(nn_c < 0.7 * nn_u, "clustered strikes lie closer together (%.1f m vs %.1f m spread evenly)" % [nn_c, nn_u])
	assert_true(hi.distance_to(lo) > 4.0 * float(m.def["strike_radius"]), "the cluster still moves about (%.0f m)" % hi.distance_to(lo))
	var near := 0
	for p in pts:
		if p.distance_to(me) < 70.0:
			near += 1
	assert_true(near > 150, "and stays around the explorer (%d of 200 within 70 m)" % near)
	w.queue_free()

func _mean_nn(pts: Array[Vector2]) -> float:
	var total := 0.0
	for i in pts.size():
		var best := INF
		for j in pts.size():
			if i != j:
				best = minf(best, pts[i].distance_to(pts[j]))
		total += best
	return total / pts.size()

# ------------------------------------------------------------------ M6
## evaluate() checks the story graph again only when something a condition reads has changed.
func test_story_evaluate_skips_when_nothing_changed() -> void:
	var d: StoryDirector = Story.director
	d.reset_runtime()
	GameState.start_story("researcher")
	GameState.current_planet = "novaterra"
	d.evaluate()
	var p0: int = d.passes
	var n0: int = d.cond_checks
	assert_true(p0 > 0 and n0 > 0, "the first evaluation walks the graph and checks conditions")
	d.evaluate()
	d.evaluate()
	assert_eq(d.passes, p0, "nothing changed: no second walk")
	assert_eq(d.cond_checks, n0, "and no condition checked again")
	GameState.owned["scanner_mk2"] = true   # (v4.2 N4: the researcher's conditions read items, not credits)
	d.evaluate()
	assert_true(d.passes > p0 and d.cond_checks > n0, "items changed: checked again")
	# v4.2 N4: only a change of state some node reads checks nodes again (test_minors_v42 checks
	# that state no researcher node reads — credits, the region, vars, notes — checks none)
	for change in [func(): GameState.discovered["lumina_mycelia"] = true, func(): GameState.cores["ignis"] = true,
			func(): GameState.captured.append("lumina_mycelia"), func(): GameState.visited["aether"] = true,
			func(): GameState.story["done"]["main_p_arrival"] = true, func(): GameState.current_planet = "aether"]:
		var p1: int = d.passes
		var n1: int = d.cond_checks
		d.evaluate()
		assert_eq(d.passes, p1, "unchanged before the change")
		change.call()
		d.evaluate()
		assert_true(d.passes > p1 and d.cond_checks > n1, "a change of the state the conditions read is checked again")
	var p2: int = d.passes
	d.reset_runtime()   # a cleared queue must be refilled
	GameState.start_story("researcher")
	d.evaluate()
	assert_true(d.passes > p2, "after a reset the graph is checked again")
	d.reset_runtime()

# ------------------------------------------------------------------ M7
## The cast is defined once (the story's cast list); the character table of models and portraits
## follows it: the same people, names and titles.
func test_cast_lists_single_source() -> void:
	assert_eq(Characters.HEROES.keys(), Common.HEROES.keys(), "the same six protagonists")
	for id in Common.HEROES:
		assert_eq(Characters.HEROES[id]["name"], Common.HEROES[id]["name"], id + " name")
		assert_eq(Characters.HEROES[id]["title"], Common.HEROES[id]["title"], id + " title")
	var with_pictures := []
	for id in Common.NPCS:
		if Common.NPCS[id].get("portrait", true) != false:
			with_pictures.append("npc_" + id)
	assert_eq(Characters.NPCS.keys(), with_pictures, "every supporting character with a portrait, and only those")
	for cid in Characters.NPCS:
		var sid: String = cid.trim_prefix("npc_")
		assert_eq(Characters.NPCS[cid]["name"], Common.NPCS[sid]["name"], cid + " name (" + Common.NPCS[sid]["name"] + ")")
		assert_eq(Characters.NPCS[cid]["title"], Common.NPCS[sid]["title"], cid + " title")
		assert_eq(StoryBook.speaker("researcher", sid)["portrait"], Characters.portrait(cid), cid + ": the dialogue shows its portrait")
	for id in Characters.all_ids():
		var c: Dictionary = Characters.info(id)
		assert_true(String(c.get("look", "")) != "" and String(c.get("accent", "")).begins_with("#"), id + " has its portrait look")
	assert_eq(Characters.LOOKS.keys().size(), Characters.all_ids().size(), "no look for anyone outside the cast")

# ------------------------------------------------------------------ M8
## Sound settings live in their own file, shared by the free and the story slot; an old save's
## settings move there once.
func test_audio_settings_shared_between_slots() -> void:
	var sp: String = GameState.settings_path()
	assert_true(sp != GameState.save_path and sp != GameState.slot_path("story"), "a file of its own: " + sp)
	DirAccess.remove_absolute(sp)
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))
	GameState.set_audio("master", 0.8)
	GameState.save_game()                       # the free slot
	GameState.start_story("researcher")
	GameState.set_audio("master", 0.35)
	GameState.set_audio("muted", true)
	GameState.save_game()                       # the story slot
	assert_true(FileAccess.file_exists(sp), "settings.json is written")
	GameState.mode = "free"
	GameState.load_game()
	assert_near(float(GameState.audio["master"]), 0.35, 0.0001, "switching to the free slot keeps the volume")
	assert_true(GameState.audio["muted"], "and the mute")
	GameState.mode = "story"
	GameState.load_game()
	assert_near(float(GameState.audio["master"]), 0.35, 0.0001, "and back to the story slot")
	var saved = JSON.parse_string(FileAccess.get_file_as_string(sp))
	assert_true(saved is Dictionary and absf(float(saved.get("audio", {}).get("master", -1.0)) - 0.35) < 0.0001, "the file holds the setting: %s" % [saved])
	# migration: no settings file yet -> the loaded save's sound settings move there, once
	DirAccess.remove_absolute(sp)
	var old := GameState.to_dict()
	old["audio"] = {"master": 0.2, "sfx": 0.5, "ambience": 0.4, "music": 0.3, "muted": false}
	old.erase("mode")
	GameState.audio = GameState.AUDIO_DEFAULTS.duplicate()
	GameState.from_dict(old)
	assert_near(float(GameState.audio["master"]), 0.2, 0.0001, "an old save's settings are taken over")
	assert_true(FileAccess.file_exists(sp), "and written to settings.json")
	var other := GameState.to_dict()
	other["audio"] = {"master": 0.9, "sfx": 0.9, "ambience": 0.9, "music": 0.9, "muted": true}
	GameState.from_dict(other)
	assert_near(float(GameState.audio["master"]), 0.2, 0.0001, "after that a save's own copy is ignored")
	assert_false(GameState.audio["muted"], "mute too")
	assert_eq(GameState.parse_audio({"master": 2.0})["master"], 1.0, "parse_audio still clamps")
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))
	GameState.audio = GameState.AUDIO_DEFAULTS.duplicate()
	GameState.audio_changed.emit()
	DirAccess.remove_absolute(sp)

# ------------------------------------------------------------------ M9
class _RuinsWorld:
	extends Node3D
	var planet_id := "mnemosyne"
	var region_id := "main"
	var layout: Dictionary
	var hf: HeightField
	var planet: Dictionary
	var poi_targets: Array = []
	var interactables: Array = []
	func _static_box(_p: Vector3, _s: Vector3, _r: float) -> void:
		pass

## Obelisk keys carry the region (as relic keys do): a region's obelisks never share a key with the
## main map's, and the main map keeps its old keys.
func _obelisk_keys(rid: String) -> Array:
	var w := _RuinsWorld.new()
	w.region_id = rid
	w.hf = HeightField.load_planet("mnemosyne", rid)
	var lay: Dictionary = (Layout.get_planet("mnemosyne") if rid == "main" else Layout.get_region("mnemosyne", rid)).duplicate(true)
	lay["ruins"] = [{"type": "obelisk", "c": [90, -70]}, {"type": "obelisk", "c": [-120, 90]}]
	lay.erase("horror")
	lay.erase("floating")
	w.layout = lay
	w.planet = Planets.get_planet("mnemosyne")
	tree.root.add_child(w)
	var r := Ruins.new()
	w.add_child(r)
	r.setup(w)
	var keys := []
	var cb := func(tab: String): keys.append(tab.trim_prefix("puzzle:"))
	Events.open_terminal.connect(cb)
	for it in w.interactables:
		it["action"].call()
	Events.open_terminal.disconnect(cb)
	w.queue_free()
	return keys

func test_obelisk_keys_are_region_aware() -> void:
	var main := _obelisk_keys("main")
	assert_eq(main, ["obelisk_mnemosyne_0", "obelisk_mnemosyne_1"], "the main map keeps its old keys")
	var region := _obelisk_keys("tideflat")
	assert_eq(region, ["obelisk_mnemosyne_tideflat_0", "obelisk_mnemosyne_tideflat_1"], "a region's keys name the region")
	for k in region:
		assert_false(main.has(k), k + " is not a main key")
	# what reads them: story sites, the temple map (v3 migration)
	GameState.seen_notes["poi:" + main[0]] = true
	assert_eq(StoryCond.sites_done("obelisk", {"on": "mnemosyne"}), 1, "an old main key counts for the story")
	GameState.seen_notes["poi:" + region[0]] = true
	assert_eq(StoryCond.sites_done("obelisk", {"on": "mnemosyne"}), 2, "a region obelisk counts too")
	GameState.from_dict(GameState.to_dict())
	assert_true(GameState.seen_notes.has("temple_map:mnemosyne"), "a solved obelisk keeps the temple on the map")
	for k in GameState.seen_notes:
		assert_false(String(k).begins_with("temple_map:") and String(k) != "temple_map:mnemosyne", "no temple key for a region: " + String(k))
	await tree.process_frame

# ------------------------------------------------------------------ M10
## The breaking wave's vertex colours stay in 0..1 for any height and liquid colour, and its foam
## band sits on the crest: a few metres of white on a 60 m wave, not a white face.
func test_wave_colours_stay_in_range() -> void:
	for col in [Color("#0e586e"), Color(1.3, 1.1, 0.4), Color(0.02, 0.02, 0.05)]:
		for h in [3.0, 60.0]:
			var mesh := Tsunami.wave_mesh(h, col, 24)
			var arr := mesh.surface_get_arrays(0)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var cs: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			assert_eq(vs.size(), cs.size(), "a colour per vertex")
			var bad := 0
			for c in cs:
				for ch in [c.r, c.g, c.b, c.a]:
					if ch < 0.0 or ch > 1.0 or is_nan(ch):
						bad += 1
			assert_eq(bad, 0, "colours in 0..1 (h %.0f, %s)" % [h, col])
			var sections := {}
			for i in vs.size():
				var key := snappedf(vs[i].x, 0.01)
				if not sections.has(key):
					sections[key] = []
				sections[key].append(i)
			var band := minf(0.45 * h, 6.0)
			for key in sections:
				var top := -INF
				var top_i := -1
				var foot := INF
				var foot_i := -1
				for i in sections[key]:
					if vs[i].y > top:
						top = vs[i].y
						top_i = i
					if vs[i].y < foot:
						foot = vs[i].y
						foot_i = i
				assert_true(_white(cs[top_i]) >= 0.85, "foam on the crest (h %.0f: %s)" % [h, cs[top_i]])
				assert_true(cs[foot_i].get_luminance() < cs[top_i].get_luminance(), "the foot is darker than the crest")
				for i in sections[key]:
					if _white(cs[i]) >= 0.75:
						assert_true(vs[i].y >= top - band, "white only near the crest (h %.0f: %.1f m below)" % [h, top - vs[i].y])

func _white(c: Color) -> float:
	return minf(c.r, minf(c.g, c.b))
