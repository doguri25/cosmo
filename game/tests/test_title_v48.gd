extends "res://tests/test_case.gd"
## v4.8 U1 (spec docs/superpowers/specs/2026-12-22-exolens-v4.8-design.md): the title asks one thing at
## a time. First screen: 이어하기 (place, role, how long ago) with a save, 새로 시작 without; a new game in
## three steps (free) or two (story) with 이전 / 다음 always at the bottom; a question before a save is
## overwritten; everything by keys and by touch.

const P = preload("res://tests/ui_probe.gd")
const Title = preload("res://scripts/ui/title.gd")

var _vp: SubViewport

func before_each(_t) -> void:
	_clear()

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	_clear()

func _clear() -> void:
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))
	GameState.reset()

## A game saved on `planet`, `ago` seconds old.
func _save(planet: String, role: String = "explorer", mode: String = "free", ago: float = 0.0) -> void:
	GameState.reset()
	GameState.role_id = role
	if mode == "story":
		GameState.start_story(role)
	GameState.current_planet = planet
	GameState.visited[planet] = true
	GameState.credits = 777
	GameState.save_game()
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GameState.slot_path(mode)))
	d["saved_at"] = Time.get_unix_time_from_system() - ago
	var f := FileAccess.open(GameState.slot_path(mode), FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()
	GameState.load_latest()

func _title(d: Array = P.DEVICES[9]):
	_vp = P.screen(tree, d)
	var t = Title.new()
	t.standalone = true
	_vp.add_child(t)
	await P.frames(tree)
	return t

func _next(d: Array):
	if is_instance_valid(_vp):
		_vp.queue_free()
		await tree.process_frame
	return await _title(d)

# ------------------------------------------------------------------ first screen
func test_without_a_save_new_game_is_the_big_button() -> void:
	var t = await _title()
	assert_eq(t.page, "home", "opens on the first screen")
	assert_false(t.continue_button.visible, "no save, no 이어하기")
	assert_true(t.new_button.is_visible_in_tree() and t.new_button.text == "새로 시작", "새로 시작")
	assert_true(t.settings_button.is_visible_in_tree() and t.settings_button.text == "설정", "설정")
	assert_true(t.new_button.size.x * t.new_button.size.y > t.settings_button.size.x * t.settings_button.size.y * 1.3, "새로 시작 is the bigger of the two (%s vs %s)" % [t.new_button.size, t.settings_button.size])
	for b in t.role_buttons.values() + t.planet_buttons.values() + t.mode_buttons.values():
		assert_false(b.is_visible_in_tree(), "nothing to choose on the first screen yet (%s)" % b.name)

func test_with_a_save_continue_is_biggest_and_says_where_who_and_when() -> void:
	_save("pyro", "mercenary", "free", 3.2 * 3600.0)
	var t = await _title()
	assert_true(t.continue_button.is_visible_in_tree(), "이어하기 shows")
	var words := P.texts(t.continue_button)
	for w in ["이어하기", "파이로-IV", "경호원", "3시간 전"]:
		assert_true(words.contains(w), "이어하기 says %s (%s)" % [w, words.replace("\n", " | ")])
	var area := func(b: Control) -> float: return b.size.x * b.size.y
	assert_true(area.call(t.continue_button) > area.call(t.new_button) * 1.5, "bigger than 새로 시작 (%s vs %s)" % [t.continue_button.size, t.new_button.size])
	assert_true(t.new_button.global_position.y > t.continue_button.global_position.y, "새로 시작 under it")
	assert_true(t.settings_button.global_position.y > t.continue_button.global_position.y, "설정 under it")

func test_a_returning_player_continues_with_one_press() -> void:
	_save("aether", "explorer")
	GameState.reset()
	var t = await _title()
	t.continue_button.pressed.emit()
	assert_eq(GameState.current_planet, "aether", "the saved game is loaded")
	assert_eq(GameState.credits, 777, "with its credits")

# Both modes keep a game: the one played last is the big button, the other has its own under it.
func test_both_modes_games_can_be_continued() -> void:
	_save("pyro", "explorer", "free", 7200.0)
	_save("novaterra", "mercenary", "story", 60.0)
	var t = await _title()
	assert_eq(t.continue_button, t.continue_buttons["story"], "the story was played last")
	assert_true(P.texts(t.continue_buttons["story"]).contains("카야 렌"), "it names the protagonist")
	assert_true(t.continue_buttons["free"].is_visible_in_tree(), "the free game too")
	t.continue_buttons["free"].pressed.emit()
	assert_eq(GameState.mode, "free", "its own slot")
	assert_eq(GameState.current_planet, "pyro", "and its place")

func test_time_ago_reads_like_words() -> void:
	for p in [[5, "방금 전"], [12 * 60, "12분 전"], [3 * 3600 + 5, "3시간 전"], [30 * 3600, "어제"], [5 * 86400, "5일 전"], [1e9, "오래전"], [-50, "방금 전"]]:
		assert_eq(Title.ago(float(p[0])), p[1], "%d s" % p[0])

# ------------------------------------------------------------------ the steps
func test_a_free_game_takes_three_steps() -> void:
	var t = await _title()
	t.new_button.pressed.emit()
	assert_eq(t.page, "mode", "① 방식")
	assert_eq(t._steps.names, ["방식", "역할", "출발 행성"], "the step header names all three")
	assert_eq(t._start_btn.text, "다음", "다음")
	t.mode_buttons["free"].pressed.emit()
	t._start_btn.pressed.emit()
	assert_eq(t.page, "role", "② 역할")
	assert_eq(t._steps.current, 1, "the header follows")
	t.role_buttons["engineer"].pressed.emit()
	t._start_btn.pressed.emit()
	assert_eq(t.page, "planet", "③ 출발 행성")
	assert_eq(t.selected_planet, "novaterra", "노바 테라 is chosen already")
	assert_true(t.planet_buttons["novaterra"].button_pressed, "and shown as chosen")
	assert_eq(t._start_btn.text, "출발", "the last button is 출발")
	t._start_btn.pressed.emit()
	assert_true(GameState.has_save(), "the game starts")
	assert_eq([GameState.mode, GameState.role_id, GameState.current_planet], ["free", "engineer", "novaterra"], "with what was chosen")

func test_a_story_takes_two_steps_and_starts_at_nova_terra() -> void:
	var t = await _title()
	t.start_new()
	t.mode_buttons["story"].pressed.emit()
	assert_eq(t._steps.names, ["방식", "역할"], "no planet to choose in the story")
	t.next_step()
	assert_eq(t._start_btn.text, "출발", "the role is the last step")
	assert_true(P.texts(t.role_buttons["mercenary"]).contains("카야 렌"), "the protagonist's name on the card")
	t.next_step()
	assert_eq([GameState.mode, GameState.current_planet], ["story", "novaterra"], "a story at Nova Terra")

func test_back_goes_one_step_back_and_keeps_the_choices() -> void:
	var t = await _title()
	t.start_new()
	t.next_step()
	t.select_role("archaeologist")
	t.next_step()
	t._back_btn.pressed.emit()
	assert_eq(t.page, "role", "이전: the step before")
	assert_eq(t.selected_role, "archaeologist", "the choice kept")
	t._back_btn.pressed.emit()
	t._back_btn.pressed.emit()
	assert_eq(t.page, "home", "and out to the first screen")

# `다음` is in sight without scrolling at every size, with everything on the page readable.
func test_the_next_button_is_in_sight_on_every_screen() -> void:
	for d in P.DEVICES:
		for large in [false, true]:
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			_save("mnemosyne", "engineer")
			var t = await _next(d)
			var sz := P.logical(d)
			var what := "%s%s" % [d[0], ", large text" if large else ""]
			var screen := Rect2(Vector2.ZERO, sz)
			for b in [t.continue_button, t.new_button, t.settings_button]:
				assert_true(screen.encloses(b.get_global_rect()), "%s: %s on the first screen without scrolling (%s in %s)" % [what, b.name, b.get_global_rect(), sz])
			assert_eq(P.cut_texts(t, _vp), [], "%s: first screen, words" % what)
			assert_eq(P.bad_buttons(t, _vp), [], "%s: first screen, buttons" % what)
			t.start_new()
			for step in ["mode", "role", "planet"]:
				await P.frames(tree, 4)
				assert_eq(t.page, step, "%s: %s" % [what, step])
				for b in [t._back_btn, t._start_btn]:
					assert_true(b.is_visible_in_tree() and screen.encloses(b.get_global_rect()), "%s, %s: '%s' in sight (%s in %s)" % [what, step, b.text, b.get_global_rect(), sz])
				assert_true(screen.encloses(t._steps.get_global_rect()), "%s, %s: the step header in sight (%s)" % [what, step, t._steps.get_global_rect()])
				assert_eq(P.cut_texts(t._flow, _vp), [], "%s, %s: words" % [what, step])
				assert_eq(P.bad_buttons(t._flow, _vp), [], "%s, %s: buttons" % [what, step])
				if not large and d[0] != "phone split view":   # what there is to choose fits without scrolling too (half a phone scrolls)
					var sc: ScrollContainer = t._pages[step]
					var over: float = sc.get_child(0).get_combined_minimum_size().y - sc.size.y
					assert_true(over <= 1.0, "%s, %s: the choices fit (%.0f px too tall)" % [what, step, over])
				t.next_step()

# ------------------------------------------------------------------ overwriting a save
func test_overwriting_a_save_asks_in_a_window() -> void:
	_save("pyro", "explorer")
	var t = await _title()
	t.start_new()
	t.next_step()
	t.next_step()
	var word: String = t._start_btn.text
	t._start_btn.pressed.emit()
	await P.frames(tree)
	assert_true(t.confirm_pending and is_instance_valid(t._confirm), "a window asks first")
	assert_eq(t._start_btn.text, word, "the button's words stay as they were")
	assert_true(P.texts(t._confirm).contains("파이로-IV"), "it names the game that would go: %s" % P.texts(t._confirm))
	assert_eq(GameState.credits, 777, "nothing is lost yet")
	t._confirm.no_button.pressed.emit()
	await P.frames(tree)
	assert_false(t.confirm_pending or is_instance_valid(t._confirm), "그대로 두기 closes it")
	assert_eq(int(GameState.peek_slot("free")["credits"]), 777, "the save is there")
	t._start_btn.pressed.emit()
	t._confirm.yes_button.pressed.emit()
	assert_eq(GameState.credits, GameState.START_CR, "지우고 시작 starts afresh")

func test_an_empty_slot_starts_without_a_question() -> void:
	_save("pyro", "explorer", "free")
	var t = await _title()
	t.select_mode("story")
	t.new_game()
	assert_false(t.confirm_pending, "the story slot is empty: nothing to overwrite")
	assert_eq(GameState.mode, "story", "started")
	assert_true(GameState.slot_progress("free"), "the free game kept")

# ------------------------------------------------------------------ keys and touch
func test_the_keyboard_alone_starts_a_game() -> void:
	var t = await _title()
	P.key(_vp, KEY_ENTER)
	assert_eq(t.page, "mode", "Enter: 새로 시작")
	await P.frames(tree)
	assert_true(t.mode_buttons["free"].has_focus(), "the focus stands on the choice")
	P.key(_vp, KEY_LEFT)
	assert_eq(t.selected_mode, "story", "an arrow chooses the card beside it")
	P.key(_vp, KEY_RIGHT)
	assert_eq(t.selected_mode, "free", "and back")
	P.key(_vp, KEY_ENTER)
	assert_eq(t.page, "role", "Enter: 다음")
	await P.frames(tree)
	P.key(_vp, KEY_RIGHT)
	assert_eq(t.selected_role, "commercial", "arrows choose the role")
	P.key(_vp, KEY_ESCAPE)
	assert_eq(t.page, "mode", "Esc: 이전")
	P.key(_vp, KEY_ENTER)
	await P.frames(tree)
	P.key(_vp, KEY_ENTER)
	assert_eq(t.page, "planet", "on to the planets")
	await P.frames(tree)
	P.key(_vp, KEY_RIGHT)
	assert_eq(t.selected_planet, "aether", "arrows choose the planet")
	P.key(_vp, KEY_ENTER)
	assert_true(GameState.has_save(), "Enter: 출발")
	assert_eq([GameState.role_id, GameState.current_planet], ["commercial", "aether"], "as chosen")

func test_enter_continues_and_esc_answers_no() -> void:
	_save("aether", "explorer")
	var t = await _title()
	t.start_new()
	t.next_step()
	t.next_step()
	t.new_game()
	await P.frames(tree)
	P.key(_vp, KEY_ESCAPE)
	await P.frames(tree)
	assert_false(t.confirm_pending, "Esc: keep the save")
	assert_eq(t.page, "planet", "and only that (the page under the question stays)")
	t._show_page("home")
	GameState.credits = 1
	P.key(_vp, KEY_ENTER)
	assert_eq(GameState.credits, 777, "Enter on the first screen: 이어하기")

func _tap(at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()   # (what a finger's tap becomes for the GUI)
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		_vp.push_input(e)
		await tree.process_frame

func test_taps_alone_start_a_game_on_a_phone() -> void:
	var t = await _title(P.DEVICES[0])
	await _tap(t.new_button.get_global_rect().get_center())
	assert_eq(t.page, "mode", "a tap on 새로 시작")
	for i in 2:
		await P.frames(tree)
		await _tap(t._start_btn.get_global_rect().get_center())
	assert_eq(t.page, "planet", "two taps on 다음")
	await P.frames(tree)
	await _tap(t.planet_buttons["verdant"].get_global_rect().get_center())
	assert_eq(t.selected_planet, "verdant", "a tap chooses")
	await _tap(t._start_btn.get_global_rect().get_center())
	assert_eq(GameState.current_planet, "verdant", "출발")
	assert_false(P.texts(t).contains("Enter"), "no key names on a touch screen")

# ------------------------------------------------------------------ turning and folding
func test_turning_or_folding_keeps_the_step_and_the_choices() -> void:
	var t = await _title(P.DEVICES[0])
	t.start_new()
	t.next_step()
	t.select_role("engineer")
	t.next_step()
	t.select_planet("verdant")
	for d in [P.DEVICES[1], P.DEVICES[6], P.DEVICES[7], P.DEVICES[0]]:
		P.on(d)
		_vp.size = Vector2i(P.logical(d))
		await P.frames(tree, 4)
		assert_eq(t.page, "planet", "%s: the same step" % d[0])
		assert_eq([t.selected_role, t.selected_planet], ["engineer", "verdant"], "%s: the same choices" % d[0])
		assert_true(t.planet_buttons["verdant"].button_pressed, "%s: shown as chosen" % d[0])
		assert_true(Rect2(Vector2.ZERO, P.logical(d)).encloses(t._start_btn.get_global_rect()), "%s: 출발 in sight (%s)" % [d[0], t._start_btn.get_global_rect()])

func test_a_question_survives_turning_the_phone() -> void:
	_save("pyro", "explorer")
	var t = await _title(P.DEVICES[0])
	t.start_new()
	t.new_game()
	P.on(P.DEVICES[1])
	_vp.size = Vector2i(P.logical(P.DEVICES[1]))
	await P.frames(tree, 4)
	assert_true(t.confirm_pending and is_instance_valid(t._confirm) and t._confirm.is_visible_in_tree(), "still asking")
	assert_true(Rect2(Vector2.ZERO, P.logical(P.DEVICES[1])).encloses(t._confirm.card.get_global_rect()), "in the middle of the turned screen (%s)" % t._confirm.card.get_global_rect())
	t._confirm.no_button.pressed.emit()
	assert_eq(int(GameState.peek_slot("free")["credits"]), 777, "and 그대로 두기 still keeps the save")

# ------------------------------------------------------------------ settings, warm-up
func test_settings_open_from_the_first_screen() -> void:
	var t = await _title()
	t.settings_button.pressed.emit()
	await P.frames(tree)
	assert_true(is_instance_valid(t._settings) and t._settings.is_visible_in_tree(), "설정 opens")
	P.key(_vp, KEY_ENTER)
	assert_eq(t.page, "home", "keys stay in the settings")
	P.key(_vp, KEY_ESCAPE)
	await P.frames(tree)
	assert_false(is_instance_valid(t._settings), "Esc closes it")

# The warm-up behind the title follows the page: the saved game's planet, then the chosen start.
func test_the_warm_up_follows_what_the_button_would_land_on() -> void:
	_save("pyro", "explorer")
	var t = await _title()
	assert_eq(t.warm_planet(), "pyro", "이어하기: the saved place")
	t.start_new()
	t.select_mode("free")
	t.select_planet("verdant")
	assert_eq(t.warm_planet(), "verdant", "a new free game: the planet chosen")
	t.select_mode("story")
	assert_eq(t.warm_planet(), "novaterra", "a new story: Nova Terra")
