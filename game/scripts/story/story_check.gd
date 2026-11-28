class_name StoryCheck
extends RefCounted
## Reachability check for the story graphs (spec v4 §9, §10.5, §11): for every node, the
## earliest point of the game at which it can happen, worked out from the data at run time
## (chapters from the sector data, planets, regions, species, hazards, layout sites).
##
## Game points ("stages") are counted on a doubled scale: 2·k = the moment the k-th chapter of
## Progression.chapters() completes; 2·k + 1 = after it (a sector opened by a gate is visited
## after the gate). A node can happen at max(its dependencies, its conditions). Errors:
## unknown dependency, cycle, never possible, needs something that only happens after its act
## (act 1 ends with the Boreas gate, act 2 with the Corvus gate, act 3 with the final gate),
## and an ending that waits on a choice variable. Nodes whose content is not in the data yet
## are dormant: they pass their dependencies through and are checked once the content exists.

const INF := 1 << 30

## Completed-chapter order (signals never complete).
static func chapters() -> Array:
	return Progression.chapters().filter(func(c): return c["kind"] != "signal")

static func chapter_stage(id: String) -> int:
	var chs := chapters()
	for i in chs.size():
		if chs[i]["id"] == id:
			return 2 * (i + 1)
	return INF

static func gate_stage(sector: String) -> int:
	return chapter_stage("%s_gate" % sector)

static func last_stage() -> int:
	return 2 * chapters().size() + 1

## When a planet can first be stood on.
static func planet_stage(p: String) -> int:
	var ps := StoryCond.planets()
	if not ps.has(p):
		return INF
	var sec: String = ps[p].get("sector", "")
	if not StoryCond.sector_open_in_data(sec):
		return INF
	var opened := 0
	var i := Sectors.ORDER.find(sec)
	for j in range(i - 1, -1, -1):
		var prev: Dictionary = Sectors.ALL[Sectors.ORDER[j]]
		if prev["status"] == "open" and prev["gate"] != "":
			opened = gate_stage(Sectors.ORDER[j]) + 1
			break
	if Sectors.gate_of(sec) == p:
		var total := Sectors.core_total(sec)
		return maxi(opened, chapter_stage("%s_core_%d" % [sec, total]) + 1) if total > 0 else opened
	return opened

## The last open act's end is the final gate; act k (1..3) ends with its sector's gate.
static func act_end(act: int) -> int:
	if act <= 0:
		return chapter_stage("ch1_ready")
	var final_s := StoryCond.final_sector()
	var final_stage := gate_stage(final_s) if final_s != "" else last_stage()
	if act >= 4 or act - 1 >= Sectors.ORDER.size():
		return final_stage
	var sec: String = Sectors.ORDER[act - 1]
	if StoryCond.sector_open_in_data(sec) and Sectors.gate_of(sec) != "":
		return mini(gate_stage(sec), final_stage)
	return final_stage

static func _nth(stages: Array, n: int) -> int:
	stages.sort()
	return stages[n - 1] if n >= 1 and stages.size() >= n else INF

## The earliest stage at which a condition can be true.
static func cond_stage(c: Dictionary, var_ok: Callable = Callable()) -> int:
	var s := 0
	for k in c:
		if StoryCond.MODIFIERS.has(k):
			continue
		s = maxi(s, _key_stage(String(k), c, var_ok))
	return s

static func _key_stage(k: String, c: Dictionary, var_ok: Callable) -> int:
	var v = c[k]
	var need := StoryCond._need(c, k)
	match k:
		"any":
			var best := INF
			for sub in v:
				if sub is Dictionary and StoryCond.exists(sub):
					best = mini(best, cond_stage(sub, var_ok))
			return best
		"all":
			var worst := 0
			for sub in v:
				worst = maxi(worst, cond_stage(sub, var_ok) if sub is Dictionary else INF)
			return worst
		"var":
			return 0 if var_ok.is_valid() and var_ok.call(c) else INF
		"at", "visited":
			return planet_stage(String(v))
		"visited_in":
			return _nth(Sectors.planets_in(String(v)).filter(func(p): return not StoryCond.planets()[p].get("is_hub", false)).map(func(p): return planet_stage(p)), need)
		"region":
			return planet_stage(String(v).get_slice(":", 0)) if StoryCond.data_has("region", String(v)) else INF
		"regions":
			return _nth(StoryCond.region_keys().filter(func(r): return not String(r).ends_with(":main")).map(func(r): return planet_stage(String(r).get_slice(":", 0))), need)
		"chapter":
			return chapter_stage(String(v))
		"core":
			return planet_stage(String(v))
		"cores":
			var core_chs := []
			var chs := chapters()
			for i in chs.size():
				if chs[i]["kind"] == "core":
					core_chs.append(2 * (i + 1))
			return _nth(core_chs, need)
		"gate":
			return gate_stage(String(v))
		"final_gate":
			var fs := StoryCond.final_sector()
			return gate_stage(fs) if fs != "" else INF
		"scanned", "captured", "colossus":
			var sp := StoryCond.species_by_id(String(v))
			if sp.is_empty() or (k == "colossus" and not StoryCond.is_colossus(sp)):
				return INF
			return _species_stage(sp)
		"scanned_n":
			return _nth(StoryCond.species_matching(c).map(func(sp): return _species_stage(sp)), need)
		"captured_n":
			return _nth(StoryCond.species().filter(func(sp): return not StoryCond.is_colossus(sp)).map(func(sp): return _species_stage(sp)), need)
		"colossi_n":
			return _nth(StoryCond.species().filter(func(sp): return StoryCond.is_colossus(sp)).map(func(sp): return _species_stage(sp)), need)
		"hazard":
			var h := StoryCond.hazard_by_id(String(v))
			return _hazard_stage(h) if not h.is_empty() and h.get("kind", "") == "event" else INF
		"hazards_n", "disaster":
			return _nth(StoryCond.hazards_matching(c).map(func(h): return _hazard_stage(h)), need)
		"site":
			return _nth(StoryCond.sites(String(v), c).map(func(p): return planet_stage(p)), need)
		"item", "items_n", "credits", "analyzed", "quiz":
			return 0 if StoryCond._key_exists(k, c) else INF   # the Nova Terra hub is always reachable
		"note":
			return _note_stage(String(v))
	return INF

