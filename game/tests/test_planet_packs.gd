extends "res://tests/test_case.gd"
## v4.8 P: the game's data in parts (PlanetPacks), the wait for it on a scene change's cover (PackGate,
## SceneCover), and that nothing of it shows in a build without parts.

const Title = preload("res://scripts/ui/title.gd")

## Stands in for the page (web/src/addons.ts): packs arrive when a test says so.
class FakePage extends RefCounted:
	var need := {"novaterra": ["planet.novaterra", "sky.boreas", "city"], "pyro": ["planet.pyro", "sky.boreas"], "aether": ["planet.aether", "sky.boreas"], "ship": ["ship"]}
	var size := 1048576.0
	var asked := []           # every request, in order
	var wanted := []
	var here := {}            # pack -> true: arrived
	var errors := {}          # pack -> text
	var stored := {}
	var is_online := true
	var mounts := []
	var bad := {}             # packs that do not mount
	var noted := ""
	var started := ""
	var gates := []           # what the gate told the page
	func gate(state: String) -> void:
		gates.append(state)
	func packs_of(id: String) -> Array:
		return need.get(id, [])
	func request(packs: Array) -> void:
		asked.append(packs.duplicate())
		for p in packs:
			errors.erase(p)
			if bad.has(p):
				here[p] = true   # (it is fetched again, no better)
	func want(packs: Array) -> void:
		wanted = packs.duplicate()
	func start(planet: String) -> void:
		started = planet
	func note(planet: String) -> void:
		noted = planet
	var kept := []
	func let_go(keep: Array) -> void:
		kept = keep
	var looks := 0            # how often the game asked how they stand
	var unmountable_ := []
	func unmountable(pack: String) -> void:
		unmountable_.append(pack)
		here.erase(pack)
	func status(packs: Array) -> Dictionary:
		looks += 1
		var err := ""
		for p in packs:
			err = errors.get(p, err)
		return {"ready": packs.all(func(p): return here.has(p)), "stored": packs.all(func(p): return here.has(p) or stored.has(p)), "error": err,
			"loaded": size * packs.filter(func(p): return here.has(p)).size(), "total": size * packs.size(), "online": is_online}
	func mount(pack: String) -> bool:
		mounts.append(pack)
		return not bad.has(pack)
	func arrive(id: String) -> void:
		for p in need[id]:
			here[p] = true

var page: FakePage

func before_each(_t) -> void:
	PlanetPacks.reset()
	SceneCover.drop(tree)
	page = FakePage.new()

func after_each(_t) -> void:
	PlanetPacks.reset()
	SceneCover.drop(tree)
	tree.paused = false
	for m in ["next_planet", "next_region", "spawn_at", "cave_planet", "warp_target", "warp_region", "warp_time", "warp_worn"]:
		if tree.has_meta(m):
			tree.remove_meta(m)

func _frames(n: int) -> void:
	for _i in n:
		await tree.process_frame

# ------------------------------------------------------------------ PlanetPacks
func test_without_parts_every_planet_is_ready_at_once() -> void:
	assert_false(PlanetPacks.split(), "no page, no parts")
	assert_true(PlanetPacks.ready_for("pyro") and PlanetPacks.ready_for(PlanetPacks.SHIP), "ready")
	var frame := Engine.get_process_frames()
	assert_true(await PlanetPacks.ensure("pyro"), "ensured")
	assert_eq(Engine.get_process_frames(), frame, "without waiting a frame")
	assert_eq(PlanetPacks.progress("pyro"), Vector2.ZERO)
	assert_true(PlanetPacks.reachable("pyro"), "reachable")
	PlanetPacks.want(["pyro"])
	PlanetPacks.begin("pyro")
	PlanetPacks.arrive("pyro")
	tree.set_meta("next_planet", "pyro")
	assert_eq(PackGate.need(tree, PackGate.WORLD), "", "no gate")

