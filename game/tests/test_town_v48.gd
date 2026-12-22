extends "res://tests/test_case.gd"
## v4.8 M: in the town (Nova Terra's city) a warp starts from anywhere, not only beside the ship; and the
## people of the market carry their job above their heads: one draw for all of them, the near ones only.

const P = preload("res://tests/ui_probe.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const TerminalScript = preload("res://scripts/ui/terminal.gd")
const Planets = preload("res://data/planets.gd")
const LAPTOP := 9

var _vp: SubViewport

class TownWorld extends "res://tests/stub_ui_world.gd":
	var town := true
	var asked := []
	func can_warp() -> bool:
		return pod_near or town
	func request_warp(p: String, r: String = "main") -> void:
		asked.append([p, r])

func before_each(_t) -> void:
	GameState.reset()
	TerminalScript.last_tab = ""

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	GameState.reset()
	TerminalScript.last_tab = ""

func _world(planet: String, region: String = "main", seed_value: int = 1234, q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.run_seed = seed_value
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(planet, region)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

func _terminal(town: bool) -> Variant:
	GameState.current_planet = "novaterra"
	GameState.visited["novaterra"] = true
	_vp = P.screen(tree, P.DEVICES[LAPTOP])
	var w := TownWorld.new()
	w.town = town
	_vp.add_child(w)
	var t = TerminalScript.new()
	t.world = w
	w.add_child(t)
	await P.frames(tree)
	return t

func _texts(n: Node) -> String:
	var out := ""
	for x in n.find_children("*", "", true, false):
		if (x is Label or x is Button) and x.is_visible_in_tree():
			out += x.text + "\n"
	return out

# ------------------------------------------------------------------ warping from anywhere in the town
func test_the_town_lets_you_warp_from_anywhere() -> void:
	var w = await _world("novaterra")
	w.player.global_position = w.pod_position() + Vector3(-60, 0, -50)
	assert_false(w.near_pod(), "far from the ship")
	assert_true(w.can_warp(), "the town: from anywhere")
	assert_true(w.can_rescue(), "the ship can still be called there")
	await _free(w)

func test_elsewhere_a_warp_starts_beside_the_ship() -> void:
	for at in [["novaterra", "outskirts"], ["verdant", "main"]]:
		var w = await _world(at[0], at[1])
		w.player.global_position = w.pod_position() + Vector3(1, 0, 1)
		assert_true(w.can_warp(), "%s: beside the ship" % [at])
		w.player.global_position = w.pod_position() + Vector3(60, 0, 50)
		assert_false(w.can_warp(), "%s: not from afar" % [at])
		await _free(w)

## The mission on another planet: in the town nobody has to walk to the ship for it. The mission says how.
func test_the_mission_does_not_send_to_the_ship_in_the_town() -> void:
	for at in [["novaterra", "main"], ["novaterra", "outskirts"]]:
		var w = await _world(at[0], at[1])
		GameState.items["o2_tank_2"] = {"lv": 1, "dur": 100.0}   # chapter 1 done: off to the first sector
		var to: String = Planets.ALL[Objective.planet()]["name"]
		if at[1] == "main":
			assert_eq(Objective.of(w), {}, "no place here to go to")
			assert_true(w.quest_text().ends_with("터미널의 워프에서 %s 떠나요." % UIKit.to_word(to)), "how to leave: %s" % w.quest_text())
		else:
			assert_eq(Objective.of(w).get("name"), "탐사정", "outside the town: to the ship")
			assert_false(w.quest_text().contains("워프에서"), "and not from here")
		GameState.items.erase("o2_tank_2")
		assert_false(w.quest_text().contains("워프에서"), "the workshop comes first")
		await _free(w)

func test_the_warp_tab_in_the_town() -> void:
	var t = await _terminal(true)
	t.open("warp")
	t._warp_cards["verdant"].set_open(true)
	await P.frames(tree)
	var b: Button = t._warp_cards["verdant"].find_child("warp", true, false)
	assert_true(b != null and not b.disabled, "the warp button works away from the ship")
	assert_false(_texts(t).contains("탐사정 옆에서"), "no word of going to the ship")
	b.pressed.emit()
	assert_eq(t.world.asked, [["verdant", "main"]], "and it leaves")

func test_the_call_for_the_ship_stays_in_the_town_below_the_planets() -> void:
	var t = await _terminal(true)
	t.open("warp")
	await P.frames(tree)
	var call: Button = null
	for b in t._content.find_children("*", "Button", true, false):
		if b.text.contains("탐사정 부르기") or b.text.contains("SP 부족"):
			call = b
	assert_true(call != null, "for whoever is stuck")
	if call:
		assert_true(call.global_position.y > t._warp_cards["verdant"].global_position.y, "after the planets, which are what one comes for")

func test_away_from_the_town_the_tab_still_sends_to_the_ship() -> void:
	var t = await _terminal(false)
	t.open("warp")
	await P.frames(tree)
	assert_true(_texts(t).contains("워프는 탐사정 옆에서"), "the hint")
	t.warp_to("verdant")
	assert_eq(t.world.asked, [], "and no warp")

# ------------------------------------------------------------------ jobs above the heads
func _stand_by(w: Node, c: Crowd, p: Dictionary, away: float = 3.5) -> void:
	w.player.global_position = (p["pos"] as Vector3) + Vector3(0, 1.0, away)
	w.player.camera.global_position = (p["pos"] as Vector3) + Vector3(0, 1.6, away)
	w.player.camera.look_at((p["pos"] as Vector3) + Vector3(0, 1.4, 0))
	c._frame = 0
	c._process(0.0)

func _crowd(w: Node) -> Crowd:
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	w.player.set_process(false)
	w.player.set_physics_process(false)
	w.player.global_position = Vector3(0, 2, 60)
	c._process(0.0)
	return c

func _mark_of(c: Crowd, i: int) -> int:
	return c.jobs.shown.find_custom(func(s): return s["who"] == i)

func test_everybody_in_the_market_has_a_job() -> void:
	var w = await _world("novaterra")
	var c := _crowd(w)
	var kinds := {}
	for p in c.people:
		assert_true(p["job"] in CrowdJobs.OF[p["type"]], "a %s is a %s" % [p["type"], p["job"]])
		kinds[p["job"]] = true
	assert_true(kinds.size() >= 14, "many jobs in one market (%d)" % kinds.size())
	var first: Array = c.people.map(func(p): return p["job"])
	await _free(w)
	w = await _world("novaterra")
	assert_eq((w.find_child("Crowd", true, false) as Crowd).people.map(func(p): return p["job"]), first, "the same run: the same people")
	await _free(w)

func test_the_vendors_have_theirs() -> void:
	var w = await _world("novaterra", "main", 1234, "low")
	var c := _crowd(w)
	var m: Market = w.find_child("Market", true, false)
	assert_eq(c.jobs.fixed.size(), m.vendors.size(), "a mark for each vendor")
	for i in m.vendors.size():
		var at: Vector3 = c.jobs.fixed[i]["pos"]
		var body: Node3D = m.vendors[i]["node"]
		assert_true(Vector2(at.x - body.global_position.x, at.z - body.global_position.z).length() < 0.1, "above vendor %d" % i)
		assert_true(at.y - body.global_position.y > 1.7, "over the head")
		var tag: Vector3 = (m.vendors[i]["tag"] as Label3D).global_position
		assert_true(at.y < tag.y, "under the name")
		assert_true(absf(tag.x) < absf(m.stalls[i].global_position.x) - 1.94, "which stands before the awning, not behind it (%.2f)" % tag.x)
	assert_eq(c.jobs.fixed[0]["job"], "과일 상인", "Mira sells fruit")
	await _free(w)

func test_the_near_ones_are_marked_above_the_head() -> void:
	for q in ["high", "low"]:
		var w = await _world("novaterra", "main", 1234, q)
		var c := _crowd(w)
		for k in 40:
			c._process(0.1)
		var i := 5
		var p: Dictionary = c.people[i]
		_stand_by(w, c, p)
		var k := _mark_of(c, i)
		assert_true(k >= 0, "%s: the person in front is marked" % q)
		if k >= 0:
			var at: Vector3 = c.jobs.shown[k]["at"]
			assert_true(Vector2(at.x - p["pos"].x, at.z - p["pos"].z).length() < 0.35, "above them")
			assert_true(at.y - p["pos"].y > 0.9 and at.y - p["pos"].y < 2.6, "over the head (%.2f m)" % (at.y - p["pos"].y))
		assert_eq(c.jobs.multimesh.visible_instance_count, c.jobs.shown.size(), "only what is shown is drawn")
		assert_true(c.jobs.shown.size() <= CrowdJobs.MOST, "never a wall of words")
		var last := INF
		for s in c.jobs.shown:
			assert_true(s["d"] < CrowdJobs.GONE, "nobody far away")
			assert_true(s["d"] <= last, "the nearer over the farther")
			last = s["d"]
		w.player.global_position = Vector3(90, 30, 90)
		w.player.camera.global_position = Vector3(90, 30, 90)
		c._process(0.0)
		assert_eq(c.jobs.multimesh.visible_instance_count, 0, "from afar: none")
		await _free(w)

func test_a_mark_comes_down_with_who_sits() -> void:
	var w = await _world("novaterra")
	var c := _crowd(w)
	var who := -1
	for k in 1200:
		c._process(0.1)
		for i in c.people.size():
			var p: Dictionary = c.people[i]
			if p["lowv"] >= 1.0 and p["slot"] >= 0 and c.slots[p["slot"]].has("seat"):
				who = i
		if who >= 0:
			break
	assert_true(who >= 0, "somebody sits down")
	if who >= 0:
		var p: Dictionary = c.people[who]
		_stand_by(w, c, p, 2.5)
		var k := _mark_of(c, who)
		assert_true(k >= 0, "marked")
		if k >= 0:
			var up := float(c.jobs.shown[k]["at"].y) - float(p["pos"].y)
			assert_true(up < float(c._rig[p["type"]]["top"]) - 0.1, "lower than standing (%.2f of %.2f)" % [up, c._rig[p["type"]]["top"]])
	await _free(w)

func test_one_draw_for_all_of_them() -> void:
	var w = await _world("novaterra", "main", 1234, "low")
	var c := _crowd(w)
	assert_eq(c.find_children("*", "Label3D", true, false).size(), 0, "no label node per person")
	assert_eq(c.jobs.multimesh.mesh.get_surface_count(), 1, "one surface")
	assert_eq(c.jobs.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "no shadow")
	await _free(w)

## The words are a baked picture (tools/make_job_tags.py): it must hold the list as it is now.
func test_the_picture_holds_every_job() -> void:
	var img: Image = (load(CrowdJobs.PICTURE) as Texture2D).get_image()
	assert_true(img.has_mipmaps(), "smooth from afar")
	assert_true(img.get_data_size() < 700000, "one channel, uncompressed (sharp letters): %d kB" % (img.get_data_size() / 1024))
	assert_true(CrowdJobs.PICTURE in load("res://tools/pack_rules.gd").city_files(), "it comes with the city")
	if img.is_compressed():
		img.decompress()
	var n := CrowdJobs.ALL.size()
	assert_eq(img.get_width(), CrowdJobs.COLS * CrowdJobs.TILE.x, "as wide as its columns")
	assert_true(img.get_height() >= ceili(float(n) / CrowdJobs.COLS) * CrowdJobs.TILE.y, "a tile each")
	for j in n:
		var o := Vector2i(j % CrowdJobs.COLS, j / CrowdJobs.COLS) * CrowdJobs.TILE
		var x0 := 9999
		var x1 := -1
		var inside := true
		for y in CrowdJobs.TILE.y:
			for x in CrowdJobs.TILE.x:
				if img.get_pixel(o.x + x, o.y + y).r > 0.5:
					x0 = mini(x0, x)
					x1 = maxi(x1, x)
					inside = inside and y > 1 and y < CrowdJobs.TILE.y - 2
		assert_true(inside, "%s: inside its tile" % CrowdJobs.ALL[j])
		var wide := CrowdJobs.word_px(CrowdJobs.ALL[j])
		assert_true(absf(x1 - x0 - wide) < 8.0, "%s: drawn %d px wide, measured %d" % [CrowdJobs.ALL[j], x1 - x0, wide])
		assert_true(absf((x0 + x1) * 0.5 - CrowdJobs.TILE.x * 0.5) < 4.0, "%s: in the middle" % CrowdJobs.ALL[j])
	for t in CrowdJobs.OF:
		for job in CrowdJobs.OF[t]:
			assert_true(job in CrowdJobs.ALL, "%s is in the picture" % job)
