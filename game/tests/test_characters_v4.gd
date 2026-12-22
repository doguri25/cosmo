extends "res://tests/test_case.gd"
## v4 §3: realistic citizens with knees, elbows and a head that nods; the six protagonists and
## four NPCs with full-body models and bust portraits.

const Characters = preload("res://data/characters.gd")
const JOINTS := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R"]
const ANIMALS := ["raccoon", "fox", "rabbit"]
const HUMANS := ["colonist", "trader", "porter"]
const BUDGET := 5000   # v4.2 §7c: the parts model of the middle distance (the skinned film model draws them up close)

## {part name: {"mi": MeshInstance3D, "xf": Transform3D relative to the model root}}
func _parts(root: Node) -> Dictionary:
	var out := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		out[String(mi.name)] = {"mi": mi, "xf": xf}
	return out

## Ears and antennae ("Ear" in the material name) and hats are left out of head heights.
func _appendage(m: Material) -> bool:
	var nm := m.resource_name if m else ""
	return nm.contains("Ear") or nm.begins_with("Hat")

func _bounds(p: Dictionary, skip_appendages: bool = true) -> AABB:
	var box := AABB()
	var first := true
	var mesh: Mesh = p["mi"].mesh
	for s in mesh.get_surface_count():
		if skip_appendages and _appendage(mesh.surface_get_material(s)):
			continue
		for v in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			var q: Vector3 = p["xf"] * v
			if first:
				box = AABB(q, Vector3.ZERO)
				first = false
			else:
				box = box.expand(q)
	return box

func _height(parts: Dictionary) -> float:
	var top := 0.0
	for k in parts:
		top = maxf(top, _bounds(parts[k]).end.y)
	return top

func _tris(root: Node) -> int:
	var n := 0
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var a: Array = mi.mesh.surface_get_arrays(s)
			n += (a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX] != null else a[Mesh.ARRAY_VERTEX].size()) / 3
	return n

func _materials(p: Dictionary) -> Array:
	var out := []
	var mesh: Mesh = p["mi"].mesh
	for s in mesh.get_surface_count():
		var m := mesh.surface_get_material(s)
		out.append(m.resource_name if m else "")
	return out

func _each_citizen(fn: Callable) -> void:
	for t in Crowd.TYPES:
		var root: Node3D = (load(Crowd.MODEL % t) as PackedScene).instantiate()
		fn.call(t, root, _parts(root))
		root.free()

func test_every_citizen_has_joint_parts() -> void:
	_each_citizen(func(t: String, root: Node3D, parts: Dictionary) -> void:
		for j in JOINTS:
			assert_true(parts.has(j), "%s has a %s part" % [t, j])
		for old in ["Leg_L", "Arm_L"]:
			assert_false(parts.has(old), "%s: the stick limb %s is gone" % [t, old])
		assert_eq(parts.has("Tail"), ANIMALS.has(t), "%s: a tail exactly on animal-folk" % t))

func test_joints_sit_at_human_heights() -> void:
	_each_citizen(func(t: String, root: Node3D, parts: Dictionary) -> void:
		if not parts.has("Thigh_L") or not parts.has("Head"):
			return
		var H := _height(parts)
		var y := func(p: String) -> float: return (parts[p]["xf"] as Transform3D).origin.y / H
		var x := func(p: String) -> float: return (parts[p]["xf"] as Transform3D).origin.x
		var checks := {"Thigh_L": [0.44, 0.56], "Shin_L": [0.24, 0.32], "UpperArm_L": [0.76, 0.86],
			"Forearm_L": [0.56, 0.68], "Head": [0.82, 0.90], "Body": [0.44, 0.56]}
		for p in checks:
			var v: float = y.call(p)
			assert_true(v >= checks[p][0] and v <= checks[p][1], "%s: %s joint at %.3f of the height (%s)" % [t, p, v, checks[p]])
		for side in ["L", "R"]:
			var sg := 1.0 if side == "L" else -1.0   # facing +Z, the left side is +X
			assert_true(x.call("Thigh_" + side) * sg > 0.03, "%s: hip %s on its side" % [t, side])
			assert_true(x.call("UpperArm_" + side) * sg > x.call("Thigh_" + side) * sg, "%s: shoulders wider than hips (%s)" % [t, side])
			assert_true(absf(x.call("Shin_" + side) - x.call("Thigh_" + side)) < 0.04, "%s: knee under the hip (%s)" % [t, side])
		assert_true(H > 1.4 and H < 2.05, "%s: %.2f m tall" % [t, H]))

func test_head_ratio() -> void:
	_each_citizen(func(t: String, root: Node3D, parts: Dictionary) -> void:
		if not parts.has("Head"):
			return
		var H := _height(parts)
		var head := _bounds(parts["Head"])
		var r := H / head.size.y
		assert_true(r >= 6.2 and r <= 8.2, "%s: %.2f heads tall (6.2 .. 8.2; v4.2 §7c: people 7.5)" % [t, r])
		var body := _bounds(parts["Body"])
		assert_true(body.size.x / H > 0.17, "%s: a torso with shoulders (%.2f of the height wide)" % [t, body.size.x / H]))

