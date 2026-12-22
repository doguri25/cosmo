class_name ModelLib
extends RefCounted
## Helpers for Blender-generated models: extract mesh parts for MultiMesh use and
## recolour the shared material slots ("Skin", "Glow", "Bark", "Stalk", "Dark").

static var _parts_cache := {}
static var _font: Font = null

## Returns [{mesh: Mesh, xform: Transform3D}] for every MeshInstance3D in the glb,
## with transforms relative to the scene root.
static func parts(path: String) -> Array:
	if _parts_cache.has(path):
		return _parts_cache[path]
	var out := []
	var ps: PackedScene = load(path)
	if ps == null:
		return out
	var root: Node = ps.instantiate()
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != root and n is Node3D:
			xf = (n as Node3D).transform * xf
			n = n.get_parent()
		out.append({"mesh": mi.mesh, "xform": xf})
	root.free()
	_parts_cache[path] = out
	return out

## Material for a slot name with the given tint. Glow gets emission in the same hue.
static func tinted(base: Material, skin: Color, glow: Color) -> Material:
	var name := base.resource_name if base else ""
	if name.begins_with("RockBaked"):   # v4.2 Blender rocks: baked normals / AO, moss and dust (RockLook)
		return RockLook.material(skin, glow)
	var m := StandardMaterial3D.new()
	m.roughness = 0.8
	if name.begins_with("Glow"):
		m.albedo_color = glow
		m.emission_enabled = true
		m.emission = glow
		m.emission_energy_multiplier = 1.6
		m.roughness = 0.35
	elif name.begins_with("Skin"):
		m.albedo_color = skin
	elif base is BaseMaterial3D:
		m.albedo_color = (base as BaseMaterial3D).albedo_color
		m.roughness = (base as BaseMaterial3D).roughness
	else:
		m.albedo_color = skin
	return m

## Instantiates a glb and overrides each surface material with a tinted copy.
static func instance_tinted(path: String, skin: Color, glow: Color) -> Node3D:
	var ps: PackedScene = load(path)
	var n: Node3D = ps.instantiate()
	recolor(n, skin, glow)
	return n

static func recolor(n: Node, skin: Color, glow: Color) -> void:
	var cache := {}
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var base := mesh.surface_get_material(s)
			var key := base.resource_name if base else "none"
			if not cache.has(key):
				cache[key] = tinted(base, skin, glow)
			mi.set_surface_override_material(s, cache[key])

static func korean_font() -> Font:
	if _font == null:
		# v4.8: the world's labels are drawn far smaller than their letters are made: without mipmaps strokes
		# dropped out and came back as one moved (its own copy: the UI's letters are drawn 1:1, no mipmaps)
		_font = load("res://assets/fonts/Pretendard-SemiBold.otf").duplicate()
		(_font as FontFile).generate_mipmaps = true
	return _font

static func label3d(text: String, size: int = 48, col: Color = Color.WHITE) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = korean_font()
	l.font_size = size
	l.pixel_size = 0.01
	l.modulate = col
	l.outline_size = 8
	l.outline_modulate = Color(0, 0, 0, 0.7)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = false
	l.fixed_size = false
	Legible.watch(l)
	return l
