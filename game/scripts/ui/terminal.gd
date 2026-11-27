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

const TABS := [["shop", "상점·정비"], ["codex", "도감"], ["mission", "임무·일지"], ["planet", "행성 정보"], ["warp", "워프"]]
const CAT_COLOR := {"resist": UIStyle.HIGHLIGHT, "gear": UIStyle.PRIMARY, "pod": UIStyle.VIOLET}

var world: Node = null
var tab := "shop"
var _frame: PanelContainer
var _body: BoxContainer
var _rail: BoxContainer
var _content: VBoxContainer
var _badge: Label
var _tab_buttons := {}
var _planet_sel := ""
var _narrow := false

func _ready() -> void:
	layer = 20
	visible = false
	_build()
	Events.open_terminal.connect(open)
	get_viewport().size_changed.connect(_apply_layout)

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
	var title := UIStyle.label("아르카디아 터미널", 26, UIStyle.TEXT, "heavy")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	head.add_child(title)
	_badge = UIStyle.label("", 22, UIStyle.HIGHLIGHT, "display")
	head.add_child(_badge)
	var close := UIStyle.style_button(Button.new(), UIStyle.ACCENT)
	close.text = "닫기"
	close.tooltip_text = "Tab / Esc"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_terminal)
	head.add_child(close)
	v.add_child(head)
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
	_body.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	scroll.add_child(_content)
	_apply_layout()

## Wide: tab rail on the left. Narrow (portrait phones): tabs in a row above the content.
func _apply_layout() -> void:
	var sz := get_viewport().get_visible_rect().size
	_narrow = sz.x < 1000.0
	var m := 12.0 if _narrow else 24.0
	_frame.offset_left = m
	_frame.offset_top = m
	_frame.offset_right = -m
	_frame.offset_bottom = -m
	_body.vertical = _narrow
	_rail.vertical = not _narrow
	for id in _tab_buttons:
		var b: Button = _tab_buttons[id]
		b.custom_minimum_size = Vector2(UIStyle.TOUCH + 16, UIStyle.TOUCH) if _narrow else Vector2(220, 58)
		b.add_theme_font_size_override("font_size", 17 if _narrow else 20)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _narrow else Control.SIZE_FILL
		for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			var sb: StyleBox = b.get_theme_stylebox(st)
			if sb:
				sb.content_margin_left = 8.0 if _narrow else 24.0
				sb.content_margin_right = 8.0 if _narrow else 24.0
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER if _narrow else HORIZONTAL_ALIGNMENT_LEFT

func open(t: String = "") -> void:
	if t != "":
		tab = t
	visible = true
	if world:
		world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_apply_layout()
	show_tab(tab)
	UIStyle.slide_in(_frame, 0.0, Vector2(0, 24), 0.28)

func close_terminal() -> void:
	visible = false
	if world:
		world.ui_open = false

func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("terminal") or event.is_action_pressed("pause")):
		close_terminal()
		get_viewport().set_input_as_handled()

func show_tab(t: String) -> void:
	tab = t
	for id in _tab_buttons:
		_tab_buttons[id].set_pressed_no_signal(id == t)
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
	var cards := []
	for c in _content.get_children():
		if c is GridContainer:
			cards.append_array(c.get_children())
		else:
			cards.append(c)
	UIStyle.stagger(cards.slice(0, 18), 0.04, 0.04)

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
	return GameState.current_planet == "novaterra" and (world == null or not world.has_method("in_cave") or not world.in_cave())

# ------------------------------------------------------------------ tabs
func _tab_shop() -> void:
	var hub := _in_hub()
	if not hub:
		_p("상점과 표본 분석소는 노바 테라에서만 이용할 수 있습니다. 탐사정에서 노바 테라로 워프하세요.", UIStyle.HIGHLIGHT)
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
		_p("정비사 할인 40% 적용 중", UIStyle.GREEN, 17)
	for cat in [["resist", "위험 저항 장비"], ["gear", "탐사 장비"], ["pod", "탐사정 개조"]]:
		_h(cat[1], CAT_COLOR[cat[0]])
		var g := _grid()
		for it in Items.SHOP:
			if it["cat"] == cat[0]:
				_item_card(g, it, hub, CAT_COLOR[cat[0]])

func _item_card(g: GridContainer, it: Dictionary, hub: bool, col: Color) -> void:
	var id: String = it["id"]
	var pr := Shop.price(id)
	var owned := GameState.has_item(id)
	var v := _card(g, col)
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
	if owned:
		tv.add_child(UIStyle.kicker("OWNED · 보유", UIStyle.GREEN))
	else:
		var price := HBoxContainer.new()
		price.add_theme_constant_override("separation", 10)
		price.add_child(UIStyle.label("%d CR" % pr.x, 18, UIStyle.HIGHLIGHT, "display"))
		price.add_child(UIStyle.label("%d SP" % pr.y, 18, UIStyle.PRIMARY, "display"))
		tv.add_child(price)
	top.add_child(tv)
	var desc := UIStyle.para(it["desc"], 16, UIStyle.MUTED)
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(desc)
	var b := _button("보유 중" if owned else "구입", hub and Shop.can_buy(id), func():
		if Shop.buy(id):
			Events.notify_icon("구입: " + it["name"], Items.icon_path(id))
			if world and world.player:
				world.player.speed_mult = float(GameState.role()["speed_mult"]) * (1.3 if GameState.has_item("jet_boots") else 1.0)
		show_tab("shop"), col)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(b)

