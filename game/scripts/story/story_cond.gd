class_name StoryCond
extends RefCounted
## Story conditions (spec v4 §9): what a scene or mission waits for, checked against GameState
## and the story state. Everything is read from the data at run time (planets, sectors,
## regions, species, hazards, layout), so content another task adds later is covered as soon
## as it exists, and a condition on content that is not there yet is "dormant" (exists() false).
##
## A condition is a dictionary; its keys are ANDed. Keys:
##   at: planet (on it now) · visited: planet · visited_in: sector (+count; non-hub planets)
##   region: "<planet>:<region>" · regions: n (visited regions other than "main")
##   chapter: id · core: planet · cores: n · gate: sector · final_gate: true
##   scanned: species · scanned_n: n (+sector, on, aggressive) · captured: species · captured_n: n
##   colossus: species · colossi_n: n
##   hazard: id (+survived) · hazards_n: n (+survived) · disaster: kind (+on, survived)
##   site: mural|obelisk|observatory|fossil|relic (+count, on, sector)
##   item: id · items_n: n · credits: n · analyzed: n · quiz: n · note: science note id
##   var: name (+ge, le, eq) · any: [conditions] · all: [conditions]
## Modifiers (count, on, sector, survived, aggressive, ge, le, eq) refine the key they sit with.

const MODIFIERS := ["count", "on", "sector", "survived", "aggressive", "ge", "le", "eq"]
const SITE_KINDS := ["mural", "obelisk", "observatory", "fossil", "relic"]
const REGIONS_PATH := "res://data/regions.gd"

# ------------------------------------------------------------------ data (read at run time)
static func planets() -> Dictionary:
	return load("res://data/planets.gd").ALL

static func species() -> Array:
	return load("res://data/species.gd").all()   # v4.6 §C: the new species count as well

static func hazards() -> Array:
	return load("res://data/hazards.gd").DEFS

## regions.gd (plan v4 shared interface): {planet: [{"id", "name", ...}, ...]}; {} when absent.
static func regions() -> Dictionary:
	if not ResourceLoader.exists(REGIONS_PATH):
		return {}
	var s = load(REGIONS_PATH)
	if s == null:
		return {}
	var r = s.get_script_constant_map().get("REGIONS", {})
	return r if r is Dictionary else {}

## "<planet>:<region>" keys of every region in the data; "main" stands for each planet's map.
static func region_keys() -> Array:
	var out := []
	var reg := regions()
	for p in planets():
		out.append("%s:main" % p)
		for r in reg.get(p, []):
			if r is Dictionary and String(r.get("id", "")) != "main":
				out.append("%s:%s" % [p, r["id"]])
	return out

static func planets_of_species(sp: Dictionary) -> Array:
	var ps = sp.get("planets", [])
	if ps is Array and not ps.is_empty():
		return ps
	return [sp.get("planet", "")]

static func is_colossus(sp: Dictionary) -> bool:
	return sp.get("colossal", false) == true

static func species_by_id(id: String) -> Dictionary:
	for sp in species():
		if sp["id"] == id:
			return sp
	return {}

static func hazard_by_id(id: String) -> Dictionary:
	for h in hazards():
		if h["id"] == id:
			return h
	return {}

## Planets a hazard can meet you on (cave hazards: the cave of their theme planet, "*" = any).
static func hazard_planets(h: Dictionary) -> Array:
	if h.get("planet", "") != "cave":
		return [h.get("planet", "")]
	var th: String = h.get("theme", "*")
	if th != "*":
		return [th]
	return planets().keys().filter(func(p): return not planets()[p].get("is_hub", false))

## The last sector of the Starway that is open and has a gate; its gate is the final one.
static func final_sector() -> String:
	var out := ""
	for s in Sectors.ORDER:
		if Sectors.ALL[s]["status"] == "open" and Sectors.ALL[s]["gate"] != "":
			out = s
	return out

static func sector_open_in_data(s: String) -> bool:
	return Sectors.ALL.has(s) and Sectors.ALL[s]["status"] == "open"

## Species a counting condition looks at (sector / on / aggressive filters).
static func species_matching(c: Dictionary) -> Array:
	var out := []
	for sp in species():
		var ps := planets_of_species(sp)
		if c.has("on") and not ps.has(c["on"]):
			continue
		if c.has("sector") and not ps.any(func(p): return planets().has(p) and planets()[p].get("sector", "") == c["sector"]):
			continue
		if c.has("aggressive") and bool(sp.get("aggressive", false)) != bool(c["aggressive"]):
			continue
		out.append(sp)
	return out

