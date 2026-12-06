extends "res://tests/test_case.gd"
## v4.2 T1 (spec v4.2 §3, §9): the science-note popup (10 s, closed by the interact key, a compact
## card at the top of the screen) and the deferred v4.1 minors N1, N2, N4, N5, N6, N7, N9, N10, N11.

const HUDScript = preload("res://scripts/ui/hud.gd")

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

func _settle(sec: float = 0.5) -> void:
	await tree.create_timer(sec).timeout
	await tree.process_frame

# ------------------------------------------------------------------ science note (§3)
## A note stays 10 s (still open at 9 s), each new note gets its own 10 s, and the interact key
## (E, the touch '상호' button) closes it — that press does nothing else.
func test_note_closes_after_10s_and_on_interact() -> void:
	var hud = HUDScript.new()
	var vp := _in_viewport(Vector2i(1280, 720), hud)
	await tree.process_frame
	Events.science_note.emit("acid")
	assert_true(hud.science_card.visible, "the note opens")
	hud.tick_cards(9.0)
	assert_true(hud.science_card.visible, "still open at 9 s")
	hud.tick_cards(1.01)
	assert_false(hud.science_card.visible, "closed after 10 s")
	# a queued note gets its own 10 s once it shows
	Events.science_note.emit("acid")
	hud.tick_cards(6.0)
	Events.science_note.emit("crevasse")   # waits behind the open one
	hud.tick_cards(4.01)
	assert_true(hud.science_card.visible and hud._note_id == "crevasse", "the waiting note shows when the first one closes")
	hud.tick_cards(9.0)
	assert_true(hud.science_card.visible, "the second note has a fresh 10 s (9 s in)")
	hud.tick_cards(1.01)
	assert_false(hud.science_card.visible, "and closes after its own 10 s")
	# the interact key closes it and is used up
	assert_false(hud.close_note_by_interact(), "nothing to close: the key is not used")
	Events.science_note.emit("acid")
	Events.science_note.emit("crevasse")
	assert_true(hud.close_note_by_interact(), "a note is open: the key closes it")
	assert_true(hud.science_card.visible and hud._note_id == "crevasse", "the queue goes on: the next note shows")
	assert_true(hud.close_note_by_interact(), "and closes the next one")
	assert_false(hud.science_card.visible, "all closed")
	# the picture card behaves alike: 10 s, closed by the key
	Events.info_card.emit("설계자 벽화", "설명", "")
	assert_true(hud.info_card.visible, "a picture card opens")
	hud.tick_cards(9.0)
	assert_true(hud.info_card.visible, "a picture card is still open at 9 s")
	hud.tick_cards(1.01)
	assert_false(hud.info_card.visible, "and closes after 10 s")
	Events.info_card.emit("설계자 벽화", "설명", "")
	assert_true(hud.close_note_by_interact() and not hud.info_card.visible, "the key closes a picture card too")
	vp.queue_free()
	await tree.process_frame

## The world's interact input (E) and the touch '상호' button go to the note first.
func test_interact_key_and_touch_button_close_the_note_first() -> void:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	w.player = Player.new()
	w.add_child(w.player)
	w.player.set_physics_process(false)
	w.hud = HUDScript.new()
	w.add_child(w.hud)
	await tree.process_frame
	var used := [0]
	w.interactables = [{"pos": w.player.global_position, "r": 50.0, "prompt": "E · 시험", "action": func(): used[0] += 1}]
	var ev := InputEventAction.new()
	ev.action = "interact"
	ev.pressed = true
	Events.science_note.emit("acid")
	w._unhandled_input(ev)
	assert_false(w.hud.science_card.visible, "E closes the note")
	assert_eq(used[0], 0, "and that press does not interact")
	w._unhandled_input(ev)
	assert_eq(used[0], 1, "with no note open, E interacts")
	var touch = load("res://scripts/player/touch_controls.gd").new()
	touch.world = w
	w.add_child(touch)
	Events.science_note.emit("crevasse")
	touch._button("interact", true)
	assert_false(w.hud.science_card.visible, "the touch '상호' button closes the note")
	assert_eq(used[0], 1, "without interacting")
	touch._button("interact", true)
	assert_eq(used[0], 2, "then it interacts again")
	w.queue_free()
	await tree.process_frame

## Review: the cave uses the same HUD, so E (and touch '상호') closes an open note there too and the
## press does not reach the cave's interactables (the exit).
func test_interact_key_closes_the_note_in_a_cave() -> void:
	GameState.reset()
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("pyro")
	cw.hud = HUDScript.new()   # headless_fast builds no HUD
	cw.add_child(cw.hud)
	await tree.process_frame
	var used := [0]
	cw.interactables = [{"pos": cw.player.global_position, "r": 50.0, "prompt": "E · 시험", "action": func(): used[0] += 1}]
	Events.science_note.emit("acid")
	assert_true(cw.hud.science_card.visible, "a note is open in the cave")
	cw.interact()
	assert_false(cw.hud.science_card.visible, "E closes the note in the cave")
	assert_eq(used[0], 0, "and that press does not use the exit")
	cw.interact()
	assert_eq(used[0], 1, "with no note open, E interacts")
	cw.queue_free()
	await tree.process_frame

## Review: the terminal reuses the shop page it built if nothing changed — but a page built wide (3
## columns) must not be reused on a narrow (portrait) screen, and the other way round.
func test_shop_page_follows_a_rotated_screen() -> void:
	GameState.reset()
	GameState.current_planet = "novaterra"
	var term = load("res://scripts/ui/terminal.gd").new()
	var vp := _in_viewport(Vector2i(1280, 720), term)
	await tree.process_frame
	term.open("shop")
	await tree.process_frame
	var cols := func() -> Array:
		return term.find_children("*", "GridContainer", true, false).map(func(g): return g.columns)
	assert_true(cols.call().has(3), "landscape: 3 columns (%s)" % str(cols.call()))
	term.close_terminal()
	vp.size = Vector2i(720, 1280)   # the phone turns
	await tree.process_frame
	term.open("shop")
	await tree.process_frame
	assert_false(cols.call().has(3), "portrait: no 3-column grid left from the wide page (%s)" % str(cols.call()))
	term.close_terminal()
	vp.size = Vector2i(1280, 720)
	await tree.process_frame
	term.open("shop")
	await tree.process_frame
	assert_true(cols.call().has(3), "and back to 3 columns when it turns back (%s)" % str(cols.call()))
	vp.queue_free()
	await tree.process_frame

## The note and picture cards sit at the top: on 1280×720 in the upper part of the screen, about
## half the width, clear of the status panel, the radar and the compass; stacked under the hazard
## band, with the lens-quiz notice under them. 4:3: in the gap between the panels. Portrait: nearly
## full width at the very top (over the top panels for its few seconds, not over the view's middle).
func test_note_card_sits_at_the_top() -> void:
	for sz in [Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(720, 1280), Vector2i(960, 720)]:
		var hud = HUDScript.new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		var tag := "%dx%d" % [sz.x, sz.y]
		var screen := Rect2(Vector2.ZERO, Vector2(sz))
		var status: Rect2 = hud.root.find_child("StatusPanel", true, false).get_global_rect()
		var radar: Rect2 = hud.root.find_child("RadarPanel", true, false).get_global_rect()
		var mode: String = HUDScript.mode_for(Vector2(sz))
		for with_band in [false, true]:
			if with_band:
				Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
				hud._on_quiz_ready()
			Events.science_note.emit("acid")
			await _settle()
			var card: Rect2 = hud.science_card.get_global_rect()
			var t2 := "%s%s" % [tag, " (band)" if with_band else ""]
			assert_true(screen.encloses(card), "%s card on screen (%s)" % [t2, card])
			if mode != "portrait":
				assert_false(card.intersects(status), "%s card clear of the status panel (%s vs %s)" % [t2, card, status])
				assert_false(card.intersects(radar), "%s card clear of the radar (%s vs %s)" % [t2, card, radar])
			if hud.compass.visible:
				assert_false(card.intersects(hud.compass.get_global_rect()), "%s card below the compass" % t2)
			if mode == "wide":
				assert_true(card.end.y < sz.y * 0.45, "%s card in the top part (bottom %.0f)" % [t2, card.end.y])
				assert_true(card.size.x >= sz.x * 0.44 and card.size.x <= sz.x * 0.53, "%s about half the width (%.0f)" % [t2, card.size.x])
			elif mode == "portrait":   # v4.5.1 (M3): from the left edge to the radar column, clear of it
				assert_true(card.size.x >= sz.x * 0.6, "%s most of the width (%.0f)" % [t2, card.size.x])
				assert_false(card.intersects(radar), "%s card clear of the radar column (%s vs %s)" % [t2, card, radar])
				assert_true(card.end.y < sz.y * 0.25, "%s at the very top (%.0f)" % [t2, card.end.y])
			if with_band:
				assert_false(card.intersects(hud.warn_band.get_global_rect()), "%s card under the hazard band" % t2)
				var qt: Rect2 = hud.quiz_toast.get_global_rect()
				assert_false(card.intersects(qt), "%s the quiz notice stacks clear of the card (%s vs %s)" % [t2, qt, card])
			assert_true(hud.note_body.max_lines_visible > 0 and hud.note_body.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING, "%s a long note is cut with …" % t2)
			hud.close_note_by_interact()
			# the picture card takes the same place
			Events.info_card.emit("설계자 벽화", "설명 문장", "")
			await _settle(0.3)
			var ic: Rect2 = hud.info_card.get_global_rect()
			assert_true(absf(ic.position.y - card.position.y) < 1.0 and absf(ic.position.x - card.position.x) < 1.0, "%s the picture card sits where the note does (%s vs %s)" % [t2, ic, card])
			if mode != "portrait":
				assert_false(ic.intersects(status) or ic.intersects(radar), "%s picture card clear of the panels" % t2)
			hud.close_note_by_interact()
		vp.queue_free()
		await tree.process_frame

