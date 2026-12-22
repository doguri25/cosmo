extends "res://tests/test_case.gd"
## v4.5 §1: no hitch on the first use of a tool or at a scene change.
##  * the tool effects (and what the explorer carries) are warmed behind the landing's loading screen in
##    the light states met near the landing, not in idle frames after it (a tool used in the first
##    second, while moving);
##  * on a phone (low quality) the tool lights light no world draw: the first scan or shot gives no
##    terrain, water or rock a light variant it never had (the scanner's 1.2 s stall in software GL);
##  * the background warm-up leaves the first seconds after a loading screen alone, and on a phone a
##    menu moment is not stuck behind a world item at the head of its queue (deferred v4.4 #5);
##  * a scene change (the warp, a cave in and out, the title's start) covers the screen first (SceneCover);
##    the warp and the cave build and warm their shaders behind the cover, then lift it.
## Counters and frame orders only (no absolute times: the machine running the tests may be busy).

func _world(id: String, quality: String = "low", fast: bool = false) -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = fast
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

func after_each(_t) -> void:
	WarmupIdle.mobile_override = -1
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS
	GameState.quality = "high"
	Warmup.release()

## What the explorer has at hand: the tool effects and the explorer's own draws.
func _at_hand(w: Node) -> Array:
	return Warmup.draws(w.tools.fx, w.warm_context()) + Warmup.draws(w.player, w.warm_context())

# ------------------------------------------------------------------ the first use of a tool
## High quality: in its one light state (v4.8: SteadyLights). Low: in the light states
## the lights near the landing give (the tool lights stay off on a phone), the others first in the idle
## warm-up's queue.
func test_tool_effects_are_built_during_loading() -> void:
	for q in ["low", "high"]:
		Warmup.release()
		var w = await _world("aether", q)
		var hand := _at_hand(w)
		assert_true(Warmup.draws(w.tools.fx, w.warm_context()).size() >= 6, "%s: the tool effects are listed (%d)" % [q, hand.size()])
		var states: Array = Warmup.states_near(w.player.global_position, ExplorerTools.RANGE["laser"], Warmup.lights_under(w))
		assert_true(states == ["os"] if q == "high" else states.has(""), "%s: the states met here (%s)" % [q, states])
		var left := 0
		for e in hand:
			for st in states:
				assert_true(Warmup.drawn_in(e["sig"], st), "%s: %s warmed in light state '%s' behind the loading screen" % [q, e["node"].name, st])
			left += Warmup.steps_left(e["sig"], e["cast"]).size()
		if q == "high":
			assert_eq(left, 0, "high: nothing at hand is left for the idle frames")
		var head: Array = w.warm_idle.queue.slice(0, left)
		assert_eq(head.filter(func(it): return it.get("hand", false)).size(), left, "%s: what is left at hand (%d steps) heads the idle queue" % [q, left])
		await _free(w)

## A creature 7 m in front of the explorer, the view on it.
func _creature_ahead(w: Node) -> Creature:
	var c: Creature = null
	for k in w.creatures:
		if not (k is Colossus) and not k.species["aggressive"] and k.species["move"] in ["ground", "static"]:
			c = k
			break
	if c == null:
		return null
	var fwd := Vector3(-sin(w.player.yaw), 0, -cos(w.player.yaw))
	var p: Vector3 = w.player.global_position + fwd * 7.0
	c.set_process(false)
	c.global_position = Vector3(p.x, w.hf.height_at(p.x, p.z), p.z)
	var aim: Vector3 = c.aim_point() - w.player.camera.global_position
	w.player.set_look(w.player.yaw, atan2(aim.y, Vector2(aim.x, aim.z).length()))
	return c

## Every material and mesh the world's draws use (instance ids).
func _resources(w: Node) -> Dictionary:
	var out := {}
	for n in w.find_children("*", "GeometryInstance3D", true, false):
		if n.has_meta("warmup_proxy"):
			continue
		var g := n as GeometryInstance3D
		if g.material_override:
			out[g.material_override.get_instance_id()] = "mat " + str(n.name)
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		elif n is CPUParticles3D:
			mesh = (n as CPUParticles3D).mesh
		if mesh != null:
			out[mesh.get_instance_id()] = "mesh " + str(n.name)
			for s in mesh.get_surface_count():
				var m := mesh.surface_get_material(s)
				if m != null:
					out[m.get_instance_id()] = "mat " + str(n.name)
	return out

