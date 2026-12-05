extends "res://tests/test_case.gd"
## v4.4 #5 (deferred from v4.3): on a phone the background shader warm-up uses the still moments a menu
## gives (terminal, map, help, the pod menu, a story dialogue) for what is at hand and the warp scene;
## in play it still waits for the explorer to stand still. A computer keeps waiting in menus (v4.2).

func _world(id: String) -> Node:
	GameState.reset()
	GameState.quality = "low"
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = false
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

## (v4.5: the background warm-up waits WarmupIdle.START_DELAY_MS after a landing; these tests watch it
## from the start.)
func before_each(_t) -> void:
	WarmupIdle.start_delay_ms = 0

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.release()

## n at-hand steps. v4.5: the landing's loading screen warms what is at hand, so the queue has none left
## after it; a draw the explorer gets later (made after the landing) is one — stand-ins from the world's.
func _hand_items(idle: WarmupIdle, n: int) -> Array:
	var hand: Array = idle.queue.filter(func(it): return it.get("hand", false))
	var keep := []
	for it in idle.queue:
		if hand.size() < n and it.has("e") and not it.get("hand", false):
			var h: Dictionary = it.duplicate()
			h["hand"] = true
			hand.append(h)
		elif not it.get("hand", false):
			keep.append(it)
	idle.queue = keep
	return hand.slice(0, n)

## The queue: one at-hand step first, then the rest of the world (nothing else).
func _hand_then_rest(idle: WarmupIdle) -> void:
	var hand: Array = _hand_items(idle, 1)
	var rest: Array = idle.queue.filter(func(it): return not it.get("hand", false) and not it.has("warp"))
	idle.queue = hand + rest

func _menu_steps(w: Node, seconds: float) -> int:
	var idle: WarmupIdle = w.warm_idle
	var steps := idle.steps
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		await tree.process_frame
	return idle.steps - steps

func test_phone_warms_what_is_at_hand_while_a_menu_is_open() -> void:
	WarmupIdle.mobile_override = 1
	Warmup.release()
	var w = await _world("aether")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	for i in 40:
		await tree.process_frame
	_hand_then_rest(idle)
	assert_true(idle.queue.size() >= 2 and idle.queue[0].get("hand", false), "an at-hand step heads the queue (%d steps)" % idle.queue.size())
	w.player.add_look(0.01, 0.0)   # the explorer just turned: in play the phone would wait 1.5 s
	w.ui_open = true                 # the terminal opens
	var n: int = await _menu_steps(w, 2.5)
	assert_true(n >= 1, "the at-hand step warms while the menu is open (%d)" % n)
	var left := idle.queue.size()
	n = await _menu_steps(w, 2.5)
	assert_eq(n, 0, "the rest of the world waits for play (a menu moment is for what is at hand and the warp)")
	assert_eq(idle.queue.size(), left, "nothing else left the queue")
	w.ui_open = false
	await _free(w)

func test_phone_warms_the_warp_during_a_story_dialogue() -> void:
	WarmupIdle.mobile_override = 1
	Warmup.release()
	var w = await _world("aether")
	var idle: WarmupIdle = w.warm_idle
	for i in 40:
		await tree.process_frame
	idle.queue = idle.queue.filter(func(it): return it.has("warp"))
	assert_eq(idle.queue.size(), 1, "the warp scene is queued (not warmed this session)")
	# a story dialogue: the director stops the world and opens it as a menu
	w.process_mode = Node.PROCESS_MODE_DISABLED
	w.ui_open = true
	var t0 := Time.get_ticks_msec()
	while idle.warp_reached_ms < 0 and Time.get_ticks_msec() - t0 < 4000:
		await tree.process_frame
	assert_true(idle.warp_reached_ms >= 0, "the warp scene's warm-up starts during the dialogue")
	w.process_mode = Node.PROCESS_MODE_INHERIT
	w.ui_open = false
	await _free(w)

func test_computer_still_waits_in_menus() -> void:
	WarmupIdle.mobile_override = 0
	Warmup.release()
	var w = await _world("aether")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)
	for i in 40:
		await tree.process_frame
	_hand_then_rest(idle)
	w.ui_open = true
	assert_eq(idle._reason(), "menu", "a computer waits in a menu")
	var n: int = await _menu_steps(w, 1.5)
	assert_eq(n, 0, "nothing warms in a menu on a computer")
	w.ui_open = false
	await _free(w)

# Review M5: a warm frame on a phone costs hundreds of ms. While a story dialogue is still typing its
# line (45 characters a second) it would make the text jump: it waits until the line is typed. A drag
# (scrolling the terminal, looking around) rests it like a tap does.
func test_phone_warm_up_waits_for_the_typing_and_after_a_drag() -> void:
	WarmupIdle.mobile_override = 1
	Warmup.release()
	var w = await _world("aether")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)
	for i in 40:
		await tree.process_frame
	idle.queue = _hand_items(idle, 3)
	assert_true(idle.queue.size() >= 2, "at-hand steps queued (%d)" % idle.queue.size())
	var d: StoryDirector = Story.director
	var panel := DialoguePanel.new()
	tree.root.add_child(panel)
	var line := "신호가 잡혔어요. 아주 긴 문장이 한 글자씩 타자기처럼 나타나는 동안에는 화면이 멈추면 안 됩니다. "
	panel.setup([{"name": "리라", "title": "분석관", "text": line + line + line}])
	d.panel = panel
	w.process_mode = Node.PROCESS_MODE_DISABLED   # the director stops the world for the scene
	w.ui_open = true
	var steps := idle.steps
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2200:
		await tree.process_frame
	assert_false(panel._typed(), "(the line is still typing)")
	assert_eq(idle.steps, steps, "no warm frame while the line types")
	panel._finish_typing()
	var n: int = await _menu_steps(w, 2.5)
	assert_true(n >= 1, "it warms once the line is typed (%d)" % n)
	d.panel = null
	panel.queue_free()
	w.process_mode = Node.PROCESS_MODE_INHERIT
	w.ui_open = false
	# a drag rests it like a tap
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = Vector2(600, 300)
	drag.relative = Vector2(0, 40)
	idle._input(drag)
	assert_true(idle._rest_until > Time.get_ticks_msec() + 500, "a drag rests the warm-up")
	await _free(w)

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame
