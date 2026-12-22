extends "res://tests/test_case.gd"
## v4.8 U2: one settings screen from the title, the terminal and the in-game menu. Every choice applies
## at once and is kept in settings.json; what the file lacks is the default, what it has beyond this
## version stays. Graphics: "auto" follows the device, a choice made before v4.8 (in the save) is kept.

const P = preload("res://tests/ui_probe.gd")
const Title = preload("res://scripts/ui/title.gd")
const TerminalScript = preload("res://scripts/ui/terminal.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const PlayerScript = preload("res://scripts/player/player.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const KEYS := ["quality_mode", "look_mouse", "look_touch", "look_invert", "text_size", "level_choice", "hud_mode", "quality", "edu_level", "perf_step"]

var _kept := {}
var _vp: SubViewport

## The reload of the settings from the file, as at the start of the game.
func _reload() -> void:
	GameState.quality_mode = "auto"
	var d = GameState.read_settings()
	GameState._take_settings(d if d is Dictionary else {})

func _write(d: Dictionary) -> void:
	var f := FileAccess.open(GameState.settings_path(), FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()
	GameState._settings_written = ""

func before_each(_t) -> void:
	for k in KEYS:
		_kept[k] = GameState.get(k)
	DirAccess.remove_absolute(GameState.settings_path())
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))
	_reload()
	GameState.reset()

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	DirAccess.remove_absolute(GameState.settings_path())
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))
	_reload()
	for k in KEYS:
		GameState.set(k, _kept[k])
	GameState.reset()

func _panel(d: Array, on_title: bool = true) -> SettingsPanel:
	_vp = P.screen(tree, d)
	var s := SettingsPanel.new()
	s.on_title = on_title
	_vp.add_child(s)
	await P.frames(tree)
	return s

# ------------------------------------------------------------------ what it holds
func test_every_setting_is_on_the_one_screen() -> void:
	var s := await _panel(P.DEVICES[9])
	var words := P.texts(s)
	for w in ["그래픽", "자동", "높음", "낮음", "마우스로 둘러보기", "위아래 뒤집기", "글자 크기", "크게", "소리", "화면 정보", "최소", "숨김", "학습 수준", "초등", "인트로 다시 보기"]:
		assert_true(words.contains(w), "the settings have %s" % w)
	assert_false(words.contains("그래픽 자동 조절 초기화"), "no reset while nothing was lowered")
	_vp.queue_free()
	s = await _panel(P.DEVICES[0])
	words = P.texts(s)
	assert_true(words.contains("손가락으로 둘러보기"), "a phone sets the finger's speed")
	assert_false(words.contains("마우스"), "and has no mouse to set")
	assert_false(words.contains("Esc"), "nor keys")

func test_choices_apply_at_once_and_survive_a_restart() -> void:
	var s := await _panel(P.DEVICES[9])
	s.with_touch = true
	s._build()
	for pick in [["quality", "low"], ["look_mouse", "1.4"], ["look_touch", "0.75"], ["invert", "on"], ["hud", "minimal"], ["level", "elementary"], ["text", "large"]]:
		(s.choices[pick[0]].buttons[pick[1]] as Button).pressed.emit()
		await P.frames(tree)
	for i in 2:
		if i == 1:   # as after a restart
			for k in KEYS:
				GameState.set(k, _kept[k])
			UIStyle.text_scale = 1.0
			_reload()
			GameState.reset()
		var when: String = ["at once", "after a restart"][i]
		assert_eq(GameState.quality, "low", "graphics " + when)
		assert_near(GameState.look_mouse, 1.4, 0.001, "mouse " + when)
		assert_near(GameState.look_touch, 0.75, 0.001, "finger " + when)
		assert_true(GameState.look_invert, "up and down swapped " + when)
		assert_eq(GameState.hud_mode, "minimal", "HUD " + when)
		assert_eq(GameState.edu_level, "elementary", "level " + when)
		assert_near(UIStyle.text_scale, UIStyle.LARGE_TEXT, 0.001, "large words " + when)

func test_missing_and_odd_values_are_the_defaults() -> void:
	for d in [{}, {"audio": {}}, {"quality_mode": 3, "look_mouse": "fast", "look_touch": null, "look_invert": "yes", "text_size": "huge", "edu_level": "phd", "hud_mode": []}]:
		_write(d)
		_reload()
		assert_eq([GameState.quality_mode, GameState.look_mouse, GameState.look_touch, GameState.look_invert, GameState.text_size, GameState.level_choice, GameState.hud_mode],
				["auto", 1.0, 1.0, false, "normal", "", "full"], "defaults from %s" % str(d))
	_write({"look_mouse": 99.0, "look_touch": 0.0})
	_reload()
	assert_near(GameState.look_mouse, GameState.LOOK_MAX, 0.001, "never uncontrollably fast")
	assert_near(GameState.look_touch, GameState.LOOK_MIN, 0.001, "never standing still")

func test_saving_keeps_what_this_version_does_not_know() -> void:
	_write({"perf_step": 2, "from_later": [1, 2], "hud_mode": "full"})
	_reload()
	GameState.set_look("look_invert", true)
	var d = GameState.read_settings()
	assert_eq(int(d["perf_step"]), 2, "another part's number stays")
	assert_eq(d["from_later"].size(), 2, "and what a later version wrote")
	assert_true(d["look_invert"], "with the new choice")

# ------------------------------------------------------------------ graphics
func test_automatic_graphics_follow_the_device() -> void:
	for pair in [[0, "low"], [9, "high"]]:
		P.on(P.DEVICES[pair[0]])
		GameState.set_quality_mode("auto")
		assert_eq(GameState.quality, pair[1], "auto on a %s" % P.DEVICES[pair[0]][0])
		assert_eq(GameState.quality_mode, "auto", "and stays automatic")
	GameState.set_quality_mode("ultra")
	assert_eq(GameState.quality_mode, "auto", "an unknown choice is automatic")

func test_graphics_picked_before_v48_are_kept() -> void:
	P.on(P.DEVICES[0])   # a phone: low is its own default
	GameState.from_dict({"quality": "high"})
	assert_eq([GameState.quality_mode, GameState.quality], ["high", "high"], "high on a phone was picked: kept")
	GameState.from_dict({"quality": "low"})
	assert_eq([GameState.quality_mode, GameState.quality], ["auto", "low"], "low on a phone is the default: automatic")
	P.on(P.DEVICES[9])
	GameState.from_dict({"quality": "low"})
	assert_eq([GameState.quality_mode, GameState.quality], ["low", "low"], "low on a computer was picked")
	GameState.set_quality_mode("high")
	GameState.from_dict({"quality": "low"})
	assert_eq([GameState.quality_mode, GameState.quality], ["high", "high"], "once the settings have it, a save does not change it")

## ?quality= is for the visit: the world reads it, neither the settings nor the save remember it.
func test_graphics_from_the_address_are_not_kept() -> void:
	load("res://scripts/boot.gd").apply_args({"quality": "low"})
	assert_eq(GameState.quality, "low", "this visit is low")
	GameState.save_game()
	GameState.save_settings()
	assert_eq(GameState.read_settings()["quality_mode"], "auto", "the settings stay automatic")
	GameState.load_game()
	assert_eq(GameState.quality, "high", "the next visit is as before")

# ------------------------------------------------------------------ looking around
func test_look_speed_and_swap_turn_the_view() -> void:
	var pl = PlayerScript.new()
	tree.root.add_child(pl)
	await tree.process_frame
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var turned := func() -> Vector2:
		pl.set_look(0.0, 0.0)
		var d := GameState.look_by(Vector2(10, 10) * pl.mouse_sensitivity, false)
		pl.add_look(d.x, d.y)
		return Vector2(pl.yaw, pl.pitch)
	var base: Vector2 = turned.call()
	GameState.set_look("look_mouse", 2.0)
	assert_near(turned.call().x, base.x * 2.0, 0.0001, "twice as fast")
	GameState.set_look("look_invert", true)
	var t: Vector2 = turned.call()
	assert_near(t.x, base.x * 2.0, 0.0001, "sideways stays")
	assert_near(t.y, -base.y * 2.0, 0.0001, "up and down swap")
	assert_near(GameState.look_by(Vector2(1, 0), true).x, 1.0, 0.0001, "the finger keeps its own speed")
	for f in ["res://scripts/player/player.gd", "res://scripts/player/touch_controls.gd"]:
		var src := FileAccess.get_file_as_string(f)
		assert_true(src.contains("GameState.look_by("), f + " turns the view by the settings")
	assert_eq(FileAccess.get_file_as_string("res://scripts/player/touch_controls.gd").count("GameState.look_by("), 2, "the look finger and the use button's drag")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	pl.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ word size, level
func test_large_words_are_larger_everywhere() -> void:
	_vp = P.screen(tree, P.DEVICES[9])
	var hud = HUDScript.new()
	_vp.add_child(hud)
	await P.frames(tree)
	var small: int = hud.quest_label.get_theme_font_size("font_size")
	GameState.set_text_size("large")
	await P.frames(tree)
	assert_true(hud.quest_label.get_theme_font_size("font_size") > small, "the HUD on screen grows at once")
	assert_true(UIStyle.label("가", 20).get_theme_font_size("font_size") > 20, "and every new word")
	hud.queue_free()

func test_the_level_holds_for_every_game() -> void:
	GameState.edu_level = "high"
	GameState.save_game()
	GameState.reset()
	GameState.load_game()
	assert_eq(GameState.edu_level, "high", "without a choice a save has its own level")
	GameState.choose_edu_level("elementary")
	GameState.load_game()
	assert_eq(GameState.edu_level, "elementary", "the one picked in the settings holds")
	GameState.reset()
	assert_eq(GameState.edu_level, "elementary", "in a new game too")

# ------------------------------------------------------------------ where it opens
func test_it_opens_from_the_title_the_terminal_and_the_game_menu() -> void:
	_vp = P.screen(tree, P.DEVICES[9])
	var t = Title.new()
	t.standalone = true
	_vp.add_child(t)
	await P.frames(tree)
	t.settings_button.pressed.emit()
	assert_eq(_vp.find_children("*", "SettingsPanel", true, false).size(), 1, "from the title")
	P.key(_vp, KEY_ESCAPE)
	await P.frames(tree)
	assert_eq(_vp.find_children("*", "SettingsPanel", true, false).size(), 0, "Esc goes back to it")
	t.queue_free()
	var term = TerminalScript.new()
	_vp.add_child(term)
	term.open("mission")
	term.settings_button.pressed.emit()
	await P.frames(tree)
	assert_eq(term.find_children("*", "SettingsPanel", true, false).size(), 1, "from the terminal")
	term.settings_panel().close()
	await P.frames(tree)
	assert_true(term.visible, "closing it goes back to the terminal")
	term.close_terminal()
	Events.open_terminal.emit("settings")   # what the in-game menu's 설정 and the O key ask for
	await P.frames(tree)
	assert_eq(term.find_children("*", "SettingsPanel", true, false).size(), 1, "from the game")
	assert_false(term._frame.visible, "the settings alone, not over the terminal")
	term.settings_panel().close()
	await P.frames(tree)
	assert_false(term.visible, "closing it goes back to the game")
	term.open("mission")
	assert_true(term._frame.visible, "and the terminal opens as ever")
	term.queue_free()

func test_the_game_menu_and_a_key_ask_for_it() -> void:
	_vp = P.screen(tree, P.DEVICES[1])
	var hud = HUDScript.new()
	_vp.add_child(hud)
	await P.frames(tree)
	var asked := []
	var on := func(tab): asked.append(tab)
	Events.open_terminal.connect(on)
	assert_true(hud.menu_item("settings") != null and hud.menu_item("settings").text.begins_with("설정"), "설정 is in the menu")
	hud.menu_item("settings").pressed.emit()
	P.key(_vp, KEY_O)
	Events.open_terminal.disconnect(on)
	assert_eq(asked, ["settings", "settings"], "the menu and the key")
	hud.queue_free()

## The HUD already on the screen follows a HUD mode picked in the settings.
func test_the_hud_on_screen_takes_the_mode() -> void:
	_vp = P.screen(tree, P.DEVICES[9])
	var w := Node.new()
	w.set_script(load("res://tests/stub_ui_world.gd"))
	_vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	var term = TerminalScript.new()
	term.world = w
	_vp.add_child(term)
	term.open("settings")
	await P.frames(tree)
	(term.settings_panel().choices["hud"].buttons["hidden"] as Button).pressed.emit()
	assert_eq(hud.hud_mode, "hidden", "at once")
	assert_true(term.settings_panel().find_children("*", "Label", true, false).any(func(l): return l.text.contains("다음에 착륙할 때")), "a graphics change says when it shows")
	assert_true(term.settings_panel().intro_button == null, "no intro in the middle of a game")
	_walk(term.settings_panel())   # (nothing of the HUD behind it takes the focus either)

# ------------------------------------------------------------------ on every screen
func test_fits_every_screen() -> void:
	for large in [false, true]:
		for i in P.DEVICES.size():
			var d: Array = P.DEVICES[i]
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			var s := await _panel(d)
			var what := "%s%s" % [d[0], ", large text" if large else ""]
			assert_eq(P.bad_buttons(s, _vp), [], what + ": buttons")
			assert_eq(P.cut_texts(s, _vp), [], what + ": words")
			assert_eq(P.small_texts(s, _vp, 13.0 if d[3] else 11.0), [], what + ": readable")
			assert_true(_vp.get_visible_rect().encloses(s.close_button.get_global_rect()), what + ": 닫기 in sight")
			_vp.queue_free()
			UIStyle.text_scale = 1.0
			await tree.process_frame
	_vp = null

func test_keys_walk_through_it_and_a_turned_phone_keeps_it() -> void:
	var s := await _panel(P.DEVICES[9])
	P.key(_vp, KEY_DOWN)
	assert_true(_vp.gui_get_focus_owner() is Button, "an arrow key brings the focus in")
	P.key(_vp, KEY_RIGHT)
	P.key(_vp, KEY_ENTER)
	assert_eq(GameState.quality_mode, "high", "right and Enter pick the next one")
	_vp.size = Vector2i(P.logical(P.DEVICES[11]))
	await P.frames(tree)
	assert_true(is_instance_valid(s) and s.is_inside_tree(), "a new window size keeps it open")
	assert_eq(s.choices["quality"].value, "high", "with its choices")

# ------------------------------------------------------------------ the keyboard's focus
## The arrows in every direction: the focus never leaves the panel, and reaches all of it.
func _walk(s: Control) -> void:
	P.key(_vp, KEY_DOWN)
	var at := _vp.gui_get_focus_owner()
	assert_true(at != null and s.is_ancestor_of(at), "the first arrow brings the focus in")
	if at == null:
		return
	var seen := {at: true}
	var todo := [at]
	while not todo.is_empty():
		var from: Control = todo.pop_back()
		for k in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_TAB]:
			from.grab_focus()
			P.key(_vp, k)
			var f := _vp.gui_get_focus_owner()
			if f != null and not seen.has(f):
				seen[f] = true
				assert_true(s.is_ancestor_of(f), "'%s' is beneath the panel" % f.get("text"))
				if s.is_ancestor_of(f):
					todo.append(f)
	for b in s.find_children("*", "BaseButton", true, false):
		assert_true(seen.has(b) or not b.is_visible_in_tree() or b.focus_mode == Control.FOCUS_NONE, "'%s' is reached" % b.text)

func test_the_focus_stays_in_the_settings_over_the_title() -> void:
	_vp = P.screen(tree, P.DEVICES[9])
	var t = Title.new()
	t.standalone = true
	_vp.add_child(t)
	await P.frames(tree)
	t.settings_button.grab_focus()
	P.key(_vp, KEY_SPACE)
	await P.frames(tree)
	assert_true(is_instance_valid(t._settings), "Space on 설정")
	P.key(_vp, KEY_LEFT)
	P.key(_vp, KEY_ENTER)
	await P.frames(tree)
	assert_eq(t.page, "home", "← and Enter do not press 새로 시작 behind it")
	_walk(t._settings)
	_vp.size = Vector2i(P.logical(P.DEVICES[11]))   # the title builds itself again underneath
	await P.frames(tree, 4)
	_walk(t._settings)
	P.key(_vp, KEY_ESCAPE)
	await P.frames(tree)
	assert_eq(_vp.gui_get_focus_owner(), t.settings_button, "closed: back at 설정")
	P.key(_vp, KEY_UP)
	assert_eq(_vp.gui_get_focus_owner(), t.new_button, "and the title's buttons take the keys again")

func test_the_focus_stays_in_the_settings_over_the_terminal() -> void:
	GameState.credits = 5000
	_vp = P.screen(tree, P.DEVICES[9])
	var w := Node.new()
	w.set_script(load("res://tests/stub_ui_world.gd"))
	_vp.add_child(w)
	var term = TerminalScript.new()
	term.world = w
	w.add_child(term)
	await P.frames(tree)
	term.open("shop")
	await P.frames(tree)
	var buys: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.text == "구입" and not b.disabled)
	var buy: Button = buys[2]
	var at: int = _buttons(term).find(buy)
	buy.grab_focus()
	term.settings_button.pressed.emit()   # (a click: it takes no focus itself)
	await P.frames(tree)
	P.key(_vp, KEY_ENTER)
	assert_eq(GameState.credits, 5000, "Enter buys nothing behind the settings")
	_walk(term.settings_panel())
	UIStyle.fit_fingers(null, true)   # (another finger size: the terminal builds itself again behind the settings)
	_vp.size = Vector2i(P.logical(P.DEVICES[10]) + Vector2(40, 0))
	await P.frames(tree, 4)
	_walk(term.settings_panel())
	term.settings_panel().close()
	await P.frames(tree)
	var f := _vp.gui_get_focus_owner()
	assert_true(f is Button and f.text == "구입" and _buttons(term).find(f) == at, "closed: back at the same 구입 (%s)" % f)

func _buttons(term) -> Array:
	return term._content.find_children("*", "BaseButton", true, false)

func test_the_focus_stays_in_the_sound_panel_over_the_settings() -> void:
	var s := await _panel(P.DEVICES[9])
	s.sound_button.grab_focus()
	P.key(_vp, KEY_ENTER)
	await P.frames(tree)
	for k in [KEY_UP, KEY_UP, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_TAB, KEY_TAB]:
		P.key(_vp, k)
		assert_true(s._sound.is_ancestor_of(_vp.gui_get_focus_owner()), "%s: in the sound panel" % OS.get_keycode_string(k))
	P.key(_vp, KEY_ESCAPE)
	await P.frames(tree)
	assert_eq(_vp.gui_get_focus_owner(), s.sound_button, "closed: back at 소리 조절")

## A choice that builds the panel again (글자 크기) leaves the focus on that choice, and in sight.
func test_a_rebuild_keeps_the_focus_on_the_same_setting() -> void:
	for d in [P.DEVICES[9], P.DEVICES[1]]:
		var s := await _panel(d)
		s.choices["text"].buttons["large"].grab_focus()
		P.key(_vp, KEY_ENTER)
		await P.frames(tree, 4)
		assert_eq(GameState.text_size, "large", "picked")
		var f := _vp.gui_get_focus_owner()
		assert_eq(f, s.choices["text"].buttons["large"], "%s: the focus on 크게" % d[0])
		assert_true(s._scroll.get_global_rect().grow(1.0).encloses(f.get_global_rect()), "%s: in sight (%s in %s)" % [d[0], f.get_global_rect(), s._scroll.get_global_rect()])
		s.intro_button.grab_focus()
		_vp.size = Vector2i(P.logical(P.DEVICES[11]))
		await P.frames(tree, 4)
		assert_eq(_vp.gui_get_focus_owner(), s.intro_button, "%s: another window size: on the same button" % d[0])
		GameState.set_text_size("normal")
		_vp.queue_free()
		await tree.process_frame

## 높음 picked by hand gives back what the automatic step took (GameState): its row goes at once.
func test_the_reset_row_goes_when_the_choice_did_its_work() -> void:
	GameState.perf_step = 3
	var s := await _panel(P.DEVICES[9])
	assert_true(s.reset_button != null, "lowered: it can be undone")
	s.choices["quality"].buttons["high"].grab_focus()
	P.key(_vp, KEY_ENTER)
	GameState.perf_step = 0   # (set_quality_mode("high") does this)
	await P.frames(tree, 4)
	assert_true(s.reset_button == null, "nothing left to undo")
	assert_eq(_vp.gui_get_focus_owner(), s.choices["quality"].buttons["high"], "the focus stays on 높음")
	GameState.perf_step = 3
	s._build()
	s.reset_button.grab_focus()
	P.key(_vp, KEY_ENTER)
	await P.frames(tree, 4)
	assert_true(s.reset_button == null, "its own press takes it away too")
	assert_true(_vp.gui_get_focus_owner() != null and s.is_ancestor_of(_vp.gui_get_focus_owner()), "and leaves the focus in the panel")
