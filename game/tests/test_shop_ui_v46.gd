extends "res://tests/test_case.gd"
## v4.6 §I step 4: the shop card of each gear item (Lv n/5, the effect now → next, a durability bar,
## buy / upgrade / repair with their prices, "고장" when broken) and the bag of consumables (구입 at the
## hub, 사용 anywhere). Off the hub only 사용 works. The page keeps the v4.5.2 finger-scroll rule.

const Items = preload("res://data/items.gd")

var term

func before_each(_t) -> void:
	GameState.reset()
	GameState.current_planet = "novaterra"
	GameState.current_region = "main"
	GameState.claimed["ch1_ready"] = true   # (owning gear finishes the first chapter: keep its reward out)
	GameState.credits = 20000
	GameState.science = 20000

func after_each(_t) -> void:
	if term != null and is_instance_valid(term):
		term.queue_free()
	term = null
	GameState.reset()

func _open() -> void:
	term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("shop")

func _card(id: String) -> Control:
	return term.find_child("item_" + id, true, false)

func _bag(id: String) -> Control:
	return term.find_child("bag_" + id, true, false)

func _btn(card: Node, nm: String) -> Button:
	return card.find_child(nm, true, false) as Button

## Every text the card shows (labels and buttons).
func _texts(card: Node) -> String:
	var out := []
	for l in card.find_children("*", "Label", true, false):
		if l.is_visible_in_tree():
			out.append(l.text)
	for b in card.find_children("*", "Button", true, false):
		out.append(b.text)
	return " | ".join(out).replace("\u00a0", " ")   # (v4.8: the number keeps its unit on the line)

func _cr(p: Vector2i) -> String:
	return "%d CR" % p.x

func _sp(p: Vector2i) -> String:
	return "%d SP" % p.y

## The card shows a price: its credits, and its science points when it costs any.
func _priced(t: String, p: Vector2i) -> bool:
	return t.contains(_cr(p)) and (p.y == 0 or t.contains(_sp(p)))

func test_every_gear_and_supply_has_a_card() -> void:
	_open()
	for it in Items.SHOP:
		assert_true(_card(it["id"]) != null, "a card for " + it["id"])
	for c in Items.CONSUMABLES:
		assert_true(_bag(c["id"]) != null, "a bag card for " + c["id"])

func test_a_new_gear_card_sells_lv1_at_its_price() -> void:
	_open()
	var c := _card("heat_coat")
	var t := _texts(c)
	var p := Shop.price("heat_coat")
	assert_true(p.y > 0 and _priced(t, p), "Lv1 price on the card: %s" % t)
	assert_true(t.contains(Items.effect_text("heat_coat", 1)), "what Lv1 does: %s" % t)
	assert_true(t.contains("Lv 0/5") or t.contains("미보유"), "not owned yet: %s" % t)
	var buy := _btn(c, "buy")
	assert_true(buy != null and not buy.disabled, "구입 open")
	assert_true(_btn(c, "upgrade") == null and _btn(c, "repair") == null, "nothing to upgrade or repair before buying")
	assert_true(c.find_child("durability", true, false) == null, "no durability bar before buying")
	buy.pressed.emit()
	assert_eq(GameState.item_level("heat_coat"), 1, "bought at Lv1")
	assert_eq(GameState.credits, 20000 - p.x, "paid its price")
	var c2 := _card("heat_coat")
	assert_true(_btn(c2, "upgrade") != null and _btn(c2, "buy") == null, "the page now shows the owned card")
	assert_true(_texts(c2).contains("Lv 1/5"), "Lv 1/5: %s" % _texts(c2))

