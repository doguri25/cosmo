extends "res://tests/test_case.gd"
## v4.8 U5: the terminal opens on what is useful here, groups and folds its long lists, says why a
## button cannot be pressed, and can be read on a phone. (What the shop does: test_shop_ui_v46; the
## codex's cards over frames: test_fixes_v47; warps and regions: test_regions_v4.)

const P = preload("res://tests/ui_probe.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const TerminalScript = preload("res://scripts/ui/terminal.gd")
const Items = preload("res://data/items.gd")
const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const Species = preload("res://data/species.gd")
const LAPTOP := 9
const PAGES := ["shop", "codex", "mission", "planet", "warp", "academy"]

var _vp: SubViewport

func before_each(_t) -> void:
	GameState.reset()
	TerminalScript.last_tab = ""

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	GameState.reset()
	TerminalScript.last_tab = ""

## A terminal on the device, standing on `planet` (a new one each time: another planet is another world).
func _terminal(planet: String, d: Array = P.DEVICES[LAPTOP], pod: bool = true, region: String = "main") -> Variant:
	if is_instance_valid(_vp):
		_vp.free()
	GameState.current_planet = planet
	GameState.current_region = region
	GameState.visited[planet] = true
	_vp = P.screen(tree, d)
	var w := StubWorld.new()
	w.pod_near = pod
	_vp.add_child(w)
	var t = TerminalScript.new()
	t.world = w
	w.add_child(t)
	await P.frames(tree)
	return t

func _folds(t) -> Array:
	return t._content.get_children().filter(func(c): return c is UIKit.Fold)

func _named(t, nm: String) -> Node:
	return t._content.find_child(nm, true, false)

func _settle(t) -> void:   # every card of the open lists
	for i in 40:
		if t._codex_jobs.is_empty():
			break
		await tree.process_frame
	await P.frames(tree)

# ------------------------------------------------------------------ what it opens on
func test_it_opens_on_the_shop_at_nova_terra() -> void:
	var t = await _terminal("novaterra")
	t.open("")
	assert_eq(t.tab, "shop", "the workshop is here")
	t.choose_tab("codex")
	t.close_terminal()
	t.open("")
	assert_eq(t.tab, "shop", "every time")

func test_elsewhere_it_opens_on_the_mission_then_on_the_last_tab() -> void:
	var t = await _terminal("pyro")
	t.open("")
	assert_eq(t.tab, "mission", "the first time: what to do")
	(t._tab_buttons["codex"] as Button).pressed.emit()
	t.close_terminal()
	t.open("")
	assert_eq(t.tab, "codex", "then the tab last looked at")
	t = await _terminal("novaterra")
	t.open("")
	t.close_terminal()
	t = await _terminal("glacies")
	t.open("")
	assert_eq(t.tab, "codex", "also on the next planet; the shop that opened by itself is no choice")
	P.key(_vp, KEY_E)
	assert_eq(t.tab, "mission", "E: the next tab")
	t.close_terminal()
	t.open("")
	assert_eq(t.tab, "mission", "a tab picked with the keys counts too")

# ------------------------------------------------------------------ the codex
func test_the_codex_is_grouped_by_planet_with_this_one_open() -> void:
	var here: Array = Species.codex().filter(func(s): return s["planet"] == "pyro")
	for sp in here.slice(0, 3):
		GameState.discovered[sp["id"]] = true
	var found: int = here.filter(func(s): return GameState.discovered.has(s["id"])).size()
	var t = await _terminal("pyro")
	t.open("codex")
	var folds: Array = t._codex_folds.values()
	assert_eq(folds.size(), Planets.ORDER.size(), "a heading for every planet")
	assert_eq(_folds(t)[0].name, &"codex_pyro", "where we stand comes first")
	assert_true(t._codex_folds["pyro"].is_open(), "and is open")
	assert_eq(folds.filter(func(f): return f.is_open()).size(), 1, "the others are folded")
	assert_eq(t._codex_folds["glacies"].body.get_child_count(), 0, "a folded list has built nothing")
	assert_eq(t._codex_folds["pyro"].find_child("count", true, false).text, "발견 %d/%d" % [found, here.size()], "each heading counts its own")
	var bar: ProgressBar = t._codex_folds["pyro"].find_children("*", "ProgressBar", true, false)[0]
	assert_eq([int(bar.value), int(bar.max_value)], [found, here.size()], "with a bar")
	assert_true(P.texts(t).contains("생물 도감 · 발견 %d/%d" % [found, Species.codex().size()]), "and the whole codex on top")
	await _settle(t)
	assert_eq(t._codex_folds["pyro"].find_children("*", "GridContainer", true, false)[0].get_child_count(), here.size(), "all its species have a card")
	t._codex_folds["glacies"].header.pressed.emit()
	await _settle(t)
	assert_true(t._codex_folds["glacies"].find_children("*", "GridContainer", true, false)[0].get_child_count() > 0, "a heading opens its list")
	t.close_terminal()
	t.open("codex")
	assert_true(t._codex_folds["glacies"].is_open(), "and it stays open the next time")

func test_the_codex_filters_what_is_found() -> void:
	var pyro: Array = Species.codex().filter(func(s): return s["planet"] == "pyro")
	GameState.discovered[pyro[1]["id"]] = true
	var t = await _terminal("pyro")
	t.open("codex")
	var pick: UIKit.Segmented = _named(t, "filter")
	assert_eq(pick.buttons.values().map(func(b): return b.text), ["전체", "발견", "미발견"], "three choices")
	pick.buttons["known"].pressed.emit()
	await _settle(t)
	assert_eq(t._codex_folds.keys(), ["pyro"], "발견: only planets with something found")
	assert_eq(t._codex_folds["pyro"].find_children("*", "GridContainer", true, false)[0].get_child_count(), 1, "and only that")
	assert_true(P.texts(t).contains(pyro[1]["name"]), "by its name")
	_named(t, "filter").buttons["unknown"].pressed.emit()
	await _settle(t)
	assert_eq(t._codex_folds["pyro"].find_children("*", "GridContainer", true, false)[0].get_child_count(), pyro.size() - 1, "미발견: the rest")
	GameState.discovered.clear()
	t.codex_filter = "known"
	t.show_tab("codex")
	assert_true(P.texts(t).contains("스캐너로 생물을 비춰 보세요"), "nothing found yet: what to do")

func test_an_undiscovered_card_leads_with_where_to_look() -> void:
	var sp: Dictionary = Species.codex().filter(func(s): return s["planet"] == "pyro" and s.has("region"))[0]
	var t = await _terminal("pyro")
	t.open("codex")
	var g := GridContainer.new()
	t._content.add_child(g)
	var card: Control = t._codex_card(g, sp)
	var labels := card.find_children("*", "Label", true, false).map(func(l): return l.text)
	assert_eq(labels[0], sp["biome"], "the habitat comes first (%s)" % str(labels))
	assert_true("\n".join(labels).contains(Regions.name_of("pyro", String(sp["region"]).get_slice(":", 1))), "with the region")
	assert_false("\n".join(labels).contains("???"), "no wall of question marks")
	assert_false("\n".join(labels).contains(sp["name"]), "and the name stays for the scan")
	assert_false(P.texts(t).contains("???"), "nowhere on the page")

# ------------------------------------------------------------------ the shop
func test_away_from_the_hub_the_shop_is_the_bag() -> void:
	GameState.consumables = {"o2_capsule": 2}
	GameState.oxygen = 50.0
	var t = await _terminal("pyro")
	t.open("shop")
	assert_true(_named(t, "bag_o2_capsule") != null, "what is in the bag")
	assert_true(_named(t, "bag_repair_kit") == null, "and not what is not")
	var use: Button = _named(t, "bag_o2_capsule").find_child("use", true, false)
	assert_false(use.disabled, "it can be used here")
	assert_true(_named(t, "bag_o2_capsule").find_child("buy", true, false) == null, "and nothing is for sale here")
	var cat: UIKit.Fold = _named(t, "catalogue")
	assert_false(cat.is_open(), "the catalogue is folded")
	assert_true(P.texts(cat).contains("노바 테라에서 살 수 있어요"), "and says where: %s" % P.texts(cat))
	cat.header.pressed.emit()
	assert_true(cat.body.find_children("item_*", "", true, false).size() == Items.SHOP.size(), "opened, it lists all the gear")
	assert_true(cat.body.find_children("*", "Button", true, false).is_empty(), "with no dead buttons")

func test_the_shop_away_leads_home() -> void:
	var t = await _terminal("pyro")
	t.open("shop")
	var go: Button = _named(t, "go_home")
	assert_eq(go.text, "노바 테라로 워프", "the way to the shop")
	assert_false(go.disabled, "beside the pod it works")
	t = await _terminal("pyro", P.DEVICES[LAPTOP], false)
	t.open("shop")
	go = _named(t, "go_home")
	assert_true(go.disabled, "far from the pod it cannot")
	assert_true(P.texts(t).contains("탐사정 옆에서 할 수 있어요"), "and says why")

func test_a_button_that_cannot_be_pressed_says_why() -> void:
	GameState.credits = 100
	GameState.science = 0
	GameState.consumables = {}
	var t = await _terminal("novaterra")
	t.open("shop")
	var texts := {}
	for b in t._content.find_children("*", "Button", true, false):
		if b.disabled:
			texts[b.text] = true
	for w in texts:
		assert_true(RegEx.create_from_string("^\\d+ (CR|SP) 부족$|^가방에 없음$|^표본이 없어요$").search(w) != null, "\"%s\" is a reason" % w)
	var o2: Node = _named(t, "bag_o2_capsule")
	assert_eq(o2.find_child("buy", true, false).text, "20 CR 부족", "the missing sum")
	assert_eq(o2.find_child("use", true, false).text, "가방에 없음", "nothing to use")
	GameState.credits = 5000
	GameState.consumables = {"o2_capsule": Items.CONSUMABLE_MAX}
	GameState.oxygen = 100.0
	t.show_tab("shop")
	o2 = _named(t, "bag_o2_capsule")
	assert_eq(o2.find_child("buy", true, false).text, "가방이 가득 참", "a full bag")
	assert_eq(o2.find_child("use", true, false).text, "산소가 가득 참", "nothing to refill")

# ------------------------------------------------------------------ planets and warps
func _headings(t) -> Array:
	return t._content.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)

