extends "res://tests/test_case.gd"
## v4.8 P6: Nova Terra took 1285 draw calls at low quality facing the city (other planets 120-180): its
## models came as one mesh per material and part, a colony of 206 of them, twelve vendors of 40. Plain
## surfaces (one colour, no texture) are now one: their colour, roughness, metal and glow ride in the
## vertices (FlatBatch, shaders/flat*.gdshader), merged as the models are imported (tools/flat_import.gd).

const T := "res://assets/thirdparty/"
const M := "res://assets/models/market/"
## model -> [surfaces at most, triangles as authored, box from, box to]
const MODELS := {
	T + "colony_overview": [4, 75204], T + "dome_hab": [1, 4600], T + "cyl_hab": [1, 4268], T + "radar_dome": [3, 6016],
	T + "rover_long": [1, 9148], T + "beacon": [1, 754], T + "quadcopter": [5, 568],
	M + "stall": [1, 6452], M + "fruit_basket": [1, 4290], M + "crate_stack": [3, 5268], M + "lantern_string": [1, 1044],
	M + "holo_sign": [3, 846], M + "cargo_drone": [5, 1080], M + "shuttle": [1, 848], M + "mission_board": [4, 714],
	M + "workshop": [5, 1988], M + "specimen_lab": [5, 3380]}

func _meshes(n: Node) -> Array:
	return n.find_children("*", "MeshInstance3D", true, false)

func test_city_models_are_a_few_draws_and_lose_nothing() -> void:
	for path in MODELS:
		var root: Node3D = (load(path + ".glb") as PackedScene).instantiate()
		var surfaces := 0
		var tris := 0
		for mi in _meshes(root):
			surfaces += mi.mesh.get_surface_count()
			for s in mi.mesh.get_surface_count():
				tris += mi.mesh.surface_get_array_index_len(s) / 3
				assert_true(mi.mesh.surface_get_material(s) != null, path.get_file() + " has a material on every surface")
		assert_true(surfaces <= MODELS[path][0], "%s: %d surfaces (at most %d)" % [path.get_file(), surfaces, MODELS[path][0]])
		assert_eq(tris, MODELS[path][1], path.get_file() + " has all its triangles")
		root.free()

## The colony in its place: where its buildings stand did not move.
func test_the_colony_stands_where_it_stood() -> void:
	var root: Node3D = (load(T + "colony_overview.glb") as PackedScene).instantiate()
	var box := AABB()
	var first := true
	for mi in _meshes(root):
		var b: AABB = FlatBatch.relative(mi, root) * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	root.free()
	for i in 3:
		assert_near(box.position[i], COLONY.position[i], 0.05, "box from [%d]" % i)
		assert_near(box.end[i], COLONY.end[i], 0.05, "box to [%d]" % i)

const COLONY := AABB(Vector3(-20.9, 0.0, -26.864), Vector3(45.5, 9.985, 54.127))

## What spins keeps its own mesh: the quadcopter's rotors (its animation) and the drones' (Market).
func test_moving_parts_stay_apart() -> void:
	var drone: Node3D = (load(M + "cargo_drone.glb") as PackedScene).instantiate()
	assert_eq(drone.find_children("Rotor_*", "MeshInstance3D", true, false).size(), 4, "four rotors with a mesh each")
	drone.free()
	var quad: Node3D = (load(T + "quadcopter.glb") as PackedScene).instantiate()
	var ap: AnimationPlayer = quad.find_children("*", "AnimationPlayer", true, false)[0]
	var anim := ap.get_animation(ap.get_animation_list()[0])
	assert_eq(anim.get_track_count(), 4, "four rotors turn")
	for t in anim.get_track_count():
		var node := ap.get_node(ap.root_node).get_node_or_null(NodePath(anim.track_get_path(t).get_concatenated_names()))
		var has: bool = node != null and (_meshes(node) + [node]).any(func(n): return n is MeshInstance3D and n.mesh != null)
		assert_true(has, "%s turns a mesh" % anim.track_get_path(t))
	quad.free()

## A plain material's look survives the trip through the vertices.
func test_a_plain_material_packs_and_unpacks() -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color("#6999bf")
	m.roughness = 0.08
	m.metallic = 0.3
	m.emission_enabled = true
	m.emission = Color("#6999bf")
	m.emission_energy_multiplier = 2.5
	assert_true(FlatBatch.is_flat(m))
	var back := FlatBatch.unpack(FlatBatch.pack(m, FlatBatch.Slot.GLOW))
	assert_eq(back["albedo"].to_html(false), "6999bf")
	assert_near(back["roughness"], 0.08, 0.003)
	assert_near(back["metallic"], 0.3, 0.003)
	assert_near(back["emission"], 2.5, 0.04)
	assert_eq(back["slot"], FlatBatch.Slot.GLOW)
	for change in [{"albedo_texture": PlaceholderTexture2D.new()}, {"transparency": 1}, {"shading_mode": 0}, {"normal_enabled": true}, {"rim_enabled": true}]:
		var other: StandardMaterial3D = m.duplicate()
		for k in change:
			other.set(k, change[k])
		assert_false(FlatBatch.is_flat(other), "not plain: %s" % [change.keys()])