func test_a_planet_is_ready_once_all_its_packs_are_mounted() -> void:
	PlanetPacks.bridge = page
	assert_true(PlanetPacks.split())
	assert_false(PlanetPacks.ready_for("pyro"))
	var done := []
	var wait := func(): done.append(await PlanetPacks.ensure("pyro"))
	wait.call()
	assert_eq(page.asked, [["planet.pyro", "sky.boreas"]])
	page.here["planet.pyro"] = true
	await _frames(3)
	assert_eq(done, [], "one part is not a planet")
	assert_eq(page.mounts, [], "nothing is mounted before all of it is there")
	assert_eq(PlanetPacks.progress("pyro"), Vector2(1048576.0, 2097152.0))
	page.arrive("pyro")
	await _frames(3)
	assert_eq(done, [true])
	assert_eq(page.mounts, ["planet.pyro", "sky.boreas"])
	assert_true(PlanetPacks.ready_for("pyro"))
	# another planet of the sector asks only for what is new, and nothing is mounted twice
	PlanetPacks.request("aether")
	assert_eq(page.asked[-1], ["planet.aether"])
	page.arrive("aether")
	assert_true(await PlanetPacks.ensure("aether"))
	assert_true(await PlanetPacks.ensure("pyro"))
	assert_eq(page.mounts, ["planet.pyro", "sky.boreas", "planet.aether"])

func test_a_failed_fetch_says_why_and_can_be_tried_again() -> void:
	PlanetPacks.bridge = page
	var done := []
	var wait := func(): done.append(await PlanetPacks.ensure("pyro"))
	wait.call()
	page.errors["planet.pyro"] = "planet.pyro: HTTP 404"
	await _frames(2)
	assert_eq(done, [false])
	assert_eq(PlanetPacks.failure("pyro"), "gone")
	page.is_online = false
	assert_eq(PlanetPacks.failure("pyro"), "offline")
	page.is_online = true
	wait.call()
	assert_eq(page.asked.size(), 2, "asked again")
	assert_eq(PlanetPacks.failure("pyro"), "")
	page.arrive("pyro")
	await _frames(2)
	assert_eq(done, [false, true])

func test_a_pack_that_does_not_mount_is_a_failure() -> void:
	PlanetPacks.bridge = page
	expect_error("could not be mounted")
	page.arrive("pyro")
	page.bad["sky.boreas"] = true
	assert_false(await PlanetPacks.ensure("pyro"))
	assert_eq(PlanetPacks.failure("pyro"), "network")
	assert_false(PlanetPacks.ready_for("pyro"), "never half a planet")
	assert_eq(page.unmountable_, ["sky.boreas", "sky.boreas"], "the page takes it back each time and fetches it anew")
	page.bad.clear()
	page.arrive("pyro")
	assert_true(await PlanetPacks.ensure("pyro"), "a second try mounts it")

func test_the_order_of_what_is_fetched_ahead() -> void:
	PlanetPacks.bridge = page
	PlanetPacks.want(["pyro", "aether", "novaterra"])
	assert_eq(page.wanted, ["planet.pyro", "sky.boreas", "ship", "planet.aether", "planet.novaterra", "city"], "each once, the ship after the first planet")
	page.arrive("pyro")
	PlanetPacks.try_mount("pyro")
	PlanetPacks.want(["pyro", "aether"])
	assert_eq(page.wanted, ["ship", "planet.aether"], "what is mounted is not fetched")

func test_the_first_planet_and_every_landing_are_told_to_the_page() -> void:
	PlanetPacks.bridge = page
	PlanetPacks.begin("aether")
	assert_eq(page.started, "aether")
	assert_eq(page.wanted.slice(0, 3), ["planet.aether", "sky.boreas", "ship"])
	PlanetPacks.arrive("pyro")
	assert_eq(page.noted, "pyro")
	assert_eq(page.wanted[0], "planet.pyro")
	assert_eq(page.kept, ["planet.pyro", "sky.boreas", "ship"], "what came for another planet leaves the memory")

