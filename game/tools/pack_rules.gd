extends RefCounted
## v4.8 P1: which pack each shipped file goes into, worked out from the game's own data (the species
## tables, the regions, the sectors, the constants the scripts load by) — no list to keep by hand: a new
## species or region follows by itself. tools/pack_groups.gd writes it out for tools/web/split_pack.py;
## tests/test_pack_groups.gd checks it.
##
## What comes out of build() (paths without "res://", as the packs store them):
##   files    {source file: pack} for every file that leaves the core pack; a file not in it is core
##   packs    {pack: [source files]}
##   planets  {planet: [packs]} — what has to be mounted, besides core, to land there
##   ship     [packs] of the warp scene
##   needs    {planet: [source files]} — everything the planet loads that may be in an add-on pack
##   deps     {source file: [source files]} — what each scene or resource loads by itself (ext_resource)
## tools/web/split_pack.py splits by `files` and fails the build unless every need and every dependency
## is inside core plus the packs listed.
##
## The packs:
##   core            everything not named below
##   planet.<id>     the planet's height, biome and shading maps (every region), its ambience and cave ambience
##   fauna.<...>     creature models, grouped by who hosts them: models with the same set of planets share
##                   a pack (fauna.<planet> for the ones a single planet hosts besides the gate world,
##                   which hosts every planet's animals; fauna.<first model> otherwise), so no planet
##                   downloads a model it does not have
##   sky.<sector>    the sector's night panorama and the moons and giants only its planets' skies show
##   city            Nova Terra's market, citizens, city characters and colony buildings
##   ship            the warp scene: the cruiser and the globes seen from space

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const Species = preload("res://data/species.gd")
const Globes = preload("res://data/globes.gd")
const NovaTerra = preload("res://scripts/world/novaterra.gd")
const Warp = preload("res://scripts/warp.gd")
const AudioNode = preload("res://autoload/audio.gd")

const CITY := "city"
const SHIP := "ship"
const CREATURES := "res://assets/models/creatures/"
const TERRAIN := ["res://assets/terrain/%s_h.bin", "res://assets/terrain/%s_biome.bin", "res://assets/terrain/%s_meta.json",
	"res://assets/terrain/%s_ao.bin", "res://assets/terrain/%s_blend.png"]
const MURMUR := AudioNode.PATH % "market_murmur"
const EVERYWHERE := ["res://assets/thirdparty/beacon.glb"]   # in a city folder, yet every pod has one (planet_world)

# ------------------------------------------------------------------ what each planet needs
## Every map of a planet, by file stem ("pyro", "pyro__caldera" ...).
static func stems(pid: String) -> Array:
	return Regions.ids(pid).map(func(r): return Regions.stem(pid, r))

## The creature models (archetypes) a planet can show, in any of its regions, its colossi and its cave
## included: {archetype: true}. The gate world hosts every planet's species (Species.GATE).
static func models_of(pid: String) -> Dictionary:
	var out := {}
	for r in Regions.ids(pid):
		for sp in Regions.species_for(pid, r) + CreatureSpawner.colossi_for_map(pid, r):
			out[String(sp["archetype"])] = true
	for sp in Species.for_planet(pid) + Species.colossi_for(pid):   # (the cave's guardians come from these)
		out[String(sp["archetype"])] = true
	return out

## The files of one creature model: the near, the far (_lod) and a colossus's distant one (_far), with
## the textures the importer keeps beside them. `all`: every creature file and `known` every model
## name, so "worm" does not take the files of a "worm_queen".
static func model_files(archetype: String, all: Array, known: Array) -> Array:
	var out := []
	for f in all:
		if owner_of(f, known) == archetype:
			out.append(f)
	return out

## The model a creature file belongs to: the longest known name it starts with ("" for none).
static func owner_of(file: String, known: Array) -> String:
	var stem := file.get_file().get_basename()
	if not stem.begins_with("creature_"):
		return ""
	stem = stem.trim_prefix("creature_")
	var best := ""
	for k in known:
		if (stem == k or stem.begins_with(k + "_")) and k.length() > best.length():
			best = k
	return best

