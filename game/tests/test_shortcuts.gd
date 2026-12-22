extends "res://tests/test_case.gd"
## v3.1 T4: every menu works from the keyboard, no Esc needed (spec v3.1 §5).

const Education = preload("res://data/education.gd")

func _key(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = pressed
	return ev

## Sends a key through the viewport like a real key press (GUI first, then unhandled input).
func _press(code: Key) -> void:
	tree.root.push_input(_key(code, true))
	tree.root.push_input(_key(code, false))

func _hud() -> CanvasLayer:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame   # _ready builds the HUD
	hud.bind(w)
	return hud

func _terminal(tab: String) -> CanvasLayer:
	GameState.reset()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open(tab)
	return term

func _texts(root: Node) -> String:
	var all := []
	for c in root.find_children("*", "Control", true, false):
		if c is Label or c is Button:
			all.append(c.text)
	return "\n".join(all)

func test_hud_buttons_show_keys() -> void:
	var hud = await _hud()
	await tree.process_frame
	var btns: Array = hud.find_children("*", "Button", true, false)
	for pair in [["지도", "M"], ["터미널", "T"], ["손전등", "F"], ["조작", "H"]]:
		var found := btns.filter(func(b): return b.text.begins_with(pair[0]))
		assert_eq(found.size(), 1, "a %s button" % pair[0])
		if found.size() == 1:
			assert_true(found[0].text.contains(pair[1]), "%s shows its key %s ('%s')" % [pair[0], pair[1], found[0].text])
	hud.queue_free()

func test_help_panel_lists_keys() -> void:
	var help = load("res://scripts/ui/help_panel.gd").new()
	tree.root.add_child(help)
	assert_false(help.visible, "hidden at first")
	Events.open_help.emit()
	assert_true(help.visible, "H / the 조작 button opens it")
	var shown := _texts(help)
	for k in ["WASD", "←", "C", "Q", "T", "H", "Space", "E", "M", "F"]:
		assert_true(shown.contains(k), "lists the %s key" % k)
	help._unhandled_input(_key(KEY_H))
	assert_false(help.visible, "H closes it")
	Events.open_help.emit()
	help._unhandled_input(_key(KEY_ESCAPE))
	assert_false(help.visible, "Esc closes it too")
	help.queue_free()

func test_terminal_tab_keys() -> void:
	var term := _terminal("shop")
	await tree.process_frame
	term._unhandled_input(_key(KEY_E))
	assert_eq(term.tab, "codex", "E: next tab")
	term._unhandled_input(_key(KEY_Q))
	assert_eq(term.tab, "shop", "Q: previous tab")
	term._unhandled_input(_key(KEY_Q))
	assert_eq(term.tab, "warp", "Q wraps around to the last tab")
	assert_true(_texts(term).contains("Q"), "the terminal shows its key hints")
	term.queue_free()

func test_terminal_focus_enter() -> void:
	var term := _terminal("academy")
	await tree.process_frame
	_press(KEY_DOWN)
	var f: Control = term.get_viewport().gui_get_focus_owner()
	assert_true(f != null and term._content.is_ancestor_of(f), "↓ highlights a button in the page")
	if f is BaseButton:
		var hit := []
		(f as BaseButton).pressed.connect(func(): hit.append(1))
		_press(KEY_ENTER)
		assert_eq(hit.size(), 1, "Enter presses the highlighted button")
	term.queue_free()

func test_quiz_number_keys() -> void:
	var term := _terminal("academy")
	term.academy_view = "quiz"
	term.show_tab("academy")
	await tree.process_frame
	var q: Dictionary = term.current_quiz()
	term._unhandled_input(_key(KEY_2))
	assert_true(GameState.quiz_done.has(q["id"]) or GameState.quiz_tried.has(q["id"]), "2 answers the quiz")
	term._unhandled_input(_key(KEY_ENTER))
	assert_true(term.current_quiz()["id"] != q["id"], "Enter moves to the next question")
	term.queue_free()
	GameState.reset()

func test_puzzle_number_keys() -> void:
	var term := _terminal("puzzle:obelisk_keys_0")
	await tree.process_frame
	for i in 3:
		var q: Dictionary = term.puzzle_question()
		term._unhandled_input(_key(KEY_1 + q["choices"].find(q["answer"])))
	assert_true(term.puzzle_done, "1-4 answer the obelisk")
	term.queue_free()
	GameState.reset()

func test_death_enter_respawns() -> void:
	GameState.reset()
	var hud = await _hud()
	await tree.process_frame
	hud._on_died("테스트")
	assert_true(hud.death_panel.visible, "death panel shown")
	hud._unhandled_input(_key(KEY_ENTER))
	assert_false(hud.death_panel.visible, "Enter starts again")
	hud.queue_free()
	GameState.reset()

func test_title_enter() -> void:
	GameState.reset()
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	t._unhandled_input(_key(KEY_ENTER))
	assert_eq(t.page, "mode", "Enter: 새로 시작 (v4.8 U1: a new game in steps)")
	for i in t.steps().size():
		assert_false(GameState.has_save(), "nothing starts before the last step")
		t._unhandled_input(_key(KEY_ENTER))
	assert_true(GameState.has_save(), "Enter through the steps starts a new game")
	t.queue_free()
	GameState.reset()

## Spec v3.1 Review Focus 5: keys pressed in a menu must not act in the world.
func test_menu_keys_do_not_leak() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("aether")
	await tree.process_frame
	Events.open_terminal.emit("shop")
	await tree.process_frame
	w._process(0.016)
	assert_true(w.ui_open, "the terminal is open")
	var tool0: String = w.current_tool()
	var yaw0: float = w.player.yaw
	for code in [KEY_Q, KEY_E, KEY_2, KEY_3, KEY_RIGHT, KEY_F, KEY_C]:
		_press(code)
	Input.action_press("look_right")
	for i in 10:
		w.player._physics_process(1.0 / 60.0)
	Input.action_release("look_right")
	assert_false(w.tools.holding, "Q in a menu does not fire the tool")
	assert_eq(w.current_tool(), tool0, "number keys in a menu do not switch tools")
	assert_true(is_equal_approx(w.player.yaw, yaw0), "arrows in a menu do not turn the view")
	assert_false(w.mouse_locked, "C in a menu does not lock the mouse")
	w.queue_free()
	await tree.process_frame
	GameState.reset()
