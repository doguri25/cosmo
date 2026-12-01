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
	for e in Warmup.draws(w):
		if e["mat"] != null and not e["node"].has_meta("warmup_proxy"):
			out[(e["mat"] as Material).get_instance_id()] = e["sig"]
	for k in Warmup.shared:   # made at the landing, used later (the capture dissolve's sprites)
		var r = Warmup.shared[k]
		if r is PrimitiveMesh and (r as PrimitiveMesh).material:
			out[(r as PrimitiveMesh).material.get_instance_id()] = k
	return out

func test_warmup_covers_tools_terminal_and_warp() -> void:
	expect_error("material_get_instance_shader_parameters")   # dummy renderer noise
	Warmup.release()
	var w = await _world("aether", false)
	assert_true(Warmup.last_proxies >= 0, "warm-up ran")
	assert_eq(Warmup.pending(Warmup.draws(w)).size(), 0, "every draw of the world was drawn behind the loading screen")
	var tool_sigs := Warmup.draws(w.tools.fx)
	assert_true(tool_sigs.size() >= 6, "the hidden tool effects are among them (%d)" % tool_sigs.size())
	for e in tool_sigs:
		assert_true(Warmup.is_drawn(e["sig"]), "tool effect %s warm" % e["node"].name)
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
	assert_eq(Warmup.pending(Warmup.draws(w)).size(), 0, "nothing left to compile after the first laser, scan and capture")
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
	var left := Warmup.pending(Warmup.draws(ws, "warp:high"))
	assert_eq(left.map(func(e): return str(e["node"].name)), [], "every material of the warp scene is warm")
	vp.queue_free()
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
	var ship: Node = load("res://assets/models/ship/arcadia.glb").instantiate()
	var kept := Warmup._kept.values()
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		for s in (mi as MeshInstance3D).mesh.get_surface_count():
			if kept.has((mi as MeshInstance3D).mesh.surface_get_material(s)):
				failures.append("the warp ship's material kept on a phone: " + str(mi.name))
	ship.free()
	assert_eq(w.get_viewport().scaling_3d_scale, 0.75, "phone 3D resolution")
	await _free(w)
	GameState.quality = "high"
