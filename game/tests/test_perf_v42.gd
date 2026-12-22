extends "res://tests/test_case.gd"
## v4.2 §8 performance (T7): a cache hit skips its work, the load is spread over frames, the shader
## warm-up covers every material the tools, the terminal and the warp use (nothing is created or left
## to compile on first use), the world is the same with and without caches and staging, and low
## quality still skips what it skipped. Counters and same-run comparisons only (no absolute times:
## the machine running the tests may be busy).

func _world(id: String, fast: bool = true, quality: String = "high", region: String = "main") -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = fast
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame

## (v4.5: the background warm-up waits WarmupIdle.START_DELAY_MS after a landing; these tests watch it
## from the start.)
func before_each(_t) -> void:
	WarmupIdle.start_delay_ms = 0

func after_each(_t) -> void:
	WarmupIdle.start_delay_ms = WarmupIdle.START_DELAY_MS

## A node path without the engine's running numbers (@MeshInstance3D@1876 -> @MeshInstance3D).
static func _plain(path: String) -> String:
	var re := RegEx.create_from_string("@(\\w+)@\\d+")
	return re.sub(path, "@$1", true)

## Everything 3D a landing builds, as comparable values: node names and classes, transforms,
## multimesh contents, colliders, creatures, river banks, the AO-carrying terrain colours.
func _snapshot(w: Node) -> Dictionary:
	var out := {}
	var nodes := []
	for n in w.find_children("*", "Node3D", true, false):
		if n.has_meta("warmup_proxy") or n is Camera3D or n.is_queued_for_deletion():
			continue   # (a hook that does not apply frees itself: still there in a load done in one go)
		var p := _plain(str(w.get_path_to(n)))
		if p.begins_with("Player") or p.begins_with("WarpWarmup"):
			continue
		var row := [p, n.get_class(), (n as Node3D).transform if not (n is Creature) else Transform3D()]
		if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh:
			var mm: MultiMesh = (n as MultiMeshInstance3D).multimesh
			row.append_array([mm.instance_count, hash(mm.buffer), mm.mesh.get_surface_count() if mm.mesh else 0])
		nodes.append(row)
	var rows := nodes.map(func(r): return str(r))
	rows.sort()
	out["nodes"] = rows
	out["colliders"] = w.props.colliders
	out["creatures"] = w.creatures.map(func(c): return [c.species["id"], c.home])
	var rs = w.get_node_or_null("RiverSystem")
	out["banks"] = rs.bank_counts if rs else {}
	out["sections"] = rs.sections.size() if rs else 0
	var chunk: MeshInstance3D = w.terrain.lods(Vector2i(3, 4))[0]
	out["terrain"] = hash(chunk.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR])
	out["seed"] = [GameState.run_seed, GameState.seed_for("verdant:props")]
	return out

static func _diff(a, b) -> String:
	if a is Array and b is Array:
		var only_a: Array = a.filter(func(x): return not b.has(x))
		var only_b: Array = b.filter(func(x): return not a.has(x))
		return "(only in one: %s | only in the other: %s)" % [str(only_a.slice(0, 4)), str(only_b.slice(0, 4))]
	return ""

# ------------------------------------------------------------------ caches
func test_props_geometry_cache_hit_skips_the_merge() -> void:
	PropsScatter._geometry.clear()
	var a = await _world("verdant")
	var builds: int = PropsScatter.geometry_builds
	assert_true(builds > 0, "the first landing merges the tree / rock models")
	var sa := _snapshot(a)
	await _free(a)
	var b = await _world("verdant")
	assert_eq(PropsScatter.geometry_builds, builds, "a second landing merges nothing (cache hit)")
	assert_eq(_snapshot(b)["nodes"], sa["nodes"], "the same props from the cached geometry")
	await _free(b)

func test_river_cache_hit_skips_sections_and_banks() -> void:
	RiverSystem.clear_cache()
	var a = await _world("aether")
	var n: int = RiverSystem.computed
	assert_true(n >= 2, "the first landing works out the ribbon and the bank plan (%d)" % n)
	var secs_a: Array = a.get_node("RiverSystem").sections
	var banks_a: Dictionary = a.get_node("RiverSystem").bank_counts
	await _free(a)
	var b = await _world("aether")
	assert_eq(RiverSystem.computed, n, "a second landing works out nothing (cache hit)")
	var rs = b.get_node("RiverSystem")
	assert_eq(rs.sections.size(), secs_a.size(), "same sections")
	assert_eq(rs.bank_counts, banks_a, "same bank stones and reeds")
	assert_eq(RiverSystem.ribbon_sections(rs.river, b.hf, 1.5).size(), rs.sections.size(), "the pure function agrees")
	await _free(b)

func test_ao_disk_cache_hit_skips_the_grid() -> void:
	var dir := "user://test_perf_ao"
	TerrainAO.disk_dir = dir
	TerrainAO.clear_cache()
	var hf := HeightField.load_planet("glacies")
	var g := TerrainAO.grid(hf)
	assert_true(FileAccess.file_exists(TerrainAO.disk_path(hf)), "the computed grid is written to the disk cache")
	TerrainAO.clear_cache()
	var reads := TerrainAO.disk_reads
	var again := TerrainAO.cached_grid(hf)
	assert_eq(TerrainAO.disk_reads, reads + 1, "a later session reads the grid (no recompute)")
	assert_true(again == g, "the same floats")
	var changed := HeightField.load_planet("glacies")
	changed.heights[1000] += 1.0
	TerrainAO.clear_cache()
	assert_true(TerrainAO.cached_grid(changed).is_empty(), "other heights (an updated map) do not hit")
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	DirAccess.remove_absolute(dir)
	TerrainAO.disk_dir = ""
	TerrainAO.clear_cache()

