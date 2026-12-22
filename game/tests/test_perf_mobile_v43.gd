extends "res://tests/test_case.gd"
## v4.3 T2 mobile frame: the 3D pixel budget and its governor on phones, MSAA off on phones and low
## quality, the background shader warm-up that rests while the explorer moves on a phone.

func _world(id: String, quality: String, fast: bool = true) -> Node:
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

func after_each(_t) -> void:
	RenderBudget.mobile_override = -1
	WarmupIdle.mobile_override = -1

## A phone's canvas is 2532×1170 (CSS × device pixel ratio 3): its 3D is drawn within the budget, the
## UI at the full size, and without MSAA.
func test_phone_world_draws_3d_within_the_budget_without_msaa() -> void:
	RenderBudget.mobile_override = 1
	var old: Vector2i = tree.root.size
	tree.root.size = Vector2i(2532, 1170)
	await tree.process_frame
	for q in ["low", "high"]:
		var w = await _world("novaterra", q)
		var vp: Viewport = w.get_viewport()
		var px: float = 2532.0 * 1170.0 * vp.scaling_3d_scale * vp.scaling_3d_scale
		assert_true(px <= RenderBudget.BUDGET_PX * 1.01, "%s: 3D pixels %.2f MP within the budget" % [q, px / 1e6])
		assert_true(px >= RenderBudget.BUDGET_PX * 0.95, "%s: and not far below it (%.2f MP)" % [q, px / 1e6])
		assert_eq(vp.msaa_3d, Viewport.MSAA_DISABLED, "%s: no MSAA on a phone" % q)
		assert_eq(tree.root.size, Vector2i(2532, 1170), "the UI keeps the full canvas")
		await _free(w)
	tree.root.size = old
	GameState.quality = "high"

## A desktop keeps v4.2's 3D scale (high 1.0, low 0.75) and MSAA 2× at high quality; low quality draws
## without MSAA.
func test_desktop_keeps_its_scale_and_msaa_only_at_high() -> void:
	RenderBudget.mobile_override = 0
	var w = await _world("novaterra", "high")
	assert_eq(w.get_viewport().scaling_3d_scale, 1.0, "high: full scale")
	assert_eq(w.get_viewport().msaa_3d, Viewport.MSAA_2X, "high: MSAA 2×")
	await _free(w)
	w = await _world("novaterra", "low")
	assert_eq(w.get_viewport().scaling_3d_scale, 0.75, "low: 0.75 as before")
	assert_eq(w.get_viewport().msaa_3d, Viewport.MSAA_DISABLED, "low: no MSAA")
	await _free(w)
	GameState.quality = "high"

var _old_size := Vector2i.ZERO

## A stand-in world (its ui_open flag) on a phone-sized canvas.
func _governor(quality := "low") -> Array:
	RenderBudget.mobile_override = 1
	GameState.quality = quality
	_old_size = tree.root.size
	tree.root.size = Vector2i(2532, 1170)
	var src := GDScript.new()
	src.source_code = "extends Node3D\nvar ui_open := false\n"
	src.reload()
	var host: Node3D = src.new()
	tree.root.add_child(host)
	var g := RenderBudget.new()
	host.add_child(g)
	g.setup(host)
	g._settled_at = 0.0   # (v4.9: past the first seconds of a world)
	g.set_process(false)   # frames fed by the test
	return [host, g]

## `seconds` one-second windows of frames of `ms` each.
func _feed(g: RenderBudget, ms: float, seconds: float) -> void:
	for w in int(seconds):
		for i in int(ceil(RenderBudget.WINDOW_MS / ms)):
			g.observe(ms)

