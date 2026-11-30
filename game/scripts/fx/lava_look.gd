class_name LavaLook
extends RefCounted
## v4.1 lava materials (spec v4.1 §3): the Blender-baked crust tiles (tools/blender/gen_v41_lava.py)
## on lava.gdshader for the eruption's lava flow, lava rivers and the lava sea. Each call returns a
## new material, so a flow can cool (`heat`) without touching the others.
##   heat        1 hot .. 0 solid crust: the cracks narrow and the colour cools to grey-black
##   flow_speed  m/s of the crust in the middle of the flow (the glow under it streams faster)
## low (phones): one texture phase, no normal map, no fast glow layer.
## No static caches: load() shares the shader and the tiles while any material uses them.

const SHADER := "res://shaders/lava.gdshader"
const TEX := "res://assets/textures/lava/"
const TILES := ["lava_crust_albedo", "lava_heat", "lava_normal"]
const MODE_FLOW := 0
const MODE_RIVER := 1
const MODE_SEA := 2

## The shader and the tiles, loaded ahead of time: keep the returned array alive (an eruption
## holds it, so its lava flow does not load them the moment the lava starts to run).
static func warm(low: bool) -> Array:
	var out: Array = [load(SHADER)]
	for n in TILES:
		if not (low and n == "lava_normal"):
			out.append(load(TEX + n + ".png"))
	return out

## Phone quality, read at run time (no compile-time tie to the GameState autoload, so tools that
## run as a bare SceneTree can use these materials too).
static func low_quality() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var gs: Node = tree.root.get_node_or_null("GameState") if tree != null else null
	return gs != null and gs.get("quality") == "low"

static func _make(mode: int, low: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADER)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("low_quality", low)
	m.set_shader_parameter("heat", 1.0)
	m.set_shader_parameter("crust_albedo", load(TEX + "lava_crust_albedo.png"))
	m.set_shader_parameter("heat_mask", load(TEX + "lava_heat.png"))
	m.set_shader_parameter("noise_tex", Water.noise_tex())
	if not low:
		m.set_shader_parameter("crust_normal", load(TEX + "lava_normal.png"))
	return m

## The eruption's lava flow mesh (LavaFlow): COLOR.rg = flow velocity xz × 0.5 + 0.5 (the
## direction times a relative speed 0..1), B = edge weight, A = thickness 0..1.
static func flow_material(low: bool) -> ShaderMaterial:
	var m := _make(MODE_FLOW, low)
	m.set_shader_parameter("flow_speed", 0.5)
	m.set_shader_parameter("tile_m", 9.0)
	return m

## A lava river ribbon: UV.x across 0..1, UV.y = metres along the river / 10, flowing along +UV.y.
static func river_material(low: bool) -> ShaderMaterial:
	var m := _make(MODE_RIVER, low)
	m.set_shader_parameter("ribbon_attrs", true)   # RiverSystem's ribbon: UV2 metres, depth in COLOR.g
	m.set_shader_parameter("flow_speed", 0.9)
	m.set_shader_parameter("tile_m", 10.0)
	return m

## The planet-wide lava sea plane: slow convection cells.
static func sea_material(low: bool) -> ShaderMaterial:
	var m := _make(MODE_SEA, low)
	m.set_shader_parameter("flow_speed", 0.25)
	m.set_shader_parameter("tile_m", 12.0)
	m.set_shader_parameter("heat", 0.85)   # an old sea: more crust than a fresh flow
	return m
