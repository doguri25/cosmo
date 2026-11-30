class_name CreatureSpawner
extends RefCounted
## Places creatures by habitat zone (species "zone": shore, ocean, canyon, cave, basin,
## plains, volcano). Random per run (GameState.seed_for), the same within a run.
## v4: colossi come first (Colossus, see _spawn_colossi), then the ordinary pool.
## v4.2 §6.4: the swimmers (move "swim") after them, in the sea or a lake (_spawn_swimmers): schools
## (SwimSchool), solitary swimmers and seabed gardens, each species "max" times.

const COUNT := 96
const SWIM_SPECIES_MAX := 4      # the gate world hosts every planet's species: at most this many swimmers
const GARDEN := [3, 5]           # seabed garden: this many animals round one spot

## region (v4 §7): the creatures of that region of the planet (data/regions.gd species_for);
## "main" keeps the planet's own list and run-seed key.
static func spawn(parent: Node3D, planet_id: String, hf: HeightField, layout: Dictionary, player: Node3D, region: String = "main") -> Array:
	var Regions = load("res://data/regions.gd")
	var pool: Array = Regions.species_for(planet_id, region)
	var out: Array = []
	_spawn_colossi(parent, planet_id, hf, layout, player, out, region)
	pool = pool.filter(func(sp): return not sp.get("colossal", false))   # those walk as a Colossus, once
	var swimmers := pool.filter(func(sp): return sp["move"] == "swim")
	pool = pool.filter(func(sp): return sp["move"] != "swim")
	if pool.is_empty():
		_spawn_swimmers(parent, swimmers, hf, layout, player, out, Regions.seed_key(planet_id, region))
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:creatures" % Regions.seed_key(planet_id, region))
	var spawned := {}
	for i in COUNT:
		var sp: Dictionary = pool[i % pool.size()]
		if spawned.get(sp["id"], 0) >= int(sp.get("max", 9999)):
			continue   # giants are rare
		var pos = _find_spot(sp, hf, layout, rng)
		if pos == null:
			continue
		var c := Creature.new()
		c.name = "Creature_%d" % i
		c.player = player
		parent.add_child(c)
		c.setup(sp, pos, hf, hf.water_level, i * 1.13)
		out.append(c)
		spawned[sp["id"]] = spawned.get(sp["id"], 0) + 1
	_spawn_swimmers(parent, swimmers, hf, layout, player, out, Regions.seed_key(planet_id, region))   # after the land animals
	return out

## v4 §5: the colossi (species "colossal"), one each, driven by Colossus: on the main map the
## planet's own, in a region only those its species list names (regions.gd).
static func colossi_for_map(planet_id: String, region: String = "main") -> Array:
	if region == "" or region == "main":
		return load("res://data/species.gd").colossi_for(planet_id)
	return load("res://data/regions.gd").species_for(planet_id, region).filter(func(sp): return sp.get("colossal", false))

static func _spawn_colossi(parent: Node3D, planet_id: String, hf: HeightField, layout: Dictionary, player: Node3D, out: Array, region: String = "main") -> void:
	for sp in colossi_for_map(planet_id, region):
		var c := Colossus.new()
		c.name = "Colossus_" + String(sp["id"])
		c.player = player
		parent.add_child(c)
		c.setup(sp, Colossus.start_position(sp, hf, layout), hf, hf.water_level, float(out.size()))
		out.append(c)

## v4.2 §6.4: the swimmers of the map, from their own run-seeded stream (the land animals' places
## do not depend on them).
static func _spawn_swimmers(parent: Node3D, pool: Array, hf: HeightField, layout: Dictionary, player: Node3D, out: Array, key: String) -> void:
	if pool.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:swimmers" % key)
	if pool.size() > SWIM_SPECIES_MAX:
		var pick := pool.duplicate()
		for i in range(pick.size() - 1, 0, -1):   # seeded shuffle
			var j := rng.randi() % (i + 1)
			var t = pick[i]
			pick[i] = pick[j]
			pick[j] = t
		pool = pick.slice(0, SWIM_SPECIES_MAX)
	var n := 0
	for sp in pool:
		for k in int(sp.get("max", 3)):
			var pos = find_water_spot(sp, hf, layout, rng)
			if pos == null:
				continue
			var group := [pos]
			if sp.get("swim", "solo") == "bottom":   # a garden: a few animals round the spot
				for g in rng.randi_range(GARDEN[0], GARDEN[1]) - 1:
					var a := rng.randf() * TAU
					var q: Vector3 = pos + Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(1.2, 4.0)
					var band := Creature.water_band(hf, q.x, q.z, hf.water_level)
					if not band.is_empty() and hf.water_level - hf.height_at(q.x, q.z) >= float(sp["depth"][0]) + 0.5:
						group.append(Vector3(q.x, hf.height_at(q.x, q.z), q.z))
			for at in group:
				var c: Creature = SwimSchool.new() if sp.get("swim", "solo") == "school" else Creature.new()
				c.name = "Swimmer_%d" % n
				c.player = player
				parent.add_child(c)
				c.setup(sp, at, hf, hf.water_level, n * 1.37 + 0.5)
				out.append(c)
				n += 1