static func _species_stage(sp: Dictionary) -> int:
	var best := INF
	for p in StoryCond.planets_of_species(sp):
		best = mini(best, planet_stage(p))
	return best

static func _hazard_stage(h: Dictionary) -> int:
	var best := INF
	for p in StoryCond.hazard_planets(h):
		best = mini(best, planet_stage(p))
	return best

## Science notes open where their hazard, species or landing is.
static func _note_stage(id: String) -> int:
	var best := INF
	for h in StoryCond.hazards():
		if h.get("note_id", "") == id:
			best = mini(best, _hazard_stage(h))
	for sp in StoryCond.species():
		if sp.get("note", "") == id:
			best = mini(best, _species_stage(sp))
	var ps := StoryCond.planets()
	for p in ps:
		if ps[p].get("landing_note", "") == id:
			best = mini(best, planet_stage(p))
	return best

# ------------------------------------------------------------------ node graphs
static func node_conds(n: Dictionary) -> Array:
	var out := []
	for k in ["when", "goal"]:
		if n.get(k) is Dictionary:
			out.append(n[k])
	return out

static func node_refs(n: Dictionary) -> Array:
	var out := []
	for c in node_conds(n):
		out.append_array(StoryCond.refs(c))
	return out

static func is_live(n: Dictionary) -> bool:
	return node_conds(n).all(func(c): return StoryCond.exists(c))

## What a node names that the data does not have yet: [kind, id] refs, plus ["count", key] for
## a counting key the data cannot reach yet (e.g. "regions": 2 before regions.gd exists).
static func missing_refs(n: Dictionary) -> Array:
	var out := node_refs(n).filter(func(r): return not StoryCond.data_has(r[0], r[1]))
	for c in node_conds(n):
		_count_shortfall(c, out)
	return out

static func _count_shortfall(c: Dictionary, out: Array) -> void:
	for k in c:
		if k in ["any", "all"]:
			for sub in c[k]:
				if sub is Dictionary:
					_count_shortfall(sub, out)
		elif not StoryCond.MODIFIERS.has(k) and StoryCond.refs({k: c[k]}).is_empty() and not StoryCond._key_exists(String(k), c):
			out.append(["count", String(k)])

static func _uses_var(c) -> bool:
	if c is Dictionary:
		if c.has("var"):
			return true
		for k in ["any", "all"]:
			if c.get(k) is Array and c[k].any(func(s): return _uses_var(s)):
				return true
	return false

## "@act<N>" stands for every non-optional role scene of act N.
static func expand_deps(n: Dictionary, nodes: Array) -> Array:
	var out := []
	for d in n.get("after", []):
		if String(d).begins_with("@act"):
			var act := int(String(d).substr(4))
			for m in nodes:
				if not m.get("main", false) and m["kind"] == "scene" and int(m["act"]) == act and not m.get("optional", false) and m["id"] != n["id"]:
					out.append(m["id"])
		else:
			out.append(d)
	return out

static func run(role: String) -> Dictionary:
	var r := run_nodes(StoryBook.graph(role), StoryBook.vars(role), StoryBook.ending(role).get("id", ""))
	r["errors"].append_array(lint(role))
	return r