func _tab_codex() -> void:
	_h("생물 도감 %d / %d" % [GameState.discovered.size(), Species.ALL.size()])
	var g := _grid()
	for sp in Species.ALL:
		var known: bool = GameState.discovered.has(sp["id"])
		var pl: String = Planets.get_planet(sp["planet"])["name"]
		var v := _card(g, Color(sp["color"]) if known else UIStyle.MUTED, 0.9 if known else 0.6)
		if known:
			v.add_child(UIStyle.label(sp["name"], 20, UIStyle.TEXT, "heavy"))
			v.add_child(UIStyle.label(sp["latin"], 16, UIStyle.MUTED, "label"))
			v.add_child(UIStyle.para("%s · %s · 발광 %s · %s" % [pl, sp["biome"], sp["wavelength"], sp["biochem"]], 16, UIStyle.PRIMARY))
			v.add_child(UIStyle.para("%s %s" % [sp["desc"], sp["deep_note"]], 16, UIStyle.TEXT))
		else:
			v.add_child(UIStyle.label("??? 미확인 생물", 20, UIStyle.MUTED, "heavy"))
			v.add_child(UIStyle.para("%s · %s 서식 — 스캐너로 등록하세요" % [pl, sp["biome"]], 16, UIStyle.MUTED))
	_h("위험 도감 · 과학 노트", UIStyle.HIGHLIGHT)
	var any := false
	for id in ScienceNotes.ALL:
		if GameState.seen_notes.has(id):
			var n: Dictionary = ScienceNotes.ALL[id]
			_row(n["title"], n["body"], "", false, func(): pass, UIStyle.HIGHLIGHT)
			any = true
	if not any:
		_p("아직 마주친 위험이 없습니다. 재해를 처음 만나면 여기에 기록됩니다.", UIStyle.MUTED)

func _tab_mission() -> void:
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
		sv.add_child(UIStyle.label("%s · 봉인 코어 %d/%d%s" % [sec["name"], got, total, "  · 관문 개방" if Progression.gate_unlocked(sector) else ""], 20, UIStyle.TEXT, "heavy"))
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
	v.add_child(UIStyle.kicker(p["short_name"], UIStyle.VIOLET))
	v.add_child(UIStyle.label(p["name"], 32, UIStyle.TEXT, "heavy"))
	v.add_child(UIStyle.para(p["type_label"], 18, UIStyle.VIOLET))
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

func _tab_warp() -> void:
	var near_pod: bool = world != null and world.has_method("near_pod") and world.near_pod()
	if not near_pod:
		_p("워프는 탐사정 근처에서만 가능합니다. (동굴 밖, 착륙선 옆으로 가세요)", UIStyle.HIGHLIGHT)
	var g := _grid()
	for id in Planets.ORDER:
		var p: Dictionary = Planets.ALL[id]
		var locked: bool = Sectors.is_gate(id) and not Progression.gate_unlocked(Sectors.of_planet(id))
		var here: bool = id == GameState.current_planet
		var v := _card(g, UIStyle.ACCENT if locked else UIStyle.VIOLET, 0.9)
		v.add_child(UIStyle.kicker(p["short_name"], UIStyle.VIOLET))
		v.add_child(UIStyle.label(p["name"], 22, UIStyle.TEXT, "heavy"))
		v.add_child(UIStyle.label("★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "거점", 18, UIStyle.HIGHLIGHT))
		v.add_child(UIStyle.para(p["type_label"], 16, UIStyle.MUTED))
		var status := []
		if GameState.cores.has(id):
			status.append("코어 회수")
		if GameState.visited.has(id):
			status.append("방문")
		if locked:
			status.append("잠김 — 성계 코어 %d개 필요" % Sectors.core_total(Sectors.of_planet(id)))
		if not status.is_empty():
			v.add_child(UIStyle.para(" · ".join(status), 16, UIStyle.ACCENT if locked else UIStyle.GREEN))
		var missing := []
		for r in p["recommended"]:
			if not GameState.has_item(r):
				missing.append(Items.by_id(r)["name"])
		if not missing.is_empty():
			v.add_child(UIStyle.para("권장 장비 없음: " + ", ".join(missing), 16, UIStyle.HIGHLIGHT))
		var pid: String = id
		var b := _button("현재 위치" if here else "워프", near_pod and not locked and not here, func():
			close_terminal()
			if world and world.has_method("request_warp"):
				world.request_warp(pid), UIStyle.VIOLET)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
		v.add_child(b)

func _tab_ending() -> void:
	var v := _card(_content, UIStyle.HIGHLIGHT, 0.95)
	v.add_child(UIStyle.kicker("STARWAY OPEN", UIStyle.HIGHLIGHT))
	v.add_child(UIStyle.label("별길이 열렸다", 48, UIStyle.TEXT, "heavy"))
	v.add_child(UIStyle.para(Quests.STARWAY, 20))
	_p("도감 %d/%d · 회수한 코어 %d · 분석 표본 %d · 방문 행성 %d" % [GameState.discovered.size(), Species.ALL.size(), GameState.cores.size(), GameState.analyzed_count, GameState.visited.size()], UIStyle.PRIMARY)
	for sector in Sectors.ORDER:
		if Sectors.ALL[sector]["status"] == "signal":
			_p("다음 신호 · %s — %s" % [Sectors.name_of(sector), Sectors.ALL[sector]["desc"]], UIStyle.VIOLET)
	_p("탐사는 계속할 수 있습니다. 남은 생물을 모두 기록해 보세요.", UIStyle.MUTED)
