extends "res://tests/test_case.gd"
## v4.2 §7c: the city characters look like extras in a live-action film. Seamless skinned citizens
## near the camera (at most 12 within 20 m) on bones named like the crowd's parts, the MultiMesh
## parts beyond them and at low quality, baked PBR texture sets per kind (VRAM compressed), hair /
## fur / lash cards, secondary motion that fades out before the switch, contact shadows, and the
## two city NPCs (Elena, Victor) as realistic models with an idle that breathes, blinks and looks.

const PARTS := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R"]
const ANIMALS := ["raccoon", "fox", "rabbit"]
const NPC_MODELS := {"elena": "res://assets/models/characters/city_elena.glb", "victor": "res://assets/models/characters/city_victor.glb"}
const SETS := ["colonist", "trader", "alien", "porter", "raccoon", "fox", "rabbit", "elena", "victor"]
const VRAM_BUDGET := 24 * 1024 * 1024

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

## Puts the player (and its camera) at the middle of the market street.
func _into_market(w: Node, c: Crowd, at := Vector2(0, 58)) -> void:
	w.player.global_position = Vector3(at.x, w.hf.height_at(at.x, at.y) + 0.9, at.y)
	c._process(0.0)

func _tris(root: Node) -> int:
	var n := 0
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var a: Array = mi.mesh.surface_get_arrays(s)
			n += (a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX] != null else a[Mesh.ARRAY_VERTEX].size()) / 3
	return n

func _part_pivots(root: Node) -> Dictionary:
	var out := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		out[String(mi.name)] = xf.origin
	return out

# ------------------------------------------------------------------ assets
func test_models_stay_in_budget() -> void:
	for t in Crowd.TYPES:
		for path in [Crowd.MODEL_FILM % t, Crowd.MODEL % t, Crowd.MODEL_LOD % t]:
			assert_true(ResourceLoader.exists(path), "%s exists" % path)
		if not ResourceLoader.exists(Crowd.MODEL_FILM % t):
			continue
		var film: Node = (load(Crowd.MODEL_FILM % t) as PackedScene).instantiate()
		var mid: Node = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		var far: Node = (load(Crowd.MODEL_LOD % t) as PackedScene).instantiate()
		var nf := _tris(film)
		var nm := _tris(mid)
		var nl := _tris(far)
		print("    %s: %d skinned, %d middle, %d far triangles" % [t, nf, nm, nl])
		assert_true(nf <= 20000 and nf >= 9000, "%s: %d triangles in the skinned model (<= 20k, detailed)" % [t, nf])
		assert_true(nm <= 5000 and nm >= 2500, "%s: %d triangles in the middle LOD (<= 5k)" % [t, nm])
		assert_true(nl <= 1500 and nl >= 700, "%s: %d triangles in the far LOD (<= 1.5k)" % [t, nl])
		var cards := 0
		for mi in film.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var m: Material = mi.mesh.surface_get_material(s)
				if m and Crowd.is_card(m.resource_name):
					cards += 1
		if t != "alien":   # the bald visitor with dark almond eyes has no hair, lashes or fur
			assert_true(cards >= 1, "%s: hair, fur or lash cards up close" % t)
		film.free()
		mid.free()
		far.free()
	for id in NPC_MODELS:
		assert_true(ResourceLoader.exists(NPC_MODELS[id]), "%s exists" % NPC_MODELS[id])
		if ResourceLoader.exists(NPC_MODELS[id]):
			var root: Node = (load(NPC_MODELS[id]) as PackedScene).instantiate()
			var n := _tris(root)
			assert_true(n <= 20000 and n >= 9000, "%s: %d triangles (<= 20k)" % [id, n])
			assert_true(root.find_children("*", "Skeleton3D", true, false).size() == 1, "%s is skinned" % id)
			root.free()

