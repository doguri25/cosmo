@tool
class_name FlatBatch
extends RefCounted
## v4.8 P6: a model's meshes in as few draws as its materials allow. A model from a kit is a mesh per
## part and a surface per material, and each surface is a draw call: Nova Terra took 1285 of them at low
## quality, most for plain surfaces that differ in a colour. Those become one surface: the colour,
## roughness, metal and glow go into the vertices (pack, shaders/flat.gdshaderinc). Surfaces with a
## texture are joined where they share the material, glass and the like stay as they are.
## Used as the models are imported (tools/flat_import.gd: nothing to do in the game, and the merged mesh
## gets its own levels of detail) and by Market for its vendors, whose colours are only known then.
## A tool script without the game's other classes: the first import has not read those yet.

const SHADERS := {false: "res://shaders/flat.gdshader", true: "res://shaders/flat_two_sided.gdshader"}   # two-sided?
const NAME := "Flat"
enum Slot {NONE, CLOTH, GLOW}

static var reads := 0          # surfaces read back so far (tests)
static var _kept = null        # Mesh -> {surface: its arrays} while keep(true)

## A mesh is read back from the graphics card, which the browser waits for (0.6 ms a surface: 0.4 s for the
## town's twelve vendors), and the town's vendors and citizens share their models: between keep(true) and
## keep(false) each surface is read once.
static func keep(on: bool) -> void:
	_kept = {} if on else null

static func keeping() -> bool:
	return _kept != null

## surface_get_arrays(). Others may get the same arrays: change a duplicate.
static func arrays(mesh: Mesh, s: int) -> Array:
	if _kept != null and _kept.has(mesh) and _kept[mesh].has(s):
		return _kept[mesh][s]
	reads += 1
	var a := mesh.surface_get_arrays(s)
	if _kept != null:
		_kept.get_or_add(mesh, {})[s] = a
	return a

## Whether a material is one colour all over: nothing the vertices could not carry.
static func is_flat(m: Material) -> bool:
	var b := m as StandardMaterial3D
	if b == null or b.next_pass != null or b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	if b.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL or b.cull_mode == BaseMaterial3D.CULL_FRONT:
		return false
	if b.no_depth_test or b.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED or b.grow or b.blend_mode != BaseMaterial3D.BLEND_MODE_MIX:
		return false
	for feature in [b.normal_enabled, b.rim_enabled, b.clearcoat_enabled, b.anisotropy_enabled, b.ao_enabled, b.heightmap_enabled,
			b.subsurf_scatter_enabled, b.backlight_enabled, b.refraction_enabled, b.detail_enabled]:
		if feature:
			return false
	for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_ROUGHNESS, BaseMaterial3D.TEXTURE_EMISSION]:
		if b.get_texture(slot) != null:
			return false
	return true

## A plain material as the UV of its vertices.
static func pack(m: StandardMaterial3D, slot: int = Slot.NONE) -> Vector2:
	var c := m.albedo_color
	var glow := 0.0
	if m.emission_enabled:   # (it glows in its own colour: as bright as the material's)
		glow = m.emission_energy_multiplier * m.emission.get_luminance() / maxf(c.get_luminance(), 0.001)
	return Vector2(c.r8 * 65536 + c.g8 * 256 + c.b8, roundi(clampf(m.roughness, 0.0, 1.0) * 255.0) + roundi(clampf(m.metallic, 0.0, 1.0) * 255.0) * 256
		+ clampi(roundi(glow * 16.0), 0, 63) * 65536 + slot * 4194304)

static func unpack(uv: Vector2) -> Dictionary:
	var rgb := int(uv.x)
	var rest := int(uv.y)
	return {"albedo": Color8(rgb >> 16, (rgb >> 8) & 255, rgb & 255), "roughness": (rest & 255) / 255.0,
		"metallic": ((rest >> 8) & 255) / 255.0, "emission": ((rest >> 16) & 63) / 16.0, "slot": rest >> 22}

