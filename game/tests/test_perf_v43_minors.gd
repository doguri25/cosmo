extends "res://tests/test_case.gd"
## v4.3 T2: the deferred v4.2 minors of the shader warm-up, the render and the caches (#11, #12, #13,
## #16, #17; #18 is test_perf_v42's low-quality check, #19 a doc comment).

func _world(id: String, quality: String = "high", fast: bool = true) -> Node:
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

## #11: a phone lets the warp ship's textures go after each warp, so the warp warm-up there neither draws
## nor keeps the ship model's own (textured) materials — those steps were wasted — while the coil and
## engine materials the warp makes in code (no textures) are drawn and kept.
func test_phone_warp_warm_up_skips_the_ship_model_and_keeps_the_rest() -> void:
	Warmup.release()
	var w = await _world("aether", "low", false)
	var idle: WarmupIdle = w.warm_idle
	idle._warp_begin("warp:low")
	var guard := 0
	while not idle._warp.is_empty() and guard < 500:
		idle._warp_step()
		guard += 1
	assert_true(Warmup.is_drawn("warp:low"), "the warp warm-up ran")
	var ship: Node = load("res://assets/models/ship/arcadia.glb").instantiate()
	var textured := 0
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		for s in (mi as MeshInstance3D).mesh.get_surface_count():
			var m: Material = (mi as MeshInstance3D).mesh.surface_get_material(s)
			if m != null and Warmup.holds_texture(m):
				textured += 1
				var sig := "warp:low|%s|mesh|f%d" % [Warmup.signature(m), Warmup.mesh_format((mi as MeshInstance3D).mesh)]
				assert_false(Warmup.is_drawn(sig), "%s: the ship model's textured material is not drawn on a phone" % mi.name)
	ship.free()
	assert_true(textured > 0, "the ship model has textured materials (%d)" % textured)
	var coil := StandardMaterial3D.new()   # as Warp._build_ship makes a coil ring's
	coil.albedo_color = Color(0.05, 0.09, 0.12)
	coil.metallic = 0.6
	coil.roughness = 0.3
	coil.emission_enabled = true
	assert_true(Warmup._kept.has(Warmup.signature(coil)), "the coils' material (made in code, no texture) is kept")
	await _free(w)
	GameState.quality = "high"
	Warmup.release()

## #12: the title's warm-up follows the start planet the explorer picks, also after its first steps
## (it only rebuilt its queue within the first four).
func test_title_warm_up_follows_a_new_start_planet() -> void:
	Warmup.release()
	GameState.reset()
	GameState.quality = "high"
	var host := Node.new()
	tree.root.add_child(host)
	var chosen := ["aether"]
	var pre := WarmupPre.new()
	pre.planet_of = func(): return chosen[0]
	host.add_child(pre)
	await tree.process_frame
	pre.set_process(false)
	for i in 6:
		if pre._proxy != null:
			pre._proxy.free()
			pre._proxy = null
		pre._step()
	assert_true(pre.steps >= 5, "steps done (%d)" % pre.steps)
	chosen[0] = "novaterra"
	pre.set_process(true)
	await tree.process_frame
	await tree.process_frame
	assert_eq(pre.planet, "novaterra", "the warm-up follows the new start planet")
	var first: Dictionary = pre.queue[0] if not pre.queue.is_empty() else {}
	assert_true(first.has("r") and first["r"].get("first", {}).has("novaterra"), "its first frame's draws first")
	host.queue_free()
	await tree.process_frame
	Warmup.release()

## #13: a far-LOD model (rock, tree) collapses its vertices near the camera, so a proxy beside the
## camera drew no pixels and a software renderer built its pixel code only at the first far sight. The
## proxy draws the same shader with the LOD switch off.
func test_far_lod_proxy_draws_pixels() -> void:
	for path in ["res://shaders/rock.gdshader", "res://shaders/tree_sway.gdshader"]:
		var sh: Shader = load(path)
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("lod_mode", 2)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = BoxMesh.new()
		mm.instance_count = 1
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = m
		tree.root.add_child(mmi)
		var e: Dictionary = Warmup.draws(mmi, "world:high")[0]
		var p := Warmup.proxy(e)
		var pm := (p as GeometryInstance3D).material_override as ShaderMaterial
		assert_eq(pm.shader, sh, "%s: the same shader (the same program)" % path)
		assert_eq(int(pm.get_shader_parameter("lod_mode")), 0, "%s: the far-LOD collapse off on the proxy" % path)
		assert_eq(int(m.get_shader_parameter("lod_mode")), 2, "%s: the world's material unchanged" % path)
		p.free()
		mmi.free()

## #16: the AO disk cache keeps the latest few maps' files (and none of an older format); the river
## cache keeps the latest few entries.
func test_caches_are_pruned() -> void:
	var dir := "user://test_ao_prune"
	DirAccess.make_dir_recursive_absolute(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	for i in 30:
		var f := FileAccess.open("%s/ao%d_map%d_%08x.bin" % [dir, TerrainAO.DISK_VERSION, i, i], FileAccess.WRITE)
		f.store_32(i)
		f.close()
	var old := FileAccess.open("%s/ao0_old_00000000.bin" % dir, FileAccess.WRITE)
	old.store_32(0)
	old.close()
	var keep_dir := TerrainAO.disk_dir
	TerrainAO.disk_dir = dir
	TerrainAO.clear_cache()
	var w = await _world("aether", "low")   # computes and stores its AO grid
	TerrainAO.disk_dir = keep_dir
	var files := DirAccess.get_files_at(dir)
	assert_true(files.size() <= TerrainAO.DISK_KEEP, "AO files pruned to the latest %d (%d)" % [TerrainAO.DISK_KEEP, files.size()])
	assert_false(Array(files).has("ao0_old_00000000.bin"), "an older format's file removed")
	var rs = w.find_child("RiverSystem", true, false)
	assert_true(rs != null and rs.river != null, "a river to cache")
	RiverSystem.clear_cache()
	for i in 30:
		RiverSystem.cached_sections(rs.river, w.hf, 0.5 + i * 0.05)
	assert_true(RiverSystem._cache.size() <= RiverSystem.CACHE_KEEP, "river cache bounded (%d)" % RiverSystem._cache.size())
	await _free(w)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	TerrainAO.clear_cache()
	GameState.quality = "high"

## #17: at low quality the strata colour (a few noise lookups' worth of ALU) is worked out only where
## there is rock to colour, not on every flat pixel.
func test_low_quality_strata_only_on_rock() -> void:
	var src: String = (load("res://shaders/terrain.gdshader") as Shader).code
	var low := src.substr(src.find("// one sample: the strongest material"))
	low = low.substr(0, low.find("float dn = mix("))
	var guard := low.find("if (rock_w > 0.0)")
	assert_true(guard >= 0, "the low branch guards the rock colour")
	assert_true(guard >= 0 and low.find("strata_col(") > guard, "strata_col inside the guard")
