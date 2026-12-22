extends "res://tests/test_case.gd"
## v4.7 P: the first run after downloading, again (docs/perf/v4.7-first-run.md, technical §5.v47).
##  * a cut the intro holds for the shader warm-up holds on the still that is ending, dimmed, its caption
##    kept, with a small "다음 장면 준비 중…" note — not on black, which looked frozen for seconds on a
##    first run. The note is on screen before the first batch frame (a frame that compiles shows the
##    frame before it meanwhile); when the hold's time is up the still fades out and the next one comes.
##    The warm-up's proxies stay under the opaque backing and the still; the skip button stays usable.
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func after_each(_t) -> void:
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.release()

func _intro() -> Node:
	Warmup.release()
	GameState.reset()
	GameState.quality = "low"
	var intro = load("res://scenes/intro.tscn").instantiate()
	intro.standalone = true   # (no scene change; the warm-up is started by hand)
	tree.root.add_child(intro)
	await tree.process_frame
	# a held cut's start is a tick count (-1: none), and the tests wind it back by a hold's length:
	# the clock has to be past that first, or it reads as no hold and the hold starts over
	while Time.get_ticks_msec() < WarmupPre.CUT_HOLD_LOW_MS * 3:
		await tree.process_frame
	return intro

## Frames until the held cut's batch frames begin ([frames waited, the note's alpha in the frame before]).
func _until_batches(intro: Node, pre: WarmupPre) -> Array:
	var frames := 0
	var note_before := 0.0
	var steps: int = pre.steps
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 10000:
		note_before = intro._note.modulate.a if intro._note.visible else 0.0
		await tree.process_frame
		frames += 1
		if pre.steps > steps:
			break
	return [frames, note_before]

# ------------------------------------------------------------------ the held cut
## The still that is ending stays on screen while the cut is held: dimmed, its caption kept, a small
## note says the next scene is being prepared; and the note is drawn before the first batch frame.
func test_intro_holds_on_the_dimmed_still_with_a_note() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	assert_false(intro._note.visible and intro._note.modulate.a > 0.0, "no note while the still plays")
	intro._t = intro.HOLD_AT
	await tree.process_frame
	assert_eq(intro.holds, 1, "the cut is held")
	assert_eq(pre.steps, 0, "no warm frame yet: the still dims and the note comes in first")
	var r: Array = await _until_batches(intro, pre)
	assert_true(pre.steps > 0, "the batch frames begin (after %d frames)" % r[0])
	assert_true(r[1] >= 0.99, "the note was fully on screen in the frame before the first batch frame (%.2f)" % r[1])
	assert_eq(intro._i, 0, "on the same shot while held")
	assert_true(intro._bg.visible and intro._bg.texture != null, "the still is on screen")
	assert_true(intro._fade.color.a < 0.5, "not faded to black (fade %.2f)" % intro._fade.color.a)
	assert_true(intro._dim.color.a > 0.2, "the still is dimmed (%.2f)" % intro._dim.color.a)
	assert_true(intro._caption.modulate.a > 0.5, "the caption is kept (%.2f)" % intro._caption.modulate.a)
	assert_true(intro._note.visible and intro._note.modulate.a >= 0.99, "the note shows")
	assert_true(intro._note.text.contains("준비 중"), "it says the next scene is being prepared (%s)" % intro._note.text)
	assert_true(intro._note.get_index() > intro._dim.get_index(), "the note over the dim")
	# the 3D proxies drawn now stay hidden: an opaque backing under an opaque still (nothing translucent)
	assert_true(intro._backing.visible and intro._backing.color.a >= 1.0, "an opaque backing under everything")
	assert_eq(intro._backing.get_index(), 0, "the backing is the bottom layer")
	assert_true(intro._bg.modulate.a >= 1.0 and intro._bg.self_modulate.a >= 1.0, "the still is opaque")
	intro.queue_free()
	await tree.process_frame