# ------------------------------------------------------------------ the gate on the cover
func _cover_to(path: String, changes: Array) -> SceneCover:
	SceneCover.change_scene(tree, path, "착륙 준비 중…")
	var c := SceneCover.of(tree)
	c.change = func(p): changes.append(p)
	return c

func _gate(c: SceneCover) -> PackGate:
	for g in c.find_children("*", "Control", true, false):
		if g is PackGate and not g.is_queued_for_deletion():
			return g
	return null

func _until(cond: Callable) -> bool:
	var t := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t > 4000:
			return false
		await tree.process_frame
	return true

func test_the_cover_waits_for_the_planets_data_and_says_so() -> void:
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	var changes := []
	var c := _cover_to(PackGate.WORLD, changes)
	assert_true(await _until(func(): return _gate(c) != null), "the gate is up")
	page.here["planet.pyro"] = true
	await _frames(3)
	assert_eq(changes, [], "the world waits")
	assert_true(tree.paused, "the scene behind the cover holds still")
	assert_eq(_gate(c).status.text, "파이로-IV 행성 데이터 받는 중… 1.0 / 2.0 MB")
	assert_false(c._label.visible, "one text at a time")
	page.arrive("pyro")
	assert_true(await _until(func(): return not changes.is_empty()), "goes on by itself")
	assert_eq(changes, [PackGate.WORLD])
	assert_false(tree.paused)
	assert_true(c._label.visible and _gate(c) == null, "the cover's own text is back")
	assert_eq(page.noted, "pyro", "the page knows where the explorer is")

func test_a_failed_wait_shows_the_card_and_retry_goes_on() -> void:
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	var changes := []
	var c := _cover_to(PackGate.WORLD, changes)
	await _until(func(): return _gate(c) != null)
	var g := _gate(c)
	page.errors["planet.pyro"] = "HTTP 503"
	await _frames(3)
	assert_eq(g.failed, "network")
	assert_true(g.retry_button.is_visible_in_tree() and g.back_button.is_visible_in_tree(), "retry and a way back")
	assert_false(g.reload_button.visible, "no reload for a bad link")
	assert_eq(changes, [], "never a planet with parts missing")
	assert_eq(page.gates, ["pyro waits", "pyro network"], "the page can tell")
	g.retry_button.pressed.emit()
	assert_eq(page.asked.size(), 2)
	await _frames(2)
	assert_false(g.retry_button.is_visible_in_tree(), "waiting again")
	page.arrive("pyro")
	assert_true(await _until(func(): return not changes.is_empty()))
	# a page older than the server is offered a reload
	SceneCover.drop(tree)
	tree.set_meta("next_planet", "aether")
	c = _cover_to(PackGate.WORLD, changes)
	await _until(func(): return _gate(c) != null)
	page.errors["planet.aether"] = "planet.aether: HTTP 404"
	await _frames(3)
	assert_eq(_gate(c).failed, "gone")
	assert_true(_gate(c).reload_button.is_visible_in_tree() and _gate(c).retry_button.is_visible_in_tree())

func test_turning_round_leaves_the_scene_as_it_was() -> void:
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	var changes := []
	var c := _cover_to(PackGate.WORLD, changes)
	await _until(func(): return _gate(c) != null)
	page.errors["planet.pyro"] = "HTTP 503"
	await _frames(2)
	_gate(c).back_button.pressed.emit()
	assert_false(tree.paused)
	assert_true(await _until(func(): return SceneCover.of(tree) == null), "the cover goes")
	assert_eq(changes, [], "no scene change")
	assert_eq(page.gates[-1], "", "no gate")