## Hazard events a disaster / hazards_n condition can be met with.
static func hazards_matching(c: Dictionary) -> Array:
	var out := []
	for h in hazards():
		if h.get("kind", "") != "event":
			continue
		if c.has("disaster") and String(h.get("disaster", "")) != String(c["disaster"]):
			continue
		if c.has("on") and not hazard_planets(h).has(c["on"]):
			continue
		out.append(h)
	return out

## Planets a site / visited_in condition covers.
static func planets_matching(c: Dictionary) -> Array:
	var out := []
	for p in planets():
		if c.has("on") and p != c["on"]:
			continue
		if c.has("sector") and planets()[p].get("sector", "") != c["sector"]:
			continue
		out.append(p)
	return out

## [planet, ...] one entry per site of a kind in the layout (relic = the planet-wide Architect
## ruins, mural/obelisk/observatory = layout "ruins", fossil = layout "horror" rib fossils).
static func sites(kind: String, c: Dictionary = {}) -> Array:
	var out := []
	for p in planets_matching(c):
		var lay := Layout.get_planet(p)
		match kind:
			"relic":
				for _i in lay.get("pois", []).size():
					out.append(p)
			"fossil":
				for s in lay.get("horror", []):
					if s.get("type", "") == "rib_fossil":
						out.append(p)
			_:
				for s in lay.get("ruins", []):
					if s.get("type", "") == kind:
						out.append(p)
	return out

static func _site_key_matches(kind: String, p: String, key: String) -> bool:
	if kind == "relic":
		# planet_world's relic keys: "poi_<planet>_poi_<i>" on the main map and
		# "poi_<planet>_<region>_poi_<i>" in a region (Regions.seed_key with ':' as '_')
		var pre := "poi_%s_" % p
		if not key.begins_with(pre):
			return false
		var tail := key.substr(pre.length())
		if tail.begins_with("poi_"):
			return true
		var cut := tail.find("_poi_")
		return cut > 0 and load("res://data/regions.gd").has_region(p, tail.substr(0, cut))
	var head := "poi:%s_%s" % [kind, p]
	if not key.begins_with(head):
		return false
	var rest := key.substr(head.length())
	return rest == "" or rest.begins_with("_") or rest.begins_with(":")

static func sites_done(kind: String, c: Dictionary) -> int:
	var n := 0
	var ps := planets_matching(c)
	for k in GameState.seen_notes:
		for p in ps:
			if _site_key_matches(kind, p, String(k)):
				n += 1
				break
	return n

static func visited_regions() -> Dictionary:
	var v = GameState.get("visited_regions")
	return v if v is Dictionary else {}

static func region_visited(key: String) -> bool:
	if key.ends_with(":main"):
		return GameState.visited.has(key.get_slice(":", 0)) or visited_regions().has(key)
	return visited_regions().has(key)

static func chapter_dict(id: String) -> Dictionary:
	for ch in Progression.chapters():
		if ch["id"] == id:
			return ch
	return {}

# ------------------------------------------------------------------ evaluation
static func met(c: Dictionary, st: Dictionary = {}) -> bool:
	for k in c:
		if MODIFIERS.has(k):
			continue
		if not _met_key(String(k), c, st):
			return false
	return true

static func _met_key(k: String, c: Dictionary, st: Dictionary) -> bool:
	var v = c[k]
	var need := _need(c, k)
	match k:
		"any":
			for sub in v:
				if sub is Dictionary and exists(sub) and met(sub, st):
					return true
			return false
		"all":
			for sub in v:
				if not (sub is Dictionary and met(sub, st)):
					return false
			return true
		"var":
			var x = st.get("vars", {}).get(v, 0)
			if c.has("ge") and not (x is int and x >= int(c["ge"])):
				return false
			if c.has("le") and not (x is int and x <= int(c["le"])):
				return false
			if c.has("eq") and x != c["eq"]:
				return false
			return true
	return count(k, c, st) >= need

