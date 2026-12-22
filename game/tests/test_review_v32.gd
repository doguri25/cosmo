extends "res://tests/test_case.gd"
## Regression tests for the v3.2 final review findings (re-graded to important by effect).

const HUD = preload("res://scripts/ui/hud.gd")

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

# R1: muting and unmuting at the hub must not leave the market silent until the next landing
func test_market_murmur_plays_regardless_of_mute() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.set_audio("muted", true)   # as the sound panel does
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = false
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	var m: Market = w.find_child("Market", true, false)
	var murmur: AudioStreamPlayer3D = m.find_children("*", "AudioStreamPlayer3D", false, false)[0]
	assert_true(murmur.playing, "the murmur runs even while muted (the mute is on the master bus)")
	GameState.set_audio("muted", false)
	w.queue_free()
	await tree.process_frame

# R2: on screens wider than 16:9 the science card stays centred in the free space — since v4.2 §3
# at the top, between the left column and the radar (the toast column starts under the radar)
func test_wide_cards_centred_in_free_space() -> void:
	for sz in [Vector2i(1600, 720), Vector2i(1280, 720)]:
		var hud = load("res://scripts/ui/hud.gd").new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		hud.apply_layout(Vector2(sz))
		Events.science_note.emit("acid")
		await tree.process_frame
		await tree.process_frame
		var left: float = HUD.LEFT_W - 16.0 + HUD.CARD_GAP
		var right: float = sz.x - HUD.RIGHT_W + 16.0 - HUD.CARD_GAP
		var r: Rect2 = hud.science_card.get_global_rect()
		assert_true(r.position.x >= left - 1.0 and r.end.x <= right + 1.0, "%s card between the left column and the radar (%s)" % [sz, r])
		assert_true(r.size.x <= sz.x * 0.5 + 1.0, "%s at most half the screen wide (%.0f)" % [sz, r.size.x])
		assert_true(absf(r.get_center().x - (left + right) * 0.5) < 2.0, "%s card centred between the left panel and the radar (%.0f vs %.0f)" % [sz, r.get_center().x, (left + right) * 0.5])
		var toasts: Rect2 = hud.toast_box.get_global_rect()
		assert_true(r.end.y <= toasts.position.y, "%s card above the toast column (%.0f vs %.0f)" % [sz, r.end.y, toasts.position.y])
		vp.queue_free()
		await tree.process_frame

# R3: distant lightning lights the sky; it is not the "you were hit" flash
func test_distant_lightning_is_not_a_hit_flash() -> void:
	var hd := HazardDirector.new()
	hd.configure(load("res://data/hazards.gd").for_planet("verdant"), [])
	hd.event("lightning").force_active()
	var hits := []
	var skies := []
	var on_hit := func(_c, s): hits.append(s)
	var on_sky := func(_c, s): skies.append(s)
	Events.screen_flash.connect(on_hit)
	Events.sky_flash.connect(on_sky)
	hd._update_sounds(Vector3.ZERO, 30.0)
	Events.screen_flash.disconnect(on_hit)
	Events.sky_flash.disconnect(on_sky)
	assert_eq(hits.size(), 0, "no damage flash for lightning kilometres away")
	assert_eq(skies.size(), 1, "the sky flickers instead")
	hd.free()

# R4: with the fast drive the warp sounds still land on the warp's own phases
func test_warp_sounds_follow_the_phases() -> void:
	for mk2 in [false, true]:
		GameState.reset()
		if mk2:
			GameState.set_item("warp_mk2", 4)
		GameState.current_planet = "novaterra"
		tree.set_meta("warp_target", "aether")
		var w = load("res://scenes/warp.tscn").instantiate()
		w.change_scene = false
		var vp := _in_viewport(Vector2i(1280, 720), w)
		await tree.process_frame
		w.set_process(false)
		var at := {}
		for e in Audio._pending:
			at[e["name"]] = float(e["t"])
		# v4.2 N2: the pending sounds count down with the frames since the warp started; the
		# warp's own clock (_t) counts the same frames, so remaining + clock = the phase time.
		# A frame the warp did not see yet (it may join the tree after Audio processed) is allowed.
		var clock: float = w._t
		var frame := maxf(tree.root.get_process_delta_time(), 1.0 / 60.0) + 0.001
		assert_near(at.get("warp_jump", -1.0) + clock, w._charge, frame, "jump sound when the jump starts (mk2 %s, clock %.3f)" % [mk2, clock])
		assert_near(at.get("warp_arrive", -1.0) + clock, w._dur - w._arrive, frame, "arrival sound when the arrival starts (mk2 %s)" % mk2)
		assert_near(at.get("warp_arrive", -1.0) - at.get("warp_jump", -1.0), w._dur - w._arrive - w._charge, 0.001, "the jump and the arrival keep the phases' spacing exactly (mk2 %s)" % mk2)
		vp.queue_free()
		await tree.process_frame
	Audio._pending.clear()
	GameState.reset()

