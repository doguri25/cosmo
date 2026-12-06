extends "res://tests/test_case.gd"
## v4.4 B2: bugs found playing the game flow (maps, story, saves, death, warps) and the v4.3 minors
## deferred to v4.4 (#1 a footing both box and mound, #2 a citizen hemmed in with no free slot).
## Each test failed before its fix.

const DT := 1.0 / 30.0

func after_each(_t) -> void:
	GameState.reset()

# ------------------------------------------------------------------ helpers
## A real planet (headless_fast: no HUD, no loading screen).
func _planet(id: String, region: String = "main") -> Node:
	expect_error("material_get_instance_shader_parameters")   # headless dummy renderer noise
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ v4.3 #1 a footing both box and mound
## add_footing() with box and mound both set built a mound (a cone) but cast the mesh to a BoxMesh for
## its collider: a script error, and the footing was never added (the structure floated on the slope).
## The collider now follows the mesh that was built.
func test_a_footing_both_box_and_mound_is_built_with_its_collider() -> void:
	var parent := Node3D.new()
	tree.root.add_child(parent)
	var mi: MeshInstance3D = Placement.add_footing(parent, Vector3(0, 2, 0), 1.0, 1.5, Color(0.5, 0.45, 0.4), 0.3, true, true)
	assert_true(mi != null, "a footing is returned")
	if mi != null:
		assert_eq(mi.get_parent(), parent, "the footing is in the scene")
		assert_true(mi.mesh is CylinderMesh, "a mound wins: an earth cone")
		var shapes := mi.find_children("*", "CollisionShape3D", true, false)
		var cs: CollisionShape3D = shapes[0] if shapes.size() == 1 else null
		assert_true(cs != null and cs.shape is ConvexPolygonShape3D, "its collider is the cone's own shape")
	parent.free()

# ------------------------------------------------------------------ v4.3 #2 a citizen with no free slot
## A spot in the open market where a ring 1.8 m round and the ground 3-9 m away are free.
static func _open_spot(c: Crowd) -> Vector2:
	for x in range(-18, 19, 2):
		for z in range(30, 100, 2):
			var p := Vector2(x, z)
			var ok := c.is_free(p)
			for k in 16:
				var d := Vector2.from_angle(k * TAU / 16.0)
				for r in [1.8, 4.0, 6.0]:
					ok = ok and c.is_free(p + d * r)
			if ok:
				return p
	return Vector2(INF, INF)

## A citizen with no free slot to go to lingers a few metres away. In a full chat circle (everyone round
## them standing, their cells blocked while the route is planned) every linger route failed, and unlike
## the slot path there was no second try past the people: the citizen stood in "plan" (another try every
## second) for as long as the circle stood. Now the linger path also goes past the people after all.
func test_a_citizen_hemmed_in_with_no_free_slot_still_moves_off() -> void:
	var w = await _planet("novaterra")
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	w.player.global_position = Vector3(60, 40, 60)
	c._process(0.0)
	assert_true(c._placed >= 13, "enough citizens (%d)" % c._placed)
	var at := _open_spot(c)
	assert_true(is_finite(at.x), "an open spot in the market")
	var y: float = w.hf.height_at(at.x, at.y)
	var p: Dictionary = c.people[0]
	p["pos"] = Vector3(at.x, y, at.y)
	p["cell"] = Vector2i(-1, -1)
	p["state"] = "plan"
	p["avoid"] = false
	for j in range(1, 13):   # a closed circle of people standing round them
		var q: Vector2 = at + Vector2.from_angle(j * TAU / 12.0) * 1.8
		var o: Dictionary = c.people[j]
		o["pos"] = Vector3(q.x, y, q.y)
		o["state"] = "act"
	c._owner.fill(1)   # no free slot anywhere
	c._plan_errand(0, p)
	assert_eq(p["state"], "depart", "the citizen walks off past the circle")
	assert_eq(int(p["spot"]), -1, "to linger, not to a slot")
	await _free(w)

# ------------------------------------------------------------------ progress kept without a landing
## The nearest walking creature not yet in the encyclopedia.
static func _unscanned(w: Node) -> Creature:
	for c in w.creatures:
		if c is Colossus or not c.is_alive() or c.species["move"] in ["swim", "water"]:
			continue
		if not GameState.discovered.has(c.species["id"]):
			return c
	return null

