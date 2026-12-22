extends "res://tests/test_case.gd"
## Story mode (spec v4 §9, plan T5): every role's scene graph reaches its ending, no scene needs
## something that cannot happen within its act, choices set variables, the two save slots
## round-trip and migrate, the director waits out hazards, the dialogue panel works from the
## keyboard and keeps clear of the HUD panels, and free exploration is unchanged.

const Roles = preload("res://data/roles.gd")
const Common = preload("res://data/story/common.gd")
const HUD = preload("res://scripts/ui/hud.gd")
## test_review_v2 sizes: desktop 16:9, laptop 16:10, tablet 4:3, tablet portrait, phone portrait
const SIZES := [Vector2i(1280, 720), Vector2i(1152, 720), Vector2i(960, 720), Vector2i(720, 960), Vector2i(720, 1558)]

func before_each(_t) -> void:
	GameState.reset()
	Story.director.reset_runtime()
	for m in ["story", "free"]:   # other test files leave a free-slot save behind
		DirAccess.remove_absolute(GameState.slot_path(m))

func after_each(_t) -> void:
	Story.director.reset_runtime()
	for m in ["story", "free"]:
		DirAccess.remove_absolute(GameState.slot_path(m))
	GameState.reset()

func _key(k: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = true
	return e

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

## A world stand-in with what the director reads (spec: never interrupt a dangerous moment).
class FakeWorld extends Node:
	var ui_open := false
	var player: Node = null
	var hud: Node = null
	var hazard := ""
	var creatures: Array = []
	func active_hazard_text() -> String:
		return hazard

func _story(role: String) -> void:
	GameState.reset()
	GameState.role_id = role
	GameState.start_story(role)

# ------------------------------------------------------------------ the graph
func test_every_role_reaches_its_ending() -> void:
	for role in Roles.ORDER:
		var r := StoryCheck.run(role)
		assert_eq(r["errors"], [], "%s: story graph is consistent" % role)
		assert_true(int(r["ending"]) < StoryCheck.INF, "%s: the ending is reachable (stage %s)" % [role, r["ending"]])

func test_every_role_has_acts_scenes_missions_and_two_endings() -> void:
	for role in Roles.ORDER:
		var hero := StoryBook.hero(role)
		assert_true(hero.get("name", "") != "" and int(hero.get("age", 0)) > 0 and hero.get("motive", "") != "" and hero.get("voice", "") != "", "%s: protagonist profile" % role)
		var own := StoryBook.nodes(role).filter(func(n): return not n.get("main", false))
		for act in [0, 1, 2, 3]:
			var scenes := own.filter(func(n): return int(n["act"]) == act and n["kind"] == "scene").size()
			var missions := own.filter(func(n): return int(n["act"]) == act and n["kind"] == "mission").size()
			var want_s := 2 if act == 0 else 3
			var want_m := 1 if act == 0 else 2
			assert_true(scenes >= want_s and scenes <= 4, "%s act %d: %d role scenes" % [role, act, scenes])
			assert_true(missions >= want_m and missions <= 3, "%s act %d: %d role missions" % [role, act, missions])
		var end := StoryBook.ending(role)
		assert_eq(end["branches"].size(), 2, "%s: two ending branches" % role)
		for b in end["branches"]:
			assert_eq(b["stills"].size(), 2, "%s/%s: two stills" % [role, b["id"]])
			for p in b["stills"]:
				assert_true(ResourceLoader.exists(p), "%s still exists: %s" % [role, p])
			assert_true(b["text"].size() >= 2, "%s/%s: ending text" % [role, b["id"]])
	assert_eq(Common.HEROES.keys().size(), 6, "six protagonists")
	for id in ["victor", "hana", "archivist", "lyra_analyst"]:
		assert_true(Common.NPCS.has(id), "NPC %s" % id)
	var names := {"researcher": "서윤하", "commercial": "바레크 오", "explorer": "미르 안", "engineer": "도하 킴", "mercenary": "카야 렌", "archaeologist": "이오 바스"}
	for role in names:
		assert_eq(StoryBook.hero(role)["name"], names[role], "protagonist of %s" % role)

## A scene in act 1 that needs a Corvus planet can only fire after the Boreas gate: the checker
## must call that out (spec v4 §10.5), and must find a cycle or a dangling dependency.
func test_checker_finds_contradictions() -> void:
	var nodes := [
		{"id": "a", "act": 1, "kind": "scene", "after": [], "when": {"visited": "mnemosyne"}, "lines": []},
		{"id": "b", "act": 2, "kind": "scene", "after": ["c"], "when": {}, "lines": []},
		{"id": "c", "act": 2, "kind": "scene", "after": ["b"], "when": {}, "lines": []},
		{"id": "d", "act": 2, "kind": "scene", "after": ["nope"], "when": {}, "lines": []},
		{"id": "e", "act": 1, "kind": "scene", "after": [], "when": {"scanned": "volt_mantis"}, "lines": []},
	]
	var r := StoryCheck.run_nodes(nodes, {}, "e")
	var text := "\n".join(r["errors"])
	assert_true(text.contains("a:") and text.contains("act"), "act-1 scene needing a Corvus planet is reported: " + text)
	assert_true(text.contains("b:") and text.contains("c:"), "a cycle is reported")
	assert_true(text.contains("d:") and text.contains("nope"), "an unknown dependency is reported")
	assert_false(text.contains("e:"), "a Boreas condition in act 1 is fine")

## The checker reads planets, sectors, regions, species and hazards from the data at run time:
## a condition on content that is not in the data yet is dormant, and only shared-interface ids
## may be missing (so a typo is an error, and once the content lands it is checked).
func test_checker_reads_the_data_at_run_time() -> void:
	var lyra_open := Sectors.ALL["lyra"]["status"] == "open"
	assert_eq(StoryCond.exists({"visited": "thalassia"}), Planets_has("thalassia"), "Lyra planet condition follows planets.gd")
	assert_eq(StoryCond.exists({"region": "aether:tidal"}), StoryCond.data_has("region", "aether:tidal"), "region condition follows regions.gd")
	assert_eq(StoryCond.exists({"colossus": "tide_chorister"}), StoryCond.data_has("colossus", "tide_chorister"), "colossus condition follows species.gd")
	assert_eq(StoryCond.exists({"disaster": "quake"}), StoryCond.data_has("disaster", "quake"), "disaster condition follows hazards.gd")
	assert_true(StoryCond.exists({"visited": "aether"}), "existing planet")
	assert_false(StoryCond.exists({"visited": "atlantis"}), "unknown planet")
	if lyra_open:
		assert_eq(Sectors.gate_of("lyra"), "nyx", "the Lyra gate is nyx (plan)")
	var iface := Common.INTERFACE
	var missing := {}
	for role in Roles.ORDER:
		var r := StoryCheck.run(role)
		for id in r["dormant"]:
			var n := StoryBook.node(role, id)
			var gone := StoryCheck.missing_refs(n)
			assert_false(gone.is_empty(), "%s/%s is dormant only because its content is missing" % [role, id])
			for ref in gone:
				missing["%s:%s" % ref] = true
		for n in StoryBook.nodes(role):
			for ref in StoryCheck.node_refs(n):
				var known: bool = StoryCond.data_has(ref[0], ref[1]) or iface.get(ref[0], []).has(ref[1])
				assert_true(known, "%s/%s names a known %s: %s" % [role, n["id"], ref[0], ref[1]])
	print("    story content still waiting for other tasks: ", missing.keys().size(), " ids")

func Planets_has(id: String) -> bool:
	return load("res://data/planets.gd").ALL.has(id)

func test_lines_fit_the_dialogue_and_speakers_exist() -> void:
	for role in Roles.ORDER:
		var declared := StoryBook.vars(role)
		for n in StoryBook.nodes(role) + [StoryBook.ending(role)]:
			for key in ["lines", "done_lines"]:
				for l in n.get(key, []):
					assert_true(StoryBook.speaker(role, l[0]).get("name", "") != "", "%s/%s: speaker %s" % [role, n.get("id", ""), l[0]])
					assert_true(String(l[1]).length() <= 120, "%s/%s: line fits (%d chars)" % [role, n.get("id", ""), String(l[1]).length()])
			for c in n.get("choices", []):
				assert_true(String(c["text"]).length() <= 30, "%s/%s: choice fits: %s" % [role, n.get("id", ""), c["text"]])
				for v in c.get("set", {}):
					assert_true(declared.has(v), "%s/%s: choice sets a declared variable %s" % [role, n.get("id", ""), v])
				for l in c.get("reply", []):
					assert_true(String(l[1]).length() <= 120, "%s/%s: reply fits" % [role, n.get("id", "")])
			assert_true(n.get("choices", []).size() <= 3, "%s/%s: at most 3 choices" % [role, n.get("id", "")])
			var rw: Dictionary = n.get("reward", {})
			if rw.has("item"):
				assert_false(load("res://data/items.gd").by_id(rw["item"]).is_empty(), "reward item exists")

# ------------------------------------------------------------------ choices and variables
func test_choices_set_variables_and_pick_the_ending() -> void:
	for role in Roles.ORDER:
		_story(role)
		var with_choice: Array = StoryBook.nodes(role).filter(func(n): return n.get("choices", []).size() >= 2 and not n["choices"][0].get("set", {}).is_empty())
		assert_true(with_choice.size() >= 8, "%s: many scenes offer choices (%d)" % [role, with_choice.size()])
		var n: Dictionary = with_choice[0]
		var before: Dictionary = GameState.story["vars"].duplicate()
		Story.director.finish_node(n, 0)
		for v in n["choices"][0]["set"]:
			var d = n["choices"][0]["set"][v]
			if d is int:
				assert_eq(int(GameState.story["vars"][v]), int(before[v]) + d, "%s: choice changes %s" % [role, v])
		assert_eq(int(GameState.story["choices"][n["id"]]), 0, "%s: choice remembered" % role)
		assert_true(GameState.story["done"].has(n["id"]), "%s: scene done" % role)
		var end := StoryBook.ending(role)
		var var_name: String = end["var"]
		var vs: Dictionary = GameState.story["vars"].duplicate()
		vs[var_name] = 3
		assert_eq(StoryBook.branch(role, vs)["id"], end["branches"][0]["id"], "%s: high %s -> first ending" % [role, var_name])
		vs[var_name] = -3
		assert_eq(StoryBook.branch(role, vs)["id"], end["branches"][1]["id"], "%s: low %s -> second ending" % [role, var_name])
		var ups := 0
		var downs := 0
		for m in StoryBook.nodes(role):
			for c in m.get("choices", []):
				var d = c.get("set", {}).get(var_name, 0)
				ups += 1 if d is int and d > 0 else 0
				downs += 1 if d is int and d < 0 else 0
		assert_true(ups >= 3 and downs >= 3, "%s: both endings can be chosen (%d up, %d down)" % [role, ups, downs])

func test_rewards_and_debt_payment() -> void:
	_story("commercial")
	GameState.credits = 1200
	var pay := StoryBook.node("commercial", "c_1m1")
	Story.director.finish_node(pay, -1)
	assert_eq(GameState.credits, 200, "the debt payment takes the credits (no role multiplier)")
	var sp0 := GameState.science
	Story.director.finish_node(StoryBook.node("commercial", "c_pm"), -1)
	assert_true(GameState.science > sp0, "a mission reward pays science points")

# ------------------------------------------------------------------ saves
func test_story_state_round_trips_and_sanitises() -> void:
	_story("explorer")
	GameState.story["done"]["main_p_arrival"] = true
	GameState.story["state"]["e_1m1"] = "active"
	GameState.story["vars"]["path"] = 2
	GameState.story["choices"]["e_p1"] = 1
	GameState.story["hazards"]["volcanic_bombs"] = 2
	GameState.story["captured"]["glyph_moth"] = true
	var d := GameState.to_dict()
	assert_eq(d["mode"], "story", "mode saved")
	GameState.from_dict(JSON.parse_string(JSON.stringify(d)))
	assert_eq(GameState.mode, "story", "mode loaded")
	assert_true(GameState.story["done"].has("main_p_arrival"), "done scenes kept")
	assert_eq(GameState.story["state"].get("e_1m1"), "active", "mission state kept")
	assert_eq(int(GameState.story["vars"]["path"]), 2, "variables kept")
	assert_eq(int(GameState.story["choices"]["e_p1"]), 1, "choices kept")
	assert_eq(int(GameState.story["hazards"]["volcanic_bombs"]), 2, "survived disasters kept")
	assert_true(GameState.story["captured"].has("glyph_moth"), "captures kept")
	# corrupt and foreign data
	var bad := d.duplicate(true)
	bad["story"] = {"role": "explorer", "done": ["main_p_arrival", "nope", 7], "state": {"e_1m1": "weird", "x": "active"},
		"vars": {"path": "lots", "hack": 99, "trust_victor": 2.0}, "choices": {"e_p1": "a", "e_p2": 9}, "hazards": {"lava": 2, "volcanic_bombs": "x"}, "captured": [1], "ending": 5}
	GameState.from_dict(bad)
	var s: Dictionary = GameState.story
	assert_eq(s["done"].keys(), ["main_p_arrival"], "unknown scenes dropped")
	assert_false(s["state"].has("x") or s["state"].has("e_1m1"), "bad mission states dropped")
	assert_eq(int(s["vars"]["path"]), 0, "a non-number variable falls back")
	assert_false(s["vars"].has("hack"), "undeclared variables dropped")
	assert_eq(int(s["vars"]["trust_victor"]), 2, "float variable read as int")
	assert_true(s["choices"].is_empty(), "bad choices dropped")
	assert_true(s["hazards"].is_empty(), "bad hazard records dropped")
	assert_eq(s["ending"], "", "bad ending dropped")
	bad["story"] = "garbage"
	GameState.from_dict(bad)
	assert_eq(GameState.story["role"], "explorer", "garbage story -> fresh story for the role")
	bad["story"] = {"role": "mercenary", "done": ["main_p_arrival"]}
	GameState.from_dict(bad)
	assert_true(GameState.story["done"].is_empty(), "a story of another role is not used")

func test_old_save_becomes_the_free_slot() -> void:
	var old := {"version": 3, "role_id": "engineer", "credits": 777, "visited": ["novaterra", "aether"], "current_planet": "aether"}
	var f := FileAccess.open(GameState.slot_path("free"), FileAccess.WRITE)
	f.store_string(JSON.stringify(old))
	f.close()
	GameState.reset()
	assert_true(GameState.load_latest(), "old save loads")
	assert_eq(GameState.mode, "free", "an old save is the free slot")
	assert_eq(GameState.credits, 777, "its progress is kept")
	assert_true(GameState.story.is_empty() or GameState.story.get("done", {}).is_empty(), "no story progress")
	# a story game goes to its own file and does not touch the free one
	_story("researcher")
	GameState.credits = 42
	GameState.visited["novaterra"] = true
	GameState.save_game()
	assert_true(FileAccess.file_exists(GameState.slot_path("story")), "story slot written")
	assert_eq(int(GameState.peek_slot("free").get("credits", 0)), 777, "free slot untouched")
	assert_eq(GameState.peek_slot("story").get("role_id"), "researcher", "peek reads the story slot")
	assert_true(GameState.slot_progress("story") and GameState.slot_progress("free"), "both slots have progress")
	GameState.reset()
	GameState.load_latest()
	assert_eq(GameState.mode, "story", "continue picks the slot saved last")
	assert_eq(GameState.credits, 42, "story progress back")
	GameState.mode = "free"
	GameState.load_game()
	assert_eq(GameState.credits, 777, "the free slot is still there")
	# a corrupt slot file
	f = FileAccess.open(GameState.slot_path("story"), FileAccess.WRITE)
	f.store_string("{not json")
	f.close()
	assert_true(GameState.peek_slot("story").is_empty(), "a corrupt slot peeks empty")
	assert_false(GameState.slot_progress("story"), "and has no progress")
	GameState.reset()
	GameState.load_latest()
	assert_eq(GameState.mode, "free", "load_latest skips a corrupt slot")

# ------------------------------------------------------------------ the director
func test_director_queues_scenes_and_waits_out_hazards() -> void:
	_story("researcher")
	GameState.current_planet = "novaterra"
	var w := FakeWorld.new()
	w.player = Node.new()
	w.add_child(w.player)
	tree.root.add_child(w)
	var d: StoryDirector = Story.director
	d.world_override = w
	d.evaluate()
	assert_true(d.queue.has("main_p_arrival"), "the opening scene is queued at Nova Terra")
	w.hazard = "● 진행 화산탄"
	d.tick(5.0)
	assert_eq(d.danger(w), "hazard", "an active hazard is a dangerous moment")
	assert_true(d.panel == null, "no dialogue during a hazard")
	w.hazard = ""
	w.ui_open = true
	d.tick(5.0)
	assert_true(d.panel == null, "no dialogue over an open menu")
	w.ui_open = false
	GameState.oxygen = 10.0
	d.tick(5.0)
	assert_eq(d.danger(w), "vitals", "low oxygen is a dangerous moment")
	GameState.oxygen = 100.0
	d.tick(0.5)
	assert_true(d.panel == null, "waits a calm moment after the danger passed")
	d.tick(3.0)
	assert_true(d.panel != null, "then the dialogue opens")
	assert_eq(w.process_mode, Node.PROCESS_MODE_DISABLED, "the world is paused while it is open")
	assert_true(w.ui_open, "the world knows a menu is open")
	# play through: Enter through the lines, then a choice
	var guard := 0
	while d.panel != null and guard < 200:
		guard += 1
		if d.panel.waiting_choice():
			d.panel.handle_key(KEY_1)
		else:
			d.panel.handle_key(KEY_ENTER)
		await tree.process_frame
	assert_true(GameState.story["done"].has("main_p_arrival"), "scene recorded as done")
	assert_true(guard < 200, "the scenes end")
	assert_eq(w.process_mode, Node.PROCESS_MODE_INHERIT, "the world runs again")
	assert_false(w.ui_open, "menu flag released")
	assert_true(GameState.journal.any(func(e): return String(e["title"]).contains("이야기")), "journal entry")
	d.world_override = null
	w.queue_free()

func test_director_tracks_disasters_and_captures() -> void:
	_story("engineer")
	var w := FakeWorld.new()
	w.player = Node.new()
	w.add_child(w.player)
	tree.root.add_child(w)
	var d: StoryDirector = Story.director
	d.world_override = w
	Events.hazard_started.emit("volcanic_bombs")
	w.hazard = "● 진행 화산탄"
	d.tick(0.6)
	assert_eq(int(GameState.story["hazards"].get("volcanic_bombs", 0)), 1, "witnessed")
	w.hazard = ""
	d.tick(0.6)
	assert_eq(int(GameState.story["hazards"].get("volcanic_bombs", 0)), 2, "survived once the danger passed")
	assert_true(StoryCond.met({"hazard": "volcanic_bombs", "survived": true}, GameState.story), "condition met")
	Events.hazard_started.emit("acid_rain")
	GameState.died.emit("test")
	w.hazard = ""
	d.tick(0.6)
	assert_eq(int(GameState.story["hazards"].get("acid_rain", 0)), 1, "dying is not surviving")
	Events.captured.emit("glyph_moth")
	assert_true(StoryCond.met({"captured": "glyph_moth"}, GameState.story), "capture recorded")
	d.world_override = null
	w.queue_free()

func test_missions_activate_and_complete() -> void:
	_story("researcher")
	for id in ["main_p_arrival", "r_p1", "r_p2"]:
		GameState.story["done"][id] = true
	var d: StoryDirector = Story.director
	d.evaluate()
	assert_eq(GameState.story["state"].get("r_pm"), "active", "mission offered once its scene is done")
	assert_true(d.active_missions().any(func(n): return n["id"] == "r_pm"), "listed as active")
	assert_true(d.hud_line().contains(StoryBook.node("researcher", "r_pm")["title"]), "HUD mission line")
	GameState.set_item("gas_filter", 4)
	d.evaluate()
	assert_true(d.queue.has("r_pm"), "a met goal queues the completion talk")
	d.finish_node(StoryBook.node("researcher", "r_pm"), -1)
	assert_eq(GameState.story["state"].get("r_pm"), "done", "mission done")

func test_free_mode_is_unchanged() -> void:
	GameState.reset()
	assert_eq(GameState.mode, "free", "new state is free exploration")
	var d: StoryDirector = Story.director
	d.evaluate()
	assert_true(d.queue.is_empty(), "no scenes in free mode")
	assert_eq(d.hud_line(), "", "no story line on the HUD")
	assert_eq(Story.hud_line(), "", "no story line from the autoload")
	assert_false(GameState.to_dict().has("story") and not GameState.to_dict()["story"].is_empty(), "no story data in a free save")
	# the last gate still opens today's ending screen in free mode, but not in story mode
	var opened := []
	var cb := func(tab): opened.append(tab)
	Events.open_terminal.connect(cb)
	for p in Sectors.planets_in("boreas") + Sectors.planets_in("corvus") + Sectors.planets_in("lyra"):
		if not load("res://data/planets.gd").ALL[p].get("is_hub", false):
			GameState.cores[p] = true
	GameState.set_item("gas_filter", 4)
	Story._on_changed()
	assert_true(opened.has("ending"), "free mode: the gate screen opens")
	opened.clear()
	_story("researcher")
	for p in Sectors.planets_in("boreas") + Sectors.planets_in("corvus") + Sectors.planets_in("lyra"):
		if not load("res://data/planets.gd").ALL[p].get("is_hub", false):
			GameState.cores[p] = true
	GameState.set_item("gas_filter", 4)
	Story._on_changed()
	assert_false(opened.has("ending"), "story mode: the story ending replaces the last gate screen")
	Events.open_terminal.disconnect(cb)

# ------------------------------------------------------------------ dialogue panel
func _pages() -> Array:
	return StoryBook.pages("researcher", StoryBook.node("researcher", "r_p1"), {})

func test_dialogue_panel_keyboard() -> void:
	var p := DialoguePanel.new()
	tree.root.add_child(p)
	var node := StoryBook.node("researcher", "r_p1")
	p.setup(_pages(), node["choices"])
	var got := [-2]
	p.finished.connect(func(c): got[0] = c)
	await tree.process_frame
	assert_eq(p.page, 0, "first line")
	assert_true(p.handle_key(KEY_ENTER), "Enter handled")   # finishes the typing
	p.handle_key(KEY_ENTER)
	assert_eq(p.page, 1, "Enter goes to the next line")
	p.handle_key(KEY_SPACE)
	p.handle_key(KEY_SPACE)
	assert_eq(p.page, 2, "Space too")
	for i in 20:
		if p.waiting_choice():
			break
		p.handle_key(KEY_ENTER)
	assert_true(p.waiting_choice(), "choices after the last line")
	assert_eq(p.choice_buttons.size(), node["choices"].size(), "a button per choice")
	assert_false(p.handle_key(KEY_9), "no 9th choice")
	p.handle_key(KEY_2)
	assert_eq(got[0], 1, "key 2 picks the second choice")
	p.queue_free()
	# click / tap path: the button's pressed signal
	var q := DialoguePanel.new()
	tree.root.add_child(q)
	q.setup(_pages(), node["choices"])
	var got2 := [-2]
	q.finished.connect(func(c): got2[0] = c)
	await tree.process_frame
	for i in 20:
		if q.waiting_choice():
			break
		q.advance()
	q.choice_buttons[0].pressed.emit()
	assert_eq(got2[0], 0, "clicking a choice picks it")
	q.queue_free()

func test_dialogue_panel_clear_of_hud_panels() -> void:
	for sz in SIZES:
		var hud = HUD.new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		hud.hazard_icons.text = "⚠ 화산탄 낙하\n⚠ 유독가스 분기공\n⚠ 산성비"
		hud.quest_label.text = "[제2장] 첫 번째 코어 (코어 0/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
		for i in 3:
			Events.toast.emit("알림 %d · 두 줄로 넘어가도록 조금 길게 쓴 알림 문장입니다" % i)
		await tree.create_timer(0.6).timeout
		var p := DialoguePanel.new()
		vp.add_child(p)
		var node := StoryBook.node("researcher", "r_p1")
		p.setup(_pages(), node["choices"], hud)
		await tree.process_frame
		for i in 20:
			if p.waiting_choice():
				break
			p.advance()
		await tree.create_timer(0.4).timeout
		var tag := "%dx%d" % [sz.x, sz.y]
		var box: Rect2 = p.box.get_global_rect()
		var screen := Rect2(Vector2.ZERO, Vector2(sz))
		assert_true(screen.encloses(box), "%s dialogue on screen (%s)" % [tag, box])
		assert_true(box.size.x >= 300.0, "%s dialogue wide enough (%s)" % [tag, box.size])
		for n in ["StatusPanel", "QuestPanel", "RadarPanel"]:
			var r: Rect2 = hud.root.find_child(n, true, false).get_global_rect()
			assert_false(box.intersects(r), "%s dialogue clear of %s (%s vs %s)" % [tag, n, box, r])
		for other in [[hud.hotbar, "hotbar"], [hud.toast_box, "toasts"], [hud.interact_label, "prompt"]]:
			var c: Control = other[0]
			assert_false(c.is_visible_in_tree() and box.intersects(c.get_global_rect()), "%s dialogue clear of the %s" % [tag, other[1]])
		for b in p.choice_buttons:
			assert_true(box.encloses(b.get_global_rect().grow(-1.0)), "%s choice inside the dialogue" % tag)
			assert_true(b.size.y >= 48.0, "%s choice is a touch target" % tag)
		p.close()
		await tree.process_frame
		assert_true(hud.hotbar.visible, "%s hotbar back after the dialogue" % tag)
		vp.queue_free()
		await tree.process_frame

func test_portrait_falls_back_to_initials() -> void:
	var info := StoryBook.speaker("researcher", "me")
	assert_eq(info["portrait"], "res://assets/portraits/researcher.png", "protagonist portrait path")
	assert_eq(StoryBook.speaker("researcher", "victor")["portrait"], "res://assets/portraits/npc_victor.png", "NPC portrait path")
	var pv := StoryPortrait.new()
	pv.setup({"name": "테스트", "mono": "테", "color": "#38bdf8", "portrait": "res://assets/portraits/does_not_exist.png"})
	assert_false(pv.has_texture, "missing file -> drawn circle")
	assert_eq(pv.mono, "테", "initials shown")
	pv.free()

# ------------------------------------------------------------------ title, terminal, ending
func test_title_mode_choice_and_slots() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	assert_true(t.mode_buttons.has("story") and t.mode_buttons.has("free"), "two mode cards")
	assert_eq(t.selected_mode, "free", "free exploration selected by default for a free state")
	t.select_mode("story")
	t.select_role("mercenary")
	assert_true(t.role_buttons["mercenary"].find_children("*", "Label", true, false).any(func(c): return c is Label and c.text.contains("카야 렌")), "role card names the protagonist in story mode")
	t.new_game()
	assert_eq(GameState.mode, "story", "story game started")
	assert_eq(GameState.role_id, "mercenary", "role kept")
	assert_eq(GameState.current_planet, "novaterra", "story starts at Nova Terra")
	assert_eq(GameState.story["role"], "mercenary", "story state for the role")
	assert_true(FileAccess.file_exists(GameState.slot_path("story")), "saved to the story slot")
	assert_false(FileAccess.file_exists(GameState.slot_path("free")), "free slot untouched")
	t.queue_free()
	await tree.process_frame
	GameState.visited["novaterra"] = true
	GameState.save_game()
	var t2 = load("res://scenes/title.tscn").instantiate()
	t2.standalone = true
	tree.root.add_child(t2)
	await tree.process_frame
	assert_eq(t2.selected_mode, "story", "title opens on the mode played last")
	assert_true(t2.continue_button.visible, "continue offered for the story slot")
	var words: Array = t2.continue_button.find_children("*", "Label", true, false).map(func(l): return l.text)
	assert_true(" ".join(words).contains("카야 렌"), "continue names the protagonist")
	assert_eq(t2.continue_buttons.keys(), ["story"], "no free save -> no continue for it")
	t2.select_mode("free")
	t2.new_game()
	assert_eq(GameState.mode, "free", "free game started")
	assert_true(GameState.story.is_empty() or GameState.story.get("done", {}).is_empty(), "free game has no story")
	assert_true(GameState.slot_progress("story"), "story slot kept")
	t2.queue_free()

func test_terminal_lists_story_missions() -> void:
	_story("archaeologist")
	for id in ["main_p_arrival", "a_p1", "a_p2"]:
		GameState.story["done"][id] = true
	Story.director.evaluate()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	await tree.process_frame
	term.open("mission")
	await tree.process_frame
	var texts: Array = term._content.find_children("*", "Label", true, false).map(func(l): return l.text)
	var joined := "\n".join(texts)
	assert_true(joined.contains("이오 바스"), "story card names the protagonist")
	assert_true(joined.contains(StoryBook.node("archaeologist", "a_pm")["title"]), "active role mission listed")
	assert_true(joined.contains(StoryBook.node("archaeologist", "a_pm")["goal_text"]), "with its goal")
	term.close_terminal()
	term.queue_free()
	GameState.reset()
	var term2 = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term2)
	await tree.process_frame
	term2.open("mission")
	await tree.process_frame
	var t2: Array = term2._content.find_children("*", "Label", true, false).map(func(l): return l.text)
	assert_false("\n".join(t2).contains("STORY"), "free mode: no story card")
	term2.queue_free()

