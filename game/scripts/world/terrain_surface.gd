class_name TerrainSurface
extends RefCounted
## Which surface (data/surfaces.gd) is under a point (spec v4 §1). One rule set for movement,
## footsteps and the HUD, following the terrain shader's material roles (shaders/terrain.gdshader,
## GroundLook) without its few metres of noise:
##   metal deck / landing pod > hazard overrides (thin ice, volcanic ash fall) > props underfoot
##   (rock) > liquid at the feet (shallow) > cliff rock (shader rock weight > 0.5, about 50°) >
##   the strongest ground role (base lowland / alt high ground / shore / snow) and its material
##   > special bands: the night side of a tidally locked world is glazed ice, the wet shore band
##   is ice on frozen worlds and mud on soil or moss.
## Materials map to surfaces: sand/dust -> sand, soil/moss -> grass, gravel/grit -> gravel,
## ash -> ash, rock -> rock, snow and the "ice" alias -> snow (both are drawn with the snow
## texture: a frosted, packed surface, not polished ice).

const Planets = preload("res://data/planets.gd")

const MATERIAL := {"sand": "sand", "dust": "sand", "soil": "grass", "moss": "grass", "gravel": "gravel", "grit": "gravel",
	"ash": "ash", "rock": "rock", "snow": "snow", "ice": "snow"}
## Cave floors: the ice cave is frozen snow, sandstone temples are sand, everything else rock.
const CAVE_GROUND := {"glacies": "snow", "solaris": "sand", "mnemosyne": "sand"}
## Liquids you can wade through (lava and plasma burn: you never "wade" in them).
const WADE := ["water", "methane", "blackwater", "acid"]
const PROP_GAP := 0.4          # feet this far above the heightfield stand on a prop (rock, ruin, pod)
const POD_R := 8.0             # the landing pod's metal deck
const ROCK_ON := 0.5           # shader slope rock weight above which a cliff is bare rock
const WET_ON := 0.5            # shader wet-band strength above which the shore is ice / mud
static var _mats := {}         # planet id -> [its ground dict, GroundLook role materials] (asked every step)

static func cave_ground(planet_id: String) -> String:
	return CAVE_GROUND.get(planet_id, "rock")

static func material_surface(mat: String) -> String:
	return MATERIAL.get(mat, "rock")

static func _ss(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

## A frozen world: its sea is liquid methane, or its clear weather is far below freezing.
static func frozen(p: Dictionary) -> bool:
	if p.get("liquid", {}).get("kind", "") == "methane":
		return true
	return float(p.get("weather", {}).get("clear", {}).get("temp", 15.0)) < -20.0

## The natural ground at a point (pure, testable): planet data, baked biome, height above the
## sea (m) and the shader's slope measure 1 - normal.y (0 flat, 0.29 at 45°, 0.5 at 60°).
static func classify(p: Dictionary, planet_id: String, biome: int, h: float, slope: float) -> String:
	if planet_id == "novaterra" and biome == HeightField.BIOME_LANDING:
		return "metal"   # the hub's landing pad
	var cached: Array = _mats.get(planet_id, [])
	var mats: Array
	if cached.size() == 2 and is_same(cached[0], p.get("ground")):
		mats = cached[1]
	else:
		mats = GroundLook.materials_for(p)
		_mats[planet_id] = [p.get("ground"), mats]
	if _ss(0.28, 0.46, slope) > ROCK_ON:
		return material_surface(mats[3])
	var snow := GroundLook.snow_for(p)
	var w_alt := _ss(24.0, 55.0, h)
	if biome == HeightField.BIOME_HIGH:
		w_alt = maxf(w_alt, 0.45)
	var w_shore := 1.0 - _ss(0.6, 2.4, h)
	if biome == HeightField.BIOME_BEACH:
		w_shore = maxf(w_shore, 0.7)
	elif biome == HeightField.BIOME_RIVER:
		w_shore = maxf(w_shore, 0.85)
	elif biome == HeightField.BIOME_DAY:
		w_shore = maxf(w_shore, 0.55)
	var w_snow := 0.0
	if snow > 0.0:
		var line := lerpf(75.0, -6.0, snow)
		w_snow = _ss(line, line + 14.0, h)
		if biome == HeightField.BIOME_NIGHT:
			w_snow = maxf(w_snow, 0.8)
	w_snow *= 1.0 - _ss(0.1, 0.3, slope)
	var k := 1.0 - w_snow
	var w := [(1.0 - w_alt) * (1.0 - w_shore) * k, w_alt * (1.0 - w_shore) * k, w_shore * k, w_snow]
	var role := 0
	for i in range(1, 4):
		if w[i] > w[role]:
			role = i
	var mat: String = mats[role] if role < 3 else "snow"
	if biome == HeightField.BIOME_NIGHT and snow > 0.0:
		return "ice"   # glazed ice on the night side (the shader tints it with night_col)
	var wet := 1.0 - _ss(0.9, 1.5, h)
	if biome == HeightField.BIOME_RIVER:
		wet = maxf(wet, 0.65)
	wet *= GroundLook.wet_for(p)
	if wet > WET_ON and h > -0.2:
		if frozen(p):
			return "ice"
		if mat in ["soil", "moss"]:
			return "mud"
	return material_surface(mat)

## The surface under the feet of an explorer in a world (planet_world, cave_world, test worlds).
static func at(world: Node, feet: Vector3) -> String:
	var pid: String = world.get("planet_id") if world.get("planet_id") != null else ""
	if world.has_method("in_cave") and world.in_cave():
		return cave_ground(pid)
	var hf = world.get("hf")
	if hf == null:
		return "rock"
	var ground: float = hf.height_at(feet.x, feet.z)
	var on_prop := feet.y > ground + PROP_GAP
	if world.has_method("on_market_deck") and world.on_market_deck(feet):
		return "metal"
	if on_prop and world.has_method("pod_position"):
		var pod: Vector3 = world.pod_position()
		if Vector2(feet.x - pod.x, feet.z - pod.z).length() < POD_R:
			return "metal"
	if world.has_method("surface_override"):
		var ov: String = world.surface_override(feet)
		if ov != "":
			return ov
	if on_prop:
		return "rock"
	var p: Dictionary = world.get("planet") if world.get("planet") != null else Planets.get_planet(pid)
	if feet.y < hf.water_level + 0.05 and p.get("liquid", {}).get("kind", "water") in WADE:
		return "shallow"
	if world.has_method("in_shallow_river") and world.in_shallow_river(feet):
		return "shallow"
	var n: Vector3 = hf.normal_at(feet.x, feet.z)
	return classify(p, pid, hf.biome_at(feet.x, feet.z), ground - hf.water_level, 1.0 - n.y)
