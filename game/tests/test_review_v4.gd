extends "res://tests/test_case.gd"
## Regression tests for the v4 final review findings.

const Planets = preload("res://data/planets.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")
const DT := 1.0 / 60.0

func _fake(id: String) -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

# C1: a boulder at rest is a rock, not a weapon — walking into it must not hurt
func test_resting_boulder_does_not_hurt_a_walker() -> void:
	assert_eq(Boulder.impact_speed(Vector3.ZERO, Vector3(1, 0, 0)), 0.0, "a resting boulder hits with no speed")
	assert_near(Boulder.impact_speed(Vector3(-8, 0, 0), Vector3(-1, 0, 0)), 8.0, 0.001, "rolling at the explorer at 8 m/s")
	assert_eq(Boulder.impact_speed(Vector3(8, 0, 0), Vector3(-1, 0, 0)), 0.0, "rolling away does not hit")
	expect_error("material_get_instance_shader_parameters")
	var w = await _fake("aether")
	var pl: Player = w.player
	var spot := Vector2.INF
	for r in range(20, 400, 7):
		for k in 24:
			var p := Vector2(cos(TAU * k / 24.0), sin(TAU * k / 24.0)) * r
			if w.hf.height_at(p.x, p.y) > w.hf.water_level + 3.0 and PlayerPhysics.slope_deg(w.hf.normal_at(p.x, p.y)) < 3.0 \
					and PlayerPhysics.slope_deg(w.hf.normal_at(p.x + 6.0, p.y)) < 3.0 and PlayerPhysics.slope_deg(w.hf.normal_at(p.x + 3.0, p.y)) < 3.0:
				spot = p
				break
		if spot != Vector2.INF:
			break
	w.place_player(spot.x, spot.y)
	var bp := Vector2(spot.x + 6.0, spot.y)
	var bo := Boulder.spawn(w, w, Vector3(bp.x, w.hf.height_at(bp.x, bp.y) + 1.0, bp.y), Vector3.ZERO, 0.9)
	for i in 90:
		await tree.physics_frame
	var suit0 := GameState.suit
	pl.set_look(atan2(-1.0, 0.0), 0.0)   # face +x, toward the boulder
	pl.input_move = Vector2(0, 1)
	for i in 180:
		await tree.physics_frame
	pl.input_move = Vector2.ZERO
	assert_true(GameState.suit >= suit0 - 0.5, "walking 3 s into a resting boulder costs nothing (suit %.1f → %.1f)" % [suit0, GameState.suit])
	if is_instance_valid(bo):
		bo.queue_free()
	w.queue_free()
	await tree.process_frame

# I3: the tsunami flood rises over seconds, and a floating explorer whose head goes under bobs up
func test_tsunami_flood_rises_over_seconds() -> void:
	var at0: float = Tsunami.level_offset(HazardEvent.ACTIVE, 0.5, 9.0, true, 0.0)
	var at_half: float = Tsunami.level_offset(HazardEvent.ACTIVE, 0.5, 9.0, true, Tsunami.FLOOD_RISE_SEC * 0.5)
	var at_end: float = Tsunami.level_offset(HazardEvent.ACTIVE, 0.5, 9.0, true, Tsunami.FLOOD_RISE_SEC)
	assert_true(Tsunami.FLOOD_RISE_SEC >= 4.0, "the sea takes seconds to rise (%.1f s)" % Tsunami.FLOOD_RISE_SEC)
	assert_true(at0 < 1.0, "at the front's arrival the sea is still low (%.1f m)" % at0)
	assert_true(at_half > at0 and at_half < at_end, "halfway it is rising (%.1f m)" % at_half)
	assert_near(at_end, 9.0, 0.01, "then the full flood")

func test_head_under_water_bobs_up_without_space() -> void:
	var w = await _fake("aether")
	w.use_liquid = true
	var hf: HeightField = w.hf
	var spot := Vector2.INF
	for x in range(-700, 700, 9):
		for z in range(-700, 700, 9):
			if hf.height_at(x, z) < hf.water_level - 9.5:
				spot = Vector2(x, z)
				break
		if spot != Vector2.INF:
			break
	var pl: Player = w.player
	pl.global_position = Vector3(spot.x, hf.water_level - 8.0 + Player.CAPSULE_HALF_HEIGHT, spot.y)
	pl.velocity = Vector3.ZERO
	pl.touch_jump_held = false
	var t := 0.0
	while pl.camera.global_position.y < hf.water_level and t < 60.0:
		pl._physics_process(DT)
		t += DT
	assert_true(t < 8.0, "the suit's float brings the head up from 8 m in a few seconds without Space (%.1f s)" % t)
	assert_true(pl.head_under_hint() == "", "and the 'Space로 떠오르기' hint is gone once the head is out")
	w.queue_free()
	await tree.process_frame

