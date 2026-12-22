extends "res://tests/test_case.gd"
## v3 W9: education for elementary / middle / high school (spec v3 §10).

const Education = preload("res://data/education.gd")
const ScienceNotes = preload("res://data/science_notes.gd")

func _terminal(tab: String) -> CanvasLayer:
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open(tab)
	return term

func test_levels_saved() -> void:
	GameState.reset()
	assert_eq(GameState.edu_level, "middle", "default level is middle school")
	GameState.edu_level = "high"
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_eq(GameState.edu_level, "high", "level survives save/load")
	d["edu_level"] = "university"
	GameState.from_dict(d)
	assert_eq(GameState.edu_level, "middle", "unknown level falls back to middle")
	GameState.reset()

func test_content_counts() -> void:
	assert_true(Education.CONCEPTS.size() >= 14, "14+ concept cards")
	for lv in Education.LEVELS:
		assert_true(Education.quiz(lv).size() >= 15, "15+ quiz questions at " + lv)
	assert_true(Education.GLOSSARY.size() >= 40, "40+ glossary terms")
	for c in Education.CONCEPTS:
		for lv in Education.LEVELS:
			assert_true(String(c["text"].get(lv, "")).length() > 10, "%s text at %s" % [c["id"], lv])

func test_quiz_reward_once() -> void:
	GameState.reset()
	var q: Dictionary = Education.quiz("middle")[0]
	var sp := GameState.science
	assert_true(GameState.answer_quiz(q["id"], true) > 0, "first correct answer pays SP")
	assert_true(GameState.science > sp, "science points added")
	assert_eq(GameState.answer_quiz(q["id"], true), 0, "no second reward")
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_eq(GameState.answer_quiz(q["id"], true), 0, "still no reward after loading")
	var q2: Dictionary = Education.quiz("middle")[1]
	assert_eq(GameState.answer_quiz(q2["id"], false), 0, "wrong answers pay nothing")
	assert_true(GameState.quiz_correct.get(q["concept"], 0) >= 1, "correct answers count toward the concept badge")
	GameState.reset()

func test_notes_follow_level() -> void:
	GameState.reset()
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	GameState.edu_level = "elementary"
	hud._on_note("acid")
	assert_eq(hud.note_body.text, ScienceNotes.text("acid", "elementary"), "elementary text")
	hud._close_note()
	GameState.edu_level = "high"
	hud._on_note("crevasse")
	assert_eq(hud.note_body.text, ScienceNotes.text("crevasse", "high"), "high school text")
	hud.queue_free()
	GameState.reset()

func test_academy_tab_renders() -> void:
	GameState.reset()
	var term = _terminal("academy")
	await tree.process_frame
	var cards: Array = term._content.find_children("*", "PanelContainer", true, false)
	assert_true(cards.size() >= Education.CONCEPTS.size(), "one card per concept (%d)" % cards.size())
	term.academy_view = "quiz"
	term.show_tab("academy")
	var choices: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("choice"))
	assert_eq(choices.size(), 4, "four answer buttons")
	var q: Dictionary = term.current_quiz()
	var sp := GameState.science
	term.answer(q["id"], int(q["answer"]))
	assert_true(GameState.science > sp, "answering in the academy pays")
	for v in ["glossary", "lab"]:
		term.academy_view = v
		term.show_tab("academy")
		assert_true(term._content.get_child_count() > 1, v + " view has content")
	term.queue_free()
	GameState.reset()

func test_obelisk_puzzle_view() -> void:
	GameState.reset()
	GameState.edu_level = "elementary"
	var term = _terminal("puzzle:obelisk_test_0")
	await tree.process_frame
	var sp := GameState.science
	for i in 3:
		var q: Dictionary = term.puzzle_question()
		term.answer_puzzle(q["choices"].find(q["answer"]))
	assert_true(term.puzzle_done, "puzzle finished")
	assert_true(GameState.science > sp, "deciphering pays")
	var sp2 := GameState.science
	term.open("puzzle:obelisk_test_0")
	for i in 3:
		var q: Dictionary = term.puzzle_question()
		term.answer_puzzle(q["choices"].find(q["answer"]))
	assert_eq(GameState.science, sp2, "an obelisk pays only once")
	term.queue_free()
	GameState.reset()

func test_lens_quiz_queued() -> void:
	GameState.reset()
	var hz: Dictionary = load("res://data/hazards.gd").DEFS.filter(func(h): return h["note_id"] == "fumarole")[0]
	HazardDirector.first_meet(hz["id"], hz["note_id"])   # what the director does when a hazard is first met
	assert_true(GameState.pending_quiz.size() > 0, "a lens quiz waits in the academy after a new hazard")
	var qid: String = GameState.pending_quiz[0]
	assert_false(Education.question(qid).is_empty(), "queued quiz exists")
	GameState.reset()

func test_title_level_select() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	t.open_settings()   # v4.8 U2: the learning level stands with the other settings
	assert_eq(t._settings.level_buttons.size(), 3, "three learning levels")
	t._settings.level_buttons["elementary"].pressed.emit()
	assert_eq(GameState.edu_level, "elementary", "level picked on the title screen")
	t.queue_free()
	GameState.reset()

## Final review: after a wrong answer the solution is shown, so retrying it must not pay,
## and "다음 문제" must move on to a different question.
func test_quiz_retry_pays_nothing() -> void:
	GameState.reset()
	var term = _terminal("academy")
	term.academy_view = "quiz"
	term.show_tab("academy")
	await tree.process_frame
	var q: Dictionary = term.current_quiz()
	var wrong: int = (int(q["answer"]) + 1) % q["choices"].size()
	var sp := GameState.science
	term.answer(q["id"], wrong)
	assert_eq(GameState.science, sp, "a wrong answer pays nothing")
	var next_btn: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.text == "다음 문제")
	assert_eq(next_btn.size(), 1, "a next-question button after the answer")
	next_btn[0].pressed.emit()
	var nxt: Dictionary = term.current_quiz()
	assert_true(nxt["id"] != q["id"], "the next question is a different one (%s)" % nxt["id"])
	term.answer(q["id"], int(q["answer"]))
	assert_eq(GameState.science, sp, "answering it right after seeing the solution pays nothing")
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_eq(GameState.answer_quiz(q["id"], true), 0, "still nothing after loading")
	term.queue_free()
	GameState.reset()

## Final review: a level picked on the title survives "이어하기", and a level changed in the
## academy is saved straight away.
func test_level_choice_persists() -> void:
	GameState.reset()
	GameState.edu_level = "middle"
	GameState.save_game()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	t.open_settings()
	t._settings.level_buttons["elementary"].pressed.emit()
	t._settings.close()
	t.continue_game()
	assert_eq(GameState.edu_level, "elementary", "continue keeps the level picked on the title")
	GameState.load_game()
	assert_eq(GameState.edu_level, "elementary", "and it is saved")
	t.queue_free()
	var term = _terminal("academy")
	await tree.process_frame
	var high: Array = term._content.find_children("*", "Button", true, false).filter(func(b): return b.text == "고등")
	assert_eq(high.size(), 1, "level button in the academy")
	high[0].pressed.emit()
	GameState.load_game()
	assert_eq(GameState.edu_level, "high", "a level changed in the academy is saved at once")
	term.queue_free()
	GameState.reset()
