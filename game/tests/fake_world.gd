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
	var tc := TerrainChunks.new()
	tc.setup(hf, StandardMaterial3D.new(), "low")
	tc.set_process(false)
	add_child(tc)
	player = Player.new()
	player.configure(planet)
	add_child(player)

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