## The light state each world draw shown near the explorer is in now ({sig: state}).
func _world_states(w: Node) -> Dictionary:
	var out := {}
	var lights: Array = Warmup.lights_under(w)
	var eye: Vector3 = w.player.camera.global_position
	for e in Warmup.draws(w, w.warm_context()):
		var near: Array = e["nodes"].filter(func(n): return (n as Node3D).is_visible_in_tree() and Warmup.distance_of({"nodes": [n]}, eye) < 80.0 and not w.tools.fx.is_ancestor_of(n))
		if not near.is_empty():
			out[e["sig"]] = Warmup.lit_state(near, lights)
	return out

## CPU (headless): the first scan creates no material or mesh, and on a phone (low) it switches on no
## light that reaches a world draw — no terrain / water / rock light variant is new on first use.
func test_first_scanner_use_builds_nothing_new() -> void:
	var w = await _world("verdant", "low", true)
	var c := _creature_ahead(w)
	assert_true(c != null, "a calm creature to scan")
	for i in 3:
		await tree.process_frame
	var before := _resources(w)
	var states := _world_states(w)
	for tool in ["scanner", "laser"]:
		w.tools.select(tool)
		w.tools.holding = true
		for i in 4:
			await tree.process_frame
		assert_eq(_world_states(w), states, "%s held: every world draw stays in the light state it had" % tool)
		for l in [w.tools.muzzle_light, w.tools.impact_light, w.tools.scan_light]:
			assert_false((l as Light3D).visible, "%s held on a phone: the tool light %s stays off" % [tool, l.get_class()])
		w.tools.holding = false
		await tree.process_frame
	var created := []
	var after := _resources(w)
	for id in after:
		if not before.has(id):
			created.append(after[id])
	assert_eq(created, [], "the first scan and shot create no material or mesh")
	await _free(w)

## Final review #1 (v4.5): at high quality the tool lights are on — the scanner's cone and the laser's flash
## light the ground, rocks and plants near the explorer. The first scan or shot after landing meets no
## world draw in a light state not drawn yet. v4.8 P3: because the tools change no draw's light state at
## all (SteadyLights); checked with the lights really on, and against what the loading screen drew.
func test_first_tool_use_at_high_quality_meets_only_warmed_light_states() -> void:
	WarmupIdle.start_delay_ms = 600000   # (the idle warm-up waits: only the loading screen's work counts)
	Warmup.release()
	Warmup.cut_planet = "verdant"   # (as after the intro: no view all round at the landing)
	var w = await _world("verdant", "high")
	assert_false(w.warms_around(), "the landing draws no view all round here")
	assert_true(_creature_ahead(w) != null, "a calm creature to scan")
	for i in 3:
		await tree.process_frame
	var before := _world_states(w)
	for tool in ["scanner", "laser"]:
		w.tools.select(tool)
		w.tools.holding = true
		for i in 4:
			await tree.process_frame
		var states := _world_states(w)
		assert_true(_lit_by_tools(w) > 0, "%s: its light reaches world draws near the explorer" % tool)
		var cold := []
		for sig in states:
			if before.has(sig) and Warmup.is_drawn(sig) and not Warmup.drawn_in(sig, states[sig]):
				cold.append("%s [%s → %s]" % [String(sig).left(60), before[sig], states[sig]])
		assert_eq(cold, [], "%s held at high quality: no world draw is in a light state not drawn yet" % tool)
		assert_eq(states.values().filter(func(st): return st != "os"), [], "%s held: every draw in its one light state" % tool)
		w.tools.holding = false
		await tree.process_frame
	await _free(w)
	Warmup.cut_planet = ""

## How many world draws near the explorer the tool lights shown now reach.
func _lit_by_tools(w: Node) -> int:
	var shown: Array = [w.tools.muzzle_light, w.tools.impact_light, w.tools.scan_light].filter(func(l): return l.visible)
	var eye: Vector3 = w.player.camera.global_position
	return Warmup.draws(w, w.warm_context()).filter(func(e): return Warmup.distance_of(e, eye) < 80.0 and not w.tools.fx.is_ancestor_of(e["node"]) and Warmup.lit_state(e["nodes"], shown) != "").size()