func test_an_owned_card_shows_level_effects_durability_and_prices() -> void:
	GameState.set_item("o2_tank_2", 2, 63.0)
	_open()
	var c := _card("o2_tank_2")
	var t := _texts(c)
	assert_true(t.contains("Lv 2/5"), "level: %s" % t)
	assert_true(t.contains(Items.effect_text("o2_tank_2", 2)), "the effect now: %s" % t)
	assert_true(t.contains(Items.effect_text("o2_tank_2", 3)), "the effect at the next level: %s" % t)
	assert_true(t.contains("63%"), "durability in numbers: %s" % t)
	assert_false(t.contains("고장"), "not broken")
	var bar := c.find_child("durability", true, false) as ProgressBar
	assert_true(bar != null, "a durability bar")
	assert_near(bar.value, 63.0, 0.01, "the bar shows the durability")
	assert_eq(bar.mouse_filter, Control.MOUSE_FILTER_IGNORE, "a bar does not take a finger")
	var up_p := Shop.upgrade_price("o2_tank_2")
	var rp_p := Shop.repair_price("o2_tank_2")
	assert_true(_priced(t, up_p), "the upgrade price: %s" % t)
	assert_true(_priced(t, rp_p), "the repair price: %s" % t)
	var up := _btn(c, "upgrade")
	assert_true(up != null and not up.disabled, "강화 open")
	up.pressed.emit()
	assert_eq(GameState.item_level("o2_tank_2"), 3, "upgraded one level")
	assert_eq(GameState.credits, 20000 - up_p.x, "paid the upgrade")
	var c2 := _card("o2_tank_2")
	assert_true(_texts(c2).contains("Lv 3/5"), "the card follows: %s" % _texts(c2))
	var cr := GameState.credits
	var rp2 := Shop.repair_price("o2_tank_2")
	var rb := _btn(c2, "repair")
	assert_true(rb != null and not rb.disabled, "수리 open")
	rb.pressed.emit()
	assert_near(GameState.durability("o2_tank_2"), 100.0, 0.01, "repaired")
	assert_eq(GameState.credits, cr - rp2.x, "paid the repair")
	var rb2 := _btn(_card("o2_tank_2"), "repair")
	assert_true(rb2 == null or rb2.disabled, "nothing left to repair")

func test_a_broken_card_says_so_and_offers_repair() -> void:
	GameState.set_item("jet_boots", 3, 0.0)
	_open()
	var c := _card("jet_boots")
	var t := _texts(c)
	assert_true(t.contains("고장"), "고장 on the card: %s" % t)
	var bl := c.find_child("broken", true, false) as Label
	assert_true(bl != null and bl.text.contains("고장"), "a 고장 label")
	assert_near((c.find_child("durability", true, false) as ProgressBar).value, 0.0, 0.01, "an empty bar")
	var rb := _btn(c, "repair")
	assert_true(rb != null and not rb.disabled, "수리 open for a broken item")
	rb.pressed.emit()
	assert_false(GameState.is_broken("jet_boots"), "repaired")
	assert_true(_card("jet_boots").find_child("broken", true, false) == null, "고장 gone after the repair")

func test_a_max_level_card_has_no_upgrade() -> void:
	GameState.set_item("scan_lens", 5, 100.0)
	_open()
	var c := _card("scan_lens")
	var t := _texts(c)
	assert_true(t.contains("Lv 5/5"), "level: %s" % t)
	assert_true(t.contains(Items.effect_text("scan_lens", 5)), "the effect: %s" % t)
	assert_true(t.contains("최대"), "says it is at the top: %s" % t)
	var up := _btn(c, "upgrade")
	assert_true(up == null or up.disabled, "no upgrade past Lv5")
	var rb := _btn(c, "repair")
	assert_true(rb == null or rb.disabled, "nothing to repair at 100%")

func test_unaffordable_actions_are_shut() -> void:
	GameState.set_item("rad_shield", 2, 50.0)
	GameState.credits = 0
	GameState.science = 0
	_open()
	var c := _card("rad_shield")
	assert_true(_btn(c, "upgrade").disabled, "no money, no upgrade")
	assert_true(_btn(c, "repair").disabled, "no money, no repair")
	assert_true(_btn(_card("heat_coat"), "buy").disabled, "no money, no purchase")
	assert_true(_btn(_bag("repair_kit"), "buy").disabled, "no money, no supplies")

