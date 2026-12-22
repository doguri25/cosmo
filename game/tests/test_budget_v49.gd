extends "res://tests/test_case.gd"
## v4.9 P3: a phone's 3D stays sharp enough to read. The first seconds of a world are slow for what is
## made once (shaders, streaming), not for its pixels: the governor took them for slowness and went down
## to a third of the screen's own resolution.

func before_each(_t) -> void:
	GameState.reset()
	RenderBudget.mobile_override = 1

func after_each(_t) -> void:
	RenderBudget.mobile_override = -1
	GameState.reset()

class Host extends Node:
	var ui_open := false

func _governor() -> Array:
	GameState.quality = "low"
	var vp := SubViewport.new()
	vp.size = Vector2i(880, 1720)   # a 440 x 860 point canvas at 2 pixels a point
	tree.root.add_child(vp)
	var host := Host.new()
	vp.add_child(host)
	var g := RenderBudget.new()
	host.add_child(g)
	g.setup(host)
	g.set_process(false)
	return [vp, g]

func _feed(g: RenderBudget, ms: float, seconds: float) -> void:
	for i in int(ceil(seconds * 1000.0 / ms)):
		g.observe(ms)

func test_a_slow_start_does_not_cost_sharpness() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	_feed(g, 90.0, RenderBudget.PHONE_SETTLE_MS / 1000.0 - 0.5)
	assert_near(g.scale, top, 0.0001, "a slow first few seconds: as sharp as before")
	assert_eq(g.steps_down, 0, "not even for a moment")
	_feed(g, 90.0, 1.6)
	assert_true(g.scale < top, "still slow after them: the governor helps (%.2f of %.2f)" % [g.scale, top])
	r[0].queue_free()

func test_never_below_300_000_pixels() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	g._settled_at = 0.0
	var ms := 300.0
	for k in 60:   # every step down buys something, and it is slow all the same
		_feed(g, ms, 3.0)
		ms = maxf(ms * 0.9, 60.0)
	var px := 880.0 * 1720.0 * g.scale * g.scale
	assert_true(px > 299000.0, "a readable picture (%d px)" % int(px))
	assert_true(px < 320000.0, "all the help there is (%d px)" % int(px))
	r[0].queue_free()

func test_a_very_slow_phone_is_helped_within_seconds() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	g._settled_at = 0.0
	for k in 20:   # 5 frames a second, all of it for the pixels: four seconds of it
		g.observe(200.0 * pow(g.scale / top, 2.0))
	assert_true(pow(g.scale / top, 2.0) < 0.55, "half the pixels are gone by then (%.2f of them left)" % pow(g.scale / top, 2.0))
	r[0].queue_free()

func test_a_slow_phone_that_pixels_do_not_help_stays_sharp() -> void:
	var r := _governor()
	var g: RenderBudget = r[1]
	var top := g.scale
	g._settled_at = 0.0
	_feed(g, 200.0, 6.0)   # as slow with fewer pixels
	assert_near(g.scale, top, 0.0001, "what was tried is taken back")
	r[0].queue_free()
