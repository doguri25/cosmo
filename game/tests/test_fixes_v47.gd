extends "res://tests/test_case.gd"
## v4.7 B: the small problems the v4.6 final review left. The AI radar wears once a landing (not each
## map load), the field analyzer by the specimens it analyses, a use that wears out the shock legs or
## the warp drive still gets their effect, "권장 장비 없음" tells broken gear from gear not owned, two
## Korean texts, and the codex builds its cards over several frames. Found on the way: the shelter that
## wears the pod's shield extension out still covers the explorer for that hazard.

const Items = preload("res://data/items.gd")
const Regions = preload("res://data/regions.gd")
const Species = preload("res://data/species.gd")

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	GameState.reset()

## A planet world loaded headless (no loading screen), as a warp, a region flight, a cave exit or a
## continued game load it.
func _load(id: String, region: String = "main") -> Node:
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id, region)
	return w

func _drop(w: Node) -> void:
	w.queue_free()
	await tree.process_frame

# ------------------------------------------------------------------ B1 the radar
## B1: the radar wears 2 % when the explorer lands on a planet (arrives from another one), not when the
## same planet's map loads again: out of a cave, a flight to another region, a continued game.
func test_the_radar_wears_once_a_landing_not_each_map_load() -> void:
	GameState.set_item("exp_radar", 1)
	GameState.current_planet = "novaterra"
	var w = await _load("solaris")
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "landing on Solaris from Nova Terra: 2 %")
	await _drop(w)
	w = await _load("solaris")   # out of the cave: the main map again (cave_world keeps current_planet)
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "out of a cave: no landing")
	await _drop(w)
	var other: String = Regions.ids("solaris").filter(func(r): return r != "main")[0]
	w = await _load("solaris", other)   # a short flight to another region of the same planet
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "a region flight: no landing")
	await _drop(w)
	var saved: Dictionary = GameState.to_dict()   # a continued game: the save says where we stand
	GameState.from_dict(saved)
	w = await _load(GameState.current_planet, GameState.current_region)
	assert_near(GameState.durability("exp_radar"), 98.0, 0.0001, "a continued game: no landing")
	await _drop(w)
	w = await _load("aether")   # a warp to another planet: a landing
	assert_near(GameState.durability("exp_radar"), 96.0, 0.0001, "landing on Aether: 2 % again")
	await _drop(w)

# ------------------------------------------------------------------ B2 the field analyzer
## B2: the field analyzer wears 2 % (Lv1) for each specimen it analyses, as its card says; one analysis
## wears it for at most Shop.ANALYZER_WEAR_MAX specimens.
func test_the_analyzer_wears_by_the_specimens_up_to_a_cap() -> void:
	GameState.claimed["ch1_ready"] = true   # (owning gear finishes the first chapter: keep its reward out)
	GameState.set_item("field_analyzer", 1)
	GameState.captured = ["volt_mantis", "helio_lotus", "volt_mantis"]
	assert_eq(Shop.analyze_all(), 3, "three analysed")
	assert_near(GameState.durability("field_analyzer"), 94.0, 0.0001, "three specimens: 3 × 2 %")
	var cap: int = Shop.ANALYZER_WEAR_MAX
	assert_true(cap >= 5 and cap <= 20, "a cap of a few specimens (%d)" % cap)
	GameState.set_item("field_analyzer", 1)
	var many := []
	for i in cap + 5:
		many.append("volt_mantis")
	GameState.captured = many
	Shop.analyze_all()
	assert_near(GameState.durability("field_analyzer"), 100.0 - 2.0 * cap, 0.0001, "a big batch wears no more than the cap")
	var text: String = Items.by_id("field_analyzer")["wear_text"]
	assert_true(text.contains("표본") and text.contains("2%") and text.contains("%d%%" % (2 * cap)), "the card says per specimen and the cap: " + text)

