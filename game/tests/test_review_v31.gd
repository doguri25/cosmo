extends "res://tests/test_case.gd"
## Regression tests for the v3.1 whole-branch review findings.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Items = preload("res://data/items.gd")

func _world(id: String, seed_value: int = 1234, headless: bool = true) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.run_seed = seed_value
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = headless
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame

# C1: phones keep the 720 base (the 540 scale broke the portrait HUD)
func test_no_phone_rescale() -> void:
	assert_false(FileAccess.get_file_as_string("res://scripts/boot.gd").contains("content_scale_size"), "boot no longer shrinks the canvas on phones")

# I2: the sun rises in the east on every planet (the solstice note says so)
func test_sunrise_in_the_east() -> void:
	for pid in Planets.ALL:
		var p: Dictionary = Planets.ALL[pid]
		if TimeOfDay.allowed(p).has("fixed"):
			continue
		var rise := TimeOfDay.sunrise_az(p)
		assert_true(sin(deg_to_rad(rise)) > 0.2, "%s sunrise at %.0f° is in the east" % [pid, rise])
		var dawn := TimeOfDay.sun_dir(p, "dawn").x
		var dusk := TimeOfDay.sun_dir(p, "dusk").x
		assert_true(sin(deg_to_rad(dawn)) > 0.0 and sin(deg_to_rad(dusk)) < 0.0, "%s rises east (%.0f°), sets west (%.0f°)" % [pid, dawn, dusk])

# I3: before an obelisk is read the temple is not on the map, the compass or anywhere
func test_temple_hidden_everywhere_until_read() -> void:
	var w = await _world("mnemosyne")
	var cave_col := Color("#a78bfa")
	assert_false(w.compass_markers().any(func(m): return m["color"] == cave_col), "the compass hides the temple")
	assert_true(WorldMap.legend_text(w).contains("?"), "the map legend says the temple is unknown")
	GameState.seen_notes["temple_map:mnemosyne"] = true
	assert_true(w.compass_markers().any(func(m): return m["color"] == cave_col), "after reading an obelisk the compass shows it")
	await _free(w)

# I4: pointer lock on the web arrives a moment later; the flag must survive that
func test_mouse_lock_waits_for_the_browser() -> void:
	var m := MouseLock.new()
	assert_eq(m.toggle(), Input.MOUSE_MODE_CAPTURED, "C requests the lock")
	for i in 30:   # 0.5 s with the browser not locked yet
		assert_eq(m.sync(1.0 / 60.0, false, Input.MOUSE_MODE_VISIBLE), -1, "no new request while waiting")
	assert_true(m.locked, "still locked while the browser catches up")
	m.sync(0.016, false, Input.MOUSE_MODE_CAPTURED)
	m.sync(0.016, false, Input.MOUSE_MODE_VISIBLE)
	assert_false(m.locked, "Esc in the browser (locked, then free) frees the cursor")
	assert_eq(m.toggle(), Input.MOUSE_MODE_CAPTURED, "C again")
	m.sync(0.016, false, Input.MOUSE_MODE_CAPTURED)
	m.sync(0.016, true, Input.MOUSE_MODE_VISIBLE)   # a menu opens and frees the cursor
	assert_true(m.locked, "opening a menu keeps the wish to look with the mouse")
	assert_eq(m.sync(0.016, false, Input.MOUSE_MODE_VISIBLE), Input.MOUSE_MODE_CAPTURED, "closing the menu asks for the lock again")
	for i in 120:
		m.sync(1.0 / 60.0, false, Input.MOUSE_MODE_VISIBLE)
	assert_false(m.locked, "a lock the browser never grants gives up after the grace time")
	assert_eq(m.toggle(), Input.MOUSE_MODE_CAPTURED, "C locks")
	assert_eq(m.toggle(), Input.MOUSE_MODE_VISIBLE, "a second C frees at once")