func test_triangle_budget_and_detail() -> void:
	_each_citizen(func(t: String, root: Node3D, parts: Dictionary) -> void:
		var n := _tris(root)
		assert_true(n <= BUDGET, "%s: %d triangles <= %d" % [t, n, BUDGET])
		assert_true(n >= 2500, "%s: %d triangles of detail (not wooden blocks)" % [t, n]))

func test_faces_hands_and_soles() -> void:
	_each_citizen(func(t: String, root: Node3D, parts: Dictionary) -> void:
		if not parts.has("Head"):
			return
		var head := _materials(parts["Head"])
		assert_true(head.any(func(m): return m.begins_with("Skin")), "%s: the head is tinted skin or fur" % t)
		assert_true(head.has("Pupil") or head.has("EyeWhite"), "%s: eyes with pupils (v4.2 §7c: painted on the eyeball)" % t)
		assert_true(head.size() >= 4, "%s: a face of several materials %s" % [t, head])
		if HUMANS.has(t):
			assert_true(head.has("EyeWhite") and head.has("SkinLip") and (head.has("Hair") or head.has("ClothB")), "%s: eyes, lips and hair %s" % [t, head])
			assert_true(_materials(parts["Shin_L"]).has("Sole"), "%s: shoes with soles" % t)
		var fore := _materials(parts["Forearm_L"])
		assert_true(fore.size() >= 2, "%s: a sleeve and a hand on the forearm %s" % [t, fore])
		var hand := _bounds(parts["Forearm_L"], false)
		var wrist_drop: float = (parts["Forearm_L"]["xf"] as Transform3D).origin.y - hand.position.y
		assert_true(wrist_drop > 0.3, "%s: the forearm reaches down to a hand (%.2f m below the elbow)" % [t, wrist_drop])
		if ANIMALS.has(t):
			assert_true(head.has("Nose") and head.any(func(m): return m.contains("Ear")), "%s: a muzzle nose and ears %s" % [t, head]))

# ------------------------------------------------------------------ the walk
func _crowd(n: int = 21) -> Array:
	var pl := Node3D.new()
	tree.root.add_child(pl)
	pl.position = Vector3(60, 0, 60)
	var c := Crowd.new()
	tree.root.add_child(c)
	var path := PackedVector2Array([Vector2(-20, -20), Vector2(20, -20), Vector2(20, 20), Vector2(-20, 20)])
	c.setup([path], n, null, pl, [], 7)
	return [c, pl]

func _free(nodes: Array) -> void:
	for n in nodes:
		n.queue_free()
	await tree.process_frame

func test_walking_bends_knees_and_elbows() -> void:
	var nodes := _crowd()
	var c: Crowd = nodes[0]
	for p in c.people:
		p["pause"] = 0.0
	var knee := {}
	var elbow := {}
	var hip := {}
	var head := {}
	for f in 60:
		for p in c.people:
			p["pause"] = 0.0
		c._process(1.0 / 30.0)
		for i in c.people.size():
			var j: Dictionary = c.people[i]["joints"]
			for d in [knee, elbow, hip, head]:
				if not d.has(i):
					d[i] = [INF, -INF]
			knee[i] = [minf(knee[i][0], j["Shin_L"]), maxf(knee[i][1], j["Shin_L"])]
			elbow[i] = [minf(elbow[i][0], j["Forearm_R"]), maxf(elbow[i][1], j["Forearm_R"])]
			hip[i] = [minf(hip[i][0], j["Thigh_L"]), maxf(hip[i][1], j["Thigh_L"])]
			head[i] = [minf(head[i][0], j["Head"]), maxf(head[i][1], j["Head"])]
	for i in c.people.size():
		var t: String = c.people[i]["type"]
		assert_true(knee[i][1] > 0.6 and knee[i][0] < 0.25, "%s %d: the knee bends in the swing (%.2f .. %.2f rad)" % [t, i, knee[i][0], knee[i][1]])
		assert_true(elbow[i][1] > 0.3 and elbow[i][1] - elbow[i][0] > 0.12, "%s %d: the elbow bends with the arm swing (%.2f .. %.2f)" % [t, i, elbow[i][0], elbow[i][1]])
		assert_true(hip[i][1] - hip[i][0] > 0.5, "%s %d: the thigh swings (%.2f rad)" % [t, i, hip[i][1] - hip[i][0]])
		assert_true(head[i][1] - head[i][0] > 0.02, "%s %d: the head bobs" % [t, i])
	await _free(nodes)