## Walks a graph. vars: declared story variables (var conditions are checked against what the
## choices can set). Returns {errors, stage: {id: stage}, ending: stage, dormant: [ids]}.
static func run_nodes(nodes: Array, vars: Dictionary, ending_id: String) -> Dictionary:
	var by_id := {}
	for n in nodes:
		by_id[n["id"]] = n
	var reach := {}   # var -> [max up, max down] over every choice in the graph
	for n in nodes:
		for ch in n.get("choices", []):
			for v in ch.get("set", {}):
				var d = ch["set"][v]
				if d is int:
					if not reach.has(v):
						reach[v] = [0, 0]
					reach[v][0] += maxi(d, 0)
					reach[v][1] += mini(d, 0)
	var var_ok := func(c: Dictionary) -> bool:
		var name: String = c["var"]
		if not vars.has(name):
			return false
		var lo: int = int(vars[name]) + int(reach.get(name, [0, 0])[1])
		var hi: int = int(vars[name]) + int(reach.get(name, [0, 0])[0])
		if c.has("ge") and hi < int(c["ge"]):
			return false
		if c.has("le") and lo > int(c["le"]):
			return false
		return true
	var errors := []
	var stage := {}
	var dormant := []
	var visiting := {}
	var order := nodes.map(func(n): return n["id"])
	for id in order:
		_stage_of(id, by_id, nodes, stage, visiting, errors, dormant, var_ok)
	for id in order:
		var n: Dictionary = by_id[id]
		var s: int = stage.get(id, INF)
		if s >= INF:
			continue
		var act := int(n.get("act", 0))
		if s > act_end(act):
			errors.append("%s: act %d node needs something that only happens later (stage %d > act end %d)" % [id, act, s, act_end(act)])
	var end_stage: int = stage.get(ending_id, INF) if ending_id != "" else INF
	if ending_id != "" and end_stage >= INF:
		errors.append("%s: ending unreachable" % ending_id)
	if ending_id != "":   # the ending must not wait on a choice
		var seen := {}
		var todo := [ending_id]
		while not todo.is_empty():
			var id: String = todo.pop_back()
			if seen.has(id) or not by_id.has(id):
				continue
			seen[id] = true
			if node_conds(by_id[id]).any(func(c): return _uses_var(c)):
				errors.append("%s: the ending depends on it, but it waits on a choice variable" % id)
			todo.append_array(expand_deps(by_id[id], nodes))
	return {"errors": errors, "stage": stage, "ending": end_stage, "dormant": dormant}

static func _stage_of(id: String, by_id: Dictionary, nodes: Array, stage: Dictionary, visiting: Dictionary, errors: Array, dormant: Array, var_ok: Callable) -> int:
	if stage.has(id):
		return stage[id]
	if not by_id.has(id):
		return INF
	if visiting.has(id):
		errors.append("%s: dependency cycle" % id)
		stage[id] = INF
		return INF
	visiting[id] = true
	var n: Dictionary = by_id[id]
	var s := 0
	for d in expand_deps(n, nodes):
		if not by_id.has(d):
			errors.append("%s: unknown dependency %s" % [id, d])
			s = INF
			continue
		s = maxi(s, _stage_of(d, by_id, nodes, stage, visiting, errors, dormant, var_ok))
	visiting.erase(id)
	if stage.has(id):   # set while resolving a cycle
		return stage[id]
	var dep_inf := s >= INF
	if dep_inf:
		errors.append("%s: never reached (it waits on a node that can never happen)" % id)
	if is_live(n):
		for c in node_conds(n):
			var cs := cond_stage(c, var_ok)
			if cs >= INF and not dep_inf:
				errors.append("%s: can never happen (%s)" % [id, JSON.stringify(c)])
			s = maxi(s, cs)
	else:
		dormant.append(id)
	stage[id] = mini(s, INF)
	return stage[id]

## Shape checks of a role's data: kinds, acts, missions with goals, declared variables,
## speakers, reward items.
static func lint(role: String) -> Array:
	var errors := []
	var declared := StoryBook.vars(role)
	var ids := {}
	for n in StoryBook.graph(role):
		var id: String = n.get("id", "")
		if ids.has(id):
			errors.append("%s: duplicate id" % id)
		ids[id] = true
		if not n.get("kind", "") in ["scene", "mission", "ending"]:
			errors.append("%s: unknown kind" % id)
		if n.get("kind", "") == "mission" and (not n.get("goal") is Dictionary or n.get("goal_text", "") == ""):
			errors.append("%s: a mission needs goal and goal_text" % id)
		if n.get("kind", "") != "mission" and n.get("lines", []).is_empty():
			errors.append("%s: a scene needs lines" % id)
		for key in ["lines", "done_lines"]:
			for l in n.get(key, []):
				if StoryBook.speaker(role, l[0]).is_empty():
					errors.append("%s: unknown speaker %s" % [id, l[0]])
		for ch in n.get("choices", []):
			for v in ch.get("set", {}):
				if not declared.has(v):
					errors.append("%s: choice sets undeclared variable %s" % [id, v])
			for l in ch.get("reply", []):
				if StoryBook.speaker(role, l[0]).is_empty():
					errors.append("%s: unknown speaker %s" % [id, l[0]])
		var rw: Dictionary = n.get("reward", {})
		if rw.has("item") and load("res://data/items.gd").by_id(rw["item"]).is_empty():
			errors.append("%s: unknown reward item" % id)
	var e := StoryBook.ending(role)
	if e.is_empty() or e.get("branches", []).size() < 2 or not declared.has(e.get("var", "")):
		errors.append("%s: ending needs two branches and a declared variable" % role)
	return errors