## Progress made while exploring (scans, captures, decoded sites, quiz answers, notes, missions finished
## without a dialogue) was written to the slot only at the next landing, warp, cave, shop or chapter:
## closing the browser tab — the usual way to stop on the web, and a phone drops a tab in the
## background — lost all of it. The world now writes the slot a few seconds after it changes, and at once
## when the game loses focus or the window closes.
func test_progress_while_exploring_is_saved_without_a_landing() -> void:
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))
	var w = await _planet("aether")
	w.set_process(false)
	w.headless_fast = false   # the frame as the game runs it (driven here by hand)
	var c := _unscanned(w)
	assert_true(c != null, "a creature to scan")
	var sid: String = c.species["id"]
	for k in 80:
		if w.tools.apply_tool_to("scanner", c, 0.1):
			break
	assert_true(GameState.discovered.has(sid), "scanned")
	for k in 8:   # 8 s of play
		w._process(1.0)
	var saved := GameState.peek_slot("free")
	assert_true(saved.get("discovered", []).has(sid), "the scan is in the slot after a few seconds of play")
	GameState.seen_notes["help_hint"] = true
	w.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)   # the tab hidden, the app sent to the background
	assert_true(GameState.peek_slot("free").get("seen_notes", []).has("help_hint"), "written at once when the game loses focus")
	w.headless_fast = true
	await _free(w)
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))

# ------------------------------------------------------------------ nothing hurts behind a menu
## A menu (terminal, map, help) covers the HUD's vitals and hazard banner and stops the explorer's
## controls; hostiles only posture meanwhile (v4.3). But the air, the sea, rivers and hazards kept
## hurting: on a toxic world the explorer died behind the terminal unseen (the death panel lies under
## it) — and a hazard's first warning offers its lens quiz ("지금 풀기 Y", the academy) just before it
## strikes. Now nothing drains or hurts the explorer while a menu is open; the world goes on.
func test_nothing_hurts_the_explorer_behind_a_menu() -> void:
	var w = await _planet("pyro")
	w.set_process(false)
	w.headless_fast = false   # the frame as the game runs it (driven here by hand)
	var pl: Player = w.player
	var away: Vector3 = w.pod_position() + Vector3(70, 0, 70)
	pl.global_position = Vector3(away.x, w.hf.height_at(away.x, away.z) + 1.0, away.z)
	assert_false(w.player_shelter_at(pl.global_position), "away from the pod's shelter")
	var hd: HazardDirector = w.get_node("HazardDirector")
	hd.events["acid_rain"].force_active()
	w.ui_open = true   # the terminal opens (as Terminal.open does)
	for k in 120:   # two minutes reading the encyclopedia
		w._process(1.0)
		hd._process(1.0)
		if hd.events["acid_rain"].state != HazardEvent.ACTIVE:
			hd.events["acid_rain"].force_active()
	assert_false(GameState.dead, "alive after two minutes behind the menu")
	assert_near(GameState.oxygen, 100.0, 0.01, "no air drawn behind the menu")
	assert_near(GameState.suit, 100.0, 0.01, "no acid on the suit behind the menu")
	w.ui_open = false   # the menu closes: the world bites again
	w._process(1.0)
	hd._process(1.0)
	assert_true(GameState.oxygen < 100.0, "air drawn again (%.1f)" % GameState.oxygen)
	assert_true(GameState.suit < 100.0, "the acid rain burns again (%.1f)" % GameState.suit)
	# a world left with its menu open (a warp from the terminal) does not shield the next one
	w.ui_open = true
	w.headless_fast = true
	await _free(w)
	GameState.oxygen = 50.0
	GameState.apply_damage(0.0, 10.0, "test")
	assert_near(GameState.oxygen, 50.0 - 10.0 * GameState.o2_factor(), 0.01, "damage counts again once the world is gone")

