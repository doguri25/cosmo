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

# ------------------------------------------------------------------ B2 the field analyzer
## B2: the field analyzer wears 2 % (Lv1) for each specimen it analyses, as its card says; one analysis
## wears it for at most Shop.ANALYZER_WEAR_MAX specimens.
func test_the_analyzer_wears_by_the_specimens_up_to_a_cap() -> void:
	GameState.claimed["ch1_ready"] = true   # (owning gear finishes the first chapter: keep its reward out)
	GameState.set_item("field_analyzer", 1)
	GameState.captured = ["volt_mantis", "helio_lotus", "volt_mantis"]
	assert_eq(Shop.analyze_all(), 3, "three analysed")
	assert_near(GameState.durability("field_analyzer"), 94.0, 0.0001, "three specimens: 3 × 2 %")
	var cap: int = Shop.ANALYZER_WEAR_MAX
	assert_true(cap >= 5 and cap <= 20, "a cap of a few specimens (%d)" % cap)
	GameState.set_item("field_analyzer", 1)
	var many := []
	for i in cap + 5:
		many.append("volt_mantis")
	GameState.captured = many
	Shop.analyze_all()
	assert_near(GameState.durability("field_analyzer"), 100.0 - 2.0 * cap, 0.0001, "a big batch wears no more than the cap")
	var text: String = Items.by_id("field_analyzer")["wear_text"]
	assert_true(text.contains("표본") and text.contains("2%") and text.contains("%d%%" % (2 * cap)), "the card says per specimen and the cap: " + text)
