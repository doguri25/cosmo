extends "res://tests/test_case.gd"
## v4.8 review: the quality picked during a visit waits for the next landing (what is built, and what the
## visit still adds to it, stays of one kind: one set of shaders), 높음 picked by hand is the whole of it,
## a slow half minute does not cost the quality, and a window that shrinks gets its full sharpness back.

const Tools = preload("res://scripts/player/tools.gd")

var _size := Vector2i.ZERO
var _path := ""

func before_each(_t) -> void:
	GameState.reset()
	_size = tree.root.size
	_path = GameState.save_path

func after_each(_t) -> void:
	tree.root.size = _size
	GameState.save_path = _path
	GameState.quality_mode = "auto"
	GameState.perf_step = 0
	GameState.quality = "high"
	RenderBudget.mobile_override = -1
	GameState.save_settings()
	Warmup.release()

func _world(quality: String) -> Node:
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

func test_a_quality_picked_during_a_visit_waits_for_the_next_landing() -> void:
	var w = await _world("low")
	GameState.set_quality_mode("high")
	assert_eq(GameState.quality_mode, "high", "the setting is taken")
	assert_eq(GameState.quality, "low", "this visit goes on as it was built")
	assert_false(Tools.lights_on(), "no tool light in a world without the steady ones")
	await _free(w)
	w = await _world_again()
	assert_eq(GameState.quality, "high", "the next landing has it")
	assert_true(w.has_node("SteadyLights"))
	GameState.set_quality_mode("low")
	GameState.set_quality_mode("high")
	await _free(w)
	w = await _world_again()
	assert_eq(GameState.quality, "high", "picked back before the landing: as it was")
	await _free(w)

## The next landing, the quality left as it is.
func _world_again() -> Node:
	return await _world(GameState.quality)

func test_the_title_takes_a_quality_picked_during_the_visit() -> void:
	var w = await _world("low")
	GameState.set_quality_mode("high")
	await _free(w)
	var t = load("res://scripts/ui/title.gd").new()
	t.standalone = true
	tree.root.add_child(t)
	assert_eq(GameState.quality, "high")
	GameState.set_quality_mode("low")
	assert_eq(GameState.quality, "low", "on the title at once: it warms what the landing will draw")
	t.free()

func test_a_slow_computers_last_step_waits_for_the_landing() -> void:
	RenderBudget.mobile_override = 0
	var w = await _world("high")
	GameState.perf_step = 2
	GameState.set_perf_step(3)
	assert_eq(GameState.quality, "high", "this visit stays")
	await _free(w)
	w = await _world_again()
	assert_eq(GameState.quality, "low", "from the next landing on")
	await _free(w)

func test_high_picked_by_hand_is_all_of_it() -> void:
	RenderBudget.mobile_override = 0
	GameState.perf_step = 3
	GameState.set_quality_mode("auto")
	assert_eq([GameState.quality, GameState.perf_step], ["low", 3], "automatic keeps what was given up")
	GameState.set_quality_mode("high")
	assert_eq([GameState.quality, GameState.perf_step], ["high", 0], "high: with its smooth edges and its shadows")
	assert_eq(RenderBudget.msaa_for("high", false), Viewport.MSAA_2X)

func _governor(size: Vector2i) -> Array:
	RenderBudget.mobile_override = 0
	tree.root.size = size
	var src := GDScript.new()
	src.source_code = "extends Node3D\nvar ui_open := false\n"
	src.reload()
	var host: Node3D = src.new()
	tree.root.add_child(host)
	var g := RenderBudget.new()
	host.add_child(g)
	g.setup(host)
	g.set_process(false)
	return [host, g]

func test_a_window_that_shrinks_is_sharp_again() -> void:
	var r := _governor(Vector2i(3840, 2160))
	var g: RenderBudget = r[1]
	assert_true(g.scale < 0.6, "4K: within the budget (%.2f)" % g.scale)
	tree.root.size = Vector2i(1920, 1080)
	g._on_resized()
	assert_near(g.scale, 1.0, 0.001, "full HD: all of it at once")
	tree.root.size = Vector2i(3840, 2160)
	g._on_resized()
	assert_near(g.scale, g.base, 0.001, "and back within the budget")
	# a scale the governor had lowered keeps its share of the budget
	g._set_scale(g.base * 0.8)
	tree.root.size = Vector2i(1920, 1080)
	g._on_resized()
	assert_near(g.scale, 0.8, 0.01)
	r[0].free()

func _slow(g: RenderBudget, seconds: int) -> void:
	for w in seconds:
		for i in 25:
			g.observe(40.0)

func test_the_last_step_asks_for_a_slow_half_minute() -> void:
	var r := _governor(Vector2i(1920, 1080))
	var g: RenderBudget = r[1]
	GameState.perf_step = 2
	g._settled_at = 0.0
	g._spent = true
	g._hold_until = 1e9
	_slow(g, 25)
	assert_eq(GameState.perf_step, 2, "25 slow seconds (a video call, an update): the quality stays")
	_slow(g, 10)
	assert_eq(GameState.perf_step, 3, "over half a minute: it goes")
	r[0].free()

## A slot that cannot be read says nothing about the graphics: the device decides (a phone: low).
func test_an_unreadable_save_leaves_the_graphics_to_the_device() -> void:
	RenderBudget.mobile_override = -1
	InputMode._handheld = 1
	GameState.save_path = "user://test_unreadable.json"
	var f := FileAccess.open(GameState.save_path, FileAccess.WRITE)
	f.store_string("{ not a save")
	f.close()
	GameState.quality = "high"
	GameState.quality_mode = "auto"
	load("res://scripts/boot.gd").take_quality()
	assert_eq(GameState.quality, "low")
	DirAccess.remove_absolute(GameState.save_path)
	InputMode.reset()