# ------------------------------------------------------------------ inputs held when a dialogue opens
## A story dialogue opens at a calm moment — often while the explorer still holds the scan button (the
## scan that completed a scene's condition) or walks with the touch stick — and pauses the world (its
## input handlers stop). The releases made during the dialogue never reached the world: afterwards the
## tool kept firing (Q, a touch "사용" button) and the explorer walked on by itself (the touch stick's
## finger was still "down"). The explorer now lets go of everything held when a dialogue pauses the world.
func test_a_story_dialogue_lets_go_of_held_inputs() -> void:
	Story.director.reset_runtime()
	var w = await _planet("novaterra")
	GameState.mode = "story"
	GameState.start_story("researcher")
	GameState.current_planet = "novaterra"
	var touch = load("res://scripts/player/touch_controls.gd").new()
	touch.world = w
	w.add_child(touch)
	w.touch = touch
	for k in 60:   # the explorer lands on the ground
		await tree.physics_frame
	# walking with the touch stick, the scanner held
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = Vector2(150, 500)
	touch._unhandled_input(press)   # (v4.4 B1: a press no control took starts the stick)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = Vector2(150, 420)
	touch._input(drag)
	w.tools.holding = true
	assert_true(w.player.input_move.length() > 0.5, "walking with the stick")
	var d: StoryDirector = Story.director
	d.world_override = w
	d.evaluate()
	assert_true(d.queue.has("main_p_arrival"), "the opening scene is due")
	assert_eq(d.danger(w), "", "a calm moment (%s)" % d.danger(w))
	assert_true(d.try_show(), "the dialogue opens")
	# the tab hidden mid-dialogue writes nothing: a choice's variables and reward are applied before the
	# scene is done, so a load would play it again and apply them twice (the slot is written when it closes)
	DirAccess.remove_absolute(GameState.slot_path("story"))
	w.headless_fast = false   # as the game runs
	w.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	w.headless_fast = true
	assert_false(FileAccess.file_exists(GameState.slot_path("story")), "no save in the middle of a dialogue")
	# the finger lifts and the button is let go while the dialogue is up: the paused world never hears it
	var guard := 0
	while d.panel != null and guard < 200:
		guard += 1
		if d.panel.waiting_choice():
			d.panel.choose(0)
		else:
			d.panel.advance()
		await tree.process_frame
	assert_eq(w.process_mode, Node.PROCESS_MODE_INHERIT, "the world runs again")
	assert_false(w.tools.holding, "the tool is not held after the dialogue")
	assert_eq(w.player.input_move, Vector2.ZERO, "the explorer does not walk on by itself")
	assert_eq(touch._move_id, -1, "the stick waits for a new touch")
	d.world_override = null
	d.reset_runtime()
	await _free(w)
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))

# ------------------------------------------------------------------ respawn during a hazard
## The respawn point (the landing, 12 m from the pod) lay outside the pod's shelter (8 m): an explorer
## who died in acid rain, a flare or a storm woke up in it again — on Pyro the suit fell to 45 % within
## 6 s of standing there (the air draining too) — a second death before reaching the pod. The respawn
## point is sheltered like the pod now (v4.3 made it safe from hostiles).
func test_the_respawn_point_shelters_from_global_hazards() -> void:
	var w = await _planet("pyro")
	w.set_process(false)
	w.headless_fast = false   # the frame as the game runs it (driven here by hand)
	var hd: HazardDirector = w.get_node("HazardDirector")
	hd.set_process(false)
	hd.events["acid_rain"].force_active()
	GameState.apply_damage(1000.0, 0.0, "산성비")   # died in it
	assert_true(GameState.dead, "dead")
	GameState.respawn()   # HUD._respawn
	w.respawn_player()
	await tree.physics_frame
	for k in 100:   # 10 s standing at the respawn point
		w._process(0.1)
		hd._process(0.1)
		if hd.events["acid_rain"].state != HazardEvent.ACTIVE:
			hd.events["acid_rain"].force_active()
	assert_false(GameState.dead, "alive")
	assert_near(GameState.suit, 100.0, 0.01, "the acid rain does not reach the respawn point")
	assert_near(GameState.oxygen, 100.0, 0.01, "nor does the toxic air")
	# the shelter is the landing's: a little further out the rain burns again
	var out: Vector3 = w.spawn_point() + (w.spawn_point() - w.pod_position()).normalized() * 12.0
	w.player.global_position = Vector3(out.x, w.hf.height_at(out.x, out.z) + 1.0, out.z)
	w._process(0.5)
	hd._process(0.5)
	assert_true(GameState.suit < 100.0, "outside the landing the rain burns (%.1f)" % GameState.suit)
	w.headless_fast = true
	await _free(w)