func test_the_warp_list_starts_with_the_planet_of_the_mission() -> void:
	GameState.set_item("heat_coat", 1)
	var t = await _terminal("novaterra")
	t.open("warp")
	var rec := Objective.planet()
	assert_true(rec != "" and rec != "novaterra", "the mission points at a planet (%s)" % rec)
	assert_eq(_folds(t)[0].name, StringName("warp_" + rec), "which comes first")
	assert_true(_folds(t)[0].is_open(), "unfolded")
	assert_true(_headings(t).has("추천 행성"), "and named so")
	var order := _folds(t).map(func(f): return String(f.name).trim_prefix("warp_"))
	assert_eq(order.size(), Planets.ORDER.size(), "every planet once")
	var at := -1
	for sector in Sectors.ORDER:
		var spots := Sectors.planets_in(sector).filter(func(p): return p != rec).map(func(p): return order.find(p))
		assert_true(spots.min() > at, "%s after the sector before it (%s)" % [sector, str(spots)])
		at = spots.max()
		assert_true(_headings(t).any(func(h): return h.begins_with(Sectors.name_of(sector))), "%s has its heading" % sector)

func test_only_the_chosen_warp_card_shows_its_regions() -> void:
	GameState.mode = "story"   # (in free exploration every sector is open)
	GameState.set_item("heat_coat", 1)
	var t = await _terminal("novaterra")
	t.open("warp")
	var chips := func() -> Array:
		return t._content.find_children("region_*", "Button", true, false).filter(func(b): return b.is_visible_in_tree())
	var rec := Objective.planet()
	assert_eq(chips.call().size(), Regions.list(rec).size(), "one planet's regions")
	assert_eq(_named(t, "warp").text, "%s 워프" % UIKit.to_word(Planets.ALL[rec]["name"]), "and one button that says where to")
	t._warp_cards["novaterra"].header.pressed.emit()
	await P.frames(tree)
	assert_eq(t._warp_cards.values().filter(func(f): return f.is_open()).size(), 1, "choosing another folds the first")
	assert_eq(chips.call().size(), Regions.list("novaterra").size(), "and shows its regions")
	var other: Button = chips.call().filter(func(b): return b.name == &"region_outskirts")[0]
	other.grab_focus()
	other.pressed.emit()
	await P.frames(tree)
	assert_eq(t.warp_region("novaterra"), "outskirts", "a region is chosen in place")
	assert_eq(_vp.gui_get_focus_owner().name, &"region_outskirts", "and the highlight stays on it")
	var last: String = Sectors.planets_in("lyra")[0]
	t._warp_cards[last].header.pressed.emit()
	await P.frames(tree)
	var b: Button = t._warp_cards[last].body.find_child("warp", true, false)
	assert_true(b.disabled, "a closed sector cannot be flown to")
	assert_true(P.texts(t._warp_cards[last]).contains("관문"), "and says what opens it")