func test_textures_are_compressed_and_in_budget() -> void:
	var total := 0
	var sizes := {"albedo": 1024, "normal": 1024, "orm": 512}
	for t in SETS:
		for k in sizes:
			var path := Crowd.TEX % [t, k]
			assert_true(ResourceLoader.exists(path), path + " exists")
			if not ResourceLoader.exists(path):
				continue
			var txt := FileAccess.get_file_as_string(path + ".import")
			assert_true(txt.contains("compress/mode=2"), path + ": VRAM compressed")
			assert_true(txt.contains("mipmaps/generate=true"), path + ": mipmaps")
			assert_true(txt.contains("s3tc_bptc") and txt.contains("etc2_astc"), path + ": desktop and mobile formats for the web build")
			if k == "normal":
				assert_true(txt.contains("compress/normal_map=1"), path + ": a two-channel normal map")
			var img: Image = (load(path) as Texture2D).get_image()
			assert_eq(img.get_width(), sizes[k], "%s is %d px" % [path, sizes[k]])
			assert_true(img.is_compressed(), "%s is block compressed (%s)" % [path, img.get_format()])
			assert_true(img.has_mipmaps(), path + " has mipmaps")
			total += img.get_data_size()
	var s: Image = (load(Crowd.STRANDS) as Texture2D).get_image()
	assert_true(s.is_compressed() and s.detect_alpha() != Image.ALPHA_NONE, "the strand atlas is compressed and has coverage")
	total += s.get_data_size()
	print("    citizen textures: %.1f MB in VRAM" % (total / 1048576.0))
	assert_true(total <= VRAM_BUDGET, "all city character textures together %.1f MB <= 24 MB" % (total / 1048576.0))

