extends "res://tests/test_case.gd"
## v4.6 §I: gear with levels (Lv1–Lv5), seven new kinds, three consumables, higher prices, wear and
## repair. Every gear item is bought at Lv1 and upgraded for money; its effect follows a five-value
## table; it wears with use and stops working at 0 % (broken) until it is repaired.

const Items = preload("res://data/items.gd")
const GameStateScript = preload("res://autoload/game_state.gd")

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

## The spec's level tables (§I), exactly.
const LEVELS := {
	"o2_tank_2": [0.9, 0.8, 0.7, 0.6, 0.55],
	"quantum_scan": [1.15, 1.3, 1.45, 1.6, 1.75],
	"stasis_amp": [1.15, 1.3, 1.45, 1.6, 1.75],
	"plasma_core": [1.25, 1.5, 1.75, 2.0, 2.3],
	"jet_boots": [1.08, 1.15, 1.22, 1.3, 1.35],
	"heat_coat": [0.8, 0.65, 0.5, 0.35, 0.28],
	"cold_heater": [0.8, 0.65, 0.5, 0.35, 0.28],
	"rad_shield": [0.8, 0.65, 0.5, 0.35, 0.28],
	"acid_seal": [0.8, 0.65, 0.5, 0.35, 0.28],
	"gas_filter": [0.8, 0.65, 0.5, 0.35, 0.28],
	"insulated_suit": [0.8, 0.65, 0.5, 0.35, 0.28],
	"pod_shield": [10.0, 12.0, 14.0, 16.0, 18.0],
	"rocket_suit": [0.6, 0.75, 0.9, 1.0, 1.15],
	"warp_mk2": [0.9, 0.8, 0.7, 0.6, 0.55],
	"exp_radar": [1.25, 1.5, 1.75, 2.0, 2.25],
	"armor_plate": [0.94, 0.88, 0.82, 0.76, 0.7],
	"nano_mend": [0.2, 0.35, 0.5, 0.7, 0.9],
	"shock_legs": [17.0, 19.0, 21.0, 23.0, 26.0],
	"dive_kit": [0.9, 0.8, 0.7, 0.6, 0.5],
	"scan_lens": [33.0, 36.0, 39.0, 42.0, 45.0],
	"capture_coil": [18.0, 20.0, 22.0, 24.0, 26.0],
	"field_analyzer": [1.05, 1.1, 1.15, 1.2, 1.25],
}
const SUB_LEVELS := {
	"jet_boots:jump": [1.06, 1.12, 1.18, 1.25, 1.3],
	"shock_legs:fall": [0.85, 0.7, 0.55, 0.4, 0.3],
	"dive_kit:swim": [1.05, 1.1, 1.15, 1.2, 1.25],
}
## What each item does without it (not owned, or broken).
const NONE := {
	"o2_tank_2": 1.0, "quantum_scan": 1.0, "stasis_amp": 1.0, "plasma_core": 1.0, "jet_boots": 1.0,
	"heat_coat": 1.0, "pod_shield": 8.0, "rocket_suit": 0.0, "warp_mk2": 1.0, "exp_radar": 1.0,
	"armor_plate": 1.0, "nano_mend": 0.0, "shock_legs": 15.0, "dive_kit": 1.0, "scan_lens": 30.0,
	"capture_coil": 16.0, "field_analyzer": 1.0,
}
## The v4.5 one-shot prices (CR, SP): Lv1 is about 1.8 × these, rounded to 10.
const OLD_PRICE := {
	"o2_tank_2": [300, 0], "quantum_scan": [280, 120], "stasis_amp": [350, 100], "plasma_core": [400, 120],
	"jet_boots": [450, 140], "heat_coat": [380, 120], "cold_heater": [380, 120], "rad_shield": [420, 160],
	"acid_seal": [360, 110], "gas_filter": [340, 100], "insulated_suit": [320, 100], "pod_shield": [300, 80],
	"rocket_suit": [520, 180], "warp_mk2": [420, 150], "exp_radar": [380, 220],
}
## Per-use wear (% at Lv1) and the use it is counted in (spec §I wear table).
const WEAR := {
	"o2_tank_2": [1.0, 30.0], "quantum_scan": [2.0, 1.0], "scan_lens": [1.0, 1.0], "stasis_amp": [3.0, 1.0],
	"capture_coil": [2.0, 1.0], "plasma_core": [1.0, 3.0], "jet_boots": [1.0, 150.0], "heat_coat": [1.0, 2.0],
	"cold_heater": [1.0, 2.0], "rad_shield": [1.0, 2.0], "acid_seal": [1.0, 2.0], "gas_filter": [1.0, 2.0],
	"insulated_suit": [1.0, 2.0], "armor_plate": [1.0, 8.0], "nano_mend": [1.0, 5.0], "shock_legs": [3.0, 1.0],
	"dive_kit": [1.0, 20.0], "rocket_suit": [1.0, 2.0], "pod_shield": [4.0, 1.0], "warp_mk2": [5.0, 1.0],
	"exp_radar": [2.0, 1.0], "field_analyzer": [2.0, 1.0],
}