## The rescue beacon (the terminal, 30 SP: the pod lifts the explorer back to the landing) worked while
## the explorer lay dead (the HUD's buttons stay usable behind the death panel): it took the points and
## moved the body, which stayed dead. Only the living call the pod.
func test_the_rescue_beacon_is_not_for_the_dead() -> void:
	var w = await _planet("aether")
	var away: Vector3 = w.pod_position() + Vector3(80, 0, 80)
	w.player.global_position = Vector3(away.x, w.hf.height_at(away.x, away.z) + 1.0, away.z)
	GameState.science = 200
	GameState.apply_damage(1000.0, 0.0, "test")
	assert_false(w.can_rescue(), "no rescue for the dead")
	assert_false(w.rescue_to_pod(), "the beacon refuses")
	assert_eq(GameState.science, 200, "no points taken")
	GameState.respawn()
	w.player.global_position = Vector3(away.x, w.hf.height_at(away.x, away.z) + 1.0, away.z)
	assert_true(w.rescue_to_pod(), "alive, the beacon works")
	await _free(w)

# ------------------------------------------------------------------ the breath under water
## The breath the swim line shows ("숨 N초") — and the dive limit the suit keeps by it — left out the role's
## oxygen use and the O₂ tank Mk.II that GameState.apply_damage applies: an explorer with the tank (0.65 ×
## 0.6 of the air) was shown, and let dive on, 39 % of the breath really left. It now follows that drain.
func test_the_breath_shown_under_water_is_the_air_really_left() -> void:
	GameState.reset()
	GameState.role_id = "explorer"
	GameState.set_item("o2_tank_2", 4)
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	await tree.process_frame
	w.setup("abyssia")
	GameState.oxygen = 60.0
	var shown: float = w.player.breath_seconds()
	var per_s := PlanetLiquid.DROWN_O2 + float(w.planet["o2_drain"])   # the sea with the head under + the air
	var t := 0.0
	while not GameState.dead and t < 600.0:
		GameState.apply_damage(0.0, per_s * 0.05)
		t += 0.05
	assert_near(shown, t, 0.3, "the breath shown is the time the air lasts (shown %.1f s, lasted %.1f s)" % [shown, t])
	await _free(w)

# ------------------------------------------------------------------ saves of earlier versions
## A mid-game story slot as v4.2.0 and v4.3.0 write it (save format 3 since v4.1; no id it holds was
## removed since — checked against v4.1.0's species). Verification, not a fix: it loads whole, the
## story picks up where it was (no scene played or paid again) and saving it again writes the same.
const V43_STORY := '{"analyzed_count":3,"audio":{"ambience":0.8,"master":0.9,"music":0.7,"muted":false,"sfx":1.0},"captured":["helio_lotus"],"claimed":["ch1_ready","boreas_core_1"],"cores":["aether"],"credits":1234,"current_planet":"aether","current_region":"tidal","discovered":["lumina_mycelia","helio_lotus","aether_drifter"],"edu_level":"middle","experiments":{"aether":{"g":7.8,"t":1.6}},"facts":[],"intro_seen":true,"journal":[{"body":"본문","planet":"아에테르-IX","title":"시험"}],"mode":"story","owned":["o2_tank_2"],"pending_quiz":[],"quality":"low","quiz_correct":{},"quiz_done":["q_gravity_e1"],"quiz_tried":[],"role_id":"researcher","saved_at":1796351074.5765,"science":567,"seen_notes":["help_hint","poi_aether_poi_0"],"story":{"captured":{"helio_lotus":true},"choices":{},"done":{"main_p_arrival":true,"r_p1":true},"ending":"","hazards":{"tidal_surge":2},"role":"researcher","state":{},"vars":{"bond_archivist":0,"bond_lyra":0,"path":1,"trust_hana":0,"trust_victor":0}},"version":3,"visited":["novaterra","aether","verdant"],"visited_regions":["novaterra:main","aether:main","aether:tidal","verdant:main"]}'

