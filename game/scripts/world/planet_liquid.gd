class_name PlanetLiquid
extends RefCounted
## Effects of a planet's sea/lake liquid on an explorer standing in it (spec §4.5/4.6):
## water drowns you only when your head goes under; lava burns; liquid methane freezes.

const Items = preload("res://data/items.gd")

const KINDS := {
	"water": {"suit": 0.0, "o2": 0.0, "dmg": "", "note": ""},
	"lava": {"suit": 35.0, "o2": 0.0, "dmg": "heat", "note": "river_lava", "lift": 6.0},
	"methane": {"suit": 12.0, "o2": 2.0, "dmg": "cold", "note": "river_methane"},
	"plasma": {"suit": 10.0, "o2": 0.0, "dmg": "electric", "note": "river_plasma"},
}
const DROWN_O2 := 8.0

## depth: how far the feet are below the surface (m). head_under: camera below the surface.
static func effects(kind: String, depth: float, head_under: bool) -> Dictionary:
	var k: Dictionary = KINDS.get(kind, KINDS["water"])
	var out := {"suit": 0.0, "o2": 0.0, "lift": 0.0, "note": k["note"]}
	if depth <= 0.2:
		return out
	var r := 1.0
	var item := Items.resist_item_for(k["dmg"]) if k["dmg"] != "" else ""
	if item != "" and GameState.has_item(item):
		r = Items.RESIST_FACTOR
	out["suit"] = float(k["suit"]) * r
	out["o2"] = float(k["o2"]) * r + (DROWN_O2 if head_under else 0.0)
	out["lift"] = float(k.get("lift", 0.0))
	return out
