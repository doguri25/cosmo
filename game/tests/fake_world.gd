extends Node3D
## Minimal world for driving HazardDirector / RiverSystem with a real Player in tests.

var hf
var player: Player
var planet_id := "glacies"
var planet: Dictionary
var layout: Dictionary
var sky = null
var hazard_status := ""
var tool := "scanner"
var ui_open := false
var cave := false
var creatures: Array = []
var tools = null      # ExplorerTools, when a test attaches one (the HUD reads its FX state)

func setup(id: String) -> void:
	planet_id = id
	planet = load("res://data/planets.gd").get_planet(id)
	layout = Layout.get_planet(id)
	hf = HeightField.load_planet(id)
	base_water_level = hf.water_level
	var tc := TerrainChunks.new()
	tc.setup(hf, StandardMaterial3D.new(), "low")
	tc.set_process(false)
	add_child(tc)
	player = Player.new()
	player.configure(planet)
	add_child(player)

## v4 physics: the surface under the feet (force_surface pins one for a test) and, when a test
## turns use_liquid on, the sea at the feet (buoyancy, swimming).
var force_surface := ""
var use_liquid := false
var base_water_level := 0.0

func surface_at(feet: Vector3) -> String:
	return force_surface if force_surface != "" else TerrainSurface.at(self, feet)

func surface_override(feet: Vector3) -> String:
	var hd := get_node_or_null("HazardDirector")
	return hd.surface_override(feet) if hd != null and hd.has_method("surface_override") else ""

func liquid_at(feet: Vector3) -> Dictionary:
	var depth: float = hf.water_level - feet.y
	if not use_liquid or depth <= 0.0:
		return {"kind": "", "depth": 0.0}
	return {"kind": planet["liquid"]["kind"], "depth": depth}

func set_sea_level(y: float) -> void:
	hf.water_level = y

func in_shallow_river(feet: Vector3) -> bool:
	for key in ["river", "creek"]:
		if has_meta(key):
			var r: River = get_meta(key)
			if not r.kind in ["lava", "plasma"] and r.is_inside(feet):
				return true
	return false

func place_player(x: float, z: float) -> void:
	player.global_position = Vector3(x, hf.height_at(x, z) + Player.CAPSULE_HALF_HEIGHT + 0.05, z)
	player.velocity = Vector3.ZERO

func in_cave() -> bool:
	return cave

func add_sky() -> SkyWeather:
	sky = SkyWeather.new()
	add_child(sky)
	sky.setup(planet, "high")
	return sky

func player_shelter_at(_p: Vector3) -> bool:
	return false

func current_tool() -> String:
	return tool

func radar_markers(_r: float) -> Array:
	return []

func compass_markers() -> Array:
	return []

## Scan targets (ruins, cores) handed to ExplorerTools; empty unless a test adds some.
var scan_list: Array = []

func scan_targets() -> Array:
	return scan_list

## HUD queries (counted so tests can check how often the HUD asks).
var quest_calls := 0

func telemetry_text() -> String:
	return ""

func biome_label() -> String:
	return ""

func active_hazard_text() -> String:
	return ""

func quest_text() -> String:
	quest_calls += 1
	return ""