func _rich() -> void:
	GameState.credits = 100000
	GameState.science = 100000
	GameState.claimed["ch1_ready"] = true   # a purchase fires quest_changed: keep chapter rewards out of the sums

# ------------------------------------------------------------------ data
func test_gear_list_has_the_new_kinds_and_every_table() -> void:
	assert_eq(Items.SHOP.size(), 22, "15 old + 7 new gear")
	var ids := {}
	for it in Items.SHOP:
		ids[it["id"]] = true
		assert_eq((it["levels"] as Array).size(), Items.LEVEL_MAX, "%s: five levels" % it["id"])
		assert_true(it.has("none") and it.has("wear"), "%s: none value and wear" % it["id"])
		assert_false(String(it["name"]).is_empty() or String(it["desc"]).is_empty(), "%s: Korean name and text" % it["id"])
	for id in LEVELS:
		assert_true(ids.has(id), "gear " + id)
	assert_eq(ids.size(), LEVELS.size(), "no gear without a table")
	assert_eq(Items.CONSUMABLES.map(func(c): return c["id"]), ["repair_kit", "o2_capsule", "suit_patch"], "three consumables")

func test_level_tables_are_the_spec() -> void:
	for id in LEVELS:
		for lv in range(1, 6):
			assert_near(Items.value(id, lv), LEVELS[id][lv - 1], 0.0001, "%s Lv%d" % [id, lv])
	for key in SUB_LEVELS:
		var id: String = key.get_slice(":", 0)
		var part: String = key.get_slice(":", 1)
		for lv in range(1, 6):
			assert_near(Items.value(id, lv, part), SUB_LEVELS[key][lv - 1], 0.0001, "%s Lv%d" % [key, lv])
	for id in NONE:
		assert_near(Items.value(id, 0), NONE[id], 0.0001, "%s without it" % id)
	assert_near(Items.value("shock_legs", 0, "fall"), 1.0, 0.0001, "no fall cut without the legs")

func test_the_quantum_chip_no_longer_reaches_further() -> void:
	GameState.set_item("quantum_scan", 5)
	assert_near(ExplorerTools.new().range_of("scanner"), ExplorerTools.RANGE["scanner"], 0.001, "the chip is speed only")
	assert_near(Items.value("scan_lens", 0), ExplorerTools.RANGE["scanner"], 0.001, "the lens starts from the scanner's own range")
	assert_near(Items.value("capture_coil", 0), ExplorerTools.RANGE["capture"], 0.001, "the coil starts from the capture range")
	assert_near(Items.value("shock_legs", 0), Player.FALL_SAFE_SPEED, 0.001, "the legs start from the safe fall speed")

func test_effect_text_now_and_next() -> void:
	assert_eq(Items.effect_text("o2_tank_2", 1), "산소 소모 −10%", "Lv1")
	assert_eq(Items.effect_text("o2_tank_2", 5), "산소 소모 −45%", "Lv5")
	assert_eq(Items.effect_text("scan_lens", 3), "스캔 거리 39 m", "metres")
	assert_eq(Items.effect_text("plasma_core", 4), "레이저 위력 ×2", "a multiplier")
	assert_true(Items.effect_text("jet_boots", 4).contains("이동 +30%") and Items.effect_text("jet_boots", 4).contains("점프 ×1.25"), "two parts")
	for it in Items.SHOP:
		for lv in range(1, 6):
			assert_false(Items.effect_text(it["id"], lv).is_empty(), "%s Lv%d text" % [it["id"], lv])

