extends "res://tests/test_case.gd"
## v4.6 §F: free exploration opens every planet from the start — every sector and every gate world is a
## route (Sectors.all_open), the title offers every non-gate planet as the start, and the warp tab and
## the mission tab show no lock. Story mode keeps the v4.5.2 locks. Cores, chapters and the gate
## ceremony still count as before: only the routes are open.

const Planets = preload("res://data/planets.gd")

func after_each(_t) -> void:
	GameState.reset()

func _texts(root: Node) -> String:
	var all := []
	for c in root.find_children("*", "Control", true, false):
		if c is Label or c is Button:
			all.append(c.text)
	return "\n".join(all)

func _terminal(tab: String) -> CanvasLayer:
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open(tab)
	return term

## The planets a story game may warp to now (v4.5.2: the first sector, no gate).
func _boreas_open() -> Array:
	return Planets.ORDER.filter(func(id): return Sectors.of_planet(id) == "boreas" and not Sectors.is_gate(id))

func test_a_new_free_game_can_go_to_every_planet() -> void:
	GameState.reset()
	assert_eq(GameState.mode, "free", "a new game is free exploration")
	assert_true(Sectors.all_open(), "free exploration opens every route")
	for s in Sectors.ORDER:
		assert_true(Sectors.is_open(s), "sector %s open" % s)
	for id in Planets.ORDER:
		assert_true(Travel.can_go(id), "%s reachable in free exploration (gates too)" % id)
	assert_eq(Sectors.open_planets(), Planets.ORDER, "the warp list is every planet")
	assert_false(Travel.can_go("mars"), "an unknown planet is still refused")
	assert_false(Travel.can_go("architect", "caldera"), "and a region of another planet")

func test_a_story_game_opens_only_the_first_sector() -> void:
	GameState.reset()
	GameState.start_story("researcher")
	assert_eq(GameState.mode, "story", "story mode")
	assert_false(Sectors.all_open(), "story keeps its locks")
	assert_true(Sectors.is_open("boreas"), "the first sector is open")
	assert_false(Sectors.is_open("corvus") or Sectors.is_open("lyra"), "the later sectors are closed")
	for id in Planets.ORDER:
		assert_eq(Travel.can_go(id), _boreas_open().has(id), "story route to %s as in v4.5.2" % id)
	GameState.cores["architect"] = true
	assert_true(Travel.can_go("mnemosyne"), "the Boreas gate still opens Corvus in story")
	assert_false(Travel.can_go("lumen"), "the Corvus gate still needs the Corvus cores in story")