func test_tool_lights_stay_at_high_quality() -> void:
	var w = await _world("verdant", "high", true)
	_creature_ahead(w)
	w.tools.select("scanner")
	w.tools.holding = true
	await tree.process_frame
	assert_true(w.tools.scan_light.visible, "the scanner's light at high quality")
	w.tools.select("laser")
	await tree.process_frame
	assert_true(w.tools.muzzle_light.visible, "the laser's flash light at high quality")
	w.tools.holding = false
	await _free(w)

# ------------------------------------------------------------------ the background warm-up
## Review focus 1: the background warm-up leaves the first seconds after a loading screen to the explorer
## (≤ 3 links in the 3 s after it: the first-frame draws were warmed behind it).
func test_idle_warmup_waits_after_the_loading_screen() -> void:
	WarmupIdle.mobile_override = 0
	Warmup.release()
	var w = await _world("aether", "low")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	assert_true(not idle.queue.is_empty(), "something is left for the idle frames")
	var t0 := Time.get_ticks_msec()
	var first := -1
	while Time.get_ticks_msec() - t0 < WarmupIdle.START_DELAY_MS + 2500:
		await tree.process_frame
		if idle.steps > 0:
			first = Time.get_ticks_msec() - idle.started_ms
			break
	assert_true(first >= WarmupIdle.START_DELAY_MS - 50, "the first idle warm frame comes %d ms after the loading screen (at least %d)" % [first, WarmupIdle.START_DELAY_MS])
	await _free(w)

## Deferred v4.4 #5: on a phone a menu moment warms what is at hand and the warp, even when a world
## item (a draw the world made after the landing) heads the queue: the queue is not stuck behind it.
func test_idle_warmup_is_not_stuck_behind_its_first_item() -> void:
	WarmupIdle.mobile_override = 1
	WarmupIdle.start_delay_ms = 0
	Warmup.release()
	var w = await _world("aether", "low")
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)
	for i in 40:
		await tree.process_frame
	var rest: Array = idle.queue.filter(func(it): return it.has("e") and not it.get("hand", false))
	assert_true(rest.size() >= 2, "world items queued (%d)" % rest.size())
	var hand_e: Dictionary = rest[1]["e"]
	var hand := {"e": hand_e, "state": rest[1]["state"], "aside": false, "hand": true}   # what is at hand, behind a world item
	idle.queue = [rest[0], hand]
	var head: Dictionary = rest[0]
	w.player.add_look(0.01, 0.0)   # in play the phone would wait 1.5 s
	w.ui_open = true                 # the terminal opens
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and idle.queue.has(hand):
		await tree.process_frame
	assert_false(idle.queue.has(hand), "the at-hand item behind it warmed during the menu moment")
	assert_true(idle.queue.has(head), "the world item at the head still waits for play")
	w.ui_open = false
	await _free(w)

# ------------------------------------------------------------------ scene changes
## A warp chosen in the world covers the screen first (a frame or two after the press, never a frozen
## picture of the world), and the warp scene is changed to only once a frame has been drawn covered.
func test_a_warp_press_covers_the_screen_before_the_scene_changes() -> void:
	GameState.reset()
	GameState.current_planet = "aether"
	assert_true(Travel.go(tree, "verdant"), "the warp starts")
	var c := SceneCover.of(tree)
	assert_true(c != null, "the cover is raised at the press")
	assert_eq(c._pending, "res://scenes/warp.tscn", "the warp scene comes once the cover is drawn")
	assert_false(Travel.go(tree, "verdant"), "a second press starts no second change")
	SceneCover.drop(tree)   # (the test runner keeps its own scene)
	await tree.process_frame
	assert_true(SceneCover.of(tree) == null, "dropped")
	tree.remove_meta("warp_target")
	tree.remove_meta("warp_region")
	tree.remove_meta("warp_time")   # (v4.7 B3: the trip's time Travel.go keeps for the warp scene)

