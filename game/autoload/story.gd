extends Node
## Story director (autoload "Story"): pays chapter rewards when progress changes and
## delivers the next chapter's radio line; opens the ending when the last chapter completes.

const Quests = preload("res://data/quests.gd")

func _ready() -> void:
	Events.quest_changed.connect(_on_changed)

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
			Events.open_terminal.emit("ending")
		elif not nxt.is_empty():
			Events.say("%s: %s" % [nxt["speaker"], nxt["transmission"]])
		GameState.save_game()