func test_terrain_meshes_kept_for_the_last_map() -> void:
	var a = await _world("glacies")
	var built: int = TerrainChunks.meshes_built
	var first: int = _snapshot(a)["terrain"]
	await _free(a)
	var b = await _world("glacies")
	assert_eq(TerrainChunks.meshes_built, built, "landing on the same map again builds no chunk mesh")
	assert_eq(_snapshot(b)["terrain"], first, "the same terrain colours (AO)")
	assert_eq(b.terrain.chunk_count(), TerrainChunks.CHUNKS * TerrainChunks.CHUNKS, "every chunk there")
	assert_true(b.terrain.lods(Vector2i(2, 2))[0].mesh.surface_get_material(0) == b.terrain_mat, "with this landing's material")
	await _free(b)
	var c = await _world("pyro")
	assert_true(TerrainChunks.meshes_built > built, "another map builds its own")
	await _free(c)

# ------------------------------------------------------------------ staged loading
## A staged load (budget b ms of work per loading frame) and its PerfMarks stages by name.
func _staged(id: String, budget: float) -> Array:
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = false
	w.stage_budget_ms = budget
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	var by := {}
	for st in PerfMarks.stages:
		by[st["name"]] = st
	return [w, by, PerfMarks.stages.duplicate(true)]

func _frames_after_terrain(stages: Array) -> int:
	var n := 0
	var seen := false
	for st in stages:
		if seen and st["name"] != "warmup":
			n += int(st["frames"])
		seen = seen or st["name"] == "terrain_build"
	return n

func test_staged_load_spreads_its_work_over_frames() -> void:
	var post := ["props", "ground_cover", "pod_pois", "creatures", "hook:river_system", "hook:hazard_director", "hook:novaterra", "hook:ruins", "hook:region_log", "lighting", "ui"]
	# no budget: every stage after the terrain starts on its own frame
	var r = await _staged("aether", 0.0)
	var by: Dictionary = r[1]
	assert_true(int(by["terrain_build"]["frames"]) >= 2, "the terrain is built in budgeted slices over frames")
	for stage in post:
		assert_true(by.has(stage), "stage %s marked" % stage)
	# eleven staged steps after the terrain (props, ground cover, pod, creatures, five hooks, lighting, ui):
	# with no budget each one yields a frame
	var spread := _frames_after_terrain(r[2])
	assert_true(spread >= 10, "budget 0: spread over %d frames" % spread)
	var w = r[0]
	assert_eq(w.process_mode, Node.PROCESS_MODE_INHERIT, "the world runs once loaded")
	assert_false(w.get_viewport().disable_3d, "3D draws once loaded")
	assert_true(w.get("_loading") == null, "the loading screen is gone")
	await _free(w)
	# an unlimited budget: the same stages in one frame (small stages share a frame)
	r = await _staged("aether", 1e9)
	assert_eq(_frames_after_terrain(r[2]), 0, "unlimited budget: everything after the terrain in one frame")
	await _free(r[0])
	# the default budget lies between: work goes on a fresh frame once a frame has had its share
	r = await _staged("aether", PlanetWorld_budget())
	var n := _frames_after_terrain(r[2])
	assert_true(n >= 1 and n <= spread, "default budget: %d frames (0 .. %d)" % [n, spread])
	await _free(r[0])

static func PlanetWorld_budget() -> float:
	return load("res://scripts/world/planet_world.gd").LOAD_BUDGET_MS

func test_world_identical_with_and_without_caches_and_staging() -> void:
	PropsScatter._geometry.clear()
	RiverSystem.clear_cache()
	TerrainAO.clear_cache()
	Warmup.release()
	var a = await _world("verdant", true)   # one go, every cache cold
	var sa := _snapshot(a)
	await _free(a)
	var b = await _world("verdant", false)   # staged behind the loading screen, caches cold for the UI path
	var sb := _snapshot(b)
	var save_b: Dictionary = GameState.to_dict()
	save_b.erase("saved_at")
	await _free(b)
	var c = await _world("verdant", false)   # staged again, every cache warm
	var sc := _snapshot(c)
	var save_c: Dictionary = GameState.to_dict()
	save_c.erase("saved_at")
	for k in sa:
		assert_true(sb[k] == sa[k], "staged load: same %s %s" % [k, _diff(sb[k], sa[k])])
		assert_true(sc[k] == sa[k], "cached load: same %s %s" % [k, _diff(sc[k], sa[k])])
	assert_eq(save_c, save_b, "the same save data")
	assert_eq(c.find_children("WarmupRig", "", true, false).size(), 0, "no warm-up proxy left behind")
	await _free(c)

# ------------------------------------------------------------------ warm-up
func _material_ids(w: Node) -> Dictionary:
	var out := {}
	for e in Warmup.draws(w, w.warm_context()):
		if e["mat"] != null and not e["node"].has_meta("warmup_proxy"):
			out[(e["mat"] as Material).get_instance_id()] = e["sig"]
	for k in Warmup.shared:   # made at the landing, used later (the capture dissolve's sprites)
		var r = Warmup.shared[k]
		if r is PrimitiveMesh and (r as PrimitiveMesh).material:
			out[(r as PrimitiveMesh).material.get_instance_id()] = k
	return out

## The world's draws not warmed yet in every light state.
static func _not_done(w: Node) -> Array:
	return Warmup.draws(w, w.warm_context()).filter(func(e): return not Warmup.is_done(e["sig"])).map(func(e): return str(e["node"].name))