# ------------------------------------------------------------------ prices
func test_lv1_prices_are_about_1_8_times_the_old_ones() -> void:
	for id in OLD_PRICE:
		var it := Items.by_id(id)
		assert_eq(int(it["cost_cr"]), int(snappedf(OLD_PRICE[id][0] * 1.8, 10.0)), "%s CR" % id)
		assert_eq(int(it["cost_sp"]), int(snappedf(OLD_PRICE[id][1] * 1.8, 10.0)), "%s SP" % id)
	for it in Items.SHOP:
		if not OLD_PRICE.has(it["id"]):
			assert_true(int(it["cost_cr"]) >= 540 and int(it["cost_cr"]) <= 940, "%s Lv1 in the old gear's range" % it["id"])
			assert_eq(int(it["cost_cr"]) % 10, 0, "%s rounded to 10" % it["id"])
	assert_eq([Items.consumable("repair_kit")["cost_cr"], Items.consumable("o2_capsule")["cost_cr"], Items.consumable("suit_patch")["cost_cr"]], [220, 120, 140], "consumable prices")
	for c in Items.CONSUMABLES:
		assert_eq(int(c["cost_sp"]), 0, "%s costs no SP" % c["id"])

func test_buy_gives_lv1_and_upgrades_cost_more() -> void:
	_rich()
	assert_true(Shop.buy("heat_coat"), "bought")
	assert_eq(GameState.item_level("heat_coat"), 1, "a purchase is Lv1")
	assert_near(GameState.durability("heat_coat"), 100.0, 0.001, "new: 100 %")
	assert_eq(GameState.credits, 100000 - 680, "Lv1 price")
	assert_false(Shop.can_buy("heat_coat"), "bought once")
	var mult := [1.0, 1.6, 2.5, 4.0]
	for lv in range(2, 6):
		var cr0 := GameState.credits
		var sp0 := GameState.science
		var want := Vector2i(int(round(680 * mult[lv - 2])), int(round(220 * mult[lv - 2])))
		assert_eq(Shop.upgrade_price("heat_coat"), want, "price to Lv%d" % lv)
		assert_true(Shop.upgrade("heat_coat"), "upgrade to Lv%d" % lv)
		assert_eq(GameState.item_level("heat_coat"), lv, "now Lv%d" % lv)
		assert_eq(Vector2i(cr0 - GameState.credits, sp0 - GameState.science), want, "paid for Lv%d" % lv)
	assert_false(Shop.can_upgrade("heat_coat"), "Lv5 is the top")
	assert_false(Shop.upgrade("heat_coat"), "no Lv6")
	assert_eq(Items.spent("heat_coat", 5), Vector2i(6868, 2222), "Lv5 costs about 10 × Lv1 in all")

func test_cannot_buy_or_upgrade_without_funds_or_ownership() -> void:
	GameState.credits = 600
	GameState.science = 500
	assert_false(Shop.buy("heat_coat"), "too poor for 680 CR")
	assert_false(Shop.upgrade("gas_filter"), "cannot upgrade what is not owned")
	assert_eq(Shop.upgrade_price("gas_filter"), Vector2i.ZERO, "no upgrade price for what is not owned")
	GameState.credits = 700
	assert_true(Shop.buy("gas_filter"), "610 CR")
	assert_false(Shop.upgrade("gas_filter"), "too poor to upgrade")
	assert_eq(GameState.item_level("gas_filter"), 1, "still Lv1")

func test_mechanic_discount_on_buy_upgrade_repair_and_consumables() -> void:
	GameState.role_id = "engineer"
	_rich()
	assert_eq(Shop.price("heat_coat"), Vector2i(int(round(680 * 0.6)), int(round(220 * 0.6))), "buy −40 %")
	Shop.buy("heat_coat")
	assert_eq(Shop.upgrade_price("heat_coat"), Vector2i(int(round(680 * 0.6)), int(round(220 * 0.6))), "upgrade −40 %")
	GameState.items["heat_coat"]["dur"] = 50.0
	assert_eq(Shop.repair_price("heat_coat"), Vector2i(int(round(50 * 680 * 0.003 * 0.6)), int(round(50 * 220 * 0.003 * 0.6))), "repair −40 %")
	assert_eq(Shop.price("repair_kit"), Vector2i(int(round(220 * 0.6)), 0), "a repair kit −40 %")

