extends "res://tests/test_case.gd"
## v4.2 §2 and §7b: the realistic role and NPC portraits, the Arcadia's lander, and the detailed market
## props and shop facilities (tools/blender/gen_v42_portraits.py, gen_v42_lander.py, gen_v42_market.py).

const Characters = preload("res://data/characters.gd")
const LANDER := "res://assets/models/ship/lander.glb"
const LANDER_NODES := ["Hull", "Canopy", "Windows", "Lights", "NavLight_Port", "NavLight_Starboard", "Beacon"]
## The v3 props' boxes in Godot coordinates (x, y up, z = -Blender y): the crowd paths and the
## obstacle lists in market.gd were laid out round these, so the v4.2 models keep them.
const PROP_BOX := {
	"stall": [Vector3(-1.68, 0.0, -1.273), Vector3(1.68, 2.707, 1.929)],
	"crate_stack": [Vector3(-0.832, 0.0, -0.509), Vector3(1.406, 1.505, 0.906)],
	"fruit_basket": [Vector3(-0.41, 0.0, -0.41), Vector3(0.41, 0.755, 0.41)],
	"holo_sign": [Vector3(-0.75, 0.0, -0.32), Vector3(0.75, 2.99, 0.32)],
}
const TEXTURED := ["crate_stack", "holo_sign", "mission_board", "workshop", "specimen_lab"]

static func _tris(node: Node) -> int:
	var n := 0
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var arr: Array = node.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	for c in node.get_children():
		n += _tris(c)
	return n

