class_name StoryDirector
extends Node
## Story mode director (spec v4 §9), owned by the Story autoload. Every half second it checks
## the role's story graph against the game (StoryCond): scenes whose turn has come are queued,
## missions are offered and completed. A queued scene opens only at a calm moment — never while
## a hazard warns or rages, a menu is open, the player is low on air or suit, falling, in deep
## water, warned or chased by an animal (danger()) — and pauses the world (the world node is disabled) while the
## dialogue is open. Also records what the game itself does not keep: hazards met and survived,
## and every capture. Free exploration: does nothing.

const Common = preload("res://data/story/common.gd")

const POLL := 0.5
const CALM_SEC := 1.5        # quiet time before a dialogue opens
const LOW_VITALS := 30.0
const CHASE_R := 40.0

signal scene_started(id: String)
signal scene_finished(id: String)

var world_override: Node = null   # tests: a stand-in world
var queue: Array = []             # node ids waiting for a calm moment
var panel: DialoguePanel = null
var ending_screen: StoryEnding = null
var _poll := 0.0
var _calm := 0.0
var _episode := {}                # hazards met since the last calm moment
var _current := {}
var _phase := ""                  # "lines" | "reply"
var _world: Node = null           # the world paused by an open dialogue
var _toasts: Array = []           # rewards shown once the dialogue closes
## v4.2 N4: evaluate() checks again only the nodes whose state keys changed since their last check
## — what their conditions read (StoryCond.state_keys), whether they and the nodes they follow are
## done, a mission's own state. A new role, mode or story checks every node. These count its work
## for tests and profiling.
const MAX_PASSES := 4             # passes per evaluate() until the state stops changing
var passes := 0                   # walks over the graph (each checks the nodes whose keys changed)
var cond_checks := 0              # nodes whose dependencies and conditions those walks checked
var _keys_of := {}                # node id -> its state keys
var _readers := {}                # state key -> ids of the nodes that read it (graph order)
var _key_sig := {}                # state key -> hash of its value at the last check
var _ctx := ""                    # "role|mode" the index and the hashes belong to ("": rebuild)
var _story_ref = null             # the story dictionary they belong to
var _force := {}                  # node ids to check next time whatever their keys (left the queue undone)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps running while it pauses the world
	Events.hazard_started.connect(_on_hazard_started)
	Events.captured.connect(_on_captured)
	GameState.died.connect(func(_c): _episode.clear())

func enabled() -> bool:
	return GameState.mode == "story" and not GameState.story.is_empty()

func role() -> String:
	return String(GameState.story.get("role", GameState.role_id))

## Clears everything that lives only while playing (tests, a new game, back to the title).
func reset_runtime() -> void:
	queue.clear()
	_episode.clear()
	_calm = 0.0
	_poll = 0.0
	_toasts.clear()
	if panel and is_instance_valid(panel):
		panel.close()
	panel = null
	if ending_screen and is_instance_valid(ending_screen):
		ending_screen.queue_free()
	ending_screen = null
	_resume_world()
	world_override = null
	_ctx = ""   # the queue is gone: check every node again
	_force.clear()

func world() -> Node:
	if world_override != null and is_instance_valid(world_override):
		return world_override
	var cs := get_tree().current_scene if is_inside_tree() else null
	if cs != null and cs.has_method("active_hazard_text"):
		return cs
	return null