func test_purchases_only_at_the_hub() -> void:
	_rich()
	GameState.current_planet = "aether"
	assert_false(Shop.at_hub(), "away from Nova Terra")
	assert_false(Shop.can_buy("heat_coat"), "no gear shop in the field")
	assert_false(Shop.buy("heat_coat"), "no buying in the field")
	assert_false(Shop.buy("repair_kit"), "no supplies bought in the field")
	GameState.current_planet = "novaterra"
	GameState.current_region = "main"
	assert_true(Shop.buy("heat_coat"), "at the hub")
	GameState.items["heat_coat"]["dur"] = 40.0
	GameState.current_planet = "aether"
	assert_false(Shop.upgrade("heat_coat"), "no upgrade in the field")
	assert_false(Shop.repair("heat_coat"), "no repair in the field")
	assert_near(GameState.durability("heat_coat"), 40.0, 0.001, "unchanged")

# ------------------------------------------------------------------ wear
func test_wear_per_use_and_level_factor() -> void:
	for id in WEAR:
		GameState.reset()
		GameState.set_item(id, 1)
		GameState.wear(id, WEAR[id][1])   # one counted use
		assert_near(GameState.durability(id), 100.0 - WEAR[id][0], 0.0001, "%s: Lv1 one use" % id)
		GameState.set_item(id, 5)
		GameState.wear(id, WEAR[id][1])
		assert_near(GameState.durability(id), 100.0 - WEAR[id][0] * 0.7, 0.0001, "%s: Lv5 wears 0.7 ×" % id)
	for lv in range(1, 6):
		assert_near(Items.wear_level_factor(lv), 1.0 - 0.075 * (lv - 1), 0.0001, "linear Lv%d" % lv)
	GameState.reset()
	GameState.role_id = "engineer"
	GameState.set_item("heat_coat", 1)
	GameState.wear("heat_coat", 2.0)
	assert_near(GameState.durability("heat_coat"), 100.0 - 0.75, 0.0001, "the mechanic wears gear 0.75 ×")
	GameState.wear("gas_filter", 100.0)
	assert_false(GameState.has_item("gas_filter"), "wearing what is not owned does nothing")

func test_low_notice_once_then_broken() -> void:
	var notes := []
	var cb := func(text, icon): notes.append([text, icon])
	Events.toast_icon.connect(cb)
	GameState.set_item("warp_mk2", 1)
	for i in 15:
		GameState.wear("warp_mk2", 1.0)   # 5 % a warp: 100 → 25
	assert_eq(notes.size(), 0, "no notice above 20 %")
	GameState.wear("warp_mk2", 1.0)   # 20
	GameState.wear("warp_mk2", 1.0)   # 15
	GameState.wear("warp_mk2", 1.0)   # 10
	assert_eq(notes.size(), 1, "one notice under 20 %")
	assert_true(String(notes[0][0]).contains("워프 드라이브") and notes[0][1] == Items.icon_path("warp_mk2"), "names the gear with its icon")
	assert_near(GameState.gear("warp_mk2"), 0.9, 0.0001, "still works at 10 %")
	GameState.wear("warp_mk2", 1.0)
	GameState.wear("warp_mk2", 1.0)
	assert_eq(notes.size(), 2, "a second notice when it breaks")
	assert_true(String(notes[1][0]).contains("고장"), "says broken")
	assert_true(GameState.is_broken("warp_mk2"), "broken at 0 %")
	assert_near(GameState.durability("warp_mk2"), 0.0, 0.0001, "never below 0")
	assert_true(GameState.has_item("warp_mk2"), "a broken item is still owned")
	assert_near(GameState.gear("warp_mk2"), 1.0, 0.0001, "its effect is off")
	GameState.wear("warp_mk2", 1.0)
	assert_eq(notes.size(), 2, "no more notices")
	Events.toast_icon.disconnect(cb)

