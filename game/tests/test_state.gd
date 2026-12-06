extends "res://tests/test_case.gd"

const GameStateScript = preload("res://autoload/game_state.gd")

func _new_state() -> Node:
	return GameStateScript.new()

func test_roundtrip() -> void:
	var a = _new_state()
	a.role_id = "explorer"
	a.credits = 1234
	a.science = 77
	a.discovered["volt_mantis"] = true
	a.cores["aether"] = true
	a.set_item("heat_coat", 4)
	a.captured.append("helio_lotus")
	a.journal.append({"title": "t", "body": "b"})
	var b = _new_state()
	b.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	assert_eq(b.role_id, "explorer", "role")
	assert_eq(b.credits, 1234, "credits")
	assert_eq(b.science, 77, "science")
	assert_true(b.discovered.has("volt_mantis"), "discovered")
	assert_eq(b.core_count(), 1, "cores")
	assert_true(b.has_item("heat_coat"), "owned")
	assert_eq(b.captured, ["helio_lotus"], "captured")
	a.free(); b.free()

func test_load_sanitizes_bad_save() -> void:
	var s = _new_state()
	s.from_dict({"version": 2, "role_id": "pirate", "credits": -50, "science": "99",
		"discovered": ["volt_mantis", "dragon"], "owned": ["heat_coat", "laser_sword"],
		"cores": ["aether", "mars"], "captured": ["helio_lotus", 42, "nope"], "journal": "x"})
	assert_eq(s.role_id, "researcher", "unknown role -> default")
	assert_eq(s.credits, 0, "negative credits clamped")
	assert_eq(s.science, GameStateScript.START_SP, "string number ignored -> default")
	assert_eq(s.discovered.keys(), ["volt_mantis"], "unknown species dropped")
	assert_eq(s.items.keys(), ["heat_coat"], "unknown item dropped")
	assert_eq(s.cores.keys(), ["aether"], "unknown planet dropped")
	assert_eq(s.captured, ["helio_lotus"], "bad cargo dropped")
	assert_eq(s.journal, [], "bad journal -> empty")
	s.from_dict({})
	assert_eq(s.credits, GameState.START_CR, "empty dict -> new game")
	s.free()

func test_single_death_event() -> void:
	var s = _new_state()
	var deaths := [0]
	s.died.connect(func(_c): deaths[0] += 1)
	s.oxygen = 1.0
	s.suit = 1.0
	s.apply_damage(50.0, 50.0, "test")
	s.apply_damage(50.0, 50.0, "test")
	assert_eq(deaths[0], 1, "died emitted once")
	s.respawn()
	assert_near(s.oxygen, 100.0, 0.01, "respawn oxygen")
	assert_false(s.dead, "alive after respawn")
	s.free()

func test_role_modifiers() -> void:
	var s = _new_state()
	s.role_id = "explorer"
	s.apply_damage(0.0, 10.0)
	assert_near(s.oxygen, 93.5, 0.001, "explorer o2 x0.65")
	s.role_id = "engineer"
	s.suit = 100.0
	s.apply_damage(20.0, 0.0)
	assert_near(s.suit, 85.0, 0.001, "engineer suit x0.75")
	s.free()

func test_respawn_loses_half_cargo() -> void:
	var s = _new_state()
	s.captured = ["a_one", "b_two", "c_three", "d_four"]
	s.respawn()
	assert_eq(s.captured.size(), 2, "half cargo lost")
	s.free()

func test_save_file_roundtrip() -> void:
	var s = _new_state()
	s.credits = 999
	var path := "user://test_save.json"
	assert_true(s.save_to(path), "saved")
	var t = _new_state()
	assert_true(t.load_from(path), "loaded")
	assert_eq(t.credits, 999, "credits restored")
	var f := FileAccess.open(path, FileAccess.WRITE)
	expect_error("Parse JSON failed")
	f.store_string("{broken json")
	f.close()
	var u = _new_state()
	assert_false(u.load_from(path), "corrupt file reports false")
	assert_eq(u.credits, GameState.START_CR, "corrupt file -> new game")
	DirAccess.remove_absolute(path)
	s.free(); t.free(); u.free()