func test_warmup_covers_tools_terminal_and_warp() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	Warmup.release()
	var w = await _world("aether", false)
	assert_true(w.warm_idle != null, "the background warm-up runs after landing")
	w.warm_idle.drain()   # (everything it would warm over the next idle frames)
	assert_eq(_not_done(w), [], "every draw of the world warmed in every light state")
	var tool_sigs := Warmup.draws(w.tools.fx, w.warm_context())
	assert_true(tool_sigs.size() >= 6, "the hidden tool effects are among them (%d)" % tool_sigs.size())
	for e in tool_sigs:
		assert_true(Warmup.is_done(e["sig"]), "tool effect %s warm" % e["node"].name)
	# the terminal: drawn behind the loading screen; the first T shows that page without rebuilding it
	var term: Node = null
	for k in w.get_children():
		if k.has_method("warm_up") and k.has_method("close_terminal"):
			term = k
	var page: Array = term._content.get_children()
	term.open("")
	assert_eq(term._content.get_children(), page, "the first open shows the page built at the landing")
	term.close_terminal()
	GameState.credits += 5
	term.open("")
	assert_true(term._content.get_children() != page, "a changed state rebuilds the page")
	term.close_terminal()
	var before := _material_ids(w)
	# first laser, scan and capture on a creature in front of the explorer
	var c: Creature = null
	for k in w.creatures:
		if not (k is Colossus) and not k.species["aggressive"] and k.species["move"] in ["ground", "static"]:
			c = k
			break
	assert_true(c != null, "a calm creature to test on")
	var fwd := Vector3(-sin(w.player.yaw), 0, -cos(w.player.yaw))
	var p: Vector3 = w.player.global_position + fwd * 7.0
	c.set_process(false)
	c.global_position = Vector3(p.x, w.hf.height_at(p.x, p.z), p.z)
	var aim: Vector3 = c.aim_point() - w.player.camera.global_position
	w.player.set_look(w.player.yaw, atan2(aim.y, Vector2(aim.x, aim.z).length()))
	for tool in ["laser", "scanner", "capture"]:
		w.tools.select(tool)
		w.tools.holding = true
		for i in 4:
			await tree.process_frame
		w.tools.holding = false
		await tree.process_frame
	for i in 20:
		if not c.is_alive():
			break
		w.tools.apply_tool_to("capture", c, 1.0)   # captured: the dissolve effect
	await tree.process_frame
	assert_false(c.is_alive(), "captured")
	var after := _material_ids(w)
	var created := []
	for id in after:
		if not before.has(id):
			created.append(after[id])
	assert_eq(created, [], "no material created on first use")
	assert_eq(_not_done(w), [], "nothing left to compile after the first laser, scan and capture")
	# the warp: warmed once in its own environment, its scene kept for the session
	assert_true(Warmup.is_drawn("warp:high"), "the warp was warmed")
	assert_true(Warmup.shared.has("res://scenes/warp.tscn"), "the warp scene is kept loaded")
	await _free(w)
	tree.set_meta("warp_target", "verdant")
	var ws = load("res://scenes/warp.tscn").instantiate()
	ws.change_scene = false
	var vp := SubViewport.new()
	tree.root.add_child(vp)
	vp.add_child(ws)
	await tree.process_frame
	# (v4.5: in every light state its lights give — they are all omni lights, so no spot-lit variant)
	var kinds := Warmup.states_of(Warmup.lights_under(ws))
	var left := Warmup.draws(ws, "warp:high").filter(func(e): return Warmup.states_left(e["sig"]).any(func(s): return s in kinds))
	assert_eq(left.map(func(e): return str(e["node"].name)), [], "every material of the warp scene is warm in every light state its lights give")
	vp.queue_free()
	tree.remove_meta("warp_target")
	await tree.process_frame
	GameState.reset()

func test_shaders_kept_between_landings() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var kept := Warmup.kept_count()
	assert_true(kept >= 10, "the landing's shaders are kept (%d)" % kept)
	var proxies := Warmup.landing_proxies
	assert_true(proxies > 0, "the first landing drew warm-up proxies (%d)" % proxies)
	await _free(w)
	var again = await _world("aether", false)
	assert_eq(Warmup.landing_proxies, 0, "landing again draws no warm-up proxy (the first drew %d)" % proxies)
	assert_true(Warmup.kept_count() >= kept, "still kept")
	await _free(again)

