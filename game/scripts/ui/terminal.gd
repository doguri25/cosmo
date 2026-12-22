extends CanvasLayer
## Arcadia terminal (spec v2 §5): full screen, big tab rail on the left (top row on narrow
## screens), shop as a grid of icon cards, missions as a big chapter banner.
## Tabs: shop & lab / codex / missions & log / planet info / warp (+ ending).
## Opened through Events.open_terminal(tab). Pauses player control while open.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Education = preload("res://data/education.gd")
const Regions = preload("res://data/regions.gd")
const Illustrations = preload("res://data/illustrations.gd")
const PictureCard = preload("res://scripts/ui/picture_card.gd")
const PictureView = preload("res://scripts/ui/picture_view.gd")

const TABS := [["shop", "상점·정비"], ["codex", "도감"], ["mission", "임무·일지"], ["academy", "아카데미"], ["planet", "행성 정보"], ["warp", "워프"]]
const ACADEMY_VIEWS := [["concepts", "개념 카드"], ["quiz", "퀴즈"], ["glossary", "용어 사전"], ["lab", "실험 기록"]]
const CAT_COLOR := {"resist": UIStyle.HIGHLIGHT, "gear": UIStyle.PRIMARY, "pod": UIStyle.VIOLET}

var world: Node = null
var tab := "shop"
var _frame: PanelContainer
var _body: BoxContainer
var _rail: BoxContainer
var _content: VBoxContainer
var _badge: Label
var _title: Label             # "아르카디아 터미널": steps aside on a narrow screen (v4.4: it was cut mid-word)
var _tab_buttons := {}
var settings_button: Button       # v4.8 U2: every setting, the sound among them
var _planet_sel := ""
var _warp_sel := {}           # v4 §7: planet id -> region chosen in the warp tab
var _narrow := false
var academy_view := "concepts"
var _last_tab := "shop"
var _feedback := {}           # last quiz answer: {q, ok, reward}
var _puzzle_key := ""
var _puzzle_qs: Array = []
var _puzzle_i := 0
var _puzzle_ok := 0
var _puzzle_note := ""
var puzzle_done := false
var _page := ""              # v4.2 §8: the page built in _content and the state it was built from
var _page_stamp := -1
var _keys: Label              # the key hints (hidden on a phone)
var _thumb_wait: Array = []   # v4.5 §3: [TextureRect, picture id] waiting for their thumbnails, one per frame
var _gallery := {}            # concept id -> [kicker, title] of its gallery card (updated in place)
var _gallery_line: Label
## v4.7 B6: the codex builds this many species cards on the frame it opens (a screenful or two at the top
## of the list), then CODEX_PER_FRAME on each frame after until every species has its card.
const CODEX_FIRST := 24
const CODEX_PER_FRAME := 12
var _codex_grid: GridContainer = null   # the codex page's grid, while cards are still to come
var _codex_list: Array = []             # the codex being carded
var _codex_next := 0                    # the next species of _codex_list to card
var _codex_tail: Array = []             # v4.7.1: the page below the cards (the hazard notes), hidden until the last card is in

func _ready() -> void:
	layer = 20
	visible = false
	Controls.ensure_actions()   # key handling below needs the input actions
	_build()
	Events.open_terminal.connect(open)
	get_viewport().size_changed.connect(_apply_layout)
	set_process(false)

func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.86)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_frame = PanelContainer.new()
	_frame.add_theme_stylebox_override("panel", UIStyle.panel(0.97))
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_frame)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_frame.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	head.add_child(UIStyle.plate("ARCADIA", UIStyle.PRIMARY, 24, "display"))
	_title = UIStyle.label("아르카디아 터미널", 26, UIStyle.TEXT, "heavy")
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	var gap := Control.new()   # holds the buttons right when the title steps aside (narrow)
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(gap)
	_badge = UIStyle.label("", 22, UIStyle.HIGHLIGHT, "display")
	head.add_child(_badge)
	settings_button = UIKit.button("설정", "gear", UIStyle.VIOLET, false, 18)
	settings_button.focus_mode = Control.FOCUS_NONE
	settings_button.pressed.connect(open_settings.bind(false))
	head.add_child(settings_button)
	var close := UIStyle.style_button(Button.new(), UIStyle.ACCENT)
	close.text = "닫기 T"
	close.tooltip_text = "T · Tab · Esc"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_terminal)
	head.add_child(close)
	v.add_child(head)
	_keys = UIStyle.label("Q ◀ 탭 ▶ E · ↑↓ 고르기 · Enter 누르기 · 1~4 답 고르기 · T 닫기", 16, UIStyle.MUTED)
	_keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_keys.visible = not InputMode.is_mobile_device()   # v4.4: no keys on a phone or tablet; the content needs the room
	v.add_child(_keys)   # spec v3.1 §5: the whole terminal works from the keyboard
	_body = BoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 16)
	v.add_child(_body)
	_rail = BoxContainer.new()
	_rail.vertical = true
	_rail.add_theme_constant_override("separation", 8)
	_body.add_child(_rail)
	var group := ButtonGroup.new()
	for t in TABS:
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 20)
		b.text = t[1]
		b.toggle_mode = true
		b.button_group = group
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		var id: String = t[0]
		b.pressed.connect(func(): show_tab(id))
		_rail.add_child(b)
		_tab_buttons[id] = b
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	UIStyle.touch_scroll(scroll)   # v4.5.2: a finger on a card or button scrolls the tab
	_body.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	scroll.add_child(_content)
	_apply_layout()

## Wide: tab rail on the left. Narrow (portrait phones, v4.4 also a phone in landscape, where the
## finger-sized tabs do not fit in a column): tabs in a row above the content.
func _apply_layout() -> void:
	var sz := get_viewport().get_visible_rect().size
	var rail_h := TABS.size() * maxf(58.0, UIStyle.finger) + (TABS.size() - 1) * 8.0
	_narrow = sz.x < 1000.0 or rail_h > sz.y - 2.0 * 24.0 - 24.0 - UIStyle.finger - 12.0 - 16.0
	var m := 12.0 if _narrow else 24.0
	_frame.offset_left = m
	_frame.offset_top = m
	_frame.offset_right = -m
	_frame.offset_bottom = -m
	_body.vertical = _narrow
	_rail.vertical = not _narrow
	_title.visible = not _narrow   # the ARCADIA plate names the terminal; the credits and buttons need the row
	_keys.visible = not InputMode.is_mobile_device() and UIStyle.finger <= UIStyle.TOUCH   # v4.5: finger-sized screens need the row for the quiz
	for id in _tab_buttons:
		var b: Button = _tab_buttons[id]
		var f := UIStyle.finger_size()
		b.custom_minimum_size = Vector2(maxf(UIStyle.TOUCH + 16, f.x), f.y) if _narrow else Vector2(220, maxf(58.0, f.y))
		b.add_theme_font_size_override("font_size", 17 if _narrow else 20)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _narrow else Control.SIZE_FILL
		for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			var sb: StyleBox = b.get_theme_stylebox(st)
			if sb:
				sb.content_margin_left = 8.0 if _narrow else 24.0
				sb.content_margin_right = 8.0 if _narrow else 24.0
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER if _narrow else HORIZONTAL_ALIGNMENT_LEFT

func open(t: String = "") -> void:
	if t == "settings":   # v4.8 U2: the in-game menu's 설정 (the O key): the settings alone
		open_settings(true)
		return
	if t.begins_with("puzzle:"):
		_puzzle_key = t.substr(7)
		var tries: int = GameState.puzzle_tries.get(_puzzle_key, 0)
		GameState.puzzle_tries[_puzzle_key] = tries + 1
		_puzzle_qs = Ruins.puzzle(GameState.edu_level, hash([_puzzle_key, tries]))   # a retry asks new numerals
		_puzzle_i = 0
		_puzzle_ok = 0
		_puzzle_note = ""
		puzzle_done = false
		t = "puzzle"
	if t.begins_with("academy:"):   # e.g. "academy:quiz" from the lens-quiz notice
		academy_view = t.substr(8)
		t = "academy"
	if t != "":
		tab = t
	elif tab == "puzzle" or tab == "ending":
		tab = _last_tab   # T/Tab reopens the last regular tab
	if not visible:
		Audio.play("ui_open", -14.0)
	visible = true
	if world:
		world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_apply_layout()
	if tab == _page and _page_stamp != -1 and _stamp(tab) == _page_stamp:
		_animate_cards()   # v4.2 §8: the page on hand shows the same state: no rebuild, same entrance
	else:
		show_tab(tab)
	UIStyle.slide_in(_frame, 0.0, Vector2(0, 24), 0.28)
	WebHooks.mark("terminal", tab)