# ------------------------------------------------------------------ B3 the use that wears gear out
## B3: the effect is read before the wear: the hard landing that wears the shock legs out is still
## cushioned by them.
func test_the_landing_that_breaks_the_shock_legs_is_still_cushioned() -> void:
	GameState.set_item("shock_legs", 1, 2.0)   # one landing (3 %) wears them out
	GameState.suit = 100.0
	var dmg := Player.hard_landing(25.0)
	assert_near(dmg, (25.0 - 17.0) * 3.0 * 0.85, 0.0001, "the Lv1 legs still take the landing that breaks them")
	assert_near(GameState.suit, 100.0 - dmg, 0.0001, "the suit takes only what the legs let through")
	assert_true(GameState.is_broken("shock_legs"), "and then they are broken")
	GameState.set_item("shock_legs", 1, 2.0)
	assert_near(Player.hard_landing(16.0), 0.0, 0.0001, "a landing the legs make safe is safe though it breaks them")
	assert_true(GameState.is_broken("shock_legs"), "broken after it")
	assert_near(Player.hard_landing(25.0), (25.0 - 15.0) * 3.0, 0.0001, "the next landing is a bare one")

## B3: the warp that wears the Mk.II drive out is still the drive's short warp (the warp scene keeps
## the time the drive gave when the explorer left).
func test_the_warp_that_breaks_the_drive_is_still_short() -> void:
	GameState.set_item("warp_mk2", 5, 3.0)   # one warp (5 % × 0.7 at Lv5) wears it out
	var short_warp: float = Travel.WARP_TIME * float(Items.by_id("warp_mk2")["levels"][4])
	assert_true(Travel.go(tree, "aether"), "the warp starts")
	SceneCover.drop(tree)   # (the test runner keeps its own scene)
	assert_true(GameState.is_broken("warp_mk2"), "the warp wore the drive out")
	var w = load("res://scenes/warp.tscn").instantiate()
	w.change_scene = false
	tree.root.add_child(w)
	w.set_process(false)
	assert_near(w.duration(), short_warp, 0.0001, "this warp still takes the Lv5 drive's time")
	w.queue_free()
	await tree.process_frame
	var w2 = load("res://scenes/warp.tscn").instantiate()   # the next warp: the broken drive
	w2.change_scene = false
	tree.root.add_child(w2)
	w2.set_process(false)
	assert_near(w2.duration(), Travel.WARP_TIME, 0.0001, "the next warp is a bare one")
	w2.queue_free()
	await tree.process_frame
	for m in ["warp_target", "warp_region", "warp_time"]:
		if tree.has_meta(m):
			tree.remove_meta(m)

# ------------------------------------------------------------------ B4 recommended gear
## The labels of the warp tab's card for a planet (v4.8: unfolded first, only the chosen card shows them).
func _warp_card_texts(term, pid: String) -> Array:
	var card: Node = term._content.find_child("warp_" + pid, true, false)
	if card == null:
		return []
	card.set_open(true)
	return card.find_children("*", "Label", true, false).map(func(l): return l.text)

## B4: the warp tab's "권장 장비 없음" counts a broken recommended item as missing, and says it is broken
## rather than not owned.
func test_recommended_gear_counts_broken_gear_as_missing() -> void:
	var Planets = load("res://data/planets.gd")
	var pid := ""
	for id in Planets.ORDER:
		if Planets.ALL[id]["recommended"].size() >= 2:
			pid = id
			break
	assert_true(pid != "", "a planet that recommends two items or more")
	var rec: Array = Planets.ALL[pid]["recommended"]
	var broken_name: String = Items.by_id(rec[0])["name"]
	var missing_name: String = Items.by_id(rec[1])["name"]
	GameState.current_planet = "novaterra"
	GameState.set_item(rec[0], 3, 0.0)   # owned, broken
	for i in range(2, rec.size()):
		GameState.set_item(rec[i], 1)     # owned, working
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("warp")
	var texts := _warp_card_texts(term, pid)
	assert_true(not texts.is_empty(), "the warp tab has %s's card" % pid)
	assert_true(texts.has("권장 장비 없음: " + missing_name), "the item not owned is missing: %s" % [texts])
	assert_true(texts.has("권장 장비 고장: " + broken_name), "the broken item is named as broken: %s" % [texts])
	GameState.set_item(rec[0], 3)   # repaired
	term.show_tab("warp")
	texts = _warp_card_texts(term, pid)
	assert_false(texts.any(func(t): return String(t).begins_with("권장 장비 고장")), "a working item is not broken: %s" % [texts])
	assert_true(texts.has("권장 장비 없음: " + missing_name), "the missing one still is")
	term.queue_free()

