extends "res://tests/test_case.gd"
## v3.1 T3: WASD move, arrow keys look, a free cursor (spec v3.1 §4).

const DT := 1.0 / 60.0

func _fake() -> Node:
	GameState.reset()
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup("aether")
	w.place_player(0, 0)
	await tree.physics_frame
	return w

func _world() -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	return w

func _key(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = pressed
	return ev

func _click(button: MouseButton, pressed: bool, at: Vector2 = Vector2(640, 360)) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = at
	ev.global_position = at
	return ev

func _release_all() -> void:
	for a in ["look_left", "look_right", "look_up", "look_down", "move_forward", "move_back", "move_left", "move_right"]:
		Input.action_release(a)

func test_bindings() -> void:
	var b: Dictionary = Controls.BINDINGS
	for a in ["move_forward", "move_back", "move_left", "move_right"]:
		for k in b[a]:
			assert_false(k in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT], "%s does not use an arrow key" % a)
	assert_eq(b["look_left"], [KEY_LEFT], "← looks left")
	assert_eq(b["look_right"], [KEY_RIGHT], "→ looks right")
	assert_eq(b["look_up"], [KEY_UP], "↑ looks up")
	assert_eq(b["look_down"], [KEY_DOWN], "↓ looks down")
	assert_true(KEY_T in b["terminal"], "T opens the terminal")
	assert_eq(b["mouse_lock"], [KEY_C], "C locks mouse look")
	assert_eq(b["help"], [KEY_H], "H shows the controls")

func test_arrows_look_not_move() -> void:
	var w = await _fake()
	var p: Player = w.player
	var yaw0 := p.yaw
	var pos0 := p.global_position
	Input.action_press("look_right")
	for i in 30:
		p._physics_process(DT)
	_release_all()
	assert_true(p.yaw < yaw0 - 0.3, "→ turns right (yaw %.2f → %.2f)" % [yaw0, p.yaw])
	assert_true(Vector2(p.global_position.x - pos0.x, p.global_position.z - pos0.z).length() < 0.05, "arrows do not walk")
	var pitch0 := p.pitch
	Input.action_press("look_up")
	for i in 30:
		p._physics_process(DT)
	_release_all()
	assert_true(p.pitch > pitch0 + 0.2, "↑ looks up")
	w.queue_free()

func test_wasd_moves() -> void:
	var w = await _fake()
	var p: Player = w.player
	Input.action_press("move_forward")
	for i in 20:
		p._physics_process(DT)
	_release_all()
	assert_true(Vector2(p.velocity.x, p.velocity.z).length() > 2.0, "W walks forward")
	w.queue_free()

func test_right_drag_looks() -> void:
	var w = await _fake()
	var p: Player = w.player
	var yaw0 := p.yaw
	var m := InputEventMouseMotion.new()
	m.relative = Vector2(80, 0)
	m.button_mask = MOUSE_BUTTON_MASK_RIGHT
	p._unhandled_input(m)
	assert_true(p.yaw < yaw0, "dragging with the right button turns the view")
	var yaw1 := p.yaw
	var free_move := InputEventMouseMotion.new()
	free_move.relative = Vector2(80, 0)
	p._unhandled_input(free_move)
	assert_eq(p.yaw, yaw1, "moving the free cursor does not turn the view")
	w.queue_free()

func test_click_does_not_lock_and_uses_tool() -> void:
	var w = await _world()
	w._unhandled_input(_click(MOUSE_BUTTON_LEFT, true))
	assert_false(w.mouse_locked, "clicking the game view no longer locks the pointer")
	assert_true(w.tools.holding, "a left click on the game view uses the tool")
	w._unhandled_input(_click(MOUSE_BUTTON_LEFT, false))
	assert_false(w.tools.holding, "releasing stops the tool")
	w.queue_free()
	await tree.process_frame

func test_q_uses_tool() -> void:
	var w = await _world()
	w._unhandled_input(_key(KEY_Q))
	assert_true(w.tools.holding, "holding Q uses the tool")
	w._unhandled_input(_key(KEY_Q, false))
	assert_false(w.tools.holding, "releasing Q stops it")
	w.queue_free()
	await tree.process_frame

func test_c_toggles_mouse_lock() -> void:
	var w = await _world()
	assert_false(w.mouse_locked, "free cursor by default")
	w._unhandled_input(_key(KEY_C))
	assert_true(w.mouse_locked, "C locks mouse look")
	w._unhandled_input(_key(KEY_C))
	assert_false(w.mouse_locked, "C again frees the cursor")
	w.queue_free()
	await tree.process_frame

func test_t_opens_terminal() -> void:
	var w = await _world()
	var opened := []
	var cb := func(t): opened.append(t)
	Events.open_terminal.connect(cb)
	w._unhandled_input(_key(KEY_T))
	Events.open_terminal.disconnect(cb)
	assert_eq(opened.size(), 1, "T opens the terminal")
	w.queue_free()
	await tree.process_frame

## Touch screens emulate mouse clicks: a tap on the view (to look around) must not fire the tool.
func test_touch_tap_does_not_use_tool() -> void:
	var w = await _world()
	var tap := _click(MOUSE_BUTTON_LEFT, true)
	tap.device = InputEvent.DEVICE_ID_EMULATION
	w._unhandled_input(tap)
	assert_false(w.tools.holding, "an emulated (touch) click does not use the tool")
	w.queue_free()
	await tree.process_frame