# ------------------------------------------------------------------ N1
## The sound settings are saved on every change from the moment GameState exists, before its
## _ready (a -s script such as the test runner starts first).
func test_settings_saving_is_connected_before_ready() -> void:
	var gs = load("res://autoload/game_state.gd").new()   # never added to the tree: no _ready
	assert_true(gs.audio_changed.is_connected(gs.save_settings), "audio_changed -> save_settings at creation")
	gs.free()
	assert_true(GameState.audio_changed.is_connected(GameState.save_settings), "the autoload is connected")

# ------------------------------------------------------------------ N10
func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

## The eruption measures the explorer's distance to the lava once per 0.5 s refresh (the HUD
## readout and the shelter decision share it), not twice.
func test_lava_distance_measured_once_per_refresh() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _fake("pyro")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	var er: Eruption = hd.disaster("volcanic_bombs")
	hd.event("volcanic_bombs").force_active()
	w.place_player(er.vent.x + 60.0, er.vent.y)
	for i in 20:
		hd._process(0.1)
	var flow: LavaFlow = er.flow
	assert_true(flow != null and flow.covered() > 5, "the lava runs")
	var q0 := flow.distance_queries
	for i in 50:   # 5 s: ten refreshes
		hd._process(0.1)
	var n := flow.distance_queries - q0
	# ten refreshes: at most one measurement each (none when neither the lava nor the explorer
	# moved since the last); before v4.2 the readout and the shelter check measured it twice
	assert_true(n >= 5 and n <= 11, "at most one distance per refresh (%d in 5 s)" % n)
	var xz := Vector2(w.player.global_position.x, w.player.global_position.z)
	var ctx: Dictionary = er.shelter_ctx(w.player)
	var d := flow.distance_to_lava(xz)
	assert_eq(ctx["in_lava_path"], d < Eruption.PATH_R, "the shelter decision uses the same distance (%.0f m)" % d)
	assert_true(er.lava_dist < INF, "the readout has a distance")
	hd.queue_free()
	w.queue_free()
	await tree.process_frame

## Phones' lava skips the far (macro) layer: its two texture reads sit in a !low_quality branch.
func test_low_quality_lava_skips_the_macro_layer() -> void:
	var code := FileAccess.get_file_as_string(LavaLook.SHADER)
	var at := code.find("texture(crust_albedo, uvm)")
	assert_true(at > 0, "the far layer samples the crust at uvm")
	var block := _block_after(code, "if (!low_quality) {", at)
	assert_true(block.contains("texture(crust_albedo, uvm)") and block.contains("texture(heat_mask, uvm)"), "both far-layer reads are inside the high-quality branch")
	assert_eq(code.count("uvm)"), block.count("uvm)"), "no far-layer read outside it")
	var lo := LavaLook.flow_material(true)
	assert_eq(lo.get_shader_parameter("low_quality"), true, "phones' material sets low_quality")

## The brace block of the last `opener` before `at` that still encloses `at` ("" if none).
func _block_after(code: String, opener: String, at: int) -> String:
	var from := code.rfind(opener, at)
	while from >= 0:
		var depth := 0
		var i := from + opener.length() - 1   # at the "{"
		while i < code.length():
			var c := code[i]
			if c == "{":
				depth += 1
			elif c == "}":
				depth -= 1
				if depth == 0:
					break
			i += 1
		if i > at:
			return code.substr(from, i - from + 1)
		from = code.rfind(opener, from - 1)
	return ""

# ------------------------------------------------------------------ N4
## Open nodes (not done, not queued) of a role's graph whose conditions or dependencies read a key.
func _open_readers(role: String, key: String) -> Array:
	var st: Dictionary = GameState.story
	var all := StoryBook.nodes(role)
	var out := []
	for n in StoryBook.graph(role):
		if st["done"].has(n["id"]) or Story.director.queue.has(n["id"]):
			continue
		var keys := {}
		for c in StoryCheck.node_conds(n):
			StoryCond.state_keys(c, keys)
		for dep in StoryCheck.expand_deps(n, all):
			keys["done:" + String(dep)] = true
		if keys.has(key):
			out.append(n["id"])
	return out

