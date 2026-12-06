class_name Shop
extends RefCounted
## Victor's workshop and the specimen analysis lab in Nova Terra. v4.6 §I: gear is bought at Lv1,
## upgraded one level at a time and repaired here; consumables are bought here and used anywhere.
## The mechanic's discount applies to every price: buying, upgrading, repairing and supplies.

const Items = preload("res://data/items.gd")
const Species = preload("res://data/species.gd")

## The workshop is open on Nova Terra's main map, outside its caves.
static func at_hub() -> bool:
	if GameState.current_planet != "novaterra" or GameState.current_region != "main":
		return false
	var ml := Engine.get_main_loop()
	var sc: Node = ml.current_scene if ml is SceneTree else null
	return sc == null or not sc.has_method("in_cave") or not sc.in_cave()

static func _discounted(v: Vector2i) -> Vector2i:
	var disc := float(GameState.role()["discount"])
	return Vector2i(int(round(v.x * disc)), int(round(v.y * disc)))

static func _afford(p: Vector2i) -> bool:
	return GameState.credits >= p.x and GameState.science >= p.y

static func _pay(p: Vector2i) -> void:
	GameState.credits -= p.x
	GameState.science -= p.y

## The price of buying (gear: Lv1; a consumable: one).
static func price(id: String) -> Vector2i:
	if Items.is_consumable(id):
		var c := Items.consumable(id)
		return _discounted(Vector2i(int(c["cost_cr"]), int(c["cost_sp"])))
	return _discounted(Items.level_cost(id, 1))

static func can_buy(id: String) -> bool:
	if not at_hub():
		return false
	if Items.is_consumable(id):
		if int(GameState.consumables.get(id, 0)) >= Items.CONSUMABLE_MAX:
			return false
	elif Items.by_id(id).is_empty() or GameState.has_item(id):
		return false
	return _afford(price(id))

static func buy(id: String) -> bool:
	if not can_buy(id):
		return false
	_pay(price(id))
	if Items.is_consumable(id):
		GameState.consumables[id] = int(GameState.consumables.get(id, 0)) + 1
		GameState.changed.emit()
		GameState.save_game()
		return true
	GameState.set_item(id, 1)
	GameState.add_journal("장비 구입: " + Items.by_id(id)["name"], Items.by_id(id)["desc"])
	GameState.changed.emit()
	Events.quest_changed.emit()
	GameState.save_game()
	return true

## The price of the next level (ZERO when not owned or at Lv5).
static func upgrade_price(id: String) -> Vector2i:
	var lv := GameState.item_level(id)
	if lv < 1 or lv >= Items.LEVEL_MAX:
		return Vector2i.ZERO
	return _discounted(Items.level_cost(id, lv + 1))

static func can_upgrade(id: String) -> bool:
	var lv := GameState.item_level(id)
	return at_hub() and lv >= 1 and lv < Items.LEVEL_MAX and _afford(upgrade_price(id))

## One level up; the durability stays what it was.
static func upgrade(id: String) -> bool:
	if not can_upgrade(id):
		return false
	_pay(upgrade_price(id))
	var lv := GameState.item_level(id) + 1
	GameState.items[id]["lv"] = lv
	GameState.add_journal("장비 강화: %s Lv%d" % [Items.by_id(id)["name"], lv], Items.effect_text(id, lv))
	GameState.changed.emit()
	GameState.save_game()
	return true

## Repair: (missing %) × (money spent up to the current level) × Items.REPAIR_RATE — a broken item
## costs 30 % of what it cost so far. ZERO when not owned or whole.
static func repair_price(id: String) -> Vector2i:
	if not GameState.has_item(id):
		return Vector2i.ZERO
	var missing := 100.0 - GameState.durability(id)
	if missing <= 0.0:
		return Vector2i.ZERO
	var s := Items.spent(id, GameState.item_level(id))
	var disc := float(GameState.role()["discount"])
	return Vector2i(int(round(missing * s.x * Items.REPAIR_RATE * disc)), int(round(missing * s.y * Items.REPAIR_RATE * disc)))

static func can_repair(id: String) -> bool:
	return at_hub() and GameState.has_item(id) and GameState.durability(id) < 100.0 and _afford(repair_price(id))

static func repair(id: String) -> bool:
	if not can_repair(id):
		return false
	_pay(repair_price(id))
	GameState.items[id]["dur"] = 100.0
	GameState.changed.emit()
	GameState.save_game()
	return true

## Whether using a consumable would do something now (one in the bag and something to mend or fill).
static func can_use(id: String) -> bool:
	if int(GameState.consumables.get(id, 0)) <= 0 or GameState.dead:
		return false
	match id:
		"repair_kit":
			for gid in GameState.items:
				if GameState.durability(gid) < 100.0:
					return true
			return false
		"o2_capsule": return GameState.oxygen < 100.0
		"suit_patch": return GameState.suit < 100.0
	return false

## The gear item a repair kit mends: the most worn (the lowest durability; of equals, the higher level).
static func most_worn() -> String:
	var best := ""
	for gid in GameState.items:
		var d := GameState.durability(gid)
		if d >= 100.0:
			continue
		if best == "" or d < GameState.durability(best) or (d == GameState.durability(best) and GameState.item_level(gid) > GameState.item_level(best)):
			best = gid
	return best

## Uses one consumable, anywhere: the repair kit mends the most worn gear item by 50 % ÷ its level, the O₂ capsule gives
## 40 oxygen, the suit patch 30 suit. A use with nothing to do is refused and keeps the item.
static func use_consumable(id: String) -> bool:
	if not can_use(id):
		return false
	match id:
		"repair_kit":
			var gid := most_worn()
			GameState.items[gid]["dur"] = minf(100.0, GameState.durability(gid) + Items.kit_amount(GameState.item_level(gid)))
		"o2_capsule":
			GameState.refill(40.0, 0.0)
		"suit_patch":
			GameState.refill(0.0, 30.0)
	var left := int(GameState.consumables[id]) - 1
	if left > 0:
		GameState.consumables[id] = left
	else:
		GameState.consumables.erase(id)
	GameState.changed.emit()
	return true

## v4.7 B2: one analysis wears the field analyzer for this many specimens at most (Lv1: 2 % each, so at
## most 20 %) — a hoard brought in at once does not break a fresh analyzer.
const ANALYZER_WEAR_MAX := 10

## Analyses every captured specimen. Returns how many were analysed. The field analyzer adds its
## share to every specimen's reward (read first: the batch that wears it out still gets it), then wears
## by the specimens analysed, up to ANALYZER_WEAR_MAX.
static func analyze_all() -> int:
	var n := 0
	var total := Vector2i.ZERO
	var boost := GameState.gear("field_analyzer")
	for sid in GameState.captured:
		var sp := Species.by_id(sid)
		if sp.is_empty():
			continue
		var g := GameState.add_rewards(int(round(int(sp["value_cr"]) * boost)), int(round(int(sp["value_sp"]) / 2 * boost)))
		total += g
		GameState.discovered[sid] = true
		n += 1
	GameState.captured.clear()
	GameState.analyzed_count += n
	if n > 0:
		GameState.wear("field_analyzer", float(mini(n, ANALYZER_WEAR_MAX)))
		GameState.add_journal("표본 %d개 정밀 분석" % n, "보상 +%d CR, +%d SP. 생물 DNA에서 설계자의 반복 패턴이 확인되었다." % [total.x, total.y])
		Events.quest_changed.emit()
		GameState.save_game()
	return n
