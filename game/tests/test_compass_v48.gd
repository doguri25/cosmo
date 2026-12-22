extends "res://tests/test_case.gd"
## v4.8: the heading strip draws nothing through anything else ("000°" read as "odo°" with a tick in
## it): ticks and letters keep off the number and inside the frame, the goal's plate cuts no letter in
## half and keeps off the one under the pointer where it can (on a short strip the number gives way).

const StubWorld = preload("res://tests/stub_ui_world.gd")
const Compass = preload("res://scripts/ui/compass.gd")

func _strip(w: float, px: int, goal_deg: float = INF, dist: float = 108.0) -> Array:
	var world := StubWorld.new()
	tree.root.add_child(world)
	var c := Compass.new()
	c.world = world
	c.text_px = px
	c.size = Vector2(w, 34)
	world.add_child(c)
	if goal_deg != INF:
		c.goal = {"name": "정비소", "pos": Vector3(sin(deg_to_rad(goal_deg)), 0, -cos(deg_to_rad(goal_deg))) * dist}
	return [world, c]

func _meet(a: Rect2, b: Rect2) -> bool:
	return a.position.x < b.end.x and b.position.x < a.end.x

func test_ticks_and_letters_keep_off_the_number_and_the_frame() -> void:
	for size in [[300.0, 22], [360.0, 16], [420.0, 26]]:
		var got := _strip(size[0], size[1])
		for heading in range(0, 360, 5):
			var l: Dictionary = got[1].layout(float(heading))
			var tag := "%s at %d°" % [str(size), heading]
			for r in l["ticks"] + l["letters"].map(func(x): return x[1]):
				assert_false(_meet(r, l["number"]), "%s: %s clear of the number %s" % [tag, r, l["number"]])
				assert_true(r.position.x >= 6.0 and r.end.x <= size[0] - 6.0, "%s: %s inside the frame" % [tag, r])
			assert_true(l["ticks"].size() >= 4, "%s: still a scale (%d ticks)" % [tag, l["ticks"].size()])
		got[0].free()

func test_the_goal_cuts_no_letter_and_leaves_the_one_under_the_pointer() -> void:
	for size in [[300.0, 22], [360.0, 16]]:
		for deg in range(-180, 180, 5):
			var got := _strip(size[0], size[1], float(deg))
			var l: Dictionary = got[1].layout(0.0)
			var plate: Rect2 = l["goal"]["plate"]
			var tag := "%s, goal at %d°" % [str(size), deg]
			for x in l["letters"]:
				assert_false(_meet(x[1], plate), "%s: %s is not cut" % [tag, x[0]])
			assert_true(plate.position.x >= 2.0 and plate.end.x <= size[0] - 2.0, "%s: the plate inside the frame (%s)" % [tag, plate])
			if absi(deg) == 15 or absi(deg) > 60:
				assert_true(l["letters"].any(func(x): return x[0] == "N"), "%s: the N under the pointer is whole" % tag)
			assert_false(l["number"].has_area() and _meet(plate, l["number"]), "%s: the number is whole or left out" % tag)
			if absi(deg) <= 5:
				assert_true(l["number"].has_area(), "%s: the number is there" % tag)
			got[0].free()
