extends "res://tests/test_case.gd"
## v4.6 P: the first run after downloading (docs/perf/v4.6-first-run.md, technical §5.v46).
##  * the intro's stills move with no shader compile under them: the warm-up draws only while the screen
##    is held black between two stills (a cut), several proxies in one frame there, for at most
##    CUT_HOLD_MS of wall clock a cut;
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func after_each(_t) -> void:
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
