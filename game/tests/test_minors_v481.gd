extends "res://tests/test_case.gd"
## v4.8.1: the small problems v4.8.0 left open (plan 2026-12-22-exolens-v4.8.1 §F), one test each.
## Each says what the player saw before the fix.

const Hazards = preload("res://data/hazards.gd")
const Notes = preload("res://data/science_notes.gd")
const Illustrations = preload("res://data/illustrations.gd")
const Planets = preload("res://data/planets.gd")
const Items = preload("res://data/items.gd")
const P = preload("res://tests/ui_probe.gd")

var _notes: Array = []

func before_each(_t) -> void:
	GameState.reset()
	_notes = []
	if not Events.toast.is_connected(_hear):
		Events.toast.connect(_hear)

func after_each(_t) -> void:
	if Events.toast.is_connected(_hear):
		Events.toast.disconnect(_hear)
	GameState.reset()

func _hear(text: String) -> void:
	_notes.append(text)

func _fake(id: String) -> Node:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup(id)
	await tree.physics_frame
	return w

func _director(w: Node) -> HazardDirector:
	var hd := HazardDirector.new()
	w.add_child(hd)
	hd.setup(w)
	hd.set_process(false)
	return hd

func _world(planet: String, region: String = "main", seed_value: int = 1234, been: bool = false) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.run_seed = seed_value
	if been:
		GameState.visited[planet] = true
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(planet, region)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ F1/F2: the thin ice of Glacies
## Solid methane is heavier than the liquid and would sink: ice that floats on it needs its bubbles named.
func test_the_note_says_why_methane_ice_floats() -> void:
	var n: Dictionary = Notes.ALL["thin_ice"]
	for t in [n["body"], n["levels"]["elementary"], n["levels"]["high"]]:
		assert_true(String(t).contains("거품") or String(t).contains("기포"), "the bubbles: " + t)
		assert_true(String(t).contains("가라앉"), "what ice without them does: " + t)

## The notice "얼음에 금이 갑니다" and the panel's "구역 얇은 얼음" also came on the shore, up to 10 m above the
## ice, where nothing can break.
func test_the_thin_ice_notice_comes_on_the_ice_only() -> void:
	var w = await _fake("glacies")
	var hd := _director(w)
	var z: Dictionary = w.layout["hazard_zones"].filter(func(q): return q["type"] == "thin_ice")[0]
	var warn: String = Hazards.by_id("thin_ice")["warn_text"]
	var dry := Vector2.INF
	for i in 72 * 9:
		var p := Vector2(z["c"][0], z["c"][1]) + Vector2.from_angle(i * TAU / 72.0) * float(z["r"]) * (0.95 - 0.1 * (i / 72))
		if w.hf.height_at(p.x, p.y) > w.hf.water_level + 2.0:
			dry = p
			break
	assert_true(dry != Vector2.INF, "there is land inside the circle")
	w.place_player(dry.x, dry.y)
	hd._process(0.1)
	assert_false(_notes.any(func(t): return t.contains(warn)), "no notice on dry land")
	assert_false(hd.status_text().contains("얇은 얼음"), "no zone line on dry land")
	w.player.global_position = Vector3(z["c"][0], w.hf.water_level + 0.35 + Player.CAPSULE_HALF_HEIGHT, z["c"][1])
	hd._process(0.1)
	assert_true(_notes.any(func(t): return t.contains(warn)), "the notice on the ice")
	assert_true(hd.status_text().contains("얇은 얼음"), "the zone line on the ice")
	# (review) the notice says to keep moving: a hop is not leaving the ice, and each one warned again
	var at: Vector3 = w.player.global_position
	for k in 3:
		w.player.global_position = at + Vector3(0, 2.5, 0)
		hd._process(0.1)
		assert_true(hd.status_text().contains("얇은 얼음"), "the line stays through a hop")
		w.player.global_position = at
		hd._process(0.1)
	assert_eq(_notes.filter(func(t): return t.contains(warn)).size(), 1, "one notice, however often they hop")
	w.player.global_position = at + Vector3(float(z["r"]) + 5.0, 2.5, 0)
	hd._process(0.1)
	w.player.global_position = at
	hd._process(0.1)
	assert_eq(_notes.filter(func(t): return t.contains(warn)).size(), 2, "back from outside: said again")
	await _free(w)

