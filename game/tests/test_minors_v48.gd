extends "res://tests/test_case.gd"
## v4.8: small faults found by the bug hunt in the screens and the lessons.

const Education = preload("res://data/education.gd")

## Every question of the level answered: "다음 문제" goes round them (it showed one and the same for ever),
## the ones answered wrong first.
func test_next_question_goes_on_when_all_are_answered() -> void:
	GameState.reset()
	var pool: Array = Education.quiz("middle")
	for q in pool:
		GameState.quiz_done[q["id"]] = true
	for i in [4, 7]:
		GameState.quiz_done.erase(pool[i]["id"])
		GameState.quiz_tried[pool[i]["id"]] = true
	var t = load("res://scripts/ui/terminal.gd").new()
	t.world = load("res://tests/stub_ui_world.gd").new()
	t.world.add_child(t)
	tree.root.add_child(t.world)
	await tree.process_frame
	var seen := []
	for i in 5:
		seen.append(t.current_quiz()["id"])
		assert_eq(t.current_quiz()["id"], seen[-1], "the question stays until it is answered")
		t.answer(seen[-1], int(Education.question(seen[-1])["answer"]) if i > 1 else 99)
		t.next_quiz()
	assert_eq(seen.slice(0, 2), [pool[4]["id"], pool[7]["id"]], "the ones answered wrong first")
	for i in range(1, 5):
		assert_true(seen[i] != seen[i - 1], "another question each time: %s" % str(seen))
	t.world.queue_free()
	await tree.process_frame

## The hazard band says how many seconds are left; it stood at the first number.
func test_the_warning_counts_down() -> void:
	GameState.reset()
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하")
	assert_eq(hud.warn_banner.text, "경보 · 화산탄 낙하  (6초)")
	hud._process(2.5)
	assert_eq(hud.warn_banner.text, "경보 · 화산탄 낙하  (4초)")
	Events.hazard_warning.emit("lava_bomb", 1.5, "화산탄 낙하")
	hud._process(2.0)
	assert_true(hud.warn_band.visible, "a short warning stays long enough to read")
	assert_eq(hud.warn_banner.text, "경보 · 화산탄 낙하", "with no seconds left it only says what")
	hud.queue_free()
	await tree.process_frame

## The sound switched on during the intro: its music starts (it was started once, muted, and never again) —
## and not later, in a world.
func test_the_intros_music_starts_when_the_sound_comes_on() -> void:
	var old: Dictionary = GameState.audio.duplicate()
	GameState.audio["muted"] = true
	Audio.apply_settings()
	Audio.music_intro()
	assert_false(Audio._music.playing, "muted: no music")
	GameState.audio["muted"] = false
	Audio.apply_settings()
	assert_true(Audio._music.playing, "the sound on: the intro's music")
	GameState.audio["muted"] = true
	Audio.apply_settings()
	Audio.music_intro()
	Audio.ambience("aether")
	GameState.audio["muted"] = false
	Audio.apply_settings()
	assert_false(Audio._music.playing, "not in a world")
	GameState.audio = old
	Audio.apply_settings()
	Audio.silence()

## Aether is a moon of a giant planet (its page, its sky): the lessons gave it two moons of its own.
func test_the_lessons_know_what_pulls_aethers_sea() -> void:
	var texts := [Education.concept("tides")["text"]["elementary"], str(Education.question("q_tides_e1")), str(Education.question("q_tides_m1")),
		str(load("res://data/science_notes.gd").ALL["tidal_surge"]), str(load("res://data/science_notes.gd").ALL["river_tidal"]),
		str(load("res://data/regions.gd").get_region("aether", "tidal"))]
	for t in texts:
		for w in ["달이 두 개", "두 달", "위성이 두 개", "두 위성"]:
			assert_false(String(t).contains(w), "'%s' in: %s" % [w, String(t).left(90)])

## A planet's escape velocity follows from its gravity and its radius (v = √(2gR)), as the academy teaches.
func test_escape_velocities_agree_with_gravity_and_size() -> void:
	var all: Dictionary = load("res://data/planets.gd").ALL
	for id in all:
		var p: Dictionary = all[id]
		var r := float(String(p["science"]["radius_km"]).replace(",", "").to_float()) * 1000.0
		var v := sqrt(2.0 * float(p["gravity_g"]) * 9.80665 * r) / 1000.0
		assert_true(absf(v - String(p["science"]["escape_vel"]).to_float()) <= 0.1, "%s: %s, computed %.1f km/s" % [id, p["science"]["escape_vel"], v])