func test_bones_are_the_parts() -> void:
	for t in Crowd.TYPES:
		if not ResourceLoader.exists(Crowd.MODEL_FILM % t):
			assert_true(false, "%s film model" % t)
			continue
		var film: Node = (load(Crowd.MODEL_FILM % t) as PackedScene).instantiate()
		var mid: Node = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		var sk: Skeleton3D = film.find_children("*", "Skeleton3D", true, false)[0]
		var piv := _part_pivots(mid)
		for part in PARTS + (["Tail"] if ANIMALS.has(t) else []):
			var b := sk.find_bone(part)
			assert_true(b >= 0, "%s: a bone named %s" % [t, part])
			if b < 0 or not piv.has(part):
				continue
			var g := sk.get_bone_global_rest(b).origin
			assert_true(g.distance_to(piv[part]) < 0.002, "%s: bone %s sits on the part pivot (%s vs %s)" % [t, part, g, piv[part]])
		for extra in ["Chest", "Foot_L", "Foot_R"]:
			assert_true(sk.find_bone(extra) >= 0, "%s: secondary bone %s" % [t, extra])
		if t != "alien":
			assert_true(sk.find_bone("Lid_L") >= 0 and sk.find_bone("Eye_L") >= 0, "%s: eyes that look and blink" % t)
		# the weights of every vertex add up to one (no part left behind at a joint)
		var mi: MeshInstance3D = film.find_children("*", "MeshInstance3D", true, false)[0]
		var blended := 0
		var total := 0
		for s in mi.mesh.get_surface_count():
			var a: Array = mi.mesh.surface_get_arrays(s)
			var w: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			var per := w.size() / (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			for v in range(0, w.size(), per):
				var sum := 0.0
				var big := 0.0
				for k in per:
					sum += w[v + k]
					big = maxf(big, w[v + k])
				total += 1
				if big < 0.98:
					blended += 1
				if absf(sum - 1.0) > 0.01:
					assert_true(false, "%s: weights add up to %.3f" % [t, sum])
					break
		assert_true(blended > total * 0.08, "%s: joints are blended across parts (%d of %d vertices)" % [t, blended, total])
		film.free()
		mid.free()

# ------------------------------------------------------------------ the skinned set
func test_skinned_set_is_near_and_capped() -> void:
	var w = await _hub()
	var c := _crowd(w)
	_into_market(w, c)
	for k in 90:
		c._process(1.0 / 30.0)
	var cam: Vector3 = w.get_viewport().get_camera_3d().global_position
	assert_true(c.skinned_count() > 0, "people near the camera are skinned (%d)" % c.skinned_count())
	assert_true(c.skinned_count() <= Crowd.SKIN_MAX, "at most %d skinned (%d)" % [Crowd.SKIN_MAX, c.skinned_count()])
	var far_skinned := 0
	var nearest_mm := INF
	var farthest_sk := 0.0
	for p in c.people:
		var d: float = cam.distance_to(p["pos"])
		if int(p["skin"]) >= 0:
			farthest_sk = maxf(farthest_sk, d)
			if d > Crowd.SKIN_NEAR + Crowd.SKIN_HYST + 0.5:
				far_skinned += 1
		else:
			nearest_mm = minf(nearest_mm, d)
	assert_eq(far_skinned, 0, "nobody far away is skinned")
	if c.skinned_count() == Crowd.SKIN_MAX:
		assert_true(nearest_mm >= farthest_sk - Crowd.SKIN_HYST - 0.6, "the skinned ones are the nearest (%.1f vs %.1f m)" % [nearest_mm, farthest_sk])
	else:
		assert_true(nearest_mm >= Crowd.SKIN_NEAR - 0.6, "everyone within %d m is skinned when there is room (%.1f m)" % [Crowd.SKIN_NEAR, nearest_mm])
	# each person drawn exactly once: one MultiMesh slot or one skinned body
	for t in c._sets:
		var n := 0
		for p in c.people:
			if p["type"] == t:
				n += 1
		var near: Dictionary = c._sets[t][0]
		var far: Dictionary = c._sets[t][1]
		assert_eq(near["Body"].visible_instance_count + far["Body"].visible_instance_count + c.skinned_count(t), n, "%s: each citizen drawn once" % t)
	var bodies := 0
	for node in c.get_children():
		if node.has_meta("skinned") and (node as Node3D).visible:
			bodies += 1
	assert_eq(bodies, c.skinned_count(), "one visible skinned body per skinned person")
	# walking away empties the set (after the secondary motion has ramped out)
	w.player.global_position = Vector3(0, w.hf.height_at(0, 160) + 0.9, 160)
	for k in 40:
		c._process(1.0 / 30.0)
	assert_eq(c.skinned_count(), 0, "nobody skinned from far away")
	await _free(w)

## The pose of a person is the same on the bones and on the parts when it switches (secondary
## motion has faded out): every part within 1 cm and 0.03 rad.
func test_switch_keeps_the_pose() -> void:
	var w = await _hub()
	var c := _crowd(w)
	_into_market(w, c)
	for k in 60:
		c._process(1.0 / 30.0)
	var i := -1
	for j in c.people.size():
		if int(c.people[j]["skin"]) >= 0:
			i = j
			break
	assert_true(i >= 0, "someone is skinned")
	if i < 0:
		await _free(w)
		return
	var p: Dictionary = c.people[i]
	# the person stops where it is, the camera backs off until it leaves the set
	p["state"] = "act"
	p["act"] = "linger"
	p["timer"] = 1e9
	p["g"] = ""
	p["gt"] = 1e9
	var dir := Vector3(p["pos"].x, 0, p["pos"].z) - Vector3(0, 0, 58)
	var away := Vector3(p["pos"].x, 0, p["pos"].z) + (dir.normalized() if dir.length() > 0.1 else Vector3.BACK) * 23.0
	w.player.global_position = Vector3(away.x, w.hf.height_at(away.x, away.z) + 0.9, away.z)
	var bones := {}
	var switched := false
	for k in 60:
		if int(p["skin"]) >= 0:
			var e: Dictionary = p["entry"]
			var sk: Skeleton3D = e["skel"]
			var root: Transform3D = (e["node"] as Node3D).transform
			for part in PARTS:
				var b := sk.find_bone(part)
				if b >= 0:
					bones[part] = root * sk.get_bone_global_pose(b)
			c._process(1.0 / 60.0)
		else:
			switched = true
			break
	assert_true(switched, "the person left the skinned set")
	if switched:
		assert_true(int(p["mi"]) >= 0, "back in a MultiMesh slot")
		var parts := c.part_transforms(i)   # what the MultiMesh slot was given (the dummy renderer keeps no instance data)
		var worst := 0.0
		var worst_a := 0.0
		for part in bones:
			if not parts.has(part):
				continue
			var xf: Transform3D = parts[part]
			var want: Transform3D = bones[part]
			worst = maxf(worst, xf.origin.distance_to(want.origin))
			worst_a = maxf(worst_a, xf.basis.get_rotation_quaternion().angle_to(want.basis.get_rotation_quaternion()))
		assert_true(worst <= 0.01, "parts within 1 cm of their bones at the switch (%.4f m)" % worst)
		assert_true(worst_a <= 0.03, "parts turned like their bones (%.4f rad)" % worst_a)
	await _free(w)

func test_secondary_motion_up_close() -> void:
	var w = await _hub()
	var c := _crowd(w)
	_into_market(w, c)
	for k in 30:
		c._process(1.0 / 30.0)
	var i := -1
	for j in c.people.size():
		if int(c.people[j]["skin"]) >= 0 and c.people[j]["type"] != "alien":
			i = j
			break
	assert_true(i >= 0, "a skinned person with eyes")
	if i < 0:
		await _free(w)
		return
	var p: Dictionary = c.people[i]
	p["state"] = "act"
	p["act"] = "linger"
	p["timer"] = 1e9
	var e: Dictionary = p["entry"]
	var sk: Skeleton3D = e["skel"]
	# the camera right next to them: full secondary motion
	var at := Vector3(p["pos"].x, 0, p["pos"].z) + (p["xf"] as Transform3D).basis.z * 2.0
	w.player.global_position = Vector3(at.x, w.hf.height_at(at.x, at.z) + 0.9, at.z)
	var chest := []
	var lid := []
	var gaze := []
	for k in 240:   # 8 s
		c._process(1.0 / 30.0)
		chest.append(sk.get_bone_pose_scale(sk.find_bone("Chest")).z)
		lid.append(sk.get_bone_pose_rotation(sk.find_bone("Lid_L")).get_euler().x)
		gaze.append(float(p["gw"]))
	assert_true(chest.max() - chest.min() > 0.01, "the chest rises and falls (%.3f)" % (chest.max() - chest.min()))
	assert_true(lid.max() > 0.6, "the eyes blink (lid %.2f rad)" % lid.max())
	assert_true(gaze.max() > 0.5, "they look at the player standing in front of them (%.2f)" % gaze.max())
	await _free(w)

# ------------------------------------------------------------------ quality and cost
func test_low_quality_draws_parts_only() -> void:
	var w = await _hub(1234, "low")
	var c := _crowd(w)
	_into_market(w, c)
	for k in 30:
		c._process(1.0 / 30.0)
	assert_false(c._film, "no film drawing at low quality")
	assert_eq(c.skinned_count(), 0, "no skinned citizens at low quality")
	assert_eq(c.find_children("*", "Skeleton3D", true, false).size(), 0, "no skeletons at low quality")
	assert_true(c._contact == null, "no contact shadows at low quality")
	for mmi in c.find_children("*", "MultiMeshInstance3D", true, false):
		var mesh: Mesh = (mmi as MultiMeshInstance3D).multimesh.mesh
		var m = mesh.surface_get_material(0)
		if m is ShaderMaterial:
			var code: String = (m as ShaderMaterial).shader.code
			assert_false(code.contains("NORMAL_MAP") or code.contains("light()") or code.contains("include"), "%s: the light T5 shader (no normal maps, no lighting function)" % mmi.name)
	await _free(w)

## This thread's CPU time in ms (Linux: /proc/thread-self/schedstat, ns on the CPU): time the thread
## waits for a CPU while other processes run is not counted. The wall clock where that is not readable.
static func _cpu_ms() -> float:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	if f != null:
		var ns := f.get_line().get_slice(" ", 0)
		if ns.is_valid_int():
			return float(ns) / 1.0e6
	return Time.get_ticks_usec() / 1000.0

## ms a frame of n crowd frames (the film crowd with its skeletons' own update, which the engine runs once
## a frame).
static func _crowd_ms(c: Crowd, n: int, skel: bool) -> float:
	var t0 := _cpu_ms()
	for k in n:
		c._process(1.0 / 60.0)
		if skel:
			for j in c._skinned:
				(c.people[j]["entry"]["skel"] as Skeleton3D).force_update_all_bone_transforms()
	return (_cpu_ms() - t0) / n

## High quality: the film crowd (skinned set, film textures, contact shadows) against the T5 crowd of the
## same size in the same world: at most 1 ms more a frame. v4.4 (v4.3 minor #7: +1.01 ms once in the full
## suite, +0.50 ms alone): timed in the thread's CPU time; each round measures both crowds back to back
## in turn (film, T5, T5, film: a drift in load counts on both sides) and its cost is their difference;
## the median of a block's rounds drops a round a spike hit, and the best of three blocks one that ran
## under load. A real extra cost shows in every round of every block.
func test_frame_cost_against_t5() -> void:
	var w = await _hub()
	var c := _crowd(w)
	_into_market(w, c)
	var t5 := Crowd.new()
	t5.name = "CrowdT5"
	t5.film_enabled = false
	w.find_child("Market", true, false).add_child(t5)
	t5.set_process(false)
	t5.setup(Market.paths(), c.people.size(), w.hf, w.player, [], GameState.seed_for("novaterra:crowd"),
		{"spots": Market.activity_spots(), "benches": Market.BENCHES, "world": w, "area": Market.NAV_AREA})
	for k in 90:
		c._process(1.0 / 60.0)
		t5._process(1.0 / 60.0)
	assert_true(c.skinned_count() > 0, "the film crowd draws skinned people (%d)" % c.skinned_count())
	var blocks := []
	var films := []
	var bases := []
	for blk in 3:
		var d := []
		for rnd in 7:
			var fa := _crowd_ms(c, 15, true)
			var ba := _crowd_ms(t5, 15, false)
			var bb := _crowd_ms(t5, 15, false)
			var fb := _crowd_ms(c, 15, true)
			d.append((fa + fb - ba - bb) * 0.5)
			films.append((fa + fb) * 0.5)
			bases.append((ba + bb) * 0.5)
		d.sort()
		blocks.append(d[3])
	films.sort()
	bases.sort()
	var extra: float = blocks.min()
	print("    crowd frame: film %.3f ms, T5 %.3f ms (CPU, medians); extra a frame %s ms (block medians, %d skinned)" % [
		films[films.size() / 2], bases[bases.size() / 2], str(blocks.map(func(x): return snappedf(x, 0.001))), c.skinned_count()])
	assert_true(extra <= 1.0, "the film crowd costs at most 1 ms more than T5 (%.2f ms more)" % extra)
	await _free(w)

## Low quality: the citizens cost what the T5 crowd did (the same drawing path), timed the same way.
func test_low_quality_costs_what_t5_did() -> void:
	var w = await _hub(1234, "low")
	var c := _crowd(w)
	_into_market(w, c)
	var t5 := Crowd.new()
	t5.film_enabled = false
	w.find_child("Market", true, false).add_child(t5)
	t5.set_process(false)
	t5.setup(Market.paths(), c.people.size(), w.hf, w.player, [], GameState.seed_for("novaterra:crowd"),
		{"spots": Market.activity_spots(), "benches": Market.BENCHES, "world": w, "area": Market.NAV_AREA})
	for k in 60:
		c._process(1.0 / 60.0)
		t5._process(1.0 / 60.0)
	var ta := []
	var tb := []
	for rnd in 9:
		var t0 := Time.get_ticks_usec()
		for k in 30:
			c._process(1.0 / 60.0)
		ta.append(float(Time.get_ticks_usec() - t0) / 30.0 / 1000.0)
		t0 = Time.get_ticks_usec()
		for k in 30:
			t5._process(1.0 / 60.0)
		tb.append(float(Time.get_ticks_usec() - t0) / 30.0 / 1000.0)
	ta.sort()
	tb.sort()
	print("    low quality crowd frame: %.3f ms, T5 %.3f ms (medians of 9 rounds)" % [ta[4], tb[4]])
	assert_true(ta[4] <= tb[4] * 1.15 + 0.05, "no extra cost at low quality (%.3f vs %.3f ms)" % [ta[4], tb[4]])
	await _free(w)

# ------------------------------------------------------------------ determinism
func test_run_seed_repeats_the_film_crowd() -> void:
	var runs := []
	for sd in [77, 77]:
		var w = await _hub(sd)
		var c := _crowd(w)
		_into_market(w, c)
		for k in 120:
			c._process(1.0 / 30.0)
		var v := []
		for p in c.people:
			v.append([p["visits"].duplicate(), Vector2(p["pos"].x, p["pos"].z).snapped(Vector2(0.01, 0.01)), int(p["skin"]) >= 0,
				snappedf(float(p["blink"]), 0.001)])
		runs.append(str(v))
		await _free(w)
	assert_eq(runs[0], runs[1], "the same run seed gives the same crowd, skinned set and blinks")
	# drawing does not change where people go: the T5 drawing makes the same errands
	var w2 = await _hub(77)
	var c2 := _crowd(w2)
	var t5 := Crowd.new()
	t5.film_enabled = false
	w2.find_child("Market", true, false).add_child(t5)
	t5.set_process(false)
	t5.setup(Market.paths(), c2.people.size(), w2.hf, w2.player, [], GameState.seed_for("novaterra:crowd"),
		{"spots": Market.activity_spots(), "benches": Market.BENCHES, "world": w2, "area": Market.NAV_AREA})
	t5._process(0.0)    # its navigation first: the film crowd's skinned bodies are not obstacles for it
	_into_market(w2, c2)
	for k in 120:
		c2._process(1.0 / 30.0)
		t5._process(1.0 / 30.0)
	var same := 0
	for i in c2.people.size():
		if str(c2.people[i]["visits"]) == str(t5.people[i]["visits"]):
			same += 1
	assert_true(same >= c2.people.size() - 2, "film drawing leaves the errands alone (%d of %d the same)" % [same, c2.people.size()])
	await _free(w2)

# ------------------------------------------------------------------ contact shadows
func test_contact_shadows_under_the_feet() -> void:
	var w = await _hub()
	var c := _crowd(w)
	_into_market(w, c)
	for k in 30:
		c._process(1.0 / 30.0)
	assert_true(c._contact != null, "contact shadows at high quality")
	assert_eq(c._contact.instance_count, c.people.size() * 3, "a body disc and two foot discs per person")
	var cam: Vector3 = w.get_viewport().get_camera_3d().global_position
	var checked := 0
	for i in c.people.size():
		var p: Dictionary = c.people[i]
		if cam.distance_to(p["pos"]) > 30.0:
			continue
		var at: Vector3 = p.get("cs0", Vector3(1e6, 0, 0))   # where the body disc was put (the dummy renderer keeps no instances)
		var root: Transform3D = p["xf"]
		assert_true(Vector2(at.x, at.z).distance_to(Vector2(root.origin.x, root.origin.z)) < 0.02, "the disc lies under person %d" % i)
		assert_true(absf(at.y - float(p["pos"].y)) < 0.03, "the disc is on the ground under person %d" % i)
		checked += 1
	assert_true(checked > 5, "checked %d people" % checked)
	await _free(w)

# ------------------------------------------------------------------ NPCs
func test_city_npcs() -> void:
	var w = await _hub()
	var nt: Node = w.find_child("NovaTerra", true, false)
	var y: float = w.hf.height_at(-14, 40)
	var npcs := {}
	for n in nt.get_children():
		if n is CityNpc:
			npcs[(n as CityNpc).id] = n
	assert_eq(npcs.keys().size(), 2, "Elena and Victor stand in the city (%s)" % [npcs.keys()])
	for id in ["elena", "victor"]:
		assert_true(npcs.has(id), id)
		if not npcs.has(id):
			continue
		var npc: CityNpc = npcs[id]
		assert_true(npc.skel != null, "%s is skinned" % id)
		assert_eq(npc.model_path, NPC_MODELS[id], "%s uses %s" % [id, NPC_MODELS[id]])
	# stations unchanged: interaction point, prompt, name tag, shelter radius
	var want := {"엘레나 국장 · 임무": Vector3(-14, 0, 40), "빅터 정비장 · 정비소": Vector3(14, 0, 40)}
	for title in want:
		var at: Vector3 = want[title]
		at.y = w.hf.height_at(at.x, at.z)
		var found := false
		for it in w.interactables:
			if it["prompt"] == "E · " + title:
				found = true
				assert_true((it["pos"] as Vector3).distance_to(at) < 0.01 and absf(float(it["r"]) - 5.0) < 0.001, title + ": interaction unchanged")
		assert_true(found, title + ": interactable")
		var tag_ok := false
		for n in nt.get_children():
			if n is Label3D and (n as Label3D).text == title:
				tag_ok = (n as Label3D).position.distance_to(at + Vector3(0, 2.8, 0)) < 0.01
		assert_true(tag_ok, title + ": name tag in place")
		var shelter := false
		for s in w.extra_shelters:
			if (s["pos"] as Vector3).distance_to(at) < 0.01 and absf(float(s["r"]) - 20.0) < 0.001:
				shelter = true
		assert_true(shelter, title + ": shelter radius unchanged")
	# idle: breathing, blinks, and a look at the player who comes close
	var npc: CityNpc = npcs.get("victor")
	if npc:
		w.player.global_position = Vector3(14, w.hf.height_at(14, 37) + 0.9, 37)
		var chest := []
		var head := []
		var lid := 0.0
		for k in 240:
			npc._process(1.0 / 30.0)
			chest.append(npc.skel.get_bone_pose_scale(npc.skel.find_bone("Chest")).z)
			head.append(npc.look)
			lid = maxf(lid, npc.skel.get_bone_pose_rotation(npc.skel.find_bone("Lid_L")).get_euler().x)
		assert_true(chest.max() - chest.min() > 0.01, "Victor breathes")
		assert_true(lid > 0.6, "Victor blinks")
		assert_true(npc.gaze_weight > 0.5, "Victor looks at the player in front of him")
	await _free(w)