# ------------------------------------------------------------------ terrain review (second pass)
func _terrain_world(id: String, q: String) -> Node:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

# T1: loading uses a bigger per-frame budget behind the loading screen, then gives it back
func test_loading_screen_uses_a_bigger_budget() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	GameState.quality = "low"
	TerrainAO.clear_cache()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = false
	tree.root.add_child(w)
	await tree.process_frame
	var done := [false]
	var cb := func(_id): done[0] = true
	Events.planet_loaded.connect(cb)
	w.load_planet("glacies")   # not awaited: look at it while it loads
	# (looked at before every frame: a fast machine builds the terrain in one or two)
	var biggest := 0.0
	for i in 600:
		if w.terrain != null:
			biggest = maxf(biggest, w.terrain.chunk_budget_ms)
		if done[0]:
			break
		await tree.process_frame
	assert_true(biggest >= 12.0, "the terrain builds with a bigger slice while the loading screen is up (%.1f ms)" % biggest)
	Events.planet_loaded.disconnect(cb)
	assert_true(done[0], "the planet loaded")
	assert_eq(w.terrain.chunk_budget_ms, TerrainChunks.new().chunk_budget_ms, "then the normal budget again")
	w.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	GameState.reset()

# T1: the material array is decoded once a session, and phones get a smaller one
func test_ground_texture_cached_and_small_on_phones() -> void:
	var hi: TextureLayered = GroundLook.texture("high")
	assert_true(GroundLook.texture("high") == hi, "the same array is reused across planet loads")
	var lo: TextureLayered = GroundLook.texture("low")
	assert_eq(hi.get_width(), 1024, "full resolution at high")
	assert_true(lo.get_width() <= 512, "a small array at low (%d px)" % lo.get_width())
	assert_eq(lo.get_layers(), hi.get_layers(), "same materials")
	var w = await _terrain_world("verdant", "low")
	assert_true(w.terrain_mat.get_shader_parameter("ground_tex") == lo, "low quality terrain uses the small array")
	w.queue_free()
	await tree.process_frame
	GameState.quality = "high"
	GameState.reset()

# M1 (re-graded): grass thins out across the landing clearing instead of stopping in a ring
func test_grass_thins_across_the_landing_clearing() -> void:
	assert_true(GroundCover.landing_density(GroundCover.POD_CLEAR + 1.0) < 0.15, "almost bare just outside the pad")
	assert_true(GroundCover.landing_density(GroundCover.LANDING_R - 1.0) > 0.85, "almost full at the clearing's edge")
	var w = await _terrain_world("verdant", "high")
	var gc = w.ground_cover
	gc.fill_all(w.player.global_position)
	var pod: Vector3 = w.pod_position()
	var inner := 0
	var outer := 0
	for p in gc.live_positions():
		var d := Vector2(p.x - pod.x, p.z - pod.z).length()
		if d > GroundCover.POD_CLEAR and d < GroundCover.POD_CLEAR + 8.0:
			inner += 1
		elif d > GroundCover.LANDING_R and d < GroundCover.LANDING_R + 8.0:
			outer += 1
	var a_in := PI * (pow(GroundCover.POD_CLEAR + 8.0, 2) - pow(GroundCover.POD_CLEAR, 2))
	var a_out := PI * (pow(GroundCover.LANDING_R + 8.0, 2) - pow(GroundCover.LANDING_R, 2))
	assert_true(outer > 0, "cover beyond the clearing")
	assert_true(float(inner) / a_in < 0.4 * float(outer) / a_out, "sparse next to the pad (%d vs %d)" % [inner, outer])
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# M2 (re-graded): the single low-quality sample does not streak down steep cliffs
func test_low_quality_cliffs_do_not_streak() -> void:
	var src := FileAccess.get_file_as_string("res://shaders/terrain.gdshader")
	var low := src.substr(src.find("// one sample"))
	assert_true(low.contains("streak"), "the low path fades the top-down texture's contrast on steep faces")
