class_name Sectors
extends RefCounted
## Star sectors of the Architects' "Starway" (spec v2 §2). Planets name their sector;
## each sector has a gate world that opens once every core world of the sector gave its core.
## Add a planet to a sector (planets.gd + layout + bake) and counts/chapters follow automatically.

const ORDER := ["boreas", "corvus"]

const ALL := {
	"boreas": {"id": "boreas", "name": "보레아스 성계", "gate": "architect", "hub": "novaterra", "status": "open",
		"desc": "첫 신호가 가리킨 성계. 다섯 행성에 설계자가 심어 둔 생명과 봉인 코어가 있다."},
	"corvus": {"id": "corvus", "name": "코르비스 성계", "gate": "", "hub": "", "status": "signal",
		"desc": "아키텍트-0 성소에서 깨어난 두 번째 신호. 아직 해독 중이다."},
}

static func _planets() -> Dictionary:
	return load("res://data/planets.gd").ALL

static func planets_in(sector: String, planets: Dictionary = {}) -> Array:
	var ps := planets if not planets.is_empty() else _planets()
	var out := []
	for id in ps:
		if ps[id].get("sector", "") == sector:
			out.append(id)
	out.sort_custom(func(a, b): return int(ps[a].get("order", 99)) < int(ps[b].get("order", 99)))
	return out

## Worlds whose cave holds a core that counts toward the gate (no hub, no gate).
static func core_planets(sector: String, planets: Dictionary = {}) -> Array:
	var ps := planets if not planets.is_empty() else _planets()
	var gate := gate_of(sector)
	return planets_in(sector, ps).filter(func(id): return id != gate and not ps[id].get("is_hub", false))

static func core_total(sector: String, planets: Dictionary = {}) -> int:
	return core_planets(sector, planets).size()

static func cores_collected(sector: String, planets: Dictionary = {}) -> int:
	var n := 0
	for id in core_planets(sector, planets):
		if GameState.cores.has(id):
			n += 1
	return n

static func gate_of(sector: String) -> String:
	return ALL.get(sector, {}).get("gate", "")

static func of_planet(planet_id: String) -> String:
	return _planets().get(planet_id, {}).get("sector", "boreas")

static func is_gate(planet_id: String) -> bool:
	return gate_of(of_planet(planet_id)) == planet_id

static func name_of(sector: String) -> String:
	return ALL.get(sector, {}).get("name", sector)
