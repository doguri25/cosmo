extends "res://tests/test_case.gd"
## v4.4 §1: the warp travel camera is fixed — one chase view from the charge to the arrival, no swing
## from the side to behind, no hero orbit at the arrival and no roll (the user: "이동할 때 카메라는
## 회전이 아니라 고정으로").

func _in_viewport(sz: Vector2i, node: Node) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = sz
	tree.root.add_child(vp)
	vp.add_child(node)
	return vp

func _warp(target: String, region: String = "") -> Array:
	GameState.reset()
	GameState.quality = "high"
	GameState.current_planet = "novaterra"
	tree.set_meta("warp_target", target)
	if region != "":
		tree.set_meta("warp_region", region)
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := _in_viewport(Vector2i(640, 360), w)
	w.set_process(false)   # the test drives the clock: before the frame it was added in can run it
	await tree.process_frame
	return [w, vp]

## The camera through the whole sequence, sampled every 0.05 s: the largest turn of its view
## direction from the first frame (degrees), the largest roll (degrees) and the largest move (m).
func _camera_path(w) -> Dictionary:
	var cam: Camera3D = w._cam
	var f0 := -cam.global_transform.basis.z
	var p0 := cam.global_position
	var turn := 0.0
	var roll := 0.0
	var move := 0.0
	var t := 0.0
	var end: float = w.duration() + 0.2
	while t < end and w.loads == 0:
		w.advance(0.05)
		t += 0.05
		var b := cam.global_transform.basis
		var f := -b.z
		turn = maxf(turn, rad_to_deg(f0.angle_to(f)))
		# roll: the camera's right axis leaves the horizontal plane
		roll = maxf(roll, rad_to_deg(absf(asin(clampf(b.x.normalized().y, -1.0, 1.0)))))
		move = maxf(move, cam.global_position.distance_to(p0))
	return {"turn": turn, "roll": roll, "move": move}

func test_the_warp_camera_does_not_turn_or_roll() -> void:
	var r = await _warp("aether")
	var w = r[0]
	var c := _camera_path(w)
	print("    warp to aether: view turned %.1f°, rolled %.2f°, moved %.2f m" % [c["turn"], c["roll"], c["move"]])
	assert_true(c["turn"] < 1.0, "the view direction stays put through the warp (turned %.1f°)" % c["turn"])
	assert_true(c["roll"] < 0.2, "the camera never tilts (rolled %.2f°)" % c["roll"])
	assert_true(c["move"] < 0.05, "the camera stays at the chase view (moved %.2f m)" % c["move"])
	r[1].queue_free()
	await tree.process_frame

func test_the_short_flight_camera_is_fixed_too() -> void:
	var r = await _warp("novaterra", "harbor")
	var w = r[0]
	var c := _camera_path(w)
	print("    short flight (short=%s): view turned %.1f°, rolled %.2f°, moved %.2f m" % [w.short, c["turn"], c["roll"], c["move"]])
	assert_true(c["turn"] < 1.0 and c["roll"] < 0.2 and c["move"] < 0.05, "a short flight keeps the camera fixed as well (%s)" % c)
	r[1].queue_free()
	await tree.process_frame

## The ship's bounding box corners on screen (fraction of corners inside the viewport).
func _ship_on_screen(w, vp: SubViewport) -> float:
	var cam: Camera3D = w._cam
	var aabb := AABB()
	var first := true
	for m in w._ship.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	var inside := 0
	for i in 8:
		var s := cam.unproject_position(aabb.get_endpoint(i))
		if s.x >= 0.0 and s.x <= vp.size.x and s.y >= 0.0 and s.y <= vp.size.y:
			inside += 1
	return inside / 8.0

## A phone held upright: the fixed chase view keeps the whole ship on screen (the reviewer measured 18 %
## of the ship off the sides in the charge with a height-locked field of view).
func test_the_fixed_view_keeps_the_ship_on_a_portrait_screen() -> void:
	GameState.reset()
	var q0 := GameState.quality
	GameState.quality = "low"
	GameState.current_planet = "novaterra"
	tree.set_meta("warp_target", "aether")
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := _in_viewport(Vector2i(390, 844), w)
	await tree.process_frame
	w.set_process(false)
	var worst := 1.0
	var t := 0.0
	while t < w.duration() - 0.1:
		w.advance(0.1)
		t += 0.1
		worst = minf(worst, _ship_on_screen(w, vp))
	print("    portrait 390x844: worst share of the ship's box corners on screen %.2f" % worst)
	assert_eq(worst, 1.0, "the whole ship stays on an upright phone screen through the warp")
	vp.queue_free()
	await tree.process_frame
	GameState.quality = q0   # the next test file must not inherit low quality

## The warp screen on an upright phone: the cards stay off the ship and the skip button stays on screen
## (bug hunt: the two cards stacked over the middle hid the ship, and the bottom row pushed the skip
## button past the right edge).
func test_the_warp_screen_fits_an_upright_phone() -> void:
	GameState.reset()
	var q0 := GameState.quality
	GameState.quality = "low"
	GameState.current_planet = "novaterra"
	tree.set_meta("warp_target", "aether")
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	var vp := _in_viewport(Vector2i(390, 844), w)
	await tree.process_frame
	w.set_process(false)
	var screen := Rect2(Vector2.ZERO, Vector2(vp.size))
	for t in [0.5, 2.0, w.duration() - 0.3]:
		w.advance(t - w._t)
		await tree.process_frame
		await tree.process_frame
		var ship_at: Vector2 = w._cam.unproject_position(w._ship.global_position)
		for card in [w._route_card, w._info_card]:
			assert_false((card as Control).get_global_rect().has_point(ship_at), "at %.1f s a card covers the ship (%s, ship at %s)" % [t, (card as Control).get_global_rect(), ship_at])
		var skip: Button = null
		for b in w.ui.find_children("*", "Button", true, false):
			if (b as Button).text.begins_with("건너뛰기"):
				skip = b
		assert_true(skip != null and screen.encloses(skip.get_global_rect()), "at %.1f s the skip button is on screen (%s)" % [t, skip.get_global_rect() if skip else "none"])
	vp.queue_free()
	await tree.process_frame
	GameState.quality = q0   # the next test file must not inherit low quality
