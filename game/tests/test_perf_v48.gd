extends "res://tests/test_case.gd"
## v4.8 P4: the desktop gets a 3D pixel budget and the frame-time governor too (phones had both since
## v4.3); a desktop that stays slow at the lowest scale gives up features one step at a time, and the
## step it ended on is kept in the settings.

var _old_size := Vector2i.ZERO
var _old_step := 0

## A stand-in world on a canvas of `size`, its governor fed by the test.
func _governor(size := Vector2i(1920, 1080), quality := "high", mobile := 0) -> Array:
	RenderBudget.mobile_override = mobile
	GameState.quality = quality
	_old_size = tree.root.size
	_old_step = GameState.perf_step
	GameState.perf_step = 0
	tree.root.size = size
	var src := GDScript.new()
	src.source_code = "extends Node3D\nvar ui_open := false\nvar steps := []\nfunc apply_perf_step(n: int) -> void:\n\tsteps.append(n)\n"
	src.reload()
	var host: Node3D = src.new()
	tree.root.add_child(host)
	var g := RenderBudget.new()
	host.add_child(g)
	g.setup(host)
	g.set_process(false)
	return [host, g]

func _done(r: Array) -> void:
	r[0].free()
	tree.root.size = _old_size
	GameState.quality = "high"
	GameState.perf_step = _old_step
	RenderBudget.mobile_override = -1

## `seconds` one-second windows of frames of `ms` each.
func _feed(g: RenderBudget, ms: float, seconds: int) -> void:
	for w in seconds:
		for i in int(ceil(RenderBudget.WINDOW_MS / ms)):
			g.observe(ms)

## Full HD keeps its full scale; a 1440p or 4K window is drawn within the budget (the UI stays sharp).
func test_desktop_3d_stays_within_a_pixel_budget() -> void:
	assert_eq(RenderBudget.base_scale(Vector2i(1920, 1080), "high", false), 1.0, "1080p, high: full scale")
	assert_eq(RenderBudget.base_scale(Vector2i(1280, 720), "low", false), 0.75, "720p, low: 0.75 as before")
	for size in [Vector2i(2560, 1440), Vector2i(3840, 2160), Vector2i(5120, 2880)]:
		for q in ["high", "low"]:
			var s := RenderBudget.base_scale(size, q, false)
			var px: float = size.x * size.y * s * s
			var most: float = RenderBudget.DESK_BUDGET_PX[q]
			assert_true(px <= most * 1.01, "%s %s: %.2f MP within %.2f" % [size, q, px / 1e6, most / 1e6])
			assert_true(px >= most * 0.95, "%s %s: and not far below it (%.2f MP)" % [size, q, px / 1e6])

## The governor runs on a desktop, and its "slow" is a desktop's: 25 fps steps down there (a phone at
## that pace is left alone).
func test_desktop_governor_steps_down_at_a_desktops_pace() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	_feed(g, 40.0, 1)
	assert_true(g.scale < 1.0, "40 ms on a desktop: down (%.2f)" % g.scale)
	_done(r)
	r = _governor(Vector2i(2532, 1170), "low", 1)
	g = r[1]
	var top := g.scale
	_feed(g, 40.0, 3)
	assert_eq(g.scale, top, "40 ms on a phone: as before, no step")
	_done(r)

## Steady 60, 120 and 144 Hz never move it; nor does a display that only shows 30 (its own pace).
func test_desktop_governor_holds_at_the_displays_pace() -> void:
	for ms in [16.7, 8.3, 6.9]:
		var r := _governor()
		_feed(r[1], ms, 10)
		assert_eq(r[1].scale, 1.0, "%.1f ms: full scale" % ms)
		assert_eq(r[1].steps_down, 0, "%.1f ms: never stepped" % ms)
		_done(r)
	var r2 := _governor()
	var g: RenderBudget = r2[1]
	var moved := 0
	var last := g.scale
	for i in 300:   # five minutes at 30 Hz
		_feed(g, 33.3, 1)
		if g.scale != last:
			moved += 1
			last = g.scale
	assert_true(moved <= 12, "a 30 Hz display: it tries ever more rarely, not every 20 s (%d changes in 5 min)" % moved)
	assert_eq(g.scale, 1.0, "and ends at full scale")
	assert_eq(GameState.perf_step, 0, "no feature is given up for a slow display")
	_done(r2)