## v4.2 §8: drawn once behind the loading screen (PlanetWorld._warm_up) so its fonts, icons and canvas
## shaders are ready and the first T opens without a stall. No sound, no pause, no pointer change.
func warm_up() -> void:
	visible = true
	show_tab(tab)

func cool_down() -> void:
	visible = false

func close_terminal() -> void:
	if visible:
		Audio.play("ui_close", -14.0)
	visible = false
	if world:
		world.ui_open = false

## v4.8 U2: the settings over the terminal (they take the keys until closed); `alone`: opened from the
## game, so closing them goes back to the game. The terminal hosts them there: it already stops the world.
func open_settings(alone: bool = false) -> void:
	if settings_panel() != null:
		return
	var s := SettingsPanel.new()
	s.on_title = false
	if alone:
		visible = true
		_frame.visible = false
		if world:
			world.ui_open = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	s.hud_mode_picked.connect(func(m: String):
		if world != null and world.get("hud") != null:
			world.hud.set_hud_mode(m))
	s.closed.connect(func():
		if alone:
			close_terminal()
			_frame.visible = true
		else:
			_page_stamp = -1   # the level or the word size may be another now
			show_tab(tab))
	add_child(s)

func settings_panel() -> SettingsPanel:
	for c in get_children():
		if c is SettingsPanel and not c.is_queued_for_deletion():
			return c
	return null

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("terminal") or event.is_action_pressed("pause"):
		close_terminal()
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var k: int = event.physical_keycode
	var done := true
	match k:
		KEY_Q: _cycle_tab(-1)
		KEY_E: _cycle_tab(1)
		KEY_1, KEY_2, KEY_3, KEY_4: done = _choose(k - KEY_1)
		KEY_ENTER, KEY_KP_ENTER: done = _enter()
		KEY_UP, KEY_DOWN: done = _focus_first()
		_: done = false
	if done:
		get_viewport().set_input_as_handled()

## Q / E: previous / next tab of the rail (a special page such as the puzzle goes to the rail).
func _cycle_tab(d: int) -> void:
	var ids: Array = TABS.map(func(t): return t[0])
	var i := ids.find(tab)
	show_tab(ids[posmod((i if i >= 0 else 0) + (d if i >= 0 else 0), ids.size())])

## A deciphered obelisk reveals the buried temple: map marker and a waypoint (spec v3.1 §7.1).
func _reveal_temple() -> void:
	var pid := _puzzle_key.get_slice("_", 1)
	if pid == "" or GameState.seen_notes.has("temple_map:" + pid):
		return
	GameState.seen_notes["temple_map:" + pid] = true
	if world and world.get("layout") and world.layout["cave"].has("entrance"):
		var e := Layout.v2(world.layout["cave"]["entrance"])
		world.waypoint = Vector3(e.x, world.hf.height_at(e.x, e.y), e.y)
	Events.notify("신전 입구가 지도에 표시되었습니다 (M)")

## 1-4 answer the quiz or the obelisk on screen.
func _choose(n: int) -> bool:
	if tab == "academy" and academy_view == "quiz" and _feedback.is_empty():
		var q := current_quiz()
		if not q.is_empty() and n < q["choices"].size():
			answer(q["id"], n)
			return true
	if tab == "puzzle" and not puzzle_done:
		var pq := puzzle_question()
		if not pq.is_empty() and n < pq["choices"].size():
			answer_puzzle(n)
			return true
	return false

## Enter with no highlighted button: the page's main action (next question).
func _enter() -> bool:
	if tab == "academy" and academy_view == "quiz" and not _feedback.is_empty():
		_feedback = {}
		show_tab("academy")
		return true
	return false

## ↑ / ↓ with nothing highlighted yet: highlight the first button of the page.
func _focus_first() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	if f and is_ancestor_of(f):
		return false
	for b in _content.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and b.focus_mode != Control.FOCUS_NONE:
			b.grab_focus()
			return true
	return false

func show_tab(t: String) -> void:
	tab = t
	if TABS.any(func(row): return row[0] == t):
		_last_tab = t
	for id in _tab_buttons:
		_tab_buttons[id].set_pressed_no_signal(id == t)
	_codex_stop()   # (v4.7 B6: a codex page still being built is gone)
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_badge.text = "%d CR  %d SP" % [GameState.credits, GameState.science]
	match t:
		"shop": _tab_shop()
		"codex": _tab_codex()
		"mission": _tab_mission()
		"planet": _tab_planet()
		"warp": _tab_warp()
		"ending": _tab_ending()
		"academy": _tab_academy()
		"puzzle": _tab_puzzle()
	for b in _content.find_children("*", "BaseButton", true, false):
		b.focus_mode = Control.FOCUS_ALL   # ↑↓ + Enter reach every button
	UIStyle.fit_tree(_content)   # v4.4: finger-sized on a phone
	_page = t
	_page_stamp = _stamp(t)
	_animate_cards()

func _animate_cards() -> void:
	var cards := []
	for c in _content.get_children():
		if c is GridContainer:
			cards.append_array(c.get_children())
		else:
			cards.append(c)
	UIStyle.stagger(cards.slice(0, 18), 0.04, UIStyle.STAGGER)

## v4.2 §8: what the shop page shows (money, gear, cargo, role, being at the hub, the narrow layout's
## columns — a turned phone rebuilds it); -1 for the other
## pages, which read more of the world and are always rebuilt when the terminal opens.
func _stamp(t: String) -> int:
	if t != "shop":
		return -1
	return hash([GameState.credits, GameState.science, GameState.items, GameState.consumables, GameState.oxygen < 100.0, GameState.suit < 100.0, GameState.captured.size(), GameState.role_id, _in_hub(), _narrow])

# ------------------------------------------------------------------ helpers
func _h(text: String, col: Color = UIStyle.PRIMARY) -> void:
	var row := HBoxContainer.new()
	row.add_child(UIStyle.plate(text, col, 22))
	_content.add_child(row)

func _p(text: String, col: Color = UIStyle.TEXT, size: int = 18) -> Label:
	var l := UIStyle.para(text, size, col)
	_content.add_child(l)
	return l

func _grid() -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2 if _narrow else 3
	g.add_theme_constant_override("h_separation", 14)
	g.add_theme_constant_override("v_separation", 14)
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(g)
	return g

func _card(parent: Node, accent: Color, alpha: float = 0.9) -> VBoxContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UIStyle.panel(alpha, accent))
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	pc.add_child(v)
	parent.add_child(pc)
	return v

func _button(text: String, enabled: bool, cb: Callable, col: Color) -> Button:
	var b := UIStyle.style_button(Button.new(), col)
	b.text = text
	b.disabled = not enabled
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(120, 52)
	b.pressed.connect(cb)
	return b

func _row(text: String, sub: String, btn_text: String, enabled: bool, cb: Callable, col: Color = UIStyle.PRIMARY) -> void:
	var v := _card(_content, col, 0.6)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	v.add_child(h)
	var vv := VBoxContainer.new()
	vv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vv.add_child(UIStyle.label(text, 19, UIStyle.TEXT, "heavy"))
	if sub != "":
		vv.add_child(UIStyle.para(sub, 16, UIStyle.MUTED))
	h.add_child(vv)
	if btn_text != "":
		var b := _button(btn_text, enabled, cb, col)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(b)

func _in_hub() -> bool:
	return GameState.current_planet == "novaterra" and GameState.current_region == "main" and (world == null or not world.has_method("in_cave") or not world.in_cave())