func _city(quality: String) -> Node:
	GameState.reset()
	GameState.quality = quality
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("novaterra")
	return w

func _surfaces(n: Node) -> int:
	var out := 0
	for mi in _meshes(n):
		out += mi.mesh.get_surface_count() if mi.mesh else 0
	return out

func test_the_whole_city_is_few_draws() -> void:
	for quality in ["low", "high"]:
		var w: Node = await _city(quality)
		var city: Node = w.find_child("NovaTerra", true, false)
		var n := _surfaces(city)
		assert_true(n <= 260, "%s: %d surfaces in the city's models (1190 before v4.8 at low)" % [quality, n])
		var m: Market = city.find_child("Market", true, false)
		for v in m.vendors:
			assert_true(_surfaces(v["node"]) <= 6, "%s: vendor %s is %d draws" % [quality, v["data"][0], _surfaces(v["node"])])
		w.queue_free()
		await tree.process_frame

## The vendors still look along the street, lift a hand and lay their tails along the stall.
func test_vendors_still_move() -> void:
	var w: Node = await _city("low")
	var m: Market = w.find_child("Market", true, false)
	for v in m.vendors:
		assert_true(v["head"] is MeshInstance3D and v["head"].mesh != null, "%s: the head is its own mesh" % v["data"][0])
		assert_true(v["upper"] is MeshInstance3D and v["upper"].is_ancestor_of(v["arm"]), "%s: the forearm hangs on the upper arm" % v["data"][0])
	assert_true(m.vendors.any(func(v): return v["tail"] is MeshInstance3D and absf(v["tail"].rotation.y - Market.VENDOR_TAIL) < 0.01), "a tail along the stall")
	w.queue_free()
	await tree.process_frame

## Every stall has its own cloth.
func test_stalls_keep_their_cloths() -> void:
	var w: Node = await _city("low")
	var m: Market = w.find_child("Market", true, false)
	for k in 12:
		var mi: MeshInstance3D = _meshes(m.stalls[k])[0]
		var mat := mi.get_active_material(0) as ShaderMaterial
		assert_true(mat != null, "stall %d is one flat surface" % k)
		if mat:
			assert_eq(Color(mat.get_shader_parameter("cloth")).to_html(false), Market.CLOTH[k % Market.CLOTH.size()].substr(1), "stall %d's cloth" % k)
	w.queue_free()
	await tree.process_frame

## A turned, a mirrored and a plain part: one colour, and one with a texture (it keeps its tangents).
func _parts(meshes: Array) -> Node3D:
	var root := Node3D.new()
	for i in meshes.size():
		for x in [Transform3D.IDENTITY, Transform3D(Basis(Vector3(1, 1, 0).normalized(), 1.1), Vector3(2, 0, i)), Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3(-2, 0, i))]:
			var mi := MeshInstance3D.new()
			mi.mesh = meshes[i]
			mi.transform = x
			root.add_child(mi)
	return root

func _merged_arrays(root: Node3D) -> Array:
	FlatBatch.merge(root)
	var out := []
	for mi in _meshes(root):
		for s in mi.mesh.get_surface_count():
			out.append(mi.mesh.surface_get_arrays(s))
	root.free()
	return out

## Reading a mesh back waits for the graphics card (0.6 ms a surface in a browser, 0.4 s for the town's
## twelve vendors): while the town is built each surface is read once, and what is kept stays as it was.
func test_a_shared_model_is_read_once_while_the_town_is_built() -> void:
	var textured := StandardMaterial3D.new()
	textured.albedo_texture = PlaceholderTexture2D.new()
	var meshes := []
	for m in [StandardMaterial3D.new(), textured]:
		var box := ArrayMesh.new()
		box.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
		box.surface_set_material(0, m)
		meshes.append(box)
	var alone := _merged_arrays(_parts(meshes))
	FlatBatch.keep(true)
	var before := FlatBatch.reads
	var first := _merged_arrays(_parts(meshes))
	var second := _merged_arrays(_parts(meshes))
	assert_eq(FlatBatch.reads - before, 2, "each mesh read once")
	FlatBatch.keep(false)
	assert_true(first == alone, "the same mesh from what is kept")
	assert_true(second == alone, "... and again: nothing changed what is kept")
	before = FlatBatch.reads
	_merged_arrays(_parts(meshes))
	assert_eq(FlatBatch.reads - before, 6, "nothing is kept afterwards")

func test_the_town_reads_its_people_once() -> void:
	var before := FlatBatch.reads
	var w: Node = await _city("low")
	var read := FlatBatch.reads - before
	assert_false(FlatBatch.keeping(), "nothing kept once the town is built")
	w.queue_free()
	await tree.process_frame
	var models := {"res://assets/models/characters/city_elena.glb": true, "res://assets/models/characters/city_victor.glb": true}
	for d in Market.VENDORS:
		models[Market.C % d[2]] = true
		models[Market.C % (d[2] + "_lod")] = true
	var there := 0
	for path in models:
		if ResourceLoader.exists(path):
			var body: Node3D = load(path).instantiate()
			there += _surfaces(body)
			body.free()
	assert_true(there > 200, "the people's models are there")
	assert_true(read <= there + 20, "%d surfaces read, the people's models have %d" % [read, there])