# I4: phones simulate the lava flow on a coarser grid and rebuild its mesh less often
func test_lava_flow_is_cheaper_on_phones() -> void:
	var hi := LavaFlow.new()
	var lo := LavaFlow.new()
	var hf := HeightField.load_planet("pyro")
	hi.setup(hf, Vector2(-212, -171), 220.0, 40.0, [], false)
	lo.setup(hf, Vector2(-212, -171), 220.0, 40.0, [], true)
	assert_eq(hi.N, LavaFlow.N_HIGH, "high quality grid")
	assert_true(lo.N * lo.N <= hi.N * hi.N / 4, "a quarter of the cells on phones (%d vs %d)" % [lo.N, hi.N])
	assert_near(lo.cell * lo.N, hi.cell * hi.N, 0.01, "covering the same ground")
	assert_true(lo.rebuild_every > hi.rebuild_every, "the mesh is rebuilt less often on phones")
	hi.free()
	lo.free()

# I2: no map (main or region) has a sizeable pit you cannot walk out of
func test_no_large_traps_on_any_map() -> void:
	var step := 6.0
	var n := 257
	for pid in Planets.ORDER:
		for rid in Regions.ids(pid):
			var hf := HeightField.load_planet(pid, rid)
			if hf == null or hf.heights.is_empty():
				continue
			var lay: Dictionary = Layout.get_planet(pid) if rid == "main" else Layout.get_region(pid, rid)
			var start := Layout.v2(lay["landing"]) + Vector2(0, 12)
			var clusters := _trap_clusters(hf, Planets.get_planet(pid), pid, start, n, step)
			var biggest: float = clusters.max() * step * step if not clusters.is_empty() else 0.0
			assert_true(biggest <= 600.0, "%s:%s — no trap bigger than 600 m² (biggest %.0f m²)" % [pid, rid, biggest])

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

# I2 safety net: anywhere outside a cave you can call the pod back to you (at a price)
func test_rescue_beacon_brings_you_to_the_pod() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro")
	GameState.science = 500
	w.player.global_position = Vector3(-212, w.hf.height_at(-212, -171) + 2.0, -171)
	assert_true(w.rescue_to_pod(), "the rescue beacon works away from the pod")
	assert_true(w.near_pod(), "the explorer is back at the pod")
	assert_eq(GameState.science, 500 - w.RESCUE_SP, "it costs science points")
	assert_false(w.rescue_to_pod(), "not when already at the pod")
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# M7 (re-graded): a Lyra disaster opens the same note as its disaster module, so the explorer never
# gets two near-identical notes back to back
func test_lyra_disasters_share_the_disaster_notes() -> void:
	var module_note := {"quake": "ps_waves", "tsunami": "tsunami_recede", "meteor": "meteor_terms"}
	var n := 0
	for h in Hazards.DEFS:
		if h.get("planet", "") in ["thalassia", "meteora", "nyx"] and module_note.has(h.get("disaster", "")):
			assert_eq(h["note_id"], module_note[h["disaster"]], "%s opens its module's note" % h["id"])
			n += 1
	assert_true(n >= 5, "the Lyra quakes, tsunami and meteor shower are checked (%d)" % n)
	var Notes = load("res://data/science_notes.gd")
	for dup in ["tsunami_drawback", "quake_ps_waves", "meteor_shower"]:
		assert_false(Notes.ALL.has(dup), "the duplicate note %s is gone" % dup)

# B-C1/B-I2: one Colossus per colossus species and only where the region lists it
func _region_world(pid: String, rid: String) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(pid, rid)
	return w

func test_colossi_spawn_once_and_follow_regions() -> void:
	for key in ["abyssia:ossuary", "thalassia:abyss", "meteora:ring", "nyx:strider", "nyx:sanctum", "thalassia:reef", "thalassia:main", "abyssia:main"]:
		var pr: PackedStringArray = key.split(":")
		var w = await _region_world(pr[0], pr[1])
		var count := {}
		for c in w.creatures:
			if c.species.get("colossal", false):
				assert_true(c is Colossus, "%s: %s is a Colossus, not an ordinary creature" % [key, c.species["id"]])
				count[c.species["id"]] = int(count.get(c.species["id"], 0)) + 1
		for id in count:
			assert_eq(count[id], 1, "%s: one %s" % [key, id])
		var want := []
		if pr[1] == "main":
			want = load("res://data/species.gd").colossi_for(pr[0]).map(func(s): return s["id"])
		else:
			want = Regions.species_for(pr[0], pr[1]).filter(func(s): return s.get("colossal", false)).map(func(s): return s["id"])
		var got := count.keys()
		got.sort()
		want.sort()
		assert_eq(got, want, "%s: the colossi its data lists" % key)
		w.queue_free()
		await tree.process_frame