func test_feet_stay_on_the_ground_and_lift() -> void:
	var nodes := _crowd()
	var c: Crowd = nodes[0]
	var lo := {}
	var hi := {}
	for f in 60:
		for p in c.people:
			p["pause"] = 0.0
		c._process(1.0 / 30.0)
		for i in c.people.size():
			var feet: Vector2 = c.people[i]["feet"]
			lo[i] = minf(lo.get(i, INF), minf(feet.x, feet.y))
			hi[i] = maxf(hi.get(i, -INF), maxf(feet.x, feet.y))
			assert_true(minf(feet.x, feet.y) > -0.02 and minf(feet.x, feet.y) < 0.03, "%s %d: one foot on the ground (%s)" % [c.people[i]["type"], i, feet])
	for i in c.people.size():
		assert_true(hi[i] > 0.06, "%s %d: the swinging foot lifts (%.3f m)" % [c.people[i]["type"], i, hi[i]])
	# standing still: both feet down, limbs at rest
	for p in c.people:
		p["pause"] = 5.0
	for f in 10:
		c._process(1.0 / 30.0)
	for i in c.people.size():
		var feet: Vector2 = c.people[i]["feet"]
		assert_true(absf(feet.x) < 0.03 and absf(feet.y) < 0.03, "%s %d: both feet down while standing (%s)" % [c.people[i]["type"], i, feet])
	await _free(nodes)

func test_crowd_draws_each_part_once_per_type() -> void:
	var nodes := _crowd()
	var c: Crowd = nodes[0]
	for t in c._mm:
		for part in c._mm[t]:
			var mm: MultiMesh = c._mm[t][part]
			assert_eq(mm.mesh.get_surface_count(), 1, "%s %s: one draw call (surfaces merged)" % [t, part])
	await _free(nodes)

func test_vendors_use_the_new_models() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	var m: Market = w.find_child("Market", true, false)
	for v in m.vendors:
		var body: Node3D = v["node"]
		# (v4.8: the parts that do not move are one mesh in the street, so the knees are looked for in the model)
		var model: Node3D = load(Market.C % v["data"][2]).instantiate()
		assert_true(model.find_child("Shin_L", true, false) != null and model.find_child("Forearm_R", true, false) != null,
			"vendor %s has knees and elbows" % v["data"][0])
		assert_eq(_triangles(body), _triangles(model), "vendor %s: every part of the model is in the street" % v["data"][0])
		assert_true(v["arm"] != null and v["arm"].get_parent() == v["upper"], "vendor %s bends the arm at the elbow" % v["data"][0])
		model.free()
	w.queue_free()
	await tree.process_frame

func _triangles(root: Node) -> int:
	var n := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				n += mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX].size() / 3
	return n

# ------------------------------------------------------------------ protagonists and NPCs
func test_protagonists_and_npcs() -> void:
	var roles: Array = load("res://data/roles.gd").ORDER
	assert_eq(Characters.HEROES.keys(), roles, "a protagonist for each of the six roles")
	assert_eq(Characters.NPCS.size(), 4, "four supporting NPCs")
	var names := {"researcher": "서윤하", "commercial": "바레크 오", "explorer": "미르 안", "engineer": "도하 킴",
		"mercenary": "카야 렌", "archaeologist": "이오 바스"}
	for id in names:
		assert_eq(Characters.HEROES[id]["name"], names[id], "%s is %s" % [id, names[id]])
	for id in ["npc_victor", "npc_hana", "npc_archivist", "npc_lyra_analyst"]:
		assert_true(Characters.NPCS.has(id), id + " listed")
	for id in Characters.all_ids():
		var portrait := Characters.portrait(id)
		assert_true(ResourceLoader.exists(portrait), "%s portrait %s" % [id, portrait])
		if ResourceLoader.exists(portrait):
			var img: Image = (load(portrait) as Texture2D).get_image()
			assert_eq(img.get_size(), Vector2i(512, 512), id + " portrait is 512x512")
			assert_true(img.get_pixel(2, 2).a < 0.05, id + " portrait background is transparent")
			assert_true(img.get_pixel(256, 200).a > 0.9, id + " portrait shows the face in the middle")
		var model := Characters.model(id)
		assert_true(ResourceLoader.exists(model), "%s model %s" % [id, model])
		if not ResourceLoader.exists(model):
			continue
		var root: Node3D = (load(model) as PackedScene).instantiate()
		var parts := _parts(root)
		assert_true(parts.has("Head") and parts.has("Body"), id + " has a head and a body")
		var H := 0.0
		var toes := Vector3.ZERO
		var n := 0
		for k in parts:
			var box := _bounds(parts[k], false)
			H = maxf(H, box.end.y)
			if k.begins_with("Shin"):
				var mesh: Mesh = parts[k]["mi"].mesh
				for s in mesh.get_surface_count():
					for v in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
						var q: Vector3 = parts[k]["xf"] * v
						if q.y < 0.09:
							toes += q
							n += 1
		assert_true(H > 1.4 and H < 2.3, "%s is %.2f m tall" % [id, H])
		if n > 0:   # the archivist floats; walking characters face +Z
			assert_true(toes.z / n > 0.015, "%s faces +Z (toes %s)" % [id, toes / n])
		root.free()
