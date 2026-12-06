extends "res://tests/test_case.gd"

func before_each(_t) -> void:
	GameState.reset()

func test_chapter_advances_on_purchase_and_cores() -> void:
	assert_eq(Progression.current_chapter()["id"], "ch1_ready", "starts at ch1")
	GameState.set_item("heat_coat", 4)
	var claimed := Progression.check()
	assert_eq(claimed, ["ch1_ready"], "ch1 claimed")
	assert_eq(Progression.current_chapter()["id"], "boreas_core_1", "now first core chapter")
	GameState.cores["pyro"] = true
	Progression.check()
	assert_eq(Progression.current_chapter()["id"], "boreas_core_2", "any planet's core advances")
	assert_eq(Progression.check(), [], "no double claim")

func test_rewards_paid_once() -> void:
	var cr0 := GameState.credits
	GameState.set_item("heat_coat", 4)
	Progression.check()
	Progression.check()
	assert_eq(GameState.credits, cr0 + 320, "ch1 reward once (researcher credit x1)")

func test_architect_unlocks_at_five_cores() -> void:
	for id in ["aether", "verdant", "solaris", "pyro"]:
		GameState.cores[id] = true
	assert_false(Progression.gate_unlocked("boreas"), "4 cores: locked")
	GameState.cores["glacies"] = true
	assert_true(Progression.gate_unlocked("boreas"), "all sector cores: open")

func test_ending_after_architect_core() -> void:
	GameState.set_item("heat_coat", 4)
	for id in ["aether", "verdant", "solaris", "pyro", "glacies", "architect"]:
		GameState.cores[id] = true
	Progression.check()
	assert_true(Progression.gate_cleared("boreas"), "first sector finished")
	assert_false(Progression.is_finished(), "the story stays open for the next sector")

func test_buy_deducts_with_engineer_discount() -> void:
	GameState.role_id = "engineer"
	GameState.claimed["ch1_ready"] = true   # buying fires quest_changed; keep chapter rewards out of the price math
	GameState.credits = 1000
	GameState.science = 500
	assert_true(Shop.buy("heat_coat"), "bought")
	assert_eq(GameState.credits, 1000 - int(round(680 * 0.6)), "40% discount on CR (v4.6 Lv1 price)")
	assert_eq(GameState.science, 500 - int(round(220 * 0.6)), "40% discount on SP")
	assert_true(GameState.has_item("heat_coat"), "owned")

func test_cannot_buy_twice_or_without_funds() -> void:
	GameState.credits = 1000
	GameState.science = 500
	assert_true(Shop.buy("gas_filter"), "first buy")
	assert_false(Shop.buy("gas_filter"), "second buy refused")
	GameState.credits = 10
	assert_false(Shop.buy("warp_mk2"), "too poor")
	assert_false(GameState.has_item("warp_mk2"), "not owned")

func test_analyze_captured_gives_rewards() -> void:
	GameState.captured = ["volt_mantis", "helio_lotus"]
	var cr0 := GameState.credits
	var sp0 := GameState.science
	var n := Shop.analyze_all()
	assert_eq(n, 2, "two analysed")
	assert_eq(GameState.captured.size(), 0, "cargo emptied")
	assert_eq(GameState.analyzed_count, 2, "count")
	assert_true(GameState.credits > cr0 and GameState.science > sp0, "rewards paid")

func test_travel_locked_planet_refused() -> void:
	GameState.start_story(GameState.role_id)   # v4.6 §F: the locks are the story's (free exploration opens all)
	assert_false(Travel.can_go("architect"), "architect locked without cores")
	assert_false(Travel.go(tree, "architect"), "go refused")
	assert_false(Travel.can_go("mars"), "unknown planet refused")
	assert_true(Travel.can_go("pyro"), "wild planet open")
	for id in ["aether", "verdant", "solaris", "pyro", "glacies"]:
		GameState.cores[id] = true
	assert_true(Travel.can_go("architect"), "architect open after 5 cores")
	GameState.reset()

func test_warp_duration_upgrade() -> void:
	assert_near(Travel.duration(), 4.0, 0.001, "base warp")
	GameState.set_item("warp_mk2", 4)
	assert_near(Travel.duration(), 2.4, 0.001, "Mk.II warp")