# ------------------------------------------------------------------ tabs
## v4.6 §I: the shop is also the bag. Off the hub the workshop and the lab are shut, but the
## supplies in the bag are used from here anywhere.
func _tab_shop() -> void:
	var hub := _in_hub()
	if not hub:
		_p("상점·정비소와 표본 분석소는 노바 테라에서만 열립니다. 가방의 소모품은 어디서나 쓸 수 있습니다.", UIStyle.HIGHLIGHT)
		_bag()
	var lab := _card(_content, UIStyle.GREEN)
	var lh := HBoxContainer.new()
	lh.add_theme_constant_override("separation", 16)
	lab.add_child(lh)
	var lv := VBoxContainer.new()
	lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv.add_child(UIStyle.kicker("SPECIMEN LAB", UIStyle.GREEN))
	lv.add_child(UIStyle.label("표본 분석소 · 포획 화물 %d개" % GameState.captured.size(), 24, UIStyle.TEXT, "heavy"))
	lv.add_child(UIStyle.para("생포한 생물을 정밀 분석해 크레딧과 과학점수를 얻습니다. 도감에도 등록됩니다.", 16, UIStyle.MUTED))
	lh.add_child(lv)
	var ab := UIStyle.cta_button(Button.new(), UIStyle.GREEN, 20)
	ab.text = "모두 분석"
	ab.disabled = not (hub and GameState.captured.size() > 0)
	ab.focus_mode = Control.FOCUS_NONE
	ab.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ab.pressed.connect(func():
		var n := Shop.analyze_all()
		Events.notify("표본 %d개 분석 완료" % n)
		show_tab("shop"))
	lh.add_child(ab)
	var disc := float(GameState.role()["discount"])
	if disc < 1.0:
		_p("정비사 할인 40% 적용 중 · 구입, 강화, 수리, 소모품 모두", UIStyle.GREEN, 17)
	if hub:
		_bag()
	for cat in [["resist", "위험 저항 장비"], ["gear", "탐사 장비"], ["pod", "탐사정 개조"]]:
		_h(cat[1], CAT_COLOR[cat[0]])
		var g := _grid()
		for it in Items.SHOP:
			if it["cat"] == cat[0]:
				_item_card(g, it, hub, CAT_COLOR[cat[0]])

func _price_text(p: Vector2i) -> String:
	return "%d CR · %d SP" % [p.x, p.y] if p.y > 0 else "%d CR" % p.x

## A line of a card: what it costs or does, and its button (named for the tests: buy / upgrade /
## repair / use).
func _action(v: VBoxContainer, nm: String, text: String, btn: String, enabled: bool, cb: Callable, col: Color) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var l := UIStyle.para(text, 16, UIStyle.TEXT if enabled else UIStyle.MUTED)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(l)
	var b := _button(btn, enabled, cb, col)
	b.name = nm
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(b)
	v.add_child(h)

## v4.6 §I: a gear card: its level, what it does now and at the next level, its durability (a bar,
## "고장" at 0 %), and buy / upgrade / repair with their prices. All three only at the hub.
func _item_card(g: GridContainer, it: Dictionary, hub: bool, col: Color) -> void:
	var id: String = it["id"]
	var lv := GameState.item_level(id)
	var owned := lv > 0
	var v := _card(g, col)
	v.get_parent().name = "item_" + id
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	v.add_child(top)
	top.add_child(UIStyle.icon(Items.icon_path(id), 88.0))
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	var name_l := UIStyle.label(it["name"], 20, UIStyle.TEXT, "heavy")
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tv.add_child(name_l)
	var lvl := HBoxContainer.new()
	lvl.add_theme_constant_override("separation", 10)
	lvl.add_child(UIStyle.kicker("Lv %d/%d" % [lv, Items.LEVEL_MAX] + ("" if owned else " · 미보유"), UIStyle.GREEN if owned else UIStyle.MUTED))
	if owned and GameState.is_broken(id):
		var bl := UIStyle.label("고장", 18, UIStyle.ACCENT, "heavy")
		bl.name = "broken"
		lvl.add_child(bl)
	tv.add_child(lvl)
	top.add_child(tv)
	if not owned:
		v.add_child(UIStyle.para("Lv1 · " + Items.effect_text(id, 1), 16, UIStyle.TEXT))
	else:
		v.add_child(UIStyle.para("현재 · " + Items.effect_text(id, lv) + (" (꺼짐)" if GameState.is_broken(id) else ""), 16, UIStyle.TEXT))
		if lv < Items.LEVEL_MAX:
			v.add_child(UIStyle.para("Lv%d → %s" % [lv + 1, Items.effect_text(id, lv + 1)], 16, UIStyle.GREEN))
	var desc := UIStyle.para(it["desc"], 16, UIStyle.MUTED)
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(desc)
	if not owned:
		_action(v, "buy", "Lv1 · " + _price_text(Shop.price(id)), "구입", hub and Shop.can_buy(id), func():
			if Shop.buy(id):
				Events.notify_icon("구입: %s Lv1" % it["name"], Items.icon_path(id))
			show_tab("shop"), col)
		return
	var dur := GameState.durability(id)
	var dcol := UIStyle.GREEN if dur >= 50.0 else (UIStyle.HIGHLIGHT if dur >= Items.WEAR_LOW else UIStyle.ACCENT)
	var dh := HBoxContainer.new()
	dh.add_theme_constant_override("separation", 10)
	dh.add_child(UIStyle.label("내구도 %d%%" % ceili(dur), 16, dcol, "label"))
	var bar := UIStyle.bar(dcol, 10.0)
	bar.name = "durability"
	bar.max_value = 100.0
	bar.value = dur
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dh.add_child(bar)
	v.add_child(dh)
	v.add_child(UIStyle.para("마모 · " + String(it["wear_text"]), 16, UIStyle.MUTED))
	if lv < Items.LEVEL_MAX:
		_action(v, "upgrade", "Lv%d 강화 · %s" % [lv + 1, _price_text(Shop.upgrade_price(id))], "강화", hub and Shop.can_upgrade(id), func():
			if Shop.upgrade(id):
				Events.notify_icon("강화: %s Lv%d" % [it["name"], GameState.item_level(id)], Items.icon_path(id))
			show_tab("shop"), col)
	else:
		_action(v, "upgrade", "최대 레벨입니다", "강화", false, func(): pass, col)
	if dur < 100.0:
		_action(v, "repair", "수리 → 100%% · %s" % _price_text(Shop.repair_price(id)), "수리", hub and Shop.can_repair(id), func():
			if Shop.repair(id):
				Events.notify_icon("수리 완료: %s" % it["name"], Items.icon_path(id))
			show_tab("shop"), col)
	else:
		_action(v, "repair", "수리할 필요가 없습니다", "수리", false, func(): pass, col)   # (v4.7 B5: durability 100 %)

## v4.6 §I: the bag: up to five of each supply, bought at the hub and used anywhere.
func _bag() -> void:
	_h("가방 · 소모품", UIStyle.GREEN)
	var g := _grid()
	for c in Items.CONSUMABLES:
		_bag_card(g, c, _in_hub())

func _bag_card(g: GridContainer, c: Dictionary, hub: bool) -> void:
	var id: String = c["id"]
	var n := int(GameState.consumables.get(id, 0))
	var v := _card(g, UIStyle.GREEN)
	v.get_parent().name = "bag_" + id
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	v.add_child(top)
	top.add_child(UIStyle.icon(Items.icon_path(id), 72.0))
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	var name_l := UIStyle.label(c["name"], 20, UIStyle.TEXT, "heavy")
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tv.add_child(name_l)
	tv.add_child(UIStyle.kicker("가방 %d/%d" % [n, Items.CONSUMABLE_MAX], UIStyle.GREEN if n > 0 else UIStyle.MUTED))
	top.add_child(tv)
	var desc := UIStyle.para(c["desc"], 16, UIStyle.MUTED)
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(desc)
	_action(v, "buy", _price_text(Shop.price(id)), "구입", hub and Shop.can_buy(id), func():
		if Shop.buy(id):
			Events.notify_icon("구입: %s (%d/%d)" % [c["name"], int(GameState.consumables.get(id, 0)), Items.CONSUMABLE_MAX], Items.icon_path(id))
		show_tab("shop"), UIStyle.GREEN)
	_action(v, "use", "어디서나 사용", "사용", Shop.can_use(id), func():
		var mend := Shop.most_worn() if id == "repair_kit" else ""   # (the item a kit mends, named)
		var amount := Items.kit_amount(GameState.item_level(mend)) if mend != "" else 0.0
		if Shop.use_consumable(id):
			if mend != "":
				Events.notify_icon("수리 키트: %s 내구도 +%d%%" % [Items.by_id(mend)["name"], int(round(amount))], Items.icon_path(mend))
			else:
				Events.notify_icon("사용: " + c["name"], Items.icon_path(id))
		show_tab("shop"), UIStyle.GREEN)