func test_off_the_hub_only_use_works() -> void:
	GameState.current_planet = "solaris"
	GameState.current_region = "main"
	GameState.set_item("heat_coat", 2, 40.0)
	GameState.consumables = {"repair_kit": 2, "o2_capsule": 1}
	GameState.oxygen = 50.0
	_open()
	term.find_child("catalogue", true, false).set_open(true)   # (v4.8: folded away from the hub)
	for b in term.find_children("*", "Button", true, false):
		if b.name in ["buy", "upgrade", "repair"]:
			assert_true(b.disabled, "%s shut off the hub (%s)" % [b.name, b.get_parent().get_parent().get_parent().name])
	assert_true(_texts(_card("heat_coat")).contains("40%"), "the card still shows the durability")
	assert_false(_btn(_bag("repair_kit"), "use").disabled, "a repair kit works anywhere")
	assert_false(_btn(_bag("o2_capsule"), "use").disabled, "an O2 capsule works anywhere")
	assert_true(_bag("suit_patch") == null, "no patch in the bag: v4.8 shows only what is there")
	_btn(_bag("repair_kit"), "use").pressed.emit()
	assert_near(GameState.durability("heat_coat"), 65.0, 0.01, "the kit mended the coat (+50 % ÷ Lv2)")
	assert_eq(int(GameState.consumables["repair_kit"]), 1, "one kit used")
	assert_true(_texts(_bag("repair_kit")).contains("1/5"), "the bag follows: %s" % _texts(_bag("repair_kit")))
	_btn(_bag("o2_capsule"), "use").pressed.emit()
	assert_near(GameState.oxygen, 90.0, 0.01, "the capsule gave 40 oxygen")
	assert_false(GameState.consumables.has("o2_capsule"), "the last capsule is gone")
	assert_true(_bag("o2_capsule") == null, "none left to use")

func test_the_bag_buys_up_to_five_at_the_hub() -> void:
	GameState.consumables = {"o2_capsule": 4}
	_open()
	var c := _bag("o2_capsule")
	var t := _texts(c)
	var p := Shop.price("o2_capsule")
	assert_true(t.contains("4/5"), "count in the bag: %s" % t)
	assert_true(t.contains(_cr(p)), "its price: %s" % t)
	assert_true(_btn(c, "use").disabled, "oxygen full: nothing to use it on")
	var buy := _btn(c, "buy")
	assert_false(buy.disabled, "구입 open")
	buy.pressed.emit()
	assert_eq(int(GameState.consumables["o2_capsule"]), 5, "bought one")
	assert_eq(GameState.credits, 20000 - p.x, "paid")
	var c2 := _bag("o2_capsule")
	assert_true(_texts(c2).contains("5/5"), "5/5: %s" % _texts(c2))
	assert_true(_btn(c2, "buy").disabled, "the bag holds five")

func test_a_reopened_page_shows_fresh_durability() -> void:
	GameState.set_item("dive_kit", 2, 80.0)
	_open()
	term.close_terminal()
	GameState.wear("dive_kit", 20.0 * 30.0)   # 30 % of wear: (1 % per 20 s) × 30 × the Lv2 factor
	var d := GameState.durability("dive_kit")
	assert_true(d < 80.0, "worn")
	term.open("shop")
	var bar := _card("dive_kit").find_child("durability", true, false) as ProgressBar
	assert_near(bar.value, d, 0.01, "the reopened page is not the old one")

func _stoppers(n: Node) -> Array:
	var out := []
	for sc in n.find_children("*", "ScrollContainer", true, false):
		for c in sc.find_children("*", "Control", true, false):
			if (c as Control).mouse_filter == Control.MOUSE_FILTER_STOP and not c is ScrollBar:
				out.append("%s (%s)" % [c.name, c.get_class()])
	return out

func test_the_full_shop_page_scrolls_and_fits() -> void:
	GameState.set_item("heat_coat", 2, 0.0)
	GameState.set_item("jet_boots", 5, 70.0)
	GameState.set_item("o2_tank_2", 1, 15.0)
	GameState.consumables = {"repair_kit": 3, "suit_patch": 1}
	GameState.suit = 40.0
	_open()
	for i in 2:
		await tree.process_frame
	var s := _stoppers(term)
	assert_true(s.is_empty(), "nothing in the scroll box stops a finger: %s" % [s.slice(0, 6)])
	var screen: float = term.get_viewport().get_visible_rect().size.x
	var need: float = term._frame.get_combined_minimum_size().x + 48.0
	assert_true(need <= screen, "the shop needs %.0f px of %.0f" % [need, screen])
	for c in term.find_children("*", "Label", true, false) + term.find_children("*", "Button", true, false):
		var fs: int = c.get_theme_font_size("font_size")
		assert_true(fs >= 16, "'%s' font %d >= 16" % [str(c.get("text")).left(24), fs])