## How many of the thing a key asks for the player has now.
static func count(k: String, c: Dictionary, st: Dictionary) -> int:
	var v = c.get(k)
	match k:
		"at": return 1 if GameState.current_planet == v else 0
		"visited": return 1 if GameState.visited.has(v) else 0
		"visited_in":
			return GameState.visited.keys().filter(func(p): return planets().has(p) and planets()[p].get("sector", "") == v and not planets()[p].get("is_hub", false)).size()
		"region": return 1 if region_visited(String(v)) else 0
		"regions": return visited_regions().keys().filter(func(r): return not String(r).ends_with(":main")).size()
		"chapter":
			var ch := chapter_dict(String(v))
			return 1 if GameState.claimed.has(v) or (not ch.is_empty() and Progression.is_complete(ch)) else 0
		"core": return 1 if GameState.cores.has(v) else 0
		"cores": return GameState.core_count()
		"gate": return 1 if Progression.gate_cleared(String(v)) else 0
		"final_gate":
			var fs := final_sector()
			return 1 if fs != "" and Progression.gate_cleared(fs) else 0
		"scanned": return 1 if GameState.discovered.has(v) else 0
		"scanned_n": return species_matching(c).filter(func(sp): return GameState.discovered.has(sp["id"])).size()
		"captured": return 1 if _captured(st).has(v) else 0
		"captured_n": return _captured(st).size()
		"colossus": return 1 if GameState.discovered.has(v) and is_colossus(species_by_id(String(v))) else 0
		"colossi_n": return species().filter(func(sp): return is_colossus(sp) and GameState.discovered.has(sp["id"])).size()
		"hazard": return 1 if int(st.get("hazards", {}).get(v, 0)) >= (2 if c.get("survived", false) else 1) else 0
		"hazards_n", "disaster":
			var want := 2 if c.get("survived", false) else 1
			var ids := hazards_matching(c).map(func(h): return h["id"])
			var n := 0
			for id in st.get("hazards", {}):
				if ids.has(id) and int(st["hazards"][id]) >= want:
					n += 1
			return n
		"site": return sites_done(String(v), c)
		"item": return 1 if GameState.has_item(v) else 0
		"items_n": return GameState.items.size()
		"credits": return GameState.credits
		"analyzed": return GameState.analyzed_count
		"quiz": return GameState.quiz_done.size()
		"note": return 1 if GameState.seen_notes.has(v) else 0
	return 0

## The amount a key needs: its number for counting keys, "count" for keyed ones, else 1.
static func _need(c: Dictionary, k: String) -> int:
	match k:
		"regions", "cores", "scanned_n", "captured_n", "colossi_n", "hazards_n", "items_n", "credits", "analyzed", "quiz":
			return int(c[k])
	return int(c.get("count", 1))

static func _captured(st: Dictionary) -> Dictionary:
	var out: Dictionary = st.get("captured", {}).duplicate()
	for id in GameState.captured:
		out[id] = true
	return out

# ------------------------------------------------------------------ what a condition reads (v4.2 N4)
## The state keys a condition reads, added to `out` (StoryDirector re-checks a node only when one
## of its keys changed). Keys: planet, visited (planets and regions), cores, chapters, discovered,
## captured, hazards, notes (seen notes and sites), items, credits, analyzed, quiz, var:<name>;
## "*" for a key this table does not know (StoryDirector then watches the whole state for it).
## Keep in step with count(): each key here must cover everything its branch there reads.
static func state_keys(c: Dictionary, out: Dictionary = {}) -> Dictionary:
	for k in c:
		if MODIFIERS.has(k):
			continue
		match String(k):
			"any", "all":
				for sub in c[k]:
					if sub is Dictionary:
						state_keys(sub, out)
			"at":
				out["planet"] = true
			"visited", "visited_in", "region", "regions":
				out["visited"] = true
			"chapter":   # claimed, or complete (Progression.is_complete: items or cores)
				out["chapters"] = true
				out["items"] = true
				out["cores"] = true
			"core", "cores", "gate", "final_gate":
				out["cores"] = true
			"scanned", "scanned_n", "colossus", "colossi_n":
				out["discovered"] = true
			"captured", "captured_n":
				out["captured"] = true
			"hazard", "hazards_n", "disaster":
				out["hazards"] = true
			"site", "note":
				out["notes"] = true
			"item", "items_n":
				out["items"] = true
			"credits":
				out["credits"] = true
			"analyzed":
				out["analyzed"] = true
			"quiz":
				out["quiz"] = true
			"var":
				out["var:" + String(c[k])] = true
			_:
				out["*"] = true
	return out

## The value behind a state key now (st: the story state), for StoryDirector to fingerprint. Also
## the node keys done:<id> and state:<id> (a node finished, a mission's state).
static func state_value(key: String, st: Dictionary):
	match key:
		"planet": return GameState.current_planet
		"visited": return [GameState.visited, visited_regions()]
		"cores": return GameState.cores
		"chapters": return GameState.claimed
		"discovered": return GameState.discovered
		"captured": return [GameState.captured, st.get("captured", {})]
		"hazards": return st.get("hazards", {})
		"notes": return GameState.seen_notes
		"items": return GameState.items.keys()   # v4.6: owned gear (levels and wear are not story state)
		"credits": return GameState.credits
		"analyzed": return GameState.analyzed_count
		"quiz": return GameState.quiz_done
	if key.begins_with("var:"):
		return st.get("vars", {}).get(key.substr(4))
	if key.begins_with("done:"):
		return st.get("done", {}).has(key.substr(5))
	if key.begins_with("state:"):
		return st.get("state", {}).get(key.substr(6))
	return null