## Slow although the scale is at its floor: the features go one at a time (never two in one go), the
## world is told, and the step is kept in the settings.
func test_desktop_gives_up_features_after_the_scale() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var ms := 90.0
	for i in 12:   # each step buys a little, so the scale goes to its floor
		_feed(g, ms, 1)
		ms = maxf(ms * 0.9, 40.0)
	assert_eq(g.scale, g.floor_scale, "the scale is at its floor first")
	assert_true(GameState.perf_step <= 1, "at most one feature so far (%d)" % GameState.perf_step)
	_feed(g, 40.0, 60)
	assert_eq(GameState.perf_step, RenderBudget.MAX_STEP, "still slow for a minute: every step taken")
	assert_eq(r[0].steps, range(1, RenderBudget.MAX_STEP + 1), "one at a time, the world told each time")
	assert_eq(r[0].get_viewport().msaa_3d, Viewport.MSAA_DISABLED, "MSAA is the first to go")
	var saved = GameState.read_settings()
	assert_eq(int(saved.get("perf_step", -1)), RenderBudget.MAX_STEP, "kept in the settings")
	_done(r)
	GameState.save_settings()

## The last step is the low quality from the next landing on, told to the player; one who chose "high" in
## the settings keeps it, and the settings' button gives everything back.
func test_the_last_step_is_low_quality_where_the_game_chooses() -> void:
	var told := []
	var hear := func(t: String): told.append(t)
	Events.toast.connect(hear)
	var mode: String = GameState.quality_mode
	for choice in ["auto", "high"]:
		var r := _governor()
		GameState.quality_mode = choice
		GameState.perf_step = RenderBudget.MAX_STEP - 1
		told.clear()
		_feed(r[1], 40.0, 60)
		assert_eq(GameState.perf_step, RenderBudget.MAX_STEP, choice)
		assert_eq(GameState.quality, "low" if choice == "auto" else "high", choice + ": the quality of the next landing")
		assert_eq(GameState.quality_for(choice), GameState.quality, choice + ": and of the next visit")
		assert_eq(told.size(), 1 if choice == "auto" else 0, "%s: told once (%s)" % [choice, told])
		GameState.reset_perf_step()
		assert_eq(GameState.quality, "high", choice + ": given back")
		_done(r)
	Events.toast.disconnect(hear)
	GameState.quality_mode = mode
	GameState.save_settings()

## A slow spell in the first seconds after a landing (shaders, streaming) costs no feature.
func test_no_feature_is_given_up_while_landing_settles() -> void:
	var r := _governor()
	_feed(r[1], 60.0, int(RenderBudget.SETTLE_MS / 1000.0) - 1)
	assert_eq(GameState.perf_step, 0, "the first seconds do not count")
	_done(r)

## A saved step applies from the first frame of the next world.
func test_a_saved_step_applies_from_the_start() -> void:
	var r := _governor()
	GameState.perf_step = 1
	r[1].setup(r[0])
	r[1].set_process(false)
	assert_eq(r[0].get_viewport().msaa_3d, Viewport.MSAA_DISABLED, "step 1: no MSAA from the start")
	_done(r)

## Two minutes fast at the full scale give a step back (at the next landing: nothing changes in view).
func test_a_fast_desktop_gets_a_step_back_at_the_next_landing() -> void:
	var r := _governor()
	GameState.perf_step = 2
	r[1].setup(r[0])
	r[1].set_process(false)
	r[0].steps.clear()
	_feed(r[1], 16.7, int(RenderBudget.EASE_MS / 1000.0) + 2)
	assert_eq(GameState.perf_step, 1, "one step back")
	assert_eq(r[0].steps, [], "not in view: the next world applies it")
	_done(r)
	GameState.save_settings()

## Phones keep their own way: no feature steps (they draw none of these).
func test_phones_give_up_no_features() -> void:
	var r := _governor(Vector2i(2532, 1170), "low", 1)
	_feed(r[1], 90.0, 90)
	assert_eq(GameState.perf_step, 0, "a phone: the scale only")
	_done(r)

