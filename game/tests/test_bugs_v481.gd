extends "res://tests/test_case.gd"
## v4.8.1 bug hunt, one test per bug a player could see. Each says what the player saw before the fix.

const HUDScript = preload("res://scripts/ui/hud.gd")
const TerminalScript = preload("res://scripts/ui/terminal.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const Education = preload("res://data/education.gd")

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	Engine.time_scale = 1.0
	GameState.reset()

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

## Lets the scene tree's own clock run `sec` seconds, twenty times as fast.
func _pass(sec: float) -> void:
	Engine.time_scale = 20.0
	var left := sec
	while left > 0.0:
		await tree.process_frame
		left -= tree.root.get_process_delta_time()
	Engine.time_scale = 1.0

func _hud_world() -> Node:
	var w := StubWorld.new()
	tree.root.add_child(w)
	w.hud = HUDScript.new()
	w.add_child(w.hud)
	await tree.process_frame
	w.hud.bind(w)
	return w

# ------------------------------------------------------------------ notices
## A capture that finished a role mission opened Io's words at once; "포획 완료" then stayed on the screen
## until the next capture: its five seconds ran out under the dialogue, which put the card back as it was.
func test_the_capture_card_goes_after_a_story_dialogue() -> void:
	var w = await _hud_world()
	var hud = w.hud
	Events.captured.emit("volt_mantis")
	assert_true(hud.capture_card.visible, "the card says what was caught")
	w.process_mode = Node.PROCESS_MODE_DISABLED   # the story director stops the world…
	hud.dialogue_mode(true)                       # …and the dialogue tucks the notices away
	await _pass(7.0)
	hud.dialogue_mode(false)
	w.process_mode = Node.PROCESS_MODE_INHERIT
	assert_true(hud.capture_card.visible, "it was not read yet: shown again")
	await _pass(6.0)
	assert_false(hud.capture_card.visible, "and it goes by itself")
	await _free(w)

## "지금 풀기 (Y)" opened the academy on the question answered last time, with its answer, instead of the
## waiting one — when the terminal had been closed without "다음 문제".
func test_the_quiz_notice_opens_the_waiting_question() -> void:
	var w = await _hud_world()
	var term = TerminalScript.new()
	term.world = w
	w.add_child(term)
	await tree.process_frame
	term.open("academy:quiz")
	var first: Dictionary = term.current_quiz()
	term.answer(first["id"], int(first["answer"]))
	assert_eq(term.current_quiz()["id"], first["id"], "the answer is explained")
	term.close_terminal()
	GameState.queue_quiz("disaster:quake")
	assert_eq(GameState.pending_quiz.size(), 1, "a quiz of the quake waits")
	term.open("academy:quiz")   # the notice's button
	assert_eq(term.current_quiz()["id"], GameState.pending_quiz[0], "the notice opens the question it is about")
	await _free(w)

# ------------------------------------------------------------------ words for keys on a phone
## The sign over a cave's way out said "지표로 나가기 (E)" and a science note "(Space로 위로)" on phones too:
## words that stay where they are name no key (the HUD's own hints name the key or the button).
func test_signs_and_notes_name_no_keys() -> void:
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("aether")
	var keys := RegEx.create_from_string("\\([A-Z]\\)|\\b(Space|Shift|WASD|Esc|Enter)")
	var signs := 0
	for l in cw.find_children("*", "Label3D", true, false):
		signs += 1
		assert_true(keys.search(l.text) == null, "the sign '%s'" % l.text)
	assert_true(signs > 0, "the cave has its signs")
	var Notes = load("res://data/science_notes.gd")
	for id in Notes.ALL:
		for level in Education.LEVELS:
			var t: String = Notes.text(id, level)
			assert_true(keys.search(t) == null, "the note '%s' (%s): %s" % [id, level, t])
	await _free(cw)

## Aether is a moon of a giant planet, as its lessons and its quiz say; the clock seller of the market gave it
## two moons of its own (v4.8 put the lessons right and missed the town).
func test_the_town_knows_what_pulls_aethers_sea() -> void:
	var said := 0
	for v in load("res://scripts/world/market.gd").VENDORS:
		for line in v[4]:
			if String(line).contains("아에테르"):
				said += 1
				assert_false(String(line).contains("달이 둘"), "%s: %s" % [v[0], line])
	assert_true(said >= 2, "the lines were read")

# ------------------------------------------------------------------ looking with the mouse (C)
func _world(cave: bool, pid := "aether") -> Node:
	var w = load("res://scripts/cave/cave_world.gd" if cave else "res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	w.set("auto_build" if cave else "auto_load", false)
	tree.root.add_child(w)
	if cave:
		w.build(pid)
	else:
		await w.load_planet(pid)
	return w

## The death screen frees the pointer for its button. The world took that for the browser dropping the
## lock, so after "다시 시작" the mouse no longer looked round until C was pressed again.
func test_the_mouse_looks_again_after_a_death() -> void:
	for cave in [false, true]:
		GameState.reset()
		var w = await _world(cave)
		w.mouse_lock.set_locked(true)
		w.mouse_lock.sync(0.0, false, Input.MOUSE_MODE_CAPTURED)   # held
		GameState.apply_damage(1000.0, 0.0, "test")
		assert_true(GameState.dead)
		w._sync_mouse_lock(0.016)   # the death screen freed the pointer
		w._sync_mouse_lock(0.016)
		GameState.respawn()
		assert_true(w.mouse_locked, "%s: still wanted while dead" % ("cave" if cave else "planet"))
		assert_eq(w.mouse_lock.sync(0.016, w.ui_open or GameState.dead, Input.MOUSE_MODE_VISIBLE), Input.MOUSE_MODE_CAPTURED, "and asked for again")
		await _free(w)

## A cave entered while the mouse looked round: the pointer stayed held, but the cave did not know. The
## first C did nothing there, and after a menu the mouse no longer looked round.
func test_a_cave_knows_that_the_mouse_is_looking() -> void:
	var real := MouseLock.pointer
	MouseLock.pointer = func() -> int: return Input.MOUSE_MODE_CAPTURED
	for cave in [true, false]:   # in, and out again
		var w = await _world(cave)
		assert_true(w.mouse_locked, "it goes on looking")
		assert_eq(w.mouse_lock.toggle(), Input.MOUSE_MODE_VISIBLE, "C frees the pointer")
		await _free(w)
	MouseLock.pointer = real

# ------------------------------------------------------------------ words that fit where you are
## Falling into Pyro's lava taught how to dive in it — and, said once only, never again at a real sea.
func test_the_lava_sea_gives_no_diving_lesson() -> void:
	var w = await _world(false, "pyro")
	var under = w.find_child("Underwater", true, false)
	var said := []
	var hear := func(t: String): said.append(t)
	Events.toast.connect(hear)
	w.player.swimming = true
	for kind in ["lava", "water"]:
		w.player.liquid_kind = kind
		under.update(0.016)
		assert_eq(said.filter(func(t): return t.begins_with("잠수")).size(), 0 if kind == "lava" else 1, "the lesson on %s" % kind)
	Events.toast.disconnect(hear)
	await _free(w)

## Off the lava's path the status panel said "용암에서는 안전" and, under it, "경로 밖 높은 곳으로".
func test_the_eruption_panel_does_not_contradict_itself() -> void:
	var er := Eruption.new()
	er.phase = HazardEvent.ACTIVE
	er.flow = LavaFlow.new()
	er.lava_dist = 52.0
	for safe in [true, false]:
		er.safe_now = safe
		var text := "\n".join(er.status_lines())
		assert_true(text.contains("52 m"), "how far the lava is")
		assert_eq(text.contains("용암에서는 안전"), safe, text)
		assert_eq(text.contains("높은 곳으로"), not safe, text)
	er.flow.free()
	er.free()

# ------------------------------------------------------------------ tools
## The laser fired with the nose against a rock far from the pod: an engine error each frame (the beam is
## a centimetre long there, less than look_at can tell apart at 600 m).
func test_the_laser_beam_against_a_rock_far_out() -> void:
	var beam := Node3D.new()
	tree.root.add_child(beam)
	for d in [Vector3.ZERO, Vector3(0, 0, -0.011), Vector3(0.011, 0, 0), Vector3(0, -0.02, 0), Vector3(3, 1, -7)]:
		var from := Vector3(-232.4, 48.7, 610.9)
		ToolFX.span(beam, from, from + d)
		var along := -beam.global_transform.basis.y.normalized()   # the cylinder's top is at the emitter
		assert_true(d == Vector3.ZERO or along.dot(d.normalized()) > 0.99, "the beam points along %s" % d)
	await _free(beam)

# ------------------------------------------------------------------ saves
## One odd value in a damaged or hand-edited save ("intro_seen": 1) stopped the loading half way: the
## story, the learning level and the quizzes of the save were gone at the next saving.
func test_an_odd_value_in_a_save_does_not_stop_the_loading() -> void:
	GameState.mode = "story"
	GameState.start_story("researcher")
	GameState.add_journal("제목", "글")
	var good: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	for odd in [1, "x", null, [], {}]:
		var d := good.duplicate(true)
		d["intro_seen"] = odd
		GameState.from_dict(d)
		assert_false(GameState.intro_seen, "%s is not yes" % [odd])
		assert_eq(GameState.mode, "story", "what comes after it is loaded too")
	good["intro_seen"] = true
	GameState.from_dict(good)
	assert_true(GameState.intro_seen)
	for odd in [1, true, [], {}]:
		good["mode"] = odd
		GameState.from_dict(good)
		assert_eq(GameState.mode, "free", "%s is no story" % [odd])

## The same odd values on the title: its card could not be built, and with it every button of the first
## screen was missing, `새로 시작` too — the game could not be started at all.
func test_the_title_opens_over_an_odd_save() -> void:
	GameState.visited["aether"] = true
	GameState.current_planet = "aether"
	var good: Dictionary = JSON.parse_string(JSON.stringify(GameState.to_dict()))
	for key in ["saved_at", "current_planet", "current_region", "role_id"]:
		for odd in [null, -1, true, [], {}]:
			var d := good.duplicate(true)
			d[key] = odd
			var f := FileAccess.open(GameState.slot_path("free"), FileAccess.WRITE)
			f.store_string(JSON.stringify(d))
			f.close()
			var t = load("res://scenes/title.tscn").instantiate()
			t.standalone = true
			tree.root.add_child(t)
			await tree.process_frame
			var what := "%s = %s" % [key, odd]
			assert_true(t.new_button != null and t.settings_button != null, "a new game can be started: " + what)
			assert_true(t.continue_button != null and t.continue_button.visible, "the game is offered: " + what)
			await _free(t)
	DirAccess.remove_absolute(GameState.slot_path("free"))

## A story save whose "role" is no name is a new story, as one of another role is.
func test_a_story_of_no_role_is_a_new_one() -> void:
	for odd in [null, 1, true, [], {}]:
		assert_eq(StoryBook.parse({"role": odd, "done": ["main_p_arrival"]}, "engineer")["done"], {}, "%s" % [odd])

## Turning the sound down on the title made the game of three days ago one of "방금 전".
func test_the_sound_panel_leaves_the_time_of_the_last_game() -> void:
	GameState.visited["aether"] = true
	GameState.saved_at = 1000.0
	GameState.save_to(GameState.slot_path("free"))
	var panel := SoundPanel.new()
	tree.root.add_child(panel)
	(panel.sliders["music"] as HSlider).value = 0.2
	panel.close()
	assert_eq(GameState.peek_slot("free")["saved_at"], 1000.0, "the slot keeps the time it was played")
	assert_near(float(GameState.peek_slot("free")["audio"]["music"]), 0.2, 0.001, "and holds the new volume")
	DirAccess.remove_absolute(GameState.slot_path("free"))
	await tree.process_frame

## All of a level answered: the wrong ones come first again, however many questions this landing has seen
## (the count of them carried over, and the round began somewhere among the solved ones).
func test_the_second_round_of_the_quiz_begins_with_the_wrong_ones() -> void:
	var w = load("res://tests/stub_ui_world.gd").new()
	tree.root.add_child(w)
	var t = load("res://scripts/ui/terminal.gd").new()
	t.world = w
	w.add_child(t)
	var pool: Array = load("res://data/education.gd").quiz(GameState.edu_level)
	for i in pool.size() - 10:   # solved on earlier landings
		GameState.quiz_done[pool[i]["id"]] = true
		GameState.quiz_tried[pool[i]["id"]] = true
	t.open("academy:quiz")
	var wrong := []
	for i in 10:
		var q: Dictionary = t.current_quiz()
		var ok := i % 3 != 0
		if not ok:
			wrong.append(q["id"])
		t.answer(q["id"], int(q["answer"]) if ok else (int(q["answer"]) + 1) % q["choices"].size())
		t.next_quiz()
	var again := []
	for i in wrong.size():
		var q: Dictionary = t.current_quiz()
		again.append(q["id"])
		t.answer(q["id"], int(q["answer"]))
		t.next_quiz()
	assert_eq(again, wrong, "the four answered wrong, in their order")
	await _free(w)

# ------------------------------------------------------------------ gear
## A river burns in the physics step, 60 times a second; on a screen of 240 Hz half of the frames between
## two steps counted as rest, and a resist suit wore 5 % where its card says 10.
func test_a_resist_suit_wears_the_same_on_a_fast_screen() -> void:
	GameState.set_item("heat_coat", 1)
	var burn := func(): GameState.resist_factor("heat")
	tree.physics_frame.connect(burn)
	await tree.physics_frame
	await tree.process_frame
	GameState.set_item("heat_coat", 1)
	for i in 60:   # (the test run draws about 150 frames a second)
		GameState.tick_gear(0.05)
		await tree.process_frame
	tree.physics_frame.disconnect(burn)
	assert_near(100.0 - GameState.durability("heat_coat"), 1.5, 0.03, "3 s of cutting harm: 1.5 %")
	for i in 4:
		await tree.physics_frame
	var left := GameState.durability("heat_coat")
	GameState.tick_gear(1.0)
	assert_eq(GameState.durability("heat_coat"), left, "and nothing once it stopped")

# ------------------------------------------------------------------ the story's end
## The last mission's "임무 완료", its reward (or the 2,000 CR paid back) were never told when the ending
## followed in the same talk: the notices wait for the dialogue to close, and the ending took its place.
func test_the_last_mission_is_told_after_the_ending() -> void:
	const StoryWorld = preload("res://tests/test_story_v4.gd").FakeWorld
	Story.director.reset_runtime()
	GameState.start_story("commercial")
	for n in StoryBook.nodes("commercial"):
		if n["kind"] != "ending" and n["id"] != "c_3m2":
			GameState.story["done"][n["id"]] = true
	GameState.credits = 5000
	GameState.current_planet = "novaterra"
	var w := StoryWorld.new()
	w.player = Node.new()
	w.add_child(w.player)
	tree.root.add_child(w)
	var d: StoryDirector = Story.director
	d.world_override = w
	var said := []
	var hear := func(t: String): said.append(t)
	Events.toast.connect(hear)
	d.evaluate()
	var guard := 0
	while not GameState.story["done"].has("c_end") and guard < 200:
		guard += 1
		d.tick(1.0)
		if d.panel != null:
			d.panel.handle_key(KEY_1 if d.panel.waiting_choice() else KEY_ENTER)
		await tree.process_frame
	assert_true(GameState.story["done"].has("c_3m2") and d.ending_screen != null, "the mission is done and the ending follows")
	assert_eq(GameState.credits, 3000, "2,000 CR paid back")
	while d.ending_screen != null and guard < 300:
		guard += 1
		d.ending_screen.handle_key(KEY_ENTER)
		await tree.process_frame
	Events.toast.disconnect(hear)
	assert_true(said.any(func(t): return t.begins_with("임무 완료")), "the mission: %s" % [said])
	assert_true(said.any(func(t): return t.begins_with("상환")), "the money: %s" % [said])
	d.world_override = null
	d.reset_runtime()
	await _free(w)