## T7b: behind the loading screen only what the first frame draws; the rest waits for idle frames.
## v4.5 §1: and what the explorer has at hand (the tool effects, the explorer's own), in every light state.
## v4.7 P: and what the view all round the landing spot draws (the first minute's turns compiled it in
## place) — what is out of that view still waits.
func test_loading_warms_only_the_view_from_the_landing_spot() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var draws := Warmup.draws(w, w.warm_context())
	var seen := Warmup.seen(w.player.camera, draws, w.sky.sun)
	assert_true(not seen.is_empty(), "the first frame draws something (%d)" % seen.size())
	var around := {}   # what turning on the spot brings into view (the loading screen's eight looks)
	var yaw0: float = w.player.yaw
	var steps: int = w.AROUND_STEPS
	for k in steps:
		w.player.set_look(yaw0 - TAU * k / steps, w.player.pitch)
		around.merge(Warmup.seen(w.player.camera, draws, w.sky.sun))
	w.player.set_look(yaw0, w.player.pitch)
	var lights := Warmup.lights_under(w)
	var hand := {}
	for e in Warmup.draws(w.tools.fx, w.warm_context()) + Warmup.draws(w.player, w.warm_context()):
		hand[e["sig"]] = true
	for e in draws:
		if hand.has(e["sig"]):
			assert_true(Warmup.is_done(e["sig"]), "%s (at hand) warmed behind the loading screen in every light state" % e["node"].name)
		elif seen.has(e["sig"]):
			for st in (Warmup.lit_states(seen[e["sig"]], lights) if not seen[e["sig"]].is_empty() else ["shadow"]):
				assert_true(Warmup.drawn_in(e["sig"], st), "%s (in view) warmed behind the loading screen in state '%s'" % [e["node"].name, st])
		elif not around.has(e["sig"]):
			assert_false(Warmup.is_drawn(e["sig"]), "%s (out of view all round) left for after the landing" % e["node"].name)
	assert_true(Warmup.landing_proxies < draws.size() * 4, "fewer proxies than draws × light states (%d)" % Warmup.landing_proxies)
	for item in w.warm_idle.queue:
		if item.has("e"):
			assert_eq(item["aside"], Warmup.shows_through(item["e"]), "%s: drawn aside (hidden viewport) only if it shows through the ground" % item["e"]["node"].name)
	# the warp is a machine the explorer may start any time: it comes right after the first frame's other
	# light states and what this planet draws on use, before the out-of-view world
	var warp_at := -1
	for i in w.warm_idle.queue.size():
		if w.warm_idle.queue[i].has("warp"):
			warp_at = i
	assert_true(warp_at >= 0, "the warp is queued")
	var world_sigs := {}
	for e in draws:
		world_sigs[e["sig"]] = true
	var rest_after := 0
	for i in w.warm_idle.queue.size():
		var item: Dictionary = w.warm_idle.queue[i]
		if not item.has("e"):
			continue
		var sig = item["e"]["sig"]
		var rest: bool = world_sigs.has(sig) and not hand.has(sig) and not seen.has(sig) and not around.has(sig)
		if i < warp_at:
			assert_false(rest, "%s (out of view all round, not at hand) waits until after the warp" % item["e"]["node"].name)
		elif rest:
			rest_after += 1
	assert_true(rest_after > 0, "the out-of-view world comes after the warp (%d)" % rest_after)
	# (v4.8: high quality has one light state, SteadyLights: nothing of the first frame waits)
	for e in draws:
		if seen.has(e["sig"]) and not seen[e["sig"]].is_empty():
			assert_true(Warmup.is_done(e["sig"]), "%s (in view) has nothing left for the idle frames" % e["node"].name)
	await _free(w)

## T7b: light states are warmed where lights reach, not for every draw.
func test_light_states_only_where_lights_reach() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var near := MeshInstance3D.new()
	near.mesh = BoxMesh.new()
	root.add_child(near)
	var far := MeshInstance3D.new()
	far.mesh = BoxMesh.new()
	far.position = Vector3(200, 0, 0)
	root.add_child(far)
	var omni := OmniLight3D.new()
	omni.omni_range = 10.0
	omni.position = Vector3(3, 0, 0)
	root.add_child(omni)
	var spot := SpotLight3D.new()
	spot.spot_range = 40.0
	spot.spot_angle = 20.0
	spot.position = Vector3(0, 0, 20)   # looking down -Z at the near box
	root.add_child(spot)
	await tree.process_frame
	var lights := Warmup.lights_under(root)
	assert_eq(Warmup.lit_states([near], lights), ["os"], "the near box: omni and spot")
	assert_eq(Warmup.lit_states([far], lights), [""], "the far box: no light")
	assert_eq(Warmup.lit_states([near, far], lights), ["", "os"], "both: each in its own state")
	spot.visible = false
	assert_eq(Warmup.lit_states([near], Warmup.lights_under(root)), ["o"], "a hidden light lights nothing")
	root.free()
	# at the landing: a draw no light reaches is not warmed in a lit state behind the loading screen
	Warmup.release()
	var w = await _world("aether", false, "low")
	var lit := 0
	var hand := {}   # (v4.5: what is at hand is warmed in every light state on purpose)
	for e in Warmup.draws(w.tools.fx, w.warm_context()) + Warmup.draws(w.player, w.warm_context()):
		hand[e["sig"]] = true
	for e in Warmup.draws(w, w.warm_context()):
		if Warmup.drawn_in(e["sig"], "") and not hand.has(e["sig"]):
			var states := Warmup.lit_states(e["nodes"].filter(func(n): return (n as Node3D).is_visible_in_tree()), Warmup.lights_under(w))
			for st in ["o", "s", "os"]:
				if Warmup.drawn_in(e["sig"], st):
					lit += 1
					assert_true(states.has(st), "%s warmed in '%s' only if a light there lights it so" % [e["node"].name, st])
	assert_true(lit > 0, "what the pod light lights at the landing spot is warmed lit (%d)" % lit)
	await _free(w)
	GameState.quality = "high"

## First visible frame (T10c check): a StandardMaterial3D's signature holds every flag of its shader
## key, whatever material was signed first (an unshaded one hides the lighting flags from its own
## property list: emission, normal map, rim ... then shaded materials that differ only there shared a
## signature, one was warmed and the others compiled when first drawn).
func test_signature_keeps_every_shader_key_flag() -> void:
	Warmup._key_props.clear()
	var unshaded := StandardMaterial3D.new()
	unshaded.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	Warmup.signature(unshaded)   # signed first
	var plain := StandardMaterial3D.new()
	var glow := StandardMaterial3D.new()
	glow.emission_enabled = true
	var bumpy := StandardMaterial3D.new()
	bumpy.normal_enabled = true
	bumpy.normal_texture = Warmup.placeholder_texture()
	assert_true(Warmup.signature(plain) != Warmup.signature(glow), "emission is part of the key")
	assert_true(Warmup.signature(plain) != Warmup.signature(bumpy), "a normal map is part of the key")
	assert_eq(Warmup.signature(plain), Warmup.signature(StandardMaterial3D.new()), "the same key, the same signature")
	Warmup._key_props.clear()