# I5: the mural pictures stay put within a run
func test_mural_assignment_same_run() -> void:
	var w1 = await _world("mnemosyne", 77)
	var a: Array = (w1.find_child("Ruins", true, false) as Ruins).sites.map(func(s): return s.get("mural", ""))
	await _free(w1)
	var w2 = await _world("mnemosyne", 77)
	var b: Array = (w2.find_child("Ruins", true, false) as Ruins).sites.map(func(s): return s.get("mural", ""))
	await _free(w2)
	assert_true(a.filter(func(x): return x != "").size() >= 4, "murals recorded on their sites")
	assert_eq(a, b, "the same run seed gives the same mural on each wall")

# I6 (Review Focus 4): a click on a HUD button never fires the tool; a click on the game view does.
# The headless runner delivers no pushed mouse events to the GUI (checked with a bare Button), so
# this checks both halves of the path instead: what the GUI would catch at each point, and that the
# tool is read only from events the GUI left unhandled.
func _catchers(root: Node, at: Vector2) -> Array:
	return root.find_children("*", "Control", true, false).filter(func(c: Control):
		return c.is_visible_in_tree() and c.mouse_filter != Control.MOUSE_FILTER_IGNORE and c.get_global_rect().has_point(at))

func test_click_ui_vs_world() -> void:
	var w = await _world("aether", 1234, false)
	await tree.process_frame
	await tree.process_frame
	# v4.5 §2: the desktop HUD has no menu buttons (the keys); its tool bar is still buttons
	var btn: Button = w.hud.hotbar.get_child(0)
	assert_true(_catchers(w, btn.get_global_rect().get_center()).has(btn), "the GUI catches a click on the HUD button")
	var mid := tree.root.get_visible_rect().size * Vector2(0.5, 0.45)
	assert_eq(_catchers(w, mid).map(func(c): return c.name), [], "nothing on screen catches a click on the game view")
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = mid
	w._unhandled_input(down)
	assert_true(w.tools.holding, "a click the GUI leaves alone fires the tool")
	var re := RegEx.create_from_string("is_action_(just_)?pressed\\(\"use_tool\"\\)")
	for dir in ["res://scripts/world", "res://scripts/cave", "res://scripts/player", "res://scripts/ui"]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd"):
				assert_true(re.search(FileAccess.get_file_as_string(dir + "/" + f)) == null, "%s/%s does not poll the tool button (a HUD click would fire it)" % [dir, f])
	await _free(w)

func test_ruin_footprints_cover_their_parts() -> void:
	assert_true(float(Ruins.SITE["aqueduct"]["r"]) >= 16.0, "aqueduct footprint covers all three arches")
	assert_true(float(Ruins.SITE["observatory"]["r"]) >= 20.0, "observatory footprint covers the solstice stones")

func test_day_temperature_curve() -> void:
	var t: Dictionary = TimeOfDay.TEMP
	for s in ["morning", "noon", "afternoon", "dusk", "night"]:
		assert_true(t["dawn"] < t[s], "around sunrise is the coldest (dawn < %s)" % s)
	for s in ["dawn", "morning", "noon", "dusk", "night"]:
		assert_true(t["afternoon"] > t[s], "early afternoon is the warmest (afternoon > %s)" % s)

func test_night_side_is_safe_from_star_flares() -> void:
	var w = await _world("solaris")
	w.sky.set_time("night")
	w.sky.sun_boost = 2.2
	w.sky._apply(1.0)
	assert_true(w.sky.sun.light_energy < 0.55, "a flare does not brighten the moonlight into a lens flare (%.2f)" % w.sky.sun.light_energy)
	var Hazards = load("res://data/hazards.gd")
	var stars: Array = Hazards.DEFS.filter(func(h): return h.get("source", "") == "star").map(func(h): return h["id"])
	assert_true(stars.has("solar_flare") and stars.has("red_dwarf_flare"), "the star flares say where they come from (%s)" % [stars])
	var hd := HazardDirector.new()
	hd.configure(Hazards.for_planet("solaris"), [])
	hd.world = w
	hd.event("solar_flare").force_active()
	assert_near(hd.exposure(Vector3(10, 0, 10), false)["suit"], 0.0, 0.0001, "on the night side the planet itself blocks the star's flare")
	w.sky.set_time("noon")
	assert_true(hd.exposure(Vector3(10, 0, 10), false)["suit"] > 0.0, "in daylight the open ground is exposed")
	hd.free()
	await _free(w)

