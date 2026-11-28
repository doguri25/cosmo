class_name CaveGenerator
extends RefCounted
## Procedural cave layout on a 9x9 grid of 16 m cells (spec §4.7).
## Rooms are joined by short corridors as a tree, plus one extra loop.
## depth = BFS steps from the entrance; deeper cells sit lower (so CO2 pools there).

const GRID := 9
const DIRS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]

const THEME_HAZARD := {"aether": "cave_flood", "pyro": "cave_heat", "solaris": "sinkhole", "verdant": "cave_spores",
	"mnemosyne": "temple_collapse", "abyssia": "abyss_spores", "terminus": "terminus_icicles", "lumen": "lumen_radiation",
	"thalassia": "sea_cave_surge", "meteora": "crater_shards", "nyx": "sanctum_hum"}
## A second theme hazard, in 1-2 corridors: the lava tube's toxic gas pockets (spec §4.7).
const THEME_EXTRA := {"pyro": "cave_gas"}

static func generate(rng_seed: int, theme: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var target := rng.randi_range(6, 10)
	var entrance := Vector2i(GRID / 2, GRID - 1)
	var cells := {}
	_add(cells, entrance, true)
	var rooms: Array[Vector2i] = [entrance]
	var guard := 0
	while rooms.size() < target and guard < 2000:
		guard += 1
		var from: Vector2i = rooms[rng.randi() % rooms.size()]
		var d: Vector2i = DIRS[rng.randi() % 4]
		if from == entrance and d == Vector2i(0, 1):
			continue
		var length := rng.randi_range(2, 3)
		var path: Array[Vector2i] = []
		var c := from
		var ok := true
		for i in length:
			c += d
			if c.x < 0 or c.y < 0 or c.x >= GRID or c.y >= GRID or cells.has(c):
				ok = false
				break
			path.append(c)
		if not ok:
			continue
		var prev := from
		for p in path:
			_add(cells, p, false)
			_link(cells, prev, p)
			prev = p
		cells[path[-1]]["room"] = true
		rooms.append(path[-1])
	# one loop: link two cells that touch but aren't connected
	var keys := cells.keys()
	keys.sort()
	for k in keys:
		var done := false
		for d in DIRS:
			var n: Vector2i = k + d
			if cells.has(n) and not cells[k]["conn"].has(d) and rng.randf() < 0.5:
				_link(cells, k, n)
				done = true
				break
		if done:
			break
	# BFS depth
	var q: Array[Vector2i] = [entrance]
	cells[entrance]["depth"] = 0
	while not q.is_empty():
		var c: Vector2i = q.pop_front()
		for d in cells[c]["conn"]:
			var n: Vector2i = c + d
			if cells[n]["depth"] < 0:
				cells[n]["depth"] = cells[c]["depth"] + 1
				q.append(n)
	var sanctum := entrance
	for r in rooms:
		if cells[r]["depth"] > cells[sanctum]["depth"]:
			sanctum = r
	# hazards: CO2 in the two deepest ordinary rooms, theme hazard elsewhere
	var ordinary: Array = rooms.filter(func(r): return r != sanctum and r != entrance)
	ordinary.sort_custom(func(a, b): return cells[a]["depth"] > cells[b]["depth"])
	for i in mini(2, ordinary.size()):
		cells[ordinary[i]]["hazard"] = "co2_pool"
	var th: String = THEME_HAZARD.get(theme, "")
	if th != "":
		var spots := 0
		for k2 in keys:
			if spots >= 3:
				break
			var cell: Dictionary = cells[k2]
			if k2 == entrance or k2 == sanctum or cell["hazard"] != "":
				continue
			var want_room := th in ["cave_flood", "cave_heat", "cave_spores", "sea_cave_surge", "sanctum_hum"]
			if cell["room"] == want_room and rng.randf() < 0.6:
				cell["hazard"] = th
				spots += 1
	var extra: String = THEME_EXTRA.get(theme, "")
	if extra != "":
		var corridors: Array = keys.filter(func(k3): return k3 != entrance and k3 != sanctum and not cells[k3]["room"] and cells[k3]["hazard"] == "")
		var placed := 0
		for k3 in corridors:
			if placed < 2 and rng.randf() < 0.5:
				cells[k3]["hazard"] = extra
				placed += 1
		if placed == 0 and not corridors.is_empty():
			cells[corridors[rng.randi() % corridors.size()]]["hazard"] = extra
	return {"cells": cells, "entrance": entrance, "sanctum": sanctum, "theme": theme}

static func _add(cells: Dictionary, c: Vector2i, room: bool) -> void:
	cells[c] = {"room": room, "conn": [], "depth": -1, "hazard": ""}

static func _link(cells: Dictionary, a: Vector2i, b: Vector2i) -> void:
	var d := b - a
	if not cells[a]["conn"].has(d):
		cells[a]["conn"].append(d)
	if not cells[b]["conn"].has(-d):
		cells[b]["conn"].append(-d)
