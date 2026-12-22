extends "res://tests/test_case.gd"
## v4.8 U3: the first minutes on a planet. The mission is one line (it unfolds when it changes), a known
## place needs no landing words, the quiz waits a minute and never comes up in a fight, the first landing
## of a new game has a guide of three things to try — once — and the mission's place is marked on the
## compass and the radar with its distance.

const P = preload("res://tests/ui_probe.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const Title = preload("res://scripts/ui/title.gd")

var _vp: SubViewport
var _pending: Array

func before_each(_t) -> void:
	GameState.reset()
	GameState.coach_done = false
	GameState.coach_pending = false
	GameState.set_hud_mode("full")
	_pending = GameState.pending_quiz

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	GameState.reset()
	GameState.coach_done = false
	GameState.coach_pending = false
	GameState.save_settings()

## The HUD of an explorer who has just landed: [hud, world, touch controls or null].
func _land(d: Array, new_game: bool = false) -> Array:
	_vp = P.screen(tree, d)
	var w = StubWorld.new()
	_vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	hud.landed_sec = 0.0
	var tc = null
	if d[3]:
		tc = TouchScript.new()
		tc.world = w
		w.add_child(tc)
		tc.visible = true
		hud.attach_touch(tc)
	GameState.coach_pending = new_game
	await P.frames(tree)
	Events.planet_loaded.emit("novaterra")
	_run(hud, 0.2)
	await P.frames(tree)
	return [hud, w, tc]

## `sec` seconds of play.
func _run(hud, sec: float) -> void:
	for i in int(ceilf(sec / 0.1)):
		hud._process(0.1)

func _centre(sz: Vector2) -> Rect2:
	return Rect2(sz * 0.25, sz * 0.5)

# ------------------------------------------------------------------ mission, landing words
func test_the_mission_is_one_line_until_it_changes() -> void:
	var got: Array = await _land(P.DEVICES[0])
	var hud = got[0]
	got[1].quest = "[제1장] 출항 준비\n노바 테라 정비소에서 장비 1개를 구입하세요."
	_run(hud, 7.0)
	assert_false(hud.mission_open(), "folded")
	assert_eq(hud.quest_label.max_lines_visible, 1, "to one line")
	got[1].quest = "[제2장] 첫 번째 코어\n보레아스 성계의 봉인 코어를 1개 모으세요."
	_run(hud, 0.5)
	assert_true(hud.mission_open(), "a new mission unfolds")
	_run(hud, 7.0)
	assert_false(hud.mission_open(), "and folds again by itself")

func test_landing_words_only_where_the_explorer_is_new() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/world/planet_world.gd")
	var at := src.find("Events.say(arrival_text(")
	assert_true(at > 0 and src.substr(at - 200, 200).contains("if first_landing or first_region:"), "a place known already gets no landing words")

# ------------------------------------------------------------------ quiz
func test_the_quiz_waits_a_minute() -> void:
	var got: Array = await _land(P.DEVICES[1])
	var hud = got[0]
	GameState.pending_quiz = ["q_gravity_e1"]
	Events.quiz_ready.emit()
	_run(hud, 55.0)
	assert_false(hud.quiz_toast.visible, "not in the first minute")
	_run(hud, 6.0)
	assert_true(hud.quiz_toast.visible, "then it comes up")
	_run(hud, 10.5)
	assert_false(hud.quiz_toast.visible, "for ten seconds")

func test_the_quiz_never_comes_up_in_a_fight() -> void:
	var got: Array = await _land(P.DEVICES[9])
	var hud = got[0]
	GameState.pending_quiz = ["q_gravity_e1"]
	hud.landed_sec = 100.0
	hud.threat_mark.visible = true
	hud._on_quiz_ready()
	hud.tick_quiz(0.1)
	assert_false(hud.quiz_toast.visible, "an animal is after the explorer: it waits")
	hud.threat_mark.visible = false
	hud.tick_quiz(0.1)
	assert_true(hud.quiz_toast.visible, "it is over: now")
	hud.threat_mark.visible = true
	hud.tick_quiz(0.1)
	assert_false(hud.quiz_toast.visible, "attacked while it is up: it steps aside")
	GameState.pending_quiz = []
	hud.threat_mark.visible = false
	hud.tick_quiz(0.1)
	assert_false(hud.quiz_toast.visible, "answered in the academy meanwhile: nothing to tell")

func test_the_quiz_keeps_clear_of_the_jump_button() -> void:
	for i in [1, 3, 5, 7]:
		var d: Array = P.DEVICES[i]
		var got: Array = await _land(d)
		var hud = got[0]
		hud.landed_sec = 100.0
		Events.quiz_ready.emit()
		_run(hud, 0.3)
		assert_true(hud.quiz_toast.is_visible_in_tree(), d[0] + ": the notice is up")
		var q: Rect2 = hud.quiz_toast.get_global_rect()
		for b in got[2].find_children("*", "BaseButton", true, false):
			if b.is_visible_in_tree():
				var r: Rect2 = b.get_global_rect()
				var gap := Vector2(maxf(maxf(r.position.x - q.end.x, q.position.x - r.end.x), 0.0), maxf(maxf(r.position.y - q.end.y, q.position.y - r.end.y), 0.0)).length()
				assert_true(gap * P.css(d) >= 12.0, "%s: %.0f CSS px from %s" % [d[0], gap * P.css(d), b.name])
		_vp.queue_free()
		await tree.process_frame

# ------------------------------------------------------------------ the guide
func test_a_new_game_asks_for_the_guide_once() -> void:
	for m in GameState.MODES:   # (another file's game would be asked about first)
		DirAccess.remove_absolute(GameState.slot_path(m))
	_vp = P.screen(tree, P.DEVICES[9])
	var t = Title.new()
	t.standalone = true
	_vp.add_child(t)
	await P.frames(tree)
	t.new_game()
	assert_true(GameState.coach_pending, "a new game's first landing shows it")
	GameState.finish_coach()
	assert_false(GameState.coach_pending, "done")
	assert_true(GameState.read_settings()["coach_done"], "kept with the settings")
	t.confirm_pending = true   # (the second game replaces the first)
	t.new_game()
	assert_false(GameState.coach_pending, "another new game does not bring it back")
	t.continue_game()
	assert_false(GameState.coach_pending, "nor does going on with a saved one")
	for m in GameState.MODES:
		DirAccess.remove_absolute(GameState.slot_path(m))

func test_the_guide_goes_step_by_step_as_the_player_does_it() -> void:
	var got: Array = await _land(P.DEVICES[1], true)
	var hud = got[0]
	var w = got[1]
	var c: Coach = hud.coach
	assert_true(c.is_visible_in_tree(), "the guide is up")
	assert_true(c.title_label.text.begins_with("1/3") and c.title_label.text.contains("둘러보기"), "look around first (%s)" % c.title_label.text)
	_run(hud, 20.0)
	assert_eq(c.step, 0, "it waits for the player, not for a clock")
	w.player.global_position.x += 1.0
	_run(hud, 0.2)
	assert_eq(c.step, 0, "walking does not count as looking")
	for i in 10:
		w.player.yaw += 0.1
		hud._process(0.1)
	_run(hud, 1.5)
	assert_eq(c.step, 1, "looked around: next")
	assert_true(c.title_label.text.contains("걷기"), "walk")
	w.player.global_position.x += 50.0
	hud._process(0.1)
	_run(hud, 1.5)
	assert_eq(c.step, 1, "being carried is not walking")
	for i in 10:
		w.player.global_position.x += 0.5
		hud._process(0.1)
	_run(hud, 1.5)
	assert_eq(c.step, 2, "walked: next")
	assert_true(c.title_label.text.contains("스캔"), "scan")
	w.tools.holding = true
	w.tool = "laser"
	_run(hud, 2.0)
	assert_eq(c.step, 2, "the laser is no scanner")
	w.tool = "scanner"
	_run(hud, 2.0)
	assert_eq(c.step, Coach.STEPS.size(), "scanned: the closing line")
	assert_true(GameState.coach_done, "done for good")
	_run(hud, 5.0)
	assert_false(c.visible, "and gone")
	Events.planet_loaded.emit("novaterra")
	_run(hud, 1.0)
	assert_false(c.visible, "the next landing has none")

func test_the_guide_can_be_skipped() -> void:
	var got: Array = await _land(P.DEVICES[0], true)
	var c: Coach = got[0].coach
	assert_eq(c.skip_button.text, "건너뛰기", "its button")
	c.skip_button.pressed.emit()
	assert_false(c.visible, "gone at once")
	assert_true(GameState.coach_done, "and for good")
	assert_true(GameState.read_settings()["coach_done"], "in the settings")

func test_the_guide_speaks_of_fingers_or_of_keys() -> void:
	for s in Coach.STEPS:
		assert_false(RegEx.create_from_string("[A-Z]|키|마우스").search(s["touch"]) != null, "no key names for a finger: %s" % s["touch"])
		assert_true(RegEx.create_from_string("키").search(s["keys"]) != null, "keys for a keyboard: %s" % s["keys"])
	var got: Array = await _land(P.DEVICES[9], true)
	assert_true(got[0].coach.text_label.text.contains("화살표 키"), "a laptop reads its keys")
	_vp.queue_free()
	got = await _land(P.DEVICES[1], true)
	assert_true(got[0].coach.text_label.text.contains("손가락"), "a phone its fingers")

## A finger that plays on a touch laptop turns the guide's words at once.
func test_the_guide_changes_its_words_for_a_finger() -> void:
	var got: Array = await _land(P.DEVICES[9], true)
	var c: Coach = got[0].coach
	assert_true(c.text_label.text.contains("화살표"), "keys at first: %s" % c.text_label.text)
	load("res://scripts/player/input_mode.gd").fingers = true   # (TouchControls.show_controls)
	_run(got[0], 0.1)
	assert_true(c.text_label.text.contains("손가락"), "then the finger: %s" % c.text_label.text)
	assert_eq(c.step, 0, "the same step")
	load("res://scripts/player/input_mode.gd").reset()

## The touch controls that come up on a touch laptop turn the guide's words in the same moment, also while
## a menu is over it; a new HUD (a cave) starts with them.
func test_the_touch_controls_turn_the_guides_words() -> void:
	var got: Array = await _land(P.DEVICES[9], true)
	var hud = got[0]
	var c: Coach = hud.coach
	assert_true(c.text_label.text.contains("화살표"), "keys at first")
	got[1].ui_open = true
	_run(hud, 0.1)
	var tc = TouchScript.new()
	tc.world = got[1]
	got[1].add_child(tc)
	tc.visible = true
	hud.attach_touch(tc)
	assert_true(c.on_touch and c.text_label.text.contains("손가락"), "at once: %s" % c.text_label.text)
	got[1].ui_open = false
	hud.coach._show_step(1)
	assert_true(c.text_label.text.contains("왼쪽"), "and from there on: %s" % c.text_label.text)

## With another tool in hand the scan step says to pick the scanner first, and how.
func test_the_scan_step_asks_for_the_scanner() -> void:
	for i in [9, 1]:
		var got: Array = await _land(P.DEVICES[i], true)
		var hud = got[0]
		var w = got[1]
		var c: Coach = hud.coach
		c._show_step(2)
		_run(hud, 0.2)
		var usual: String = c.text_label.text
		assert_true(usual.contains("꾹"), "the scanner in hand: hold (%s)" % usual)
		for tool in ["capture", "laser"]:
			w.tool = tool
			_run(hud, 0.2)
			assert_true(c.text_label.text.begins_with("먼저 스캐너를 골라요"), "%s in hand: %s" % [tool, c.text_label.text])
			assert_true(c.text_label.text.contains("1 키") if i == 9 else RegEx.create_from_string("[A-Z0-9]|키|마우스").search(c.text_label.text) == null, "%s: how (%s)" % [P.DEVICES[i][0], c.text_label.text])
			await P.frames(tree)
			assert_eq(P.cut_texts(c, _vp), [], "its words fit")
			assert_true(_vp.get_visible_rect().encloses(c.get_global_rect()) and not c.get_global_rect().intersects(_centre(_vp.get_visible_rect().size)), "clear of the middle")
		w.tool = "scanner"
		_run(hud, 0.2)
		assert_eq(c.text_label.text, usual, "picked: on with it")
		_vp.queue_free()
		await tree.process_frame
	_vp = null

## The closing line points at something that is on the screen: no radar with 화면 정보 at 최소 or 숨김.
func test_the_closing_line_names_what_can_be_seen() -> void:
	for i in [9, 1]:
		var got: Array = await _land(P.DEVICES[i], true)
		var hud = got[0]
		for mode in ["full", "minimal", "hidden"]:
			hud.set_hud_mode(mode)
			hud.coach._show_step(Coach.STEPS.size())
			_run(hud, 0.2)
			var line: String = hud.coach.text_label.text
			assert_eq(line.contains("레이더"), hud._radar.is_visible_in_tree(), "%s, %s: %s" % [P.DEVICES[i][0], mode, line])
			assert_true(line.contains("레이더") or line.contains("지도"), "it says where to look: %s" % line)
			if i == 1:
				assert_true(RegEx.create_from_string("[A-Z]|키|마우스").search(line) == null, "no keys for a finger: %s" % line)
		hud.set_hud_mode("full")
		_vp.queue_free()
		await tree.process_frame
	_vp = null

func test_nothing_else_talks_while_the_guide_does() -> void:
	var got: Array = await _land(P.DEVICES[1], true)
	var hud = got[0]
	Events.lens_say.emit("노바 테라에 온 것을 환영해요. 정비소에서 장비를 갖추세요.")
	Events.science_note.emit("acid")
	hud.landed_sec = 100.0
	GameState.pending_quiz = ["q_gravity_e1"]
	Events.quiz_ready.emit()
	_run(hud, 1.0)
	assert_false(hud.mission_open() or hud.lens_label.visible, "the lens waits")
	assert_false(hud.science_card.visible, "the note waits")
	assert_false(hud.quiz_toast.visible, "the quiz waits")
	got[1].ui_open = true
	_run(hud, 0.3)
	assert_false(hud.coach.visible, "behind a menu the guide steps aside")
	got[1].ui_open = false
	_run(hud, 0.3)
	assert_true(hud.coach.visible, "and comes back")
	hud.coach.skip()
	_run(hud, 0.3)
	assert_true(hud.mission_open() and hud.lens_label.visible, "then the lens speaks")
	assert_true(hud.science_card.visible, "the note comes")

func test_the_guide_fits_every_screen_clear_of_the_view_and_of_the_rest() -> void:
	for large in [false, true]:
		for d in P.DEVICES:
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			var got: Array = await _land(d, true)
			var hud = got[0]
			var sz := _vp.get_visible_rect().size
			var what := "%s%s" % [d[0], ", large text" if large else ""]
			for i in Coach.STEPS.size():
				hud.coach._show_step(i)
				_run(hud, 0.3)
				await P.frames(tree)
				var r: Rect2 = hud.coach.get_global_rect()
				assert_true(Rect2(Vector2.ZERO, sz).encloses(r), "%s, step %d: on the screen (%s)" % [what, i, r])
				assert_false(r.intersects(_centre(sz)), "%s, step %d: clear of the middle (%s of %s)" % [what, i, r, sz])
				for p in hud.pieces():
					if p[0] != "coach":
						assert_false((p[1] as Rect2).grow(-1.0).intersects(r), "%s, step %d: clear of %s" % [what, i, p[0]])
				if got[2] != null:
					for b in got[2].find_children("*", "BaseButton", true, false):
						assert_false(b.is_visible_in_tree() and b.get_global_rect().intersects(r), "%s, step %d: clear of the button %s" % [what, i, b.name])
				assert_eq(P.cut_texts(hud.coach, _vp), [], "%s, step %d: words" % [what, i])
				assert_true(hud.coverage() <= (0.22 if large else 0.20), "%s, step %d: the HUD covers %.1f %%" % [what, i, hud.coverage() * 100.0])
			assert_eq(P.bad_buttons(hud.coach, _vp), [], what + ": 건너뛰기 finger-sized")
			_vp.queue_free()
			UIStyle.text_scale = 1.0
			await tree.process_frame
	_vp = null

func test_a_turned_phone_keeps_the_guide() -> void:
	var got: Array = await _land(P.DEVICES[0], true)
	var hud = got[0]
	P.on(P.DEVICES[1])
	_vp.size = Vector2i(P.logical(P.DEVICES[1]))
	_run(hud, 0.3)
	await P.frames(tree)
	assert_true(hud.coach.is_visible_in_tree() and hud.coach.step == 0, "still there")
	assert_true(_vp.get_visible_rect().encloses(hud.coach.get_global_rect()), "on the turned screen (%s)" % hud.coach.get_global_rect())

# ------------------------------------------------------------------ the mission's place
## A map as the mission sees it: a pod, a cave, the interactables.
class Map extends Node:
	var planet_id := "novaterra"
	var planet := {}
	var layout := {"cave": {}}
	var interactables: Array = []
	var player := Node3D.new()
	var revealed := true
	func _init() -> void:
		add_child(player)
	func pod_position() -> Vector3:
		return Vector3(0, 0, -20)
	func cave_position() -> Vector3:
		return Vector3(200, 0, 0)
	func temple_revealed() -> bool:
		return revealed

func _map(pid: String) -> Map:
	var m := Map.new()
	m.planet_id = pid
	m.planet = load("res://data/planets.gd").get_planet(pid)
	tree.root.add_child(m)
	return m

func test_the_mission_has_a_place() -> void:
	var hub := _map("novaterra")
	assert_eq(Objective.of(hub).get("name"), "탐사정", "no workshop on this map: the pod")
	hub.interactables = [{"pos": Vector3(-14, 0, 40), "prompt": "E · 엘레나 국장 · 임무"}, {"pos": Vector3(14, 0, 40), "prompt": "E · 빅터 정비장 · 정비소"}]
	assert_eq(Objective.of(hub), {"name": "정비소", "pos": Vector3(14, 0, 40)}, "chapter 1: the workshop")
	GameState.items["o2_tank_2"] = {"lv": 1, "dur": 100.0}
	assert_eq(Objective.of(hub)["name"], "탐사정", "chapter 2 at Nova Terra: to the pod")
	var a := _map("aether")
	a.layout = {"cave": {"entrance": [0, 0]}}
	assert_eq(Objective.of(a), {"name": "동굴", "pos": Vector3(200, 0, 0)}, "on a core world: its cave")
	a.revealed = false
	a.interactables = [{"pos": Vector3(90, 0, 0), "prompt": "E · 6진법 오벨리스크 해독"}, {"pos": Vector3(30, 0, 0), "prompt": "E · 6진법 오벨리스크 해독"}]
	assert_eq(Objective.of(a), {"name": "비석", "pos": Vector3(30, 0, 0)}, "a hidden temple: the nearest stone to read")
	GameState.cores["aether"] = true
	assert_eq(Objective.of(a)["name"], "탐사정", "its core taken: back to the pod")
	hub.queue_free()
	a.queue_free()
	await tree.process_frame

func test_distances_read_simply() -> void:
	assert_eq(Objective.distance_text(3.0), "여기", "there")
	assert_eq(Objective.distance_text(120.4), "120m", "metres")
	assert_eq(Objective.distance_text(1240.0), "1.2km", "kilometres")

func test_compass_and_radar_mark_it() -> void:
	var got: Array = await _land(P.DEVICES[9])
	var hud = got[0]
	var w = got[1]
	assert_true(hud.minimap.goal.is_empty() and hud.compass.goal.is_empty(), "no place: no mark")
	w.goal = {"name": "정비소", "pos": Vector3(50, 0, 0)}   # east
	_run(hud, 0.5)
	assert_eq(hud.minimap.goal, w.goal, "the radar has it")
	assert_eq(hud.compass.goal, w.goal, "the compass too")
	assert_eq(hud.minimap.goal_text(), "정비소 50m", "with its distance")
	assert_eq(hud.compass.goal_text(), "50m", "on both")
	var s: Dictionary = hud.minimap.goal_spot(Vector2(150, 150))
	assert_true(s["inside"] and s["at"].x > 75.0 and absf(s["at"].y - 75.0) < 0.5, "to the right on the radar (%s)" % s)
	w.goal = {"name": "동굴", "pos": Vector3(0, 0, 900)}
	_run(hud, 0.5)
	s = hud.minimap.goal_spot(Vector2(150, 150))
	assert_true(not s["inside"] and Rect2(0, 0, 150, 150).has_point(s["at"]) and s["at"].y > 130.0, "far south: at the lower edge (%s)" % s)
	assert_eq(hud.compass.goal_spot()["side"], 1 if hud.compass.goal_spot()["x"] > 150.0 else -1, "behind: at an end of the strip")
	w.player.yaw = PI   # turned south
	assert_eq(hud.compass.goal_spot()["side"], 0, "ahead: on the strip")
	assert_near(hud.compass.goal_spot()["x"], hud.compass.size.x * 0.5, 1.0, "in its middle")

## Until v4.7.1 the radar showed the planet's first map in every region.
func test_the_radar_shows_the_regions_own_map() -> void:
	var mm = load("res://scripts/ui/minimap.gd").new()
	GameState.current_planet = "pyro"
	GameState.current_region = "main"
	assert_eq(mm.map_path(), "res://assets/terrain/pyro_map.png", "the first map")
	GameState.current_region = "caldera"
	assert_eq(mm.map_path(), "res://assets/terrain/pyro__caldera_map.png", "a region has its own")
	assert_true(ResourceLoader.exists(mm.map_path()), "which is there")
	mm.free()

## A quiz that waited when the explorer went into a cave or warped (a new HUD) is told there.
func test_a_waiting_quiz_survives_a_new_hud() -> void:
	GameState.pending_quiz = ["q_gravity_e1"]
	var got: Array = await _land(P.DEVICES[9])
	_run(got[0], 1.0)
	assert_false(got[0].quiz_toast.visible, "not at once")
	got[0].landed_sec = got[0].QUIZ_AFTER
	_run(got[0], 0.2)
	assert_true(got[0].quiz_toast.visible, "after the first minute")
	_vp.queue_free()
	GameState.pending_quiz = []
	got = await _land(P.DEVICES[9])
	got[0].landed_sec = got[0].QUIZ_AFTER
	_run(got[0], 0.2)
	assert_false(got[0].quiz_toast.visible, "nothing waits: nothing told")