static func material(two_sided: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.resource_name = NAME
	m.shader = load(SHADERS[two_sided])
	return m

## A node's place in the space of `root`, an ancestor (or itself).
static func relative(n: Node, root: Node) -> Transform3D:
	var x := Transform3D.IDENTITY
	while n != root:
		if n is Node3D:
			x = (n as Node3D).transform * x
		n = n.get_parent()
	return x

## A surface's indices moved up by `base` (null: a mesh without them, `n` vertices in order). It runs over
## every vertex of a merged model (Crowd's as the city is built), so it stays on typed arrays.
static func shifted(indices, base: int, n: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if indices == null:
		out.resize(n)
		for i in n:
			out[i] = base + i
		return out
	if base == 0:
		return (indices as PackedInt32Array).duplicate()
	out = (indices as PackedInt32Array).duplicate()
	for i in out.size():
		out[i] += base
	return out

## Merges the meshes under `root`. `moving`: nodes that turn or travel on their own: what hangs on one
## stays with it, in its space. `slots`: {start of a material's name: Slot} for colours set later.
## `cells`: cuts what stands still into squares this wide (m; the camera then skips those behind it).
## `lods`: builds levels of detail (the import). Skinned and hidden meshes are left alone.
static func merge(root: Node3D, moving: Array = [], slots: Dictionary = {}, cells: float = 0.0, lods: bool = false) -> void:
	var homes := {}    # home node -> cell -> material key -> batch
	var doomed: Array[MeshInstance3D] = []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false) + ([root] if root is MeshInstance3D else []):
		if mi.mesh == null or mi.skin != null or not mi.visible or mi.mesh.get_blend_shape_count() > 0:
			continue
		var home: Node = mi
		while home != root and not moving.has(home):
			home = home.get_parent()
		var x := relative(mi, home)
		var cell := Vector2i.ZERO
		if cells > 0.0 and home == root:
			var c := x * mi.mesh.get_aabb().get_center()
			cell = Vector2i((Vector2(c.x, c.z) / cells).floor())
		var batches: Dictionary = homes.get_or_add(home, {}).get_or_add(cell, {})
		for s in mi.mesh.get_surface_count():
			_add(batches, mi, s, x, slots)
		doomed.append(mi)
	for mi in doomed:
		mi.material_override = null
		for s in mi.get_surface_override_material_count():
			mi.set_surface_override_material(s, null)
		mi.mesh = null
	for home: Node in homes:
		var n: int = homes[home].size()
		for cell in homes[home]:
			var mesh := _build(homes[home][cell], lods)
			if home is MeshInstance3D and n == 1:
				(home as MeshInstance3D).mesh = mesh
				continue
			var mi := MeshInstance3D.new()
			mi.name = NAME
			mi.mesh = mesh
			home.add_child(mi, true)
			mi.owner = root if root.owner == null else root.owner
	for mi in doomed:   # the emptied ones, and the plain nodes that held only them
		if not is_instance_valid(mi):
			continue   # (gone with its child)
		var n: Node = mi
		while n != root and n.get_child_count() == 0 and not moving.has(n) and n.get_script() == null \
				and (n.get_class() == "Node3D" or (n is MeshInstance3D and n.mesh == null)):
			var up := n.get_parent()
			up.remove_child(n)
			n.free()
			n = up

static func _add(batches: Dictionary, mi: MeshInstance3D, s: int, x: Transform3D, slots: Dictionary) -> void:
	var m := mi.get_active_material(s)
	var a := arrays(mi.mesh, s)
	var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var flat := is_flat(m)
	var two_sided := flat and (m as BaseMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED
	var key = two_sided if flat else (m if m != null else mi)
	if not batches.has(key):
		batches[key] = {"material": material(two_sided) if flat else m, "flat": flat, "v": PackedVector3Array(), "n": PackedVector3Array(),
			"t": PackedFloat32Array(), "uv": PackedVector2Array(), "uv2": PackedVector2Array(), "c": PackedColorArray(), "i": PackedInt32Array()}
	var b: Dictionary = batches[key]
	var base: int = b["v"].size()
	b["v"].append_array(x * verts)
	var basis := x.basis
	b["n"].append_array(Transform3D(basis.inverse().transposed(), Vector3.ZERO) * (a[Mesh.ARRAY_NORMAL] as PackedVector3Array))
	if flat:
		var slot := Slot.NONE
		for prefix in slots:
			if m.resource_name.begins_with(prefix):
				slot = slots[prefix]
		var uv := PackedVector2Array()
		uv.resize(verts.size())
		uv.fill(pack(m, slot))
		b["uv"].append_array(uv)
	else:
		for part in [["uv", Mesh.ARRAY_TEX_UV], ["uv2", Mesh.ARRAY_TEX_UV2]]:
			if a[part[1]] != null:
				b[part[0]].resize(base)   # (the ones before had none)
				b[part[0]].append_array(a[part[1]])
		if a[Mesh.ARRAY_TANGENT] != null:
			var t: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
			if not basis.is_equal_approx(Basis.IDENTITY):
				t = t.duplicate()
				for i in verts.size():
					var d := (basis * Vector3(t[i * 4], t[i * 4 + 1], t[i * 4 + 2])).normalized()
					t[i * 4] = d.x
					t[i * 4 + 1] = d.y
					t[i * 4 + 2] = d.z
			b["t"].append_array(t)
	var shades = a[Mesh.ARRAY_COLOR] if not flat or (m as BaseMaterial3D).vertex_color_use_as_albedo else null
	if shades != null or not b["c"].is_empty():
		_white(b["c"], base)
		if shades != null:
			b["c"].append_array(shades)
		else:
			_white(b["c"], base + verts.size())
	var idx := shifted(a[Mesh.ARRAY_INDEX], base, verts.size())
	if basis.determinant() < 0.0:   # mirrored: turn each triangle round
		idx.reverse()
	b["i"].append_array(idx)

static func _white(c: PackedColorArray, n: int) -> void:
	if c.size() < n:
		var w := PackedColorArray()
		w.resize(n - c.size())
		w.fill(Color.WHITE)
		c.append_array(w)

static func _build(batches: Dictionary, lods: bool) -> ArrayMesh:
	var im := ImporterMesh.new() if lods else null
	var out := ArrayMesh.new()
	for key in batches:
		var b: Dictionary = batches[key]
		var n: int = b["v"].size()
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = b["v"]
		arr[Mesh.ARRAY_NORMAL] = b["n"]
		arr[Mesh.ARRAY_INDEX] = b["i"]
		if b["t"].size() == n * 4:
			arr[Mesh.ARRAY_TANGENT] = b["t"]
		for part in [["uv", Mesh.ARRAY_TEX_UV], ["uv2", Mesh.ARRAY_TEX_UV2], ["c", Mesh.ARRAY_COLOR]]:
			if not b[part[0]].is_empty():
				if part[0] != "c":
					b[part[0]].resize(n)
				arr[part[1]] = b[part[0]]
		var label: String = b["material"].resource_name if b["material"] else ""
		if im:
			im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, b["material"], label)
		else:
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var s := out.get_surface_count() - 1
			out.surface_set_name(s, label)
			out.surface_set_material(s, b["material"])
	if im:
		im.generate_lods(60.0, 25.0, [])
		return im.get_mesh()
	return out
