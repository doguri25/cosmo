extends "res://tests/test_case.gd"
## v4.7.1 P: the first run after downloading, tuned again (docs/perf/v4.7.1-first-run.md, technical §5.v471).
##  * the title after the intro (it warms nothing there) sets no warm-up stage up and draws no 3D frame:
##    the frame that builds it drew the stage's sky for nothing — the transition frame outside the
##    covers (P6);
##  * the landing's loading screen draws each light state in one run of frames — the first frame's draws,
##    what is at hand and the view all round together — not a short frame per list (P5);
##  * where it does not draw the whole view all round the landing spot (after the intro's held cuts; at low
##    quality), the idle warm-up takes the recorded view all round before the warp (P1, P3/F7); at high it
##    takes the view all round in its other light states too (the tool lights: scanner and laser) (P2/F6).
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

## A first look that leaves draws behind the explorer: Nova Terra's by somebody who has been there (v4.8.1:
## the very first landing looks at the whole town).
const AWAY := "novaterra"
const PW = preload("res://scripts/world/planet_world.gd")
var _pw: Script = load("res://scripts/world/planet_world.gd")

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.cut_planet = ""
	Warmup.cut_proxies = 0
	Warmup.release()

func _world(id: String, quality: String, fast := false) -> Node:
	GameState.reset()
	GameState.quality = quality
	if id == AWAY:
		GameState.visited[id] = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = fast
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

# ------------------------------------------------------------------ the title after the intro
## The intro ran to its end warming the start planet at its held cuts: the title warms nothing (v4.6), so
## its warm-up sets nothing up and draws no 3D frame — not even the one it starts in. Measured on a first
## run (software GL): that frame, the one that builds the title, drew the stage's sky (a new sky's first
## draw) and built a queue for nothing, 1.0–1.3 s outside the covers on a computer. Another start planet
## chosen there sets it up and warms it. On a later visit (no intro) the title warms at its pace and its
## first frame sets the stage up and draws the sky as before (the boot frame: its first warm frame keeps
## its length).
func test_title_after_the_intro_draws_no_3d_frame_of_its_own() -> void:
	GameState.reset()
	for m in GameState.MODES:   # no saved game: a free slot with progress would start (and warm) its last planet
		DirAccess.remove_absolute(GameState.slot_path(m))
	Warmup.release()
	Warmup.cut_proxies = 12
	Warmup.cut_planet = "novaterra"
	var title = load("res://scenes/title.tscn").instantiate()
	title.standalone = true
	tree.root.add_child(title)
	title.selected_mode = "story"   # (its start planet: the one the intro warmed)
	var pre: WarmupPre = title.start_warmup()
	assert_true(pre.get_viewport().disable_3d, "the title after the intro starts with no 3D frame")
	assert_eq(pre.get_child_count(), 0, "and sets no stage up")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1500 or title.sliding():
		await tree.process_frame
		assert_true(pre.get_viewport().disable_3d, "no 3D frame while it rests")
	assert_eq(pre.get_child_count(), 0, "nothing set up while it rests")
	assert_eq(pre.steps, 0, "nothing warmed")
	title.selected_mode = "free"
	title.selected_planet = "aether"   # (a planet the intro did not warm)
	t0 = Time.get_ticks_msec()
	while pre.steps == 0 and Time.get_ticks_msec() - t0 < 4000:
		await tree.process_frame
	assert_eq(pre.planet, "aether", "another start planet: the stage is set up for it")
	assert_true(pre.steps > 0, "and it warms (%d)" % pre.steps)
	title.queue_free()
	await tree.process_frame
	Warmup.release()
	Warmup.cut_proxies = 0
	Warmup.cut_planet = ""
	title = load("res://scenes/title.tscn").instantiate()
	title.standalone = true
	tree.root.add_child(title)
	pre = title.start_warmup()
	assert_false(pre.get_viewport().disable_3d, "a later visit (no intro): the sky is drawn in the first frame, as before")
	assert_true(pre.get_child_count() > 0, "the stage set up at once")
	title.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ the landing's loading screen
## The passes the loading screen draws: one per light state, in the order the states first come (the
## first frame's, then what is at hand, then the view all round), each list in that order; the shadow
## passes alone are a pass of their own (drawn unlit, shadow only).
func test_loading_passes_are_merged_by_light_state() -> void:
	var e := func(s: String) -> Dictionary: return {"sig": s}
	var groups := {"shadow": [e.call("a")], "": [e.call("b")], "o": [e.call("c")]}
	var hand := {"": [e.call("d")], "o": [e.call("f")], "s": [e.call("g")], "shadow": [e.call("h")]}
	var around := {"o": [e.call("i")], "": [e.call("j")]}
	var passes: Array = _pw.call("warm_passes", [groups, hand, around])
	var got := []
	for p in passes:
		got.append([p[0], p[1].map(func(x): return x["sig"]), p[2].keys()])
	assert_eq(got, [["shadow", ["a", "h"], ["a", "h"]], ["", ["b", "d", "j"], []], ["o", ["c", "f", "i"], []], ["s", ["g"], []]],
		"one pass per light state, the lists in order, the shadow pass shadow only")

