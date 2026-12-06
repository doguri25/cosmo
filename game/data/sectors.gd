class_name Sectors
extends RefCounted
## Star sectors of the Architects' "Starway" (spec v2 §2). Planets name their sector;
## each sector has a gate world that opens once every core world of the sector gave its core.
## Add a planet to a sector (planets.gd + layout + bake) and counts/chapters follow automatically.

const ORDER := ["boreas", "corvus", "lyra"]

const ALL := {
	"boreas": {"id": "boreas", "name": "보레아스 성계", "gate": "architect", "hub": "novaterra", "status": "open",
		"desc": "첫 신호가 가리킨 성계. 다섯 행성에 설계자가 심어 둔 생명과 봉인 코어가 있다."},
	"corvus": {"id": "corvus", "name": "코르비스 성계", "gate": "lumen", "hub": "", "status": "open",
		"desc": "아키텍트-0 성소에서 깨어난 두 번째 신호가 가리킨 성계. 고대 유적, 블랙홀 곁의 세계, 붉은 별에 붙잡힌 행성이 있다."},
	"lyra": {"id": "lyra", "name": "리라 성계", "gate": "nyx", "hub": "", "status": "open",
		"desc": "루멘-0 성소에서 깨어난 세 번째 신호가 가리킨 성계. 쌍둥이 달의 바다, 부서진 달의 충돌구 세계, 그리고 설계자의 마지막 성소가 잠든 영원한 어스름의 행성이 있다."},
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

## Planets the player can warp to now, in warp order (gates only once their cores are in; in free
## exploration every planet).
static func open_planets(include_gates: bool = true) -> Array:
	return load("res://data/planets.gd").ORDER.filter(func(id): return Travel.can_go(id) and (include_gates or not is_gate(id)))

## Where a new game can start, without the gate worlds: free exploration every planet (v4.6 §F), the
## story the first sector. mode "" reads GameState.mode.
static func start_planets(mode: String = "") -> Array:
	var free := (mode if mode != "" else GameState.mode) == "free"
	return load("res://data/planets.gd").ORDER.filter(func(id): return not is_gate(id) and (free or of_planet(id) == ORDER[0]))

## v4.6 §F: free exploration opens every sector and every gate world from the start. Read each time (no
## cache), so a story game after a free one has its locks. Cores, chapters and the gate ceremony still
## count as before (Progression): only the routes are open.
static func all_open() -> bool:
	return GameState.mode == "free"

static func name_of(sector: String) -> String:
	return ALL.get(sector, {}).get("name", sector)

## A sector can be visited once the gate of the previous open sector is cleared (spec v3 §2), or at
## once in free exploration (all_open).
static func is_open(sector: String) -> bool:
	if not ALL.has(sector) or ALL[sector]["status"] != "open":
		return false
	return all_open() or unlocked_by_gates(sector)

## The story rule alone: the gate of the previous open sector gave its core. (Progression announces a
## sector by this rule in both modes.)
static func unlocked_by_gates(sector: String) -> bool:
	var i := ORDER.find(sector)
	if i < 0 or ALL[sector]["status"] != "open":
		return false
	for j in range(i - 1, -1, -1):
		var prev: Dictionary = ALL[ORDER[j]]
		if prev["status"] == "open" and prev["gate"] != "":
			return GameState.cores.has(prev["gate"])
	return true
