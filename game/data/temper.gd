extends RefCounted
## v4.7 §H3: how hard a cosmic horror presses, by the stars of the map it is met on. A newcomer on a
## one-star world meets horrors that warn longer, keep a smaller territory, wind up longer, move
## slower, give up sooner and bite for about a third; from three stars on they are the v4.2 hostiles
## they always were (row 3 is exactly hostile_brain.gd's constants).
##
## The stars are the visited planet's "difficulty" (planets.gd), 0 (the hub) counting as 1. A region
## and a cave use their planet's; the gate worlds (4 and 5) are full strength whatever lives there.
## Only species with a "horror" key are tempered (Creature.setup); every other hostile keeps its
## values. A tempered windup never drops below HostileBrain.MIN_TELEGRAPH: windup_mult >= 1.

const Planets = preload("res://data/planets.gd")

const TABLE := {
	1: {"dmg_mult": 0.35, "territory_mult": 0.6, "alert_sec": 3.0, "windup_mult": 1.5, "speed_mult": 0.75, "low_hp": 0.6, "calm_sec": 16.0, "leash": 1.4},
	2: {"dmg_mult": 0.6, "territory_mult": 0.8, "alert_sec": 2.2, "windup_mult": 1.25, "speed_mult": 0.9, "low_hp": 0.5, "calm_sec": 12.0, "leash": 1.8},
	3: {"dmg_mult": 1.0, "territory_mult": 1.0, "alert_sec": 1.5, "windup_mult": 1.0, "speed_mult": 1.0, "low_hp": 0.35, "calm_sec": 8.0, "leash": 2.2},
}

## The table row for a star count (0 counts as 1, 3 and more is full strength); a copy.
static func for_stars(stars: int) -> Dictionary:
	return TABLE[clampi(stars, 1, 3)].duplicate()

## A planet's stars, as the temper reads them (1..3).
static func stars_of(pid: String) -> int:
	return clampi(int(Planets.get_planet(pid).get("difficulty", 3)), 1, 3)

## The temper of the map the explorer is on (GameState.current_planet; a region is its planet's map).
static func for_map() -> Dictionary:
	return for_stars(stars_of(String(GameState.current_planet)))