## When the hold's time is up the note goes, the still fades out to black and the next still comes in;
## nothing warms while it moves.
func test_intro_hold_ends_with_a_fade_to_the_next_still() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	intro._t = intro.HOLD_AT
	await _until_batches(intro, pre)
	assert_true(intro._hold_from >= 0, "held")
	intro._hold_from -= WarmupPre.hold_for(GameState.quality)   # the hold's time runs out
	await tree.process_frame
	assert_eq(intro._hold_from, -1, "no longer held")
	var after: int = pre.steps
	var darkest := 0.0
	var t0 := Time.get_ticks_msec()
	while intro._i == 0 and Time.get_ticks_msec() - t0 < 10000:
		await tree.process_frame
		darkest = maxf(darkest, intro._fade.color.a)   # (the frame that ends a still draws it black)
	assert_eq(intro._i, 1, "the next still")
	assert_true(darkest >= 0.999, "the held still faded out to black before it (%.3f)" % darkest)
	assert_eq(pre.steps, after, "no warm frame while the still faded out")
	assert_true(not intro._note.visible or intro._note.modulate.a <= 0.0, "the note is gone")
	assert_true(intro._dim.color.a <= 0.0, "the next still is not dimmed")
	assert_eq(intro.holds, 1, "one hold")
	await _frames_for(WarmupPre.MIN_GAP_MS * 3, func(): intro._t = 3.0)
	assert_eq(pre.steps, after, "nothing warms while the next still moves")
	intro.queue_free()
	await tree.process_frame

## When the hold's time is up the next still is loaded at once, in the frame right after the last batch
## frame, where v4.6 loaded it (its black hold ended straight into the next still). Measured on a phone:
## loading it a second later, once the held still had faded out, left that frame lighter, so the next
## cut's batches came out a little bigger and its hold drew one long batch frame instead of two — the
## intro warmed less (135–159 GL links against 185–192) and the first landing's loading screen took
## 1–3 s longer.
func test_intro_loads_the_next_still_as_the_hold_ends() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	intro._t = intro.HOLD_AT
	await _until_batches(intro, pre)
	assert_true(intro._upcoming.is_empty(), "nothing loaded ahead while the cut is held")
	intro._hold_from -= WarmupPre.hold_for(GameState.quality)   # the hold's time runs out
	await tree.process_frame
	assert_eq(intro._i, 0, "still on the held shot")
	var bg := "res://assets/intro/shot%d_bg.png" % intro.SHOTS[1]["img"]
	var fg := "res://assets/intro/shot%d_fg.png" % intro.SHOTS[1]["img"]
	assert_eq(intro._upcoming.size(), 2, "the next still is loaded in the frame the hold ends")
	var ahead: Array = intro._upcoming.duplicate()
	assert_true(ahead[0] != null and ahead[0].resource_path == bg, "its background (%s)" % [ahead[0]])
	assert_true(ahead[1].resource_path == fg if ResourceLoader.exists(fg) else ahead[1] == null, \
		"its foreground, if it has one (%s)" % [ahead[1]])
	var t0 := Time.get_ticks_msec()
	while intro._i == 0 and Time.get_ticks_msec() - t0 < 10000:
		await tree.process_frame
	assert_eq(intro._i, 1, "the next still")
	assert_true(intro._bg.texture == ahead[0] and intro._fg.texture == ahead[1], "the one loaded ahead is shown")
	assert_true(intro._upcoming.is_empty(), "handed over")
	intro.queue_free()
	await tree.process_frame

## The dim is drawn only while it dims something: a full-screen layer left on with no alpha is still a
## blend over every pixel each frame — measured on a phone (software GL), the stills' frames went from
## 100 to 117 ms, so they played slower and the intro ran 5–12 s longer.
func test_intro_draws_the_dim_only_while_a_still_is_held() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	assert_false(intro._dim.visible, "no dim layer drawn while the still plays")
	intro._t = intro.HOLD_AT
	await _until_batches(intro, pre)
	assert_true(intro._dim.visible and intro._dim.color.a > 0.2, "the held still is dimmed")
	intro._hold_from -= WarmupPre.hold_for(GameState.quality)   # the hold's time runs out
	var t0 := Time.get_ticks_msec()
	while intro._i == 0 and Time.get_ticks_msec() - t0 < 10000:
		await tree.process_frame
	assert_eq(intro._i, 1, "the next still")
	await tree.process_frame
	assert_false(intro._dim.visible, "no dim layer drawn over the next still")
	intro.queue_free()
	await tree.process_frame

