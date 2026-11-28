extends "res://tests/test_case.gd"
## v1 spec §4.5–4.7 leftovers: river kinds and crossings, hazard tells, shelters and fire.

const Hazards = preload("res://data/hazards.gd")
const Items = preload("res://data/items.gd")
const ScienceNotes = preload("res://data/science_notes.gd")

func before_each(_t) -> void:
	GameState.reset()

func _straight(kind: String) -> River:
	var r := River.new()
	r.setup([[0.0, 0.0, 5.0], [0.0, 50.0, 4.0], [0.0, 100.0, 3.0]], 18.0, kind)
	return r

# ------------------------------------------------------------------ 1. plasma river
## §4.5: the plasma river burns with radiation AND electric shock; each part has its own gear.
func test_plasma_river_burns_radiation_and_electric() -> void:
	var r := _straight("plasma")
	var p := Vector3(0, 3.5, 50)
	var fx: Dictionary = r.effects(p)
	assert_true(fx.get("dmgs", []).has("electric") and fx.get("dmgs", []).has("radiation"), "both channels: %s" % [fx.get("dmgs")])
	var base: float = fx["suit"]
	GameState.owned["insulated_suit"] = true
	var insulated: float = r.effects(p)["suit"]
	GameState.owned.erase("insulated_suit")
	GameState.owned["rad_shield"] = true
	var shielded: float = r.effects(p)["suit"]
	assert_true(insulated < base - 0.5 and insulated > base * Items.RESIST_FACTOR + 0.5, "insulation cuts only the shock (%.2f of %.2f)" % [insulated, base])
	assert_true(shielded < base - 0.5 and shielded > base * Items.RESIST_FACTOR + 0.5, "the rad shield cuts only the radiation (%.2f of %.2f)" % [shielded, base])
	GameState.owned["insulated_suit"] = true
	assert_near(r.effects(p)["suit"], base * Items.RESIST_FACTOR, 0.001, "both items cut both parts")
	r.free()