## Why now is not a good moment for a dialogue ("" = calm).
func danger(w: Node) -> String:
	if w == null:
		return "no_world"
	var pl = w.get("player")
	if pl == null or w.get("_loading") != null:   # still landing (planet_world shows its loading screen)
		return "loading"
	if GameState.dead:
		return "dead"
	if w.get("ui_open") == true:
		return "ui"
	if w.has_method("active_hazard_text") and w.active_hazard_text() != "":
		return "hazard"
	if GameState.oxygen < LOW_VITALS or GameState.suit < LOW_VITALS:
		return "vitals"
	if w.get("_in_sea") == true:
		return "water"
	if pl is CharacterBody3D and not pl.is_on_floor():
		return "air"
	if pl is Node3D:
		var cs = w.get("creatures")
		if cs is Array:
			for c in cs:
				if not (c is Node3D and is_instance_valid(c)):
					continue
				var st = c.get("state")
				if (st == "chase" or st == "alert") and (c as Node3D).global_position.distance_to(pl.global_position) < CHASE_R:
					return String(st)   # v4.3: a warning (alert) too: the dialogue would pause the world mid-warning
	return ""

func _process(dt: float) -> void:
	tick(dt)

func tick(dt: float) -> void:
	if not enabled():
		return
	var w := world()
	_track_hazards(w)
	_poll -= dt
	if _poll <= 0.0:
		_poll = POLL
		evaluate()
	if panel != null or ending_screen != null:
		return
	if danger(w) == "":
		_calm += dt
	else:
		_calm = 0.0
	if _calm >= CALM_SEC and not queue.is_empty():
		try_show()

# ------------------------------------------------------------------ hazards and captures
func _on_hazard_started(id: String) -> void:
	if not enabled():
		return
	var hz: Dictionary = GameState.story["hazards"]
	hz[id] = maxi(int(hz.get(id, 0)), 1)
	_episode[id] = true

## A hazard met is survived once the hazard readout is clear again and the explorer is alive.
func _track_hazards(w: Node) -> void:
	if _episode.is_empty() or w == null:
		return
	if GameState.dead:
		_episode.clear()
		return
	if w.has_method("active_hazard_text") and w.active_hazard_text() != "":
		return
	for id in _episode:
		GameState.story["hazards"][id] = 2
	_episode.clear()

func _on_captured(id: String) -> void:
	if enabled():
		GameState.story["captured"][id] = true

# ------------------------------------------------------------------ the graph
func _deps_done(n: Dictionary, all: Array) -> bool:
	var done: Dictionary = GameState.story["done"]
	for d in StoryCheck.expand_deps(n, all):
		if done.has(d):
			continue
		var m := StoryBook.node(role(), d)
		if m.is_empty() or StoryCheck.is_live(m):   # a dormant node (content not in the data yet) lets its followers through
			return false
		if not _deps_done(m, all):
			return false
	return true

## A fingerprint of everything a story condition (StoryCond) reads: the role and mode, where the
## explorer is (planet, region), the progress GameState keeps (visits, cores, scans, captures,
## items, chapters, credits, analyses, quizzes, notes and sites) and the whole story state (vars,
## done, missions, hazards met, captures). Hashed by content. Since v4.2 only the value of the
## catch-all key "*" (a condition key StoryCond.state_keys does not know).
func state_signature() -> int:
	var gs := GameState
	return hash([role(), gs.mode, gs.current_planet, gs.current_region, gs.visited, gs.visited_regions, gs.cores,
		gs.discovered, gs.captured, gs.items.keys(), gs.claimed, gs.credits, gs.analyzed_count, gs.quiz_done, gs.seen_notes, gs.story])

## Offers missions, completes them and queues scenes whose moment has come. Checks only the nodes
## whose state keys changed since their last check (v4.2 N4; called on every quest change and twice
## a second); a walk that changes the state (a mission offered or finished) checks its readers at once.
func evaluate() -> void:
	if not enabled():
		return
	for i in MAX_PASSES:
		var ids := _stale_nodes()
		if ids.is_empty():
			return
		_walk(ids)