## At low quality (a phone) a cut is held 2 s, not 1.5 s. Measured on a phone (software GL): a held
## cut's first batch frame takes about as long as the hold, so a cut draws either two batch frames or one,
## and v4.6's own runs fell either way (two: 180–192 GL links warmed in the intro and 3–9 left to the first
## landing's loading screen; one: 137–157 and 28–41). With the hold on the dimmed still those frames came
## out a little longer (1.5–1.7 s against 1.3–1.45 s; not from what the screen shows — a black hold screen
## measured the same) and four runs of five drew one: 135–157 links, a 7.0–8.5 s loading screen.
## Held 2 s (six runs): 180–211 links, 5.4–6.9 s, against v4.6's 4.8–9.0 s.
## A computer keeps 1.5 s (its first visit's loading screen was already no longer than before).
func test_intro_holds_a_cut_longer_at_low_quality() -> void:
	assert_eq(WarmupPre.hold_for("high"), WarmupPre.CUT_HOLD_MS, "a computer: 1.5 s")
	assert_eq(WarmupPre.hold_for("low"), WarmupPre.CUT_HOLD_LOW_MS, "a phone")
	assert_eq(WarmupPre.CUT_HOLD_LOW_MS, 2000, "2 s")
	var intro = await _intro()   # (low quality)
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	intro._t = intro.HOLD_AT
	await _until_batches(intro, pre)
	intro._hold_from -= WarmupPre.CUT_HOLD_MS + 50
	await tree.process_frame
	assert_true(intro._hold_from >= 0, "still held after 1.5 s at low quality")
	intro._hold_from -= WarmupPre.CUT_HOLD_LOW_MS
	await tree.process_frame
	assert_eq(intro._hold_from, -1, "the hold ends after 2 s")
	intro.queue_free()
	await tree.process_frame