func test_turning_round_at_the_end_of_a_warp_goes_home() -> void:
	PlanetPacks.bridge = page
	page.arrive("aether")
	PlanetPacks.try_mount("aether")
	GameState.current_planet = "aether"
	GameState.current_region = "tidal"
	GameState.set_item("warp_mk2", 1, 80.0)
	tree.set_meta("warp_worn", 85.0)
	var old := tree.current_scene
	var warp := Node.new()
	warp.scene_file_path = PackGate.WARP
	tree.root.add_child(warp)
	tree.current_scene = warp
	tree.set_meta("next_planet", "pyro")
	var changes := []
	var c := _cover_to(PackGate.WORLD, changes)
	await _until(func(): return _gate(c) != null)
	page.errors["planet.pyro"] = "HTTP 503"
	await _frames(2)
	_gate(c).back_button.pressed.emit()
	assert_true(await _until(func(): return not changes.is_empty()))
	assert_eq(changes, [PackGate.WORLD])
	assert_eq([tree.get_meta("next_planet"), tree.get_meta("next_region")], ["aether", "tidal"], "back where the warp began")
	assert_near(GameState.items["warp_mk2"]["dur"], 85.0, 0.001, "a warp that did not happen wears nothing")
	tree.current_scene = old
	warp.free()

## Leaves by `leave`, waits for the gate, turns round; true when the cover went.
func _leave_and_turn_round(w: Node, leave: Callable) -> bool:
	leave.call()
	var c := SceneCover.of(tree)
	assert_true(c != null and w.ui_open and GameState.menu_open, "nothing hurts behind the cover")
	w._sync_mouse_lock(0.0)   # (what its frames do while the cover comes up)
	if not await _until(func(): return _gate(c) != null):
		return false
	_gate(c).back.emit()
	return await _until(func(): return SceneCover.of(tree) == null)

## v4.8 review: every way out of a world raises the menu shield (ui_open) first. Turning round gives the
## explorer the controls back: before, nothing could be pressed any more and nothing hurt.
func test_turning_round_gives_the_controls_back() -> void:
	GameState.reset()
	GameState.mode = "free"
	GameState.quality = "low"
	var old := tree.current_scene
	for scene in ["world", "cave"]:
		PlanetPacks.reset()
		var w = load("res://scripts/world/planet_world.gd" if scene == "world" else "res://scripts/cave/cave_world.gd").new()
		w.headless_fast = true
		if scene == "world":
			w.auto_load = false
			tree.root.add_child(w)
			await w.load_planet("aether")
		else:
			w.auto_build = false
			tree.root.add_child(w)
			w.build("aether")
		tree.current_scene = w
		PlanetPacks.bridge = page
		var ways := {"exit_cave": func(): w.exit_cave()}
		if scene == "world":
			ways = {"request_warp": func(): w.request_warp("pyro"), "request_region": func(): w.request_region("tidal"), "enter_cave": func(): w.enter_cave()}
		for way in ways:
			w.mouse_lock.set_locked(way != "request_region")
			w.mouse_lock.sync(0.0, false, Input.MOUSE_MODE_CAPTURED)
			assert_true(await _leave_and_turn_round(w, ways[way]), "%s: the cover goes" % way)
			assert_false(w.ui_open, "%s: the menu shield is down" % way)
			assert_false(GameState.menu_open, way)
			assert_false(tree.paused, way)
			var want: int = w.mouse_lock.sync(0.0, w.ui_open, Input.MOUSE_MODE_VISIBLE)
			assert_eq(want, Input.MOUSE_MODE_CAPTURED if way != "request_region" else -1, "%s: the mouse looks again if it did (never on touch)" % way)
		tree.current_scene = old
		w.queue_free()
		await _frames(2)
	GameState.reset()