## ?scale= (tools): the 3D scale is the one asked for and the governor leaves it alone.
func test_a_pinned_scale_stays() -> void:
	load("res://scripts/boot.gd").apply_args({"scale": "0.6"})
	assert_eq(RenderBudget.pinned, 0.6)
	var r := _governor()
	assert_eq(r[1].scale, 0.6, "the asked scale")
	assert_true(is_equal_approx(r[0].get_viewport().scaling_3d_scale, 0.6), "drawn at it")
	r[1].setup(r[0])
	assert_false(r[1].is_processing(), "no governor")
	RenderBudget.pinned = 0.0
	_done(r)
	load("res://scripts/boot.gd").apply_args({"scale": "big"})
	assert_eq(RenderBudget.pinned, 0.0, "nonsense is ignored")

## Step 2 in a real world: the sun's shadows end nearer and the ground cover thins out — at once when the
## step is taken, and from the landing on when it was saved. Nothing is switched off (no new shader variant).
func test_the_worlds_part_of_step_two() -> void:
	RenderBudget.mobile_override = 0
	GameState.reset()
	GameState.quality = "high"
	var old := GameState.perf_step
	for saved in [0, 2]:
		GameState.perf_step = saved
		var w = load("res://scripts/world/planet_world.gd").new()
		w.headless_fast = true
		tree.root.add_child(w)
		await tree.process_frame
		await w.load_planet("aether")
		if saved == 0:
			assert_eq(w.sky.sun.directional_shadow_max_distance, 120.0, "step 0: the full distance")
			assert_eq(w.ground_cover.share(), 1.0, "step 0: all of the ground cover")
			w.apply_perf_step(2)
		assert_eq(w.sky.sun.directional_shadow_max_distance, w.STEP_SHADOW_M, "saved %d: shorter shadows" % saved)
		assert_true(w.sky.sun.shadow_enabled, "still shadows")
		assert_eq(w.ground_cover.share(), w.STEP_COVER, "saved %d: half the ground cover" % saved)
		w.queue_free()
		await tree.process_frame
		await tree.process_frame
	GameState.perf_step = old
	RenderBudget.mobile_override = -1

## The title of a second visit warms about five draws before Start is pressed, the loading screen the rest:
## the dear ones first — each lit shader, then their other light states — and the unshaded ones (contact
## shadows, jobs, the horizon: a third of the time each) last. In the order of distance the new unshaded
## ones, at 0 m, pushed the water and the rocks into the loading screen (a phone's second visit: +1.3 s).
func test_the_title_warms_the_dear_shaders_first() -> void:
	for q in ["low", "high"]:
		for start in ["novaterra", "verdant", "glacies"]:
			Warmup.release()
			var ranks := []
			var seen := {}
			var plain := 0
			for it in WarmupPre.build_queue(start, q):
				if it.has("warp") or it["state"] == "shadow":
					continue
				var r: Dictionary = it["r"]
				if not r.get("first", {}).get(start, []).has(it["state"]):
					break   # (the first frame's draws are over)
				var path: String = r.get("shader", "")
				if path == "":
					continue
				if _unshaded(path):
					ranks.append(2)
					plain += 1
				else:
					ranks.append(1 if seen.has(path) else 0)
					seen[path] = true
			var sorted := ranks.duplicate()
			sorted.sort()
			assert_true(seen.size() >= 3, "%s %s: lit shaders in the first frame (%d)" % [start, q, seen.size()])
			assert_true(plain >= 2, "%s %s: unshaded ones too (%d)" % [start, q, plain])
			assert_eq(ranks, sorted, "%s %s: a lit shader, a second draw of one, an unshaded one" % [start, q])
	Warmup.release()

func _unshaded(path: String) -> bool:
	return RegEx.create_from_string("render_mode[^;]*\\bunshaded\\b").search((load(path) as Shader).code) != null

## WarmupPre.PLAIN names every unshaded shader of a first frame, on any planet, and no lit one.
func test_the_list_of_unshaded_shaders_is_complete() -> void:
	var found := {}
	for q in ["low", "high"]:
		for r in Warmup.recorded(q):
			if not r.get("first", {}).is_empty() and r.has("shader") and _unshaded(r["shader"]):
				found[r["shader"]] = true
	var a := found.keys()
	var b := WarmupPre.PLAIN.duplicate()
	a.sort()
	b.sort()
	assert_eq(b, a)
