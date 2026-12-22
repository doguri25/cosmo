extends "res://tests/test_case.gd"
## v4.9 B: the words over the market's people. On phones the picture of the jobs ships at half its size
## and four words were drawn on every plate; and plates, vendors' names and what vendors say lay over
## one another.

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

# ------------------------------------------------------------------ the picture at any size
## A shader may ask a texture's size to pick a mip level or to measure a texel, never to turn the pixels
## of the picture as it was painted into UVs: the phone pack ships large pictures at half their size.
func test_no_shader_takes_the_shipped_size_for_the_painted_one() -> void:
	var allowed := {"tree_sway.gdshaderinc": "a leaf's texels on the screen (its cut-out)", "sky.gdshader": "the mip level of a planet's picture"}
	for f in DirAccess.get_files_at("res://shaders"):
		if f.get_extension() in ["gdshader", "gdshaderinc"] and FileAccess.get_file_as_string("res://shaders/" + f).contains("textureSize"):
			assert_true(allowed.has(f), "%s asks for a texture's size: see that it holds when the phone pack halves the picture, then add it here" % f)

func test_a_plate_finds_its_word_by_the_share_of_the_picture() -> void:
	var j := CrowdJobs.new()
	j.setup(Rect2(-10, -10, 20, 20), 0.0)
	var m: ShaderMaterial = j.multimesh.mesh.surface_get_material(0)
	var sheet = m.get_shader_parameter("sheet")
	var img: Image = (load(CrowdJobs.PICTURE) as Texture2D).get_image()
	assert_eq(sheet, Vector2(img.get_size()), "the picture as it was painted, whatever ships")
	j.free()

# ------------------------------------------------------------------ one over another
func test_of_two_that_overlap_the_first_stays() -> void:
	var a := Rect2(0, 0, 1, 0.2)
	assert_eq(CrowdJobs.keep_apart([a, Rect2(0.9, 0.1, 1, 0.2), Rect2(1.8, 0, 0.5, 0.2)]), [true, false, true], "what is dropped hides nobody")
	assert_eq(CrowdJobs.keep_apart([a, Rect2(1.05, 0, 1, 0.2)]), [true, true], "side by side: both")
	assert_eq(CrowdJobs.keep_apart([]), [], "nobody")

func _people(at: Array) -> Array:
	return at.map(func(p): return {"view": true, "cam": (p as Vector3).length(), "xf": Transform3D(Basis(), p), "type": "colonist", "job": "로봇 정비사"})

func test_who_stands_behind_another_has_no_plate_over_theirs() -> void:
	var j := CrowdJobs.new()
	j.setup(Rect2(-10, -10, 20, 20), 0.0)
	var rigs := {"colonist": {"top": 1.8}}
	var eye := Transform3D(Basis(), Vector3(0, 1.6, 0))
	var people := _people([Vector3(0, 0, -4), Vector3(0.1, 0, -6), Vector3(4, 0, -6), Vector3(0, 0, 5)])
	j.choose(people, eye.origin, rigs, eye)
	var who := j.shown.map(func(s): return s["who"])
	who.sort()
	assert_true(0 in who and 2 in who, "the nearest, and who stands apart (%s)" % [who])
	assert_true(not 1 in who, "not the one right behind")
	assert_eq(j.multimesh.visible_instance_count, j.shown.size(), "only these are drawn")
	# two about as near: the one that is shown stays while they pass each other
	people = _people([Vector3(0, 0, -5), Vector3(0.1, 0, -5.2)])
	j.choose(people, eye.origin, rigs, eye)
	assert_eq(j.shown.map(func(s): return s["who"]), [0], "the nearer")
	people = _people([Vector3(0, 0, -5.2), Vector3(0.1, 0, -5)])
	j.choose(people, eye.origin, rigs, eye)
	assert_eq(j.shown.map(func(s): return s["who"]), [0], "no flicker from one to the other")
	people = _people([Vector3(0, 0, -7), Vector3(0.1, 0, -5)])
	j.choose(people, eye.origin, rigs, eye)
	assert_eq(j.shown.map(func(s): return s["who"]), [1], "but clearly farther gives way")
	j.free()