## First visible frame (T10c check): a light reaches a draw as the engine pairs them — its bounds (a
## cube for an omni light, the cone's box for a spot light) overlap the draw's — and only lights whose
## bounds meet the view light anything in that frame.
func test_first_frame_light_states_follow_the_engine_pairing() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var corner := MeshInstance3D.new()   # outside the omni light's sphere, inside its cube
	corner.mesh = BoxMesh.new()
	corner.position = Vector3(8, 8, 0)
	root.add_child(corner)
	var omni := OmniLight3D.new()
	omni.omni_range = 10.0
	root.add_child(omni)
	var beside := MeshInstance3D.new()   # outside the spot light's cone, inside its box
	beside.mesh = BoxMesh.new()
	beside.position = Vector3(3.4, 3.4, -25.0)
	root.add_child(beside)
	var spot := SpotLight3D.new()
	spot.spot_range = 10.0
	spot.spot_angle = 20.0
	spot.position = Vector3(0, 0, -20)   # looking down -Z
	root.add_child(spot)
	await tree.process_frame
	assert_eq(Warmup.lit_state([corner], [omni]), "o", "the omni light's cube reaches the box (the engine pairs them)")
	assert_eq(Warmup.lit_state([beside], [spot]), "s", "the spot light's box reaches the box")
	var margin := MeshInstance3D.new()   # its bounds grown by an extra cull margin (wind sway ...) reach the cube
	margin.mesh = BoxMesh.new()
	margin.position = Vector3(13, 0, 0)
	margin.extra_cull_margin = 4.0
	root.add_child(margin)
	var custom := MeshInstance3D.new()   # its set bounds reach the cube
	custom.mesh = BoxMesh.new()
	custom.position = Vector3(0, 0, 13)
	custom.custom_aabb = AABB(Vector3(-4, -4, -4), Vector3(8, 8, 8))
	root.add_child(custom)
	await tree.process_frame
	assert_eq(Warmup.lit_state([margin], [omni]), "o", "an extra cull margin counts (the engine pairs the grown bounds)")
	assert_eq(Warmup.lit_state([custom], [omni]), "o", "set bounds count")
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 300)
	cam.rotation_degrees = Vector3(0, 180, 0)   # looking +Z, away from both lights
	root.add_child(cam)
	await tree.process_frame
	assert_eq(Warmup.lights_in_view(cam, [omni, spot]), [], "lights out of the view light nothing in it")
	cam.rotation_degrees = Vector3.ZERO
	await tree.process_frame
	assert_eq(Warmup.lights_in_view(cam, [omni, spot]).size(), 2, "lights in the view do")
	root.free()

## First visible frame: the sun renders the shadows of casters inside each split's box in light space
## (open toward the sun), even beside the view where the shadow does not fall into it.
func test_first_frame_counts_the_casters_the_sun_renders() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var cam := Camera3D.new()
	cam.near = 0.05
	cam.far = 1000.0
	root.add_child(cam)
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-90, 0, 0)   # straight down
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	root.add_child(sun)
	var beside := MeshInstance3D.new()   # out of the view, its shadow straight down, also out of it
	beside.mesh = BoxMesh.new()
	beside.material_override = StandardMaterial3D.new()
	beside.position = Vector3(6, 0, -1.5)
	root.add_child(beside)
	var away := MeshInstance3D.new()   # far beside: outside every split's box
	away.mesh = BoxMesh.new()
	var m := StandardMaterial3D.new()
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	away.material_override = m
	away.position = Vector3(500, 0, -1.5)
	root.add_child(away)
	await tree.process_frame
	var seen := Warmup.seen(cam, Warmup.draws(root, "world:high"), sun)
	assert_true(seen.has(Warmup.draws(beside, "world:high")[0]["sig"]), "a caster beside the view the sun renders: its shadow pass is warmed")
	if seen.has(Warmup.draws(beside, "world:high")[0]["sig"]):
		assert_eq(seen[Warmup.draws(beside, "world:high")[0]["sig"]], [], "(shadow only)")
	assert_false(seen.has(Warmup.draws(away, "world:high")[0]["sig"]), "one outside the split boxes: not")
	sun.shadow_enabled = false
	assert_true(Warmup.seen(cam, Warmup.draws(root, "world:high"), sun).is_empty(), "no shadows: no casters")
	root.free()

## First visible frame: the ground cover's grass, pebbles and shards are placed before the loading
## screen picks what the first frame draws (they fill in around the explorer).
func test_loading_warms_the_ground_cover() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	assert_true(w.ground_cover != null and not w.ground_cover.kinds.is_empty(), "ground cover at high quality")
	for k in w.ground_cover.kinds:
		var e: Dictionary = Warmup.draws(k["node"], w.warm_context())[0]
		assert_true(Warmup.is_drawn(e["sig"]), "%s warmed behind the loading screen" % k["node"].name)
	await _free(w)

