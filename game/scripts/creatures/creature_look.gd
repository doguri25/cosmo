class_name CreatureLook
extends RefCounted
## v4.2 creature materials (spec v4.2 §6.1). The colour rule stays ModelLib.tinted's: "Skin" takes the
## species colour, names starting with "Glow" take the glow colour and emit, every other name keeps its
## own colour. On top of that the detailed Blender models (tools/blender/creature_kit.py) keep their
## baked atlas — albedo and normal map, the atlas is also the glow parts' emission texture — and their
## vertex colours (ambient occlusion). Materials are shared by the creatures of one species.
## The far model (creature_<archetype>_lod.glb) is exported without images and borrows the near
## model's atlas.

static var _cache := {}

## Instantiates a creature glb with tinted, textured materials. atlas: from atlas_of(near model) for
## a LOD model that has no images of its own.
static func instance(path: String, skin: Color, glow: Color, atlas: Dictionary = {}) -> Node3D:
	var ps: PackedScene = load(path)
	var n: Node3D = ps.instantiate()
	apply(n, path, skin, glow, atlas)
	return n

static func apply(n: Node, path: String, skin: Color, glow: Color, atlas: Dictionary = {}) -> void:
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var base := mesh.surface_get_material(s)
			var vcol: bool = (mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR) != 0
			var key := "%s|%s|%s|%s|%s|%s" % [path, base.resource_name if base else "", skin.to_html(), glow.to_html(),
				vcol, GameState.quality]
			if not _cache.has(key):
				_cache[key] = tinted(base, skin, glow, vcol, atlas)
			mi.set_surface_override_material(s, _cache[key])

## The near model's textures: {"albedo": Texture2D, "normal": Texture2D} (empty for old untextured models).
static func atlas_of(n: Node) -> Dictionary:
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = mi.mesh
		for s in mesh.get_surface_count():
			var b := mesh.surface_get_material(s) as BaseMaterial3D
			if b and b.albedo_texture:
				return {"albedo": b.albedo_texture, "normal": b.normal_texture if b.normal_enabled else null}
	return {}

static func tinted(base: Material, skin: Color, glow: Color, vertex_ao: bool, atlas: Dictionary = {}) -> Material:
	var m := ModelLib.tinted(base, skin, glow) as StandardMaterial3D
	var b := base as BaseMaterial3D
	var albedo: Texture2D = b.albedo_texture if b and b.albedo_texture else atlas.get("albedo")
	var normal: Texture2D = b.normal_texture if b and b.normal_enabled and b.normal_texture else atlas.get("normal")
	if albedo == null:
		return m   # an untextured model: exactly ModelLib.tinted
	m.albedo_texture = albedo
	if normal:
		m.normal_enabled = true
		m.normal_texture = normal
		m.normal_scale = 1.0
	if b:
		m.roughness = b.roughness   # wet jelly, dry bark, glossy eyes: the model decides
	m.vertex_color_use_as_albedo = vertex_ao
	if m.emission_enabled:
		m.emission_texture = albedo   # the glow parts' light has the baked veins and cells
		m.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY   # (add would wash the hue out to white)
	if GameState.quality == "low":   # v4.8 §G7: a lit edge in the same pass (high has Lighting.add_rim's)
		m.rim_enabled = true
		m.rim = 0.5
		m.rim_tint = 0.4
	if b and b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA   # see-through bells and slime
		m.albedo_color.a = b.albedo_color.a
	return m
