extends Node

const Education = preload("res://data/education.gd")
## Global game state (autoload "GameState"). Pure data + rules; no scene access.

signal changed
signal died(cause: String)
signal audio_changed      # sound settings changed (Audio applies them to its buses)

const Species = preload("res://data/species.gd")
const Planets = preload("res://data/planets.gd")
const Roles = preload("res://data/roles.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const Regions = preload("res://data/regions.gd")

const SAVE_VERSION := 3
const SAVE_PATH := "user://save.json"
const JOURNAL_MAX := 40

## Spec v3.1 §2: one random seed per run (not saved) — props, creatures, ruins and the time of
## day differ every time the game starts, but stay the same within a run (caves and back).
var run_seed := 0
var run_times := {}      # planet id -> TimeOfDay slot picked this run (not saved)
var forced_time := ""    # debug ?time=<slot>
var puzzle_tries := {}   # obelisk key -> times opened this run (new numerals each retry)
var facts := {}          # fact cards collected from market vendors ("vendor:<i>:<line>")
var role_id := "researcher"
var credits := 350
var science := 100
var oxygen := 100.0
var suit := 100.0
var discovered := {}      # species_id -> true
var captured: Array = []  # species ids waiting for analysis
var analyzed_count := 0
var cores := {}           # planet_id -> true
var visited := {}         # planet_id -> true
var owned := {}           # item_id -> true
var claimed := {}         # chapter_id -> true (reward paid)
var journal: Array = []   # [{title, body, planet}]
var seen_notes := {}      # science note id -> true
var experiments := {}     # planet_id -> {"t": fall time s, "g": measured m/s²} (gravity lab)
var edu_level := "middle" # elementary | middle | high (spec v3 §10)
var quiz_done := {}       # quiz id -> true (answered correctly)
var quiz_tried := {}      # quiz id -> true (answered wrong once: the solution was shown, no reward later)
var quiz_correct := {}    # concept id -> correct answers (badges)
var pending_quiz: Array = []   # lens quizzes waiting in the academy
const QUIZ_SP := 15
const PENDING_MAX := 5
var current_planet := "novaterra"
## v4 §7: which map of the planet ("main" = the planet's first map) and every region landed in
## ("<planet>:<region>" -> true). Saves from before v4 land in "main" (from_dict).
var current_region := "main"
var visited_regions := {}
var quality := "high"
## Sound settings (spec v3.2 §3.3): slider values 0..1 and mute. A setting like quality: kept
## by reset(), saved with the game, and an old save without it leaves the current values.
const AUDIO_DEFAULTS := {"master": 0.9, "sfx": 1.0, "ambience": 0.8, "music": 0.7, "muted": false}
var audio := AUDIO_DEFAULTS.duplicate()
var intro_seen := false
var dead := false
var save_path := SAVE_PATH   # tests redirect this

func _ready() -> void:
	if run_seed == 0:
		run_seed = (randi() & 0x7fffffff) | 1

## Seed for one purpose of one planet in this run, e.g. seed_for("aether:props").
func seed_for(key: String) -> int:
	return hash([run_seed, key]) & 0x7fffffff

func reset() -> void:
	role_id = "researcher"; credits = 350; science = 100; oxygen = 100.0; suit = 100.0
	discovered = {}; captured = []; analyzed_count = 0; cores = {}; visited = {}
	owned = {}; claimed = {}; journal = []; seen_notes = {}; current_planet = "novaterra"
	current_region = "main"; visited_regions = {}
	experiments = {}
	edu_level = "middle"; quiz_done = {}; quiz_tried = {}; quiz_correct = {}; pending_quiz = []; facts = {}
	intro_seen = false; dead = false

## Records an answer; returns the SP paid (only the first correct answer to a question pays).
## Pays only for a first-try correct answer: after a wrong one the solution is shown, so a
## retry counts as solved but pays nothing and does not count toward the badge.
func answer_quiz(qid: String, correct: bool) -> int:
	pending_quiz.erase(qid)
	if quiz_done.has(qid):
		return 0
	if not correct:
		quiz_tried[qid] = true
		return 0
	quiz_done[qid] = true
	if quiz_tried.has(qid):
		return 0
	var c: String = Education.question(qid).get("concept", "")
	if c != "":
		quiz_correct[c] = int(quiz_correct.get(c, 0)) + 1
	return add_rewards(0, QUIZ_SP).y

## Changes the learning level; waiting lens quizzes of other levels are dropped.
func set_edu_level(lv: String) -> void:
	edu_level = lv
	pending_quiz = pending_quiz.filter(func(q): return Education.question(q).get("level", "") == lv)

## Queues an optional lens quiz for an event ("hazard:<id>", "planet:<id>", "species_first").
func queue_quiz(key: String) -> void:
	for qid in Education.hooked(key, edu_level):
		if not quiz_done.has(qid) and not quiz_tried.has(qid) and not pending_quiz.has(qid) and pending_quiz.size() < PENDING_MAX:
			pending_quiz.append(qid)
			Events.quiz_ready.emit()   # the HUD shows a notice with a "지금 풀기 (Y)" button
			return

func role() -> Dictionary:
	return Roles.get_role(role_id)

func has_item(id: String) -> bool:
	return owned.has(id)

## Cores from core worlds (gates not counted), all sectors.
func core_count() -> int:
	var n := 0
	for k in cores.keys():
		if not Sectors.is_gate(k):
			n += 1
	return n

func o2_factor() -> float:
	return float(role()["o2_mult"]) * (0.6 if has_item("o2_tank_2") else 1.0)

## Applies per-call damage. suit_dmg and o2_drain are raw amounts (already * dt).
func apply_damage(suit_dmg: float, o2_drain: float, cause: String = "") -> void:
	if dead:
		return
	suit = clampf(suit - suit_dmg * float(role()["suit_mult"]), 0.0, 100.0)
	oxygen = clampf(oxygen - o2_drain * o2_factor(), 0.0, 100.0)
	if suit <= 0.0 or oxygen <= 0.0:
		dead = true
		died.emit(cause)

func refill(o2: float, suit_amt: float) -> void:
	oxygen = clampf(oxygen + o2, 0.0, 100.0)
	suit = clampf(suit + suit_amt, 0.0, 100.0)

func respawn() -> void:
	dead = false
	oxygen = 100.0
	suit = 100.0
	var keep := captured.size() / 2
	captured = captured.slice(0, keep)
	changed.emit()

func add_journal(title: String, body: String) -> void:
	journal.push_front({"title": title, "body": body, "planet": Planets.get_planet(current_planet)["name"]})
	if journal.size() > JOURNAL_MAX:
		journal.resize(JOURNAL_MAX)

## Changes one sound setting (cleaned by parse_audio) and tells Audio.
func set_audio(key: String, value) -> void:
	var d := audio.duplicate()
	d[key] = value
	audio = parse_audio(d)
	audio_changed.emit()

## Safe parsing of saved sound settings: numbers clamped to 0..1, anything else falls back to
## the default; only a real bool mutes.
static func parse_audio(v) -> Dictionary:
	var out := AUDIO_DEFAULTS.duplicate()
	if not v is Dictionary:
		return out
	for k in ["master", "sfx", "ambience", "music"]:
		var x = v.get(k)
		if (x is float or x is int) and not is_nan(float(x)):
			out[k] = clampf(float(x), 0.0, 1.0)
	if v.get("muted") is bool:
		out["muted"] = v["muted"]
	return out

func add_rewards(cr: int, sp: int) -> Vector2i:
	var r := role()
	var c := int(round(cr * float(r["credit_mult"])))
	var s := int(round(sp * float(r["sp_mult"])))
	credits += c
	science += s
	changed.emit()
	return Vector2i(c, s)

# ------------------------------------------------------------------ save / load
func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION, "role_id": role_id, "credits": credits, "science": science,
		"discovered": discovered.keys(), "captured": captured, "analyzed_count": analyzed_count,
		"cores": cores.keys(), "visited": visited.keys(), "owned": owned.keys(), "claimed": claimed.keys(),
		"journal": journal, "seen_notes": seen_notes.keys(), "current_planet": current_planet,
		"current_region": current_region, "visited_regions": visited_regions.keys(),
		"quality": quality, "audio": audio.duplicate(), "intro_seen": intro_seen, "experiments": experiments,
		"edu_level": edu_level, "quiz_done": quiz_done.keys(), "quiz_tried": quiz_tried.keys(), "facts": facts.keys(), "quiz_correct": quiz_correct, "pending_quiz": pending_quiz,
	}

