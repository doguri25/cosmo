extends "res://tests/test_case.gd"
## v4.2 T10b ("도시 캐릭터들을 실사영화풍으로 더 다듬어줘"): the city characters' second film pass.
##   faces    portrait-kit heads (tools/blender/filmfaces.py): eight citizen faces and Elena's and
##            Victor's in one tile atlas; every human citizen picks a face; Victor's head is his T11
##            portrait's spec
##   animals  raccoon, fox and rabbit heads from real skull proportions, big enough for the body, fur
##            markings instead of a pale chest blob
##   clothes  workwear colours (faded cotton, denim, waxed canvas, leather)
##   city     the film light of Nova Terra's city (sky share of the ambient, exposure, contrast, grade)
##   cost     the same budgets as T10; the city's materials and the skinned pool made at landing (the
##            warm-up sees them) and at most one skinned citizen built per frame (no hitch at the market)

const VRAM_BUDGET := 24 * 1024 * 1024
const HUMANS := ["colonist", "trader", "porter"]
const ANIMALS := ["raccoon", "fox", "rabbit"]

func _hub(seed_value: int = 1234, q: String = "high") -> Node:
	expect_error("material_get_instance_shader_parameters")
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	GameState.run_seed = seed_value
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func _free(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

func _crowd(w: Node) -> Crowd:
	var c: Crowd = w.find_child("Crowd", true, false)
	c.set_process(false)
	return c

func _skinned_nodes(c: Crowd) -> int:
	var n := 0
	for node in c.get_children():
		if node.has_meta("skinned"):
			n += 1
	return n

func _hsv(hex: String) -> Vector3:
	var c := Color(hex)
	return Vector3(c.h, c.s, c.v)

# ------------------------------------------------------------------ landing: materials, pool, no hitch
## Right after the world loads (before the crowd's first update) every material the city characters
## draw with exists in the world, so the warm-up's look over the world finds them: the film crowd, the
## skinned film and card materials (pooled bodies), the contact shadows, the benches and carried crates.
func test_city_materials_exist_right_after_landing() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var shaders := {}
	var names := {}
	for e in Warmup.draws(w, Warmup.world_context("high")):
		var m = e["mat"]
		if m is ShaderMaterial and (m as ShaderMaterial).shader:
			shaders[(m as ShaderMaterial).shader.resource_path] = true
		for n in e["nodes"]:
			names[str((n as Node).name)] = true
	for path in ["res://shaders/crowd_film.gdshader", "res://shaders/crowd_film_skin.gdshader", "res://shaders/crowd_card.gdshader",
			"res://shaders/crowd_contact.gdshader", "res://shaders/crowd.gdshader"]:
		assert_true(shaders.has(path), "a draw with %s right after landing" % path)
	assert_true(names.has("Benches"), "the benches are there right after landing")
	assert_true(names.has("CarriedCrates"), "the carried crates' draw is there right after landing")
	assert_true(_skinned_nodes(c) > 0, "skinned bodies wait in the pool right after landing (%d)" % _skinned_nodes(c))
	await _free(w)

## Walking up to the market never builds more than one skinned citizen in a frame (each is a 10-18k
## triangle scene with a skeleton: twelve at once was a visible hitch); the set still fills up.
func test_no_frame_builds_more_than_one_skinned_citizen() -> void:
	var w = await _hub()
	var c := _crowd(w)
	w.player.global_position = Vector3(0, w.hf.height_at(0, 200) + 0.9, 200)
	for k in 30:
		c._process(1.0 / 30.0)
	w.player.global_position = Vector3(0, w.hf.height_at(0, 58) + 0.9, 58)
	var worst := 0
	var before := _skinned_nodes(c)
	for k in 90:
		var n0 := _skinned_nodes(c)
		c._process(1.0 / 30.0)
		worst = maxi(worst, _skinned_nodes(c) - n0)
	print("    skinned bodies built: %d (pool at landing %d), at most %d in a frame, %d skinned now" % [_skinned_nodes(c) - before, before, worst,
		c.skinned_count()])
	assert_true(worst <= Crowd.SKIN_BUILD_PER_FRAME, "at most %d skinned body built in a frame (%d)" % [Crowd.SKIN_BUILD_PER_FRAME, worst])
	assert_true(c.skinned_count() >= mini(Crowd.SKIN_MAX, 6), "the skinned set fills up all the same (%d)" % c.skinned_count())
	assert_true(c.skinned_count() <= Crowd.SKIN_MAX, "never more than %d" % Crowd.SKIN_MAX)
	await _free(w)

# ------------------------------------------------------------------ faces
func test_face_atlas_and_materials() -> void:
	for path in [Crowd.FACE_ALBEDO, Crowd.FACE_NORMAL]:
		assert_true(ResourceLoader.exists(path), path + " exists")
		if not ResourceLoader.exists(path):
			continue
		var txt := FileAccess.get_file_as_string(path + ".import")
		assert_true(txt.contains("compress/mode=2"), path + ": VRAM compressed")
		assert_true(txt.contains("s3tc_bptc") and txt.contains("etc2_astc"), path + ": desktop and mobile formats")
		var img: Image = (load(path) as Texture2D).get_image()
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/city_faces.json"))
		assert_eq(img.get_width(), int(data["tile"]) * int(data["grid"][0]), path + ": the tiles across")
		assert_eq(img.get_height(), int(data["tile"]) * int(data["grid"][1]), path + ": the tiles down")
		assert_true(img.is_compressed() and img.has_mipmaps(), path + ": block compressed with mipmaps")
	assert_true(FileAccess.get_file_as_string(Crowd.FACE_NORMAL + ".import").contains("compress/normal_map=1"), "the face normals: a normal map")
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/city_faces.json"))
	assert_true((data["faces"] as Array).size() >= 6 and (data["faces"] as Array).size() <= 8, "six to eight citizen faces (%d)" % (data["faces"] as Array).size())
	var r: Array = data["rect"]
	assert_true(Crowd.FACE_RECT.is_equal_approx(Vector4(r[0], 1.0 - float(r[3]), r[2], 1.0 - float(r[1]))), "the face rectangle is the generator's")
	for t in HUMANS + ["elena", "victor"]:
		var m := Crowd.film_material(t, Crowd.FILM_SHADER)
		assert_true(m != null and m.get_shader_parameter("face_albedo") != null, "%s: the face tiles" % t)
		assert_eq(m.get_shader_parameter("face_rect"), Crowd.FACE_RECT, "%s: the face rectangle" % t)
	for t in ANIMALS + ["alien"]:
		var m := Crowd.film_material(t, Crowd.FILM_SHADER)
		assert_true(m.get_shader_parameter("face_rect") == null or (m.get_shader_parameter("face_rect") as Vector4).z == 0.0, "%s: no face tiles" % t)
	for t in Crowd.FACE_SETS:
		var gen := []
		for x in data["sets"][t]:
			gen.append(int(x))
		assert_eq(str(Crowd.FACE_SETS[t]), str(gen), "%s: the faces it may have are the generator's" % t)

func test_every_human_citizen_has_a_face() -> void:
	var w = await _hub()
	var c := _crowd(w)
	var seen := {}
	var humans := 0
	for p in c.people:
		var t: String = p["type"]
		if HUMANS.has(t):
			humans += 1
			assert_true((Crowd.FACE_SETS[t] as Array).has(int(p["ftile"])), "%s: a face of its set (%d)" % [t, p["ftile"]])
			seen[int(p["ftile"])] = true
			assert_near((p["cdf"] as Color).r, (p["cd"] as Color).r + 2.0 * int(p["ftile"]), 1e-4, "the face tile rides on the tint's red")
		else:
			assert_eq(int(p["ftile"]), -1, "%s: no face tile" % t)
			assert_eq(p["cdf"], p["cd"], "%s: its tint as it was" % t)
	for p in c.people:   # the face tile has its own key: the errands' facing target stays a Vector2
		assert_true(p["face"] is Vector2, "the errand's facing target is untouched (%s)" % [p["face"]])
	print("    %d human citizens, %d different faces" % [humans, seen.size()])
	assert_true(seen.size() >= 6, "the crowd shows at least six different faces (%d)" % seen.size())
	# the same run seed, the same faces; the face pick leaves the rest of the crowd alone
	var faces := []
	for p in c.people:
		faces.append(p["ftile"])
	for i in c.people.size():
		assert_eq(Crowd.face_for(c.people[i]["type"], i, GameState.seed_for("novaterra:crowd")), faces[i], "face %d repeats" % i)
	# skinned people wear their face; the far set does not carry it (the light shader)
	_into_market(w, c)
	for k in 60:
		c._process(1.0 / 30.0)
	var checked := 0
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if int(p["skin"]) >= 0 and HUMANS.has(p["type"]):
			var mi: MeshInstance3D = p["entry"]["mi"]
			assert_eq(Crowd.worn(mi), p["cdf"], "skinned person %d wears its face" % i)
			checked += 1
	assert_true(checked > 0, "skinned human citizens checked (%d)" % checked)
	# the market's vendors of the human kinds wear a face too (their film material: market.gd)
	var market: Market = w.find_child("Market", true, false)
	var vend := 0
	for v in market.vendors:
		var t: String = v["data"][2]
		if not HUMANS.has(t) or v["node"] == null:
			continue
		var mi: MeshInstance3D = (v["node"] as Node).find_children("*", "MeshInstance3D", true, false)[0]
		var tint: Color = Crowd.worn(mi)
		assert_true((Crowd.FACE_SETS[t] as Array).has(int(floor(tint.r * 0.5))), "vendor %s wears a face of its kind" % v["data"][0])
		vend += 1
	assert_true(vend > 0, "human vendors checked (%d)" % vend)
	await _free(w)

func _into_market(w: Node, c: Crowd, at := Vector2(0, 58)) -> void:
	w.player.global_position = Vector3(at.x, w.hf.height_at(at.x, at.y) + 0.9, at.y)
	c._process(0.0)

## Victor's city head is built from his story portrait's face (gen_v42_portraits.CAST["npc_victor"]).
func test_victor_wears_his_portrait_face() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/city_faces.json"))
	var built: Dictionary = data["npcs"]["victor"]["head"]
	var src := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../tools/blender/gen_v42_portraits.py"))
	var at := src.find("\"npc_victor\": dict(")
	assert_true(at >= 0, "Victor's portrait entry")
	if at < 0:
		return
	var h0 := src.find("head=dict(", at) + "head=dict(".length()
	var h1 := src.find(")", h0)
	var portrait := {}
	for pair in src.substr(h0, h1 - h0).replace("\n", " ").split(",", false):
		var kv := pair.strip_edges().split("=")
		if kv.size() == 2:
			portrait[kv[0].strip_edges()] = float(kv[1])
	assert_true(portrait.size() >= 20, "the portrait's face parameters (%d)" % portrait.size())
	for k in portrait:
		assert_true(built.has(k) and absf(float(built[k]) - float(portrait[k])) < 1e-9, "Victor's %s = %s, as in his portrait" % [k, portrait[k]])
	var w = await _hub()
	for n in w.find_child("NovaTerra", true, false).get_children():
		if n is CityNpc:
			var mi: MeshInstance3D = (n as CityNpc).find_children("*", "MeshInstance3D", true, false)[0]
			var tint: Color = Crowd.worn(mi)
			assert_eq(int(floor(tint.r * 0.5)), int(Crowd.NPC_FACE[(n as CityNpc).id]), "%s wears the face tile of their own" % (n as CityNpc).id)
	await _free(w)

# ------------------------------------------------------------------ clothes, budgets
func test_workwear_palettes() -> void:
	var ww: Dictionary = Crowd.WORKWEAR
	for pal in [Crowd.CLOTH_A, Crowd.CLOTH_B]:
		for t in pal:
			for hex in pal[t]:
				var c := _hsv(hex)
				var sat_max: float = ww["sat_max"]
				if t == "porter" and pal == Crowd.CLOTH_A:
					sat_max = ww["hivis_sat_max"]
				elif (ww["accents"] as Array).has(t) and pal == Crowd.CLOTH_B:
					sat_max = ww["accent_sat_max"]
				assert_true(c.y <= sat_max + 1e-3, "%s %s: saturation %.2f <= %.2f (worn workwear)" % [t, hex, c.y, sat_max])
				assert_true(c.z >= ww["val_min"] and c.z <= ww["val_max"], "%s %s: value %.2f in %.2f .. %.2f" % [t, hex, c.z, ww["val_min"], ww["val_max"]])

func test_all_city_character_textures_in_budget() -> void:
	var total := 0
	var dir := DirAccess.open("res://assets/textures/citizens")
	for f in dir.get_files():
		if not f.ends_with(".png"):
			continue
		var img: Image = (load("res://assets/textures/citizens/" + f) as Texture2D).get_image()
		assert_true(img.is_compressed(), f + " is block compressed")
		total += img.get_data_size()
	print("    city character textures with the faces: %.2f MB in VRAM" % (total / 1048576.0))
	assert_true(total <= VRAM_BUDGET, "all of them %.2f MB <= 24 MB" % (total / 1048576.0))

# ------------------------------------------------------------------ the city's film light
func test_city_film_tone() -> void:
	for q in ["high", "low"]:
		var w = await _hub(1234, q)
		var env: Environment = w.sky.env
		var nt = w.find_child("NovaTerra", true, false)
		assert_true(env.ambient_light_sky_contribution < 0.8, "%s: the sky gives only part of the ambient light (%.2f)" % [q, env.ambient_light_sky_contribution])
		assert_true(env.tonemap_exposure < 1.0, "%s: the exposure comes down for the white domes (%.2f)" % [q, env.tonemap_exposure])
		var lamp: OmniLight3D = nt.plaza
		assert_true(lamp.light_color.r > lamp.light_color.b, "%s: the plaza lamp is warm (%s)" % [q, lamp.light_color])
		if q == "high":
			assert_true(env.adjustment_enabled and env.adjustment_contrast > 1.0 and env.adjustment_saturation < 1.0,
				"high: a little more contrast, a little less saturation")
			assert_true(env.adjustment_color_correction is Texture3D, "high: the grade takes the green-cyans down")
		else:
			assert_false(env.adjustment_enabled, "low: no adjustments (they would move the tonemap into a post pass)")
		await _free(w)
	# the grade leaves skin alone and greys the lawn's cyan-green
	var data: Array = load("res://scripts/world/novaterra.gd").grade_images()
	assert_eq(data.size(), 16, "a 16^3 lookup")
	var skin: Color = data[int(0.55 * 15)].get_pixel(int(0.86 * 15), int(0.68 * 15))
	var lawn: Color = data[int(0.53 * 15)].get_pixel(int(0.2 * 15), int(0.67 * 15))
	assert_true(absf(skin.s - Color(0.86, 0.68, 0.55).s) < 0.08, "skin keeps its saturation (%.2f)" % skin.s)
	assert_true(lawn.s < Color(0.2, 0.67, 0.53).s - 0.15, "the cyan-green lawn loses saturation (%.2f)" % lawn.s)

# ------------------------------------------------------------------ the animal-folk's heads
func _part_aabb(root: Node, part: String) -> AABB:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		if str(mi.name).begins_with(part):
			var xf := Transform3D.IDENTITY
			var n: Node = mi
			while n != root and n is Node3D:
				xf = (n as Node3D).transform * xf
				n = n.get_parent()
			return xf * (mi as MeshInstance3D).mesh.get_aabb()
	return AABB()

## A head that suits the body: as wide as a person's against the shoulders (the v4.2 heads were a small
## ball on wide shoulders); measured on the middle model: the head's width (ears included) against the
## distance between the shoulder joints.
func test_animal_heads_fit_their_bodies() -> void:
	for t in ANIMALS + ["colonist"]:
		var root: Node = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		var head := _part_aabb(root, "Head")
		var sl := _part_aabb(root, "UpperArm_L")
		var sr := _part_aabb(root, "UpperArm_R")
		var shoulders := sl.get_center().x - sr.get_center().x
		var ratio := head.size.x / maxf(shoulders, 0.01)
		print("    %s: head %.3f m wide, %.3f m deep, %.3f m tall; shoulders %.3f m; ratio %.2f" % [t, head.size.x, head.size.z, head.size.y, shoulders, ratio])
		# v4.3 (#20): thresholds that part an animal's head from a person's (colonist 0.47 / 0.223 m) and
		# that the T10 heads fail (raccoon 0.51 wide against its shoulders, rabbit 0.226 m deep)
		if ANIMALS.has(t):
			assert_true(ratio >= 0.52, "%s: the head is wider against the shoulders than a person's (%.2f)" % [t, ratio])
			assert_true(head.size.z >= 0.24, "%s: a real muzzle and skull, front to back (%.3f m)" % [t, head.size.z])
		else:
			assert_true(ratio < 0.52 and head.size.z < 0.24, "%s: the thresholds part animals from people (%.2f, %.3f m)" % [t, ratio, head.size.z])
		root.free()

## No pale chest blob on the animal-folk (their throat's fur and markings instead), and layered fur
## cards on the head up close.
func test_animal_coats() -> void:
	for t in ANIMALS:
		var mid: Node = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		for mi in mid.find_children("*", "MeshInstance3D", true, false):
			if not str(mi.name).begins_with("Body"):
				continue
			for s in mi.mesh.get_surface_count():
				var m: Material = mi.mesh.surface_get_material(s)
				assert_false(m != null and m.resource_name.begins_with("Pale"), "%s: no pale blob on the chest" % t)
		mid.free()
		var film: Node = (load(Crowd.MODEL_FILM % t) as PackedScene).instantiate()
		var fur := 0
		var fixed := 0
		for mi in film.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var m: Material = mi.mesh.surface_get_material(s)
				var nm := m.resource_name if m else ""
				if nm.begins_with("FurCard"):
					var a: Array = mi.mesh.surface_get_arrays(s)
					fur += (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
					if nm.begins_with("FurCardFix"):
						fixed += 1
		print("    %s: %d fur card triangles" % [t, fur])
		assert_true(fur >= 1200, "%s: layered fur cards (%d triangles)" % [t, fur])
		assert_true(fixed >= 1, "%s: cards in the coat's marking colours" % t)
		film.free()
	# the markings are in the textures (ORM blue on the fur), the shader keeps them untinted
	for t in ANIMALS:
		var img: Image = (load(Crowd.TEX % [t, "orm"]) as Texture2D).get_image()
		img.decompress()
		var marked := 0
		for y in range(0, img.get_height(), 4):
			for x in range(0, img.get_width(), 4):
				if img.get_pixel(x, y).b > 0.6:
					marked += 1
		assert_true(marked > 40, "%s: the coat's markings in the textures (%d samples)" % [t, marked])
	assert_true(FileAccess.get_file_as_string("res://shaders/crowd_film.gdshaderinc").contains("metal * fur"), "the film shader keeps the markings")

## v4.9: a person's colours are a value of their own material. As per-instance uniforms they were lost on
## the web: the engine's shaders reach 256 rows of that buffer, 16 to an object, so from the 17th object on
## (the market's vendors alone are dozens) everybody had black skin and the first clothes of the palettes.
func test_nobodys_colours_are_per_instance_uniforms() -> void:
	for f in DirAccess.get_files_at("res://shaders"):
		if f.get_extension() in ["gdshader", "gdshaderinc"]:
			assert_true(not FileAccess.get_file_as_string("res://shaders/" + f).contains("instance uniform"), "%s: per-instance uniforms are cut off at 16 objects on the web" % f)

func test_two_people_of_a_kind_wear_their_own_colours() -> void:
	var w = await _hub()
	var c: Crowd = w.find_child("Crowd", true, false)
	_into_market(w, c)
	for k in 60:
		c._process(1.0 / 30.0)
	var of := {}   # material -> whose
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if int(p["skin"]) < 0:
			continue
		var mi: MeshInstance3D = p["entry"]["mi"]
		assert_eq(Crowd.worn(mi), p["cdf"], "person %d" % i)
		for s in mi.mesh.get_surface_count():
			var m := mi.get_active_material(s)
			assert_true(not of.has(m), "person %d does not share a material with person %s" % [i, of.get(m, "")])
			of[m] = i
	assert_true(of.size() > 2, "several people near (%d materials)" % of.size())
	await _free(w)

## Elena and Victor on a phone: the crowd's plain shader took the skin from the multimesh's data, which one
## person drawn alone does not have (black faces and hands).
func test_the_city_npcs_have_their_skin_on_a_phone() -> void:
	assert_true(FileAccess.get_file_as_string("res://shaders/crowd.gdshader").contains("INSTANCE_CUSTOM + tint_cd"), "the plain shader takes one person's own skin")
	var w = await _hub(1234, "low")
	var n := 0
	for c in w.find_child("NovaTerra", true, false).get_children():
		if c is CityNpc:
			var mi: MeshInstance3D = (c as CityNpc).find_children("*", "MeshInstance3D", true, false)[0]
			for s in mi.mesh.get_surface_count():
				var tint: Color = (mi.get_active_material(s) as ShaderMaterial).get_shader_parameter("tint_cd")
				assert_true(tint.r > 0.3 and tint.g > 0.2 and tint.b > 0.1, "%s, surface %d: skin %s" % [(c as CityNpc).id, s, tint])
			n += 1
	assert_eq(n, 2, "Elena and Victor")
	await _free(w)
