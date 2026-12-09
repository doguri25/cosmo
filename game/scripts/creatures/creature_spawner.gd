class_name CreatureSpawner
extends RefCounted
## Places creatures by habitat zone (species "zone": shore, ocean, canyon, cave, basin,
## plains, volcano). Random per run (GameState.seed_for), the same within a run.
## v4: colossi come first (Colossus, see _spawn_colossi), then the ordinary pool.
## v4.2 §6.4: the swimmers (move "swim") after them, in the sea or a lake (_spawn_swimmers): schools
## (SwimSchool), solitary swimmers and seabed gardens, each species "max" times.
## v4.4: the animal-form horrors (species "horror") are HorrorCreature (new_creature); zone "ruins" puts an
## animal round one of the map's ruins or rib fossils (the sites the Ruins hook builds this run).
## v4.3: the gate world (Species.GATE, main map) hosts every planet's species; gate_pool() and the
## spawn loop hold its hostile land animals to about GATE_HOSTILE_SHARE, as on the other worlds,
## with at most GATE_CAVE_HOSTILES hostile species round its cave mouth.
## v4.7: the new horror species (few of each) take the first slots (few_first), the cycle the rest.

const Species = preload("res://data/species.gd")
## v4.6 §C: twice the animals of v4.5.2 (96): every planet has twice the species, each about as many
## as before. The swimmers double the same way (each new swimmer species has its own "max"), so the
## per-species "max" stays and only the cap on swimmer species per map doubles.
const COUNT := 192
const SWIM_SPECIES_MAX := 8      # the gate world hosts every planet's species: at most this many swimmers
const GARDEN := [3, 5]           # seabed garden: this many animals round one spot
const CAVE_ZONE_R := 90.0        # zone "cave": this far round the cave entrance
const GATE_HOSTILE_SHARE := 0.25   # v4.3: the gate world's land animals, at most about this share hostile (other worlds: median ~0.26)
const GATE_CAVE_HOSTILES := 2    # v4.3: ... and this many hostile species round its cave mouth
const RUINS_RING := 40.0         # v4.4: zone "ruins" — within this many metres of a ruin's footprint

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
	var gate := planet_id == Species.GATE and (region == "" or region == "main")
	if gate:
		pool = gate_pool(pool, planet_id, Regions.seed_key(planet_id, region))
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:creatures" % Regions.seed_key(planet_id, region))
	var sites := []   # v4.4: zone "ruins" — the run's ruins and rib fossils, where the Ruins hook builds them
	if pool.any(func(sp): return sp["zone"] == "ruins"):
		sites = Ruins.plan_sites(hf, layout, planet_id, GameState.seed_for("%s:ruins" % Regions.seed_key(planet_id, region)))
	var spawned := {}
	var hostile_n := 0
	# v4.7: the few new species first, then the cycle over the others. v4.7.1: not at the gate world, which
	# hosts every planet's species: there they take their turn in the cycle like the rest (first, they were
	# its commonest animals)
	var slots := [] if gate else few_first(pool)
	if not slots.is_empty() and pool.any(func(sp): return not _few(sp)):
		pool = pool.filter(func(sp): return not _few(sp))
	for i in COUNT:
		var sp: Dictionary = slots[i] if i < slots.size() else pool[(i - slots.size()) % pool.size()]
		if spawned.get(sp["id"], 0) >= int(sp.get("max", 9999)):
			continue   # giants are rare
		var hostile := _hostile(sp)
		if gate and hostile and hostile_n >= roundi(COUNT * GATE_HOSTILE_SHARE):
			continue
		var pos = _find_spot(sp, hf, layout, rng, gate and hostile and sp["zone"] != "cave", sites)
		if pos == null:
			continue
		if hostile:
			hostile_n += 1
		var c := new_creature(sp)
		c.name = "Creature_%d" % i
		c.player = player
		parent.add_child(c)
		c.setup(sp, pos, hf, hf.water_level, i * 1.13)
		out.append(c)
		spawned[sp["id"]] = spawned.get(sp["id"], 0) + 1
	_spawn_swimmers(parent, swimmers, hf, layout, player, out, Regions.seed_key(planet_id, region))   # after the land animals
	return out

