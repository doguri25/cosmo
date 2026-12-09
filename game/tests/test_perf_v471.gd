extends "res://tests/test_case.gd"
## v4.7.1 P: the first run after downloading, tuned again (docs/perf/v4.7.1-first-run.md, technical §5.v471).
##  * the title after the intro (it warms nothing there) sets no warm-up stage up and draws no 3D frame:
##    the frame that builds it drew the stage's sky for nothing — the transition frame outside the
##    covers (P6);
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.cut_planet = ""
	Warmup.cut_proxies = 0
	Warmup.release()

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