func test_the_planet_tab_groups_the_planets_by_sector() -> void:
	GameState.set_item("heat_coat", 1)
	var t = await _terminal("novaterra")
	t.open("planet")
	assert_true(P.texts(t).contains(Planets.ALL["novaterra"]["name"]), "this planet first")
	var f: UIKit.Fold = _folds(t)[0]
	assert_false(f.is_open(), "the fourteen others wait behind one heading")
	f.header.pressed.emit()
	await P.frames(tree)
	var words: Array = f.body.find_children("*", "Label", true, false).map(func(l): return l.text)
	assert_eq(words, ["추천"] + Sectors.ORDER.map(func(s): return Sectors.name_of(s)), "the mission's planet, then the sectors")
	var first: Button = f.body.find_children("*", "Button", true, false)[0]
	assert_eq(first.text, Planets.ALL[Objective.planet()]["name"], "the recommended one on top")
	first.pressed.emit()
	assert_true(P.texts(t).contains(Planets.ALL[Objective.planet()]["type_label"]), "a planet picked is shown")

func test_places_take_the_right_particle() -> void:
	for pair in [["파이로", "파이로로"], ["노바 테라", "노바 테라로"], ["시장", "시장으로"], ["물", "물로"], ["", "로"]]:
		assert_eq(UIKit.to_word(pair[0]), pair[1], pair[0])