## The ids of the nodes to check now: those reading a state key whose value changed since the
## last check and those forced back in; all of them for a new role, mode or story.
func _stale_nodes() -> Dictionary:
	var out := {}
	var ctx := "%s|%s" % [role(), GameState.mode]
	if ctx != _ctx or not is_same(_story_ref, GameState.story):
		_ctx = ctx
		_story_ref = GameState.story
		_build_index()
		_key_sig.clear()
		for k in _readers:
			_key_sig[k] = _key_hash(k)
		_force.clear()
		for id in _keys_of:
			out[id] = true
		return out
	for k in _readers:
		var h := _key_hash(k)
		if h != _key_sig[k]:
			_key_sig[k] = h
			for id in _readers[k]:
				out[id] = true
	for id in _force:
		out[id] = true
	_force.clear()
	return out

func _key_hash(key: String) -> int:
	if key == "*":
		return state_signature()
	return hash(StoryCond.state_value(key, GameState.story))

## The graph's dependency index: each node's state keys and, per key, the nodes that read it.
func _build_index() -> void:
	_keys_of.clear()
	_readers.clear()
	var r := role()
	var all := StoryBook.nodes(r)
	for n in StoryBook.graph(r):
		var id: String = n["id"]
		var keys := {"done:" + id: true}
		if n["kind"] == "mission":
			keys["state:" + id] = true
		_dep_keys(n, all, keys, {})
		for c in StoryCheck.node_conds(n):
			StoryCond.state_keys(c, keys)
		_keys_of[id] = keys.keys()
		for k in keys:
			if not _readers.has(k):
				_readers[k] = []
			_readers[k].append(id)

## done:<id> of every node n waits for (_deps_done): its dependencies and, through a dormant one,
## that one's dependencies.
func _dep_keys(n: Dictionary, all: Array, out: Dictionary, seen: Dictionary) -> void:
	for d in StoryCheck.expand_deps(n, all):
		out["done:" + String(d)] = true
		if seen.has(d):
			continue
		seen[d] = true
		var m := StoryBook.node(role(), String(d))
		if not m.is_empty() and not StoryCheck.is_live(m):
			_dep_keys(m, all, out, seen)

func _walk(ids: Dictionary) -> void:
	passes += 1
	var r := role()
	var st: Dictionary = GameState.story
	var all := StoryBook.nodes(r)
	for n in StoryBook.graph(r):
		var id: String = n["id"]
		if not ids.has(id):
			continue
		if st["done"].has(id) or queue.has(id) or (not _current.is_empty() and _current["id"] == id):
			continue
		cond_checks += 1
		if not StoryCheck.is_live(n) or not _deps_done(n, all):
			continue
		if n["kind"] == "mission":
			if not st["state"].has(id) and StoryCond.met(n.get("when", {}), st):
				st["state"][id] = "active"
				_toast("새 임무 · %s" % n["title"])
				GameState.add_journal("새 임무 · " + n["title"], n.get("goal_text", ""))
			if st["state"].get(id) == "active" and StoryCond.met(n.get("goal", {}), st):
				if n.get("done_lines", []).is_empty():
					finish_node(n, -1)
				else:
					queue.append(id)
		elif StoryCond.met(n.get("when", {}), st):
			queue.append(id)

func active_missions() -> Array:
	if not enabled():
		return []
	var st: Dictionary = GameState.story
	return StoryBook.nodes(role()).filter(func(n): return n["kind"] == "mission" and st["state"].get(n["id"]) == "active" and not st["done"].has(n["id"]))

func done_missions() -> Array:
	if not enabled():
		return []
	var st: Dictionary = GameState.story
	return StoryBook.nodes(role()).filter(func(n): return n["kind"] == "mission" and st["done"].has(n["id"]))

## The act the story has reached: the latest finished main scene's act (4 after the ending).
func current_act() -> int:
	if not enabled():
		return 0
	var st: Dictionary = GameState.story
	if st["done"].has(StoryBook.ending(role()).get("id", "")):
		return 4
	var act := 0
	for n in StoryBook.nodes(role()):
		if n.get("main", false) and st["done"].has(n["id"]):
			act = maxi(act, int(n["act"]))
	return act