func test_a_v43_story_save_loads_and_carries_on() -> void:
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))
	var f := FileAccess.open(GameState.slot_path("story"), FileAccess.WRITE)
	f.store_string(V43_STORY)
	f.close()
	GameState.reset()
	assert_true(GameState.load_latest(), "the slot loads")
	assert_eq(GameState.mode, "story", "story mode")
	assert_eq([GameState.current_planet, GameState.current_region], ["aether", "tidal"], "where it was")
	assert_eq([GameState.credits, GameState.science, GameState.analyzed_count], [1234, 567, 3], "money, points, analyses")
	assert_eq(GameState.discovered.size(), 3, "encyclopedia")
	assert_eq(GameState.captured, ["helio_lotus"], "cargo")
	assert_true(GameState.cores.has("aether") and GameState.has_item("o2_tank_2"), "core and gear")
	assert_true(GameState.claimed.has("boreas_core_1") and GameState.quiz_done.has("q_gravity_e1"), "chapters and quizzes")
	assert_eq(GameState.visited_regions.size(), 4, "regions")
	assert_eq(GameState.quality, "low", "quality")
	assert_eq(int(GameState.story["vars"]["path"]), 1, "story variables")
	assert_eq(int(GameState.story["hazards"]["tidal_surge"]), 2, "hazards survived")
	# the story carries on: nothing done plays or pays again
	Story.director.reset_runtime()
	var cr := GameState.credits
	Story.director.evaluate()
	assert_false(Story.director.queue.has("main_p_arrival") or Story.director.queue.has("r_p1"), "done scenes stay done")
	assert_eq(GameState.credits, cr, "nothing paid on load")
	assert_true(Progression.check().is_empty(), "no chapter paid again")
	# written again it holds the same (but the time it was written)
	var before: Dictionary = JSON.parse_string(V43_STORY)
	GameState.save_game()
	var after := GameState.peek_slot("story")
	before.erase("saved_at")
	after.erase("saved_at")
	before["cards_seen"] = []   # v4.5 §3: the picture gallery, empty for an older save
	# v4.6 §I: save format 4 — owned gear becomes Lv3 at 100 %, and an empty bag of supplies
	before.erase("owned")
	before["items"] = {"o2_tank_2": {"lv": 3.0, "dur": 100.0}}
	before["consumables"] = {}
	before["version"] = 4.0
	assert_eq(GameState.item_level("o2_tank_2"), 3, "gear of a v3 save: Lv3")
	assert_eq(JSON.stringify(after, "", true), JSON.stringify(before, "", true), "a save written again is the same (and the v4.5 gallery, the v4.6 gear)")
	Story.director.reset_runtime()
	for m in ["free", "story"]:
		DirAccess.remove_absolute(GameState.slot_path(m))

## v4.4 review: the menu shield stops what drains over time (air, acid, heat), but a single blow — a fall,
## a bite, a blast — that lands while a menu is open is held and lands when the menu closes. Before, a
## menu opened just before landing wiped the fall (40 m/s: suit 100 -> 100).
func test_a_blow_behind_a_menu_lands_when_it_closes() -> void:
	var w = await _planet("aether")
	w.set_process(false)
	GameState.suit = 100.0
	GameState.oxygen = 100.0
	w.ui_open = true   # T pressed in mid-air
	w._on_landed_hard(Player.FALL_SAFE_SPEED + 10.0)   # a hard landing: 30 suit
	GameState.apply_damage(0.5, 0.2, "산성비")   # what drains over time stays shielded
	assert_near(GameState.suit, 100.0, 0.01, "nothing lands while the menu is open")
	w.ui_open = false
	var want := 100.0 - 30.0 * float(GameState.role()["suit_mult"])
	assert_near(GameState.suit, want, 0.01, "the fall lands when the menu closes (%.1f)" % GameState.suit)
	assert_near(GameState.oxygen, 100.0, 0.01, "the shielded drain does not land later")
	# a world freed with its menu open (a warp from the terminal) carries no held blow to the next world
	w.ui_open = true
	w._on_landed_hard(Player.FALL_SAFE_SPEED + 10.0)
	await _free(w)
	assert_near(GameState.suit, want, 0.01, "the held blow is dropped with the world")
	GameState.apply_damage(5.0, 0.0, "test", true)
	assert_near(GameState.suit, want - 5.0 * float(GameState.role()["suit_mult"]), 0.01, "blows land at once with no menu open")

## Blows held behind a long menu do not pile up: a meteor shower read through in the terminal must not
## kill the explorer the moment the menu closes — only the worst single blow lands.
func test_held_blows_do_not_pile_up_behind_a_long_menu() -> void:
	var w = await _planet("aether")
	w.set_process(false)
	GameState.suit = 100.0
	GameState.oxygen = 100.0
	w.ui_open = true
	for i in 6:   # six meteor strikes of 30 while the terminal is open
		GameState.apply_damage(30.0, 0.0, "운석", true)
	GameState.apply_damage(12.0, 0.0, "추락", true)
	w.ui_open = false
	assert_false(GameState.dead, "closing the menu does not kill with a pile of held blows")
	assert_near(GameState.suit, 100.0 - 30.0 * float(GameState.role()["suit_mult"]), 0.01, "only the worst single blow lands (%.1f)" % GameState.suit)
	await _free(w)
