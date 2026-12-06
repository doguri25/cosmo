extends "res://tests/test_case.gd"
## v4.6 P: the first run after downloading (docs/perf/v4.6-first-run.md, technical §5.v46).
##  * the intro's stills move with no shader compile under them: the warm-up draws only while the screen
##    is held black between two stills (a cut), several proxies in one frame there, for at most
##    CUT_HOLD_MS of wall clock a cut;
##  * the title warms nothing while its sections slide in, nor at all after the intro warmed at its cuts;
##  * after a landing the background warm-up waits, on a computer as on a phone, for the explorer to
##    stand still: a warm frame while walking or looking around showed as a stall in play.
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.release()

func _world(id: String, quality: String) -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = false
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

func _intro() -> Node:
	Warmup.release()
	GameState.reset()
	GameState.quality = "low"
	var intro = load("res://scenes/intro.tscn").instantiate()
	intro.standalone = true   # (no scene change; the warm-up is started by hand)
	tree.root.add_child(intro)
	await tree.process_frame
	return intro

func _frames_for(ms: int, each: Callable = Callable()) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if each.is_valid():
			each.call()
		await tree.process_frame

# ------------------------------------------------------------------ the intro
## A still that moves (its zoom, its pan, its caption) gets no warm frame, however long it shows.
func test_intro_warms_nothing_while_a_still_moves() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	assert_true(pre.queue.size() > 0, "the warm-up has work (%d)" % pre.queue.size())
	# longer than the title's pacing needs for a warm frame (5 frames, MIN_GAP_MS)
	await _frames_for(WarmupPre.MIN_GAP_MS * 3, func(): intro._t = 3.0)
	assert_eq(pre.steps, 0, "no warm frame while the still moves")
	assert_eq(intro.holds, 0, "no cut held")
	intro.queue_free()
	await tree.process_frame

## At the end of a still (the screen faded to black) the cut is held: the warm-up draws a batch of
## proxies in one frame, the screen stays black and the shot stays; once CUT_HOLD_MS has passed the
## next still fades in and the warm-up stops again.
func test_intro_warms_a_batch_while_a_cut_is_held_black() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	await tree.process_frame
	intro._t = intro.SHOT_SEC
	var before: int = pre.steps
	await tree.process_frame
	assert_eq(intro.holds, 1, "the cut is held")
	assert_eq(intro._i, 0, "on the same shot while held")
	assert_true(intro._fade.color.a >= 1.0, "the screen is black (fade %.2f)" % intro._fade.color.a)
	assert_true(pre.steps - before > 1, "a batch of proxies in a frame (%d)" % (pre.steps - before))
	assert_true(pre.steps - before <= WarmupPre.CUT_BATCH, "at most a batch a frame (%d)" % (pre.steps - before))
	before = pre.steps
	await tree.process_frame
	assert_true(pre.steps > before, "the next frame of the hold warms again (%d)" % (pre.steps - before))
	# the hold's time runs out: the next still, and no more warm frames while it moves
	intro._hold_from -= intro.CUT_HOLD_MS
	await tree.process_frame
	assert_eq(intro._i, 1, "the next still")
	assert_eq(intro._hold_from, -1, "no longer held")
	await tree.process_frame
	var after: int = pre.steps
	await _frames_for(WarmupPre.MIN_GAP_MS * 3, func(): intro._t = 3.0)
	assert_eq(pre.steps, after, "nothing warms while the next still moves")
	intro.queue_free()
	await tree.process_frame

## With nothing left to warm the cuts are not held.
func test_intro_holds_no_cut_when_the_warm_up_is_done() -> void:
	var intro = await _intro()
	var pre: WarmupPre = intro.start_warmup()
	pre.drain()
	assert_true(pre.is_done(), "drained")
	intro._t = intro.SHOT_SEC
	await tree.process_frame
	assert_eq(intro.holds, 0, "no hold")
	assert_eq(intro._i, 1, "straight to the next still")
	intro.queue_free()
	await tree.process_frame

## Skipping while a cut is held ends the intro (and the held cut).
func test_intro_skip_during_a_held_cut() -> void:
	var intro = await _intro()
	intro.start_warmup()
	intro._t = intro.SHOT_SEC
	await tree.process_frame
	assert_eq(intro.holds, 1, "held")
	var done := [false]
	intro.finished.connect(func(): done[0] = true)
	intro.skip()
	assert_true(done[0], "skipped")
	assert_eq(intro._hold_from, -1, "the hold ends with it")
	intro.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ the title
## While the title's sections slide in, nothing warms; once they rest it warms as before (paced).
func test_title_warms_nothing_while_its_sections_slide_in() -> void:
	Warmup.release()
	GameState.reset()
	var title = load("res://scenes/title.tscn").instantiate()
	title.standalone = true
	tree.root.add_child(title)
	var pre: WarmupPre = title.start_warmup()
	assert_true(title.sliding(), "the sections slide in")
	var slid := 0
	while title.sliding() and slid < 2000:
		slid += 1
		await tree.process_frame
	assert_true(slid > 5, "(the slide-in took %d frames)" % slid)
	assert_eq(pre.steps, 0, "nothing warmed while they slid in")
	var t0 := Time.get_ticks_msec()
	while pre.steps == 0 and Time.get_ticks_msec() - t0 < 3000:
		await tree.process_frame
	assert_true(pre.steps > 0, "it warms once they rest")
	title.queue_free()
	await tree.process_frame
	Warmup.release()