## The panoramas (both qualities) and body maps a planet's skies draw, in every region.
static func sky_files(pid: String) -> Array:
	var out := {}
	for r in Regions.ids(pid):
		var view := Regions.planet_view(pid, r)
		var fx := SkyWeather.sky_fx(view)
		for q in ["high", "low"]:
			out[SkyWeather.pano_path(fx, q)] = true
		for t in SkyWeather.body_textures(view.get("sky", {})):
			if t != "":
				out[t] = true
	return out.keys()

static func ambience_files(pid: String) -> Array:
	return [AudioNode.PATH % ("amb_" + pid), AudioNode.PATH % ("amb_%s_cave" % pid)].filter(func(p): return ResourceLoader.exists(p))

## The files under a folder (recursively), without the importer's own .import files.
static func files_in(dir: String) -> Array:
	var out := []
	var d := dir if dir.ends_with("/") else dir + "/"
	for f in DirAccess.get_files_at(d):
		if not (f.ends_with(".import") or f.ends_with(".uid") or f.ends_with(".md")):
			out.append(d + f)
	for sub in DirAccess.get_directories_at(d):
		out.append_array(files_in(d + sub))
	out.sort()
	return out

## The city's files: the folders its scripts load from.
static func city_files() -> Array:
	var out := {}
	for dir in [Market.M, Crowd.MODEL.get_base_dir(), Crowd.TEX.get_base_dir(), CrowdJobs.PICTURE.get_base_dir(), NovaTerra.T, NovaTerra.SHOP_DIR]:
		for f in files_in(dir):
			out[f] = true
	for f in files_in("res://assets/models/characters"):   # the city's own characters (CityNpc)
		if f.get_file().begins_with("city_"):
			out[f] = true
	out[MURMUR] = true
	for f in EVERYWHERE:
		out.erase(f)
	return out.keys()

## The warp scene's files: the cruiser (the lander beside it stands on every planet) and the globes.
static func ship_files() -> Array:
	var stem := Warp.SHIP_PATH.get_file().get_basename()
	return files_in(Warp.SHIP_PATH.get_base_dir()).filter(func(f): return f.get_file().begins_with(stem)) + files_in(Globes.DIR)

# ------------------------------------------------------------------ the groups
static func build(planets: Array = Planets.ORDER) -> Dictionary:
	var errors := []
	var file_pack := {}       # source file -> pack
	var needs := {}           # planet -> {source file: true}
	var used := {}            # planet -> {pack: true}
	for pid in planets:
		needs[pid] = {}
		used[pid] = {}
	var put := func(f: String, pack: String) -> void:
		if file_pack.get(f, pack) != pack:
			errors.append("%s is claimed by %s and %s" % [f, file_pack[f], pack])
		file_pack[f] = pack
	# a planet's own maps and ambience
	for pid in planets:
		var own := []
		for stem in stems(pid):
			for t in TERRAIN:
				own.append(t % stem)
		for f in own:
			if not FileAccess.file_exists(f):
				errors.append("%s has no terrain file %s" % [pid, f])
		for f in own + ambience_files(pid):
			put.call(f, "planet." + pid)
			needs[pid][f] = true
	# creature models, by the set of planets that host them
	var hosts := {}           # model -> [planets]
	for pid in planets:
		for m in models_of(pid):
			if not hosts.has(m):
				hosts[m] = []
			hosts[m].append(pid)
	var fauna := fauna_groups(hosts, files_in(CREATURES))
	errors.append_array(fauna["errors"])
	for pack in fauna["packs"]:
		for f in fauna["packs"][pack]:
			put.call(f, pack)
			for pid in fauna["hosts"][pack]:
				needs[pid][f] = true
	# the skies: what only one sector's planets show leaves core
	var seen_in := {}         # sky file -> {sector: true}
	for pid in planets:
		for f in sky_files(pid):
			if not ResourceLoader.exists(f):
				errors.append("%s has no sky texture %s" % [pid, f])
			needs[pid][f] = true
			if not seen_in.has(f):
				seen_in[f] = {}
			seen_in[f][Sectors.of_planet(pid)] = true
	for f in seen_in:
		if seen_in[f].size() == 1:
			put.call(f, "sky." + String(seen_in[f].keys()[0]))
	# the city and the warp scene
	for f in city_files():
		put.call(f, CITY)
		for pid in planets:
			if Planets.get_planet(pid).get("is_hub", false):
				needs[pid][f] = true
	for f in ship_files():
		put.call(f, SHIP)
	# planet -> packs, and the plain lists
	var packs := {}
	for f in file_pack:
		if not packs.has(file_pack[f]):
			packs[file_pack[f]] = []
		packs[file_pack[f]].append(_plain(f))
	for pid in planets:
		for f in needs[pid]:
			if file_pack.has(f):
				used[pid][file_pack[f]] = true
	var out := {"errors": errors, "files": {}, "packs": {}, "planets": {}, "ship": [SHIP], "needs": {}, "deps": {}}
	for f in file_pack:
		out["files"][_plain(f)] = file_pack[f]
	for p in packs:
		packs[p].sort()
		out["packs"][p] = packs[p]
	for pid in planets:
		out["planets"][pid] = _in_order(used[pid].keys())
		var n: Array = needs[pid].keys().map(func(f): return _plain(f))
		n.sort()
		out["needs"][pid] = n
	out["deps"] = dependencies(errors)
	return out

