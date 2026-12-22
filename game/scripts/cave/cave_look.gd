class_name CaveLook
extends RefCounted
## v4.8 §G8: the cave's own materials: the rock of floor, walls and ceiling (shaders/cave_rock.gdshader)
## and the crystals (shaders/crystal.gdshader, also the surface's crystal clusters and prism plants).
## Three rock materials and one crystal material per cave, shared by all its pieces.

## how wet a planet's cave is: puddles, and the glaze of its rock (ice); others 0.5
const WET := {"glacies": 1.0, "thalassia": 0.9, "verdant": 0.8, "aether": 0.7, "abyssia": 0.8, "solaris": 0.05, "pyro": 0.1, "mnemosyne": 0.1,
	"meteora": 0.1, "terminus": 0.35}
## how bright the seams are; others 0.5
const SEAM := {"pyro": 1.5, "lumen": 0.9, "architect": 0.9, "abyssia": 0.8, "nyx": 0.8, "solaris": 0.3, "mnemosyne": 0.25}

static var _crystals := {}

## part: "floor", "wall" or "ceiling".
static func rock(planet: Dictionary, col: Color, glow: Color, part: String) -> ShaderMaterial:
	var q := RockLook._quality()
	var id := String(planet.get("id", ""))
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/cave_rock.gdshader")
	m.set_shader_parameter("rock_col", col.lightened(0.12) if part == "floor" else col)
	m.set_shader_parameter("seam_col", glow)
	m.set_shader_parameter("seam_glow", float(SEAM.get(id, 0.5)) * (0.5 if part == "floor" else 1.0))
	m.set_shader_parameter("wet", float(WET.get(id, 0.5)))
	m.set_shader_parameter("detail", 0.0 if q == "low" else 1.0)
	var mats := GroundLook.materials_for(planet)
	# (the floor: the planet's high ground, gravel or ice; walls and ceiling: its cliffs' rock)
	m.set_shader_parameter("layer", float(GroundLook.layer(mats[1] if part == "floor" else mats[3])))
	m.set_shader_parameter("foot", 1.0 if part == "wall" else 0.0)
	m.set_shader_parameter("ground_tex", GroundLook.texture(q))
	m.set_shader_parameter("detail_noise", Water.noise_tex())
	return m

## The crystal material of a colour (shared). root / root_len: where the model's foot is, in its own metres.
static func crystal(glow: Color, root: float = -0.35, root_len: float = 0.9, inner: float = 0.55) -> ShaderMaterial:
	var key := "%s|%.2f|%.2f|%.2f" % [glow.to_html(false), root, root_len, inner]
	if not _crystals.has(key):
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/crystal.gdshader")
		m.set_shader_parameter("color", glow)
		m.set_shader_parameter("root", root)
		m.set_shader_parameter("root_len", root_len)
		m.set_shader_parameter("inner", inner)
		_crystals[key] = m
	return _crystals[key]

## Puts one shared material on every surface of a kit piece.
static func put(n: Node, mat: Material) -> void:
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			mi.set_surface_override_material(s, mat)