## A change checks again only the scenes and missions that read it: state no node of the role
## reads checks none; a scan checks the nodes that count scans; a finished scene its followers.
func test_story_rechecks_only_dependent_scenes() -> void:
	var d: StoryDirector = Story.director
	d.reset_runtime()
	GameState.reset()
	GameState.start_story("researcher")
	GameState.current_planet = "novaterra"
	var c0 := d.cond_checks
	d.evaluate()
	var total := StoryBook.graph("researcher").size()
	assert_true(d.cond_checks - c0 >= total - 2, "a new story checks every node (%d of %d)" % [d.cond_checks - c0, total])
	for change in [func(): GameState.credits += 40, func(): GameState.current_region = "outskirts",
			func(): GameState.story["vars"]["trust_hana"] = 2, func(): GameState.seen_notes["met:acid_rain"] = true]:
		var p := d.passes
		var n := d.cond_checks
		change.call()
		d.evaluate()
		assert_eq(d.passes, p, "nothing the researcher's nodes read: no walk")
		assert_eq(d.cond_checks, n, "and no node checked")
	for step in [["discovered", func(): GameState.discovered["lumina_mycelia"] = true],
			["done:main_p_arrival", func(): GameState.story["done"]["main_p_arrival"] = true]]:
		var want := _open_readers("researcher", step[0])
		var p := d.passes
		var n := d.cond_checks
		step[1].call()
		d.evaluate()
		assert_true(not want.is_empty() and want.size() < total / 2, "%s: a few readers (%s)" % [step[0], want])
		assert_eq(d.passes, p + 1, "%s: one walk" % step[0])
		assert_eq(d.cond_checks - n, want.size(), "%s: only its readers are checked (%d of %d nodes)" % [step[0], d.cond_checks - n, total])
	# another role reads credits: there a sale checks its credit scenes
	d.reset_runtime()
	GameState.reset()
	GameState.start_story("commercial")
	GameState.current_planet = "novaterra"
	d.evaluate()
	var cw := _open_readers("commercial", "credits")
	var n2 := d.cond_checks
	GameState.credits += 40
	d.evaluate()
	assert_true(not cw.is_empty(), "the trader's story reads credits")
	assert_eq(d.cond_checks - n2, cw.size(), "credits check the trader's %d credit nodes" % cw.size())
	d.reset_runtime()
	GameState.reset()

# ------------------------------------------------------------------ N9
## A meteor shower's cluster keeps up with an explorer sprinting away in a straight line: its
## centre stays near them (it used to fall behind at 1.2 m/s), and strikes still land within reach.
func test_meteor_cluster_keeps_up_with_a_runner() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = await _fake("glacies")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	var m: MeteorShower = hd.disaster("micrometeorites")
	hd.event("micrometeorites").force_active()
	var start: Vector2 = m.pod_xz() + Vector2(-120.0, 40.0)
	w.place_player(start.x, start.y)
	var me := Vector2(w.player.global_position.x, w.player.global_position.z)
	m.place_strike(me)   # the shower's first strike starts the cluster by the explorer
	var speed := 7.0 * 1.6   # a sprint
	var dir := Vector2(1.0, 0.25).normalized()
	var reach := float(m.def["strike_radius"]) * MeteorShower.SHOCK_R
	var every := float(m.def["strike_every"])
	var warn := float(m.def.get("strike_warn", 2.5))
	var worst := 0.0
	var total := 0.0
	var n := 0
	var since := 0.0
	var marked := []   # [impact point, landing time]
	var landed := 0
	var hits := 0
	for i in 200:   # 20 s
		var t := (i + 1) * 0.1
		var p := start + dir * speed * t
		w.place_player(p.x, p.y)
		m.tick(0.1, w.player, false)
		me = Vector2(w.player.global_position.x, w.player.global_position.z)
		if t > 3.0:   # once it has picked up the explorer's pace
			var d := m.cluster.distance_to(me)
			worst = maxf(worst, d)
			total += d
			n += 1
		since += 0.1
		if since >= every:
			since = 0.0
			marked.append([m.place_strike(me), t + warn])
		for s in marked.duplicate():
			if t >= s[1]:
				marked.erase(s)
				landed += 1
				if (s[0] as Vector2).distance_to(me) < reach * 2.0:
					hits += 1
	assert_true(worst < MeteorShower.LEASH, "the centre never falls more than %.0f m behind a sprint (worst %.0f m)" % [MeteorShower.LEASH, worst])
	assert_true(total / n < 20.0, "it stays around the runner (mean %.1f m)" % (total / n))
	assert_true(landed >= 4 and hits * 2 >= landed, "strikes still land near the runner (%d of %d within %.0f m)" % [hits, landed, reach * 2.0])
	# standing still, the cluster still wanders about instead of sitting on the explorer
	w.place_player(start.x, start.y)
	me = Vector2(w.player.global_position.x, w.player.global_position.z)
	var lo := Vector2.INF
	var hi := -Vector2.INF
	for i in 120:
		m.tick(0.5, w.player, false)
		lo = Vector2(minf(lo.x, m.cluster.x), minf(lo.y, m.cluster.y))
		hi = Vector2(maxf(hi.x, m.cluster.x), maxf(hi.y, m.cluster.y))
	assert_true(hi.distance_to(lo) > 8.0, "a still explorer: the centre wanders (%.0f m)" % hi.distance_to(lo))
	hd.queue_free()
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ N5, N6
const VENT := Vector2(-183.5, 558.9)   # Pyro's volcano