## The skip button stays over the held still, its dim and its note, and skips.
func test_intro_skip_works_during_the_hold() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	intro._t = intro.HOLD_AT
	await _until_batches(intro, pre)
	var btn: Button = intro._skip_btn
	assert_true(btn.is_visible_in_tree() and not btn.disabled, "the skip button is there")
	assert_true(btn.get_index() > intro._note.get_index() and btn.get_index() > intro._dim.get_index() \
		and btn.get_index() > intro._fade.get_index(), "over the dim, the note and the fade")
	assert_eq(intro._note.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the note takes no clicks")
	assert_eq(intro._dim.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the dim takes no clicks")
	var done := [false]
	intro.finished.connect(func(): done[0] = true)
	btn.pressed.emit()
	assert_true(done[0], "skipped")
	assert_eq(intro._hold_from, -1, "the hold ends with it")
	intro.queue_free()
	await tree.process_frame

## With nothing left to warm, a still plays to its end and fades as before (no hold, no note).
func test_intro_without_warm_up_left_neither_holds_nor_shows_the_note() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	pre.drain()
	intro._t = intro.HOLD_AT
	var seen_note := false
	var t0 := Time.get_ticks_msec()
	while intro._i == 0 and Time.get_ticks_msec() - t0 < 10000:
		if intro._note.visible and intro._note.modulate.a > 0.0:
			seen_note = true
		await tree.process_frame
	assert_eq(intro.holds, 0, "no hold")
	assert_false(seen_note, "no note")
	assert_eq(intro._i, 1, "the next still")
	intro.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ the v4.7 horrors
func _world(id: String, fast: bool, quality: String) -> Node:
	GameState.reset()
	GameState.quality = quality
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

## The record (data/warm_draws.json) knows every draw of the ten v4.7 horrors (two new plant models) on
## the four planets they live on, at both qualities: the screens before a landing (the intro's held cuts,
## the title) warm them, and the landing's loading screen and the idle warm-up find them in its lists —
## none is left to compile in place for want of a record.
func test_warm_record_covers_the_v47_horrors() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	for q in ["high", "low"]:
		var known := {}
		for r in Warmup.recorded(q):
			known[r["sig"]] = r.get("planets", {})
		for id in ["aether", "verdant", "solaris", "mnemosyne"]:
			Warmup.release()
			var w = await _world(id, true, q)
			var species := {}
			var missing := []
			for c in w.creatures:
				if not is_instance_valid(c) or c.get("species") == null or c.species.get("added", "") != "v4.7":
					continue
				species[c.species["id"]] = true
				for e in Warmup.draws(c, w.warm_context()):
					if Warmup.recipe(e).is_empty():
						continue
					if not known.has(e["sig"]) or not known[e["sig"]].has(id):
						missing.append("%s %s %s" % [c.species["id"], e["node"].name, e["sig"].substr(0, 70)])
			assert_true(species.size() > 0, "%s (%s): v4.7 horrors on the map (%s)" % [id, q, species.keys()])
			assert_eq(missing, [], "%s (%s): every v4.7 horror draw recorded for the planet" % [id, q])
			await _free(w)
	GameState.quality = "high"

# ------------------------------------------------------------------ the landing
## Turning around at the landing spot draws nothing the landing's loading screen left cold: every draw
## the view all round shows (in the light states it is drawn in, its shadow pass) was warmed behind the
## loading screen. Measured on a second visit (no intro, so nothing warmed at its cuts): turning right
## in the first half-minute compiled about 60 GL links in one 8–11 s frame on a computer (high quality) —
## the draws beside and behind the first frame's view.
func test_landing_warms_the_view_all_round() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000   # (nothing warms after the landing meanwhile)
	Warmup.release()
	var w = await _world("novaterra", false, "high")
	var left := _left_all_round(w)
	assert_eq(left, [], "every draw in view all round warmed (%d left)" % left.size())
	await _free(w)

## ... but not at low quality (a phone: measured, its first visit compiled nothing turning round, and
## warming the view all round doubled its second visit's loading screen), nor after the intro's held cuts
## warmed this planet (they warm the view all round right after the first frame's draws: drawing it at
## the landing too made the first landing's loading screen longer than before).
func test_landing_leaves_the_view_all_round_at_low_and_after_the_intro() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	WarmupIdle.start_delay_ms = 1000000
	Warmup.release()
	var w = await _world("novaterra", false, "low")
	assert_true(_left_all_round(w).size() > 0, "low: the view all round is left for after the landing")
	await _free(w)
	Warmup.release()
	Warmup.cut_planet = "novaterra"   # (the intro ran to its end warming it)
	w = await _world("novaterra", false, "high")
	assert_true(_left_all_round(w).size() > 0, "after the intro's cuts: the view all round is left to them")
	await _free(w)

## The (direction, state, draw) the view all round the explorer draws and has not drawn yet.
func _left_all_round(w: Node) -> Array:
	var draws: Array = Warmup.draws(w, w.warm_context())
	var yaw0: float = w.player.yaw
	var pitch0: float = w.player.pitch
	var left := []
	for k in 8:
		w.player.set_look(yaw0 - TAU * k / 8.0, pitch0)
		var g: Dictionary = w.first_frame_draws(draws)
		for st in g:
			for e in g[st]:
				left.append("%d° [%s] %s" % [k * 45, st, e["node"].name])
	w.player.set_look(yaw0, pitch0)
	return left

## The record (data/warm_draws.json) knows, for the start planets, what the view all round the landing
## spot draws beyond the first frame ("around": the light states, a shadow pass alone as unlit), as a
## landing's loading screen lists it (PlanetWorld.around_draws).
func test_warm_record_knows_the_view_all_round_the_start_planets() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	for q in ["high", "low"]:
		var rec := {}
		for r in Warmup.recorded(q):
			rec[r["sig"]] = r
		for id in ["novaterra", "aether"]:
			Warmup.release()
			var w = await _world(id, true, q)
			var draws: Array = Warmup.draws(w, w.warm_context())
			var around: Dictionary = w.around_draws(draws, [w.first_frame_draws(draws)])
			var n := 0
			var missing := []
			for st in around:
				for e in around[st]:
					if Warmup.recipe(e).is_empty():
						continue
					n += 1
					var r: Dictionary = rec.get(e["sig"], {})
					var want: String = "" if st == "shadow" else st
					if not r.get("around", {}).get(id, []).has(want) and not r.get("first", {}).get(id, []).has(want):
						missing.append("[%s] %s %s" % [st, e["node"].name, e["sig"].substr(0, 60)])
			assert_true(n > 0, "%s (%s): the view all round draws more than the first frame (%d)" % [id, q, n])
			assert_eq(missing, [], "%s (%s): the record knows it — run: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/warm_draws.gd" % [id, q])
			await _free(w)
	GameState.quality = "high"

## The screens before a landing (the intro's held cuts, the title) warm the start planet's view all
## round right after its first frame's draws, before the rest of the planet, at high quality: on a first
## visit the intro's cuts warm it instead of the landing's loading screen.
func test_pre_queue_puts_the_view_all_round_after_the_first_frame() -> void:
	for q in ["high"]:
		Warmup.release()
		var start := "novaterra"
		var queue: Array = WarmupPre.build_queue(start, q)
		var last_view := -1
		var first_rest := -1
		var views := 0
		for i in queue.size():
			var it: Dictionary = queue[i]
			if it.has("warp"):
				break
			if it["state"] == "shadow":
				continue   # (a caster's shadow pass goes with its first state)
			var r: Dictionary = it["r"]
			if float(r["planets"][start]) <= 0.0:
				continue   # (what is at hand comes later in every state: the landing warms it in any case)
			var st: String = it["state"]
			if r.get("first", {}).get(start, []).has(st) or r.get("around", {}).get(start, []).has(st):
				last_view = i
				if not r.get("first", {}).get(start, []).has(st):
					views += 1
			elif first_rest < 0:
				first_rest = i
		if first_rest < 0:   # (v4.8: with one light state the record may hold no other draw of this planet)
			first_rest = queue.size()
		assert_true(views > 0, "%s: the view all round is queued (%d)" % [q, views])
		assert_true(last_view < first_rest, "%s: all of it (last at %d) before the rest of the planet (from %d)" % [q, last_view, first_rest])
	Warmup.release()

## At low quality the queue keeps v4.6's order (the first frame, then the planet unlit): measured on a
## phone, the view all round put first pushed what is at hand out of the intro's cuts and into a longer
## loading screen, and its first visit compiled nothing turning round.
func test_pre_queue_at_low_keeps_the_planet_unlit_after_the_first_frame() -> void:
	Warmup.release()
	GameState.reset()
	var start := "novaterra"
	GameState.visited[start] = true   # (the very first landing puts the town before it: test_perf_v481)
	var queue: Array = WarmupPre.build_queue(start, "low")
	var seen_rest := false
	var early := []
	for it in queue:
		if it.has("warp"):
			break
		var r: Dictionary = it["r"]
		var st: String = it["state"]
		if st == "shadow" or float(r["planets"][start]) <= 0.0 or r.get("first", {}).get(start, []).has(st):
			continue
		if st == "":
			seen_rest = true
			break
		if r.get("around", {}).get(start, []).has(st):
			early.append("[%s] %s" % [st, r["sig"].substr(0, 50)])
	assert_true(seen_rest, "the planet unlit is queued")
	assert_eq(early, [], "no lit state of the view all round before the planet unlit")
	GameState.reset()
	Warmup.release()

func _frames_for(ms: int, each: Callable = Callable()) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if each.is_valid():
			each.call()
		await tree.process_frame
