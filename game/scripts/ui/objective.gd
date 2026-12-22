class_name Objective
extends RefCounted
## v4.8 U3: where the current mission is on this map — one place the compass, the radar and the map mark
## with its distance. Worked out from the mission's chapter (Progression) and the map: the workshop at
## Nova Terra, the cave with a core still in it (an obelisk while the temple is hidden), or the pod when
## the mission is on another planet (in the town: no place, a warp starts from anywhere there).

const NEAR := 6.0   # m: here (no distance any more)

## {"name": short Korean name, "pos": Vector3}, or {} when the mission has no place here.
static func of(world: Node) -> Dictionary:
	if world == null:
		return {}
	if world.has_method("quest_goal"):   # a world that knows better
		return world.quest_goal()
	if not world.has_method("pod_position") or (world.has_method("in_cave") and world.in_cave()):
		return {}
	var ch := Progression.current_chapter()
	match ch.get("kind", ""):
		"ready":
			for it in world.interactables:   # NovaTerra: "E · 빅터 정비장 · 정비소"
				if String(it.get("prompt", "")).contains("정비소"):
					return {"name": "정비소", "pos": it["pos"]}
			return _pod(world)
		"core", "gate":
			if _core_here(world, ch):
				return _core(world, ch)
			if world.has_method("in_town") and world.in_town():   # a warp starts from anywhere here (v4.8 M1)
				return {}
			return _pod(world)
	return {}   # a signal to wait for, or everything done

static func _pod(world: Node) -> Dictionary:
	return {"name": "탐사정", "pos": world.pod_position()}

## A core of this chapter still lies on this map.
static func _core_here(world: Node, ch: Dictionary) -> bool:
	var pid: String = world.planet_id
	if GameState.cores.has(pid) or not world.layout.get("cave", {}).has("entrance"):
		return false
	if ch["kind"] == "gate":
		return pid == Sectors.gate_of(ch["sector"])
	return Sectors.of_planet(pid) == ch["sector"] and not Sectors.is_gate(pid) and not world.planet.get("is_hub", false)

static func _core(world: Node, ch: Dictionary) -> Dictionary:
	if world.temple_revealed():
		return {"name": "성소" if ch["kind"] == "gate" else "동굴", "pos": world.cave_position()}
	var from: Vector3 = world.player.global_position if world.get("player") != null else Vector3.ZERO
	var best := {}
	var best_d := INF
	for it in world.interactables:   # the nearest stone to read (it tells where the temple lies)
		if String(it.get("prompt", "")).contains("오벨리스크") and from.distance_to(it["pos"]) < best_d:
			best_d = from.distance_to(it["pos"])
			best = {"name": "비석", "pos": it["pos"]}
	return best

## The planet the mission asks for next: the hub to gear up, the easiest open world of the chapter's
## sector whose core is still there, or the gate world. "" when there is none.
static func planet() -> String:
	var ch := Progression.current_chapter()
	match ch.get("kind", ""):
		"ready":
			return "novaterra"
		"core":
			var all: Dictionary = load("res://data/planets.gd").ALL
			var left: Array = Sectors.core_planets(ch["sector"]).filter(func(id): return not GameState.cores.has(id) and Travel.can_go(id))
			left.sort_custom(func(a, b): return int(all[a]["difficulty"]) < int(all[b]["difficulty"]))
			return left[0] if not left.is_empty() else ""
		"gate":
			var g := Sectors.gate_of(ch["sector"])
			return g if Travel.can_go(g) else ""
	return ""

## The way there over the ground (m).
static func distance(goal: Dictionary, from: Vector3) -> float:
	var p: Vector3 = goal["pos"]
	return Vector2(p.x - from.x, p.z - from.z).length()

static func distance_text(m: float) -> String:
	return "여기" if m < NEAR else ("%dm" % roundi(m) if m < 1000.0 else "%.1fkm" % (m / 1000.0))