## The warp's heavy build (the ship model, the tunnel, the effects, its shaders' first draw) runs a part a
## frame while the cover is opaque; the trip's clock, its sounds and its cards start when the cover lifts.
func test_warp_scene_prepares_behind_the_cover() -> void:
	for q in ["low", "high"]:
		GameState.reset()
		GameState.quality = q
		Warmup.release()
		tree.set_meta("warp_target", "verdant")
		var cover := SceneCover.raise(tree, "워프 준비 중…")
		var guard := 0
		while not cover.is_covered and guard < 100:
			guard += 1
			await tree.process_frame
		var w = load("res://scenes/warp.tscn").instantiate()
		w.change_scene = false
		tree.root.add_child(w)
		assert_true(w.preparing, "%s: the warp prepares behind the cover" % q)
		assert_true(w.ship_part("Hull") == null, "%s: the ship is not built in _ready (a part a frame)" % q)
		guard = 0
		while w.preparing and guard < 2000:
			guard += 1
			await tree.process_frame
		assert_false(w.preparing, "%s: prepared (%d frames)" % [q, guard])
		assert_true(w.ship_part("Hull") != null, "%s: the ship is built" % q)
		var frames := {}
		for s in w.prep_log:
			frames[s["frame"]] = true
			assert_true(s["covered"], "%s: %s ran behind the opaque cover" % [q, s["step"]])
			assert_eq(s["t"], 0.0, "%s: the trip's clock waits during %s" % [q, s["step"]])
		assert_true(frames.size() >= 8, "%s: the build is spread over frames (%d)" % [q, frames.size()])
		assert_true(Warmup.is_drawn("warp:" + q), "%s: what the trip shows later (the jump, the arrival) was drawn behind the cover too" % q)
		# its own positional lights are all omni lights (the engines, the arcs, the jump's wash): on a phone its
		# draws are warmed unlit and omni-lit, not in the spot-lit variants no light of the trip gives (a shorter
		# wait); at high in their one state (v4.8: SteadyLights)
		var kinds: Array = ["os"] if q == "high" else ["", "o"]
		assert_eq(Warmup.states_of(Warmup.lights_under(w)), kinds, "%s: the light states of the trip" % q)
		for e in Warmup.draws(w, "warp:" + q):
			for st in Warmup.STATES:
				if not st in kinds:
					assert_false(Warmup.drawn_in(e["sig"], st), "%s: %s is not warmed in '%s'" % [q, e["node"].name, st])
		guard = 0
		while SceneCover.of(tree) != null and guard < 200:
			guard += 1
			await tree.process_frame
		assert_true(SceneCover.of(tree) == null, "%s: the cover lifts and goes" % q)
		assert_true(w._t > 0.0, "%s: the trip runs once it is lifted" % q)
		w.queue_free()
		await tree.process_frame
		tree.remove_meta("warp_target")

## The background warm-ups of the warp (the title's, and the idle one after a landing) leave out the
## spot-lit states too: the trip has no spot light, so those steps compiled variants it never draws.
func test_warp_warm_ups_leave_out_the_states_its_lights_never_give() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "low"
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	host.add_child(pre)
	await tree.process_frame
	pre.set_process(false)
	var runs := {"title": pre}
	var w = await _world("aether", "low")
	w.warm_idle.set_process(false)
	runs["idle"] = w.warm_idle
	for who in runs:
		Warmup.release()
		var wu = runs[who]
		wu._warp_begin("warp:low")
		assert_false(wu._warp.is_empty(), "%s: the warp warm-up starts" % who)
		var guard := 0
		while not wu._warp.is_empty() and wu._warp[6] and guard < 100:
			wu._warp_step()
			guard += 1
		var draws: Array = wu._warp[2]
		var steps: Array = wu._warp[4]
		assert_true(draws.size() > 5, "%s: the warp's draws listed (%d)" % [who, draws.size()])
		assert_eq(Warmup.states_of(Warmup.lights_under(wu._warp[1])), ["", "o"], "%s: the trip's lights are omni lights" % who)
		assert_eq(steps.filter(func(s): return s[1] in ["s", "os"]), [], "%s: no spot-lit step" % who)
		assert_true(steps.size() <= draws.size() * 2, "%s: two light states a draw at most (%d steps, %d draws)" % [who, steps.size(), draws.size()])
		guard = 0
		while not wu._warp.is_empty() and guard < 500:
			wu._warp_step()
			guard += 1
		assert_true(Warmup.is_drawn("warp:low"), "%s: the warp warm-up ran to its end" % who)
	host.queue_free()
	await _free(w)