func _pyro_flow(low: bool, steps: int) -> LavaFlow:
	var hf := HeightField.load_planet("pyro")
	var lay := Layout.get_planet("pyro")
	var flow := LavaFlow.new()
	flow.setup(hf, VENT, 280.0, 110.0, [{"c": Layout.v2(lay["cave"]["entrance"]), "r": LavaFlow.CAVE_CLEAR},
		{"c": Layout.v2(lay["landing"]), "r": LavaFlow.POD_CLEAR}], low)
	for i in steps:
		flow.step(LavaFlow.EMIT)
	return flow

func _verts(flow: LavaFlow) -> PackedVector3Array:
	var m := flow._mesh.mesh as ArrayMesh
	return m.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] if m != null else PackedVector3Array()

## The eruption rebuilds its lava mesh a slice a frame: a minute of lava (about 12 ms of work on
## high) takes several frames, and the mesh is the one rebuild_mesh() makes at once. A frame's
## slice is SLICE_USEC plus at most the step it is on: the steps stay small (95% under 0.5 ms) and
## the median frame over several rebuilds stays under 2 ms. These are wall-clock times on a
## machine as fast as the reference desktop (the whole rebuild in FULL_REF_MS); when other
## programs load the machine (the whole rebuild measured slower) the bounds stretch by as much,
## and the best of a few rounds counts. Whatever the load, a frame takes a small share of the
## whole rebuild.
const FULL_REF_MS := {"high": 12.0, "low": 6.0}

func test_lava_rebuild_is_spread_over_frames() -> void:
	expect_error("material_get_instance_shader_parameters")
	assert_true(LavaFlow.SLICE_USEC <= 1500, "the slice budget leaves room under 2 ms")
	for low in [false, true]:
		var tag := "low" if low else "high"
		var flow := _pyro_flow(low, 300)
		flow.rebuild_mesh()   # warm (terrain samples are cached)
		var whole := _verts(flow)
		flow.request_rebuild()
		var n := 0
		while flow.rebuilding() and n < 1000:
			flow.rebuild_tick()
			n += 1
		assert_eq(_verts(flow), whole, tag + ": the sliced rebuild draws the same mesh")
		if not low:
			assert_true(n >= 3, tag + ": spread over several frames (%d)" % n)
		var best := [INF, INF, 1.0, INF]   # median frame, 95% step, load scale, whole rebuild (ms)
		for round in 5:
			var fulls := []
			for k in 3:   # the whole rebuild now: how loaded the machine is
				flow.step(LavaFlow.EMIT)
				var t2 := Time.get_ticks_usec()
				flow.rebuild_mesh()
				fulls.append((Time.get_ticks_usec() - t2) / 1000.0)
			fulls.sort()
			var frames := []
			var steps := []
			for r in 6:
				flow.step(LavaFlow.EMIT)
				flow.request_rebuild()
				while flow.rebuilding():
					var t0 := Time.get_ticks_usec()
					flow.rebuild_tick()
					frames.append((Time.get_ticks_usec() - t0) / 1000.0)
				flow.step(LavaFlow.EMIT)
				flow._begin()
				while flow._phase != LavaFlow.Phase.IDLE:
					var t1 := Time.get_ticks_usec()
					flow._unit()
					steps.append((Time.get_ticks_usec() - t1) / 1000.0)
			frames.sort()
			steps.sort()
			var full: float = fulls[1]
			var scale := maxf(1.0, full / float(FULL_REF_MS[tag]))
			var mf: float = frames[frames.size() / 2]
			var p95: float = steps[int(steps.size() * 0.95)]
			if mf / scale < best[0] / best[2]:
				best = [mf, p95, scale, full]
			if mf <= 2.0 and p95 <= 0.5:
				break
		var sc: float = best[2]
		assert_true(best[1] <= 0.5 * sc, tag + ": rebuild steps are small (95%% under %.2f ms; load ×%.1f)" % [best[1], sc])
		assert_true(best[0] <= 2.0 * sc, tag + ": a frame's share of the rebuild: median %.2f ms (at most 2 ms; load ×%.1f, whole rebuild %.1f ms)" % [best[0], sc, best[3]])
		if not low:
			assert_true(best[0] <= best[3] * 0.3, tag + ": a frame takes a small share of the whole rebuild (%.2f of %.1f ms)" % [best[0], best[3]])
		flow.free()
	# the eruption drives it: a request per step, a slice per tick, and the mesh follows the lava
	GameState.reset()
	var w = await _fake("pyro")
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	var er: Eruption = hd.disaster("volcanic_bombs")
	hd.event("volcanic_bombs").force_active()
	for i in 60:
		hd._process(0.1)
	# every mesh the eruption built went through rebuild_tick (a whole rebuild_mesh() counts a build and no
	# slice); how many slices a small mesh takes depends on the machine, so only "at least one each" is fixed
	assert_true(er.flow.builds > 3 and er.flow.slices >= er.flow.builds, "the eruption builds its mesh in slices (%d builds, %d slices)" % [er.flow.builds, er.flow.slices])
	assert_true(_verts(er.flow).size() > 20, "and draws the lava")
	hd.queue_free()
	w.queue_free()
	await tree.process_frame

