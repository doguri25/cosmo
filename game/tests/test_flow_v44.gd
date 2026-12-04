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