func from_dict(d: Dictionary) -> void:
	reset()
	if d.is_empty():
		return
	var r = d.get("role_id")
	if r is String and Roles.ALL.has(r):
		role_id = r
	credits = _int_or(d.get("credits"), credits, 0)
	science = _int_or(d.get("science"), science, 0)
	analyzed_count = _int_or(d.get("analyzed_count"), 0, 0)
	discovered = _id_set(d.get("discovered"), func(id): return not Species.by_id(id).is_empty())
	owned = _id_set(d.get("owned"), func(id): return not Items.by_id(id).is_empty())
	cores = _id_set(d.get("cores"), func(id): return Planets.ALL.has(id) and not Planets.ALL[id].get("is_hub", false))
	visited = _id_set(d.get("visited"), func(id): return Planets.ALL.has(id))
	var claimed_raw = d.get("claimed")
	if claimed_raw is Array and _int_or(d.get("version"), 1, 1) < 3:
		claimed_raw = claimed_raw.map(func(id): return Quests.LEGACY_IDS.get(id, id))
	var valid_ids := Progression.chapter_ids()
	claimed = _id_set(claimed_raw, func(id): return valid_ids.has(id))
	seen_notes = _id_set(d.get("seen_notes"), func(id): return id is String)
	var old_fossils := seen_notes.keys().filter(func(k): return RegEx.create_from_string("^poi:fossil_-?\\d+_-?\\d+$").search(String(k)) != null)
	for i in old_fossils.size():   # v3 keyed fossils by position (they move every run since v3.1): keep the count, Abyssia only
		seen_notes.erase(old_fossils[i])
		seen_notes["poi:fossil_abyssia_%d" % i] = true
	for k in seen_notes.keys():   # v3 saves: an obelisk solved before v3.1 keeps the temple on the map
		if String(k).begins_with("poi:obelisk_"):
			var pid := String(k).trim_prefix("poi:obelisk_").rsplit("_", true, 1)[0]
			seen_notes["temple_map:" + pid] = true
	var cap = d.get("captured")
	if cap is Array:
		for c in cap:
			if c is String and not Species.by_id(c).is_empty():
				captured.append(c)
	var j = d.get("journal")
	if j is Array:
		for e in j:
			if e is Dictionary and e.get("title") is String and journal.size() < JOURNAL_MAX:
				journal.append(e)
	var cp = d.get("current_planet")
	if cp is String and Planets.ALL.has(cp):
		current_planet = cp
	# v4 regions: an unknown region (or a save from before regions) lands in "main"; every
	# planet visited before regions counts its main region as visited
	var cr = d.get("current_region")
	current_region = cr if cr is String and Regions.has_region(current_planet, cr) else "main"
	visited_regions = _id_set(d.get("visited_regions"), func(k): return k is String and k.count(":") == 1 \
			and Regions.has_region(k.get_slice(":", 0), k.get_slice(":", 1)))
	if not d.has("visited_regions"):
		for pid in visited:
			visited_regions[Regions.key(pid, "main")] = true
	var q = d.get("quality")
	if q is String and q in ["high", "low"]:
		quality = q
	intro_seen = d.get("intro_seen") == true
	if d.has("audio"):
		audio = parse_audio(d["audio"])
		audio_changed.emit()
	var lv = d.get("edu_level")
	if lv is String and lv in ["elementary", "middle", "high"]:
		edu_level = lv
	quiz_done = _id_set(d.get("quiz_done"), func(id): return not Education.question(id).is_empty())
	quiz_tried = _id_set(d.get("quiz_tried"), func(id): return not Education.question(id).is_empty())
	facts = _id_set(d.get("facts"), func(id): return id is String and id.begins_with("vendor:"))
	var qc = d.get("quiz_correct")
	if qc is Dictionary:
		for k in qc:
			if k is String and not Education.concept(k).is_empty():
				quiz_correct[k] = _int_or(qc[k], 0, 0)
	var pq = d.get("pending_quiz")
	if pq is Array:
		for id in pq:
			if id is String and not Education.question(id).is_empty() and pending_quiz.size() < PENDING_MAX \
					and not quiz_done.has(id) and not quiz_tried.has(id) and Education.question(id)["level"] == edu_level:
				pending_quiz.append(id)
	var ex = d.get("experiments")
	if ex is Dictionary:
		for k in ex:
			var e = ex[k]
			if k is String and Planets.ALL.has(k) and e is Dictionary and (e.get("g") is float or e.get("g") is int):
				experiments[k] = {"t": _float_or(e.get("t"), 0.0), "g": float(e["g"])}

func save_to(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict()))
	f.close()
	return true

func load_from(path: String) -> bool:
	if not FileAccess.file_exists(path):
		reset()
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		reset()
		return false
	from_dict(parsed)
	return true

func save_game() -> bool:
	return save_to(save_path)

func load_game() -> bool:
	return load_from(save_path)

func has_save() -> bool:
	return FileAccess.file_exists(save_path)

static func _float_or(v, fallback: float) -> float:
	return float(v) if v is int or v is float else fallback

static func _int_or(v, fallback: int, minimum: int) -> int:
	if v is int or v is float:
		return maxi(int(v), minimum)
	return fallback

static func _id_set(v, valid: Callable) -> Dictionary:
	var out := {}
	if v is Array:
		for id in v:
			if id is String and valid.call(id):
				out[id] = true
	return out