## Last finished scene (for the mission tab), or {}.
func last_scene() -> Dictionary:
	var st: Dictionary = GameState.story
	var out := {}
	for n in StoryBook.nodes(role()):
		if n["kind"] == "scene" and st["done"].has(n["id"]):
			out = n
	return out

## The HUD mission panel's story line: the first active role mission and its progress.
func hud_line() -> String:
	var act := active_missions()
	if act.is_empty():
		return ""
	var n: Dictionary = act[0]
	var pr := StoryCond.progress(n.get("goal", {}), GameState.story)
	return "\n◆ %s%s" % [n["title"], " (%d/%d)" % [pr.x, pr.y] if pr.y > 1 else ""]

# ------------------------------------------------------------------ showing
func _due(n: Dictionary) -> bool:
	var st: Dictionary = GameState.story
	if st["done"].has(n["id"]):
		return false
	if n["kind"] == "mission":
		return st["state"].get(n["id"]) == "active" and StoryCond.met(n.get("goal", {}), st)
	return StoryCond.met(n.get("when", {}), st)

func _next_due() -> Dictionary:
	while not queue.is_empty():
		var id := String(queue.pop_front())
		var n := StoryBook.node(role(), id)
		if not n.is_empty() and _due(n):
			return n
		_force[id] = true   # dropped from the queue: the next evaluate() checks it again
	return {}

## Opens the next queued scene if now is calm. Returns whether a dialogue opened.
func try_show() -> bool:
	if panel != null or ending_screen != null or queue.is_empty():
		return false
	var w := world()
	if danger(w) != "":
		return false
	var n := _next_due()
	if n.is_empty():
		return false
	_pause_world(w)
	panel = DialoguePanel.new()
	panel.finished.connect(_on_panel_finished)
	add_child(panel)
	_play(n)
	return true

func _play(n: Dictionary) -> void:
	_current = n
	_phase = "lines"
	var key := "done_lines" if n["kind"] == "mission" else "lines"
	var pages := StoryBook.pages(role(), n, GameState.story["vars"], key)
	var choices: Array = n.get("choices", []) if n["kind"] != "mission" else []
	if pages.is_empty():
		pages = [StoryBook.speaker(role(), "lens").merged({"who": "lens", "text": n.get("title", "")})]
	panel.setup(pages, choices, _hud())
	scene_started.emit(n["id"])

func _hud() -> Node:
	var w := _world if _world != null else world()
	var h = w.get("hud") if w != null else null
	return h if h != null and is_instance_valid(h) else null

func _on_panel_finished(choice: int) -> void:
	var n := _current
	if _phase == "lines" and choice >= 0 and choice < n.get("choices", []).size():
		_apply_choice(n, choice)
		var reply: Array = n["choices"][choice].get("reply", [])
		if not reply.is_empty():
			_phase = "reply"
			panel.setup(StoryBook.lines_to_pages(role(), reply, GameState.story["vars"]), [], _hud())
			return
	if n["kind"] == "ending":
		_finish_basic(n)
		_open_ending()
		return
	_finish_basic(n)
	evaluate()   # the next scene may follow at once (the world stays paused)
	var nxt := _next_due()
	if not nxt.is_empty():
		_play(nxt)
		return
	_close_dialogue()

func _close_dialogue() -> void:
	if panel and is_instance_valid(panel):
		panel.close()
	panel = null
	_current = {}
	_resume_world()
	_tell()
	_calm = 0.0
	GameState.save_game()

## What the talk paid, told when the world runs again.
func _tell() -> void:
	for t in _toasts:
		Events.notify(t)
	_toasts.clear()