## A landing at high quality with no intro this session (a second visit): the loading screen draws the
## first frame's draws, what is at hand and the view all round in one run of frames per light state —
## measured on a second visit (software GL), twelve frames where eight do, and a frame costs 0.25–0.5 s
## besides its compiles. (v4.8: high has one light state and the shadow passes, SteadyLights.)
func test_loading_draws_each_light_state_in_one_run_of_frames() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	var w = await _world("novaterra", "high")
	assert_true(w.warms_around(), "(a second visit: the view all round at the landing)")
	var want := 0
	for st in w.warm_counts:
		want += ceili(w.warm_counts[st] / float(PW.WARM_PER_FRAME))
	assert_true(w.warm_counts.has("os") and w.warm_counts.size() <= 2, "one light state, and the shadow passes (%s)" % [w.warm_counts])
	assert_eq(w.warm_frames, want, "one run of frames per light state (%s)" % [w.warm_counts])
	await _free(w)

## The recorded view all round the landing spot (data/warm_draws.json "around") for this landing, as
## the world's own draws: {sig: [states]} not drawn yet.
func _around_left(w: Node) -> Dictionary:
	var out := {}
	for e in Warmup.draws(w, w.warm_context()):
		for st in w.recorded_around().get(e["sig"], []):
			if not Warmup.drawn_in(e["sig"], st):
				if not out.has(e["sig"]):
					out[e["sig"]] = []
				out[e["sig"]].append(st)
	return out

## Low quality (a phone), no intro this session (a second visit): the loading screen draws none of the
## view all round (v4.7: all of it doubled the loading screen; v4.7.1: filling its frames' room with five
## of the recorded draws lengthened it 2.3 s — each a 0.5 s compile on a phone, docs/perf/v4.7.1-first-run.md);
## the idle warm-up takes the recorded view all round the landing spot first, before the warp (F7: the low
## record's "around" is used there). Measured on a phone's second visit: turning left compiled it in
## 1.0–3.4 s frames.
func test_low_landing_leaves_the_recorded_view_all_round_to_the_idle_frames() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	var rec_n := 0
	for r in Warmup.recorded("low"):
		if not r.get("around", {}).get(AWAY, []).is_empty():
			rec_n += 1
	assert_true(rec_n > 10, "the low record knows the view all round the landing (%d)" % rec_n)
	var w = await _world(AWAY, "low")
	assert_false(w.warms_around(), "(low: not the whole view all round)")
	_assert_around_before_the_warp(w, "low")
	await _free(w)

## ... and after the intro's held cuts at low (a phone's first visit compiled nothing turning round,
## v4.7; its first landing must not get longer).
func test_low_landing_after_the_intro_leaves_the_view_all_round() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	Warmup.cut_planet = AWAY
	var w = await _world(AWAY, "low")
	assert_false(w.warms_around(), "(low: not the whole view all round)")
	_assert_around_before_the_warp(w, "low after the intro")
	await _free(w)

## High quality after the intro's held cuts (a first visit): the loading screen leaves the view all round
## to them (v4.7, warms_around) — v4.7.1 measured putting a few of what they left in the room of its last
## frames: two made that frame 1.7 s longer on a computer (software GL), six made the first landing 1.4 s
## longer (it may grow 0.5 s) — and the idle warm-up takes what they left first, before the warp (P1).
func test_high_landing_after_the_intro_leaves_what_the_cuts_left_to_the_idle_frames() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	Warmup.cut_planet = AWAY
	var w = await _world(AWAY, "high")
	assert_false(w.warms_around(), "(after the intro: not the whole view all round)")
	_assert_around_before_the_warp(w, "high after the intro")
	await _free(w)

## Every recorded view-all-round draw left after the loading screen is in the idle queue before the warp.
func _assert_around_before_the_warp(w: Node, q: String) -> void:
	var left := _around_left(w)
	assert_true(left.size() > 0, "%s: some of the view all round left for the idle frames" % q)
	var early := {}
	for it in w.warm_idle.queue:
		if it.has("warp"):
			break
		if it.has("e"):
			early[it["e"]["sig"] + "#" + it["state"]] = true
	var late := []
	for sig in left:
		for st in left[sig]:
			if not early.has(sig + "#" + st):
				late.append("[%s] %s" % [st, String(sig).left(60)])
	assert_eq(late, [], "%s: the rest of the view all round comes before the warp in the idle queue" % q)

