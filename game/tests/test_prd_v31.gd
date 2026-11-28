extends "res://tests/test_case.gd"
## v3.1 T6/T7: PRD items finished in v3.1 — UI and education (spec v3.1 §7).

const ScienceNotes = preload("res://data/science_notes.gd")
const Species = preload("res://data/species.gd")

func _world(id: String) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(n: Node) -> void:
	n.queue_free()
	await tree.process_frame

func _key(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	return ev

func _texts(root: Node) -> String:
	var all := []
	for c in root.find_children("*", "Control", true, false):
		if c is Label or c is Button:
			all.append(c.text)
	return "\n".join(all)

func _terminal(tab: String, w: Node = null) -> CanvasLayer:
	var term = load("res://scripts/ui/terminal.gd").new()
	term.world = w
	tree.root.add_child(term)
	term.open(tab)
	return term

# §7.1 ------------------------------------------------------------------------
func test_obelisk_reveals_temple() -> void:
	var w = await _world("mnemosyne")
	assert_false(w.temple_revealed(), "the buried temple is unknown before an obelisk is read")
	assert_eq(WorldMap.cave_label(w), "?", "the map shows a question mark")
	var term := _terminal("puzzle:obelisk_mnemosyne_0", w)
	for i in 3:
		var q: Dictionary = term.puzzle_question()
		term.answer_puzzle(q["choices"].find(q["answer"]))
	assert_true(w.temple_revealed(), "deciphering an obelisk reveals the temple entrance")
	assert_eq(WorldMap.cave_label(w), w.planet["cave_name"], "the map names it")
	var e: Vector2 = Layout.v2(w.layout["cave"]["entrance"])
	assert_true(w.waypoint != null and Vector2(w.waypoint.x, w.waypoint.z).distance_to(e) < 1.0, "a waypoint points to the entrance")
	term.queue_free()
	await _free(w)
	var v = await _world("aether")
	assert_true(v.temple_revealed(), "planets without obelisks show their cave as before")
	await _free(v)

func test_vendor_fact_card() -> void:
	var w = await _world("novaterra")
	var m: Market = w.find_child("Market", true, false)
	var cards := []
	var cb := func(t, b, img): cards.append([t, b, img])
	Events.info_card.connect(cb)
	m.talk(1)
	Events.info_card.disconnect(cb)
	assert_eq(cards.size(), 1, "talking to a vendor shows a fact card")
	assert_true(String(cards[0][1]).length() > 10, "the card has the fact")
	assert_true(GameState.facts.size() == 1, "the card is collected")
	var term := _terminal("academy")
	term.academy_view = "glossary"
	term.show_tab("academy")
	assert_true(_texts(term).contains(String(cards[0][1]).left(12)), "collected cards are listed in the academy")
	var d := GameState.to_dict()
	GameState.reset()
	GameState.from_dict(d)
	assert_eq(GameState.facts.size(), 1, "and saved")
	term.queue_free()
	await _free(w)

func test_terminal_weight() -> void:
	GameState.reset()
	GameState.current_planet = "terminus"
	var term := _terminal("planet")
	assert_true(_texts(term).contains("112 kg"), "the planet tab shows the weight at 1.6 G")
	term.academy_view = "lab"
	term.show_tab("academy")
	var lab := _texts(term)
	assert_true(lab.contains("몸무게") and lab.contains("25 kg"), "the lab lists the weight on every planet (Lumen 0.35 G ≈ 25 kg)")
	term.queue_free()
	GameState.reset()

func test_open_planets() -> void:
	GameState.reset()
	var open: Array = Sectors.open_planets()
	assert_true(open.has("aether") and not open.has("mnemosyne"), "only Boreas at the start")
	assert_false(open.has("architect"), "the gate needs its cores")
	assert_eq(Sectors.start_planets(), ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies"], "new games start in the first sector")
	GameState.cores["architect"] = true
	assert_true(Sectors.open_planets().has("mnemosyne"), "the Boreas gate opens Corvus")
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	assert_eq(t.planet_buttons.keys(), Sectors.start_planets(), "the title offers the start planets")
	t.queue_free()
	GameState.reset()

# §7.2 UI & education ----------------------------------------------------------
func test_mural_picture_card() -> void:
	var w = await _world("mnemosyne")
	var cards := []
	var cb := func(t, b, img): cards.append([t, b, img])
	Events.info_card.connect(cb)
	var murals: Array = w.scan_targets().filter(func(t): return String(t.get("title", "")).contains("벽화"))
	murals[0]["on_scan"].call()
	Events.info_card.disconnect(cb)
	assert_eq(cards.size(), 1, "deciphering a mural shows a picture card")
	assert_true(String(cards[0][2]).begins_with("res://assets/murals/") and ResourceLoader.exists(cards[0][2]), "with the mural picture")
	await _free(w)
	var fw = load("res://tests/fake_world.gd").new()
	tree.root.add_child(fw)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(fw)
	Events.info_card.emit("설계자 벽화", "설명", cards[0][2])
	assert_true(hud.info_card.visible and hud.info_image.texture != null, "the HUD shows the picture")
	hud.queue_free()
	fw.queue_free()

func test_observatory_solstice() -> void:
	var w = await _world("mnemosyne")
	var r: Ruins = w.find_child("Ruins", true, false)
	var obs: Dictionary = r.sites.filter(func(s): return s["type"] == "observatory")[0]
	var c: Vector2 = obs["c"]
	var marks: Array = []
	for n in w.find_children("*", "Node3D", true, false):
		if n.has_meta("solstice"):
			var d := Vector2(n.global_position.x, n.global_position.z) - c
			marks.append(fposmod(rad_to_deg(atan2(d.x, -d.y)) - TimeOfDay.sunrise_az(w.planet) + 180.0, 360.0) - 180.0)
	marks.sort()
	assert_eq(marks.size(), 2, "two solstice marker stones")
	if marks.size() == 2:
		assert_true(absf(marks[0] + Ruins.SOLSTICE_SWING) < 2.0 and absf(marks[1] - Ruins.SOLSTICE_SWING) < 2.0, "on either side of the equinox sunrise (%s)" % [marks])
	var notes := []
	var cb := func(id): notes.append(id)
	Events.science_note.connect(cb)
	var t: Array = w.scan_targets().filter(func(x): return String(x.get("title", "")) == "별 관측소")
	t[0]["on_scan"].call()
	Events.science_note.disconnect(cb)
	assert_true(notes.has("solstice"), "scanning teaches the solstices")
	for lv in ["elementary", "middle", "high"]:
		var txt := ScienceNotes.text("solstice", lv)
		assert_true(txt.contains("하지") and txt.contains("동지"), "solstice note at " + lv)
	await _free(w)

func test_landing_and_species_notes() -> void:
	for pair in [["abyssia", "black_hole_sky"], ["terminus", "tidal_lock"], ["lumen", "low_gravity"]]:
		var w = await _world(pair[0])
		var notes := []
		var cb := func(id): notes.append(id)
		Events.science_note.connect(cb)
		w.show_landing_notes()
		Events.science_note.disconnect(cb)
		assert_true(notes.has(pair[1]), "%s opens the %s note on landing" % pair)
		await _free(w)
	assert_false(ScienceNotes.get_note("bioluminescence").is_empty(), "a bioluminescence note")
	var noted := Species.ALL.filter(func(s): return s.get("note", "") == "bioluminescence")
	assert_true(noted.size() >= 2, "glowing species point to it")
	assert_true(Species.ALL.any(func(s): return s.get("note", "") == "leviathan"), "the leviathan points to its note")
	var w2 = await _world("abyssia")
	var giant: Creature = w2.creatures.filter(func(cr): return cr.species["id"] == "leviathan")[0]
	var got := []
	var cb2 := func(id): got.append(id)
	Events.science_note.connect(cb2)
	for i in 200:
		if w2.tools.apply_tool_to("scanner", giant, 0.5):
			break
	Events.science_note.disconnect(cb2)
	assert_true(got.has("leviathan"), "scanning a leviathan opens its note")
	await _free(w2)

func test_forecast_format() -> void:
	var w = await _world("solaris")
	var t: String = w.biome_label()
	assert_true(t.contains("예보 · ") and t.contains("초 후)"), "forecast reads '예보 · <날씨> (N분 N초 후)': %s" % t)
	await _free(w)

func test_quiz_toast_button() -> void:
	GameState.reset()
	var fw = load("res://tests/fake_world.gd").new()
	tree.root.add_child(fw)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	await tree.process_frame
	hud.bind(fw)
	GameState.queue_quiz("time:night")
	assert_true(hud.quiz_toast.visible, "a lens quiz shows an actionable notice")
	assert_true(_texts(hud.quiz_toast).contains("Y"), "with its key")
	var opened := []
	var cb := func(t): opened.append(t)
	Events.open_terminal.connect(cb)
	hud._unhandled_input(_key(KEY_Y))
	Events.open_terminal.disconnect(cb)
	assert_eq(opened, ["academy:quiz"], "Y opens the quiz")
	var term := _terminal("academy:quiz")
	assert_eq(term.tab, "academy", "academy tab")
	assert_eq(term.academy_view, "quiz", "on the quiz view")
	term.queue_free()
	hud.queue_free()
	fw.queue_free()
	GameState.reset()

func test_archaeologist_ruin_bonus() -> void:
	var w = await _world("mnemosyne")
	GameState.role_id = "archaeologist"
	var murals: Array = w.scan_targets().filter(func(t): return String(t.get("title", "")).contains("벽화"))
	var sp := GameState.science
	murals[0]["on_scan"].call()
	assert_eq(GameState.science - sp, int(round(40 * 1.45)), "archaeologists get +45% from murals")
	var term := _terminal("puzzle:obelisk_mnemosyne_1", w)
	var sp2 := GameState.science
	for i in 3:
		var q: Dictionary = term.puzzle_question()
		term.answer_puzzle(q["choices"].find(q["answer"]))
	assert_eq(GameState.science - sp2, int(round(60 * 1.45)), "and from obelisks")
	term.queue_free()
	await _free(w)

func test_card_stagger_005() -> void:
	assert_near(UIStyle.STAGGER, 0.05, 0.0001, "cards appear 0.05 s apart (spec v2 §5)")
	for f in ["res://scripts/ui/terminal.gd", "res://scripts/ui/title.gd"]:
		assert_true(FileAccess.get_file_as_string(f).contains("UIStyle.STAGGER"), f + " uses the shared stagger")

func test_map_close_button() -> void:
	var w = await _world("aether")
	var m = load("res://scripts/ui/world_map.gd").new()
	m.world = w
	tree.root.add_child(m)
	await tree.process_frame
	m.toggle()
	assert_true(m.visible, "map open")
	var close: Array = m.find_children("*", "Button", true, false).filter(func(b): return b.text.contains("닫기"))
	assert_eq(close.size(), 1, "a close button for touch screens")
	if close.size() == 1:
		assert_true(close[0].get_combined_minimum_size().y >= 48.0, "big enough to tap")
		close[0].pressed.emit()
		assert_false(m.visible, "tapping it closes the map")
	m.queue_free()
	await _free(w)

func test_phone_ui_scale() -> void:
	assert_eq(UIStyle.base_short_side(Vector2(390, 844), true), 540, "portrait phones get a bigger UI")
	assert_eq(UIStyle.base_short_side(Vector2(844, 390), true), 540, "landscape phones too")
	assert_eq(UIStyle.base_short_side(Vector2(1280, 720), false), 720, "desktop unchanged")
	assert_eq(UIStyle.base_short_side(Vector2(820, 1180), true), 720, "tablets unchanged")

## Debug ?pose=x,z,yaw,pitch (web smoke test: the market screenshot).
func test_url_pose_param() -> void:
	var Boot = load("res://scripts/boot.gd")
	assert_eq(Boot.parse_pose("0,40,180,-4"), Vector4(0, 40, 180, -4), "pose parsed")
	assert_eq(Boot.parse_pose("1,2"), Vector4.ZERO, "a short pose is ignored")
	assert_eq(Boot.parse_pose("a,b,c,d"), Vector4.ZERO, "a bad pose is ignored")
	tree.set_meta("spawn_pose", Vector4(0, 40, 180, -4))
	var w = await _world("novaterra")
	assert_false(tree.has_meta("spawn_pose"), "used once")
	assert_true(Vector2(w.player.global_position.x, w.player.global_position.z).distance_to(Vector2(0, 40)) < 0.5, "player placed at the pose")
	assert_near(w.player.yaw, deg_to_rad(180.0), 0.01, "facing the pose's yaw")
	await _free(w)

## Spec v3 §11 / v3.1 §7.2: no dead signals — every Events signal is emitted and listened to.
func test_every_event_signal_is_used() -> void:
	var src := ""
	for dir in ["res://autoload", "res://scripts", "res://scripts/world", "res://scripts/ui", "res://scripts/player", "res://scripts/hazards",
			"res://scripts/river", "res://scripts/cave", "res://scripts/creatures"]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd") and f != "events.gd":
				src += FileAccess.get_file_as_string(dir + "/" + f)
	var ev := FileAccess.get_file_as_string("res://autoload/events.gd")
	var re := RegEx.create_from_string("(?m)^signal (\\w+)")
	for m in re.search_all(ev):
		var sig := m.get_string(1)
		var emitted := src.contains("Events.%s.emit(" % sig) or ev.contains("%s.emit(" % sig)
		var heard := src.contains("Events.%s.connect(" % sig)
		assert_true(emitted, "Events.%s is emitted somewhere" % sig)
		assert_true(heard, "Events.%s is listened to somewhere" % sig)

func test_no_unused_leftovers() -> void:
	assert_false(FileAccess.get_file_as_string("res://autoload/audio.gd").contains("func set_muted"), "unused Audio.set_muted removed")
	assert_false(FileAccess.get_file_as_string("res://data/planets.gd").contains("galaxy_pos"), "unused galaxy_pos removed")
	assert_false(FileAccess.get_file_as_string("res://data/hazards.gd").contains("\"fx\":"), "unused hazard fx field removed")