func _tab_codex() -> void:
	var codex := Species.codex()   # v4: with the region creatures
	_h("생물 도감 %d / %d" % [GameState.discovered.size(), codex.size()])
	var g := _grid()
	# v4.7 B6: the first cards now (the top of the list: what the screen shows), the rest a few a frame
	# (_process) — 221 cards and more in one frame made opening the codex a long frame
	for i in mini(CODEX_FIRST, codex.size()):
		_codex_card(g, codex[i])
	_codex_grid = g
	_codex_list = codex
	_codex_next = mini(CODEX_FIRST, codex.size())
	if _codex_next < codex.size():
		set_process(true)
	var tail_from := _content.get_child_count()
	_h("위험 도감 · 과학 노트", UIStyle.HIGHLIGHT)
	var any := false
	for id in ScienceNotes.ALL:
		if GameState.seen_notes.has(id):
			var n: Dictionary = ScienceNotes.ALL[id]
			_row(n["title"], n["body"], "", false, func(): pass, UIStyle.HIGHLIGHT)
			any = true
	if not any:
		_p("아직 마주친 위험이 없습니다. 재해를 처음 만나면 여기에 기록됩니다.", UIStyle.MUTED)
	# v4.7.1: built now, shown once the last card is in (they slid down the page as the cards came in)
	if _codex_next < codex.size():
		_codex_tail = _content.get_children().slice(tail_from)
		for n in _codex_tail:
			(n as CanvasItem).visible = false

## A species' codex card: what the scanner recorded, or where to look for it. Returns the card.
func _codex_card(g: GridContainer, sp: Dictionary) -> Control:
	var known: bool = GameState.discovered.has(sp["id"])
	var pl: String = Planets.get_planet(sp["planet"])["name"]
	if sp.has("region"):
		pl += " · " + Regions.name_of(sp["planet"], String(sp["region"]).get_slice(":", 1))
	var v := _card(g, Color(sp["color"]) if known else UIStyle.MUTED, 0.9 if known else 0.6)
	if known:
		v.add_child(UIStyle.label(sp["name"], 20, UIStyle.TEXT, "heavy"))
		v.add_child(UIStyle.label(sp["latin"], 16, UIStyle.MUTED, "label"))
		v.add_child(UIStyle.para("%s · %s · 발광 %s · %s" % [pl, sp["biome"], sp["wavelength"], sp["biochem"]], 16, UIStyle.PRIMARY))
		v.add_child(UIStyle.para("%s %s" % [sp["desc"], sp["deep_note"]], 16, UIStyle.TEXT))
	else:
		v.add_child(UIStyle.label("??? 미확인 생물", 20, UIStyle.MUTED, "heavy"))
		v.add_child(UIStyle.para("%s · %s 서식 — 스캐너로 등록하세요" % [pl, sp["biome"]], 16, UIStyle.MUTED))
	return v.get_parent() as Control

## v4.7 B6: the codex cards not built yet, CODEX_PER_FRAME a frame, while the codex page is up and the
## terminal shows. Returns whether some are left.
func _codex_step() -> bool:
	if _codex_next >= _codex_list.size():
		return false
	if _page != "codex" or not is_instance_valid(_codex_grid) or _codex_grid.is_queued_for_deletion():
		_codex_stop()
		return false
	var end := mini(_codex_next + CODEX_PER_FRAME, _codex_list.size())
	for i in range(_codex_next, end):
		var card := _codex_card(_codex_grid, _codex_list[i])
		for b in card.find_children("*", "BaseButton", true, false):   # (as show_tab does for the page)
			b.focus_mode = Control.FOCUS_ALL
		UIStyle.fit_tree(card)
	_codex_next = end
	if _codex_next >= _codex_list.size():
		for n in _codex_tail:
			if is_instance_valid(n):
				(n as CanvasItem).visible = true
		_codex_tail = []
	return _codex_next < _codex_list.size()

func _codex_stop() -> void:
	_codex_list = []
	_codex_next = 0
	_codex_grid = null
	_codex_tail = []

func _tab_mission() -> void:
	if GameState.mode == "story" and not GameState.story.is_empty():
		_story_card()
	var ch := Progression.current_chapter()
	var v := _card(_content, UIStyle.HIGHLIGHT, 0.95)
	if ch.is_empty():
		v.add_child(UIStyle.kicker("ALL CLEAR", UIStyle.HIGHLIGHT))
		v.add_child(UIStyle.label("모든 임무 완수", 32, UIStyle.TEXT, "heavy"))
		v.add_child(UIStyle.para(Quests.STARWAY, 18))
	else:
		v.add_child(UIStyle.kicker("CHAPTER %02d" % int(ch["num"]), UIStyle.HIGHLIGHT))
		var t := UIStyle.label(ch["title"], 32, UIStyle.TEXT, "heavy")
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(t)
		v.add_child(UIStyle.para("%s: \"%s\"" % [ch["speaker"], ch["transmission"]], 18, UIStyle.PRIMARY))
		var goal := HBoxContainer.new()
		goal.add_theme_constant_override("separation", 12)
		var gp := UIStyle.plate("목표", UIStyle.HIGHLIGHT, 18)
		gp.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		goal.add_child(gp)
		goal.add_child(UIStyle.para(ch["desc"], 18, UIStyle.HIGHLIGHT))
		v.add_child(goal)
	for sector in Sectors.ORDER:
		var sec: Dictionary = Sectors.ALL[sector]
		var sv := _card(_content, UIStyle.VIOLET, 0.7)
		if sec["status"] == "signal":
			sv.add_child(UIStyle.label("%s · 신호 해독 중" % sec["name"], 20, UIStyle.VIOLET, "heavy"))
			continue
		var got := Sectors.cores_collected(sector)
		var total := Sectors.core_total(sector)
		var tag := "  · 관문 개방" if Progression.gate_unlocked(sector) else ""
		if not Sectors.is_open(sector):
			tag = "  · 잠김 (이전 관문을 여세요)"
		sv.add_child(UIStyle.label("%s · 봉인 코어 %d/%d%s" % [sec["name"], got, total, tag], 20, UIStyle.TEXT, "heavy"))
		var pb := UIStyle.bar(UIStyle.VIOLET, 14.0)
		pb.max_value = maxf(1.0, float(total))
		pb.value = got
		sv.add_child(pb)
	_h("이야기 진행")
	for c in Progression.chapters():
		var done := Progression.is_complete(c)
		_p("%s 제%d장 %s — %s" % ["●" if done else "○", c["num"], c["title"], c["desc"]], UIStyle.GREEN if done else UIStyle.MUTED, 17)
	_h("탐험 일지", UIStyle.MUTED)
	if GameState.journal.is_empty():
		_p("아직 기록이 없습니다.", UIStyle.MUTED)
	for e in GameState.journal:
		_row(e["title"], "%s · %s" % [e.get("planet", ""), e.get("body", "")], "", false, func(): pass)

