class_name HeightField
extends RefCounted
## Baked planet terrain (tools/terrain/bake_planets.py). 513x513 samples, 3 m apart,
## world x/z in [-768, 768], origin at the centre. Row = z, column = x.

const SIZE := 1536.0
const HALF := 768.0
const N := 513
const STEP := 3.0

const BIOME_PLAIN := 0
const BIOME_BEACH := 1
const BIOME_OCEAN := 2
const BIOME_LAKE := 3
const BIOME_RIVER := 4
const BIOME_ROCK := 5
const BIOME_HIGH := 6
const BIOME_CRATER := 7
const BIOME_CAVE := 8
const BIOME_LANDING := 9
const BIOME_ZONE := 10
## tidally locked worlds (Terminus): scorched desert on the day side, ice on the night side;
## the habitable terminator belt between them stays BIOME_PLAIN (tools/terrain bake tidal_bands)
const BIOME_DAY := 11
const BIOME_NIGHT := 12

var planet_id := ""
var region := "main"         # v4 §7: which of the planet's maps (regions.gd)
var map_id := ""             # file stem of the map: "<planet>" or "<planet>__<region>"
var heights := PackedFloat32Array()
var biome := PackedByteArray()
var water_level := 0.0
var river_line: Array = []   # [[x, z, surface_h], ...] source -> mouth
var creek_line: Array = []   # second, small river (layout "creek", e.g. Pyro's acid creek); same format
var meta: Dictionary = {}

## A planet's map: "main" is <id>_*, another region <id>__<region>_* (tools/terrain/make_regions.py),
## the same size, so a region loads exactly like a planet.
static func load_planet(id: String, region_id: String = "main") -> HeightField:
	var hf := HeightField.new()
	hf.planet_id = id
	hf.region = region_id if region_id != "" else "main"
	hf.map_id = id if hf.region == "main" else "%s__%s" % [id, hf.region]
	var stem := hf.map_id
	var hb := FileAccess.get_file_as_bytes("res://assets/terrain/%s_h.bin" % stem)
	if hb.size() != N * N * 2:
		push_error("HeightField: bad height file for " + stem)
		return null
	var img := Image.create_from_data(N, N, false, Image.FORMAT_RH, hb)
	img.convert(Image.FORMAT_RF)
	hf.heights = img.get_data().to_float32_array()
	hf.biome = FileAccess.get_file_as_bytes("res://assets/terrain/%s_biome.bin" % stem)
	var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://assets/terrain/%s_meta.json" % stem))
	hf.meta = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	hf.water_level = float(hf.meta.get("water_level", 0.0))
	hf.river_line = hf.meta.get("river_line", [])
	hf.creek_line = hf.meta.get("creek_line", [])
	return hf

## Key for per-map caches (TerrainAO): the map's file stem, or the planet id for a hand-made field.
func cache_key() -> String:
	return map_id if map_id != "" else planet_id

func sample(ix: int, iz: int) -> float:
	ix = clampi(ix, 0, N - 1)
	iz = clampi(iz, 0, N - 1)
	return heights[iz * N + ix]

func height_at(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / STEP, 0.0, N - 1.0001)
	var fz := clampf((z + HALF) / STEP, 0.0, N - 1.0001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var i := iz * N + ix
	var a := heights[i]
	var b := heights[i + 1]
	var c := heights[i + N]
	var d := heights[i + N + 1]
	return (a * (1.0 - tx) + b * tx) * (1.0 - tz) + (c * (1.0 - tx) + d * tx) * tz

func normal_at(x: float, z: float) -> Vector3:
	var e := STEP
	var hl := height_at(x - e, z)
	var hr := height_at(x + e, z)
	var hd := height_at(x, z - e)
	var hu := height_at(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()

func biome_at(x: float, z: float) -> int:
	var ix := clampi(int(round((x + HALF) / STEP)), 0, N - 1)
	var iz := clampi(int(round((z + HALF) / STEP)), 0, N - 1)
	return biome[iz * N + ix]

func is_water(x: float, z: float) -> bool:
	return height_at(x, z) < water_level - 0.2

func biome_image() -> Image:
	return Image.create_from_data(N, N, false, Image.FORMAT_R8, biome)
