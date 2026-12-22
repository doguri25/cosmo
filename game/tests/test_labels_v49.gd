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
		var name_top: float = v["tag"].position.y + c.jobs._sign_size(v["tag"]).y * 0.5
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
		if (l as Label3D).text.begins_with("탐사정 ·"):
			tag = l
	assert_true(tag != null, "the pod has a name")
	var from: Vector3 = w.spawn_point()
	assert_true(tag.visibility_range_begin > Vector2(from.x - tag.position.x, from.z - tag.position.z).length() + 1.0, "not over the start")
	assert_true(tag.visibility_range_begin < 40.0 and tag.visibility_range_end > 100.0, "from afar it shows the way back")
	w.free()