## Story mode (spec v4 §9): the protagonist, the act reached, the role missions with their
## goals and progress, and the ending once it is seen.
func _story_card() -> void:
	var d: StoryDirector = Story.director
	var role: String = GameState.story.get("role", GameState.role_id)
	var hero := StoryBook.hero(role)
	var act := d.current_act()
	var v := _card(_content, UIStyle.ACCENT, 0.95)
	v.add_child(UIStyle.kicker("STORY · " + StoryBook.Common.ACT_KICKERS[act], UIStyle.ACCENT))
	var t := UIStyle.label("%s · %s (%d세)" % [hero.get("name", ""), hero.get("title", ""), int(hero.get("age", 0))], 28, UIStyle.TEXT, "heavy")
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	v.add_child(UIStyle.para(hero.get("motive", ""), 17, UIStyle.MUTED))
	var last := d.last_scene()
	v.add_child(UIStyle.para(StoryBook.Common.ACTS[act] + ("" if last.is_empty() else " — 지난 이야기: " + String(last["title"])), 18, UIStyle.HIGHLIGHT))
	var end_id: String = GameState.story.get("ending", "")
	if end_id != "":
		var b := StoryBook.branch(role, GameState.story["vars"])
		v.add_child(UIStyle.para("결말 · %s — %s" % [StoryBook.ending(role).get("title", ""), b.get("title", "")], 18, UIStyle.GREEN))
	var active := d.active_missions()
	_h("직업 임무 · %s" % hero.get("name", ""), UIStyle.ACCENT)
	if active.is_empty():
		_p("진행 중인 직업 임무가 없습니다. 이야기를 따라가면 새 임무가 열립니다.", UIStyle.MUTED)
	for n in active:
		var pr := StoryCond.progress(n.get("goal", {}), GameState.story)
		var prog := "  (%d/%d)" % [pr.x, pr.y] if pr.y > 1 else ""
		_row("◆ " + String(n["title"]) + prog, String(n.get("goal_text", "")), "", false, func(): pass, UIStyle.ACCENT)
	var done := d.done_missions()
	if not done.is_empty():
		_p("완료한 임무 · " + " · ".join(done.map(func(n): return String(n["title"]))), UIStyle.GREEN, 17)

func _tab_planet() -> void:
	if _planet_sel == "":
		_planet_sel = GameState.current_planet
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override("h_separation", 8)
	bar.add_theme_constant_override("v_separation", 8)
	for id in Planets.ORDER:
		var b := UIStyle.style_button(Button.new(), UIStyle.VIOLET, 17)
		b.text = Planets.ALL[id]["name"]
		b.focus_mode = Control.FOCUS_NONE
		b.toggle_mode = true
		b.set_pressed_no_signal(id == _planet_sel)
		var pid: String = id
		b.pressed.connect(func(): _planet_sel = pid; show_tab("planet"))
		bar.add_child(b)
	_content.add_child(bar)
	var p: Dictionary = Planets.ALL[_planet_sel]
	var s: Dictionary = p["science"]
	var v := _card(_content, UIStyle.VIOLET, 0.92)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 16)
	head.add_child(PlanetIcon.make(_planet_sel, 112.0))   # v4 §8
	var hv := VBoxContainer.new()
	hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hv.add_child(UIStyle.kicker(p["short_name"], UIStyle.VIOLET))
	hv.add_child(UIStyle.label(p["name"], 32, UIStyle.TEXT, "heavy"))
	if _planet_sel == GameState.current_planet:
		hv.add_child(UIStyle.label("현재 지역 · " + Regions.name_of(_planet_sel, GameState.current_region), 18, UIStyle.GREEN, "heavy"))
	hv.add_child(UIStyle.para(p["type_label"], 18, UIStyle.VIOLET))
	head.add_child(hv)
	v.add_child(head)
	var g := float(p["gravity_g"])
	v.add_child(UIStyle.para("중력 %.2fG · 몸무게 %d kg 상당 (지구 70 kg) · 제자리 점프 %.1f m" % [g, GravityLab.weight_kg(g), Player.jump_height(g)], 18, UIStyle.GREEN))
	v.add_child(UIStyle.para(p["desc"], 18))
	v.add_child(UIStyle.para("성계 %s · 거리 %.1f광년 · 반지름 %s · 자전 %s · 공전 %s" % [s["star_system"], s["dist_ly"], s["radius_km"], s["rot_period"], s["orbit_period"]], 16, UIStyle.MUTED))
	v.add_child(UIStyle.para("중력 %.2fG · 기압 %.2f atm · 기온 %s · 방사선 %.2fμSv · 자기장 %.1fμT · %s" % [p["gravity_g"], p["pressure_atm"], s["temp_range"], p["base_radiation"], p["base_magnetic"], p["o2_status"]], 16, UIStyle.MUTED))
	var bars := ""
	for a in s["atmo_bars"]:
		bars += "%s %d%%   " % [a[0], a[1]]
	v.add_child(UIStyle.para("대기: " + bars, 16, UIStyle.PRIMARY))
	v.add_child(UIStyle.para("지질: " + s["geology"], 16))
	v.add_child(UIStyle.para("과학 메모: " + s["lore"], 16, UIStyle.HIGHLIGHT))
	if p["river"]["kind"] != "":
		_h("위험 지형", UIStyle.ACCENT)
		var hz := [p["river"]["name"] + " (위험한 강)"]
		for d in Hazards.for_planet(_planet_sel):
			hz.append(d["name"])
		_p(" · ".join(hz))
		_p("동굴 던전: " + p["cave_name"], UIStyle.VIOLET)
		var rec := []
		for r in p["recommended"]:
			rec.append(Items.by_id(r)["name"])
		if not rec.is_empty():
			_p("권장 장비: " + ", ".join(rec), UIStyle.GREEN)
	_region_cards(_planet_sel)

## The planet's regions (v4 §7): name, terrain, hazards, visits and each region's log.
func _region_cards(pid: String) -> void:
	var regs := Regions.list(pid)
	if regs.size() < 2:
		return
	_h("지역 %d곳" % regs.size(), UIStyle.GREEN)
	for r in regs:
		var rid: String = r["id"]
		var here: bool = pid == GameState.current_planet and rid == GameState.current_region
		var v := _card(_content, UIStyle.GREEN if here else UIStyle.VIOLET, 0.75)
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 14)
		v.add_child(top)
		top.add_child(PlanetIcon.make(pid, 72.0, rid))
		var tv := VBoxContainer.new()
		tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var status := []
		if here:
			status.append("현재 위치")
		elif GameState.visited_regions.has(Regions.key(pid, rid)):
			status.append("방문")
		tv.add_child(UIStyle.label(r["name"] + ("  · " + " · ".join(status) if not status.is_empty() else ""), 20, UIStyle.TEXT, "heavy"))
		tv.add_child(UIStyle.para(r["desc"], 16, UIStyle.MUTED))
		top.add_child(tv)
		if rid == "main":
			if Planets.ALL[pid]["cave_name"] != "":
				v.add_child(UIStyle.para("동굴 던전 · 봉인 코어: " + Planets.ALL[pid]["cave_name"], 16, UIStyle.VIOLET))
			continue
		v.add_child(UIStyle.para("지형: " + String(r.get("layout", {}).get("mix", "")), 16, UIStyle.PRIMARY))
		var hz: Array = Regions.hazards_for(pid, rid).map(func(h): return h["name"])
		v.add_child(UIStyle.para("위험: " + (" · ".join(hz) if not hz.is_empty() else "없음"), 16, UIStyle.HIGHLIGHT if not hz.is_empty() else UIStyle.TEXT))
		var pr := Regions.log_progress(pid, rid)
		var spec: Dictionary = r.get("speciality", {})
		var line := "지역 탐사 기록 · 생물 %d/%d · 특산물 %s %s" % [pr["found"], pr["total"], spec.get("name", ""), "채집" if pr["speciality"] else "미채집"]
		if pr["done"]:
			line += " · 완성"
		v.add_child(UIStyle.para(line, 16, UIStyle.GREEN if pr["done"] else UIStyle.TEXT))

## The region chosen for a planet in the warp tab: where we stand on this planet, else "main".
func warp_region(pid: String) -> String:
	if _warp_sel.has(pid):
		return _warp_sel[pid]
	return GameState.current_region if pid == GameState.current_planet else "main"

func select_warp_region(pid: String, rid: String) -> void:
	if Regions.has_region(pid, rid):
		_warp_sel[pid] = rid
		if visible and tab == "warp":
			show_tab("warp")