# ------------------------------------------------------------------ B5 Korean texts
## B5: the nano mend's effect says what it does in plain Korean (the suit is a % on the HUD), and a
## whole item's repair row says it needs no repair (not "there is no place to repair").
func test_nano_mend_and_repair_texts_read_naturally() -> void:
	assert_eq(Items.effect_text("nano_mend", 1), "슈트를 초당 0.2%씩 회복", "Lv1")
	assert_eq(Items.effect_text("nano_mend", 5), "슈트를 초당 0.9%씩 회복", "Lv5")
	assert_eq(Items.by_id("nano_mend")["wear_text"], "슈트를 5% 회복할 때마다 1%", "its wear")
	GameState.current_planet = "novaterra"
	GameState.current_region = "main"
	GameState.claimed["ch1_ready"] = true
	GameState.set_item("nano_mend", 2)
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("shop")
	var card: Node = term.find_child("item_nano_mend", true, false)
	var texts := []
	for l in card.find_children("*", "Label", true, false):
		texts.append(l.text)
	assert_true(texts.has("수리할 필요가 없어요"), "a whole item: no repair needed: %s" % [texts])
	assert_false(texts.any(func(t): return String(t).contains("수리할 곳")), "no 'place to repair'")
	assert_true(texts.has("현재 · 슈트를 초당 0.35%씩 회복"), "the card's effect line: %s" % [texts])
	term.queue_free()

# ------------------------------------------------------------------ B6 the codex over frames
## v4.8: the codex is one list a planet; these tests open them all, so it is as long as it was.
func _open_codex(term) -> void:
	for pid in load("res://data/planets.gd").ORDER:
		term._codex_unfolded[pid] = true
	term.open("codex")

## The species cards built so far, in reading order.
func _codex_cards(term) -> Array:
	var out := []
	for f in term._codex_folds.values():
		if is_instance_valid(f):
			for g in f.body.get_children():
				out.append_array(g.get_children())
	return out

## The names in reading order: this planet's first, then planet by planet.
func _codex_order() -> Array:
	var order: Array = load("res://data/planets.gd").ORDER.duplicate()
	order.erase(GameState.current_planet)
	order.push_front(GameState.current_planet)
	var out := []
	for pid in order:
		out.append_array(Species.codex().filter(func(s): return s["planet"] == pid).map(func(s): return String(s["name"])))
	return out

func _content_texts(term) -> Array:
	var out := []
	for l in term._content.find_children("*", "Label", true, false):
		out.append(l.text)
	return out

## B6: opening the codex builds at most CODEX_FIRST cards on that frame (the top of the list: what the
## screen shows) and the rest CODEX_PER_FRAME a frame after it, in reading order; the page around the
## cards (the count, the hazard notes) is built at once (v4.7.1: the notes are shown once the last card is
## in, test_the_codex_notes_wait_for_the_cards), and the scrolled page grows to the whole list.
func test_the_codex_builds_its_cards_over_frames() -> void:
	var codex := Species.codex()
	for s in codex:
		GameState.discovered[s["id"]] = true   # every card names its species
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	var first: int = term.CODEX_FIRST
	var step: int = term.CODEX_PER_FRAME
	assert_true(first >= 12 and first * 4 <= codex.size(), "a first frame of a screenful or two, well under all %d (%d)" % [codex.size(), first])
	assert_true(step >= 1 and step <= first, "a few a frame after (%d)" % step)
	_open_codex(term)
	assert_eq(_codex_cards(term).size(), first, "the frame the codex opens builds the first %d cards" % first)
	var texts := _content_texts(term)
	assert_true(texts.has("생물 도감 · 발견 %d/%d" % [codex.size(), codex.size()]), "the count is there at once")
	assert_true(texts.any(func(t): return t.begins_with("위험 도감 · 과학 노트")), "the hazard notes are there at once")
	await tree.process_frame
	var h0: float = term._content.get_combined_minimum_size().y
	var prev := _codex_cards(term).size()
	var frames := 0
	while _codex_cards(term).size() < codex.size() and frames < 300:
		await tree.process_frame
		frames += 1
		var n := _codex_cards(term).size()
		assert_true(n - prev <= step, "frame %d built %d cards (at most %d)" % [frames, n - prev, step])
		prev = n
	var cards := _codex_cards(term)
	assert_eq(cards.size(), codex.size(), "every species gets its card (%d frames)" % frames)
	var names := _codex_order()
	for i in codex.size():
		var l := cards[i].find_children("*", "Label", true, false)[0] as Label
		if l.text != names[i]:
			assert_eq(l.text, names[i], "card %d in reading order" % i)
			break
	for i in [0, first, codex.size() - 1]:   # a finger on a late card scrolls the page too (v4.5.2 rule)
		assert_eq((cards[i] as Control).mouse_filter, Control.MOUSE_FILTER_PASS, "card %d passes the drag to the scroll" % i)
	await tree.process_frame
	assert_true(term._content.get_combined_minimum_size().y > h0 * 3.0, "the page grows to the whole list (%.0f → %.0f px)" % [h0, term._content.get_combined_minimum_size().y])
	assert_false(term.is_processing(), "nothing left to build: the terminal stops its frame work")
	term.queue_free()