func test_gear_value_per_level_and_off_when_broken() -> void:
	for id in LEVELS:
		assert_near(GameState.gear(id), NONE.get(id, 1.0), 0.0001, "%s not owned: none" % id)
		for lv in range(1, 6):
			GameState.set_item(id, lv)
			assert_near(GameState.gear(id), LEVELS[id][lv - 1], 0.0001, "%s Lv%d" % [id, lv])
		GameState.set_item(id, 5, 0.0)
		assert_near(GameState.gear(id), NONE.get(id, 1.0), 0.0001, "%s broken: none" % id)
	GameState.set_item("jet_boots", 3)
	assert_near(GameState.gear("jet_boots", "jump"), 1.18, 0.0001, "a second part")
	GameState.set_item("jet_boots", 3, 0.0)
	assert_near(GameState.gear("jet_boots", "jump"), 1.0, 0.0001, "off when broken")

# ------------------------------------------------------------------ repair
func test_repair_price_and_repair() -> void:
	_rich()
	GameState.set_item("heat_coat", 3, 50.0)
	# spent up to Lv3: 680 × (1 + 1.0 + 1.6) = 2448 CR, 220 × 3.6 = 792 SP
	assert_eq(Items.spent("heat_coat", 3), Vector2i(2448, 792), "spent to Lv3")
	assert_eq(Shop.repair_price("heat_coat"), Vector2i(int(round(50 * 2448 * 0.003)), int(round(50 * 792 * 0.003))), "missing % × spent × 0.003")
	GameState.set_item("heat_coat", 3, 0.0)
	assert_eq(Shop.repair_price("heat_coat"), Vector2i(int(round(2448 * 0.3)), int(round(792 * 0.3))), "broken: 30 % of the spent money")
	var cr0 := GameState.credits
	assert_true(Shop.repair("heat_coat"), "repaired")
	assert_near(GameState.durability("heat_coat"), 100.0, 0.0001, "as new")
	assert_eq(cr0 - GameState.credits, int(round(2448 * 0.3)), "paid")
	assert_false(GameState.is_broken("heat_coat"), "works again")
	assert_false(Shop.can_repair("heat_coat"), "nothing to repair at 100 %")
	assert_eq(Shop.repair_price("heat_coat"), Vector2i.ZERO, "no price at 100 %")
	GameState.set_item("heat_coat", 3, 10.0)
	GameState.credits = 5
	assert_false(Shop.repair("heat_coat"), "too poor to repair")

func test_a_repair_lifts_the_low_notice_again() -> void:
	_rich()
	var notes := []
	var cb := func(text, _icon): notes.append(text)
	Events.toast_icon.connect(cb)
	GameState.set_item("warp_mk2", 1, 22.0)
	GameState.wear("warp_mk2", 1.0)
	Shop.repair("warp_mk2")
	GameState.set_item("warp_mk2", 1, 22.0)
	GameState.wear("warp_mk2", 1.0)
	assert_eq(notes.size(), 2, "each fall under 20 % is told")
	Events.toast_icon.disconnect(cb)

# ------------------------------------------------------------------ consumables
func test_consumables_buy_at_the_hub_up_to_five() -> void:
	_rich()
	for i in 5:
		assert_true(Shop.buy("repair_kit"), "kit %d" % (i + 1))
	assert_eq(GameState.consumables.get("repair_kit", 0), 5, "five kits")
	assert_false(Shop.can_buy("repair_kit"), "the bag holds five")
	assert_false(Shop.buy("repair_kit"), "a sixth is refused")
	assert_eq(GameState.credits, 100000 - 5 * 220, "220 CR each")
	assert_true(Shop.buy("o2_capsule") and Shop.buy("suit_patch"), "the other two")
	assert_eq(GameState.credits, 100000 - 5 * 220 - 120 - 140, "120 + 140 CR")