func _warp_locked(pid: String) -> bool:
	return Travel.route_locked(pid)   # (never in free exploration, v4.6 §F)

## Warp to the chosen region of pid (another planet), or fly to another region of this one.
func warp_to(pid: String) -> void:
	var rid := warp_region(pid)
	if _warp_locked(pid) or (pid == GameState.current_planet and rid == GameState.current_region):
		return
	if not (world != null and world.has_method("near_pod") and world.near_pod()):
		return
	close_terminal()
	if world.has_method("request_warp"):
		world.request_warp(pid, rid)

func rescue_call() -> void:
	if world != null and world.has_method("rescue_to_pod") and world.rescue_to_pod():
		close_terminal()

func _tab_warp() -> void:
	var near_pod: bool = world != null and world.has_method("near_pod") and world.near_pod()
	if not near_pod:
		_p("워프는 탐사정 근처에서만 가능합니다. (동굴 밖, 착륙선 옆으로 가세요)", UIStyle.HIGHLIGHT)
		if world != null and world.has_method("can_rescue") and world.can_rescue():
			var sp: int = world.RESCUE_SP
			_row("구조 비콘", "빠져나올 수 없는 곳에 갇혔다면 탐사정을 불러 착륙지로 돌아갑니다. 과학 점수 %d SP." % sp,
				"탐사정 호출", GameState.science >= sp, func(): rescue_call(), UIStyle.HIGHLIGHT)
	_p("행성을 고른 뒤 지역을 고르세요. 지금 행성의 다른 지역은 탐사정으로 짧게 날아가는 지역 이동입니다.", UIStyle.MUTED, 16)
	var g := _grid()
	for id in Planets.ORDER:
		var p: Dictionary = Planets.ALL[id]
		var sec_open: bool = Sectors.is_open(Sectors.of_planet(id))   # (every sector in free exploration)
		var locked: bool = Travel.route_locked(id)
		var here: bool = id == GameState.current_planet
		var v := _card(g, UIStyle.ACCENT if locked else UIStyle.VIOLET, 0.9)
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 12)
		head.add_child(PlanetIcon.make(id, 64.0))
		var hv := VBoxContainer.new()
		hv.add_child(UIStyle.kicker(p["short_name"], UIStyle.VIOLET))
		hv.add_child(UIStyle.label(p["name"], 22, UIStyle.TEXT, "heavy"))
		head.add_child(hv)
		v.add_child(head)
		v.add_child(UIStyle.label("★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "거점", 18, UIStyle.HIGHLIGHT))
		v.add_child(UIStyle.para(p["type_label"], 16, UIStyle.MUTED))
		var status := []
		if GameState.cores.has(id):
			status.append("코어 회수")
		if GameState.visited.has(id):
			status.append("방문")
		if not sec_open:
			status.append("잠김 — 이전 성계의 관문을 먼저 여세요")
		elif locked:
			status.append("잠김 — 성계 코어 %d개 필요" % Sectors.core_total(Sectors.of_planet(id)))
		if not status.is_empty():
			v.add_child(UIStyle.para(" · ".join(status), 16, UIStyle.ACCENT if locked else UIStyle.GREEN))
		var missing := []
		var broken := []   # v4.7 B4: a broken item does nothing there either — named as broken, not as not owned
		for r in p["recommended"]:
			if not GameState.has_item(r):
				missing.append(Items.by_id(r)["name"])
			elif GameState.is_broken(r):
				broken.append(Items.by_id(r)["name"])
		if not missing.is_empty():
			v.add_child(UIStyle.para("권장 장비 없음: " + ", ".join(missing), 16, UIStyle.HIGHLIGHT))
		if not broken.is_empty():
			v.add_child(UIStyle.para("권장 장비 고장: " + ", ".join(broken), 16, UIStyle.ACCENT))
		var pid: String = id
		var rsel := warp_region(id)
		var chips := HFlowContainer.new()   # v4 §7: planet -> region
		chips.add_theme_constant_override("h_separation", 6)
		chips.add_theme_constant_override("v_separation", 6)
		for r in Regions.list(id):
			var rid: String = r["id"]
			var c := UIStyle.style_button(Button.new(), UIStyle.GREEN, 16)
			c.text = r["name"] + (" ●" if here and rid == GameState.current_region else "")
			c.toggle_mode = true
			c.focus_mode = Control.FOCUS_NONE
			c.custom_minimum_size = Vector2(UIStyle.TOUCH, UIStyle.TOUCH)
			c.set_pressed_no_signal(rid == rsel)
			c.pressed.connect(func(): select_warp_region(pid, rid))
			chips.add_child(c)
		v.add_child(chips)
		var at_spot: bool = here and rsel == GameState.current_region
		var label := "현재 위치" if at_spot else ("지역 이동 · %s" % Regions.name_of(id, rsel) if here else "워프 · %s" % Regions.name_of(id, rsel))
		var b := _button(label, near_pod and not locked and not at_spot, func(): warp_to(pid), UIStyle.VIOLET)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
		v.add_child(b)

## Shown when a gate core is recovered: the newly opened sector, or the ending after the last gate.
func _tab_ending() -> void:
	var r := Progression.gate_report(Progression.last_cleared_sector())
	var v := _card(_content, UIStyle.HIGHLIGHT, 0.95)
	v.add_child(UIStyle.kicker("STARWAY OPEN" if r["final"] else "GATE OPEN", UIStyle.HIGHLIGHT))
	var t := UIStyle.label(r["title"], 48 if r["final"] else 40, UIStyle.TEXT, "heavy")
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	v.add_child(UIStyle.para(r["text"], 20))
	_p("도감 %d/%d · 회수한 코어 %d · 분석 표본 %d · 방문 행성 %d" % [GameState.discovered.size(), Species.codex().size(), GameState.cores.size(), GameState.analyzed_count, GameState.visited.size()], UIStyle.PRIMARY)
	if r["next"] != "":
		var label := "새 성계 개방 · %s — %s" if r["next_open"] else "다음 신호 · %s — %s"
		_p(label % [r["next_name"], r["next_desc"]], UIStyle.GREEN if r["next_open"] else UIStyle.VIOLET)
	_p("탐사정의 워프에서 새 행성을 고를 수 있습니다." if r["next_open"] else "탐사는 계속할 수 있습니다. 남은 생물을 모두 기록해 보세요.", UIStyle.MUTED)

# ------------------------------------------------------------------ academy (spec v3 §10)
## v4.5: the levels and the academy's views share one row (a phone in landscape needs the height for
## the quiz); the "LEVEL" tag only where there is room for it.
func _academy_row() -> void:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_theme_constant_override("v_separation", 8)
	if UIStyle.finger <= UIStyle.TOUCH:
		var k := UIStyle.kicker("LEVEL · 학습 수준", UIStyle.MUTED)
		k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(k)
	for lv in Education.LEVELS:
		var b := UIStyle.style_button(Button.new(), UIStyle.GREEN, 17)
		b.text = Education.LEVEL_NAMES[lv]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(GameState.edu_level == lv)
		var l: String = lv
		b.pressed.connect(func(): GameState.choose_edu_level(l); GameState.save_game(); _feedback = {}; show_tab(tab))
		row.add_child(b)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(12, 0)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(gap)
	for v in ACADEMY_VIEWS:
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 17)
		b.text = v[1] + (" (%d)" % GameState.pending_quiz.size() if v[0] == "quiz" and not GameState.pending_quiz.is_empty() else "")
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.set_pressed_no_signal(academy_view == v[0])
		var id: String = v[0]
		b.pressed.connect(func(): academy_view = id; _feedback = {}; show_tab("academy"))
		row.add_child(b)
	_content.add_child(row)

func _tab_academy() -> void:
	_academy_row()
	match academy_view:
		"concepts": _academy_concepts()
		"quiz": _academy_quiz()
		"glossary": _academy_glossary()
		"lab": _academy_lab()

## v4.5 §3: the concept cards as a picture gallery ("그림 도감"): a thumbnail, the title and the first
## words of each card; its button opens the picture card. The progress counts the cards opened.
func _academy_concepts() -> void:
	_gallery = {}
	_gallery_line = _p("", UIStyle.GREEN, 18)
	_p("카드를 누르면 그림과 함께 크게 볼 수 있어요. 개념마다 퀴즈를 2문제 맞히면 배지(★)를 받아요.", UIStyle.MUTED, 16)
	var g := _grid()
	_thumb_wait.clear()
	# a card's width: a wide card (a phone in landscape, two to a row) puts its picture beside the words
	var vw := get_viewport().get_visible_rect().size.x
	var col_w := (vw - (24.0 if _narrow else 48.0 + 236.0) - 34.0 - 14.0 * (g.columns - 1)) / g.columns
	var beside := col_w >= 560.0
	for c in Education.CONCEPTS:
		var cid: String = c["id"]
		var v := _card(g, UIStyle.GREEN, 0.9)
		var pic := Illustrations.for_concept(cid)
		var words_box: VBoxContainer = v
		if pic != "":
			var tile := _thumb_tile(pic)
			if beside:
				var row := HBoxContainer.new()
				row.add_theme_constant_override("separation", 14)
				v.add_child(row)
				var tw := floorf(minf(col_w * 0.42, 320.0))
				tile.custom_minimum_size = Vector2(tw, floorf(tw / 1.6))
				tile.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
				row.add_child(tile)
				words_box = VBoxContainer.new()
				words_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				words_box.add_theme_constant_override("separation", 8)
				row.add_child(words_box)
			else:
				tile.custom_minimum_size = Vector2(0, clampf(floorf((col_w - 40.0) / 1.6), 110.0, 170.0))
				v.add_child(tile)
		var k := UIStyle.kicker("", UIStyle.GREEN)
		k.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # four planet names must not widen the grid
		words_box.add_child(k)
		var title := UIStyle.label("", 21, UIStyle.TEXT, "heavy")
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		words_box.add_child(title)
		var words := UIStyle.para(c["text"].get(GameState.edu_level, c["text"]["middle"]), 17, UIStyle.TEXT)
		words.max_lines_visible = 3
		words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		words_box.add_child(words)
		var b := _button("그림 카드 보기" if pic != "" else "카드 보기", true, func(): _open_card(cid), UIStyle.GREEN)
		b.set_meta("concept", cid)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(b)
		_gallery[cid] = [k, title]
	_refresh_gallery()
	set_process(not _thumb_wait.is_empty())

## A card's picture in the gallery: its thumbnail (loaded in the background) or a quiet frame.
func _thumb_tile(pic: String) -> Control:
	var tile := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UIStyle.BG, 0.9)
	sb.border_color = Color(UIStyle.GREEN, 0.35)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	tile.add_theme_stylebox_override("panel", sb)
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if Illustrations.has_picture(pic):
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile.add_child(tr)
		_thumb_wait.append([tr, pic])
	else:
		var l := UIStyle.label("그림 준비 중", 16, UIStyle.MUTED)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tile.add_child(l)
	return tile

