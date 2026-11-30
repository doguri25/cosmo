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

static func sea_plane(planet: Dictionary, water_level: float) -> MeshInstance3D:
	var liq: Dictionary = planet["liquid"]
	var pm := PlaneMesh.new()
	pm.size = Vector2(HeightField.SIZE, HeightField.SIZE)
	pm.subdivide_width = 96
	pm.subdivide_depth = 96
	var kind: String = liq["kind"]
	if kind == "lava":   # v4.1: a crusted lava sea with glowing cracks in slow convection cells
		pm.material = LavaLook.sea_material(LavaLook.low_quality())
	else:
		pm.material = material(Color(liq["color"]), Color(liq["emissive"]), kind, 0.8 if kind == "plasma" else 0.35)
	var mi := MeshInstance3D.new()
	mi.name = "Sea"
	mi.mesh = pm
	mi.position.y = water_level
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
