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

## The HUD mission panel's story line ("" in free exploration).
func hud_line() -> String:
	return director.hud_line() if director else ""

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
			var final: bool = Progression.gate_report(Progression.last_cleared_sector())["final"]
			if not (final and GameState.mode == "story"):   # story mode: the role's ending follows the last gate
				Events.open_terminal.emit("ending")
		if not nxt.is_empty():
			Events.say("%s: %s" % [nxt["speaker"], nxt["transmission"]])
		GameState.save_game()
	if director:
		director.evaluate()