## After the intro warmed at its held cuts, the title warms nothing: it answers at once while the
## explorer chooses (the landing's loading screen takes what is left). A title not after the intro (a
## later visit, an intro skipped before its first cut) warms as before (the test above).
func test_title_after_the_intro_cuts_warms_nothing() -> void:
	var intro = await _intro()
	intro.start_warmup()
	await tree.process_frame
	intro._t = intro.SHOT_SEC
	await tree.process_frame
	assert_true(Warmup.cut_proxies > 0, "the intro warmed at a cut (%d)" % Warmup.cut_proxies)
	intro.queue_free()
	await tree.process_frame
	var title = load("res://scenes/title.tscn").instantiate()
	title.standalone = true
	tree.root.add_child(title)
	var pre: WarmupPre = title.start_warmup()
	var slid := 0
	while title.sliding() and slid < 2000:
		slid += 1
		await tree.process_frame
	var t0 := Time.get_ticks_msec()   # (the test above: once the sections rest it warms within this)
	while Time.get_ticks_msec() - t0 < 3000:
		await tree.process_frame
	assert_eq(pre.steps, 0, "the title warmed nothing")
	title.queue_free()
	await tree.process_frame
	Warmup.release()

# ------------------------------------------------------------------ after the landing
## A computer: no warm frame while the explorer looks around or walks; it goes on once they stand still.
func test_computer_warm_up_rests_while_the_explorer_moves() -> void:
	WarmupIdle.mobile_override = 0
	WarmupIdle.start_delay_ms = 0
	Warmup.release()
	var w = await _world("aether", "high")
	var idle: WarmupIdle = w.warm_idle
	assert_false(idle._mobile, "the computer policy")
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	for i in 40:
		await tree.process_frame
	assert_true(not idle.is_done(), "work left (%d queued)" % idle.queue.size())
	var steps := idle.steps
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500:
		w.player.add_look(0.004, 0.0)   # the mouse looking around
		await tree.process_frame
	assert_eq(idle.steps, steps, "no warm-up while looking around")
	assert_eq(idle.paused_reason, "moving", "it waits for the explorer")
	w.player.input_move = Vector2(0, 1)   # walking
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2000:
		await tree.process_frame
	assert_eq(idle.steps, steps, "nor while walking")
	w.player.input_move = Vector2.ZERO
	t0 = Time.get_ticks_msec()
	while idle.steps == steps and Time.get_ticks_msec() - t0 < 8000:
		await tree.process_frame
	assert_true(idle.steps > steps, "it goes on once the explorer stands still")
	await _free(w)

# ------------------------------------------------------------------ what the screens before the landing warm
## The start planet's draws the first frame does not draw (what comes into view as the explorer walks)
## come unlit right after the first frame's draws, before what is at hand in every light state (the
## landing's loading screen warms that in any case): measured, they compiled in place in the first
## minute of play.
func test_pre_queue_puts_the_planet_unlit_before_what_is_at_hand() -> void:
	for q in ["high", "low"]:
		Warmup.release()
		var start := "novaterra"
		var queue: Array = WarmupPre.build_queue(start, q)
		var last_rest := -1
		var first_hand := -1
		var rest := 0
		for i in queue.size():
			var it: Dictionary = queue[i]
			if it.has("warp"):
				break
			var r: Dictionary = it["r"]
			if r.get("first", {}).has(start):
				continue
			if float(r["planets"][start]) <= 0.0:
				if first_hand < 0:
					first_hand = i
			elif it["state"] in ["", "shadow"]:
				last_rest = i
				rest += 1
		assert_true(rest > 0 and first_hand >= 0, "%s: both in the queue (%d unlit, at hand from %d)" % [q, rest, first_hand])
		assert_true(last_rest < first_hand, "%s: the planet unlit (last at %d) before what is at hand (from %d)" % [q, last_rest, first_hand])
	Warmup.release()

## A held cut's batch draws a caster unlit with its shadow pass, not the shadow pass on a proxy of its own.
func test_cut_batch_draws_no_shadow_only_proxy() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	pre.planet_of = func(): return "novaterra"
	pre.gate = func(): return WarmupPre.BURST
	host.add_child(pre)
	pre.set_process(false)
	var shadows := func(): return pre.queue.filter(func(it): return it.get("state", "") == "shadow").size()
	assert_true(shadows.call() > 0, "(shadow passes queued: %d)" % shadows.call())
	var guard := 0
	while shadows.call() > 0 and guard < 200:   # batches until no shadow pass is left in the queue
		guard += 1
		if pre._proxy != null:
			pre._proxy.free()
			pre._proxy = null
		pre._step(WarmupPre.CUT_BATCH)
	assert_eq(shadows.call(), 0, "the shadow passes are done (%d batches, %d proxies)" % [guard, pre.steps])
	var shadow_only := 0
	for sig in Warmup._drawn:
		if Warmup._drawn[sig] & 16 != 0 and Warmup._drawn[sig] & 15 == 0:
			shadow_only += 1
	assert_eq(shadow_only, 0, "no draw has only its shadow pass")
	host.queue_free()
	await tree.process_frame
	Warmup.release()