## Area of the drawn lava sheet (sampled about every 2 m²) under which the terrain rises above it.
func _show_through(flow: LavaFlow) -> Vector2:
	var arr := (flow._mesh.mesh as ArrayMesh).surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var hf = flow._hf
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var under := 0.0
	var total := 0.0
	for k in range(0, idx.size(), 3):
		var a := v[idx[k]]
		var b := v[idx[k + 1]]
		var c := v[idx[k + 2]]
		var area := absf(0.5 * Vector2(b.x - a.x, b.z - a.z).cross(Vector2(c.x - a.x, c.z - a.z)))
		var n := maxi(1, ceili(area * 0.5))
		for j in n:
			var r1 := rng.randf()
			var r2 := rng.randf()
			if r1 + r2 > 1.0:
				r1 = 1.0 - r1
				r2 = 1.0 - r2
			var p := a + (b - a) * r1 + (c - a) * r2
			total += area / n
			if hf.height_at(p.x, p.z) > p.y:
				under += area / n
	return Vector2(under, total)

## Phones' lava sheet covers the terrain: at most 1% of it lets the ground show through (7% in
## v4.1, nodes 19 m apart), at several sizes of the flow, and it never floats more than LIFT_MAX
## above its lava. High quality stays covered too.
func test_low_quality_lava_hides_the_terrain() -> void:
	expect_error("material_get_instance_shader_parameters")
	for low in [true, false]:
		for steps in [60, 140, 300]:
			var flow := _pyro_flow(low, steps)
			flow.rebuild_mesh()
			var st := _show_through(flow)
			var tag := "%s %d steps" % ["low" if low else "high", steps]
			assert_true(st.y > 5000.0, tag + ": a big flow (%.0f m²)" % st.y)
			assert_true(st.x <= st.y * 0.01, tag + ": the terrain shows through %.2f%% of the sheet (at most 1%%)" % (100.0 * st.x / st.y))
			var cols: PackedColorArray = (flow._mesh.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_COLOR]
			var verts := _verts(flow)
			var hf = flow._hf
			var high := 0
			for k in verts.size():
				if cols[k].a > 0.99:
					continue   # thicker than 3 m: the colour no longer tells the thickness
				var over: float = verts[k].y - hf.height_at(verts[k].x, verts[k].z) - cols[k].a * 3.0
				if over > LavaFlow.LIFT + LavaFlow.LIFT_MAX + 0.03:   # (the colour holds 1/255 steps: 1.2 cm)
					high += 1
			assert_eq(high, 0, tag + ": no vertex floats more than %.1f m above its lava" % LavaFlow.LIFT_MAX)
			flow.free()