# ------------------------------------------------------------------ F3/F4: two pictures that contradicted their labels
## The label "보이지 않는 수증기" pointed at white steam one can see.
func test_steam_and_vapour_are_two_labels() -> void:
	var a: Dictionary = Illustrations.anchors("states_of_matter")
	assert_true(a.has("vapor") and a.has("steam"), "both have their place in the picture")
	if not a.has("steam"):
		return
	assert_true(a["steam"].y < a["vapor"].y - 0.05, "the steam above the vapour it comes from")
	for lv in ["elementary", "middle", "high"]:
		assert_true(Illustrations.label("states_of_matter", "steam", lv).contains("물방울"), "steam is droplets again (%s)" % lv)

## The jellyfish labelled "스스로 파란빛을 내요" was violet.
func test_the_glowing_jellyfish_is_blue() -> void:
	var im: Image = (load(Illustrations.DIR + "ocean_life.jpg") as Texture2D).get_image()
	if im.is_compressed():
		im.decompress()
	var a: Vector2 = Illustrations.anchors("ocean_life")["deep_glow"]
	var best := Color.BLACK   # the most colourful pixel around the label's point
	for y in range(-60, 10, 3):
		for x in range(-45, 46, 3):
			var c := im.get_pixel(clampi(int(a.x * im.get_width()) + x, 0, im.get_width() - 1), clampi(int(a.y * im.get_height()) + y, 0, im.get_height() - 1))
			if c.s * c.v > best.s * best.v:
				best = c
	assert_true(best.h > 0.54 and best.h < 0.64, "blue, not violet (hue %.2f)" % best.h)

# ------------------------------------------------------------------ F5: a quake at the landing
## Boulders shaken loose above Thalassia's landing rolled into the pod's shield and to the spot where the
## explorer wakes up again, and carried them metres away (9.6 m once).
func test_boulders_stop_at_the_landing() -> void:
	var w = await _world("thalassia")
	var hd: HazardDirector = w.find_children("*", "HazardDirector", true, false)[0]
	hd.set_process(false)
	var q: Quake = hd.disasters.values().filter(func(d): return d is Quake)[0]
	w.respawn_player()
	for i in 40:
		await tree.physics_frame
	var p0: Vector3 = w.player.global_position
	var suit := GameState.suit
	var rocks := 0
	for k in 8:   # aimed at the explorer from every side, as the slopes above would send them
		var dir := Vector2.from_angle(TAU * k / 8.0)
		var at := Vector2(p0.x, p0.z) + dir * 11.0
		var b := Boulder.spawn(hd, w, Vector3(at.x, w.hf.height_at(at.x, at.y) + 1.4, at.y), Vector3(-dir.x, 0.0, -dir.y) * 9.0, 1.0)
		rocks += int(b != null)
	assert_true(rocks >= 6, "boulders on their way (%d)" % rocks)
	var far := 0.0
	for i in 60 * 6:
		await tree.physics_frame
		far = maxf(far, w.player.global_position.distance_to(p0))
	assert_true(far < 0.5, "the explorer stays where they woke up (moved %.1f m)" % far)
	assert_near(GameState.suit, suit, 0.5, "and is not hurt there")
	# (review) far enough out that it does not reach somebody at the edge of the shield either
	var s: Array = w.landing_shields()[0]
	var b := Boulder.spawn(hd, w, Vector3(s[0].x, w.hf.height_at(s[0].x, s[0].y) + 40.0, s[0].y), Vector3.ZERO, 1.0)
	b.global_position.x = s[0].x + float(s[1]) + b.radius + Player.CAPSULE_RADIUS + 0.3
	b.global_position.z = s[0].y
	b.linear_velocity = Vector3(-6.0, 0.0, 0.0)
	b._stop_at_landing()
	assert_true(b.linear_velocity.x >= 0.0, "turned back before it touches them (%.1f m/s)" % b.linear_velocity.x)
	await _free(w)

