extends CanvasLayer
## Arcadia terminal: shop & lab / codex / missions & log / planet info / warp (+ ending).
## Opened through Events.open_terminal(tab). Pauses player control while open.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Items = preload("res://data/items.gd")
const Quests = preload("res://data/quests.gd")
const Hazards = preload("res://data/hazards.gd")
const ScienceNotes = preload("res://data/science_notes.gd")

const TABS := [["shop", "상점·정비"], ["codex", "도감"], ["mission", "임무·일지"], ["planet", "행성 정보"], ["warp", "워프"]]

var world: Node = null
var tab := "shop"
var _panel: PanelContainer
var _content: VBoxContainer
var _badge: Label
var _tab_buttons := {}
var _planet_sel := ""

func _ready() -> void:
	layer = 20
	visible = false
	_build()
	Events.open_terminal.connect(open)

func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0.02, 0.05, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIStyle.panel(0.95))
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.offset_left = 40
	_panel.offset_right = -40
	_panel.offset_top = 30
	_panel.offset_bottom = -30
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_panel.add_child(v)
	var head := HBoxContainer.new()
	var title := UIStyle.label("아르카디아 터미널", 20, Color.WHITE)
	title.add_theme_font_override("font", ModelLib.korean_font())
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_badge = UIStyle.label("", 13, UIStyle.CYAN)
	head.add_child(_badge)
	var close := UIStyle.style_button(Button.new(), UIStyle.RED)
	close.text = "닫기 (Tab)"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(close_terminal)
	head.add_child(close)
	v.add_child(head)
	var tabs := HFlowContainer.new()
	tabs.add_theme_constant_override("h_separation", 6)
	for t in TABS:
		var b := UIStyle.style_button(Button.new())
		b.text = t[1]
		b.focus_mode = Control.FOCUS_NONE
		var id: String = t[0]
		b.pressed.connect(func(): show_tab(id))
		tabs.add_child(b)
		_tab_buttons[id] = b
	v.add_child(tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 8)
	scroll.add_child(_content)

func open(t: String = "") -> void:
	if t != "":
		tab = t
	visible = true
	if world:
		world.ui_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	show_tab(tab)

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
		_tab_buttons[id].modulate = Color.WHITE if id == t else Color(1, 1, 1, 0.55)
	for c in _content.get_children():
		c.queue_free()
	_badge.text = "%d CR · %d SP   " % [GameState.credits, GameState.science]
	match t:
		"shop": _tab_shop()
		"codex": _tab_codex()
		"mission": _tab_mission()
		"planet": _tab_planet()
		"warp": _tab_warp()
		"ending": _tab_ending()

# ------------------------------------------------------------------ helpers
func _h(text: String) -> void:
	var l := UIStyle.label(text, 16, UIStyle.AMBER)
	_content.add_child(l)

func _p(text: String, col: Color = UIStyle.TEXT, size: int = 13) -> Label:
	var l := UIStyle.label(text, size, col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(l)
	return l

func _row(text: String, sub: String, btn_text: String, enabled: bool, cb: Callable, col: Color = UIStyle.CYAN) -> void:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UIStyle.panel(0.5))
	var h := HBoxContainer.new()
	pc.add_child(h)
	var vv := VBoxContainer.new()
	vv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vv.add_child(UIStyle.label(text, 14, Color.WHITE))
	var s := UIStyle.label(sub, 12, UIStyle.MUTED)
	s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vv.add_child(s)
	h.add_child(vv)
	if btn_text != "":
		var b := UIStyle.style_button(Button.new(), col)
		b.text = btn_text
		b.disabled = not enabled
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(110, 0)
		b.pressed.connect(cb)
		h.add_child(b)
	_content.add_child(pc)

func _in_hub() -> bool:
	return GameState.current_planet == "novaterra" and (world == null or not world.has_method("in_cave") or not world.in_cave())