## v4.7: the slots before the cycle. The v4.7 species are few (max 2-5), so a turn of the cycle over
## the whole pool would leave most of their slots empty and the map short of animals. They come first,
## each up to its max, and the cycle shares the rest of COUNT among the planet's other species as
## before. With no v4.7 species in the pool the map is as in v4.6.
static func few_first(pool: Array) -> Array:
	var slots := []
	for sp in pool:
		if _few(sp):
			for k in int(sp.get("max", 1)):
				slots.append(sp)
	return slots

static func _few(sp: Dictionary) -> bool:
	return sp.get("added", "") == "v4.7"

## v4.4: the creature node for a species (the animal-form horrors have their own behaviour).
static func new_creature(sp: Dictionary) -> Creature:
	return HorrorCreature.new() if sp.has("horror") else Creature.new()

## Hostile like Creature.is_hostile (aggressive, not a colossus).
static func _hostile(sp: Dictionary) -> bool:
	return bool(sp.get("aggressive", false)) and not sp.get("colossal", false)

## v4.3: the gate world's land pool: every calm species, its own hostile ones and a run-seeded draw of
## the other hostile species, as many as make about GATE_HOSTILE_SHARE of the species, at most
## GATE_CAVE_HOSTILES of them living round the cave mouth (zone "cave"). Keeps the pool's order.
static func gate_pool(pool: Array, planet_id: String, key: String) -> Array:
	var calm := pool.filter(func(sp): return not _hostile(sp))
	var hostile := pool.filter(func(sp): return _hostile(sp))
	var rng := RandomNumberGenerator.new()
	rng.seed = GameState.seed_for("%s:gate_hostiles" % key)
	for i in range(hostile.size() - 1, 0, -1):   # seeded shuffle
		var j := rng.randi() % (i + 1)
		var t = hostile[i]
		hostile[i] = hostile[j]
		hostile[j] = t
	var want := roundi(calm.size() * GATE_HOSTILE_SHARE / (1.0 - GATE_HOSTILE_SHARE))
	var keep := {}
	var cave_n := 0
	for own in [true, false]:   # its own hostile species first
		for sp in hostile:
			if (sp["planet"] == planet_id) != own or keep.has(sp["id"]) or (not own and keep.size() >= want):
				continue
			if sp["zone"] == "cave":
				if cave_n >= GATE_CAVE_HOSTILES:
					continue
				cave_n += 1
			keep[sp["id"]] = true
	return pool.filter(func(sp): return not _hostile(sp) or keep.has(sp["id"]))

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

## off_cave (v4.3, the gate world's hostiles of other zones): not within CAVE_ZONE_R of the cave entrance.
## sites (v4.4, zone "ruins"): Ruins.plan_sites of the map — a ring round one of them (anywhere without).
static func _find_spot(sp: Dictionary, hf: HeightField, L: Dictionary, rng: RandomNumberGenerator, off_cave := false, sites: Array = []):
	var zone: String = sp["zone"]
	var move: String = sp["move"]
	var land := Layout.v2(L["landing"])
	var cave_at := Layout.v2(L["cave"]["entrance"]) if L["cave"].has("entrance") else Vector2(1e6, 1e6)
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
					c = cave_at; r = CAVE_ZONE_R
				else:
					r = 600.0
			"basin":
				c = land; r = 260.0
			"ruins":
				if sites.is_empty():
					r = 640.0
				else:
					var st: Dictionary = sites[rng.randi() % sites.size()]
					c = st["c"]; r = float(st["r"]) + RUINS_RING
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
		if zone == "ruins" and not sites.is_empty() and d < r - RUINS_RING + 3.0:
			continue   # round the site, not inside the fossil or the wall
		if off_cave and p.distance_to(cave_at) < CAVE_ZONE_R:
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