## The merged box of every mesh in the scene, in the scene root's frame.
static func _box(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b: AABB = xf * (mi as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box

static func _materials(root: Node) -> Array:
	var out := []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			var m := mesh.surface_get_material(s)
			if m is BaseMaterial3D and not out.has(m):
				out.append(m)
	return out

# ------------------------------------------------------------------ portraits (§2)
func test_portraits_are_photographic_busts() -> void:
	for id in Characters.all_ids():
		var path := Characters.portrait(id)
		assert_true(ResourceLoader.exists(path), "%s portrait exists" % id)
		if not ResourceLoader.exists(path):
			continue
		var img: Image = (load(path) as Texture2D).get_image()
		if img.is_compressed():
			img.decompress()
		assert_true(img.get_width() >= 512 and img.get_width() == img.get_height(), "%s portrait is square, 512 px or more" % id)
		var w := img.get_width()
		var k := w / 512.0
		# transparent background (the role card and the dialogue frame draw their own backdrop)
		for c in [Vector2i(2, 2), Vector2i(w - 3, 2)]:
			assert_true(img.get_pixelv(c).a < 0.05, "%s: corner %s is transparent" % [id, c])
		assert_true(img.get_pixel(int(256 * k), int(200 * k)).a > 0.9, id + ": the face fills the middle")
		# a photographic render: smooth shading in many tones over a bust that fills the frame
		var tones := {}
		var opaque := 0
		var soft := 0
		for y in range(0, w, 2):
			for x in range(0, w, 2):
				var p := img.get_pixel(x, y)
				if p.a > 0.99:
					opaque += 1
					tones[p.to_rgba32() >> 8] = true
				elif p.a > 0.05:
					soft += 1
		var cover := opaque / float((w / 2) * (w / 2))
		var want := 6000 if id == "npc_archivist" else 9000   # the archive construct is stone and crystal: no skin, no hair
		assert_true(tones.size() >= want, "%s: photographic shading (%d tones in the sampled bust)" % [id, tones.size()])
		assert_true(cover > 0.3 and cover < 0.8, "%s: the bust fills the frame (%.2f)" % [id, cover])
		assert_true(soft > 700, "%s: soft edges (hair, fur, depth of field: %d)" % [id, soft])

# ------------------------------------------------------------------ the lander (§7b)
func test_lander_model_nodes_budget_and_footprint() -> void:
	assert_true(ResourceLoader.exists(LANDER), "lander.glb exists")
	var root: Node3D = (load(LANDER) as PackedScene).instantiate()
	for n in LANDER_NODES:
		assert_true(root.find_child(n, true, false) != null, "lander node " + n)
	var tris := _tris(root)
	assert_true(tris >= 8000 and tris <= 30000, "lander triangle budget 8k..30k (%d)" % tris)
	var box := _box(root)
	# the CC0 crew lander it replaces: +-3.88 m, 6.35 m tall; POD_SHELTER_R, near_pod, the light beam
	# and the 3.6 m collision cylinder were sized for it
	assert_true(absf(box.position.y) < 0.02, "the foot pads stand on the ground (min y %.3f)" % box.position.y)
	assert_true(box.end.y > 5.5 and box.end.y <= 6.4, "about as tall as the old pod (%.2f m)" % box.end.y)
	for v in [box.position.x, box.position.z, box.end.x, box.end.z]:
		assert_true(absf(v) <= 3.9, "inside the old footprint (%.2f)" % v)
	assert_true(box.size.x > 6.0 and box.size.z > 6.0, "the legs spread like the old pod's (%.1f x %.1f)" % [box.size.x, box.size.z])
	var hull: MeshInstance3D = root.find_child("Hull", true, false)
	var m: BaseMaterial3D = hull.mesh.surface_get_material(0) if hull else null
	assert_true(m != null and m.albedo_texture != null and m.normal_texture != null, "the hull carries baked albedo and normal maps")
	if m and m.albedo_texture:
		assert_true(m.albedo_texture.get_width() <= 2048, "albedo at most 2048 px")
		assert_true(m.albedo_texture.get_image().is_compressed(), "albedo is VRAM-compressed")
	if m and m.normal_texture:
		assert_true(m.normal_texture.get_image().is_compressed(), "normal map is VRAM-compressed")
	root.free()

func test_pod_uses_the_lander() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/world/planet_world.gd")
	var body := src.get_slice("func _build_pod()", 1).get_slice("\nfunc ", 0)
	assert_true(body.contains("res://assets/models/ship/lander.glb"), "_build_pod instantiates the v4.2 lander")
	assert_false(body.contains("crew_lander"), "the CC0 crew lander is no longer the pod")

func test_generated_models_import_with_lods() -> void:
	for p in [LANDER, "res://assets/models/market/stall.glb", "res://assets/models/market/crate_stack.glb",
			"res://assets/models/market/workshop.glb", "res://assets/models/market/specimen_lab.glb",
			"res://assets/models/market/mission_board.glb"]:
		var imp := FileAccess.get_file_as_string(p + ".import")
		assert_true(imp.contains("meshes/generate_lods=true"), p + " imports with mesh LODs")

# ------------------------------------------------------------------ market props and shops (§7b)
func test_market_props_keep_their_footprint() -> void:
	for name in PROP_BOX:
		var root: Node3D = (load("res://assets/models/market/%s.glb" % name) as PackedScene).instantiate()
		var box := _box(root)
		var want: Array = PROP_BOX[name]
		var lo: Vector3 = want[0]
		var hi: Vector3 = want[1]
		for i in 3:
			assert_near(box.position[i], lo[i], 0.05, "%s box min[%d] unchanged" % [name, i])
			assert_near(box.end[i], hi[i], 0.05, "%s box max[%d] unchanged" % [name, i])
		var tris := _tris(root)
		assert_true(tris > (2000 if name != "holo_sign" else 600), "%s is detailed (%d triangles)" % [name, tris])
		assert_true(tris <= 7000, "%s stays in budget (%d)" % [name, tris])
		root.free()

func test_stall_keeps_the_recolour_slots() -> void:
	# market.gd gives each stall its cloth and lamp colour; the stall must still offer them. v4.8: its
	# materials are one surface (FlatBatch), the slots are marked in its vertices
	var root: Node3D = (load("res://assets/models/market/stall.glb") as PackedScene).instantiate()
	var slots := {}
	var looks := {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for uv in mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]:
			slots[FlatBatch.unpack(uv)["slot"]] = true
			looks[uv] = true
	assert_true(slots.has(FlatBatch.Slot.CLOTH), "stall has a Cloth slot (%s)" % [slots.keys()])
	assert_true(slots.has(FlatBatch.Slot.GLOW), "stall has a Glow slot")
	assert_true(looks.size() >= 8, "stall has many looks for its flat recolour (%d)" % looks.size())
	root.free()

func test_textured_props_are_vram_compressed() -> void:
	for name in TEXTURED:
		var root: Node3D = (load("res://assets/models/market/%s.glb" % name) as PackedScene).instantiate()
		var textured := 0
		for m in _materials(root):
			if not m is BaseMaterial3D:
				continue   # (the plain ones, FlatBatch)
			for t in [m.albedo_texture, m.normal_texture]:
				if t != null:
					textured += 1
					assert_true(t.get_width() <= 1024, "%s: texture %d px" % [name, t.get_width()])
					assert_true(t.get_image().is_compressed(), "%s: %s is VRAM-compressed" % [name, t.resource_path])
		assert_true(textured >= 2, "%s carries textures (%d)" % [name, textured])
		root.free()

func test_shop_facilities_clear_the_crowd_paths() -> void:
	var NovaTerra = load("res://scripts/world/novaterra.gd")
	var shops: Array = NovaTerra.SHOPS
	assert_eq(shops.size(), 3, "mission board, workshop and specimen lab")
	var paths: Array = Market.paths()
	for spec in shops:
		var path := "res://assets/models/market/%s.glb" % spec[0]
		assert_true(ResourceLoader.exists(path), path)
		var root: Node3D = (load(path) as PackedScene).instantiate()
		var box := _box(root)
		var xf := Transform3D(Basis(Vector3.UP, float(spec[2])), Vector3(spec[1].x, 0, spec[1].z))
		var wb: AABB = xf * box
		var rect := Rect2(wb.position.x, wb.position.z, wb.size.x, wb.size.z)
		assert_true(_tris(root) >= 600, "%s has geometry" % spec[0])
		for pth in paths:
			var pts: PackedVector2Array = pth
			for i in pts.size():
				var a: Vector2 = pts[i]
				var b: Vector2 = pts[(i + 1) % pts.size()]
				for t in 21:
					var q := a.lerp(b, t / 20.0)
					assert_false(rect.grow(0.8).has_point(q), "%s at %s keeps 0.8 m clear of the crowd path near %s" % [spec[0], rect, q])
		root.free()