func test_second_sun_sets_at_night() -> void:
	var w = await _world("solaris")
	var day: Vector4 = w.sky.sky_mat.get_shader_parameter("sun2")
	assert_true(day.w > 0.0, "Solaris shows its second sun by day")
	w.sky.set_time("night")
	var night: Vector4 = w.sky.sky_mat.get_shader_parameter("sun2")
	assert_true(is_zero_approx(night.w), "no second sun at night")
	await _free(w)

func test_glowing_species_open_the_bioluminescence_note() -> void:
	var glow := Species.ALL.filter(func(s): return s.get("note", "") == "bioluminescence")
	assert_false(glow.any(func(s): return s["id"] == "prism_jelly"), "the refracting prism jelly is not called bioluminescent")
	assert_true(glow.size() >= 2, "glowing species still point to the note")

func test_texts_match_the_new_controls() -> void:
	var title := FileAccess.get_file_as_string("res://scripts/ui/title.gd")
	assert_true(title.contains("화살표") and not title.contains("Tab 터미널"), "the title's controls line matches v3.1")
	assert_eq(HUD_.button_text("지도", "M", true), "지도", "touch screens show no keyboard keys")
	assert_eq(HUD_.button_text("지도", "M", false), "지도 M", "keyboards show the key")
	assert_false(Items.by_id("plasma_core")["desc"].contains("메탄 거품 점화에도"), "every laser ignites methane, not only this one")

const HUD_ = preload("res://scripts/ui/hud.gd")

func test_waiting_card_after_queued_note() -> void:
	var fw = load("res://tests/fake_world.gd").new()
	tree.root.add_child(fw)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(fw)
	Events.science_note.emit("acid")
	Events.science_note.emit("crevasse")
	Events.info_card.emit("벽화", "설명", "")
	hud._close_note()
	assert_true(hud.science_card.visible, "the queued note shows next")
	hud._close_note()
	assert_true(hud.info_card.visible, "the waiting card is not lost")
	hud.queue_free()
	fw.queue_free()

func test_v3_obelisk_save_keeps_the_temple() -> void:
	GameState.reset()
	var d := GameState.to_dict()
	d["seen_notes"] = ["poi:obelisk_mnemosyne_0"]
	d["edu_level"] = "high"
	d["pending_quiz"] = ["q_daynight_e1", "q_daynight_h1"]
	GameState.from_dict(d)
	assert_true(GameState.seen_notes.has("temple_map:mnemosyne"), "an obelisk read in v3 keeps the temple on the map")
	assert_eq(GameState.pending_quiz, ["q_daynight_h1"], "waiting quizzes of other levels are dropped on load")
	GameState.reset()

func test_rock_detail_off_at_low_quality() -> void:
	var w = await _world("aether")
	assert_eq(float(w.terrain_mat.get_shader_parameter("rock_detail")), 1.0, "rock detail at high")
	await _free(w)
	GameState.quality = "low"
	var lo = load("res://scripts/world/planet_world.gd").new()
	lo.headless_fast = true
	tree.root.add_child(lo)
	await tree.process_frame
	await lo.load_planet("aether")
	assert_eq(float(lo.terrain_mat.get_shader_parameter("rock_detail")), 0.0, "rock detail off at low (phones)")
	await _free(lo)
	GameState.quality = "high"   # reset() keeps the graphics setting
	GameState.reset()

func test_weather_resume_toasts_a_change() -> void:
	var w = await _world("solaris")
	w.sky.set_weather("dust")
	w.sky.locked = true
	w.sky._next = "rain"
	var toasts := []
	var cb := func(t): toasts.append(t)
	Events.toast.connect(cb)
	w.sky.resume_after_hazard()
	Events.toast.disconnect(cb)
	assert_true(toasts.any(func(t): return String(t).begins_with("기상 변화")), "the weather change after a hazard is announced")
	await _free(w)