## Slow frames step the 3D scale down; fast ones, a few seconds in a row, step it back up — never past
## the budget's scale nor below the floor.
func test_governor_follows_the_frame_time() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	assert_eq(top, g.base, "it starts at the budget's scale")
	assert_true(g.floor_scale < g.base - RenderBudget.STEP * 2.0, "room for a few steps (%.3f..%.3f)" % [g.floor_scale, g.base])
	_feed(g, 88.0, 1.0)   # (v4.9: slower than CRAWL times SLOW_MS goes further at once, test_budget_v49)
	assert_true(g.scale < top, "a slow second steps down (%.3f)" % g.scale)
	var after_one := g.scale
	_feed(g, 76.0, 1.0)   # faster than before: the step bought something; still slow: down again
	assert_true(g.scale < after_one, "still slow but better: down again (%.3f)" % g.scale)
	_feed(g, 64.0, 1.0)
	_feed(g, 50.0, 1.0)
	assert_eq(g.scale, g.floor_scale, "down to the floor, not below")
	var low := g.scale
	_feed(g, 16.0, 2.0)
	assert_eq(g.scale, low, "two fast seconds: not yet")
	_feed(g, 16.0, 1.0)
	assert_true(g.scale > low, "three fast seconds: up a step (%.3f)" % g.scale)
	for i in 40:
		_feed(g, 16.0, 1.0)
	assert_eq(g.scale, g.base, "back up to the budget's scale, no further")
	_done(r)

func _done(r: Array) -> void:
	r[0].free()
	tree.root.size = _old_size
	GameState.quality = "high"

## A step down that buys nothing (the frame is not limited by its pixels) is taken back, and the
## governor waits before trying again — no needless blur, no see-saw.
func test_governor_takes_back_a_step_that_buys_nothing() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	_feed(g, 80.0, 1.0)
	assert_true(g.scale < top, "stepped down")
	_feed(g, 80.0, 1.0)
	assert_true(g.scale < top - RenderBudget.STEP * 1.5, "no faster yet: a second step before judging (vsync buckets)")
	_feed(g, 80.0, 1.0)
	assert_eq(g.scale, top, "two steps bought nothing: both taken back")
	_feed(g, 80.0, 10.0)
	assert_eq(g.scale, top, "and it does not try again at once (no see-saw)")
	_done(r)

## M7: a device's frames are shown at whole vsync intervals (16.7, 33.3, 50, 66.7 ms). One step down can
## cut the real cost from 64 to 51 ms and still show 66.7; the second reaches 50. The governor takes
## two steps before judging, so it gets there (and further, to 33.3) instead of locking itself out.
func test_governor_reaches_the_next_vsync_interval() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var cost := func(s: float) -> float: return 15.75 + 158.9 * s * s   # 64 ms at the budget's 0.551
	var shown := []
	for i in 30:
		shown.append(_show(g, cost.call(g.scale), 60.0))
	assert_eq(shown[0], 66.7, "it starts at 66.7 ms")
	var last: Array = shown.slice(15)
	assert_true(last.max() <= 50.0, "it got under 66.7 and stays there (%s)" % str(last))
	assert_true(last.filter(func(v): return absf(v - 33.3) < 0.1).size() >= 10, "mostly at 33.3 ms (%s)" % str(last))
	_done(r)

## M7: in iOS Low Power Mode the display runs at 30 Hz, so no frame is shorter than 33.3 ms. One slow
## second steps the scale down; back at 33.3 ms (the display's own pace: the fastest it shows) the
## governor steps back up to the budget's scale — "fast" is measured against that, not a fixed 28 ms.
func test_governor_comes_back_up_at_30_hz() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	var cost := func(s: float) -> float: return 10.0 + 40.0 * s * s   # well within 33.3 ms
	_show(g, 60.0, 30.0)   # one slow second (something loading)
	assert_true(g.scale < top, "a slow second steps down")
	for i in 12:
		_show(g, cost.call(g.scale), 30.0)
	assert_eq(g.scale, top, "at the display's pace again it climbs back to the budget's scale")
	_done(r)

## M8: one long frame (a hitch) does not make a window of its own: a window holds at least
## RenderBudget.MIN_FRAMES frames and its slowest tenth is left out.
func test_governor_ignores_a_single_long_frame() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	_feed(g, 16.7, 1.0)
	g.observe(1500.0)
	_feed(g, 16.7, 2.0)
	assert_eq(g.scale, top, "one 1.5 s frame among fast ones: no step down")
	_done(r)