# ------------------------------------------------------------------ the tool lights all round (F6)
## High quality, no intro (a second visit: the landing draws the view all round in the light states it is
## seen in). The loading screen and the idle warm-up's still moments up to the warp done, the explorer
## turns round and holds the scanner, then the laser: no world draw is then in a light state not drawn yet
## (v4.8: high has one, SteadyLights; the method of test_perf_v45's first-tool-use test, all round). The idle
## queue ends with the rest of the world in every light state: drawn to its end the check would hold
## anyway, so it stops at the warp — what the explorer's first still moments warm.
func test_tool_lights_all_round_meet_only_warmed_light_states() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	Warmup.cut_planet = ""
	var w = await _world("verdant", "high")
	assert_true(w.warms_around(), "(no intro: the view all round at the landing)")
	var idle: WarmupIdle = w.warm_idle
	while not idle.queue.is_empty() and not idle.queue[0].has("warp"):
		var it: Dictionary = idle.queue.pop_front()
		if it.has("e"):
			Warmup.mark_drawn(it["e"]["sig"], it["state"])
	var yaw0: float = w.player.yaw
	var pitch0: float = w.player.pitch
	var lit := 0
	var cold := []
	for k in 8:
		w.player.set_look(yaw0 - TAU * k / 8.0, pitch0)
		for i in 2:
			await tree.process_frame
		var before := _world_states(w)
		for tool in ["scanner", "laser"]:
			w.tools.select(tool)
			w.tools.holding = true
			for i in 4:
				await tree.process_frame
			var states := _world_states(w)
			for l in [w.tools.muzzle_light, w.tools.impact_light, w.tools.scan_light]:
				lit += int(l.visible)
			for sig in states:
				if before.has(sig) and Warmup.is_drawn(sig) and not Warmup.drawn_in(sig, states[sig]):
					cold.append("%d° %s %s [%s → %s]" % [k * 45, tool, String(sig).left(60), before[sig], states[sig]])
			w.tools.holding = false
			await tree.process_frame
	w.player.set_look(yaw0, pitch0)
	assert_true(lit >= 16, "the tool lights are on all round (%d)" % lit)
	assert_eq(cold, [], "no world draw a tool light lights is in a light state not drawn yet")
	await _free(w)

## High quality, no intro this session, but the title warmed part of the recorded view all round (a second
## visit, or the intro skipped: WarmupPre's AROUND_EARLY, then the explorer pressed start). The loading
## screen draws the rest of the view all round, so nothing turning round sees is left when the world shows.
## (v4.8: high has one light state, SteadyLights — until then the tool lights' states were left for the idle
## frames, before the warp.)
func test_high_landing_after_the_title_warmed_part_of_the_view_all_round() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	Warmup.cut_planet = ""
	var marked := {}
	var k := 0
	for r in Warmup.recorded("high"):
		var sts: Array = r.get("around", {}).get(AWAY, [])
		if sts.is_empty():
			continue
		k += 1
		if k % 2 == 0:
			continue
		for st in sts:
			Warmup.mark_drawn(r["sig"], st)
		marked[r["sig"]] = true
	assert_true(marked.size() > 5, "the title warmed part of the recorded view all round (%d)" % marked.size())
	var w = await _world(AWAY, "high")
	assert_true(w.warms_around(), "(no intro: the view all round at the landing)")
	var draws := Warmup.draws(w, w.warm_context())
	var view := {}   # what turning on the spot sees (the loading screen's eight looks)
	var yaw0: float = w.player.yaw
	for j in w.AROUND_STEPS:
		w.player.set_look(yaw0 - TAU * j / w.AROUND_STEPS, w.player.pitch)
		view.merge(Warmup.seen(w.player.camera, draws, w.sky.sun))
	w.player.set_look(yaw0, w.player.pitch)
	var late := []
	var n := 0
	for e in draws:
		if not view.has(e["sig"]) or (view[e["sig"]] as Array).is_empty():
			continue
		n += int(marked.has(e["sig"]))
		for st in Warmup.steps_left(e["sig"], e["cast"]):
			late.append("[%s] %s" % [st, String(e["sig"]).left(60)])
	assert_true(n > 0, "turning round sees draws the title warmed (%d)" % n)
	assert_eq(late, [], "nothing turning round sees is left for the idle frames")
	await _free(w)

## The light state each world draw shown near the explorer is in now ({sig: state}; test_perf_v45's).
func _world_states(w: Node) -> Dictionary:
	var out := {}
	var lights: Array = Warmup.lights_under(w)
	var eye: Vector3 = w.player.camera.global_position
	for e in Warmup.draws(w, w.warm_context()):
		var near: Array = e["nodes"].filter(func(n): return (n as Node3D).is_visible_in_tree() and Warmup.distance_of({"nodes": [n]}, eye) < 80.0 and not w.tools.fx.is_ancestor_of(n))
		if not near.is_empty():
			out[e["sig"]] = Warmup.lit_state(near, lights)
	return out
