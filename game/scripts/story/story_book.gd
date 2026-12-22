class_name StoryBook
extends RefCounted
## Story data access (spec v4 §9): the shared main thread (data/story/common.gd) merged with a
## role's scenes (data/story/<role>.gd), speakers with portrait paths, text placeholders, the
## ending branch, and the saved story state (fresh / parse).

const Common = preload("res://data/story/common.gd")
const PORTRAITS := "res://assets/portraits/"

static var _cache := {}

static func role_script(role: String) -> GDScript:
	var path := "res://data/story/%s.gd" % role
	return load(path) if ResourceLoader.exists(path) else null

static func _consts(role: String) -> Dictionary:
	var s := role_script(role)
	return s.get_script_constant_map() if s else {}

## Every node of a role's story graph except the ending: main scenes (with the role's
## reactions spliced in at "*", "main": true) first, then the role's own scenes and missions.
static func nodes(role: String) -> Array:
	if _cache.has(role):
		return _cache[role]
	var cm := _consts(role)
	var react: Dictionary = cm.get("REACT", {})
	var out := []
	for m in Common.MAIN:
		var n: Dictionary = m.duplicate(true)
		n["main"] = true
		var lines := []
		var spliced := false
		for l in n["lines"]:
			if l[0] == "*":
				lines.append_array(react.get(n["id"], []))
				spliced = true
			else:
				lines.append(l)
		if not spliced:
			lines.append_array(react.get(n["id"], []))
		n["lines"] = lines
		out.append(n)
	for s in cm.get("SCENES", []):
		out.append(s.duplicate(true))
	_cache[role] = out
	return out

static func node(role: String, id: String) -> Dictionary:
	for n in nodes(role):
		if n["id"] == id:
			return n
	var e := ending(role)
	if e.get("id", "") == id:
		return e
	return {}

## nodes() plus the ending: the whole graph the reachability check walks.
static func graph(role: String) -> Array:
	var out := nodes(role).duplicate()
	if not ending(role).is_empty():
		out.append(ending(role))
	return out

static func ending(role: String) -> Dictionary:
	return _consts(role).get("ENDING", {})

static func vars(role: String) -> Dictionary:
	return _consts(role).get("VARS", {}).duplicate()

static func hero(role: String) -> Dictionary:
	return Common.HEROES.get(role, {})

## Display info for a speaker: {name, title, portrait (res path or ""), mono, color}.
static func speaker(role: String, who: String) -> Dictionary:
	if who == "me":
		var h := hero(role)
		return {"name": h.get("name", ""), "title": h.get("title", ""), "mono": h.get("mono", ""), "color": h.get("color", "#38e0f8"),
			"portrait": PORTRAITS + role + ".png"}
	var d: Dictionary = Common.NPCS.get(who, _consts(role).get("SPEAKERS", {}).get(who, {}))
	if d.is_empty():
		return {}
	var out := d.duplicate()
	out["portrait"] = "" if d.get("portrait", true) == false else PORTRAITS + "npc_" + who + ".png"
	return out

static func final_sector() -> String:
	return StoryCond.final_sector()

## {me}, {final_planet}, {final_sanctum} -> names from the data (the last gate of the Starway).
static func fill(text: String, role: String) -> String:
	if not text.contains("{"):
		return text
	var fs := final_sector()
	var gate := Sectors.gate_of(fs) if fs != "" else ""
	var p: Dictionary = StoryCond.planets().get(gate, {})
	return text.replace("{me}", hero(role).get("name", "")).replace("{final_planet}", p.get("name", "")) \
		.replace("{final_sanctum}", p.get("cave_name", "성소"))

## Lines of a node (or of a choice reply) whose variable condition holds, as dialogue pages.
static func pages(role: String, n: Dictionary, vs: Dictionary, key: String = "lines") -> Array:
	return lines_to_pages(role, n.get(key, []), vs)

static func lines_to_pages(role: String, lines: Array, vs: Dictionary) -> Array:
	var out := []
	for l in lines:
		if l.size() > 2 and l[2] is Dictionary and not gate_ok(l[2], vs):
			continue
		var sp := speaker(role, l[0])
		var pg := sp.duplicate()
		pg["who"] = l[0]
		pg["text"] = fill(String(l[1]), role)
		out.append(pg)
	return out