## T7b: the background warm-up waits while the game is busy, and its proxies hide under the ground.
func test_idle_warmup_waits_while_busy_and_hides() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var idle: WarmupIdle = w.warm_idle
	idle._moved_ms -= WarmupIdle.STILL_MS   # (v4.6: it waits for the explorer to stand still a while)
	assert_eq(idle._reason(), "", "idle frames: it may warm")
	w.tools.holding = true
	assert_eq(idle._reason(), "tool", "a tool in use: wait")
	w.tools.holding = false
	w.ui_open = true
	assert_eq(idle._reason(), "menu", "the terminal / pod menu open: wait")
	w.ui_open = false
	var hostile: Creature = null
	for c in w.creatures:
		if c.brain != null:
			hostile = c
			break
	if hostile != null:
		hostile.brain.state = "alert"
		assert_eq(idle._reason(), "threat", "a hostile engaging: wait")
		hostile.brain.state = "wander"
	GameState.dead = true
	assert_eq(idle._reason(), "down", "the explorer down: wait")
	GameState.dead = false
	# while a tool is held, frame after frame, nothing is drawn
	w.tools.holding = true
	var steps := idle.steps
	for i in 40:
		await tree.process_frame
	assert_eq(idle.steps, steps, "no warm-up proxy while the tool is held")
	w.tools.holding = false
	var last: int = idle.last_step_frame
	for i in 200:
		await tree.process_frame
		if idle.last_step_frame > last:
			break
	assert_true(idle.last_step_frame > last, "it goes on once the tool is let go")
	# a proxy's place: under the ground, in the camera's view
	w.player.set_look(w.player.yaw, -0.1)
	var at = idle.hidden_spot()
	assert_true(at != null, "a place under the ground in view")
	if at != null:
		var q: Vector3 = (at as Transform3D).origin
		assert_true(q.y < w.hf.height_at(q.x, q.z) - WarmupIdle.UNDER + 0.01, "under the ground (%.2f below)" % (w.hf.height_at(q.x, q.z) - q.y))
		var planes: Array = w.player.camera.get_frustum()
		var inside := true
		for pl in planes:
			inside = inside and not pl.is_point_over(q)
		assert_true(inside, "inside the camera's view (drawn, hidden by the terrain in front)")
	w.player.set_look(w.player.yaw, 1.3)   # at the sky: nowhere to hide one
	assert_true(idle.hidden_spot() == null, "looking at the sky: no proxy")
	await _free(w)

# ------------------------------------------------------------------ review B fixes (T7b)
## I1, I2: a warm-up proxy sits on a render layer of its own; the warm-up lights reach only that
## layer and the world's positional lights (made at the landing or later) never reach it — so a proxy
## compiles exactly the light state it records, and no world draw takes a variant from a warm light.
func test_proxy_lights_reach_only_proxies() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var e: Dictionary = Warmup.draws(w, w.warm_context())[0]
	var p := Warmup.proxy(e)
	assert_eq((p as VisualInstance3D).layers, Warmup.PROXY_LAYER, "a proxy is on the warm-up layer only")
	assert_eq((p as GeometryInstance3D).extra_cull_margin, 0.0, "no widened bounds")
	var rig := Node3D.new()
	Warmup._light_rig(rig)
	for l in rig.get_children():
		assert_eq((l as Light3D).light_cull_mask, Warmup.PROXY_LAYER, "%s lights the warm-up layer only" % l.name)
	rig.free()
	for l in Warmup.lights_under(w):
		assert_eq((l as Light3D).light_cull_mask & Warmup.PROXY_LAYER, 0, "the world's %s does not reach the warm-up layer" % l.name)
	var later := OmniLight3D.new()
	w.add_child(later)
	await tree.process_frame
	assert_eq(later.light_cull_mask & Warmup.PROXY_LAYER, 0, "nor does a light made after the landing")
	# next to the pod light: a proxy there is unlit, as recorded
	var pod_light: Light3D = null
	for l in Warmup.lights_under(w):
		if l is OmniLight3D and (l as OmniLight3D).omni_range >= 20.0:
			pod_light = l
	w.add_child(p)
	p.global_position = pod_light.global_position + Vector3(0, -1, 0)
	assert_eq(Warmup.lit_state([p], Warmup.lights_under(w)), "", "a proxy beside the pod light is lit by no world light")
	var near_world := MeshInstance3D.new()
	near_world.mesh = BoxMesh.new()
	w.add_child(near_world)
	var warm := Node3D.new()
	Warmup._light_rig(warm, 4.0)
	w.add_child(warm)
	warm.global_position = near_world.global_position
	assert_eq(Warmup.lit_state([near_world], Warmup.lights_under(warm)), "", "a world draw beside the warm lights is not lit by them")
	await _free(w)

## I4: draws the world makes later join the queue when they enter the tree — no look-over of the
## whole world on a timer (one costs 8-30 ms), none while the game is busy, none after it is done.
func test_idle_queues_new_draws_without_rescanning() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var idle: WarmupIdle = w.warm_idle
	idle.drain()
	var scans := Warmup.world_scans
	w.ui_open = true   # busy
	var late := MeshInstance3D.new()
	late.mesh = SphereMesh.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	m.rim_enabled = true
	late.material_override = m
	w.add_child(late)
	var steps := idle.steps
	for i in 5:
		await tree.process_frame
	assert_eq(idle.steps, steps, "nothing drawn while a menu is open")
	assert_true(idle.queue.any(func(it): return it.has("e") and it["e"]["node"] == late), "a draw made after the landing is queued")
	w.ui_open = false
	idle.drain()
	assert_true(idle.is_done(), "and warmed")
	for i in 30:
		await tree.process_frame
	assert_eq(Warmup.world_scans, scans, "the whole world is never looked over again")
	await _free(w)

