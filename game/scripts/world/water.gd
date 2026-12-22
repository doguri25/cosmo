class_name Water
extends RefCounted
## Builds liquid materials and the planet-wide sea plane (ocean + lakes share one level).

const KIND := {"water": 0, "lava": 1, "methane": 2, "plasma": 3, "blackwater": 4, "acid": 5}
static var _noise: NoiseTexture2D = null

static func noise_tex() -> NoiseTexture2D:
	if _noise == null:
		_noise = NoiseTexture2D.new()
		_noise.width = 256
		_noise.height = 256
		_noise.seamless = true
		_noise.generate_mipmaps = true
		var fn := FastNoiseLite.new()
		fn.frequency = 0.02
		_noise.noise = fn
	return _noise

static func material(color: Color, emissive: Color, kind: String, emission: float = 0.4, alpha: float = 0.82) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/water.gdshader")
	m.set_shader_parameter("liquid_color", color)
	m.set_shader_parameter("emissive_color", emissive)
	m.set_shader_parameter("emission_strength", emission)
	m.set_shader_parameter("alpha", alpha)
	m.set_shader_parameter("kind", KIND.get(kind, 0))
	m.set_shader_parameter("noise_tex", noise_tex())
	return m

## v4.8 §G9: how much foam a liquid makes along its shore, and its colour toward white.
const FOAM := {"water": [0.85, 0.85], "methane": [0.6, 0.75], "blackwater": [0.45, 0.35], "acid": [0.6, 0.6], "plasma": [0.0, 0.5]}

## hf (v4.8 §G9): the map's heights, for the shallows and the foam along the shore.
static func sea_plane(planet: Dictionary, water_level: float, hf: HeightField = null) -> MeshInstance3D:
	var liq: Dictionary = planet["liquid"]
	var pm := PlaneMesh.new()
	pm.size = Vector2(HeightField.SIZE, HeightField.SIZE)
	pm.subdivide_width = 96
	pm.subdivide_depth = 96
	var kind: String = liq["kind"]
	if kind == "lava":   # v4.1: a crusted lava sea with glowing cracks in slow convection cells
		pm.material = LavaLook.sea_material(LavaLook.low_quality())
	else:
		var m := material(Color(liq["color"]), Color(liq["emissive"]), kind, 0.8 if kind == "plasma" else 0.35)
		if hf != null:
			var c := Color(liq["color"])
			var f: Array = FOAM.get(kind, [0.5, 0.6])
			m.set_shader_parameter("height_tex", GroundLook.height_texture(hf))
			m.set_shader_parameter("shore", 1 if LavaLook.low_quality() else 2)
			m.set_shader_parameter("shallow_color", c.lightened(0.35).lerp(Color(planet["ground"]["sand"]), 0.3))
			m.set_shader_parameter("foam_color", c.lerp(Color.WHITE, f[1]))
			m.set_shader_parameter("foam", f[0])
		pm.material = m
	var mi := MeshInstance3D.new()
	mi.name = "Sea"
	mi.mesh = pm
	mi.position.y = water_level
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