func test_consumables_work_anywhere() -> void:
	GameState.consumables = {"repair_kit": 2, "o2_capsule": 1, "suit_patch": 1}
	GameState.current_planet = "pyro"
	GameState.set_item("heat_coat", 2, 30.0)
	GameState.set_item("jet_boots", 4, 0.0)
	GameState.set_item("o2_tank_2", 1, 80.0)
	assert_true(Shop.use_consumable("repair_kit"), "a kit in the field")
	assert_near(GameState.durability("jet_boots"), 12.5, 0.001, "the most worn item, +50 % ÷ Lv4")
	assert_false(GameState.is_broken("jet_boots"), "a broken one works again")
	assert_near(GameState.durability("heat_coat"), 30.0, 0.001, "one item a kit: the others as they were")
	assert_near(GameState.durability("o2_tank_2"), 80.0, 0.001, "one item a kit")
	assert_eq(GameState.consumables["repair_kit"], 1, "one used")
	GameState.set_item("o2_tank_2", 1, 10.0)
	assert_true(Shop.use_consumable("repair_kit"), "a second kit")
	assert_near(GameState.durability("o2_tank_2"), 60.0, 0.001, "now the most worn: +50 % at Lv1")
	assert_near(GameState.durability("jet_boots"), 12.5, 0.001, "not this time")
	GameState.oxygen = 30.0
	assert_true(Shop.use_consumable("o2_capsule"), "O₂ capsule")
	assert_near(GameState.oxygen, 70.0, 0.001, "+40 O₂")
	assert_false(GameState.consumables.has("o2_capsule"), "none left")
	assert_false(Shop.use_consumable("o2_capsule"), "none to use")
	GameState.suit = 90.0
	assert_true(Shop.use_consumable("suit_patch"), "a patch")
	assert_near(GameState.suit, 100.0, 0.001, "+30 suit, capped")

func test_a_consumable_with_nothing_to_do_is_kept() -> void:
	GameState.consumables = {"repair_kit": 1, "o2_capsule": 1, "suit_patch": 1}
	assert_false(Shop.use_consumable("o2_capsule"), "the air is full")
	assert_false(Shop.use_consumable("suit_patch"), "the suit is whole")
	assert_false(Shop.use_consumable("repair_kit"), "no gear to mend")
	GameState.set_item("heat_coat", 1)
	assert_false(Shop.use_consumable("repair_kit"), "all gear at 100 %")
	assert_eq(GameState.consumables, {"repair_kit": 1, "o2_capsule": 1, "suit_patch": 1}, "nothing spent")

# ------------------------------------------------------------------ save v4
func test_save_v4_round_trip() -> void:
	var a = GameStateScript.new()
	a.set_item("heat_coat", 3, 42.5)
	a.set_item("jet_boots", 5, 0.0)
	a.consumables = {"repair_kit": 2, "suit_patch": 5}
	var d: Dictionary = JSON.parse_string(JSON.stringify(a.to_dict()))
	assert_eq(int(d["version"]), 4, "save version 4")
	assert_true(d["items"] is Dictionary and d["consumables"] is Dictionary, "items and consumables")
	var b = GameStateScript.new()
	b.from_dict(d)
	assert_eq(b.item_level("heat_coat"), 3, "level kept")
	assert_true(b.durability("heat_coat") >= 42.5 and b.durability("heat_coat") <= 43.0, "durability kept (%.2f)" % b.durability("heat_coat"))
	assert_true(b.is_broken("jet_boots") and b.item_level("jet_boots") == 5, "a broken Lv5 stays broken")
	assert_eq(b.consumables, {"repair_kit": 2, "suit_patch": 5}, "consumables kept")
	a.free(); b.free()

func test_a_v3_save_gets_lv3_gear_at_full_durability() -> void:
	var s = GameStateScript.new()
	s.from_dict({"version": 3, "owned": ["heat_coat", "o2_tank_2", "laser_sword"], "credits": 500})
	assert_eq(s.items.keys().size(), 2, "the unknown item dropped")
	for id in ["heat_coat", "o2_tank_2"]:
		assert_eq(s.item_level(id), 3, id + " → Lv3")
		assert_near(s.durability(id), 100.0, 0.001, id + " at 100 %")
	assert_eq(s.consumables, {}, "no consumables")
	s.free()