# ------------------------------------------------------------------ F6: the shop's cards
## "어디서나 쓸 수 있어요" took two lines beside its button on half of the screens.
func test_the_bag_cards_text_is_one_line() -> void:
	for d in P.DEVICES:
		GameState.reset()
		GameState.current_planet = "novaterra"
		for c in Items.CONSUMABLES:
			GameState.consumables[c["id"]] = 2
		var vp := P.screen(tree, d)
		var t = load("res://scripts/ui/terminal.gd").new()
		vp.add_child(t)
		await P.frames(tree)
		t.open("shop")
		await P.frames(tree, 6)
		var seen := 0
		for l in t.find_children("*", "Label", true, false):
			if l.is_visible_in_tree() and l.text.begins_with("어디서나"):
				seen += 1
				assert_eq(l.get_line_count(), 1, "%s: %s" % [d[0], l.text])
		assert_true(seen > 0, d[0] + ": the cards are there")
		vp.queue_free()
		P.off()
		await tree.process_frame

# ------------------------------------------------------------------ F7: the ground on the two darkest planets
## Nyx and Abyssia have near-black ground: in their dusk what lay at one's feet was 4 to 8 of 255.
func test_the_dark_planets_get_more_light_in_the_shade() -> void:
	for id in Planets.ORDER:
		var g: Dictionary = Planets.get_planet(id)["ground"]
		var lit: float = Color(g["mid"]).srgb_to_linear().get_luminance() * SkyWeather.fill_least(id, false)
		assert_true(lit >= 0.0025, "%s: the shaded ground %.4f" % [id, lit])
	for id in ["nyx", "abyssia"]:
		assert_true(SkyWeather.fill_least(id, false) >= SkyWeather.FILL_DAY * 2.0, id + ": more than the others")
		assert_true(SkyWeather.fill_least(id, false) < 0.35, id + ": still a dusk")
	assert_near(SkyWeather.fill_least("aether", true), SkyWeather.FILL_NIGHT, 0.0001, "a night elsewhere is as before")

# ------------------------------------------------------------------ F9: the first look at the town
## A new explorer looked north over an empty meadow, with the ship and the whole town behind them. Only the
## first time: the intro has the town's shaders ready then, while on a phone that comes back they made the
## loading screen 5.8 -> 9.5 s (docs/perf/v4.8.1.md), and whoever comes back knows where the town is.
func test_the_town_is_in_sight_on_the_first_arrival() -> void:
	var w = await _world("novaterra")
	assert_true(_ahead(w) > 0.9, "the ship and the town behind it are ahead")
	await _free(w)
	w = await _world("novaterra", "main", 1234, true)
	assert_true(_ahead(w) < 0.0, "coming back: out over the land, as before")
	await _free(w)
	w = await _world("aether")
	assert_true(_ahead(w) < 0.0, "elsewhere too")
	await _free(w)

## How much of the explorer's look goes toward the ship (1: right at it, -1: away from it).
func _ahead(w) -> float:
	var look: Vector3 = -w.player.camera.global_transform.basis.z
	var to_pod: Vector3 = w.pod_position() - w.player.global_position
	return Vector2(look.x, look.z).normalized().dot(Vector2(to_pod.x, to_pod.z).normalized())

# ------------------------------------------------------------------ P2: a stall on first seeing the town
## The loading screen lists what to compile before anything runs: the townspeople stood nowhere yet, so the
## far bodies and the discs under their feet counted as absent and compiled on the frame that first showed
## the town (1.7 s of one frame, measured on a computer's first visit).
func test_the_townspeople_stand_in_place_for_the_warm_up() -> void:
	var w = await _world("novaterra")
	var crowd = w.find_children("Crowd", "", true, false)[0]
	w.settle_view()
	var far := 0
	var placed := 0
	for i in crowd.people.size():
		var p: Dictionary = crowd.people[i]
		var d: float = p["pos"].distance_to(w.player.camera.global_position)
		placed += int(absf(float(p.get("cam", -1.0)) - d) < 0.5)
		if int(p["skin"]) < 0 and d > crowd.LOD_NEAR + crowd.LOD_HYST:
			far += 1
			assert_eq(p["lod"], 1, "%.0f m away: the light body" % d)
	assert_eq(placed, crowd.people.size(), "everybody is measured from the explorer's eye")
	assert_true(far > 10, "most of the town is far (%d)" % far)
	var shown := 0
	for t in crowd._sets:
		for part in crowd._sets[t][1]:
			shown = maxi(shown, crowd._sets[t][1][part].visible_instance_count)
	assert_true(shown > 0, "the far bodies are there to be listed")
	await _free(w)