## The creature packs for `hosts` ({model: [planets]}) out of the creature files `all`:
## {packs: {name: [files]}, hosts: {name: [planets]}, errors: [text]}. A model without a file (the game
## would show nothing) and a file no species uses (it would ship in core for nobody) are errors.
static func fauna_groups(hosts: Dictionary, all: Array) -> Dictionary:
	var out := {"packs": {}, "hosts": {}, "errors": []}
	var known := hosts.keys()
	known.sort()
	var groups := {}          # "a,b,c" (planets) -> [models]
	var owned := {}
	for m in known:
		var near: String = Creature.MODEL_DIR % m
		if not (near in all or Creature.MODEL_DIR % (m + "_far") in all):
			out["errors"].append("species model \"%s\" (on %s) has no file %s" % [m, ", ".join(hosts[m]), near])
			continue
		var key := ",".join(hosts[m])
		if not groups.has(key):
			groups[key] = []
		groups[key].append(m)
	for key in groups:
		var planets: Array = Array(String(key).split(","))
		var pack := "fauna." + _group_name(planets, groups[key])
		if out["packs"].has(pack):
			out["errors"].append("two creature packs are called " + pack)
		out["packs"][pack] = []
		out["hosts"][pack] = planets
		for m in groups[key]:
			for f in model_files(m, all, known):
				out["packs"][pack].append(f)
				owned[f] = true
	for f in all:
		if not owned.has(f):
			out["errors"].append("%s belongs to no species on any planet (remove it, or give its model to one)" % f)
	return out

## fauna.<planet> for the models only one planet and the gate world host, fauna.<first model> for the rest
## (a model is in one group, so no two groups share a name).
static func _group_name(hosts: Array, models: Array) -> String:
	var own := hosts.filter(func(p): return p != Species.GATE)
	return String(own[0]) if own.size() == 1 and Species.GATE in hosts else String(models[0])

## The planet's own pack first (its map decides whether a landing can start), then the sky, the city and
## the animals.
static func _in_order(names: Array) -> Array:
	var rank := func(n: String) -> int:
		return ["planet", "sky", "city", "fauna"].find(n.get_slice(".", 0))
	names.sort_custom(func(a, b): return [rank.call(a), a] < [rank.call(b), b])
	return names

static func _plain(f: String) -> String:
	return f.trim_prefix("res://")

## What every scene and resource of the game loads by itself, so the split can be checked closed:
## a pack that is mounted must find all of it in core or in itself.
static func dependencies(errors: Array) -> Dictionary:
	var out := {}
	for dir in ["res://assets", "res://scenes", "res://ui", "res://shaders"]:
		for f in files_in(dir):
			if not ResourceLoader.exists(f):
				continue   # (data files: .bin, .json)
			var deps := []
			for d in ResourceLoader.get_dependencies(f):
				var p := String(d).get_slice("::", 2) if String(d).contains("::") else String(d)
				if p.begins_with("uid://"):
					p = ResourceUID.get_id_path(ResourceUID.text_to_id(p)) if ResourceUID.has_id(ResourceUID.text_to_id(p)) else ""
				if p == "":
					errors.append("%s names a missing resource: %s" % [f, d])
				else:
					deps.append(_plain(p))
			if not deps.is_empty():
				out[_plain(f)] = deps
	return out