# ------------------------------------------------------------------ tabs
func _tab_shop() -> void:
	var hub := _in_hub()
	if not hub:
		_p("상점과 표본 분석소는 노바 테라에서만 이용할 수 있습니다. 탐사정에서 노바 테라로 워프하세요.", UIStyle.AMBER)
	_h("표본 분석소")
	_row("포획 화물 %d개" % GameState.captured.size(), "생포한 생물을 정밀 분석해 크레딧과 과학점수를 얻습니다. 도감에도 등록됩니다.", "모두 분석", hub and GameState.captured.size() > 0, func():
		var n := Shop.analyze_all()
		Events.notify("표본 %d개 분석 완료" % n)
		show_tab("shop"), UIStyle.GREEN)
	_h("빅터의 정비소 — 장비")
	var disc := float(GameState.role()["discount"])
	if disc < 1.0:
		_p("정비사 할인 40% 적용 중", UIStyle.GREEN, 12)
	for cat in [["resist", "위험 저항 장비"], ["gear", "탐사 장비"], ["pod", "탐사정 개조"]]:
		_p(cat[1], UIStyle.CYAN, 13)
		for it in Items.SHOP:
			if it["cat"] != cat[0]:
				continue
			var id: String = it["id"]
			var pr := Shop.price(id)
			var owned := GameState.has_item(id)
			var label: String = "보유" if owned else "%d CR · %d SP" % [pr.x, pr.y]
			_row(it["name"], it["desc"], label, hub and Shop.can_buy(id), func():
				if Shop.buy(id):
					Events.notify("구입: " + it["name"])
					if world and world.player:
						world.player.speed_mult = float(GameState.role()["speed_mult"]) * (1.3 if GameState.has_item("jet_boots") else 1.0)
				show_tab("shop"))

func _tab_codex() -> void:
	_h("생물 도감 (%d / %d)" % [GameState.discovered.size(), Species.ALL.size()])
	for sp in Species.ALL:
		var known: bool = GameState.discovered.has(sp["id"])
		var pl: String = Planets.get_planet(sp["planet"])["name"]
		if known:
			_row("%s  %s" % [sp["name"], sp["latin"]], "%s · %s · 발광 %s · %s\n%s %s" % [pl, sp["biome"], sp["wavelength"], sp["biochem"], sp["desc"], sp["deep_note"]], "", false, func(): pass)
		else:
			_row("??? 미확인 생물", "%s · %s 서식 — 스캐너로 등록하세요" % [pl, sp["biome"]], "", false, func(): pass)
	_h("위험 도감 · 과학 노트")
	var any := false
	for id in ScienceNotes.ALL:
		if GameState.seen_notes.has(id):
			var n: Dictionary = ScienceNotes.ALL[id]
			_row(n["title"], n["body"], "", false, func(): pass)
			any = true
	if not any:
		_p("아직 마주친 위험이 없습니다. 재해를 처음 만나면 여기에 기록됩니다.", UIStyle.MUTED)

func _tab_mission() -> void:
	var ch := Progression.current_chapter()
	if ch.is_empty():
		_h("모든 임무 완수")
		_p(Quests.STARWAY)
	else:
		_h("제%d장 · %s" % [ch["num"], ch["title"]])
		_p("%s: \"%s\"" % [ch["speaker"], ch["transmission"]], UIStyle.CYAN)
		_p("목표: " + ch["desc"], UIStyle.AMBER)
	for sector in Sectors.ORDER:
		var sec: Dictionary = Sectors.ALL[sector]
		if sec["status"] == "signal":
			_p("%s · 신호 해독 중" % sec["name"], UIStyle.VIOLET)
			continue
		_p("%s · 봉인 코어 %d/%d%s" % [sec["name"], Sectors.cores_collected(sector), Sectors.core_total(sector), " · 관문 개방" if Progression.gate_unlocked(sector) else ""], Color.WHITE)
	_h("이야기 진행")
	for c in Progression.chapters():
		var done := Progression.is_complete(c)
		_p("%s 제%d장 %s — %s" % ["●" if done else "○", c["num"], c["title"], c["desc"]], UIStyle.GREEN if done else UIStyle.MUTED, 12)
	_h("탐험 일지")
	if GameState.journal.is_empty():
		_p("아직 기록이 없습니다.", UIStyle.MUTED)
	for e in GameState.journal:
		_row(e["title"], "%s · %s" % [e.get("planet", ""), e.get("body", "")], "", false, func(): pass)