## The title does not know of the cover, so nothing took it away: "돌아가기" from a page's first planet
## left the player in front of "착륙 준비 중…".
func test_the_cover_goes_once_the_title_is_there() -> void:
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	tree.set_meta("no_prewarm", true)
	var old := tree.current_scene
	var boot := Node.new()
	boot.scene_file_path = "res://scenes/boot.tscn"
	tree.root.add_child(boot)
	tree.current_scene = boot
	assert_true(PackGate.hold(tree, PackGate.WORLD))
	var c := SceneCover.of(tree)
	assert_true(await _until(func(): return _gate(c) != null))
	_gate(c).back.emit()
	assert_true(await _until(func(): return tree.current_scene != null and tree.current_scene.scene_file_path == PackGate.TITLE), "the title")
	assert_true(await _until(func(): return SceneCover.of(tree) == null), "the cover is gone")
	tree.current_scene.queue_free()
	tree.current_scene = old
	tree.remove_meta("no_prewarm")
	await _frames(2)

## "새로 고침" at the end of a warp (the server has a newer game): the save it goes on from is one in which
## the warp did not happen.
func test_a_reload_from_the_card_saves_as_before_the_warp() -> void:
	GameState.current_planet = "aether"
	GameState.set_item("warp_mk2", 1, 80.0)
	tree.set_meta("warp_worn", 85.0)
	var g := PackGate.new()
	tree.root.add_child(g)
	g.reload_button.pressed.emit()
	assert_near(GameState.items["warp_mk2"]["dur"], 85.0, 0.001)
	assert_false(tree.has_meta("warp_worn"))
	g.free()

func test_the_warp_waits_for_its_ship_and_the_cave_for_its_planet() -> void:
	PlanetPacks.bridge = page
	tree.set_meta("cave_planet", "pyro")
	assert_eq(PackGate.need(tree, PackGate.WARP), PlanetPacks.SHIP)
	assert_eq(PackGate.need(tree, PackGate.CAVE), "pyro")
	assert_eq(PackGate.need(tree, PackGate.TITLE), "", "the title runs on the core pack")
	assert_eq(PackGate.text_for(PlanetPacks.SHIP, Vector2(4.2, 9.8) * 1048576.0), "우주선 데이터 받는 중… 4.2 / 9.8 MB")

func test_keys_do_not_reach_the_scene_behind_the_wait() -> void:
	# Enter on the title starts a game: while its planet is on its way it would start another
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	var seen := []
	var under := Node.new()
	var script := GDScript.new()
	script.source_code = "extends Node\nvar seen: Array\nfunc _unhandled_input(e):\n\tif e is InputEventKey:\n\t\tseen.append(e)\n"
	script.reload()
	under.set_script(script)
	under.seen = seen
	under.process_mode = Node.PROCESS_MODE_ALWAYS
	tree.root.add_child(under)
	tree.root.move_child(under, 0)
	var c := _cover_to(PackGate.WORLD, [])
	await _until(func(): return _gate(c) != null)
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_ENTER
	ev.pressed = true
	tree.root.push_input(ev)
	assert_eq(seen.size(), 0)
	under.free()

# ------------------------------------------------------------------ leaving a planet
func test_no_warp_begins_that_cannot_arrive() -> void:
	PlanetPacks.bridge = page
	GameState.reset()
	GameState.mode = "free"
	GameState.current_planet = "novaterra"
	GameState.set_item("warp_mk2", 1, 80.0)
	page.is_online = false
	page.stored = {"planet.aether": true, "sky.boreas": true, "ship": true}
	var notes := []
	var note := func(t): notes.append(t)
	Events.toast.connect(note)
	assert_false(Travel.go(tree, "pyro"), "offline, not on the device")
	assert_near(GameState.items["warp_mk2"]["dur"], 80.0, 0.001, "nothing worn")
	assert_true(notes.size() == 1 and String(notes[0]).contains("인터넷"), str(notes))
	assert_true(SceneCover.of(tree) == null, "no cover")
	Events.toast.disconnect(note)
	assert_true(Travel.go(tree, "aether"), "offline, but stored")
	SceneCover.of(tree).change = func(_p): pass
	assert_eq(page.asked[0], ["planet.aether", "sky.boreas"], "its data is on its way while the ship flies")

