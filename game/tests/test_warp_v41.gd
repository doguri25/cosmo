extends "res://tests/test_case.gd"
## v4.1 §6: the warp ship (an original model with named parts) and its three-phase effects —
## coils lighting in sequence, arcs and the bubble (high quality, full warp only), the shockwave at
## the jump, retro thrusters on arrival, the low-intensity short flight.

const SHIP := "res://assets/models/ship/arcadia.glb"

func _warp(target: String, from: String = "novaterra", quality: String = "high", region: String = "main") -> Array:
	GameState.reset()
	GameState.quality = quality
	GameState.current_planet = from
	GameState.current_region = "main"
	tree.set_meta("warp_target", target)
	tree.set_meta("warp_region", region)
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	tree.root.add_child(vp)
	vp.add_child(w)
	w.set_process(false)   # the test drives the clock: before the frame it was added in can run it
	await tree.process_frame
	return [w, vp]

func _done(r: Array) -> void:
	r[1].queue_free()
	await tree.process_frame
	tree.remove_meta("warp_region")
	GameState.reset()

func test_ship_has_its_named_parts() -> void:
	var r = await _warp("aether")
	var w = r[0]
	for part in ["Hull", "Canopy", "Engine_L", "Engine_R", "CoilRing_0", "CoilRing_1", "CoilRing_2", "CoilRing_3"]:
		assert_true(w.ship_part(part) is MeshInstance3D, "ship part %s" % part)
	var thrusters := 0
	var navs := []
	for n in w._ship.find_children("*", "MeshInstance3D", true, false):
		if String(n.name).begins_with("Thruster_"):
			thrusters += 1
		if String(n.name).begins_with("NavLight_"):
			navs.append(String(n.name))
	assert_eq(thrusters, 4, "four manoeuvring thrusters")
	assert_true(navs.has("NavLight_Port") and navs.has("NavLight_Starboard"), "red and green nav lights")
	assert_true(navs.any(func(n): return n.contains("Strobe")), "white strobes")
	assert_true(w.coils.size() >= 4, "several coil rings")
	# coil rings are numbered from the tail (+Z in the warp) to the nose (-Z)
	for i in w.coils.size() - 1:
		assert_true(w.coils[i].global_position.z > w.coils[i + 1].global_position.z, "CoilRing_%d behind CoilRing_%d" % [i, i + 1])
	var ab: AABB = w.ship_part("Hull").get_aabb()
	assert_true(ab.size.z > 20.0 and ab.size.z < 28.0, "about 24 m long (%.1f m)" % ab.size.z)
	await _done(r)

func test_coils_light_up_one_after_another() -> void:
	var r = await _warp("aether")
	var w = r[0]
	var seen := []
	var steps := 10
	for i in steps:
		w.advance(w.charge_time() / steps * 0.999)
		seen.append(w.lit_coils())
	for i in seen.size() - 1:
		assert_true(seen[i + 1] >= seen[i], "lit coils never drop during the charge (%s)" % str(seen))
	assert_true(seen[0] < seen[-1], "more coils light as the charge goes on (%s)" % str(seen))
	assert_eq(seen[-1], w.coils.size(), "all coils lit at the end of the charge")
	assert_true(seen.slice(1, -1).any(func(n): return n > 0 and n < w.coils.size()), "they light in sequence, not all at once")
	await _done(r)

func test_arcs_and_bubble_on_high_quality_only() -> void:
	var r = await _warp("aether")
	var w = r[0]
	assert_true(w.arcs != null and w.arcs.is_inside_tree(), "electric arcs on high quality")
	assert_true(w.bubble != null and w.bubble.is_inside_tree(), "warp bubble on high quality")
	assert_true(w.trails.size() >= 2, "engine trails on high quality")
	w.advance(w.charge_time() * 0.8)
	assert_true(w.bubble.visible, "the bubble forms during the charge")
	assert_true(w.arcs.mesh.get_surface_count() > 0, "arcs are drawn during the charge")
	await _done(r)
	r = await _warp("aether", "novaterra", "low")
	w = r[0]
	assert_eq(w.arcs, null, "no arcs on low quality")
	assert_eq(w.bubble, null, "no bubble on low quality")
	assert_eq(w.trails.size(), 0, "no engine trails on low quality")
	w.advance(w.charge_time() * 0.8)
	assert_true(w.lit_coils() > 0, "coils still light on low quality")
	assert_true(w._intake.amount < 60, "fewer intake particles on low quality")
	await _done(r)

func test_short_flight_is_gentle() -> void:
	var r = await _warp("aether", "aether", "high", "highland")
	var w = r[0]
	assert_true(w.short, "same planet: a short flight")
	assert_eq(w.arcs, null, "no arcs on a short flight")
	assert_eq(w.bubble, null, "no bubble on a short flight")
	w.advance(w.charge_time() * 0.999)
	assert_true(w.lit_coils() > 0 and w.lit_coils() < w.coils.size(), "only some coils light (%d)" % w.lit_coils())
	assert_true(w.ship_part("Hull") != null, "the same ship")
	await _done(r)

