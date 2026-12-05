extends RefCounted
## v4.5 §3: field cards — a concept card that comes up by itself in the field, once: on the first
## landing on a planet, the first scan of a species, the first meeting with a hazard
## (Education.FIELD: concept -> ["planet:<id>", "species:<id>", "hazard:<id>"]).
## One at a time, at least GAP seconds after the last card closed (a field banner or a picture card),
## and SETTLE seconds after the moment that brought it (a landing first shows its arrival lines).
## It shows on the HUD through the science-note card as the note "card:<concept>" (ScienceNotes knows
## those), with a "자세히" button that opens the picture card (world.open_picture_card).
## The clock stands still while a menu is open (world.ui_open). A card already read in the gallery
## (GameState.cards_seen) or already shown (seen_notes "field:<concept>") is never pushed.
## First scans and first meetings are noticed from GameState (discovered, seen_notes "met:<hazard>"),
## so the scanner and the hazards need no hook; each world takes a fresh look when it starts.

const Education = preload("res://data/education.gd")
const Illustrations = preload("res://data/illustrations.gd")

const GAP := 90.0
const SETTLE := 12.0

static var queue: Array = []        # concept ids waiting, oldest first
static var clock := 0.0             # seconds in the field (menus stop it)
static var _queued_at := {}         # concept -> clock when queued
static var _last_closed := -1.0e9
static var _showing := ""           # the concept on the HUD now
static var _world_id := 0           # the world the snapshots below belong to
static var _species := {}           # GameState.discovered at the last look
static var _met := {}               # "met:<hazard>" keys at the last look
static var _notes_n := -1

static func reset() -> void:
	queue = []
	clock = 0.0
	_queued_at = {}
	_last_closed = -1.0e9
	_showing = ""
	_world_id = 0
	_species = {}
	_met = {}
	_notes_n = -1

## A moment in the field ("planet:aether", "species:emerald_beetle", "hazard:acid_rain"): its cards wait.
static func trigger(key: String) -> void:
	for c in Education.FIELD:
		if not (Education.FIELD[c] as Array).has(key) or queue.has(c) or c == _showing:
			continue
		if GameState.cards_seen.has(c) or GameState.seen_notes.has("field:" + c):
			continue
		queue.append(c)
		_queued_at[c] = clock

## A picture card closed: the next field card waits GAP seconds from now.
static func card_closed() -> void:
	_last_closed = clock

## Called every frame by the world (tests drive it). Shows the next waiting card when its time comes.
static func tick(world: Node, hud: Node, dt: float) -> void:
	if world == null or hud == null or world.get("ui_open") == true or GameState.dead:
		return
	clock += dt
	_look(world)
	if _showing != "" and hud.get("_note_id") != "card:" + _showing:   # its banner was closed
		_showing = ""
		_last_closed = clock
	if _showing != "" or queue.is_empty() or clock - _last_closed < GAP or hud.edu_card() != null:
		return
	while not queue.is_empty() and (GameState.cards_seen.has(queue[0]) or GameState.seen_notes.has("field:" + queue[0])):
		queue.pop_front()   # read in the gallery meanwhile
	if queue.is_empty() or clock - float(_queued_at.get(queue[0], 0.0)) < SETTLE:
		return
	var c: String = queue.pop_front()
	GameState.seen_notes["field:" + c] = true
	_showing = c
	Illustrations.warm(Illustrations.for_concept(c))   # "자세히" opens it without a wait
	Events.science_note.emit("card:" + c)

## New species scanned and hazards met since the last look queue their cards. A new world takes a
## fresh look first (a loaded save's old scans bring nothing).
static func _look(world: Node) -> void:
	if world.get_instance_id() != _world_id:
		_world_id = world.get_instance_id()
		_species = GameState.discovered.duplicate()
		_met = {}
		for k in GameState.seen_notes:
			if String(k).begins_with("met:"):
				_met[k] = true
		_notes_n = GameState.seen_notes.size()
		return
	if GameState.discovered.size() != _species.size():
		for sid in GameState.discovered:
			if not _species.has(sid):
				trigger("species:" + String(sid))
		_species = GameState.discovered.duplicate()
	if GameState.seen_notes.size() != _notes_n:
		_notes_n = GameState.seen_notes.size()
		for k in GameState.seen_notes:
			if String(k).begins_with("met:") and not _met.has(k):
				_met[k] = true
				trigger("hazard:" + String(k).substr(4))

## The HUD showed a science note (hud.gd _on_note calls this): a note with a picture card gets a
## "자세히" button beside its close key. Not when the HUD has its own banner with one (show_banner).
static func note_shown(hud: Node, note_id: String) -> void:
	if hud.has_method("show_banner"):
		return
	var card = hud.get("science_card")
	var title = hud.get("note_title")
	if not (card is Control) or not (title is Control):
		return
	var concept := Illustrations.concept_for_note(note_id)
	var world = hud.get("world")
	var btn: Button = card.find_child("MoreButton", true, false)
	if btn == null:
		btn = UIStyle.style_button(Button.new(), UIStyle.GREEN, 15)
		btn.name = "MoreButton"
		btn.text = "자세히"
		btn.focus_mode = Control.FOCUS_NONE
		btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var head: Node = title.get_parent()
		head.add_child(btn)
		head.move_child(btn, title.get_index() + 1)
		var keys = hud.get("_card_buttons")   # the HUD sizes its card keys for fingers (apply_layout)
		if keys is Array:
			keys.append(btn)
			if not keys.is_empty():
				btn.custom_minimum_size = (keys[0] as Control).custom_minimum_size
		btn.pressed.connect(func() -> void: _more(hud, btn))
	btn.set_meta("concept", concept)
	btn.visible = concept != "" and world != null and is_instance_valid(world) and world.has_method("open_picture_card")
	if btn.visible:
		Illustrations.warm(Illustrations.for_concept(concept))

## "자세히": the banner steps aside and the picture card opens.
static func _more(hud: Node, btn: Button) -> void:
	var concept: String = btn.get_meta("concept", "")
	var world = hud.get("world")
	if concept == "" or world == null or not is_instance_valid(world):
		return
	hud.close_note_by_interact()
	world.open_picture_card(concept)