## A window of frames shown at whole intervals of a `hz` display for a real cost of `ms`; returns the
## interval shown.
func _show(g: RenderBudget, ms: float, hz: float) -> float:
	var tick := 1000.0 / 60.0
	var shown := maxf(ceil(ms / tick - 0.001) * tick, 1000.0 / hz)
	shown = snappedf(shown, 0.1)
	for i in int(ceil(RenderBudget.WINDOW_MS / shown)):
		g.observe(shown)
	return shown

## While a menu or the terminal is open, or the game is paused, the scale holds still.
func test_governor_holds_still_in_menus() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	r[0].set("ui_open", true)
	_feed(g, 150.0, 5.0)
	assert_eq(g.scale, top, "a menu open: no change")
	r[0].set("ui_open", false)
	tree.paused = true
	_feed(g, 150.0, 5.0)
	tree.paused = false
	assert_eq(g.scale, top, "paused: no change")
	_done(r)

## A world made after the quality changed starts from that quality's scale, the governor's steps gone.
func test_governor_restarts_for_another_quality() -> void:
	var r := _governor("low")
	var g: RenderBudget = r[1]
	_feed(g, 100.0, 1.0)
	_feed(g, 80.0, 1.0)
	assert_true(g.scale < g.base, "stepped down at low")
	GameState.quality = "high"
	g.setup(r[0])
	assert_eq(g.scale, g.base, "a new setup starts at the budget's scale for high")
	assert_eq(r[0].get_viewport().msaa_3d, Viewport.MSAA_DISABLED, "a phone: no MSAA at high either")
	_done(r)

## On a phone the background shader warm-up rests while the explorer walks or looks around (a drag
## sends no press, so v4.2's rest after input did not cover it), and goes on once they have stood still
## a moment: a warm frame never shows as a stall in play.
func test_phone_warm_up_rests_while_the_explorer_moves() -> void:
	WarmupIdle.mobile_override = 1
	Warmup.release()
	var w = await _world("aether", "low", false)
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	for i in 40:
		await tree.process_frame   # (its first frames are the explorer's)
	var steps := idle.steps
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500:
		w.player.add_look(0.004, 0.0)   # a drag to look around
		await tree.process_frame
	assert_eq(idle.steps, steps, "no warm-up while looking around")
	w.player.input_move = Vector2(0, 1)   # the move pad held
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
	GameState.quality = "high"
	Warmup.release()

## The sky's per-frame work (the weather's colours, fog and light eased toward the target; the sky
## shader's uniforms, each push dirtying the radiance map): on a phone at 10 Hz and 5 Hz, not every
## frame and 15 Hz — the eased look is the same at that pace.
func test_phone_sky_updates_at_a_lower_rate() -> void:
	for mobile in [1, 0]:
		RenderBudget.mobile_override = mobile
		var sky := SkyWeather.new()
		tree.root.add_child(sky)
		sky.setup(load("res://data/planets.gd").ALL["aether"], "low")
		sky.set_process(false)
		var a0: int = sky.applies
		var p0: int = sky.pushes
		for i in 120:   # two seconds at 60 fps
			sky._process(1.0 / 60.0)
		if mobile == 1:
			assert_true(sky.applies - a0 <= 21, "a phone eases the sky at 10 Hz (%d in 2 s)" % (sky.applies - a0))
			assert_true(sky.pushes - p0 <= 11, "and pushes its uniforms at 5 Hz (%d in 2 s)" % (sky.pushes - p0))
			assert_true(sky.applies - a0 >= 18, "but still eases it (%d)" % (sky.applies - a0))
		else:
			assert_eq(sky.applies - a0, 120, "a desktop every frame, as before")
		sky.free()

