class_name Shop
extends RefCounted
## Victor's workshop and the specimen analysis lab in Nova Terra.

const Items = preload("res://data/items.gd")
const Species = preload("res://data/species.gd")

static func price(id: String) -> Vector2i:
	var it := Items.by_id(id)
	var disc := float(GameState.role()["discount"])
	return Vector2i(int(round(int(it["cost_cr"]) * disc)), int(round(int(it["cost_sp"]) * disc)))

static func can_buy(id: String) -> bool:
	if Items.by_id(id).is_empty() or GameState.has_item(id):
		return false
	var p := price(id)
	return GameState.credits >= p.x and GameState.science >= p.y

static func buy(id: String) -> bool:
	if not can_buy(id):
		return false
	var p := price(id)
	GameState.credits -= p.x
	GameState.science -= p.y
	GameState.owned[id] = true
	GameState.add_journal("장비 구입: " + Items.by_id(id)["name"], Items.by_id(id)["desc"])
	GameState.changed.emit()
	Events.quest_changed.emit()
	GameState.save_game()
	return true

## Analyses every captured specimen. Returns how many were analysed.
static func analyze_all() -> int:
	var n := 0
	var total := Vector2i.ZERO
	for sid in GameState.captured:
		var sp := Species.by_id(sid)
		if sp.is_empty():
			continue
		var g := GameState.add_rewards(int(sp["value_cr"]), int(sp["value_sp"]) / 2)
		total += g
		GameState.discovered[sid] = true
		n += 1
	GameState.captured.clear()
	GameState.analyzed_count += n
	if n > 0:
		GameState.add_journal("표본 %d개 정밀 분석" % n, "보상 +%d CR, +%d SP. 생물 DNA에서 설계자의 반복 패턴이 확인되었다." % [total.x, total.y])
		Events.quest_changed.emit()
		GameState.save_game()
	return n