## I5: what is kept for the session is the material that was drawn (its shader lives on), not
## another material of the same shader key that only sat in the list first.
func test_kept_material_is_the_drawn_one() -> void:
	Warmup.release()
	var root := Node3D.new()
	tree.root.add_child(root)
	var a := StandardMaterial3D.new()
	a.rim_enabled = true
	a.clearcoat_enabled = true
	var b := a.duplicate()
	var na := MeshInstance3D.new()   # first in the tree, never drawn
	na.mesh = SphereMesh.new()
	na.material_override = a
	root.add_child(na)
	var nb := MeshInstance3D.new()   # another vertex layout: an entry of its own
	nb.mesh = Warmup.mesh_of(Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_INDEX)
	nb.material_override = b
	root.add_child(nb)
	await tree.process_frame
	var entries := Warmup.draws(root, "world:high")
	Warmup.retain(root, entries)
	var sig := Warmup.signature(a)
	var eb: Dictionary = entries.filter(func(e): return e["mat"] == b)[0]
	var st := Warmup.stage(root, Vector3.ZERO)
	Warmup.stage_draw(st, [eb], "")
	assert_true(Warmup._kept[sig] == b, "the drawn material is kept, not the first one met")
	root.free()
	Warmup.release()

## I3: the warp's warm-up host builds its scene a part a step and its camera sees only the proxies
## (the scene's environment and lights pick the variants; its geometry is not drawn every step).
func test_warp_warm_host_sees_only_proxies() -> void:
	Warmup.release()
	GameState.reset()
	var host := Node.new()
	tree.root.add_child(host)
	var h: Array = load("res://scripts/warp.gd").warm_host(host, "warp:high")
	var w = h[1]
	assert_eq(w._cam.cull_mask, Warmup.PROXY_LAYER, "the warm-up camera sees the warm-up layer only")
	assert_true(w._ship == null, "the ship is not built in the frame the host is made")
	var builds := 0
	while w.warm_build_step():
		builds += 1
	assert_true(builds >= 5 and w._ship != null, "built a part a step (%d steps)" % builds)
	for l in w.find_children("*", "Light3D", true, false):
		if l is OmniLight3D or l is SpotLight3D:
			assert_eq((l as Light3D).light_cull_mask & Warmup.PROXY_LAYER, (Warmup.PROXY_LAYER if l.has_meta("warmup_proxy") else 0), "%s: only the warm lights reach the proxies" % l.name)
		if l is DirectionalLight3D or l.has_meta("warmup_proxy"):
			# a light on no layer the camera sees is culled with the scene: the proxies would compile
			# variants without the scene's sun (or without the warm light) that the warp never uses
			assert_true((l as Light3D).layers & w._cam.cull_mask != 0, "%s is seen by the warm-up camera (it lights the proxies)" % l.name)
	host.queue_free()
	await tree.process_frame
	Warmup.release()

## M2: a warp warm-up cut short (a warp, a quality change) keeps every material it marked drawn.
func test_interrupted_warp_warm_up_keeps_what_it_recorded() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var w = await _world("aether", false)
	var idle: WarmupIdle = w.warm_idle
	idle._warp_begin("warp:high")
	for i in 200:   # (built a part a step, then five draws, and cut short)
		idle._warp_step()
		if idle.steps >= 5:
			break
	assert_false(idle._warp.is_empty(), "cut short")
	var drawn := 0
	for e in idle._warp[2]:
		if Warmup.is_drawn(e["sig"]) and e["mat"] != null:
			drawn += 1
			assert_true(Warmup._kept.has(Warmup.signature(e["mat"])), "%s is kept" % e["node"].name)
	assert_true(drawn > 0, "the cut-short warm-up drew some (%d)" % drawn)
	await _free(w)

## I6: the title warm-up rests a second after any input and leaves at least MIN_GAP_MS between
## two warm frames.
func test_warm_pacing_rests_after_input_and_keeps_a_gap() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	pre.planet_of = func(): return "aether"
	host.add_child(pre)
	var times := []
	var last := 0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500:
		await tree.process_frame
		if pre.steps > last:
			times.append(Time.get_ticks_msec())
			last = pre.steps
	assert_true(times.size() >= 2, "it warms (%d)" % times.size())
	for i in times.size() - 1:
		assert_true(times[i + 1] - times[i] >= WarmupPre.MIN_GAP_MS - 20, "warm frames %d ms apart" % (times[i + 1] - times[i]))
	var key := InputEventMouseButton.new()
	key.pressed = true
	pre._input(key)
	var steps := pre.steps
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 800:
		await tree.process_frame
	assert_eq(pre.steps, steps, "no warm-up for a while after input")
	host.queue_free()
	await tree.process_frame
	Warmup.release()

## I6: the background warm-up too: warm frames at least MIN_GAP_MS apart, a second's rest after a
## key, a button or a touch.
func test_idle_warm_up_rests_after_input_and_keeps_a_gap() -> void:
	Warmup.release()
	var w = await _world("aether", false)
	var idle: WarmupIdle = w.warm_idle
	w.player.set_look(w.player.yaw, -0.3)   # (ground in view: a place for proxies)
	var times := []
	var last := idle.last_step_frame   # (any warm frame: a proxy, or a part of the warp scene built)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2500:
		await tree.process_frame
		if idle.last_step_frame > last:
			times.append(Time.get_ticks_msec())
			last = idle.last_step_frame
	assert_true(times.size() >= 2, "it warms (%d)" % times.size())
	for i in times.size() - 1:
		assert_true(times[i + 1] - times[i] >= WarmupIdle.MIN_GAP_MS - 20, "warm frames %d ms apart" % (times[i + 1] - times[i]))
	var key := InputEventKey.new()
	key.pressed = true
	idle._input(key)
	last = idle.last_step_frame
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 800:
		await tree.process_frame
	assert_eq(idle.last_step_frame, last, "no warm-up for a while after a key")
	await _free(w)

## M8: a long frame (a warm frame on a slow renderer) does not eat an intro still's caption time.
func test_intro_time_is_capped_per_frame() -> void:
	var intro = load("res://scenes/intro.tscn").instantiate()
	intro.standalone = true
	tree.root.add_child(intro)
	await tree.process_frame
	var t0: float = intro._t
	intro._process(2.0)
	assert_true(intro._t - t0 <= 0.11, "a 2 s frame advances the still by %.2f s" % (intro._t - t0))
	intro.queue_free()
	await tree.process_frame

