extends Node
## Story director (autoload "Story"): pays chapter rewards when progress changes and
## delivers the next chapter's radio line; opens the ending when the last chapter completes.

const Quests = preload("res://data/quests.gd")

func _ready() -> void:
	Events.quest_changed.connect(_on_changed)
	Events.planet_loaded.connect(func(_id): announce_open_sectors())

func _on_changed() -> void:
	var claimed := Progression.check()
	var gate_done := false
	for ch in Progression.chapters():
		if claimed.has(ch["id"]):
			Events.notify("제%d장 완료 · %s (+%d CR · +%d SP)" % [ch["num"], ch["title"], ch["reward_cr"], ch["reward_sp"]])
			if ch["kind"] == "gate":
				gate_done = true
	if not claimed.is_empty():
		var nxt := Progression.current_chapter()
		if gate_done:
			_mark_announced()   # this gate screen already names the sector it opens
			Events.open_terminal.emit("ending")
		if not nxt.is_empty():
			Events.say("%s: %s" % [nxt["speaker"], nxt["transmission"]])
		GameState.save_game()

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
		if Sectors.is_open(s):
			GameState.seen_notes["sector_open:" + s] = true
