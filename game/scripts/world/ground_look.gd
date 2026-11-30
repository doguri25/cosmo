class_name GroundLook
extends RefCounted
## Terrain material set-up (spec v3.2 §2.2): which ground materials a planet uses, its snow,
## its wet shore, and the terrain shader uniforms that follow from them and from the quality.
##
## Planet data (`ground` in data/planets.gd), both optional:
##   "materials": up to 4 names for the roles [base (flat lowland), alt (high ground),
##                shore (beach, river bed), slope (cliffs)]; names: sand/dust, soil/moss,
##                gravel/grit/ash, rock, snow/ice. Missing or unknown roles use the defaults.
##   "snow":      0..1, how far down the snow / frost reaches on gentle ground. Without the
##                field, cold climates get snow from their clear-weather temperature.

const TEXTURE := "res://assets/terrain/ground_materials.png"
## Texture2DArray layers, the order of tools/terrain/make_ground_textures.py
const MATERIALS := ["sand", "soil", "gravel", "rock", "snow"]
const ALIASES := {"dust": "sand", "moss": "soil", "ice": "snow", "grit": "gravel", "ash": "gravel"}
## tiling periods of the material textures (m): near / far blended by camera distance,
## low quality samples once at "low"; slope rock is projected triplanarly at "rock"
const ROLE_PERIOD := {"near": 2.0, "far": 23.0, "low": 3.0, "rock": 4.5}
## how strongly the shore band is wet, by liquid kind (lava scorches, it does not wet)
const WET := {"water": 1.0, "blackwater": 1.0, "methane": 0.8, "acid": 0.7, "plasma": 0.4, "lava": 0.0}

static func layer(name: String) -> int:
	return MATERIALS.find(ALIASES.get(name, name))

## The 4 role materials [base, alt, shore, slope] of a planet (defaults from its colours).
static func materials_for(p: Dictionary) -> Array:
	var g: Dictionary = p.get("ground", {})
	var out := _defaults(g)
	var given = g.get("materials", [])
	if given is Array:
		for i in mini(given.size(), 4):
			if given[i] is String and layer(given[i]) >= 0:
				out[i] = given[i]
	return out

static func _defaults(g: Dictionary) -> Array:
	var low := Color(g.get("low", "#556655"))
	var high := Color(g.get("high", "#888888"))
	var base := "gravel"
	if low.get_luminance() > 0.6:
		base = "snow"
	elif low.g > low.r * 1.08 and low.g > low.b * 1.08:
		base = "soil"
	elif low.r > low.b * 1.2 and low.get_luminance() > 0.3:
		base = "sand"
	var alt := "snow" if high.get_luminance() > 0.78 else "gravel"
	return [base, alt, "sand", "rock"]

## Snow / frost amount 0..1: the planet's "snow", else from the clear-weather temperature.
static func snow_for(p: Dictionary) -> float:
	var g: Dictionary = p.get("ground", {})
	if g.has("snow"):
		return clampf(float(g["snow"]), 0.0, 1.0)
	var t := float(p.get("weather", {}).get("clear", {}).get("temp", 15.0))
	return clampf((-10.0 - t) / 60.0, 0.0, 0.8)

static func wet_for(p: Dictionary) -> float:
	return float(WET.get(p.get("liquid", {}).get("kind", "water"), 1.0))

const TEXTURE_LOW := "res://assets/terrain/ground_materials_low.png"   # 512 px for phones
static var _tex := {}   # quality -> TextureLayered, decoded once per session (not on every warp)

static func texture(quality: String = "high") -> TextureLayered:
	var q := "low" if quality == "low" else "high"
	if not _tex.has(q):
		_tex[q] = load(TEXTURE_LOW if q == "low" else TEXTURE) as TextureLayered
	return _tex[q]

## v4.2 strata colours [a, b, c] for the cliff beds: the planet's `ground.strata` (three colours)
## when given, else drawn from its rock colour — a pale bed toward the sand, a dark one, and one
## toward the high ground's colour.
static func strata_colors(p: Dictionary) -> Array:
	var g: Dictionary = p.get("ground", {})
	var given = g.get("strata", [])
	if given is Array and given.size() >= 3:
		return [Color(given[0]), Color(given[1]), Color(given[2])]
	var rock := Color(g.get("rock", "#6b7280"))
	var sand := Color(g.get("sand", "#c2b280"))
	var high := Color(g.get("high", "#888888"))
	return [rock.lerp(sand, 0.55).lightened(0.06), rock.darkened(0.28), rock.lerp(high, 0.5)]

## Sets the v3.2 material uniforms of the terrain ShaderMaterial.
static func apply(m: ShaderMaterial, p: Dictionary, quality: String) -> void:
	var g: Dictionary = p.get("ground", {})
	var mats := materials_for(p)
	var high := quality == "high"
	m.set_shader_parameter("ground_tex", texture(quality))
	m.set_shader_parameter("mat_layers", Vector4(layer(mats[0]), layer(mats[1]), layer(mats[2]), layer(mats[3])))
	m.set_shader_parameter("ground_detail", 1.0 if high else 0.0)   # rock_detail: planet_world
	m.set_shader_parameter("near_period", ROLE_PERIOD["near"])
	m.set_shader_parameter("far_period", ROLE_PERIOD["far"])
	m.set_shader_parameter("low_period", ROLE_PERIOD["low"])
	m.set_shader_parameter("rock_period", ROLE_PERIOD["rock"])
	m.set_shader_parameter("snow_amount", snow_for(p))
	m.set_shader_parameter("col_snow", Color(g.get("snow_color", "#e9f0f6")))
	m.set_shader_parameter("wet_strength", wet_for(p))
	var st := strata_colors(p)
	m.set_shader_parameter("strata_a", st[0])
	m.set_shader_parameter("strata_b", st[1])
	m.set_shader_parameter("strata_c", st[2])
	m.set_shader_parameter("strata_strength", 1.0)