## At high the near bodies are other draws: walking up to the town they compiled in place too.
func test_the_near_bodies_are_prepared_at_high() -> void:
	var w = await _world("novaterra")
	var crowd: Node = w.find_children("Crowd", "", true, false)[0]
	assert_true(w.warm_roots().has(crowd), "high: with what is at hand")
	await _free(w)
	GameState.quality = "low"
	w = await _world("novaterra")
	assert_eq(w.warm_roots(), [w.tools.fx, w.player], "a phone draws one body only, in view already")
	await _free(w)
	GameState.quality = "high"

# ------------------------------------------------------------------ what the bug test left open
func _key(code: Key) -> InputEventKey:
	Controls.ensure_actions()
	var k := InputEventKey.new()
	k.physical_keycode = code
	k.keycode = code
	k.pressed = true
	return k

func _hud() -> Array:
	var w = load("res://tests/stub_ui_world.gd").new()
	tree.root.add_child(w)
	var hud = load("res://scripts/ui/hud.gd").new()
	w.add_child(hud)
	hud.bind(w)
	await tree.process_frame
	return [w, hud]

## Fallen, the keys of the HUD still worked: O opened the settings over the death screen, Y the quiz.
func test_the_death_screen_takes_only_its_own_key() -> void:
	var got: Array = await _hud()
	var hud = got[1]
	var mode: Variant = hud.hud_mode
	hud._on_died("시험")
	assert_true(hud.death_panel.visible)
	for code in [KEY_U, KEY_I, KEY_O, KEY_Y]:
		hud._unhandled_input(_key(code))
	assert_eq(hud.hud_mode, mode, "U leaves the HUD as it is")
	assert_false(hud.details_open(), "I unfolds nothing")
	assert_true(hud.death_panel.visible)
	hud._respawn()
	hud._unhandled_input(_key(KEY_I))
	assert_true(hud.details_open(), "after starting again they work")
	await _free(got[0])

## "E · 지표로 나가기" stayed on the screen over an open menu in a cave (on the surface it goes).
func test_a_cave_hides_its_prompt_under_a_menu() -> void:
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.auto_build = false
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build("aether")
	cw.headless_fast = false
	var said := []
	var hear := func(t: String) -> void: said.append(t)
	Events.interact_prompt.connect(hear)
	cw.player.global_position = cw._exit_pos
	cw._process(0.016)
	assert_true(said.back() != "", "at the way out: '%s'" % said.back())
	cw.ui_open = true
	cw._process(0.016)
	assert_eq(said.back(), "", "a menu is open")
	Events.interact_prompt.disconnect(hear)
	await _free(cw)

## A scanned creature and a deciphered record pay credits too; the notice told only the points.
func test_the_notices_tell_the_credits() -> void:
	assert_eq(GameState.reward_text(Vector2i(40, 60)), "+40 CR · +60 SP")
	assert_eq(GameState.reward_text(Vector2i(0, 60)), "+60 SP")
	assert_eq(GameState.reward_text(Vector2i(40, 0)), "+40 CR")
	var w = await _world("aether")
	var before: int = GameState.credits
	w._scan_poi("test", "글")
	var got: int = GameState.credits - before
	assert_true(got > 0 and _notes.back().contains("+%d CR" % got), "the record: %s" % _notes.back())
	var c := Creature.new()
	w.add_child(c)
	c.setup(load("res://data/species.gd").by_id("volt_mantis"), Vector3(0, w.hf.height_at(0, 0), 0), w.hf, w.hf.water_level, 0.0)
	_notes = []
	before = GameState.credits
	w.tools.apply_tool_to("scanner", c, 1000.0)
	got = GameState.credits - before
	assert_true(got > 0 and _notes.any(func(t): return t.contains(c.species["name"]) and t.contains("+%d CR" % got)), "the creature: %s" % [_notes])
	await _free(w)