# ------------------------------------------------------------------ N7, N11
func _world(pid: String, rid: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(pid, rid)
	await tree.physics_frame
	return w

func _drop(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	GameState.reset()

## Height of a drawn mesh over xz (its triangles as laid out, lifted by `lift`), or NAN off it.
func _mesh_y(arr: Array, lift: float, x: float, z: float) -> float:
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var p := Vector2(x, z)
	for k in range(0, idx.size(), 3):
		var a := v[idx[k]]
		var b := v[idx[k + 1]]
		var c := v[idx[k + 2]]
		if minf(a.x, minf(b.x, c.x)) > x or maxf(a.x, maxf(b.x, c.x)) < x or minf(a.z, minf(b.z, c.z)) > z or maxf(a.z, maxf(b.z, c.z)) < z:
			continue
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ac := Vector2(c.x - a.x, c.z - a.z)
		var den := ab.cross(ac)
		if absf(den) < 1e-9:
			continue
		var ap := p - Vector2(a.x, a.z)
		var u := ap.cross(ac) / den
		var w := ab.cross(ap) / den
		if u >= -1e-4 and w >= -1e-4 and u + w <= 1.0001:
			return a.y + (b.y - a.y) * u + (c.y - a.y) * w + lift
	return NAN

## Samples around a river: [edge by the rule, of which not drawn, drawn but not edge, samples].
func _edge_vs_mesh(w: Node, r: River, mi: MeshInstance3D, n: int) -> Array:
	var arr: Array = (mi.mesh as ArrayMesh).surface_get_arrays(0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var edge := 0
	var undrawn := 0
	var missed := 0
	var count := 0
	for i in n:
		var c: Vector3 = r.pts[rng.randi_range(0, r.pts.size() - 1)]
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(r.width * 0.5, r.width * 0.5 + River.EDGE_REACH + 14.0)
		var x := c.x + cos(ang) * dist
		var z := c.z + sin(ang) * dist
		var g: float = w.hf.height_at(x, z)
		var feet := Vector3(x, g, z)
		if r.is_inside(feet):
			continue
		count += 1
		var rule := r.in_edge(feet, g, w.hf.water_level)
		var my := _mesh_y(arr, mi.position.y, x, z)
		var drawn: bool = not is_nan(my) and my > g + 0.05 and g >= w.hf.water_level
		if rule:
			edge += 1
			if not drawn:
				undrawn += 1
		elif drawn:
			missed += 1
	return [edge, undrawn, missed, count]

## The river edge holds exactly where the ribbon is drawn above the ground: Pyro's acid creek (a
## fifth of its edge was undrawn by the old rule) and Aether's tidal river, also in a surge (the
## ribbon rises by the surge, so does the edge). Past the ends of the line there is no edge.
func test_river_edge_follows_the_drawn_ribbon() -> void:
	var w = await _world("pyro")
	var rs = w.get_node("RiverSystem")
	var res := _edge_vs_mesh(w, rs.creek, rs.get_node("CreekMesh"), 1500)
	assert_true(res[0] > 100, "pyro creek: an edge to check (%d of %d samples)" % [res[0], res[3]])
	assert_eq(res[1], 0, "pyro creek: every edge point is under the drawn surface (%d of %d not)" % [res[1], res[0]])
	assert_eq(res[2], 0, "pyro creek: and every drawn wet point is edge")
	var cr: River = rs.creek
	for e in [[0, 1], [cr.pts.size() - 1, cr.pts.size() - 2]]:   # past the source, past the mouth
		var end: Vector3 = cr.pts[e[0]]
		var out := Vector3(end.x - cr.pts[e[1]].x, 0, end.z - cr.pts[e[1]].z).normalized()
		for d in [3.0, 8.0]:
			var q: Vector3 = end + out * d
			var g: float = w.hf.height_at(q.x, q.z)
			assert_false(cr.in_edge(Vector3(q.x, g, q.z), g, w.hf.water_level) and is_nan(cr.ribbon_surface(Vector3(q.x, g, q.z))), "no edge where no ribbon is drawn, %.0f m past an end of the creek" % d)
	await _drop(w)
	w = await _world("aether")
	rs = w.get_node("RiverSystem")
	var r: River = rs.river
	for surge in [0.0, 1.0]:
		r.surge = surge
		rs.mesh_inst.position.y = surge * River.SURGE_HEIGHT   # as RiverSystem draws a surge
		res = _edge_vs_mesh(w, r, rs.mesh_inst, 1500)
		assert_true(res[0] > 100, "aether river (surge %.0f): an edge to check (%d)" % [surge, res[0]])
		assert_eq(res[1], 0, "aether river (surge %.0f): every edge point is under the drawn surface (%d not)" % [surge, res[1]])
		assert_eq(res[2], 0, "aether river (surge %.0f): every drawn wet point is edge (%d not)" % [surge, res[2]])
	# a surge floods ground that is dry at rest, exactly as far as the risen ribbon
	var found := false
	for i in range(4, r.pts.size() - 4, 5):
		var a := r.pts[i]
		var tan := r.pts[i + 1] - r.pts[i - 1]
		var side := Vector2(-tan.z, tan.x).normalized()
		for d in range(int(r.width * 0.5) + 2, int(r.width * 0.5 + River.EDGE_REACH)):
			var p: Vector2 = Vector2(a.x, a.z) + side * d
			var g: float = w.hf.height_at(p.x, p.y)
			var feet := Vector3(p.x, g, p.y)
			r.surge = 0.0
			var dry: bool = not r.in_edge(feet, g, w.hf.water_level) and g > w.hf.water_level
			r.surge = 1.0
			if dry and r.in_edge(feet, g, w.hf.water_level):
				assert_true(g < r.ribbon_surface(feet) - 0.05, "the surge's edge is under the risen ribbon")
				found = true
				break
		if found:
			break
	assert_true(found, "a surge floods dry bank ground that the risen ribbon covers")
	r.surge = 0.0
	await _drop(w)

## Wading across a ford never drowns or traps: from one dry bank, over the ford's causeway stones
## across the deep edges on either side of it (up to 3 m of water) and through the ford, the
## explorer reaches the other bank — walking toward it and jumping where a stone blocks the way —
## with the head out of the water.
func test_ford_crossing_never_drowns_or_traps() -> void:
	for pid in ["aether", "mnemosyne"]:
		var w = await _world(pid)
		var rs = w.get_node("RiverSystem")
		var r: River = rs.river
		assert_true(r.fords.size() > 0, pid + ": the river has a ford")
		var f: Vector2 = r.fords[0]
		var c: Dictionary = r.closest(Vector3(f.x, 0, f.y))
		var t: Vector3 = c["tangent"]
		var nrm := Vector3(t.z, 0, -t.x)
		var centre: Vector3 = c["point"]
		var ends := []
		var deepest := 0.0
		for s in [-1.0, 1.0]:
			for d in range(int(r.width * 0.5), 70):
				var q: Vector3 = centre + nrm * s * float(d)
				var g: float = w.hf.height_at(q.x, q.z)
				var feet := Vector3(q.x, g, q.z)
				if r.in_edge(feet, g, w.hf.water_level):
					deepest = maxf(deepest, r.surface_at(feet) - g)
				elif not r.is_inside(feet):
					ends.append(Vector3(q.x, g, q.z) + nrm * s * 3.0)
					break
		assert_eq(ends.size(), 2, pid + ": dry ground on both sides of the ford")
		assert_true(deepest > PlayerPhysics.SWIM_DEPTH, pid + ": the ford lies between deep edges (%.1f m)" % deepest)
		if ends.size() != 2:
			await _drop(w)
			continue
		var pl: Player = w.player
		var start: Vector3 = ends[0]
		var goal: Vector3 = ends[1]
		pl.global_position = Vector3(start.x, w.hf.height_at(start.x, start.z) + Player.CAPSULE_HALF_HEIGHT + 0.1, start.z)
		pl.velocity = Vector3.ZERO
		pl.controls_enabled = true   # (the fast test world does not hand the controls over)
		var o2 := GameState.oxygen
		var under := 0
		var longest_under := 0
		var reached := false
		var swam := false
		var waded := false
		var stuck := 0
		var jumps := 0
		var last := pl.global_position
		for i in 60 * 50:   # 50 s
			var to := Vector2(goal.x - pl.global_position.x, goal.z - pl.global_position.z)
			if to.length() < 3.0:
				reached = true
				break
			pl.set_look(atan2(-to.x, -to.y), 0.0)
			pl.input_move = Vector2(0, 1)
			# like a player: blocked by a stone of the ford's causeway, jump up onto it
			stuck = stuck + 1 if Vector2(pl.velocity.x, pl.velocity.z).length() < 1.0 or pl.global_position.distance_to(last) < 0.02 else 0
			last = pl.global_position
			if stuck > 10 and pl.is_on_floor():
				pl.touch_jump = true
				jumps += 1
				stuck = 0
			await tree.physics_frame
			var feet := pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
			swam = swam or pl.swimming
			waded = waded or (r.is_inside(feet) and r.in_ford(feet))
			if pl.camera.global_position.y < r.surface_at(feet) and (r.is_inside(feet) or r.in_edge(feet, w.hf.height_at(feet.x, feet.z), w.hf.water_level)):
				under += 1
				longest_under = maxi(longest_under, under)
			else:
				under = 0
		pl.input_move = Vector2.ZERO
		assert_true(reached, "%s: across the ford to the far bank (stopped %.0f m short at %s, %d jumps)" % [pid, Vector2(goal.x - pl.global_position.x, goal.z - pl.global_position.z).length(), pl.global_position, jumps])
		assert_true(waded, "%s: waded the ford (swam %s, %d jumps onto its stones)" % [pid, swam, jumps])
		assert_true(longest_under < 30, "%s: the head never stays under water (%d frames at most)" % [pid, longest_under])
		assert_true(GameState.oxygen > o2 - 1.0, "%s: no drowning (o2 %.1f → %.1f)" % [pid, o2, GameState.oxygen])
		await _drop(w)