## B6: a codex left before its cards are all built stops building them (another tab, or the terminal
## closed); opening it again starts over with the first cards at once.
func test_a_codex_left_mid_build_stops_building() -> void:
	var codex := Species.codex()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	var first: int = term.CODEX_FIRST
	_open_codex(term)
	term.show_tab("shop")
	for i in 5:
		await tree.process_frame
	assert_true(_codex_cards(term).is_empty() and term._content.find_children("hint", "Label", true, false).is_empty(), "the shop page has no codex cards")
	term.open("codex")
	await tree.process_frame
	term.close_terminal()
	var n := _codex_cards(term).size()
	for i in 5:
		await tree.process_frame
	assert_eq(_codex_cards(term).size(), n, "a closed terminal builds nothing")
	term.open("codex")
	assert_eq(_codex_cards(term).size(), first, "opened again: the first cards at once")
	var frames := 0
	while _codex_cards(term).size() < codex.size() and frames < 300:
		await tree.process_frame
		frames += 1
	assert_eq(_codex_cards(term).size(), codex.size(), "and the rest after")
	term.queue_free()

# ------------------------------------------------------------------ found on the way
## Found with B3: taking shelter in the pod's extended shield during a hazard wears the extension 4 %
## (once a hazard). When that wear broke it, the shield shrank to the pod's own 8 m on the next frame
## and the explorer, still where the shelter was taken, stood in the hazard. Now the shelter that wears
## the extension out covers the explorer until that hazard is over; the next hazard finds it broken.
func test_the_shelter_that_breaks_the_pod_shield_still_covers_that_hazard() -> void:
	GameState.set_item("pod_shield", 1, 3.0)   # one shelter (4 %) wears it out
	var w = await _load("solaris")
	var hd: HazardDirector = null
	for c in w.get_children():
		if c is HazardDirector:
			hd = c
	assert_true(hd != null, "Solaris has its hazards")
	hd.set_process(false)
	var ring: Vector3 = w.pod_position() + Vector3(9.0, 0, 0)   # beyond the pod's 8 m, inside Lv1's 10 m
	w.player.global_position = Vector3(ring.x, w.hf.height_at(ring.x, ring.z) + 1.0, ring.z)
	var pos: Vector3 = w.player.global_position
	assert_true(w.in_pod_ring(pos), "in the ring the extension adds")
	var flare: HazardEvent = hd.event("solar_flare")
	flare.force_active()
	hd._process(0.1)
	assert_true(GameState.is_broken("pod_shield"), "this shelter wore the extension out")
	hd._process(0.1)
	assert_true(w.player_shelter_at(pos), "still sheltered through the hazard it was taken for")
	flare.state = HazardEvent.IDLE
	hd._process(0.1)
	assert_false(w.player_shelter_at(pos), "after it: the pod's own 8 m")
	flare.force_active()
	hd._process(0.1)
	assert_false(w.player_shelter_at(pos), "the next hazard finds it broken")
	await _drop(w)
