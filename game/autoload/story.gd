extends Node
## Story director (autoload "Story"): pays chapter rewards when progress changes and
## delivers the next chapter's radio line; opens the gate screen when a gate core is in.
## Story mode (spec v4 §9): owns the StoryDirector (role scenes, missions, the ending); in story
## mode the last gate's screen gives way to the role's ending.

const Quests = preload("res://data/quests.gd")

var director: StoryDirector

func _init() -> void:
	director = StoryDirector.new()   # made at once: tests and the title use it before the tree runs
	director.name = "Director"
	add_child(director)

func _ready() -> void:
	Events.quest_changed.connect(_on_changed)
	Events.planet_loaded.connect(func(_id): announce_open_sectors())

## The HUD mission panel's story line ("" in free exploration).
func hud_line() -> String:
	return director.hud_line() if director else ""

func _on_changed() -> void:
	var claimed := Progression.check()
	var gate_done := false
	for ch in Progression.chapters():
		if claimed.has(ch["id"]):
			var g: Vector2i = Progression.paid[ch["id"]]
			Events.notify("제%d장 완료 · %s (+%d CR · +%d SP)" % [ch["num"], ch["title"], g.x, g.y])
			if ch["kind"] == "gate":
				gate_done = true
	if not claimed.is_empty():
		var nxt := Progression.current_chapter()
		if gate_done:
			_mark_announced()   # this gate screen already names the sector it opens
			var final: bool = Progression.gate_report(Progression.last_cleared_sector())["final"]
			if not (final and GameState.mode == "story"):   # story mode: the role's ending follows the last gate
				Events.open_terminal.emit("ending")
		if not nxt.is_empty():
			Events.say("%s: %s" % [nxt["speaker"], nxt["transmission"]])
		GameState.save_game()
	if director:
		director.evaluate()

## A save that cleared a gate before the next sector opened (v3 saves past the Corvus gate, when
## Lyra was only a signal) gets that gate screen once more on its next landing, now announcing the
## new sector, and the radio line of the chapter that continues the story (spec v4 §6).
func announce_open_sectors() -> void:
	if Progression.unannounced_sector() == "":
		return
	_mark_announced()
	Events.open_terminal.emit("ending")
	var nxt := Progression.current_chapter()
	if not nxt.is_empty():
		Events.say("%s: %s" % [nxt["speaker"], nxt["transmission"]])
	GameState.save_game()

func _mark_announced() -> void:
	for s in Sectors.ORDER:
		if Sectors.unlocked_by_gates(s):   # (the gate chain: free exploration opens every sector at once)
			GameState.seen_notes["sector_open:" + s] = true