## A place in the sea (zone "ocean") or a lake (zone "lake") deep enough for the species: the
## swimming height inside its depth band, or the seabed for a garden. null when none is found.
static func find_water_spot(sp: Dictionary, hf: HeightField, L: Dictionary, rng: RandomNumberGenerator):
	var water: Dictionary = L.get("lake" if sp.get("zone", "ocean") == "lake" else "ocean", {})
	if water.is_empty():
		water = L.get("ocean", {})
	var c := Layout.v2(water["c"]) if water.has("c") else Vector2.ZERO
	var r := float(water.get("r", 600.0))
	var d: Array = sp.get("depth", [1.0, 30.0])
	var bottom: bool = sp.get("swim", "solo") == "bottom"
	var need := maxf(float(d[0]) + 1.0, 3.0 if bottom else Creature.SWIM_MIN_DEPTH + 1.2)
	for attempt in 80:
		var a := rng.randf() * TAU
		var p := c + Vector2(cos(a), sin(a)) * sqrt(rng.randf()) * r * 0.92
		if absf(p.x) > 720.0 or absf(p.y) > 720.0:
			continue
		var b := hf.biome_at(p.x, p.y)
		if b != HeightField.BIOME_OCEAN and b != HeightField.BIOME_LAKE:
			continue
		var bed := hf.height_at(p.x, p.y)
		var depth := hf.water_level - bed
		if depth < need or depth > Creature.SWIM_MAX_DEPTH + 0.5:
			continue
		if bottom:
			if depth > float(d[1]):
				continue
			return Vector3(p.x, bed, p.y)
		var band := Creature.water_band(hf, p.x, p.y, hf.water_level)
		var lo := maxf(band[0], hf.water_level - float(d[1]))
		var hi := minf(band[1], hf.water_level - float(d[0]))
		if lo > hi:
			lo = band[0]
			hi = band[1]
		return Vector3(p.x, rng.randf_range(lo, hi), p.y)
	return null

static func _find_spot(sp: Dictionary, hf: HeightField, L: Dictionary, rng: RandomNumberGenerator):
	var zone: String = sp["zone"]
	var move: String = sp["move"]
	var land := Layout.v2(L["landing"])
	for attempt in 60:
		var c := Vector2.ZERO
		var r := 0.0
		match zone:
			"shore":
				c = Layout.v2(L["ocean"]["c"]); r = float(L["ocean"]["r"]) + 60.0
			"ocean":
				c = Layout.v2(L["ocean"]["c"]); r = float(L["ocean"]["r"]) * 0.75
			"canyon":
				var zs: Array = L.get("hazard_zones", [])
				if zs.is_empty():
					c = Vector2.ZERO; r = 600.0
				else:
					var z: Dictionary = zs[rng.randi() % zs.size()]
					c = Layout.v2(z["c"]); r = float(z["r"]) + 40.0
			"cave":
				if L["cave"].has("entrance"):
					c = Layout.v2(L["cave"]["entrance"]); r = 90.0
				else:
					r = 600.0
			"basin":
				c = land; r = 260.0
			"volcano":
				if not L.get("craters", []).is_empty():
					c = Layout.v2(L["craters"][0]["c"]); r = float(L["craters"][0]["r"]) * 2.0
				else:
					r = 600.0
			_:
				r = 640.0
		var a := rng.randf() * TAU
		var d := sqrt(rng.randf()) * r
		var p := c + Vector2(cos(a), sin(a)) * d
		if absf(p.x) > 700.0 or absf(p.y) > 700.0 or p.distance_to(land) < 30.0:
			continue
		var h := hf.height_at(p.x, p.y)
		var b := hf.biome_at(p.x, p.y)
		if b == HeightField.BIOME_RIVER or b == HeightField.BIOME_CAVE:
			continue
		if move == "water":
			if h < hf.water_level - 0.5:
				return Vector3(p.x, hf.water_level, p.y)
			continue
		if h < hf.water_level + 0.5:
			continue
		if hf.normal_at(p.x, p.y).y < 0.8:
			continue
		var y := h + (float(sp.get("hover", 5.0)) if move == "fly" else 0.0)
		return Vector3(p.x, y, p.y)
	return null