func _pause_world(w: Node) -> void:
	_world = w
	if w == null:
		return
	if w.has_method("release_inputs"):   # v4.4: the releases made during the dialogue never reach the paused world
		w.release_inputs()
	w.process_mode = Node.PROCESS_MODE_DISABLED
	if w.get("mouse_lock") is MouseLock:
		(w.get("mouse_lock") as MouseLock).sync(0.0, true, Input.mouse_mode)   # remember the look lock, like a menu
	w.set("ui_open", true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _resume_world() -> void:
	if _world != null and is_instance_valid(_world):
		_world.process_mode = Node.PROCESS_MODE_INHERIT
		_world.set("ui_open", false)
	_world = null

# ------------------------------------------------------------------ results
func _apply_choice(n: Dictionary, choice: int) -> void:
	var st: Dictionary = GameState.story
	var c: Dictionary = n["choices"][choice]
	for v in c.get("set", {}):
		var d = c["set"][v]
		if d is int:
			st["vars"][v] = clampi(int(st["vars"].get(v, 0)) + d, -99, 99)
		else:
			st["vars"][v] = d
	st["choices"][n["id"]] = choice
	_reward(c.get("reward", {}))

## Marks a node finished: its choice (if any), rewards, journal. Public for tests and tools.
func finish_node(n: Dictionary, choice: int) -> void:
	if choice >= 0 and choice < n.get("choices", []).size():
		_apply_choice(n, choice)
	_finish_basic(n)

func _finish_basic(n: Dictionary) -> void:
	var st: Dictionary = GameState.story
	if st["done"].has(n["id"]):
		return
	st["done"][n["id"]] = true
	if n["kind"] == "mission":
		st["state"][n["id"]] = "done"
		_toast("임무 완료 · %s" % n["title"])
		GameState.add_journal("임무 완료 · " + n["title"], n.get("goal_text", ""))
	elif n["kind"] == "scene":
		GameState.add_journal("이야기 · " + n["title"], "%s · %s" % [Common.ACTS[clampi(int(n.get("act", 0)), 0, 4)], StoryBook.hero(role()).get("name", "")])
	_reward(n.get("reward", {}))
	scene_finished.emit(n["id"])

func _reward(rw: Dictionary) -> void:
	if rw.is_empty():
		return
	if rw.has("pay"):
		var pay := mini(int(rw["pay"]), GameState.credits)
		GameState.credits -= pay
		_toast("상환 −%d CR" % pay)
	if rw.has("item") and not GameState.has_item(rw["item"]):   # v4.6: a gift is Lv1, new
		GameState.set_item(rw["item"], 1)
		_toast("받은 장비 · %s" % load("res://data/items.gd").by_id(rw["item"]).get("name", rw["item"]))
	var cr := int(rw.get("cr", 0))
	var sp := int(rw.get("sp", 0))
	if cr != 0 or sp != 0:
		var g := GameState.add_rewards(cr, sp)
		_toast("이야기 보상 +%d CR · +%d SP" % [g.x, g.y])
	GameState.changed.emit()

func _toast(t: String) -> void:
	if panel != null:
		_toasts.append(t)
	else:
		Events.notify(t)

# ------------------------------------------------------------------ the ending
func _open_ending() -> void:
	if panel and is_instance_valid(panel):
		panel.close()
	panel = null
	var b := StoryBook.branch(role(), GameState.story["vars"])
	GameState.story["ending"] = b.get("id", "")
	GameState.add_journal("결말 · " + String(StoryBook.ending(role()).get("title", "")), String(b.get("title", "")))
	GameState.save_game()
	ending_screen = StoryEnding.new()
	ending_screen.closed.connect(_on_ending_closed)
	add_child(ending_screen)
	ending_screen.setup(role(), b)

func _on_ending_closed(to_title: bool) -> void:
	if ending_screen and is_instance_valid(ending_screen):
		ending_screen.queue_free()
	ending_screen = null
	_current = {}
	_resume_world()
	_tell()   # a mission that ended in the same talk
	GameState.save_game()
	if to_title and is_inside_tree():
		reset_runtime()
		get_tree().change_scene_to_file("res://scenes/title.tscn")