## A line's condition: "done"/"not_done" name a role scene or mission of this story (so an ending
## only claims what the player did); other keys are StoryCond conditions on the story variables.
static func gate_ok(c: Dictionary, vs: Dictionary, done: Variant = null) -> bool:
	var d: Dictionary = done if done is Dictionary else (GameState.story.get("done", {}) if GameState.story is Dictionary else {})
	if c.has("done") and not d.has(c["done"]):
		return false
	if c.has("not_done") and d.has(c["not_done"]):
		return false
	var rest := c.duplicate()
	rest.erase("done")
	rest.erase("not_done")
	return rest.is_empty() or StoryCond.met(rest, {"vars": vs})

## The paragraphs of an ending branch for this story: a paragraph may be a String or
## {"done": node_id, "text": …, "else": …} (the "else" text, if any, when the node is not done).
static func branch_text(b: Dictionary, done: Variant = null) -> Array:
	var out := []
	for t in b.get("text", []):
		if t is String:
			out.append(t)
		elif t is Dictionary:
			var cond := {}
			for k in ["done", "not_done"]:
				if t.has(k):
					cond[k] = t[k]
			var s := String(t.get("text", "")) if gate_ok(cond, {}, done) else String(t.get("else", ""))
			if s != "":
				out.append(s)
	return out

## The ending branch the story variables pick: the first whose "min" the variable reaches,
## else the last.
static func branch(role: String, vs: Dictionary) -> Dictionary:
	var e := ending(role)
	var bs: Array = e.get("branches", [])
	if bs.is_empty():
		return {}
	var x = vs.get(e.get("var", ""), 0)
	for b in bs:
		if b.has("min") and (x is int or x is float) and x >= int(b["min"]):
			return b
	return bs[-1]

# ------------------------------------------------------------------ saved state
## A new story for a role.
static func fresh(role: String) -> Dictionary:
	return {"role": role, "done": {}, "state": {}, "choices": {}, "vars": vars(role), "captured": {}, "hazards": {}, "ending": ""}

## Safe parsing of a saved story (spec v4 §10.3): unknown scenes, undeclared variables, bad
## types and a story of another role are dropped.
static func parse(v, role: String) -> Dictionary:
	var out := fresh(role)
	if not (v is Dictionary) or str(v.get("role")) != role:
		return out
	var known := {}
	for n in graph(role):
		known[n["id"]] = n
	var done = v.get("done")
	if done is Array or done is Dictionary:
		for id in done:
			if id is String and known.has(id):
				out["done"][id] = true
	var state = v.get("state")
	if state is Dictionary:
		for id in state:
			if id is String and known.has(id) and known[id]["kind"] == "mission" and state[id] in ["active", "done"]:
				out["state"][id] = state[id]
	var ch = v.get("choices")
	if ch is Dictionary:
		for id in ch:
			var i = ch[id]
			if id is String and known.has(id) and (i is int or i is float) and int(i) >= 0 and int(i) < known[id].get("choices", []).size():
				out["choices"][id] = int(i)
	var vs = v.get("vars")
	if vs is Dictionary:
		for k in vs:
			if out["vars"].has(k) and (vs[k] is int or vs[k] is float) and not is_nan(float(vs[k])):
				out["vars"][k] = clampi(int(vs[k]), -99, 99)
	var cap = v.get("captured")
	if cap is Array or cap is Dictionary:
		for id in cap:
			if id is String and not StoryCond.species_by_id(id).is_empty():
				out["captured"][id] = true
	var hz = v.get("hazards")
	if hz is Dictionary:
		for id in hz:
			if id is String and not StoryCond.hazard_by_id(id).is_empty() and (hz[id] is int or hz[id] is float) and int(hz[id]) in [1, 2]:
				out["hazards"][id] = int(hz[id])
	var e = v.get("ending")
	if e is String and ending(role).get("branches", []).any(func(b): return b["id"] == e):
		out["ending"] = e
	return out