## The emissive pulse (Lighting: a material's emission every frame) and the head-under-water check
## (Underwater: a liquid lookup every frame) on a phone at 10 Hz; under water the screen effect still
## follows every frame.
func test_phone_pulse_and_water_check_at_a_lower_rate() -> void:
	for mobile in [1, 0]:
		RenderBudget.mobile_override = mobile
		var w = await _world("verdant", "low")
		var light: Lighting = w.lighting
		var uw: Node = w.find_child("Underwater", true, false)
		light.set_process(false)
		uw.set_process(false)
		var l0: int = light.pulse_ticks
		var u0: int = uw.checks
		for i in 120:   # two seconds at 60 fps, the head above water
			light._process(1.0 / 60.0)
			uw._process(1.0 / 60.0)
		if mobile == 1:
			assert_true(light.pulse_ticks - l0 <= 21 and light.pulse_ticks - l0 >= 18, "a phone pulses at 10 Hz (%d in 2 s)" % (light.pulse_ticks - l0))
			assert_true(uw.checks - u0 <= 21 and uw.checks - u0 >= 18, "and looks for water at the head at 10 Hz (%d)" % (uw.checks - u0))
		else:
			assert_eq(light.pulse_ticks - l0, 120, "a desktop every frame, as before")
			assert_eq(uw.checks - u0, 120, "a desktop every frame, as before")
		await _free(w)
	GameState.quality = "high"

## The HUD's full-screen flash is hidden while it shows nothing: a fully transparent full-screen quad
## still costs a blend of every screen pixel each frame (3 MP on a phone).
func test_hud_flash_hidden_when_clear() -> void:
	var w = await _world("aether", "low", false)
	var hud = w.hud
	assert_false(hud.flash.visible, "no flash: hidden")
	hud._on_flash(Color.WHITE, 0.6)
	assert_true(hud.flash.visible, "a flash shows")
	for i in 120:
		hud._process(1.0 / 60.0)
	assert_eq(hud.flash.color.a, 0.0, "it fades out")
	assert_false(hud.flash.visible, "and hides again")
	await _free(w)
	GameState.quality = "high"

## I2: iPadOS Safari sends a Mac user agent, so the engine's web_ios feature is false there. On the web
## the game asks the page the way the shell picks the phone pack (a coarse pointer with more than one
## touch point, or the browser saying "mobile"): an iPad then takes the phone path — the phone default
## quality, the 3D budget without MSAA, the phone warm-up policy. A Mac with a mouse does not.
func test_ipad_on_the_web_takes_the_phone_path() -> void:
	InputMode.web_probe = func(): return {"touch_points": 5, "coarse": true, "ua_mobile": null}
	InputMode.reset()
	assert_true(InputMode.is_mobile_device(), "a coarse-touch handheld with a Mac user agent is a handheld")
	assert_eq(load("res://scripts/boot.gd").default_quality(), "low", "its default quality is the phone's")
	var old: Vector2i = tree.root.size
	tree.root.size = Vector2i(2160, 1620)   # iPad 10th gen landscape at the shell's 2x canvas
	await tree.process_frame
	var w = await _world("novaterra", "high", false)
	var vp: Viewport = w.get_viewport()
	var px: float = 2160.0 * 1620.0 * vp.scaling_3d_scale * vp.scaling_3d_scale
	assert_true(px <= RenderBudget.BUDGET_PX * 1.01, "its 3D within the phone budget (%.2f MP)" % (px / 1e6))
	assert_eq(vp.msaa_3d, Viewport.MSAA_DISABLED, "no MSAA")
	assert_true(w.render_budget.is_processing(), "the governor runs")
	assert_true(w.warm_idle._mobile, "the phone warm-up policy")
	await _free(w)
	InputMode.web_probe = func(): return {"touch_points": 0, "coarse": false, "ua_mobile": false}
	InputMode.reset()
	assert_false(InputMode.is_mobile_device(), "a Mac with a mouse is not")
	InputMode.web_probe = Callable()
	InputMode.reset()
	tree.root.size = old
	GameState.quality = "high"