## T7b: the title screen warms the recorded draws; a landing afterwards has none of them to warm.
func test_title_prewarm_leaves_the_landing_nothing_it_warmed() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var rec := Warmup.recorded("high")
	assert_true(rec.size() > 20, "a recorded draw list (%d)" % rec.size())
	for r in rec:
		var e := Warmup.entry_of(r)
		if e.is_empty() or not (e["kind"] in ["mesh", "multi", "particles"]):
			continue
		assert_eq("%s|%s|%s|f%d" % [r["sig"].get_slice("|", 0), Warmup.signature(e["mat"]), r["kind"], int(r["fmt"])], r["sig"], "the rebuilt draw has the recorded key")
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	pre.planet_of = func(): return "aether"
	host.add_child(pre)
	await tree.process_frame
	assert_true(pre.queue.size() > 0, "the title has work queued")
	var first: Dictionary = pre.queue[0]
	assert_true(first.has("r") and first["r"].get("first", {}).has("aether"), "what aether's first frame draws comes first")
	pre.drain()
	assert_true(pre.is_done(), "done")
	assert_true(Warmup.is_drawn("warp:high"), "the warp scene too")
	host.queue_free()
	await tree.process_frame
	var w = await _world("aether", false)
	assert_eq(Warmup.landing_proxies, 0, "the landing warms nothing the title warmed")
	var left := Warmup.draws(w, w.warm_context()).filter(func(e): return not Warmup.is_done(e["sig"])).map(func(e): return str(e["node"].name))
	assert_eq(left, [], "and the background warm-up has nothing left of the recorded draws")
	await _free(w)

## T7b: the title keeps answering — after a frame that warmed something it waits (never two warm frames
## in a row), and it measures its own frames before the first (the wait is measured against them).
func test_title_prewarm_leaves_frames_to_the_screen() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var host := Node.new()
	tree.root.add_child(host)
	var pre := WarmupPre.new()
	pre.planet_of = func(): return "aether"
	host.add_child(pre)
	var warmed := []
	var last := 0
	for i in 60:
		await tree.process_frame
		warmed.append(pre.steps > last)
		last = pre.steps
	assert_false(warmed.slice(0, 5).has(true), "the first frames are the screen's (%s)" % str(warmed.slice(0, 6)))
	assert_true(pre.steps > 0, "it warms (%d steps in 60 frames)" % pre.steps)
	for i in warmed.size() - 1:
		if warmed[i] and warmed[i + 1]:
			failures.append("two warm frames in a row at %d" % i)
			break
	host.queue_free()
	await tree.process_frame
	Warmup.release()

## T7b: the record (data/warm_draws.json) knows every draw of the start planets' worlds; a world that
## draws something new needs it recorded again, or the title screen cannot warm it.
func test_warm_record_covers_the_start_planets() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	expect_error("Parameter \"material\" is null")
	for q in ["high", "low"]:
		var known := {}
		for r in Warmup.recorded(q):
			known[r["sig"]] = true
		for id in ["novaterra", "aether"]:
			Warmup.release()
			var w = await _world(id, true, q)
			var missing := []
			for e in Warmup.draws(w, w.warm_context()):
				if not Warmup.recipe(e).is_empty() and not known.has(e["sig"]):
					missing.append("%s %s" % [e["node"].name, e["sig"].substr(0, 80)])
			assert_eq(missing, [], "%s (%s): every draw recorded — run: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/warm_draws.gd" % [id, q])
			await _free(w)
	GameState.quality = "high"

# ------------------------------------------------------------------ low quality
func test_low_quality_still_skips_what_it_skipped() -> void:
	Warmup.release()
	var w = await _world("verdant", false, "low")
	assert_true(w.ground_cover == null, "no ground cover on phones")
	assert_eq(w.find_children("Cover_*", "", true, false).size(), 0, "no cover multimeshes")
	assert_eq(w.find_children("PostFX", "", true, false).size(), 0, "no post-processing")
	for n in w.props.get_children():
		var nm := String(n.name)
		if nm.begins_with("alien_tree_jungle") and not nm.contains("_lod"):
			failures.append("a detailed tree tier at low quality: " + nm)
			break
	assert_eq(w.tools.fx.sparks.amount, 14, "fewer sparks")
	assert_eq(w.tools.fx.scorch_count(), 0, "no scorch yet")
	assert_eq(w.tools.fx._scorch.size(), 5, "five scorch marks at low quality")
	# the warp warm-up first (v4.3, #18: checked before it, this proved nothing)
	var idle: WarmupIdle = w.warm_idle
	idle._warp_begin("warp:low")
	var guard := 0
	while not idle._warp.is_empty() and guard < 500:
		idle._warp_step()
		guard += 1
	assert_true(Warmup.is_drawn("warp:low"), "the warp warm-up ran at low quality")
	var ship: Node = load("res://assets/models/ship/arcadia.glb").instantiate()
	var kept := Warmup._kept.values()
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		for s in (mi as MeshInstance3D).mesh.get_surface_count():
			var sm: Material = (mi as MeshInstance3D).mesh.surface_get_material(s)
			if kept.has(sm) and Warmup.holds_texture(sm):   # (a texture-less one holds no texture memory)
				failures.append("the warp ship's textured material kept on a phone: " + str(mi.name))
	ship.free()
	assert_eq(w.get_viewport().scaling_3d_scale, 0.75, "phone 3D resolution")
	await _free(w)
	GameState.quality = "high"