func _tab_planet() -> void:
	if _planet_sel == "":
		_planet_sel = GameState.current_planet
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override("h_separation", 4)
	for id in Planets.ORDER:
		var b := UIStyle.style_button(Button.new(), UIStyle.VIOLET)
		b.text = Planets.ALL[id]["name"]
		b.focus_mode = Control.FOCUS_NONE
		b.modulate = Color.WHITE if id == _planet_sel else Color(1, 1, 1, 0.6)
		var pid: String = id
		b.pressed.connect(func(): _planet_sel = pid; show_tab("planet"))
		bar.add_child(b)
	_content.add_child(bar)
	var p: Dictionary = Planets.ALL[_planet_sel]
	var s: Dictionary = p["science"]
	_h("%s  ·  %s" % [p["name"], p["type_label"]])
	_p(p["desc"])
	_p("성계 %s · 거리 %.1f광년 · 반지름 %s · 자전 %s · 공전 %s" % [s["star_system"], s["dist_ly"], s["radius_km"], s["rot_period"], s["orbit_period"]], UIStyle.MUTED, 12)
	_p("중력 %.2fG · 기압 %.2f atm · 기온 %s · 방사선 %.2fμSv · 자기장 %.1fμT · %s" % [p["gravity_g"], p["pressure_atm"], s["temp_range"], p["base_radiation"], p["base_magnetic"], p["o2_status"]], UIStyle.MUTED, 12)
	var bars := ""
	for a in s["atmo_bars"]:
		bars += "%s %d%%   " % [a[0], a[1]]
	_p("대기: " + bars, UIStyle.CYAN, 12)
	_p("지질: " + s["geology"], UIStyle.TEXT, 12)
	_p("과학 메모: " + s["lore"], UIStyle.AMBER, 12)
	if p["river"]["kind"] != "":
		_h("위험 지형")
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
		_p("워프는 탐사정 근처에서만 가능합니다. (동굴 밖, 착륙선 옆으로 가세요)", UIStyle.AMBER)
	for id in Planets.ORDER:
		var p: Dictionary = Planets.ALL[id]
		var locked: bool = Sectors.is_gate(id) and not Progression.gate_unlocked(Sectors.of_planet(id))
		var stars := "★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "거점"
		var status := []
		if GameState.cores.has(id):
			status.append("코어 회수")
		if GameState.visited.has(id):
			status.append("방문")
		if locked:
			status.append("잠김 — 성계 코어 %d개 필요" % Sectors.core_total(Sectors.of_planet(id)))
		var missing := []
		for r in p["recommended"]:
			if not GameState.has_item(r):
				missing.append(Items.by_id(r)["name"])
		var sub := "%s · 난이도 %s%s%s" % [p["type_label"], stars, ("  · " + ", ".join(status)) if not status.is_empty() else "", ("\n권장 장비 없음: " + ", ".join(missing)) if not missing.is_empty() else ""]
		var here: bool = id == GameState.current_planet
		var pid: String = id
		_row(p["name"], sub, "현재 위치" if here else "워프", near_pod and not locked and not here, func():
			close_terminal()
			if world and world.has_method("request_warp"):
				world.request_warp(pid), UIStyle.VIOLET)

func _tab_ending() -> void:
	_h("별길이 열렸다")
	_p(Quests.STARWAY, Color.WHITE, 15)
	_p("도감 %d/%d · 회수한 코어 %d · 분석 표본 %d · 방문 행성 %d" % [GameState.discovered.size(), Species.ALL.size(), GameState.cores.size(), GameState.analyzed_count, GameState.visited.size()], UIStyle.CYAN)
	for sector in Sectors.ORDER:
		if Sectors.ALL[sector]["status"] == "signal":
			_p("다음 신호 · %s — %s" % [Sectors.name_of(sector), Sectors.ALL[sector]["desc"]], UIStyle.VIOLET)
	_p("탐사는 계속할 수 있습니다. 남은 생물을 모두 기록해 보세요.", UIStyle.MUTED)
