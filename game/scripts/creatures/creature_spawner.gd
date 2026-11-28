class_name CreatureSpawner
extends RefCounted
## Places creatures by habitat zone (species "zone": shore, ocean, canyon, cave, basin,
## plains, volcano). Random per run (GameState.seed_for), the same within a run.
## v4: colossi come first (Colossus, see _spawn_colossi), then the ordinary pool.

const COUNT := 96

## region (v4 §7): the creatures of that region of the planet (data/regions.gd species_for);
## "main" keeps the planet's own list and run-seed key.
static func spawn(parent: Node3D, planet_id: String, hf: HeightField, layout: Dictionary, player: Node3D, region: String = "main") -> Array:
	var Regions = load("res://data/regions.gd")
	var pool: Array = Regions.species_for(planet_id, region)
	var out: Array = []
	_spawn_colossi(parent, planet_id, hf, layout, player, out, region)
	pool = pool.filter(func(sp): return not sp.get("colossal", false))   # those walk as a Colossus, once
	if pool.is_empty():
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
