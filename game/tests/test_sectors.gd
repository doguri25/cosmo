extends "res://tests/test_case.gd"
## Open-ended story: everything follows the sector data (spec v2 §2).

const Planets = preload("res://data/planets.gd")

func before_each(_t) -> void:
	GameState.reset()

func _with_extra_planet() -> Dictionary:
	var ps: Dictionary = Planets.ALL.duplicate(true)
	ps["testworld"] = {"id": "testworld", "name": "테스트-X", "sector": "boreas", "is_hub": false, "unlocked_by_default": true, "order": 7}
	return ps

func test_sector_counts_follow_data() -> void:
	assert_eq(Sectors.core_total("boreas"), 5, "five core worlds today")
	assert_eq(Sectors.gate_of("boreas"), "architect", "gate")
	var ps := _with_extra_planet()
	assert_eq(Sectors.core_total("boreas", ps), 6, "adding a planet adds a core")
	var ids: Array = Progression.chapters(ps).map(func(c): return c["id"])
	assert_true(ids.has("boreas_core_6"), "a chapter appears for the new core")
	for id in ["aether", "verdant", "solaris", "pyro", "glacies"]:
		GameState.cores[id] = true
	assert_true(Progression.gate_unlocked("boreas"), "5/5 opens the gate today")
	assert_false(Progression.gate_unlocked("boreas", ps), "5/6 keeps it closed with the new planet")

func test_chapter_ids_stable() -> void:
	var ids: Array = Progression.chapters().map(func(c): return c["id"])
	assert_eq(ids, ["ch1_ready", "boreas_core_1", "boreas_core_2", "boreas_core_3", "boreas_core_4", "boreas_core_5", "boreas_gate",
		"corvus_core_1", "corvus_core_2", "corvus_core_3", "corvus_gate", "lyra_core_1", "lyra_core_2", "lyra_gate"],
		"chapter ids (Boreas ids unchanged for old saves)")
	var nums: Array = Progression.chapters().map(func(c): return c["num"])
	assert_eq(nums, range(1, 15), "numbering")

func test_load_v2_save_migrates() -> void:
	GameState.from_dict({"version": 2, "claimed": ["ch1_ready", "ch2_core1", "ch3_core2", "ch7_architect"], "cores": ["aether", "verdant"]})
	assert_true(GameState.claimed.has("boreas_core_1"), "ch2_core1 -> boreas_core_1")
	assert_true(GameState.claimed.has("boreas_core_2"), "ch3_core2 -> boreas_core_2")
	assert_true(GameState.claimed.has("boreas_gate"), "ch7_architect -> boreas_gate")
	assert_true(GameState.claimed.has("ch1_ready"), "ch1 kept")
	assert_eq(GameState.cores.size(), 2, "cores kept")

func test_after_gate_next_signal() -> void:
	GameState.owned["heat_coat"] = true
	for id in ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]:
		GameState.cores[id] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "corvus_core_1", "after the Boreas gate the Corvus cores begin")
	assert_true(Progression.quest_line().contains("코르비스"), "quest line names the next sector")
	assert_true(Progression.gate_cleared("boreas"), "boreas gate cleared")
	for id in ["mnemosyne", "abyssia", "terminus", "lumen"]:
		GameState.cores[id] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "lyra_core_1", "after the Corvus gate the Lyra cores begin (v4)")
	assert_true(Progression.quest_line().contains("리라"), "quest line names the next sector")

func test_core_texts_have_no_hardcoded_five() -> void:
	for path in ["res://scripts/ui/hud.gd", "res://scripts/ui/terminal.gd", "res://scripts/cave/cave_world.gd", "res://scripts/world/travel.gd", "res://data/quests.gd"]:
		var txt := FileAccess.get_file_as_string(path)
		assert_false(txt.contains("/5\"") or txt.contains("/ 5") or txt.contains("코어 5개") or txt.contains("다섯 코어"), "no hardcoded five in " + path)
