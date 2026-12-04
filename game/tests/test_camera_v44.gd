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
	await tree.process_frame
	w.set_process(false)   # the test drives the clock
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