## Free exploration lands on a gate world before its seal opens: in its cave the mission said to scan the
## core, which answers only that it is closed.
func test_a_sealed_sanctum_says_what_opens_it() -> void:
	GameState.reset()
	var gate := Sectors.gate_of("boreas")
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	cw.auto_build = false
	tree.root.add_child(cw)
	await tree.process_frame
	cw.build(gate)
	assert_true(cw.quest_text().contains("봉인") and cw.quest_text().contains("0/%d" % Sectors.core_total("boreas")), cw.quest_text())
	assert_false(cw.quest_text().contains("해독하세요"), "nothing to scan yet")
	assert_false(String(cw.scan_targets()[0]["sub"]).contains("해독"), "nor does the core say so: " + cw.scan_targets()[0]["sub"])
	for id in Planets.ORDER:
		if Sectors.of_planet(id) == "boreas" and not Sectors.is_gate(id):
			GameState.cores[id] = true
	assert_true(cw.quest_text().contains("해독하세요"), "open: " + cw.quest_text())
	await _free(cw)

## The rocks of a gravity anomaly turned and bobbed by the drawn frame: twice as fast and as far at 144 Hz.
func test_floating_rocks_move_the_same_at_any_frame_rate() -> void:
	var w = await _fake("architect")
	var hd := _director(w)
	var rocks := hd.get_children().filter(func(n): return n.is_in_group("float_rock"))
	assert_true(rocks.size() > 0, "an anomaly with its rocks")
	var r: Node3D = rocks[0]
	var from := r.position.y
	var got := []
	for fps in [20, 60, 144]:
		r.position.y = from
		r.rotation.y = 0.0
		hd._t = 0.0
		for i in fps * 2:
			hd._t += 1.0 / fps
			hd._update_fx(1.0 / fps)
		got.append([r.rotation.y, r.position.y - from])
	for k in [0, 2]:
		assert_near(got[k][0], got[1][0], 0.02, "turned: %s" % [got])
		assert_near(got[k][1], got[1][1], 0.05, "risen: %s" % [got])
	await _free(w)

## At a cave's mouth, on flat ground, a quake told the explorer to leave the foot of the cliff.
func test_the_quake_at_a_cave_mouth_says_what_to_leave() -> void:
	var q := Quake.new()
	q.phase = HazardEvent.ACTIVE
	q.safe_now = false
	q._ctx = {"near_cave_mouth": true, "steep_above": false}
	assert_true(q.status_lines()[0].contains("동굴 입구"), q.status_lines()[0])
	q._ctx = {"near_cave_mouth": false, "steep_above": true}
	assert_true(q.status_lines()[0].contains("절벽"), q.status_lines()[0])
	q.free()

## (review) Questions of the lens answered in between, or a level finished before, moved the place in the row:
## the second round began behind the first wrong ones.
func test_the_second_round_begins_at_its_first_question() -> void:
	var w = load("res://tests/stub_ui_world.gd").new()
	tree.root.add_child(w)
	var t = load("res://scripts/ui/terminal.gd").new()
	t.world = w
	w.add_child(t)
	var pool: Array = load("res://data/education.gd").quiz(GameState.edu_level)
	for q in pool:
		GameState.quiz_done[q["id"]] = true
		GameState.quiz_tried[q["id"]] = true
	var wrong := [pool[3]["id"], pool[7]["id"]]
	for id in wrong + [pool[-1]["id"]]:
		GameState.quiz_done.erase(id)
	GameState.quiz_tried.erase(pool[-1]["id"])
	GameState.pending_quiz = [pool[-1]["id"]]   # the last one nobody answered waits as a lens quiz
	t.open("academy:quiz")
	var step := func(right: bool) -> String:
		var q: Dictionary = t.current_quiz()
		t.answer(q["id"], int(q["answer"]) if right else (int(q["answer"]) + 1) % q["choices"].size())
		t.next_quiz()
		return q["id"]
	assert_eq(step.call(true), pool[-1]["id"], "the lens quiz first")
	assert_eq(step.call(false), wrong[0], "then the first wrong one")
	GameState.pending_quiz = [pool[0]["id"]]
	assert_eq(step.call(true), pool[0]["id"], "another lens quiz in between")
	assert_eq(step.call(true), wrong[1], "goes on where the round was")
	await _free(w)