func test_start_planets_follow_the_mode() -> void:
	var every := Planets.ORDER.filter(func(id): return not Sectors.is_gate(id))
	assert_eq(Sectors.start_planets("free"), every, "free: every non-gate planet")
	assert_eq(Sectors.start_planets("story"), ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies"], "story: the first sector")
	assert_true(every.has("thalassia") and every.has("mnemosyne") and not every.has("nyx"), "Lyra and Corvus worlds, no gate")
	GameState.reset()
	assert_eq(Sectors.start_planets(), every, "without a mode: the game's mode (free)")
	GameState.start_story("researcher")
	assert_eq(Sectors.start_planets(), Sectors.start_planets("story"), "without a mode: the game's mode (story)")

func test_the_title_offers_every_non_gate_planet_for_free_exploration() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	assert_eq(t.planet_buttons.keys(), Sectors.start_planets("free"), "the start planets of free exploration")
	assert_true(t.planet_buttons.has("thalassia"), "a Lyra world can be the start")
	t.select_planet("mnemosyne")
	t.select_mode("free")
	t.new_game()
	if t.confirm_pending:   # an earlier test left a save: the first press asks to overwrite it
		t.new_game()
	assert_eq(GameState.current_planet, "mnemosyne", "a free game starts on a Corvus world")
	assert_true(Travel.can_go("nyx"), "and can go to the last gate")
	t.queue_free()
	await tree.process_frame

## Review focus #3: the title's mode switch must not carry "all open" into the story slot.
func test_a_story_game_after_a_free_one_has_its_locks() -> void:
	GameState.reset()
	assert_true(Travel.can_go("nyx"), "free: Nyx open")
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	t.select_mode("story")
	t.new_game()
	if t.confirm_pending:
		t.new_game()
	assert_eq(GameState.mode, "story", "the story slot")
	assert_false(Travel.can_go("nyx"), "no route to Nyx in a new story")
	assert_false(Travel.can_go("architect"), "the Boreas gate is locked in a new story")
	GameState.mode = "free"
	assert_true(Travel.can_go("nyx"), "free again: open (nothing cached)")
	GameState.mode = "story"
	assert_false(Travel.can_go("nyx"), "story again: locked (nothing cached)")
	t.queue_free()
	await tree.process_frame

func test_the_warp_and_mission_tabs_show_no_lock_in_free_mode() -> void:
	GameState.reset()
	var term := _terminal("warp")
	var txt := _texts(term)
	assert_false(txt.contains("잠김"), "no lock on any warp card in free exploration")
	for id in Planets.ORDER:
		assert_false(term._warp_locked(id), "%s not locked in the warp tab" % id)
	term.show_tab("mission")
	assert_false(_texts(term).contains("잠김"), "no locked sector in the mission tab")
	term.queue_free()
	GameState.start_story("researcher")
	term = _terminal("warp")
	assert_true(_texts(term).contains("잠김"), "story: the later worlds are locked on the warp tab")
	assert_true(term._warp_locked("nyx") and not term._warp_locked("aether"), "story: the locks of v4.5.2")
	term.show_tab("mission")
	assert_true(_texts(term).contains("잠김"), "story: the mission tab names the locked sectors")
	term.queue_free()
	await tree.process_frame

func test_free_mode_keeps_cores_chapters_and_the_gate_ceremony() -> void:
	GameState.reset()
	assert_false(Progression.gate_unlocked("boreas"), "the gate ceremony still needs the sector's cores")
	assert_eq(Progression.current_chapter()["kind"], "ready", "chapters start as before")
	var chapters := Progression.chapter_ids()
	GameState.start_story("researcher")
	assert_eq(Progression.chapter_ids(), chapters, "the same chapters in both modes")
	GameState.reset()
	GameState.owned["jet_boots"] = true
	for id in Sectors.core_planets("boreas"):
		GameState.cores[id] = true
	assert_true(Progression.gate_unlocked("boreas"), "the cores open the Boreas gate's sanctum")
	assert_eq(Progression.current_chapter()["id"], "boreas_gate", "the next chapter is the gate")
	assert_eq(Progression.unannounced_sector(), "", "an open route is not a cleared gate: no catch-up gate screen")
	GameState.cores["architect"] = true
	assert_eq(Progression.unannounced_sector(), "", "the Boreas gate opens Corvus, not a late sector")
	for id in Sectors.core_planets("corvus"):
		GameState.cores[id] = true
	GameState.cores["lumen"] = true
	assert_eq(Progression.unannounced_sector(), "lyra", "a free save past the Corvus gate still gets the Lyra screen once")

## Only the routes are open: free exploration can fly to a gate world early, but its sanctum core
## stays sealed until the sector's cores are in, so the gate chapter and its ceremony keep their order.
func test_a_gate_sanctum_stays_sealed_until_the_sector_cores_are_in() -> void:
	GameState.reset()
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("architect")
	cw.collect_core()
	assert_false(GameState.cores.has("architect"), "Architect-0's core waits for the Boreas cores")
	assert_false(Progression.check().has("boreas_gate"), "no gate chapter out of order")
	for id in Sectors.core_planets("boreas"):
		GameState.cores[id] = true
	cw.collect_core()
	assert_true(GameState.cores.has("architect"), "with the Boreas cores the sanctum gives its core")
	cw.queue_free()
	await tree.process_frame
