class_name PlanetLiquid
extends RefCounted
## Effects of a planet's sea/lake liquid on an explorer standing in it (spec §4.5/4.6):
## water drowns you only when your head goes under; lava burns; liquid methane freezes.


const KINDS := {
	"water": {"suit": 0.0, "o2": 0.0, "dmg": "", "note": ""},
	"lava": {"suit": 35.0, "o2": 0.0, "dmg": "heat", "note": "river_lava", "lift": 6.0},
	"methane": {"suit": 12.0, "o2": 2.0, "dmg": "cold", "note": "river_methane"},
	"plasma": {"suit": 10.0, "o2": 0.0, "dmg": "electric", "note": "river_plasma"},
}
const DROWN_O2 := 8.0

## Oxygen lost a second with the helmet under water: DROWN_O2, less with the dive kit (v4.6).
static func drown_o2() -> float:
	return DROWN_O2 * GameState.gear("dive_kit")

## depth: how far the feet are below the surface (m). head_under: camera below the surface.
static func effects(kind: String, depth: float, head_under: bool) -> Dictionary:
	var k: Dictionary = KINDS.get(kind, KINDS["water"])
	var out := {"suit": 0.0, "o2": 0.0, "lift": 0.0, "note": k["note"]}
	if depth <= 0.2:
		return out
	var r := GameState.resist_factor(k["dmg"]) if float(k["suit"]) > 0.0 or float(k["o2"]) > 0.0 else 1.0
	out["suit"] = float(k["suit"]) * r
	out["o2"] = float(k["o2"]) * r + (drown_o2() if head_under else 0.0)
	out["lift"] = float(k.get("lift", 0.0))
	return out
