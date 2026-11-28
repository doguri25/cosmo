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

# R2: on screens wider than 16:9 the science card stays centred in the free space
func test_wide_cards_centred_in_free_space() -> void:
	for sz in [Vector2i(1600, 720), Vector2i(1280, 720)]:
		var hud = load("res://scripts/ui/hud.gd").new()
		var vp := _in_viewport(sz, hud)
		await tree.process_frame
		hud.apply_layout(Vector2(sz))
		await tree.process_frame
		var left: float = HUD.LEFT_W + 12.0
		var right: float = sz.x - 16.0 - HUD.TOAST_W - 12.0
		var r: Rect2 = hud.science_card.get_global_rect()
		assert_true(r.end.x <= right + 1.0, "%s card ends left of the toast column" % sz)
		assert_true(absf(r.get_center().x - (left + right) * 0.5) < 2.0, "%s card centred between the left panel and the toasts (%.0f vs %.0f)" % [sz, r.get_center().x, (left + right) * 0.5])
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
		GameState.owned["warp_mk2"] = mk2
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
		assert_near(at.get("warp_jump", -1.0), w._charge, 0.01, "jump sound when the jump starts (mk2 %s)" % mk2)
		assert_near(at.get("warp_arrive", -1.0), w._dur - w._arrive, 0.01, "arrival sound when the arrival starts (mk2 %s)" % mk2)
		vp.queue_free()
		await tree.process_frame
	Audio._pending.clear()
	GameState.reset()