func test_odd_item_values_are_cleaned() -> void:
	var s = GameStateScript.new()
	s.from_dict({"version": 4, "items": {
		"heat_coat": {"lv": 9, "dur": -5}, "gas_filter": {"lv": 0, "dur": 250.0}, "laser_sword": {"lv": 2, "dur": 50},
		"acid_seal": "x", "rad_shield": {"lv": "3", "dur": 50}, "warp_mk2": {"lv": 2},
		"cold_heater": {"lv": 2, "dur": NAN}, "insulated_suit": {"lv": INF, "dur": 50}},
		"consumables": {"repair_kit": 99, "o2_capsule": -2, "nope": 3, "suit_patch": "x"}})
	assert_eq(s.item_level("heat_coat"), 5, "level 9 → 5")
	assert_near(s.durability("heat_coat"), 0.0, 0.001, "negative durability → 0")
	assert_eq(s.item_level("gas_filter"), 1, "level 0 → 1")
	assert_near(s.durability("gas_filter"), 100.0, 0.001, "durability over 100 → 100")
	assert_near(s.durability("warp_mk2"), 100.0, 0.001, "missing durability → 100")
	assert_near(s.durability("cold_heater"), 100.0, 0.001, "durability that is not a number → 100")
	for id in ["laser_sword", "acid_seal", "rad_shield", "insulated_suit"]:
		assert_false(s.has_item(id), id + " dropped")
	assert_eq(s.consumables, {"repair_kit": 5}, "counts cut to 0..5, unknown and bad ones dropped")
	s.from_dict({"version": 4, "items": ["heat_coat"], "consumables": "x"})
	assert_eq(s.items, {}, "items that are not a table: none")
	s.free()

func test_the_ready_chapter_reads_the_new_items() -> void:
	assert_eq(Progression.current_chapter()["id"], "ch1_ready", "starts at ch1")
	GameState.set_item("heat_coat", 1)
	assert_eq(Progression.check(), ["ch1_ready"], "one gear item finishes the ready chapter")

func test_a_story_gift_is_lv1_and_never_lowers_a_level() -> void:
	GameState.role_id = "commercial"
	GameState.start_story("commercial")
	Story.director._reward({"item": "gas_filter"})
	assert_eq(GameState.item_level("gas_filter"), 1, "a gift is Lv1")
	assert_near(GameState.durability("gas_filter"), 100.0, 0.001, "new")
	GameState.set_item("heat_coat", 4, 30.0)
	Story.director._reward({"item": "heat_coat"})
	assert_eq(GameState.item_level("heat_coat"), 4, "a gift of owned gear keeps its level")
	assert_eq(StoryCond.state_value("items", {}), GameState.items.keys(), "story conditions read the owned gear")


## Review (v4.6): the repair kit mends the most worn item by 50 % ÷ its level — a field fix worth about
## its price at any level, so the workshop's repair (priced by what the level cost) keeps its point.
func test_repair_kit_mends_less_on_a_higher_level() -> void:
	assert_eq([Items.kit_amount(1), Items.kit_amount(2), Items.kit_amount(4), Items.kit_amount(5)], [50.0, 25.0, 12.5, 10.0], "50 % ÷ Lv")
	var kit := Vector2i(Items.consumable("repair_kit")["cost_cr"], 0)
	for id in ["o2_tank_2", "rocket_suit", "warp_mk2"]:
		var mended := Items.spent(id, 5) * (Items.kit_amount(5) * Items.REPAIR_RATE)
		assert_true(float(mended.x) < kit.x * 2.0, "%s Lv5: a kit mends %d CR of workshop repair, near its %d CR" % [id, mended.x, kit.x])
	assert_true(Items.consumable("repair_kit")["desc"].contains("가장 많이 닳은"), "its card says which item it mends")

## Review (v4.6): a new game (any role) can buy a first gear item at the start — the first chapter and
## every role's first mission ask for one — and, but for the mechanic's discount, only one.
func test_a_new_game_can_buy_its_first_gear() -> void:
	for role in load("res://data/roles.gd").ALL:
		GameState.reset()
		GameState.role_id = role
		var can := Items.SHOP.filter(func(it): return Shop.can_buy(it["id"])).map(func(it): return it["id"])
		assert_true(can.size() >= 3, "%s: a choice of first gear (%s)" % [role, can])
		if role != "engineer":   # (the first chapter's reward may then buy more: that is earned)
			for id in can:
				var left := Vector2i(GameState.credits, GameState.science) - Shop.price(id)
				var second := Items.SHOP.filter(func(it): return it["id"] != id and Shop.price(it["id"]).x <= left.x and Shop.price(it["id"]).y <= left.y)
				assert_eq(second.size(), 0, "%s: the start money buys %s and no second item" % [role, id])
