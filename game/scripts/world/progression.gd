class_name Progression
extends RefCounted
## Story chapters (data/quests.gd). Completion is derived from GameState, rewards are
## paid once (GameState.claimed). ch1 = own any item; chN = cores >= N-1; ch7 = architect core.

const Quests = preload("res://data/quests.gd")

static func is_complete(ch: Dictionary) -> bool:
	var num: int = ch["num"]
	if num == 1:
		return GameState.owned.size() >= 1
	if num == 7:
		return GameState.cores.has("architect")
	return GameState.core_count() >= num - 1

static func current_chapter() -> Dictionary:
	for ch in Quests.CHAPTERS:
		if not is_complete(ch):
			return ch
	return {}

static func is_finished() -> bool:
	return current_chapter().is_empty()

static func architect_unlocked() -> bool:
	return GameState.core_count() >= 5

## Pays rewards for newly completed chapters. Returns their ids.
static func check() -> Array:
	var out := []
	for ch in Quests.CHAPTERS:
		if is_complete(ch) and not GameState.claimed.has(ch["id"]):
			GameState.claimed[ch["id"]] = true
			var g := GameState.add_rewards(int(ch["reward_cr"]), int(ch["reward_sp"]))
			GameState.add_journal("제%d장 완료 · %s" % [ch["num"], ch["title"]], "보상 +%d CR, +%d SP" % [g.x, g.y])
			out.append(ch["id"])
	return out

static func quest_line() -> String:
	var ch := current_chapter()
	if ch.is_empty():
		return "모든 장 완수 — 설계자의 기록이 열렸습니다"
	var prog := ""
	var num: int = ch["num"]
	if num >= 2 and num <= 6:
		prog = " (코어 %d/%d)" % [GameState.core_count(), num - 1]
	return "[제%d장] %s%s\n%s" % [num, ch["title"], prog, ch["desc"]]