func test_ending_screen_and_credits() -> void:
	_story("engineer")
	GameState.story["vars"]["path"] = -2
	var e := StoryEnding.new()
	tree.root.add_child(e)
	var closed := [null]
	e.closed.connect(func(to_title): closed[0] = to_title)
	e.setup("engineer", StoryBook.branch("engineer", GameState.story["vars"]))
	await tree.process_frame
	assert_eq(e.branch["id"], StoryBook.ending("engineer")["branches"][1]["id"], "the chosen branch")
	assert_eq(e.stills.size(), 2, "two stills")
	assert_true(e.stills.all(func(s): return s.texture != null), "stills loaded")
	assert_true(e.portrait != null, "protagonist portrait")
	var guard := 0
	while not e.credits_shown and guard < 50:
		guard += 1
		e.handle_key(KEY_ENTER)
	assert_true(e.credits_shown, "Enter goes through the ending to the credits")
	var credit_text := "\n".join(e.find_children("*", "Label", true, false).map(func(l): return l.text))
	assert_true(credit_text.contains("도하 킴"), "credits name the protagonist")
	e.handle_key(KEY_ENTER)
	assert_eq(closed[0], false, "Enter after the credits goes back to exploring")
	e.queue_free()

func test_ending_follows_the_last_gate() -> void:
	_story("archaeologist")
	var d: StoryDirector = Story.director
	for n in StoryBook.nodes("archaeologist"):
		if n["id"] != "main_3_sanctum":
			GameState.story["done"][n["id"]] = true
	d.evaluate()
	assert_false(d.queue.has("main_3_sanctum"), "the sanctum waits for the final gate")
	for p in load("res://data/planets.gd").ALL:
		if not load("res://data/planets.gd").ALL[p].get("is_hub", false):
			GameState.cores[p] = true
	d.evaluate()
	assert_true(d.queue.has("main_3_sanctum"), "the final gate queues the sanctum scene")
	GameState.story["done"]["main_3_sanctum"] = true
	d.evaluate()
	assert_true(d.queue.has(StoryBook.ending("archaeologist")["id"]), "then the ending")
	var text := StoryBook.fill("{final_sanctum}", "archaeologist")
	assert_eq(text, load("res://data/planets.gd").ALL[Sectors.gate_of(StoryBook.final_sector())]["cave_name"], "the last sanctum is read from the data")