# ------------------------------------------------------------------ to read and to touch
func test_every_page_fits_every_device() -> void:
	GameState.set_item("heat_coat", 1)
	for d in P.DEVICES:
		for planet in ["novaterra", "pyro"]:
			var t = await _terminal(planet, d, planet == "novaterra")
			t.open("")
			for page in PAGES:
				t.show_tab(page)
				await P.frames(tree, 2)
				var tag := "%s, %s on %s" % [d[0], page, planet]
				assert_eq(P.bad_buttons(t, _vp), [], tag + ": buttons for a finger, on the screen")
				assert_eq(P.cut_texts(t, _vp), [], tag + ": no word cut")
				assert_eq(P.low_contrast(t), [], tag + ": words stand out from what is under them")
				if d[3]:
					assert_eq(P.small_texts(t._content, _vp, 13.0), [], tag + ": words of 13 CSS px or more")
					assert_eq(P.small_texts(t, _vp, 11.0), [], tag + ": names of the tabs of 11 or more")
			assert_true(t._content.get_parent().size.y >= _vp.size.y * 0.5, "%s: the content has the height (%.0f of %d)" % [d[0], t._content.get_parent().size.y, _vp.size.y])

func test_no_key_is_named_on_a_touch_screen() -> void:
	var t = await _terminal("pyro", P.DEVICES[0])
	t.open("")
	for page in PAGES:
		t.show_tab(page)
		for m in RegEx.create_from_string("(닫기|Q ·|·) ?[A-Z]\\b|Esc|Enter|\\([A-Z]\\)").search_all(P.texts(t)):
			assert_true(false, "%s names a key: %s" % [page, m.get_string()])
	t = await _terminal("pyro", P.DEVICES[LAPTOP])
	t.open("")
	assert_true(P.texts(t).contains("Esc 닫기"), "a computer shows its keys, in one line")