func test_the_warm_up_leaves_the_warp_scene_until_its_ship_is_there() -> void:
	PlanetPacks.bridge = page
	var host := Node3D.new()
	tree.root.add_child(host)
	assert_eq(load("res://scripts/warp.gd").warm_host(host, "warp:test"), [], "no ship, no warp scene")
	assert_false(Warmup.is_drawn("warp:test"), "still to do")
	host.free()

func test_the_title_warm_up_ends_without_the_ship_and_takes_it_up_when_it_comes() -> void:
	PlanetPacks.bridge = page
	Warmup.release()
	GameState.reset()
	GameState.quality = "low"
	var pre := WarmupPre.new()
	tree.root.add_child(pre)
	pre.queue = [{"warp": "warp:low"}]
	pre.set_process(false)
	pre._frames = PackedFloat32Array([16.0, 16.0, 16.0, 16.0, 16.0])
	assert_false(pre._step(), "no ship: nothing to draw")
	assert_true(pre.is_done(), "no held cut and no title waits for it")
	pre._process(0.016)
	assert_true(pre.is_processing(), "but it looks out for the ship")
	page.arrive("ship")
	PlanetPacks.look_again()
	pre.gate = func(): return WarmupPre.NONE
	pre._process(0.016)
	assert_eq(pre.queue, [{"warp": "warp:low"}], "its turn again")
	pre.queue_free()
	Warmup.release()

func test_the_warm_up_in_play_takes_the_rest_first_while_the_ship_is_missing() -> void:
	PlanetPacks.bridge = page
	var idle := WarmupIdle.new()
	idle.queue = [{"warp": "warp:test"}, {"e": {"sig": "test|x"}, "state": ""}]
	assert_eq(idle._next_index(), 1, "the draw after it")
	idle.queue.pop_back()
	assert_eq(idle._next_index(), -1, "nothing it could do")
	page.arrive("ship")
	PlanetPacks.look_again()
	assert_eq(idle._next_index(), 0, "the warp")
	idle.free()

## With the data saver on the ship does not come before the first warp: whoever waits for it every frame
## asks the page (JavaScript, JSON) about once a second.
func test_waiting_every_frame_asks_the_page_once_a_second() -> void:
	PlanetPacks.bridge = page
	page.looks = 0
	var idle := WarmupIdle.new()
	idle.queue = [{"warp": "warp:test"}]
	for i in 60:
		idle._next_index()
	assert_eq(page.looks, 1, "the warm-up in play")
	idle.free()
	Warmup.release()
	var pre := WarmupPre.new()
	tree.root.add_child(pre)
	pre.set_process(false)
	pre._begin()
	pre.queue = []
	pre._warp_waits = "warp:low"
	PlanetPacks.look_again()
	page.looks = 0
	for i in 60:
		pre._process(0.016)
	assert_eq(page.looks, 1, "the title's")
	page.arrive("ship")
	assert_true(await _until(func(): return PlanetPacks.glance(PlanetPacks.SHIP)), "it is seen a second later")
	assert_true(PlanetPacks.ready_for(PlanetPacks.SHIP))
	pre.queue_free()
	Warmup.release()

func test_a_scene_started_without_its_data_goes_back_behind_the_cover() -> void:
	assert_false(PackGate.hold(tree, PackGate.WORLD), "no parts: it starts")
	PlanetPacks.bridge = page
	tree.set_meta("next_planet", "pyro")
	assert_true(PackGate.hold(tree, PackGate.WORLD))
	assert_true(SceneCover.is_up(tree))
	SceneCover.of(tree).change = func(_p): pass
	SceneCover.drop(tree)
	page.arrive("pyro")
	assert_false(PackGate.hold(tree, PackGate.WORLD))