## What is behind the camera was "nowhere": an empty rectangle in the middle of the screen. A vendor close
## behind the explorer hid the word of whoever they looked at.
func test_who_stands_behind_the_explorer_hides_nobody() -> void:
	var j := CrowdJobs.new()
	j.setup(Rect2(-10, -10, 20, 20), 0.0)
	var eye := Transform3D(Basis(), Vector3(0, 1.6, 0))
	j.fix(Vector3(0, 2.2, 3), "로봇 정비사")
	j.fix(Vector3(1, 2.2, 4), "로봇 정비사")
	for up in [1.2, 1.4, 1.6, 1.8]:   # (the word lies over the middle of the screen in one of them)
		j.choose(_people([Vector3(0, up - 2.0, -8)]), eye.origin, {"colonist": {"top": 1.8}}, eye)
		assert_true(j.shown.any(func(s): return s["who"] == 0), "who is looked at is named (%.1f m)" % up)
	j.free()

func test_a_vendors_words_give_way_to_a_nearer_plate_and_come_back() -> void:
	var j := CrowdJobs.new()
	var root := Node3D.new()
	tree.root.add_child(root)
	root.add_child(j)
	j.setup(Rect2(-10, -10, 20, 20), 0.0)
	var name_tag := ModelLib.label3d("하나 · 쌍성 향신료", 30)
	root.add_child(name_tag)
	name_tag.position = Vector3(0, 2.3, -10)
	j.signs.append(name_tag)
	var rigs := {"colonist": {"top": 1.8}}
	var eye := Transform3D(Basis(), Vector3(0, 1.6, 0))
	j.choose(_people([Vector3(0, 0, -4)]), eye.origin, rigs, eye)
	assert_true(not name_tag.visible, "behind a nearer person's plate")
	j.choose(_people([Vector3(-6, 0, -4)]), eye.origin, rigs, eye)
	assert_true(name_tag.visible, "free again")
	root.queue_free()

