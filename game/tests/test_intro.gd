extends "res://tests/test_case.gd"

func test_intro_has_six_shots_and_skip() -> void:
	var intro = load("res://scenes/intro.tscn").instantiate()
	intro.standalone = true
	tree.root.add_child(intro)
	await tree.process_frame
	assert_eq(intro.SHOTS.size(), 6, "six shots")
	for s in intro.SHOTS:
		assert_true(s["caption"] != "", "caption present")
	var done := [false]
	intro.finished.connect(func(): done[0] = true)
	intro.skip()
	assert_true(done[0], "skip finishes the intro")
	assert_true(GameState.intro_seen, "remembered")
	intro.queue_free()

func test_intro_captions_tell_the_simple_story() -> void:
	var intro = load("res://scenes/intro.tscn").instantiate()
	var all := ""
	for s in intro.SHOTS:
		all += s["caption"]
	for word in ["생명을 지켜 다오", "설계자", "다섯 행성", "코어"]:
		assert_true(all.contains(word), "caption mentions " + word)
	intro.free()

func test_title_builds_role_cards() -> void:
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	assert_eq(t.role_buttons.size(), 6, "six role cards")
	t.select_role("explorer")
	assert_eq(t.selected_role, "explorer", "role selected")
	t.queue_free()
