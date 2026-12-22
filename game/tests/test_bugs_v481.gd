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

# ------------------------------------------------------------------ looking with the mouse (C)
func _world(cave: bool) -> Node:
	var w = load("res://scripts/cave/cave_world.gd" if cave else "res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	w.set("auto_build" if cave else "auto_load", false)
	tree.root.add_child(w)
	if cave:
		w.build("aether")
	else:
		await w.load_planet("aether")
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