## The gallery's progress line and each card's tags, after a card was read or a quiz solved.
func _refresh_gallery() -> void:
	if _gallery_line == null or not is_instance_valid(_gallery_line):
		return
	var badges := 0
	var seen := 0
	for c in Education.CONCEPTS:
		if int(GameState.quiz_correct.get(c["id"], 0)) >= 2:
			badges += 1
		if GameState.cards_seen.has(c["id"]):
			seen += 1
	_gallery_line.text = "그림 도감 %d / %d · 학습 배지 %d / %d" % [seen, Education.CONCEPTS.size(), badges, Education.CONCEPTS.size()]
	for c in Education.CONCEPTS:
		var row: Array = _gallery.get(c["id"], [])
		if row.size() < 2 or not is_instance_valid(row[0]):
			continue
		var names := []
		for pid in c.get("planets", []):
			names.append(Planets.get_planet(pid)["name"])
		var where := " · ".join(names) if not names.is_empty() else "CONCEPT"
		(row[0] as Label).text = where if GameState.cards_seen.has(c["id"]) else "NEW · " + where
		(row[1] as Label).text = c["title"] + ("  ★" if int(GameState.quiz_correct.get(c["id"], 0)) >= 2 else "")

## Thumbnails come in one per frame (the first look at the gallery never stalls a frame for long), and
## v4.7 B6: the codex cards not built yet, CODEX_PER_FRAME a frame. Nothing while the terminal is
## closed (opening it builds its page again).
func _process(_dt: float) -> void:
	if not visible:
		set_process(false)
		return
	var codex_left := _codex_step()
	while not _thumb_wait.is_empty() and not is_instance_valid(_thumb_wait[0][0]):
		_thumb_wait.pop_front()
	if not _thumb_wait.is_empty():
		var t := Illustrations.thumb(_thumb_wait[0][1])
		if t != null:
			(_thumb_wait[0][0] as TextureRect).texture = t
			_thumb_wait.pop_front()
	if not codex_left and _thumb_wait.is_empty():
		set_process(false)

## A concept's picture card: over the world when there is one (it holds the shield), else over the terminal.
func _open_card(cid: String) -> void:
	var card: Control = null
	if world != null and world.has_method("open_picture_card"):
		card = world.open_picture_card(cid)
	else:
		card = PictureCard.open(self, cid, GameState.edu_level)
	if card != null:
		card.closed.connect(func(): _refresh_gallery(); _badge.text = "%d CR  %d SP" % [GameState.credits, GameState.science])
	_refresh_gallery()

## The question on screen: one being reviewed after an answer, a waiting lens quiz, or the next unsolved one.
func current_quiz() -> Dictionary:
	if not _feedback.is_empty():
		return _feedback["q"]
	for qid in GameState.pending_quiz:
		var q := Education.question(qid)
		if not q.is_empty():
			return q
	var pool := Education.quiz(GameState.edu_level)
	for q in pool:
		if not GameState.quiz_done.has(q["id"]) and not GameState.quiz_tried.has(q["id"]):
			return q
	return pool[(GameState.quiz_done.size()) % pool.size()] if not pool.is_empty() else {}

## v4.5: one compact line heads the question (kind, score, the card); the answers sit two by two on a
## wide screen (a phone in landscape sees all four without scrolling, v4.4 deferred #2); a picture
## question shows its picture beside them with the asked label hidden ("?").
func _academy_quiz() -> void:
	var q := current_quiz()
	if q.is_empty():
		_p("문제가 없습니다.", UIStyle.MUTED)
		return
	var pool := Education.quiz(GameState.edu_level)
	var solved := pool.filter(func(x): return GameState.quiz_done.has(x["id"])).size()
	var v := _card(_content, UIStyle.HIGHLIGHT, 0.95)
	var pending: bool = GameState.pending_quiz.has(q["id"])
	var c := Education.concept(q.get("concept", ""))
	var head := ("LENS QUIZ · 현장 퀴즈" if pending else "QUIZ") + " · 맞힌 문제 %d / %d" % [solved, pool.size()]
	var k := UIStyle.kicker(head + (" · " + c["title"] if not c.is_empty() else ""), UIStyle.HIGHLIGHT)
	k.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(k)
	var sz := get_viewport().get_visible_rect().size
	var wide := sz.x >= sz.y
	var pic := String(q.get("picture", ""))
	var col: VBoxContainer = v
	if pic != "" and Illustrations.has_picture(pic):
		var split := BoxContainer.new()
		split.vertical = not wide
		split.add_theme_constant_override("separation", 14)
		v.add_child(split)
		var pv := PictureView.new()
		pv.setup(pic, GameState.edu_level, String(q.get("hide", "")) if _feedback.is_empty() else "")
		if wide:   # as tall as the question and its two rows of answers, its own shape
			var tall := 2.0 * UIStyle.finger + 96.0 if UIStyle.finger > UIStyle.TOUCH else 280.0
			pv.custom_minimum_size = Vector2(floorf(tall * 1.6), tall)
			pv.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		else:
			pv.custom_minimum_size = Vector2(0, minf(sz.x * 0.55, 420.0))
			pv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		split.add_child(pv)
		col = VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 8)
		split.add_child(col)
	var qt := UIStyle.label(q["q"], 22, UIStyle.TEXT, "heavy")
	qt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(qt)
	var grid := GridContainer.new()
	grid.columns = 2 if wide else 1
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(grid)
	for i in q["choices"].size():
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 18)
		b.text = "%d. %s" % [i + 1, q["choices"][i]]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.set_meta("choice", i)
		var idx: int = i
		var qid: String = q["id"]
		b.disabled = not _feedback.is_empty()
		b.pressed.connect(func(): answer(qid, idx))
		grid.add_child(b)
	if not _feedback.is_empty():
		var ok: bool = _feedback["ok"]
		var msg := ("정답! +%d SP" % _feedback["reward"] if _feedback["reward"] > 0 else "정답!") if ok else "아쉬워요 — 정답은 %d번" % (int(q["answer"]) + 1)
		v.add_child(UIStyle.label(msg, 20, UIStyle.GREEN if ok else UIStyle.ACCENT, "heavy"))
		v.add_child(UIStyle.para(q.get("why", ""), 17, UIStyle.TEXT))
		var nxt := _button("다음 문제", true, func(): _feedback = {}; show_tab("academy"), UIStyle.HIGHLIGHT)
		nxt.size_flags_horizontal = Control.SIZE_SHRINK_END
		v.add_child(nxt)