# B-I3: in a rotated region map the tsunami comes from that map's sea, not the main map's bearing
func test_tsunami_comes_from_the_regions_sea() -> void:
	var w = await _region_world("mnemosyne", "tideflat")
	var hd = w.get_node("HazardDirector")
	var t = null
	for id in hd.disasters:
		if hd.disasters[id] is Tsunami:
			t = hd.disasters[id]
	assert_true(t != null, "the tideflat region has a tsunami")
	if t:
		var lay: Dictionary = w.layout
		var want := Tsunami.bearing(Layout.v2(lay["landing"]), Layout.v2(lay["ocean"]["c"]))
		assert_true(absf(angle_difference(deg_to_rad(t.from_deg), deg_to_rad(want))) < deg_to_rad(5.0), "the wave comes from the region's sea (%.0f° vs %.0f°)" % [t.from_deg, want])
	w.queue_free()
	await tree.process_frame

# B-I4: Architect relics scanned in a region count toward the story's relic missions
func test_region_relics_count_for_the_story() -> void:
	GameState.reset()
	var before := StoryCond.sites_done("relic", {"planet": "aether"})
	GameState.seen_notes["poi_aether_tidal_poi_0"] = true
	assert_eq(StoryCond.sites_done("relic", {"planet": "aether"}), before + 1, "a relic in the tidal plains counts")
	GameState.reset()

# B-I5: a strider's footfall shakes the ground through the world, and the chorister's song brings
# Thalassia's tsunami closer
func test_colossi_drive_the_hazards() -> void:
	var w = await _region_world("abyssia", "main")
	assert_true(w.has_method("quake_at"), "the planet world takes colossus footfalls")
	w.player.shake = 0.0
	w.quake_at(w.player.global_position + Vector3(40, 0, 0), 0.5)
	assert_true(w.player.shake > 0.05, "a nearby footfall shakes the view (%.2f)" % w.player.shake)
	w.queue_free()
	await tree.process_frame
	var t = await _region_world("thalassia", "main")
	var hd = t.get_node("HazardDirector")
	var ev: HazardEvent = hd.event("tsunami_thalassia")
	ev.state = HazardEvent.IDLE
	ev.timer = 200.0
	var chorister = null
	for c in t.creatures:
		if c is Colossus and c.species["id"] == "tide_chorister":
			chorister = c
	assert_true(chorister != null, "the chorister lives on Thalassia")
	if chorister:
		chorister.sang.emit(chorister.global_position)
		assert_true(ev.timer <= 60.0, "after its song a tsunami comes sooner (%.0f s)" % ev.timer)
	t.queue_free()
	await tree.process_frame

func test_strider_step_is_one_footfall() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/creatures/colossus.gd")
	assert_false(src.contains("_footfall(_to[i])"), "one footfall per tripod step, not one per foot")

# B-M8 (re-graded): the role cards show the protagonists' portraits (spec v4 §3)
func test_role_cards_show_portraits() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	for role in t.role_buttons:
		var pics: Array = (t.role_buttons[role] as Control).find_children("*", "TextureRect", true, false).filter(func(r): return r.texture != null)
		assert_true(pics.size() >= 1, "%s card shows its protagonist's portrait" % role)
	t.queue_free()
	await tree.process_frame

# B-M7 (re-graded): the ending only claims what the player did
func test_endings_follow_the_missions() -> void:
	var Commercial = load("res://data/story/commercial.gd")
	for b in Commercial.ENDING["branches"]:
		var always: Array = b["text"].filter(func(l): return l is String)
		for line in always:
			assert_false(String(line).contains("빚 0 CR"), "the debt-free line only shows after paying the debt")
		var unpaid: Array = StoryBook.branch_text(b, {})
		var paid: Array = StoryBook.branch_text(b, {"c_3m2": true})
		assert_eq(unpaid.size(), b["text"].size(), "%s: every paragraph has a text either way" % b["id"])
		assert_false(" ".join(unpaid).contains("빚 0 CR") or " ".join(unpaid).contains("빚도 주인도 없는"), "%s: no debt-free claim before paying" % b["id"])
		assert_false(" ".join(unpaid).contains("되찾은 물수리호"), "%s: no recovered ship before paying" % b["id"])
		assert_true(" ".join(paid) != " ".join(unpaid), "%s: paying the debt changes the ending" % b["id"])
	var Researcher = load("res://data/story/researcher.gd")
	for b in Researcher.ENDING["branches"]:
		assert_false(" ".join(StoryBook.branch_text(b, {})).contains("완성된 계통수"), "%s: no completed tree without the Lyra samples" % b["id"])
		assert_true(" ".join(StoryBook.branch_text(b, {"r_3m1": true})).contains("완성된 계통수"), "%s: the completed tree after them" % b["id"])
	var lines: Array = StoryBook.lines_to_pages("researcher", Researcher.ENDING["lines"], {})
	assert_eq(lines.size(), 2, "one archivist line and the answer")