func test_shockwave_fires_once_at_the_jump() -> void:
	var r = await _warp("aether")
	var w = r[0]
	w.advance(w.charge_time() - 0.01)
	assert_eq(w.shock_count, 0, "no shockwave while charging")
	w.advance(0.03)
	assert_eq(w.phase(), "jump", "jumping")
	assert_eq(w.shock_count, 1, "the shockwave fires as the jump starts")
	assert_true(w._flash.color.a > 0.5, "with a blinding flash")
	assert_true(w._shock[0][0].visible, "the ring is on screen")
	for i in 5:
		w.advance(0.2)
	assert_eq(w.shock_count, 1, "only once")
	assert_false(w._shock[0][0].visible and w.phase() == "jump", "the ring is gone later in the jump")
	await _done(r)

## v4.5: the full suite failed this file twice on a busy machine: the helper's first frame ran the
## warp's clock (up to 0.1 s) before the test took it over, so "just before the jump" was past it.
func test_shockwave_timing_survives_a_slow_first_frame() -> void:
	# the frame the warp is added in runs its _process once; on a loaded machine that frame is long
	# (the warp caps a step at 0.1 s). A huge time scale makes the next frame's delta that long.
	Engine.time_scale = 100000.0
	await tree.process_frame
	var r = await _warp("aether")
	Engine.time_scale = 1.0
	var w = r[0]
	w.advance(w.charge_time() - 0.01)
	assert_eq(w.shock_count, 0, "no shockwave while charging, however long the first frame took")
	w.advance(0.03)
	assert_eq(w.shock_count, 1, "the shockwave fires as the jump starts")
	await _done(r)

func test_retro_thrusters_fire_on_arrival() -> void:
	var r = await _warp("aether")
	var w = r[0]
	w.advance(w.charge_time() * 0.5)
	assert_false(w.retro_on(), "no retro thrust while charging")
	w.advance(w.charge_time())
	assert_eq(w.phase(), "jump", "jumping")
	assert_false(w.retro_on(), "no retro thrust in the tunnel")
	w.advance(w.duration() - w.arrival_time() - w._t + w.arrival_time() * 0.35)
	assert_eq(w.phase(), "arrival", "arriving")
	assert_true(w.retro_on(), "retro thrusters brake the ship on arrival")
	assert_true(w._thrusters.size() == 4 and w._thrusters.all(func(th): return th["plume"].visible), "all four thrusters fire")
	await _done(r)

func test_skip_still_loads_once_with_the_new_effects() -> void:
	var r = await _warp("verdant", "aether")
	var w = r[0]
	w.advance(0.3)
	w.skip()
	assert_eq(w.phase(), "arrival", "skip jumps to the arrival")
	assert_eq(w.shock_count, 0, "no jump shockwave when the jump was skipped")
	for i in 8:
		w.advance(0.1)
	assert_eq(w.loads, 1, "lands once")
	await _done(r)

func test_old_ship_is_no_longer_loaded() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/warp.gd")
	assert_false(src.contains("cruiser_core"), "warp.gd no longer names the old ship")
	assert_true(src.contains(SHIP), "warp.gd loads the new ship")
	var r = await _warp("aether")
	var w = r[0]
	assert_eq(w._ship.scene_file_path, SHIP, "the warp shows arcadia.glb")
	await _done(r)

# final review (Important): the ship's 2048² lossless textures held ~64 MB of video memory for the
# whole session on every quality — they are VRAM-compressed (emission and ORM at 1024), and phones
# (low quality) do not keep the ship loaded between warps
func test_ship_textures_are_compressed_and_small() -> void:
	var total := 0
	for part in ["albedo", "orm", "normal", "emission"]:
		var tex: Texture2D = load("res://assets/models/ship/arcadia_%s.png" % part)
		var img := tex.get_image()
		assert_true(img.is_compressed(), "%s is VRAM-compressed (format %d)" % [part, img.get_format()])
		if part in ["orm", "emission"]:
			assert_true(tex.get_width() <= 1024, "%s is at most 1024² (%d)" % [part, tex.get_width()])
		total += img.get_data_size()
	assert_true(total <= 16 * 1024 * 1024, "the ship's textures fit in 16 MB with mips (%.1f MB)" % (total / 1048576.0))

func test_low_quality_does_not_keep_the_ship_loaded() -> void:
	Engine.remove_meta("warp_ship_scene") if Engine.has_meta("warp_ship_scene") else null
	var r = await _warp("aether", "novaterra", "low")
	assert_false(Engine.has_meta("warp_ship_scene"), "phones load the ship for the warp and let it go after")
	await _done(r)
	r = await _warp("aether", "novaterra", "high")
	assert_true(Engine.has_meta("warp_ship_scene"), "high quality keeps it for the next warp")
	await _done(r)