## (have, need) of the first counting key of a mission goal, for the mission list ("3/8").
static func progress(c: Dictionary, st: Dictionary = {}) -> Vector2i:
	for k in c:
		if MODIFIERS.has(k) or k in ["any", "all", "var", "at"]:
			continue
		var need := _need(c, k)
		if need > 1:
			return Vector2i(mini(count(k, c, st), need), need)
	return Vector2i(1 if met(c, st) else 0, 1)

# ------------------------------------------------------------------ content in the data
## True when everything the condition names exists in the data now (else the node is dormant).
static func exists(c: Dictionary) -> bool:
	for k in c:
		if MODIFIERS.has(k):
			continue
		var v = c[k]
		match k:
			"any":
				if not v.any(func(sub): return sub is Dictionary and exists(sub)):
					return false
			"all":
				if not v.all(func(sub): return sub is Dictionary and exists(sub)):
					return false
			_:
				if not _key_exists(String(k), c):
					return false
	return true

static func _key_exists(k: String, c: Dictionary) -> bool:
	var v = c[k]
	if c.has("on") and not planets().has(c["on"]):
		return false
	if c.has("sector") and not sector_open_in_data(String(c["sector"])):
		return false
	var need := _need(c, k)
	match k:
		"at", "visited", "core": return planets().has(v)
		"visited_in":
			return sector_open_in_data(String(v)) and Sectors.planets_in(String(v)).filter(func(p): return not planets()[p].get("is_hub", false)).size() >= need
		"region": return data_has("region", String(v))
		"regions": return region_keys().filter(func(r): return not String(r).ends_with(":main")).size() >= need
		"chapter": return Progression.chapter_ids().has(v)
		"cores": return planets().keys().filter(func(p): return not planets()[p].get("is_hub", false) and not Sectors.is_gate(p)).size() >= need
		"gate": return data_has("sector", String(v)) and Sectors.gate_of(String(v)) != ""
		"final_gate": return final_sector() != ""
		"scanned", "captured": return not species_by_id(String(v)).is_empty()
		"scanned_n": return species_matching(c).size() >= need
		"captured_n": return species().size() >= need
		"colossus": return data_has("colossus", String(v))
		"colossi_n": return species().filter(func(sp): return is_colossus(sp)).size() >= need
		"hazard": return not hazard_by_id(String(v)).is_empty()
		"hazards_n", "disaster": return hazards_matching(c).size() >= need
		"site": return SITE_KINDS.has(v) and sites(String(v), c).size() >= need
		"item": return not load("res://data/items.gd").by_id(String(v)).is_empty()
		"items_n": return load("res://data/items.gd").SHOP.size() >= need
		"note": return load("res://data/science_notes.gd").ALL.has(v)
		"credits", "analyzed", "quiz", "var": return true
	return false

## Whether the data has a piece of content of a kind (planet, sector, species, colossus,
## disaster, region, hazard, item, chapter, note).
static func data_has(kind: String, id: String) -> bool:
	match kind:
		"planet": return planets().has(id)
		"sector": return sector_open_in_data(id)
		"species": return not species_by_id(id).is_empty()
		"colossus": return is_colossus(species_by_id(id))
		"disaster": return hazards().any(func(h): return String(h.get("disaster", "")) == id)
		"region": return region_keys().has(id)
		"hazard": return not hazard_by_id(id).is_empty()
		"item": return not load("res://data/items.gd").by_id(id).is_empty()
		"chapter": return Progression.chapter_ids().has(id)
		"note": return load("res://data/science_notes.gd").ALL.has(id)
	return false

## Every piece of content a condition names, as [kind, id] (for the typo check).
static func refs(c: Dictionary) -> Array:
	var out := []
	for k in c:
		var v = c[k]
		match k:
			"any", "all":
				for sub in v:
					if sub is Dictionary:
						out.append_array(refs(sub))
			"at", "visited", "core", "on": out.append(["planet", String(v)])
			"visited_in", "gate", "sector": out.append(["sector", String(v)])
			"region": out.append(["region", String(v)])
			"chapter": out.append(["chapter", String(v)])
			"scanned", "captured": out.append(["species", String(v)])
			"colossus": out.append(["colossus", String(v)])
			"hazard": out.append(["hazard", String(v)])
			"disaster": out.append(["disaster", String(v)])
			"item": out.append(["item", String(v)])
			"note": out.append(["note", String(v)])
	return out
