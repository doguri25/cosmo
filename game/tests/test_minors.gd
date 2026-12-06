extends "res://tests/test_case.gd"
## Deferred minors from the v1 final review (spec v2 §7).

const Hazards = preload("res://data/hazards.gd")

func before_each(_t) -> void:
	GameState.reset()

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	w.setup(id)
	await tree.physics_frame
	return w

func _world(id: String) -> Node:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

# 1. cave death respawns at the cave entrance — the button must say so
func test_cave_respawn_label() -> void:
	var w = await _fake("pyro")
	w.cave = true
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(w)
	hud._on_died("test")
	assert_true(hud.respawn_button.text.contains("동굴 입구"), "cave death label: " + hud.respawn_button.text)
	w.cave = false
	hud._on_died("test")
	assert_true(hud.respawn_button.text.contains("탐사정"), "surface death label")
	hud.queue_free(); w.queue_free()

# 2/3. archaeologist + AI radar give earlier hazard warnings; ruins pay the archaeologist more
func test_hazard_warning_lead() -> void:
	assert_near(HazardDirector.warning_lead(10.0), 0.0, 0.001, "researcher: no extra lead")
	GameState.role_id = "archaeologist"
	assert_near(HazardDirector.warning_lead(10.0), 5.0, 0.001, "archaeologist: +50% of warn time")
	GameState.set_item("exp_radar", 4)
	assert_near(HazardDirector.warning_lead(10.0), 10.0, 0.001, "radar adds 5 s")

func test_archaeologist_poi_bonus_and_cave_key_per_planet() -> void:
	GameState.role_id = "archaeologist"
	var w = await _world("aether")
	var sp0 := GameState.science
	w._scan_poi("aether_poi_0", "x")
	assert_eq(GameState.science - sp0, int(round(60 * 1.45)), "ruin SP x1.45 for archaeologist")
	var cave_t: Dictionary = w.poi_targets.filter(func(t): return t["title"] == w.planet["cave_name"])[0]
	cave_t["on_scan"].call()
	assert_true(GameState.seen_notes.has("poi_aether_cave"), "cave key is per planet")
	w.queue_free()

# 4. title: quality survives continue; new game asks before overwriting
func test_title_quality_and_overwrite_confirm() -> void:
	GameState.visited["aether"] = true
	GameState.credits = 999
	GameState.quality = "high"
	GameState.save_game()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	GameState.quality = "low"
	t.continue_game()
	assert_eq(GameState.quality, "low", "quality toggle kept after continue")
	t.new_game()
	assert_eq(GameState.credits, 999, "first press only asks")
	assert_true(t.confirm_pending, "confirmation pending")
	t.new_game()
	assert_eq(GameState.credits, GameState.START_CR, "second press starts a new game")
	t.queue_free()

# 5. save sanitising extras
func test_journal_capped_and_cores_reject_non_planets() -> void:
	var j := []
	for i in 60:
		j.append({"title": "t%d" % i, "body": ""})
	GameState.from_dict({"version": GameState.SAVE_VERSION, "journal": j, "cores": ["novaterra", "aether"]})
	assert_eq(GameState.journal.size(), GameState.JOURNAL_MAX, "journal capped")
	assert_eq(GameState.cores.keys(), ["aether"], "hub can't hold a core")

# 6. overlapping weather events
func test_overlapping_weather_events() -> void:
	var w = await _fake("solaris")
	var sky: SkyWeather = w.add_sky()
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	hd.event("sandstorm").force_active()
	assert_eq(sky.weather, "dust", "storm weather")
	hd.event("solar_flare").force_active()
	hd.event("solar_flare").tick(30.0)
	assert_true(sky.locked, "storm still holds the weather")
	assert_eq(sky.weather, "dust", "weather not reset while the storm lasts")
	w.queue_free()

# 7. quicksand keeps head-bob and lets the touch jump button help
func test_quicksand_sink_and_touch_jump() -> void:
	var w = await _fake("solaris")
	w.place_player(0, 12)
	for i in 10:
		await tree.physics_frame
	var pl: Player = w.player
	pl.camera_sink = 0.6
	await tree.physics_frame
	assert_near(pl.camera.position.y, Player.EYE_HEIGHT - 0.6, 0.06, "sink offset applied by the player")
	var jumps := pl.jump_count
	pl.touch_jump = true
	await tree.physics_frame
	await tree.physics_frame
	assert_eq(pl.jump_count, jumps + 1, "touch jump counted")
	w.queue_free()

# 8. science note timers and toast overflow
func test_note_timer_and_toast_overflow() -> void:
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud._on_note("acid")
	var first_token: int = hud.note_token
	hud._close_note()
	hud._on_note("crevasse")
	hud._auto_close(first_token)
	assert_true(hud.science_card.visible, "old timer doesn't close the new note")
	for i in 9:
		hud._on_toast("toast %d" % i)
	for i in 3:
		await tree.process_frame
	assert_true(hud.toast_box.get_child_count() <= 5, "toast stack capped")
	hud.queue_free()

# 9. tools need line of sight
func test_tools_need_line_of_sight() -> void:
	var w = await _fake("aether")
	w.place_player(0, 12)
	for i in 5:
		await tree.physics_frame
	var c := Creature.new()
	c.player = w.player
	w.add_child(c)
	var p: Vector3 = w.player.global_position
	c.setup(load("res://data/species.gd").by_id("nebula_spire"), Vector3(p.x, w.hf.height_at(p.x, p.z - 12), p.z - 12), w.hf, w.hf.water_level, 0.0)
	w.creatures.append(c)
	w.player.set_look(0.0, 0.0)
	var t := ExplorerTools.new()
	t.world = w
	w.add_child(t)
	await tree.physics_frame
	assert_true(t._find_target() == c, "visible creature targeted")
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(10, 10, 1)
	cs.shape = sh
	wall.add_child(cs)
	w.add_child(wall)
	wall.global_position = p + Vector3(0, 0, -6)
	await tree.physics_frame
	await tree.physics_frame
	assert_true(t._find_target() == null, "creature behind a wall is not targeted")
	w.queue_free()

# 10. tests never touch the real save
func test_tests_use_temp_save_path() -> void:
	assert_true(GameState.save_path != GameState.SAVE_PATH, "runner redirects saves")

# 11. arrival line on first landing only; ?role= validated
func test_first_landing_and_role_param() -> void:
	var a = await _world("verdant")
	assert_true(a.first_landing, "first visit")
	a.queue_free()
	GameState.reset()
	var b = await _world("verdant")
	assert_true(b.first_landing, "reset() between loads clears visits")
	GameState.visited["verdant"] = true
	b.queue_free()
	var c = await _world("verdant")
	assert_false(c.first_landing, "second landing")
	c.queue_free()
	var Boot = load("res://scripts/boot.gd")
	GameState.role_id = "engineer"
	Boot.apply_args({"role": "pirate"})
	assert_eq(GameState.role_id, "engineer", "unknown role ignored")
	Boot.apply_args({"role": "explorer"})
	assert_eq(GameState.role_id, "explorer", "valid role applied")