# A folding phone opened, a phone turned: the terminal takes the new shape and stays where it was.
func test_it_keeps_its_page_when_the_screen_changes() -> void:
	var t = await _terminal("pyro", P.DEVICES[0])
	t.open("codex")
	await _settle(t)
	t._codex_folds["pyro"].header.pressed.emit()
	t._codex_folds["glacies"].header.pressed.emit()
	for d in [P.DEVICES[1], P.DEVICES[6], P.DEVICES[7], P.DEVICES[0]]:
		P.on(d)
		_vp.size = Vector2i(P.logical(d))
		await P.frames(tree)
		assert_eq(t.tab, "codex", "%s: the same page" % d[0])
		assert_true(t.visible and t._frame.visible, "%s: still open" % d[0])
		assert_true(t._codex_folds["glacies"].is_open() and not t._codex_folds["pyro"].is_open(), "%s: the same lists open" % d[0])
		assert_eq(P.bad_buttons(t, _vp), [], "%s: on the screen" % d[0])
		assert_eq(P.cut_texts(t, _vp), [], "%s: not cut" % d[0])
	assert_eq(t.find_children("Tabs", "", true, false).size(), 1, "one terminal, not one per shape")

func test_the_lists_work_from_the_keyboard() -> void:
	var t = await _terminal("pyro")
	t.open("codex")
	P.key(_vp, KEY_DOWN)
	var f := _vp.gui_get_focus_owner()
	assert_true(f != null and t._content.is_ancestor_of(f), "down: into the page")
	t._codex_folds["glacies"].header.grab_focus()
	P.key(_vp, KEY_ENTER)
	assert_true(t._codex_folds["glacies"].is_open(), "Enter opens a list")
	P.key(_vp, KEY_ESCAPE)
	assert_false(t.visible, "Esc closes")

# ------------------------------------------------------------------ Enter in the quiz
## Enter after an answer is `다음 문제`: with every question of the level answered it showed the same one again.
func test_enter_goes_on_to_the_next_question() -> void:
	var t = await _terminal("novaterra")
	for q in load("res://data/education.gd").quiz(GameState.edu_level):
		GameState.quiz_done[q["id"]] = true
	t.open("academy:quiz")
	var before := ""
	for i in 4:
		var q: Dictionary = t.current_quiz()
		assert_true(q["id"] != before, "question %d is another one (%s)" % [i, q["id"]])
		before = q["id"]
		P.key(_vp, KEY_1)
		assert_false(t._feedback.is_empty(), "answered")
		P.key(_vp, KEY_ENTER)
		assert_true(t._feedback.is_empty(), "Enter: on")

## With a button highlighted Enter is that button's (it acts when the key comes up): one step, not two.
func test_enter_on_a_button_of_the_quiz_is_that_buttons() -> void:
	var t = await _terminal("novaterra")
	t.open("academy:quiz")
	P.key(_vp, KEY_1)
	var at: int = t._quiz_round
	var other: Button = t._content.find_children("*", "Button", true, false).filter(func(b): return b.focus_mode == Control.FOCUS_ALL and not b.disabled and b.text != "다음 문제")[0]
	var pressed := []
	other.pressed.connect(func(): pressed.append(other.text))
	other.grab_focus()
	P.key(_vp, KEY_ENTER)
	assert_eq(pressed.size(), 1, "the highlighted button was pressed")
	t.academy_view = "quiz"
	t._feedback = {"q": t.current_quiz(), "ok": true, "reward": 0, "again": false}
	t.show_tab("academy")
	at = t._quiz_round
	var nxt: Button = t._content.find_children("*", "Button", true, false).filter(func(b): return b.text == "다음 문제")[0]
	nxt.grab_focus()
	P.key(_vp, KEY_ENTER)
	assert_eq(t._quiz_round, at + 1, "다음 문제: one question on")

# ------------------------------------------------------------------ v4.8.1
## Seen side by side with v4.7.1's pictures: the scroll bar lay over the slanted ends of the folding rows.
func test_the_scroll_bar_stands_clear_of_the_slanted_rows() -> void:
	for d in [0, LAPTOP]:
		var t = await _terminal("pyro", P.DEVICES[d])
		for page in ["warp", "codex"]:
			t.open(page)
			await P.frames(tree)
			var scroll: ScrollContainer = t._content.get_parent()
			var bar := scroll.get_v_scroll_bar()
			assert_true(bar.visible, "%s scrolls on device %d" % [page, d])
			for f in _folds(t):
				var r: Rect2 = f.header.get_global_rect()
				var tip := r.end.x + r.size.y * absf(UIStyle.SKEW.x) * 0.5   # the slant leans out by half its height
				assert_true(tip <= bar.get_global_rect().position.x + 0.5, "%s: the row ends at %.0f, the bar begins at %.0f"
					% [page, tip, bar.get_global_rect().position.x])
