class_name RockLook
extends RefCounted
## v4.2 rock material (spec v4.2 §4): rock.gdshader with the baked atlases of
## tools/blender/gen_v42_rocks.py. Every model whose material is named "RockBaked" gets it through
## ModelLib.tinted (so stepping stones, the boulder and the cave pieces are tinted as before);
## PropsScatter asks for it with the planet's moss and dust and a LOD mode.

const SHADER := preload("res://shaders/rock.gdshader")
const PlanetsData = preload("res://data/planets.gd")
const NORMAL_ATLAS := "res://assets/textures/rocks/rocks_normal.png"
const AO_ATLAS := "res://assets/textures/rocks/rocks_ao.png"
## moss on a planet's rocks (0 none .. 1 lush); planets not listed get a trace
const MOSS := {"verdant": 1.0, "novaterra": 0.8, "thalassia": 0.85, "aether": 0.6, "abyssia": 0.45, "nyx": 0.5,
	"mnemosyne": 0.15, "architect": 0.25, "lumen": 0.2, "terminus": 0.2, "meteora": 0.05, "solaris": 0.0, "pyro": 0.0, "glacies": 0.0}
## the layer of the ground materials used for the close-up grain (GroundLook.MATERIALS: rock)
const DETAIL_LAYER := 3

static var _cache := {}
static var _tex := {}

## The graphics quality, read through the tree: ModelLib (and so this script) is compiled before
## the autoloads exist when the test runner starts.
static func _quality() -> String:
	var tree := Engine.get_main_loop() as SceneTree
	var gs = tree.root.get_node_or_null("GameState") if tree != null else null
	return "low" if gs != null and gs.quality == "low" else "high"

static func _texture(path: String) -> Texture2D:
	if not _tex.has(path):
		_tex[path] = load(path)
	return _tex[path]

## The rock material for a tint. opts: "lod_mode" (0 always, 1 near only, 2 far only),
## "lod_near" (m), "moss" (0..1), "plant" (Color, the moss), "dust" (Color).
static func material(skin: Color, _glow: Color = Color.WHITE, opts: Dictionary = {}) -> ShaderMaterial:
	var q := _quality()
	var key := "%s|%s|%s" % [skin.to_html(), str(opts), q]
	if _cache.has(key):
		return _cache[key]
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("skin", skin)
	var plant: Color = opts.get("plant", skin.lerp(Color(0.26, 0.4, 0.18), 0.65))
	m.set_shader_parameter("moss_color", plant.darkened(0.38).lerp(skin, 0.25))   # (v4.8: less of a neon patch)
	m.set_shader_parameter("dust_color", opts.get("dust", skin.lightened(0.3).lerp(Color(0.78, 0.7, 0.56), 0.35)))
	m.set_shader_parameter("moss_amount", float(opts.get("moss", 0.35)))
	m.set_shader_parameter("dust_amount", float(opts.get("dust_amount", 0.45)))
	m.set_shader_parameter("normal_atlas", _texture(NORMAL_ATLAS))
	m.set_shader_parameter("ao_atlas", _texture(AO_ATLAS))
	m.set_shader_parameter("detail", 1.0 if q == "high" else 0.0)
	if q == "high":
		m.set_shader_parameter("detail_tex", GroundLook.texture(q))
		m.set_shader_parameter("detail_layer", float(DETAIL_LAYER))
	m.set_shader_parameter("pick_variant", bool(opts.get("pick", false)))
	m.set_shader_parameter("lod_mode", int(opts.get("lod_mode", 0)))
	m.set_shader_parameter("lod_near", float(opts.get("lod_near", 70.0)))
	_cache[key] = m
	return m

## The planet's moss and dust for PropsScatter: {"moss", "plant", "dust"}.
static func planet_opts(planet_id: String, plant: Color) -> Dictionary:
	var p: Dictionary = PlanetsData.get_planet(planet_id)
	var g: Dictionary = p.get("ground", {})
	var dust := Color(g.get("sand", "#b8a888"))
	if GroundLook.snow_for(p) > 0.4:
		dust = Color(g.get("snow_color", "#e9f0f6"))   # frost on the ledges of an icy world
	return {"moss": float(MOSS.get(planet_id, 0.2)), "plant": plant, "dust": dust}
