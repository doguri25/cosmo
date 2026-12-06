extends "res://tests/test_case.gd"
## v4.7 B: the small problems the v4.6 final review left. The AI radar wears once a landing (not each
## map load), the field analyzer by the specimens it analyses, a use that wears out the shock legs or
## the warp drive still gets their effect, "권장 장비 없음" tells broken gear from gear not owned, two
## Korean texts, and the codex builds its cards over several frames.

const Items = preload("res://data/items.gd")
const Regions = preload("res://data/regions.gd")
const Species = preload("res://data/species.gd")

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

## A planet world loaded headless (no loading screen), as a warp, a region flight, a cave exit or a
## continued game load it.
func _load(id: String, region: String = "main") -> Node:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _drop(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ B1 the radar
## B1: the radar wears 2 % when the explorer lands on a planet (arrives from another one), not when the
## same planet's map loads again: out of a cave, a flight to another region, a continued game.
func test_the_radar_wears_once_a_landing_not_each_map_load() -> void:
	GameState.set_item("exp_radar", 1)
	GameState.current_planet = "novaterra"
	var w = await _load("solaris")
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "landing on Solaris from Nova Terra: 2 %")
	await _drop(w)
	w = await _load("solaris")   # out of the cave: the main map again (cave_world keeps current_planet)
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "out of a cave: no landing")
	await _drop(w)
	var other: String = Regions.ids("solaris").filter(func(r): return r != "main")[0]
	w = await _load("solaris", other)   # a short flight to another region of the same planet
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "a region flight: no landing")
	await _drop(w)
	var saved: Dictionary = GameState.to_dict()   # a continued game: the save says where we stand
	GameState.from_dict(saved)
	w = await _load(GameState.current_planet, GameState.current_region)
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "a continued game: no landing")
	await _drop(w)
	w = await _load("aether")   # a warp to another planet: a landing
	assert_near(GameState.durability("exp_radar"), 96.0, 0.0001, "landing on Aether: 2 % again")
	await _drop(w)