func answer(qid: String, choice: int) -> void:
	var q := Education.question(qid)
	var ok := Education.grade(qid, choice)
	var reward := GameState.answer_quiz(qid, ok)
	_feedback = {"q": q, "ok": ok, "reward": reward}
	Audio.play("scan_done" if ok else "ui_error", -8.0)
	show_tab("academy")

func _academy_glossary() -> void:
	if not GameState.facts.is_empty():   # fact cards collected from market vendors
		_p("상식 카드 %d장 · 노바 테라 시장 상인에게서 모았어요." % GameState.facts.size(), UIStyle.HIGHLIGHT, 17)
		var fg := _grid()
		for id in GameState.facts:
			var parts: PackedStringArray = String(id).split(":")
			if parts.size() != 3 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
				continue
			var vd: Array = Market.VENDORS[int(parts[1]) % Market.VENDORS.size()]
			var lines: Array = vd[4]
			var fv := _card(fg, UIStyle.HIGHLIGHT, 0.7)
			fv.add_child(UIStyle.label("%s · %s" % [vd[0], vd[1]], 19, UIStyle.TEXT, "heavy"))
			fv.add_child(UIStyle.para(lines[int(parts[2]) % lines.size()], 16, UIStyle.MUTED))
	var g := _grid()
	for e in Education.GLOSSARY:
		var v := _card(g, UIStyle.VIOLET, 0.7)
		v.add_child(UIStyle.label(e["term"], 19, UIStyle.TEXT, "heavy"))
		v.add_child(UIStyle.para(e["desc"], 16, UIStyle.MUTED))

func _academy_lab() -> void:
	_p("탐사정 옆 중력 실험기(10 m 공 낙하)로 행성마다 중력가속도 g를 재 보세요. g = 2h / t²", UIStyle.GREEN, 17)
	for id in Planets.ORDER:
		var p: Dictionary = Planets.ALL[id]
		var e: Dictionary = GameState.experiments.get(id, {})
		var sub := "측정 g = %.2f m/s² · 낙하 %.2f초 · 지구의 %.2f배" % [e["g"], e["t"], e["g"] / GravityLab.EARTH_G] if not e.is_empty() else "미측정 — 이 행성의 탐사정 옆 실험기에서 측정"
		_row("%s · 중력 %.2fG · 몸무게 %d kg" % [p["name"], p["gravity_g"], GravityLab.weight_kg(float(p["gravity_g"]))], sub, "", false, func(): pass, UIStyle.GREEN if not e.is_empty() else UIStyle.MUTED)

# ------------------------------------------------------------------ base-6 obelisk puzzle
func puzzle_question() -> Dictionary:
	return _puzzle_qs[_puzzle_i] if _puzzle_i < _puzzle_qs.size() else {}

func _numeral(digits: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var n := digits.size()
	for i in n:
		var d := int(digits[i])
		var col := VBoxContainer.new()
		col.add_child(UIStyle.plate("○" if d == 0 else "●".repeat(d), UIStyle.HIGHLIGHT, 22))
		if GameState.edu_level != "high":
			col.add_child(UIStyle.label("%d의 자리" % int(pow(6, n - 1 - i)), 16, UIStyle.MUTED))
		row.add_child(col)
	return row

func _tab_puzzle() -> void:
	var v := _card(_content, UIStyle.HIGHLIGHT, 0.95)
	v.add_child(UIStyle.kicker("ARCHITECT NUMERALS · 6진법", UIStyle.HIGHLIGHT))
	v.add_child(UIStyle.label("6진법 오벨리스크", 30, UIStyle.TEXT, "heavy"))
	var help := {"elementary": "설계자는 손가락 여섯 개로 셌어요. ●의 개수가 그 자리의 숫자예요. 오른쪽부터 1, 6, 36의 자리랍니다.",
		"middle": "자리마다 1, 6, 36, 216배가 됩니다. 각 자리 숫자 × 자리값을 모두 더하면 10진법 값이에요.",
		"high": "6진수의 값은 각 자리 숫자에 6의 거듭제곱(1, 6, 36, 216, 1296…)을 곱해 모두 더한 것입니다. 문양을 읽어 10진법으로 바꾸세요."}
	v.add_child(UIStyle.para(help.get(GameState.edu_level, help["middle"]), 17))
	if puzzle_done:
		var paid: bool = _puzzle_ok >= 2
		v.add_child(UIStyle.label("해독 완료 · %d / 3 정답" % _puzzle_ok, 22, UIStyle.GREEN if paid else UIStyle.ACCENT, "heavy"))
		v.add_child(UIStyle.para(_puzzle_note, 17))
		if not paid:
			v.add_child(_button("다시 도전", true, func(): open("puzzle:" + _puzzle_key), UIStyle.HIGHLIGHT))
		return
	var q := puzzle_question()
	v.add_child(UIStyle.label("문양 %d / 3 · %s" % [_puzzle_i + 1, q["ask"]], 19, UIStyle.HIGHLIGHT))
	v.add_child(_numeral(q["digits"]))
	if _puzzle_note != "":
		v.add_child(UIStyle.para(_puzzle_note, 17, UIStyle.MUTED))
	var choices := HFlowContainer.new()
	choices.add_theme_constant_override("h_separation", 10)
	choices.add_theme_constant_override("v_separation", 10)
	for i in q["choices"].size():
		var b := _button(str(q["choices"][i]), true, func(): answer_puzzle(i), UIStyle.PRIMARY)
		b.set_meta("choice", i)
		choices.add_child(b)
	v.add_child(choices)

func answer_puzzle(choice: int) -> void:
	var q := puzzle_question()
	if q.is_empty():
		return
	var ok: bool = int(q["choices"][choice]) == int(q["answer"])
	if ok:
		_puzzle_ok += 1
	var parts := []
	var n: int = q["digits"].size()
	for i in n:
		parts.append("%d×%d" % [q["digits"][i], int(pow(6, n - 1 - i))])
	_puzzle_note = ("정답! " if ok else "아쉬워요. ") + " + ".join(parts) + " = %d" % q["answer"]
	_puzzle_i += 1
	if _puzzle_i >= _puzzle_qs.size():
		puzzle_done = true
		if _puzzle_ok >= 2:
			var key := "poi:" + _puzzle_key
			if not GameState.seen_notes.has(key):
				GameState.seen_notes[key] = true
				var g := GameState.add_rewards(0, int(round(60 * float(GameState.role()["core_mult"]))))
				GameState.add_journal("오벨리스크 해독", "설계자의 6진법 문양을 읽었다. (+%d SP)" % g.y)
				_puzzle_note += "\n문양이 빛나며 신전으로 가는 길을 비춘다. +%d SP" % g.y
			_reveal_temple()
	show_tab("puzzle")