## Into a cave, out of it, and from the title into the game: each covers the screen first and changes
## the scene once a frame has been drawn covered (the old scene's last picture is the cover).
func test_cave_and_title_changes_cover_the_screen_first() -> void:
	GameState.reset()
	GameState.quality = "low"
	var w = await _world("aether", "low", true)
	w.enter_cave()
	assert_eq(SceneCover.of(tree)._pending if SceneCover.of(tree) else "", "res://scenes/cave.tscn", "into the cave: covered first")
	SceneCover.drop(tree)
	await _free(w)
	var cw = load("res://scripts/cave/cave_world.gd").new()
	cw.headless_fast = true
	tree.root.add_child(cw)
	cw.build("aether")
	cw.exit_cave()
	assert_eq(SceneCover.of(tree)._pending if SceneCover.of(tree) else "", "res://scenes/world.tscn", "out of the cave: covered first")
	SceneCover.drop(tree)
	await _free(cw)
	var t = load("res://scenes/title.tscn").instantiate()
	tree.root.add_child(t)
	t.standalone = false
	t._go("aether")
	assert_eq(SceneCover.of(tree)._pending if SceneCover.of(tree) else "", "res://scenes/world.tscn", "from the title: covered first")
	SceneCover.drop(tree)
	await _free(t)
	for k in ["next_planet", "next_region", "spawn_at", "cave_planet"]:
		if tree.has_meta(k):
			tree.remove_meta(k)

## A cave entered from the planet is warmed behind the cover: each of its draws in every light state (the
## flashlight is on everywhere, crystal lamps here and there), the cave held still meanwhile; then the
## cover lifts. A second cave this session has nothing left to warm.
func test_cave_warms_behind_the_cover() -> void:
	GameState.reset()
	GameState.quality = "low"
	Warmup.release()
	for visit in 2:
		var cover := SceneCover.raise(tree, "")
		var guard := 0
		while not cover.is_covered and guard < 100:
			guard += 1
			await tree.process_frame
		tree.set_meta("cave_planet", "aether")
		var c = load("res://scenes/cave.tscn").instantiate()
		tree.root.add_child(c)
		var proxies := Warmup.landing_proxies
		assert_true(c.warming, "visit %d: the cave warms behind the cover" % visit)
		assert_eq(c.process_mode, Node.PROCESS_MODE_DISABLED, "visit %d: and holds still meanwhile" % visit)
		guard = 0
		while c.warming and guard < 3000:
			guard += 1
			await tree.process_frame
		assert_false(c.warming, "visit %d: warmed (%d frames)" % [visit, guard])
		var hand := 0
		for e in Warmup.draws(c, "cave:low"):
			if Warmup.under_any(e, [c.tools.fx, c.player]):
				hand += 1
				assert_true(Warmup.is_done(e["sig"]), "visit %d: %s (at hand) warmed in every light state" % [visit, e["node"].name])
			else:   # the cave's own: compiled by the first view drawn under the cover, the rest as first seen
				assert_false(Warmup.is_drawn(e["sig"]), "visit %d: %s (the cave's) is not drawn as a proxy" % [visit, e["node"].name])
		assert_true(hand >= 5, "visit %d: the tool effects are among the cave's draws (%d)" % [visit, hand])
		if visit == 1:
			assert_eq(Warmup.landing_proxies, proxies, "the second cave draws no proxy")
		guard = 0
		while SceneCover.of(tree) != null and guard < 200:
			guard += 1
			await tree.process_frame
		assert_true(SceneCover.of(tree) == null, "visit %d: the cover lifts" % visit)
		assert_eq(c.process_mode, Node.PROCESS_MODE_INHERIT, "visit %d: the cave runs" % visit)
		await _free(c)
	tree.remove_meta("cave_planet")
