extends Node

const Education = preload("res://data/education.gd")
## Global game state (autoload "GameState"). Pure data + rules; no scene access.

signal changed
signal died(cause: String)
signal audio_changed      # sound settings changed (Audio applies them to its buses)
signal text_size_changed  # v4.8 U2: open screens lay themselves out again

const Species = preload("res://data/species.gd")
const Planets = preload("res://data/planets.gd")
const Roles = preload("res://data/roles.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const Regions = preload("res://data/regions.gd")

const SAVE_VERSION := 4   # v4.6: items {id: {lv, dur}} and consumables (a v3 save's owned gear → Lv3)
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
var credits := START_CR
var science := START_SP
var oxygen := 100.0
var suit := 100.0
var discovered := {}      # species_id -> true
var captured: Array = []  # species ids waiting for analysis
var analyzed_count := 0
var cores := {}           # planet_id -> true
var visited := {}         # planet_id -> true
## v4.6 §I: gear owned, item_id -> {"lv": 1..5, "dur": 0..100 (%)}; at 0 % it is broken (its effect off).
var items := {}
var consumables := {}     # v4.6: consumable id -> count (1..Items.CONSUMABLE_MAX)
var _since_hit := 0.0     # seconds since the suit last took damage (the nano mend waits MEND_WAIT s)
## resist gear id -> [in a physics step?, the step or drawn frame] it last cut damage in (tick_gear wears it while
## it works). v4.8.1: a river burns in physics steps, and a fast screen draws several frames to a step.
var _resist_seen := {}
const MEND_WAIT := 5.0
var claimed := {}         # chapter_id -> true (reward paid)
var journal: Array = []   # [{title, body, planet}]
var seen_notes := {}      # science note id -> true
var experiments := {}     # planet_id -> {"t": fall time s, "g": measured m/s²} (gravity lab)
const EDU_LEVELS := ["elementary", "middle", "high"]
var edu_level := "middle" # elementary | middle | high (spec v3 §10)
var quiz_done := {}       # quiz id -> true (answered correctly)
var quiz_tried := {}      # quiz id -> true (answered wrong once: the solution was shown, no reward later)
var quiz_correct := {}    # concept id -> correct answers (badges)
var pending_quiz: Array = []   # lens quizzes waiting in the academy
var cards_seen := {}      # v4.5 §3 "그림 도감": concept id -> true (its picture card was opened)
var progress_epoch := 0   # +1 at each new game and each save loaded: what belongs to one game (FieldCards) starts over
const QUIZ_SP := 15
const PENDING_MAX := 5
var current_planet := "novaterra"
## v4 §7: which map of the planet ("main" = the planet's first map) and every region landed in
## ("<planet>:<region>" -> true). Saves from before v4 land in "main" (from_dict).
var current_region := "main"
var visited_regions := {}
var quality := "high"      # what the world reads: "high" | "low" (quality_mode decides it)
var _quality_of := 0        # the world built at it (its instance id): while it stands, quality stays (take_quality)
var _next_quality := ""     # picked during that visit
## v4.8 U2 (settings.json; a missing or odd value is the default):
## - quality_mode "auto" follows the device (auto_quality), "high" / "low" are the player's own choice;
## - look_*: how fast the view turns with the mouse and with a finger (1 = as made), and up/down swapped
##   for both (the arrow keys keep the way they point);
## - text_size "large" makes every word UIStyle.LARGE_TEXT times bigger;
## - level_choice: the learning level picked in the settings, for every game ("": each save has its own).
const QUALITY_MODES := ["auto", "high", "low"]
const TEXT_SIZES := ["normal", "large"]
const LOOK_MIN := 0.4
const LOOK_MAX := 2.5
var quality_mode := "auto"
var look_mouse := 1.0
var look_touch := 1.0
var look_invert := false
var text_size := "normal"
var coach_done := false        # v4.8 U3: the first landing's guide (Coach) was finished or skipped (settings.json)
var coach_pending := false     # a new game was just started: its first landing shows the guide (not saved)
var level_choice := ""
## Sound settings (spec v3.2 §3.3): slider values 0..1 and mute. Kept by reset(). Since v4.1 they
## live in their own file (settings_path(), user://settings.json), shared by the free and the
## story slot: every change is written there at once, a load reads them from there, and a save
## from before (sound settings inside the slot) hands its settings over once, when the file does
## not exist yet. A slot still carries a copy for older versions of the game.
const AUDIO_DEFAULTS := {"master": 0.9, "sfx": 1.0, "ambience": 0.8, "music": 0.7, "muted": false}
const SETTINGS_FILE := "settings.json"
var audio := AUDIO_DEFAULTS.duplicate()
var _settings_written := ""   # the settings file's text as last written (skips writing it again)
## v4.5 §2: the HUD mode (full → minimal → hidden), kept in the settings file with the sound.
const HUD_MODES := ["full", "minimal", "hidden"]
var hud_mode := "full"
var perf_step := 0       # v4.8 P4: features a slow desktop gave up (RenderBudget), in the settings file
var intro_seen := false
var dead := false
## v4.4: a menu is open in the world (PlanetWorld / CaveWorld ui_open: terminal, map, help, a story
## dialogue). It covers the HUD's vitals and hazard banner and stops the explorer's controls, so meanwhile
## nothing hurts or drains the explorer (apply_damage) — as hostiles only posture behind a menu (v4.3).
## What drains over time (air, acid, heat) is skipped; a single blow (a fall, a bite, a blast: apply_damage
## blow = true) is held and lands when the menu closes, so a menu opened in mid-air does not wipe the fall.
## Only the worst one is held: blows behind a long menu do not pile up into a death on closing it.
var menu_open := false:
	set(v):
		menu_open = v
		if not v and not _held_blows.is_empty():
			var held := _held_blows.duplicate()
			_held_blows.clear()
			for h in held:
				apply_damage(h[0], h[1], h[2], true)
var _held_blows: Array = []   # [[suit, o2, cause]]: the worst blow that landed behind the open menu
var save_path := SAVE_PATH   # tests redirect this; the free-exploration slot
## Spec v4 §9: "free" (free exploration, today's game) or "story" (a role's story). Each mode
## has its own save slot (slot_path); a save from before v4 has no mode and is the free slot.
const MODES := ["free", "story"]
var mode := "free"
var story := {}          # story progress (StoryBook.fresh / parse), story mode only
var saved_at := 0.0      # unix time of the last save: "continue" picks the newest slot
## v4.4: the world writes the slot while exploring (autosave(), and at once when the game loses focus or
## the window closes), not only at a landing, a warp, the cave, the shop or a chapter: closing the browser
## tab (the usual way to stop on the web; a phone drops a tab in the background) lost every scan, capture,
## decoded site, quiz answer and mission finished since then.
const AUTOSAVE_SEC := 5.0
var _autosave_t := 0.0
var _saved_text := ""    # the slot's content (without saved_at) as last written or loaded

## The warp ship kept for the session (warp.gd ship_scene) is let go at exit, so its textures
## are not reported leaked at shutdown.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if Engine.has_meta("warp_ship_scene"):
			Engine.remove_meta("warp_ship_scene")

## Every change of the sound settings is kept at once. Connected when the autoload is made, not
## in _ready (v4.2 N1): a script run with -s (the test runner) starts before the autoloads' _ready.
func _init() -> void:
	audio_changed.connect(save_settings)

func _ready() -> void:
	if run_seed == 0:
		run_seed = (randi() & 0x7fffffff) | 1
	var saved = read_settings()
	_take_settings(saved if saved is Dictionary else {})

## The settings file's values, each cleaned; what it does not have is the default. The graphics choice
## stays as it is without one: a save from before v4.8 may still tell it (from_dict).
func _take_settings(d: Dictionary) -> void:
	audio = parse_audio(d.get("audio")) if d.has("audio") else audio
	hud_mode = parse_hud_mode(d.get("hud_mode"))
	look_mouse = _look_or(d.get("look_mouse"))
	look_touch = _look_or(d.get("look_touch"))
	look_invert = d.get("look_invert") is bool and d["look_invert"]
	text_size = d["text_size"] if d.get("text_size") is String and d["text_size"] in TEXT_SIZES else "normal"
	coach_done = d.get("coach_done") is bool and d["coach_done"]
	perf_step = parse_perf_step(d.get("perf_step"))   # (before the quality: "auto" asks for it)
	level_choice = d["edu_level"] if d.get("edu_level") is String and d["edu_level"] in EDU_LEVELS else ""
	UIStyle.text_scale = UIStyle.LARGE_TEXT if text_size == "large" else 1.0
	_next_quality = ""
	if d.has("quality_mode"):
		quality_mode = _mode_or_auto(d["quality_mode"])
		quality = quality_for(quality_mode)

static func _look_or(v) -> float:
	return clampf(float(v), LOOK_MIN, LOOK_MAX) if (v is float or v is int) and is_finite(float(v)) else 1.0

static func _mode_or_auto(v) -> String:
	return v if v is String and v in QUALITY_MODES else "auto"

## v4.8 U2: the graphics as the player wants them: "auto" (the device decides), "high" or "low". Kept in
## the settings file. The world reads `quality`: what is already built keeps its look until the next landing.
## "high" picked by hand is all of it: what a slow spell gave up (perf_step) comes back.
func set_quality_mode(m: String) -> void:
	quality_mode = _mode_or_auto(m)
	if quality_mode == "high":
		perf_step = 0
	_use_quality(quality_for(quality_mode))
	save_settings()

## `quality` from now on — or, during a visit, from the next landing on: what the visit still adds (an
## animal that comes, the light of a tool) must be of the kind the world was built and warmed with.
func _use_quality(q: String) -> void:
	_next_quality = ""
	if _quality_of != 0 and is_instance_id_valid(_quality_of):
		if q != quality:
			_next_quality = q
	else:
		quality = q

## A scene that builds at `quality` takes the one picked last (a planet and a cave as they load, the
## title); `world`: it holds that quality for as long as it stands.
func take_quality(world: Node = null) -> void:
	if _next_quality != "":
		quality = _next_quality
	_next_quality = ""
	_quality_of = world.get_instance_id() if world != null else 0

func quality_for(m: String) -> String:
	return auto_quality() if m == "auto" else m

## What "auto" means on this device: its default (boot.gd), "low" once a desktop gave everything up.
func auto_quality() -> String:
	return "low" if perf_step >= RenderBudget.MAX_STEP else device_quality()

func device_quality() -> String:
	return load("res://scripts/boot.gd").default_quality()

## One of the look settings ("look_mouse", "look_touch": a factor; "look_invert": bool), kept at once.
func set_look(key: String, v) -> void:
	match key:
		"look_mouse":
			look_mouse = _look_or(v)
		"look_touch":
			look_touch = _look_or(v)
		"look_invert":
			look_invert = v == true
	save_settings()

## How far a slide of the mouse / finger (radians before the settings) turns the view.
func look_by(d: Vector2, finger: bool) -> Vector2:
	d *= look_touch if finger else look_mouse
	return Vector2(d.x, -d.y) if look_invert else d

func set_text_size(m: String) -> void:
	text_size = m if m in TEXT_SIZES else "normal"
	UIStyle.text_scale = UIStyle.LARGE_TEXT if text_size == "large" else 1.0
	save_settings()
	text_size_changed.emit()

## The guide of the first landing is over, for good.
func finish_coach() -> void:
	coach_done = true
	coach_pending = false
	save_settings()

## The learning level picked in the settings: for this game and every later one.
func choose_edu_level(lv: String) -> void:
	if not lv in EDU_LEVELS:
		return
	level_choice = lv
	set_edu_level(lv)
	save_settings()

## Seed for one purpose of one planet in this run, e.g. seed_for("aether:props").
func seed_for(key: String) -> int:
	return hash([run_seed, key]) & 0x7fffffff

## A new game's money (v4.6 review: enough for one Lv1 gear item, of several — the first chapter and
## every role's first mission ask for one — and not for a second).
const START_CR := 650
const START_SP := 200

func reset() -> void:
	role_id = "researcher"; credits = START_CR; science = START_SP; oxygen = 100.0; suit = 100.0
	discovered = {}; captured = []; analyzed_count = 0; cores = {}; visited = {}
	items = {}; consumables = {}; _since_hit = 0.0; _resist_seen = {}
	claimed = {}; journal = []; seen_notes = {}; current_planet = "novaterra"
	current_region = "main"; visited_regions = {}
	experiments = {}
	edu_level = level_choice if level_choice != "" else "middle"; quiz_done = {}; quiz_tried = {}; quiz_correct = {}; pending_quiz = []; facts = {}
	cards_seen = {}
	intro_seen = false; dead = false; _held_blows.clear(); menu_open = false
	mode = "free"; story = {}; saved_at = 0.0
	_autosave_t = 0.0; _saved_text = ""
	progress_epoch += 1

## A new story game for a role (title: story mode).
func start_story(role: String) -> void:
	mode = "story"
	role_id = role if Roles.ALL.has(role) else role_id
	story = StoryBook.fresh(role_id)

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

## Owned (a broken item too). What an item does is gear().
func has_item(id: String) -> bool:
	return items.has(id)

## The gear's level, 0 when not owned.
func item_level(id: String) -> int:
	return int(items[id]["lv"]) if items.has(id) else 0

## The gear's durability in % (0 when not owned).
func durability(id: String) -> float:
	return float(items[id]["dur"]) if items.has(id) else 0.0

func is_broken(id: String) -> bool:
	return items.has(id) and float(items[id]["dur"]) <= 0.0

## What a gear item does now: its level's value, or the "none" value when it is not owned or broken
## (spec v4.6 §I). part: another of its effects (Items "sub": "jump", "fall", "swim", "resist", "current").
func gear(id: String, part: String = "") -> float:
	if not items.has(id) or float(items[id]["dur"]) <= 0.0:
		return Items.value(id, 0, part)
	return Items.value(id, int(items[id]["lv"]), part)

## Gives a gear item at a level and durability (a purchase, an upgrade, a story gift, the tests).
func set_item(id: String, lv: int, dur: float = 100.0) -> void:
	if Items.by_id(id).is_empty():
		return
	items[id] = {"lv": clampi(lv, 1, Items.LEVEL_MAX), "dur": clampf(dur, 0.0, 100.0)}

## Wears a gear item by `uses` of its use (Items "wear": a scan, a warp; seconds, metres or damage points
## for the others). Lv5 wears 0.7 × Lv1, the mechanic 0.75 ×. Under 20 % a notice once; at 0 % it breaks.
func wear(id: String, uses: float) -> void:
	if uses <= 0.0 or not items.has(id):
		return
	var st: Dictionary = items[id]
	var before := float(st["dur"])
	if before <= 0.0:
		return
	var it := Items.by_id(id)
	var w: Array = it["wear"]
	var pct := float(w[0]) * uses / float(w[1]) * Items.wear_level_factor(int(st["lv"])) * float(role().get("wear_mult", 1.0))
	var after := maxf(0.0, before - pct)
	st["dur"] = after
	if after <= 0.0:
		Events.notify_icon("장비 고장: %s — 효과가 꺼졌습니다. 노바 테라에서 수리하거나 수리 키트를 쓰세요" % it["name"], Items.icon_path(id))
		changed.emit()
	elif before >= Items.WEAR_LOW and after < Items.WEAR_LOW:
		Events.notify_icon("장비 내구도 %d%%: %s — 곧 고장 납니다" % [int(ceil(after)), it["name"]], Items.icon_path(id))
		changed.emit()

## The share of a channel's damage that gets through: the channel's resist gear at its level (1.0
## without a working one). A resist suit wears while it cuts damage: a blow counts as 2 s; damage over
## time marks the frame and tick_gear wears it for the time it keeps cutting.
func resist_factor(channel: String, blow: bool = false) -> float:
	var id := Items.resist_item_for(channel)
	if id == "":
		return 1.0
	var it := Items.by_id(id)
	var f := gear(id, "resist" if it.has("sub") and it["sub"].has("resist") else "")
	if f < 1.0 and it["cat"] == "resist":
		if blow:
			wear(id, 2.0)
		else:
			var step := Engine.is_in_physics_frame()
			_resist_seen[id] = [step, Engine.get_physics_frames() if step else Engine.get_process_frames()]
	return f

## Called by the world every frame while the explorer plays: wears the resist suits that cut damage
## this frame or the last, and lets the nano mend close the suit after MEND_WAIT s without damage.
func tick_gear(dt: float) -> void:
	if dead or menu_open or dt <= 0.0:
		return
	for id in _resist_seen.keys():
		var seen: Array = _resist_seen[id]
		var now := Engine.get_physics_frames() if seen[0] else Engine.get_process_frames()
		if now - int(seen[1]) <= 1:
			wear(id, dt)
		else:
			_resist_seen.erase(id)
	_since_hit += dt
	var rate := gear("nano_mend")
	if rate > 0.0 and _since_hit >= MEND_WAIT and suit < 100.0:
		var amt := minf(rate * dt, 100.0 - suit)
		suit += amt
		wear("nano_mend", amt)

## Cores from core worlds (gates not counted), all sectors.
func core_count() -> int:
	var n := 0
	for k in cores.keys():
		if not Sectors.is_gate(k):
			n += 1
	return n

func o2_factor() -> float:
	return float(role()["o2_mult"]) * gear("o2_tank_2")

## Applies per-call damage. suit_dmg and o2_drain are raw amounts (already * dt).
## blow: a single hit (a fall, a bite, a blast), held while a menu is open and dealt when it closes;
## otherwise (a drain over time, already * dt) nothing is taken behind a menu.
func apply_damage(suit_dmg: float, o2_drain: float, cause: String = "", blow: bool = false) -> void:
	if dead:
		return
	if menu_open:
		# keep the worst single blow only: a meteor shower read through in the terminal must not land as a
		# pile that kills the explorer the moment the menu closes
		if blow and (_held_blows.is_empty() or suit_dmg + o2_drain > float(_held_blows[0][0]) + float(_held_blows[0][1])):
			_held_blows = [[suit_dmg, o2_drain, cause]]
		return
	if suit_dmg > 0.0:
		# v4.6: the armour plate cuts every suit damage after the role's; it wears by what it stopped
		var raw := suit_dmg * float(role()["suit_mult"])
		var armour := gear("armor_plate")
		suit = clampf(suit - raw * armour, 0.0, 100.0)
		wear("armor_plate", raw * (1.0 - armour))
		_since_hit = 0.0
	oxygen = clampf(oxygen - o2_drain * o2_factor(), 0.0, 100.0)
	if suit <= 0.0 or oxygen <= 0.0:
		dead = true
		died.emit(cause)

## A world freed with its menu open (a warp from the terminal) drops the blows it held.
func drop_held_blows() -> void:
	_held_blows.clear()

func refill(o2: float, suit_amt: float) -> void:
	oxygen = clampf(oxygen + o2, 0.0, 100.0)
	suit = clampf(suit + suit_amt, 0.0, 100.0)

func respawn() -> void:
	dead = false
	oxygen = 100.0
	suit = 100.0
	captured = _cargo_after_death()
	changed.emit()

## The cargo a respawn keeps: the first half.
func _cargo_after_death() -> Array:
	return captured.slice(0, captured.size() / 2)

## v4.5 (deferred v4.4 #9): the world writes the slot the moment the explorer goes down, with the cargo
## a respawn keeps, so reloading the page on the death screen cannot skip the loss (autosave stops
## while dead, and the last one still held the whole cargo).
func save_after_death() -> bool:
	if not dead:
		return false
	var all := captured
	captured = _cargo_after_death()
	var ok := save_game()
	captured = all
	return ok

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

## The settings file, next to the free slot: user://settings.json (a redirected slot, as in the
## tests, gets "<slot>_settings.json" so the player's real settings stay untouched).
func settings_path() -> String:
	if save_path == SAVE_PATH:
		return save_path.get_base_dir().path_join(SETTINGS_FILE)
	return "%s_%s" % [save_path.get_basename(), SETTINGS_FILE]

## The settings file's contents ({"audio": {...}, "hud_mode": "full"}), or null when it is missing or corrupt.
func read_settings():
	var p := settings_path()
	if not FileAccess.file_exists(p):
		return null
	var j := JSON.new()   # a corrupt file is just "no settings" (parse() does not log)
	if j.parse(FileAccess.get_file_as_string(p)) != OK or typeof(j.data) != TYPE_DICTIONARY:
		return null
	return j.data

## Everything that is a setting, over what the file already has (a key this version does not know stays).
func save_settings() -> bool:
	var had = read_settings()
	var d: Dictionary = had if had is Dictionary else {}
	d.merge({"audio": audio, "hud_mode": hud_mode, "quality_mode": quality_mode, "look_mouse": look_mouse, \
			"look_touch": look_touch, "look_invert": look_invert, "text_size": text_size, "coach_done": coach_done, "perf_step": perf_step}, true)
	if level_choice != "":
		d["edu_level"] = level_choice
	var text := JSON.stringify(d)
	if text == _settings_written and FileAccess.file_exists(settings_path()):
		return true
	var f := FileAccess.open(settings_path(), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	_settings_written = text
	return true

## v4.8 P4: the features a slow desktop gave up (RenderBudget), kept in the settings file. The last one is
## the high quality, from the next landing on, where the player left the choice to the game ("auto").
func set_perf_step(n: int) -> void:
	var had := perf_step
	perf_step = clampi(n, 0, RenderBudget.MAX_STEP)
	if quality_mode == "auto" and quality == "high" and perf_step == RenderBudget.MAX_STEP and had < perf_step:
		_use_quality("low")
		Events.notify("화면이 느려서 다음 착륙부터 그래픽을 낮춰요. 메뉴의 설정에서 되돌릴 수 있어요")
	save_settings()

## The settings' button: everything back, as the game starts on this device.
func reset_perf_step() -> void:
	set_perf_step(0)
	_use_quality(quality_for(quality_mode))

static func parse_perf_step(v) -> int:
	return clampi(int(v), 0, RenderBudget.MAX_STEP) if (v is int or v is float) and is_finite(float(v)) else 0

## v4.5 §2: sets the HUD mode (cleaned by parse_hud_mode) and keeps it in the settings file.
func set_hud_mode(m) -> void:
	hud_mode = parse_hud_mode(m)
	save_settings()

## A saved HUD mode: one of HUD_MODES, anything else "full".
static func parse_hud_mode(v) -> String:
	return v if v is String and v in HUD_MODES else "full"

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

## What a notice says of a reward paid (add_rewards' answer): "+40 CR · +60 SP", without a part that is 0.
static func reward_text(paid: Vector2i) -> String:
	return " · ".join(PackedStringArray((["+%d CR" % paid.x] if paid.x > 0 else []) + (["+%d SP" % paid.y] if paid.y > 0 else [])))

# ------------------------------------------------------------------ save / load
func to_dict() -> Dictionary:
	var out := {
		"version": SAVE_VERSION, "role_id": role_id, "credits": credits, "science": science,
		"discovered": discovered.keys(), "captured": captured, "analyzed_count": analyzed_count,
		"cores": cores.keys(), "visited": visited.keys(), "items": _items_saved(), "consumables": consumables.duplicate(),
		"claimed": claimed.keys(),
		"journal": journal, "seen_notes": seen_notes.keys(), "current_planet": current_planet,
		"current_region": current_region, "visited_regions": visited_regions.keys(),
		"quality": quality_for(quality_mode), "audio": audio.duplicate(), "intro_seen": intro_seen, "experiments": experiments,
		"edu_level": edu_level, "quiz_done": quiz_done.keys(), "quiz_tried": quiz_tried.keys(), "facts": facts.keys(), "quiz_correct": quiz_correct, "pending_quiz": pending_quiz,
		"cards_seen": cards_seen.keys(),
		"mode": mode, "saved_at": saved_at,
	}
	if mode == "story":
		out["story"] = story.duplicate(true)
	return out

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
	_load_items(d)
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
			# "obelisk_<planet>_<i>" or, in a region (v4.1), "obelisk_<planet>_<region>_<i>"
			var pid := String(k).trim_prefix("poi:obelisk_").get_slice("_", 0)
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
	intro_seen = d.get("intro_seen") is bool and d["intro_seen"]
	# v4.1: sound settings come from the shared settings file, not from the slot; a save from
	# before hands its settings over once, while the file does not exist yet
	var shared = read_settings()
	if not (shared is Dictionary and shared.has("quality_mode")):
		# v4.8: before the setting, the graphics chosen on the title were in the save. Other than the
		# device's own means they were picked; the settings file takes them over at its next writing.
		var q = d.get("quality")
		quality_mode = q if q is String and q in ["high", "low"] and q != device_quality() else "auto"
		quality = quality_for(quality_mode)
	if shared is Dictionary:
		_take_settings(shared)
		audio_changed.emit()
	elif d.has("audio"):
		audio = parse_audio(d["audio"])
		audio_changed.emit()   # writes the settings file (save_settings)
	var lv = d.get("edu_level")
	if lv is String and lv in EDU_LEVELS and level_choice == "":
		edu_level = lv
	quiz_done = _id_set(d.get("quiz_done"), func(id): return not Education.question(id).is_empty())
	quiz_tried = _id_set(d.get("quiz_tried"), func(id): return not Education.question(id).is_empty())
	facts = _id_set(d.get("facts"), func(id): return id is String and id.begins_with("vendor:"))
	cards_seen = _id_set(d.get("cards_seen"), func(id): return not Education.concept(id).is_empty())   # v4.4 saves: none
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
	saved_at = maxf(0.0, _float_or(d.get("saved_at"), 0.0))
	if str(d.get("mode")) == "story":   # no mode (saves before v4) = free exploration
		mode = "story"
		story = StoryBook.parse(d.get("story"), role_id)

## The gear as saved: the durability rounded up to a whole % (a worn item never saves as broken, and
## the slot changes once a % rather than every frame of wear: autosave writes only on a change).
func _items_saved() -> Dictionary:
	var out := {}
	for id in items:
		out[id] = {"lv": int(items[id]["lv"]), "dur": ceilf(float(items[id]["dur"]))}
	return out

## v4.6: items and consumables from a save. A save from before (v3, "owned": [ids]) gets its gear at Lv3
## and 100 %: weaker than the old one-shot effect, but worth more than it cost. Odd values are cut into
## range (level 1..5, durability 0..100, counts 0..5); unknown ids and values that are not numbers go.
func _load_items(d: Dictionary) -> void:
	items = {}
	consumables = {}
	var raw = d.get("items")
	if raw is Dictionary:
		for id in raw:
			var e = raw[id]
			if not (id is String) or Items.by_id(id).is_empty() or not (e is Dictionary):
				continue
			var lv = e.get("lv")
			if not _finite_number(lv):
				continue
			var dur = e.get("dur", 100.0)
			set_item(id, int(lv), float(dur) if _finite_number(dur) else 100.0)
	elif not d.has("items"):
		for id in _id_set(d.get("owned"), func(x): return not Items.by_id(x).is_empty()):
			set_item(id, 3)
	var cons = d.get("consumables")
	if cons is Dictionary:
		for id in cons:
			var n = cons[id]
			if id is String and Items.is_consumable(id) and _finite_number(n):
				var k := clampi(int(n), 0, Items.CONSUMABLE_MAX)
				if k > 0:
					consumables[id] = k

func _finite_number(v) -> bool:
	return v is int or (v is float and is_finite(v))

func save_to(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var d := to_dict()
	f.store_string(JSON.stringify(d))
	f.close()
	_saved_text = _content_text(d)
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
	progress_epoch += 1
	_saved_text = _content_text(to_dict())
	return true

func save_game() -> bool:
	saved_at = Time.get_unix_time_from_system()
	_autosave_t = 0.0
	return save_to(slot_path(mode))

## What a save holds but the time it was made (autosave writes only when this changed).
static func _content_text(d: Dictionary) -> String:
	d.erase("saved_at")
	return JSON.stringify(d)

## Called by the world every frame while the explorer plays (planet and cave; not while dead): every
## AUTOSAVE_SEC s the slot is written when what it would hold changed. Returns whether it wrote.
func autosave(dt: float) -> bool:
	_autosave_t += dt
	if _autosave_t < AUTOSAVE_SEC or dead:
		return false
	_autosave_t = 0.0
	if _content_text(to_dict()) == _saved_text:
		return false
	return save_game()

## Loads the slot of the current mode.
func load_game() -> bool:
	var m := mode
	var ok := load_from(slot_path(m))
	if not ok and m == "story":
		start_story(role_id)   # an empty story slot is a new story
	elif m == "story" and mode != "story":
		start_story(role_id)   # a story slot without story data (hand-edited): start the story over
	return ok

func has_save() -> bool:
	return FileAccess.file_exists(slot_path("free")) or FileAccess.file_exists(slot_path("story"))

## The file of a mode's slot: the free slot is save_path (where every save before v4 lives),
## the story slot sits next to it ("save.json" -> "save_story.json").
func slot_path(m: String) -> String:
	if m != "story":
		return save_path
	return "%s_story.%s" % [save_path.get_basename(), save_path.get_extension()]

## A slot's saved dictionary without loading it ({} when missing or corrupt). What the title shows of it
## (when, where, who) is a time and three names, whatever the file says: an odd one is left out.
func peek_slot(m: String) -> Dictionary:
	var p := slot_path(m)
	if not FileAccess.file_exists(p):
		return {}
	var j := JSON.new()   # a corrupt slot is just "no game" here (parse() does not log)
	if j.parse(FileAccess.get_file_as_string(p)) != OK or typeof(j.data) != TYPE_DICTIONARY:
		return {}
	var parsed: Dictionary = j.data
	if m == "story" and str(parsed.get("mode")) != "story":
		return {}
	for k in ["current_planet", "current_region", "role_id"]:
		if not parsed.get(k) is String:
			parsed.erase(k)
	parsed["saved_at"] = maxf(0.0, _float_or(parsed.get("saved_at"), 0.0))
	return parsed

## Whether a slot holds a game worth continuing (it has visited a planet).
func slot_progress(m: String) -> bool:
	var d := peek_slot(m)
	return d.get("visited") is Array and not d["visited"].is_empty()

## Boot: loads the slot saved last (continue picks the right mode). Returns false for none.
func load_latest() -> bool:
	var best := ""
	var best_t := -1.0
	for m in MODES:
		var d := peek_slot(m)
		if d.is_empty():
			continue
		var t := _float_or(d.get("saved_at"), 0.0)
		if t > best_t:
			best_t = t
			best = m
	if best == "":
		reset()
		return false
	mode = best
	return load_game()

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
