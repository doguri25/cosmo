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

## v4.8 §G1: the patches of other ground on each planet's lowland: [dry and pale, rich and dark, how
## strongly], and for a few planets veins: [colour, how strongly, glow of their own].
const PATCHES := {
	"novaterra": ["#93a05c", "#2a5a40", 0.8],
	"aether": ["#86a58a", "#173f4e", 0.75],
	"verdant": ["#6c8a36", "#0b3a2c", 0.75],
	"solaris": ["#ecc48a", "#8f4a2a", 0.8],
	"pyro": ["#7d5a34", "#150e10", 0.8],
	"glacies": ["#b0c8dc", "#6090b4", 0.7],
	"architect": ["#7d62ac", "#191334", 0.8],
	"mnemosyne": ["#e4d2a8", "#77583f", 0.75],
	"abyssia": ["#5d3c74", "#0e1a34", 0.8],
	"terminus": ["#b4835a", "#472c36", 0.75],
	"lumen": ["#8fa9d8", "#33467c", 0.75],
	"thalassia": ["#bdbb7c", "#1c5850", 0.8],
	"meteora": ["#a8957a", "#383030", 0.8],
	"nyx": ["#713d62", "#131f30", 0.8],
}
const VEINS := {
	"pyro": ["#ff5a1e", 0.8, 0.55],
	"glacies": ["#2f78bd", 0.6, 0.0],
	"architect": ["#b98cff", 0.6, 0.25],
	"lumen": ["#8be9ff", 0.7, 0.3],
	"nyx": ["#a03a78", 0.6, 0.2],
}

const TEXTURE := "res://assets/terrain/ground_materials.png"
## v4.8: lit snow is kept this much under white, so its ripples still show in full sun
const SNOW_SHADE := 0.32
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

## v4.8: the soft biome weights of a map (HeightField.cache_key(): "<planet>" or "<planet>__<region>";
## tools/terrain/make_ground_blend.py).
static func blend_texture(map_id: String) -> Texture2D:
	var path := "res://assets/terrain/%s_blend.png" % map_id
	return load(path) if ResourceLoader.exists(path) else null

## v4.8: a map's heights as a texture (513 x 513, half floats, 0.5 MB): what lies on the ground or washes
## against it reads them in its shader (ContactShadows, the shore of the sea). The last map's is kept.
static var _heights: Array = []   # [the height field, its texture]
static func height_texture(hf: HeightField) -> ImageTexture:
	if _heights.size() == 2 and is_same(_heights[0], hf):
		return _heights[1]
	var img := Image.create_from_data(HeightField.N, HeightField.N, false, Image.FORMAT_RF, hf.heights.to_byte_array())
	img.convert(Image.FORMAT_RH)
	_heights = [hf, ImageTexture.create_from_image(img)]
	return _heights[1]

## The patches of a planet [dry, rich, strength]; without an entry they come from its colours.
static func patches_for(p: Dictionary) -> Array:
	var id := String(p.get("id", ""))
	if PATCHES.has(id):
		return [Color(PATCHES[id][0]), Color(PATCHES[id][1]), float(PATCHES[id][2])]
	var g: Dictionary = p.get("ground", {})
	var mid := Color(g.get("mid", "#667766"))
	return [mid.lerp(Color(g.get("sand", "#c2b280")), 0.6), Color(g.get("low", "#556655")).darkened(0.35), 0.7]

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
	m.set_shader_parameter("col_snow", Color(g.get("snow_color", "#e9f0f6")).darkened(SNOW_SHADE))
	m.set_shader_parameter("wet_strength", wet_for(p))
	var st := strata_colors(p)
	m.set_shader_parameter("strata_a", st[0])
	m.set_shader_parameter("strata_b", st[1])
	m.set_shader_parameter("strata_c", st[2])
	m.set_shader_parameter("strata_strength", 1.0)
	var pt := patches_for(p)
	m.set_shader_parameter("patch_a", pt[0])
	m.set_shader_parameter("patch_b", pt[1])
	m.set_shader_parameter("patch_amount", pt[2])
	# the landing ground: worn a little toward the bare rock; Nova Terra's city keeps its paved grey
	var city := String(p.get("id", "")) == "novaterra"
	m.set_shader_parameter("pad_col", Color("#6b7078") if city else Color(g.get("rock", "#6b7078")).lerp(Color(g.get("mid", "#667766")), 0.35))
	m.set_shader_parameter("pad_mix", 0.3 if city else 0.22)
	var vn: Array = VEINS.get(String(p.get("id", "")), ["#000000", 0.0, 0.0])
	m.set_shader_parameter("vein_col", Color(vn[0]))
	m.set_shader_parameter("vein_amount", vn[1])
	m.set_shader_parameter("vein_glow", vn[2])
	var liq: Dictionary = p.get("liquid", {})
	m.set_shader_parameter("sea_col", Color(liq.get("color", "#0e586e")))
	m.set_shader_parameter("bed_tint", 0.0 if liq.get("kind", "water") in ["lava", "plasma"] else 1.0)