func test_the_market_hands_over_its_words() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.run_seed = 1234
	GameState.quality = "low"
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra", "main")
	var m: Market = w.find_child("Market", true, false)
	var c: Crowd = w.find_child("Crowd", true, false)
	for v in m.vendors:
		assert_true(v["tag"] in c.jobs.signs and v["label"] in c.jobs.signs, "%s's name and words" % v["data"][0])
		var name_top: float = v["tag"].position.y + Legible.size_of(v["tag"]).y * 0.5
		assert_true(v["label"].position.y >= name_top, "%s's words begin above the name (%.2f, %.2f)" % [v["data"][0], v["label"].position.y, name_top])
		assert_eq(v["label"].vertical_alignment, VERTICAL_ALIGNMENT_BOTTOM, "and grow upwards")
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ the pod's name
## A run starts in front of the pod, looking at it: its name hung 9 m up, behind the HUD's top row, and
## only its last words were to be seen ("/ 워프 / 지역 이동"). Near the pod the prompt says it all.
func test_the_pods_name_shows_from_where_it_is_clear_of_the_hud() -> void:
	var w = preload("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await w.load_planet("novaterra")
	var tag: Label3D = null
	for l in w.find_children("*", "Label3D", true, false):
		if (l as Label3D).text == "탐사정":
			tag = l
	assert_true(tag != null, "the pod has a name")
	var from: Vector3 = w.spawn_point()
	assert_true(tag.visibility_range_begin > Vector2(from.x - tag.position.x, from.z - tag.position.z).length() + 1.0, "not over the start")
	var was := tree.root.size
	await tree.process_frame
	tree.root.size = Vector2i(1280, 720)   # (headless: a window of 64 x 64, again after each frame)
	Legible.fit_all(tree)
	var ends := tag.visibility_range_end
	tree.root.size = was   # (RenderBudget fits them again)
	assert_true(tag.visibility_range_begin < 40.0 and ends > 55.0, "from afar it shows the way back (to %.0f m)" % ends)
	assert_true(Legible.reach(tag.font_size * tag.pixel_size, 766.0) > tag.visibility_range_begin + 30.0, "on the slowest phone too")
	w.free()

# ------------------------------------------------------------------ words that can be read
## A phone's 3D is drawn at a part of the screen's resolution: far signs were smears of three pixels a letter.
func _sign(vp: SubViewport, size: int, ends: float) -> Label3D:
	var l := ModelLib.label3d("정비소", size)
	vp.add_child(l)
	l.visibility_range_end = ends   # (some makers set it after they add it)
	return l

func test_words_too_small_to_read_are_not_drawn() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(880, 1788)
	vp.scaling_3d_scale = 0.4367   # the governor's floor: 300 000 pixels
	tree.root.add_child(vp)
	var a := _sign(vp, 40, 60.0)
	var b := _sign(vp, 40, 12.0)
	var c := _sign(vp, 40, 0.0)
	await tree.process_frame
	await tree.process_frame
	var far := a.visibility_range_end
	assert_near(far, 0.4 * 781.0 / (2.0 * tan(deg_to_rad(37.0))) / Legible.MIN_PX, 0.2, "a letter is MIN_PX high there")
	assert_near(b.visibility_range_end, 12.0, 0.001, "a nearer end that was asked for stays")
	assert_near(c.visibility_range_end, far, 0.001, "one without an end gets one")
	vp.scaling_3d_scale = 0.75   # sharper again: from farther, up to what was asked for
	Legible.fit_all(tree)
	assert_near(a.visibility_range_end, far * 0.75 / 0.4367, 0.2, "sharper: from farther")
	vp.size = Vector2i(3840, 4320)
	Legible.fit_all(tree)
	assert_near(a.visibility_range_end, 60.0, 0.001, "never farther than its maker said")
	# an animal's name grows with the distance (Creature._size_name): it keeps its own end
	var swim: Label3D = ModelLib.label3d("", 36)
	swim.visibility_range_end = 32.0
	Legible.leave(swim)
	vp.add_child(swim)
	vp.size = Vector2i(320, 240)
	await tree.process_frame
	Legible.fit_all(tree)
	assert_near(swim.visibility_range_end, 32.0, 0.001, "one that keeps its size on the screen is left alone")
	vp.queue_free()

func test_the_governor_moves_the_ends_of_the_words() -> void:
	RenderBudget.mobile_override = 1
	GameState.quality = "low"
	var vp := SubViewport.new()
	vp.size = Vector2i(880, 1720)
	tree.root.add_child(vp)
	var host := Node.new()
	vp.add_child(host)
	var l := _sign(vp, 40, 60.0)
	var g := RenderBudget.new()
	host.add_child(g)
	g.setup(host)
	g.set_process(false)
	await tree.process_frame
	var at_first := l.visibility_range_end
	g._set_scale(g.floor_scale)
	assert_near(l.visibility_range_end, at_first * g.floor_scale / g.base, 0.2, "blurrier: from nearer")
	RenderBudget.mobile_override = -1
	vp.queue_free()

## Who stands right beside the camera: the plate was as wide as the screen and cut off at its edge.
func test_a_plate_near_by_is_no_larger_than_one_a_few_steps_away() -> void:
	var on_screen := func(d: float): return CrowdJobs.metre_at(d, CrowdJobs.GROW) / d
	for d in [1.2, 2.0, 3.0]:
		assert_near(on_screen.call(d), on_screen.call(5.0), 0.00001, "%.1f m" % d)
	assert_true(CrowdJobs.metre_at(0.2, CrowdJobs.GROW) > 0.0, "never nothing")
	assert_near(CrowdJobs.metre_at(12.0, CrowdJobs.GROW), CrowdJobs.METRE * CrowdJobs.GROW, 0.00001, "and it grows no further than before with the distance")
	assert_true(FileAccess.get_file_as_string("res://shaders/crowd_jobs.gdshader").contains("clamp(d / 5.0, %s, INSTANCE_CUSTOM.z)" % CrowdJobs.LEAST), "the shader draws what choose() reckons with")

## A phone held upright is half as wide as it is high: from 3 m a name was wider than the screen ("...na, mis...").
func test_a_name_close_by_fits_a_phones_screen() -> void:
	var wide := 0.49
	var half := tan(deg_to_rad(37.0))
	for d in [1.0, 3.0, 6.0]:
		var k := Legible.near_scale(Vector2(4.4, 0.5), 0.4, d, half, wide)
		assert_true(4.4 * k <= Legible.NEAR_WIDE * 2.0 * d * half * wide + 0.001, "at %.0f m it is within the screen (x %.2f)" % [d, k])
	assert_near(Legible.near_scale(Vector2(4.4, 0.5), 0.4, 1.0, half, wide) * 6.0, Legible.near_scale(Vector2(4.4, 0.5), 0.4, 6.0, half, wide), 0.001, "as large on the screen at 1 m as at 6")
	assert_near(Legible.near_scale(Vector2(4.4, 0.5), 0.4, 30.0, half, wide), 1.0, 0.001, "far away: its own size")
	assert_near(Legible.near_scale(Vector2(1.2, 0.5), 0.4, 3.0, half, 1.78), Legible.NEAR_HIGH * 2.0 * 3.0 * half / 0.4, 0.001, "a short one on a wide screen: its letters are no larger than they need be")

func test_words_close_by_keep_their_size_on_the_screen() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(440, 894)
	tree.root.add_child(vp)
	var cam := Camera3D.new()
	cam.fov = 74.0
	vp.add_child(cam)
	cam.make_current()
	var l := ModelLib.label3d("엘레나 국장 · 임무", 40)
	vp.add_child(l)
	l.position = Vector3(0, 0, -3)
	var talk := ModelLib.label3d("에테르 수정은 압력을 받으면 빛나요. 이런 성질을 압전 효과라고 해요.", 24)
	talk.width = 520.0
	talk.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vp.add_child(talk)
	talk.position = Vector3(0, 1, -6)
	await tree.process_frame
	await tree.process_frame
	var words := Legible.new()
	words.follow(cam)
	for x: Label3D in [l, talk]:
		var share := Legible.size_of(x).x * x.scale.x / (2.0 * -x.position.z * tan(deg_to_rad(37.0)) * 440.0 / 894.0)
		assert_true(share < 0.7 and share > 0.3, "%s...: %.0f %% of the screen's width" % [x.text.left(6), share * 100.0])
	assert_true(talk.width < 400.0, "what they say is broken into shorter lines on an upright screen")
	var high := 0.24 * talk.scale.x / (2.0 * 6.0 * tan(deg_to_rad(37.0))) * 894.0
	assert_true(high > 13.0, "and its letters stay readable (%.0f points)" % high)
	l.position.z = -40.0
	for k in Legible.LOOK + 1:
		words.follow(cam)
	assert_near(l.scale.x, 1.0, 0.001, "farther away it has its own size again")
	vp.size = Vector2i(894, 440)
	Legible.fit_all(tree)
	assert_near(talk.width, 520.0, 0.001, "turned on its side: the lines as written")
	vp.free()


## An animal that is taken away in the frame it came in took its name with it before the name was fitted.
func test_a_label_gone_in_the_frame_it_came_is_no_error() -> void:
	var l := ModelLib.label3d("잠깐", 40)
	tree.root.add_child(l)
	l.free()
	await tree.process_frame
	assert_true(not is_instance_valid(l), "gone (an engine error fails this test)")

## A sign that hangs high is never close: the cave's, 21 m up, could not be read from anywhere on a phone held
## sideways, so it never showed. It says from where it has to be read, and its letters are large enough there.
func test_a_high_sign_is_readable_from_where_it_is_needed() -> void:
	var vp := SubViewport.new()
	tree.root.add_child(vp)
	var l := ModelLib.label3d("수정 동굴 · 입구", 44)
	l.visibility_range_end = 220.0
	Legible.read_from(l, 60.0)
	vp.add_child(l)
	for of: Vector2 in [Vector2(1664, 838), Vector2(880, 1720), Vector2(1920, 950)]:
		for k in [0.4367, 0.75, 1.0]:
			vp.size = Vector2i(of)
			vp.scaling_3d_scale = k
			Legible.fit_all(tree)
			assert_true(l.visibility_range_end > 59.9, "%s at %.2f: it shows from 60 m (%.1f)" % [of, k, l.visibility_range_end])
			assert_true(Legible.reach(l.font_size * l.pixel_size, of.y * k) > 59.9, "and can be read there")
			assert_true(l.pixel_size >= 0.01, "never smaller than it was made")
	vp.free()

func test_the_high_signs_of_the_worlds_say_from_where_they_are_read() -> void:
	for at in [["world/planet_world.gd", "· 입구"], ["world/gravity_lab.gd", "중력 실험기"], ["hazards/hazard_director.gd", "크레바스 (깊이"], ["world/ruins.gd", "label3d(tag, 40"], ["river/river_system.gd", "label3d(\"자연 아치\""]]:
		var src := FileAccess.get_file_as_string("res://scripts/" + at[0])
		var i := src.find(at[1])
		assert_true(i > 0 and src.substr(i, 500).contains("Legible.read_from("), "%s: %s" % at)
