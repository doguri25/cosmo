extends Control
## Title (spec v2 §5): huge title, big role cards, starting-planet cards, a big start
## button; sections slide in one after another. Also: continue / replay intro / quality.
## Spec v4 §9: a mode choice — story mode (each role's protagonist, story and missions; starts
## at Nova Terra) or free exploration (the game as before) — each with its own save slot.

const Roles = preload("res://data/roles.gd")
const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")

var standalone := false
var selected_role := "researcher"
var selected_planet := "novaterra"
var selected_region := "main"      # v4 §7: start planet -> region
var selected_mode := "free"
var mode_buttons := {}
var continue_button: Button
var _hero_labels := {}             # role id -> protagonist name label (story mode)
var _planet_nodes: Array = []      # start-planet header and cards (free exploration only)
var _story_note: Label
var role_buttons := {}
var planet_buttons := {}
var region_buttons := {}
var _region_row: HFlowContainer
var level_buttons := {}
var _bg: TextureRect
var _t := 0.0
var _quality_btn: Button
var sound_button: Button           # spec v3.2 §3.3: opens the sound settings
var _sound_panel: SoundPanel
var _start_btn: Button
var confirm_pending := false
var _sections: Array = []
var _narrow := false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	Controls.ensure_actions()
	selected_role = GameState.role_id
	selected_mode = GameState.mode if GameState.MODES.has(GameState.mode) else "free"
	_build()
	get_viewport().size_changed.connect(_on_resize)
	if not standalone:
		WebHooks.mark("title")
		# v4.2 §8 (T7b): the world's shaders warm behind this screen while the explorer chooses
		if not get_tree().has_meta("no_prewarm"):   # (perf ?prewarm=0: the screen without it)
			start_warmup()
		var auto: Dictionary = get_tree().get_meta("title_autostart", {})
		if not auto.is_empty():   # perf (?title_dwell=): this screen for that many wall-clock ms, then the planet
			get_tree().remove_meta("title_autostart")
			selected_planet = auto["planet"]
			var until: int = Time.get_ticks_msec() + int(auto["dwell_ms"])
			var check := func():
				if Time.get_ticks_msec() >= until and is_inside_tree():
					_go(auto["planet"])
			get_tree().process_frame.connect(check)
			tree_exiting.connect(func(): get_tree().process_frame.disconnect(check))

## The shader warm-up behind this screen, paced (WarmupPre), resting while the sections slide in.
func start_warmup() -> WarmupPre:
	var pre := WarmupPre.new()
	pre.planet_of = warm_planet
	pre.gate = warm_gate
	pre.stage_now = not rests_on_intro()   # v4.7.1 P6: resting, it sets nothing up and draws no 3D frame
	add_child(pre)
	return pre

## v4.6 P: no warm frame while the sections slide in (on a first run a compile is a real one and showed
## as a stall in the motion), and none at all on the planet the intro warmed at its held cuts:
## the title answers at once while the explorer chooses, and the landing's loading screen takes what is
## left. Otherwise (a later visit, an intro skipped before its first cut) the title's pacing.
func warm_gate() -> int:
	if sliding():
		return WarmupPre.NONE
	return WarmupPre.NONE if rests_on_intro() else WarmupPre.PACED

## v4.6 review: rests only on the planet the intro warmed (free mode offers every planet: another one is
## warmed here, or its draws compile in the first minute of play), and only after an intro that ran to its
## end (one skipped part-way warmed little).
func rests_on_intro() -> bool:
	return Warmup.cut_proxies > 0 and Warmup.cut_planet != "" and Warmup.cut_planet == warm_planet()

## The start planet a new or continued game in the chosen mode lands on (what the warm-up warms).
func warm_planet() -> String:
	return "novaterra" if selected_mode == "story" else (String(GameState.current_planet) if GameState.slot_progress(selected_mode) else selected_planet)

func sliding() -> bool:
	for c in _sections:
		if is_instance_valid(c) and c.has_meta("slide_tween"):
			var tw = c.get_meta("slide_tween")
			if tw is Tween and (tw as Tween).is_valid() and (tw as Tween).is_running():
				return true
	return false

## Single-column (phones in portrait, narrow windows) or two-column layout.
func is_portrait() -> bool:
	return _narrow

## Rotating a phone or resizing the window across the breakpoint rebuilds the screen.
func _on_resize() -> void:
	if (get_viewport().get_visible_rect().size.x < 1000.0) != _narrow:
		_build()

func _build() -> void:
	for c in get_children():
		if c is WarmupPre:
			continue   # (the shader warm-up behind the screen goes on)
		remove_child(c)
		c.queue_free()
	role_buttons.clear()
	mode_buttons.clear()
	_hero_labels.clear()
	planet_buttons.clear()
	level_buttons.clear()
	_sections.clear()
	confirm_pending = false
	var narrow := get_viewport().get_visible_rect().size.x < 1000.0
	_narrow = narrow
	var bgc := ColorRect.new()
	bgc.color = UIStyle.BG
	bgc.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bgc)
	_bg = TextureRect.new()
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	if ResourceLoader.exists("res://assets/intro/shot6_bg.png"):
		_bg.texture = load("res://assets/intro/shot6_bg.png")
	add_child(_bg)
	add_child(_shade(narrow))
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	UIStyle.touch_scroll(scroll)
	add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24 if narrow else 56)
	scroll.add_child(margin)
	var cols := BoxContainer.new()
	cols.vertical = narrow
	cols.add_theme_constant_override("separation", 40)
	margin.add_child(cols)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 16)
	left.custom_minimum_size = Vector2(0 if narrow else 470, 0)
	cols.add_child(left)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if narrow:
		cols.add_child(v)

	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 2)
	head.add_child(UIStyle.kicker("EXO-LENS ARCADIA", UIStyle.PRIMARY, 20))
	var title := UIStyle.label("설계자의 별길", 52 if narrow else 64, Color.WHITE, "heavy")
	title.add_theme_color_override("font_shadow_color", Color(UIStyle.ACCENT, 0.55))
	title.add_theme_constant_override("shadow_offset_x", 4)
	title.add_theme_constant_override("shadow_offset_y", 4)
	head.add_child(title)
	var sub := HBoxContainer.new()
	sub.add_theme_constant_override("separation", 12)
	sub.add_child(UIStyle.plate("STARWAY", UIStyle.ACCENT, 18, "display"))
	sub.add_child(UIStyle.label("사라진 문명이 남긴 길을 연다", 20, UIStyle.TEXT, "heavy"))
	head.add_child(sub)
	var story := UIStyle.para("사라진 문명 '설계자'가 은하 곳곳에 생명과 봉인 코어를 숨겼다. 생물을 조사하고, 위험한 강과 재해를 돌파해, 동굴 속 코어를 모아 설계자의 별길을 한 구간씩 열어라.", 19, UIStyle.TEXT)
	story.custom_minimum_size = Vector2(0, 0)
	head.add_child(story)
	_section(left, head)
	if not narrow:
		cols.add_child(v)

	_section(v, _header("00", "플레이 방식", "MODE"))
	var modes := GridContainer.new()
	modes.columns = 2
	modes.add_theme_constant_override("h_separation", 12)
	modes.add_theme_constant_override("v_separation", 12)
	_section(v, modes)
	for m in [["story", "스토리 모드", "직업마다 다른 주인공의 이야기와 임무", UIStyle.ACCENT], ["free", "자유 탐사", "정해진 이야기 없이 별길을 자유롭게", UIStyle.PRIMARY]]:
		var mb := _card_button(Vector2(0, 92), m[3])
		var mi: VBoxContainer = mb.get_child(0)
		mi.add_child(UIStyle.label(m[1], 24, UIStyle.TEXT, "heavy"))
		mi.add_child(UIStyle.para(m[2], 16, m[3]))
		var mid: String = m[0]
		mb.pressed.connect(func(): select_mode(mid))
		modes.add_child(mb)
		mode_buttons[mid] = mb

	_section(v, _header("01", "역할 선택", "ROLE"))
	var grid := GridContainer.new()
	grid.columns = 2 if narrow else 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	_section(v, grid)
	for id in Roles.ORDER:
		var r: Dictionary = Roles.ALL[id]
		var b := _card_button(Vector2(0, 104))
		b.tooltip_text = r["motive"]
		var card: VBoxContainer = b.get_child(0)
		var row := HBoxContainer.new()   # spec v4 §3: the protagonist's portrait on the role card
		row.add_theme_constant_override("separation", 12)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(row)
		var pic_path := "res://assets/portraits/%s.png" % id
		if ResourceLoader.exists(pic_path):
			var pic := TextureRect.new()
			pic.name = "Portrait"
			pic.texture = load(pic_path)
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			pic.custom_minimum_size = Vector2(80, 80)
			pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(pic)
		var inner := VBoxContainer.new()
		inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(inner)
		inner.add_child(UIStyle.label(r["title"], 24, UIStyle.TEXT, "heavy"))
		var hero := StoryBook.hero(id)
		var hn := UIStyle.label("%s · %d세" % [hero.get("name", ""), int(hero.get("age", 0))], 18, UIStyle.ACCENT, "heavy")
		inner.add_child(hn)
		_hero_labels[id] = hn
		var bonus := UIStyle.para(r["bonus"], 16, UIStyle.PRIMARY)
		inner.add_child(bonus)
		var rid: String = id
		b.pressed.connect(func(): select_role(rid))
		grid.add_child(b)
		role_buttons[id] = b

	var planet_head := v.get_child_count()
	_section(v, _header("02", "출발 행성", "LANDING · 처음이라면 노바 테라"))
	var pr := HFlowContainer.new()
	pr.add_theme_constant_override("h_separation", 10)
	pr.add_theme_constant_override("v_separation", 10)
	_section(v, pr)
	for id in Sectors.start_planets("free"):   # free exploration starts on any planet but a gate (v4.6 §F)
		var p: Dictionary = Planets.ALL[id]
		var b := _card_button(Vector2(220 if not narrow else 236, 84), UIStyle.VIOLET)
		var inner: VBoxContainer = b.get_child(0)
		var prow := HBoxContainer.new()   # v4 §8: the planet icon on its card
		prow.add_theme_constant_override("separation", 10)
		prow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		prow.add_child(PlanetIcon.make(id, 60.0))
		var ptv := VBoxContainer.new()
		ptv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ptv.add_child(UIStyle.label(p["name"], 20, UIStyle.TEXT, "heavy"))
		ptv.add_child(UIStyle.label("★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "거점", 16, UIStyle.HIGHLIGHT))
		prow.add_child(ptv)
		inner.add_child(prow)
		var pid: String = id
		b.pressed.connect(func(): select_planet(pid))
		pr.add_child(b)
		planet_buttons[id] = b
	_region_row = HFlowContainer.new()
	_region_row.add_theme_constant_override("h_separation", 8)
	_region_row.add_theme_constant_override("v_separation", 8)
	_section(v, _region_row)
	_build_region_row()
	_planet_nodes = [v.get_child(planet_head), pr, _region_row]   # free exploration only (story starts at Nova Terra)
	_story_note = UIStyle.para("스토리 모드는 노바 테라에서 시작합니다. 주인공의 동기와 말투, 고유 임무가 막마다 이어지고, 선택에 따라 결말이 달라집니다.", 17, UIStyle.ACCENT)
	_section(v, _story_note)

	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 12)
	actions.add_theme_constant_override("v_separation", 12)
	_section(v if narrow else left, actions)
	var start := UIStyle.cta_button(Button.new(), UIStyle.ACCENT, 28)
	_start_btn = start
	start.text = "새 탐사 시작"
	start.custom_minimum_size = Vector2(320 if narrow else 470, 72)
	start.pressed.connect(new_game)
	actions.add_child(start)
	continue_button = UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 22)   # shown when the chosen mode's slot has a game
	continue_button.custom_minimum_size = Vector2(260 if narrow else 470, 64)
	continue_button.pressed.connect(continue_game)
	actions.add_child(continue_button)
	var replay := UIStyle.style_button(Button.new(), UIStyle.VIOLET)
	replay.text = "인트로 다시 보기"
	replay.custom_minimum_size = Vector2(0, 56)
	replay.pressed.connect(func(): if not standalone: get_tree().change_scene_to_file("res://scenes/intro.tscn"))
	actions.add_child(replay)
	_quality_btn = UIStyle.style_button(Button.new(), UIStyle.MUTED)
	_quality_btn.custom_minimum_size = Vector2(0, 56)
	_quality_btn.pressed.connect(func():
		GameState.quality = "low" if GameState.quality == "high" else "high"
		_refresh())
	actions.add_child(_quality_btn)
	sound_button = UIStyle.style_button(Button.new(), UIStyle.MUTED)
	sound_button.custom_minimum_size = Vector2(0, 56)
	sound_button.pressed.connect(open_sound)
	actions.add_child(sound_button)
	var lv_row := HFlowContainer.new()
	lv_row.add_theme_constant_override("h_separation", 8)
	lv_row.add_theme_constant_override("v_separation", 8)
	var lk := UIStyle.kicker("학습 수준", UIStyle.GREEN)
	lk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lv_row.add_child(lk)
	for lv in ["elementary", "middle", "high"]:
		var b := UIStyle.style_button(Button.new(), UIStyle.GREEN, 17)
		b.text = {"elementary": "초등", "middle": "중등", "high": "고등"}[lv]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		var l: String = lv
		b.pressed.connect(func(): select_level(l))
		lv_row.add_child(b)
		level_buttons[lv] = b
	_section(v if narrow else left, lv_row)
	var keys := UIStyle.para("조작: WASD 이동 · 화살표 시점 (C 마우스 고정) · 좌클릭/Q 장비 사용 · E 상호작용 · 1/2/3 장비 · M 지도 · T 터미널 · F 손전등 · H 조작법", 16, UIStyle.MUTED)
	if InputMode.is_mobile_device():   # v4.4: a phone or tablet: its touch controls instead of the keys
		keys.text = "조작: 왼쪽 아래를 끌어 이동 · 오른쪽을 끌어 시점 · 사용·상호·점프 버튼 · 지도·터미널은 레이더 아래 버튼"
	_section(v if narrow else left, keys)
	UIStyle.fit_tree(self)   # v4.4: finger-sized on a phone
	_refresh()
	UIStyle.stagger(_sections, 0.05, UIStyle.STAGGER)

## Left-to-right darkening so text stays readable over the key art.
func _shade(narrow: bool) -> TextureRect:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	g.colors = PackedColorArray([Color(UIStyle.BG, 0.94), Color(UIStyle.BG, 0.78 if narrow else 0.6), Color(UIStyle.BG, 0.55 if narrow else 0.15)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(1, 0)
	var tr := TextureRect.new()
	tr.texture = gt
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr

func _section(parent: Node, c: Control) -> void:
	parent.add_child(c)
	_sections.append(c)

func _header(num: String, ko: String, en: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	h.add_child(UIStyle.plate(num, UIStyle.HIGHLIGHT, 22, "display"))
	h.add_child(UIStyle.label(ko, 26, UIStyle.TEXT, "heavy"))
	var k := UIStyle.kicker(en, UIStyle.MUTED)
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(k)
	return h

## Selectable card: dark slanted plate, glowing border when chosen (text stays light).
func _card_button(min_size: Vector2, col: Color = UIStyle.PRIMARY) -> Button:
	var b := UIStyle.style_button(Button.new(), col)
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(min_size.x, maxf(min_size.y, UIStyle.finger))   # v4.4: finger-sized on a phone
	b.set_meta("base_h", b.custom_minimum_size.y)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var normal := UIStyle.slant(Color(UIStyle.PANEL, 0.86), Color(col, 0.45), 2, 26.0, 10.0)
	var hover := UIStyle.slant(Color(UIStyle.PANEL, 0.95), col, 2, 26.0, 10.0)
	var chosen := UIStyle.slant(Color(col.darkened(0.55), 0.95), col, 3, 26.0, 10.0)
	chosen.shadow_color = Color(col, 0.5)
	chosen.shadow_size = 14
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", chosen)
	b.add_theme_stylebox_override("hover_pressed", chosen)
	var inner := VBoxContainer.new()
	inner.set_anchors_preset(Control.PRESET_FULL_RECT)
	inner.offset_left = 28
	inner.offset_right = -20
	inner.offset_top = 8
	inner.offset_bottom = -8
	inner.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(inner)
	return b

func select_mode(m: String) -> void:
	if not GameState.MODES.has(m):
		return
	selected_mode = m
	confirm_pending = false
	_refresh()

func select_role(id: String) -> void:
	selected_role = id
	_refresh()

func select_level(id: String) -> void:
	GameState.set_edu_level(id)
	_refresh()

func select_planet(id: String) -> void:
	if id != selected_planet:
		selected_region = "main"
	selected_planet = id
	_build_region_row()
	_refresh()

func select_region(id: String) -> void:
	if Regions.has_region(selected_planet, id):
		selected_region = id
	_refresh()

## Region chips of the chosen start planet (v4 §7: planet -> region).
func _build_region_row() -> void:
	if _region_row == null:
		return
	for c in _region_row.get_children():
		_region_row.remove_child(c)
		c.queue_free()
	region_buttons.clear()
	var k := UIStyle.kicker("지역", UIStyle.GREEN)
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_region_row.add_child(k)
	for r in Regions.list(selected_planet):
		var b := UIStyle.style_button(Button.new(), UIStyle.GREEN, 17)
		b.text = r["name"]
		b.tooltip_text = r["desc"]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		var rid: String = r["id"]
		b.pressed.connect(func(): select_region(rid))
		_region_row.add_child(b)
		region_buttons[rid] = b

func _refresh() -> void:
	for id in role_buttons:
		role_buttons[id].set_pressed_no_signal(id == selected_role)
	for id in planet_buttons:
		planet_buttons[id].set_pressed_no_signal(id == selected_planet)
	for id in region_buttons:
		region_buttons[id].set_pressed_no_signal(id == selected_region)
	for id in level_buttons:
		level_buttons[id].set_pressed_no_signal(id == GameState.edu_level)
	_refresh_mode()
	if _quality_btn:
		_quality_btn.text = "그래픽 · %s" % ("높음" if GameState.quality == "high" else "낮음 (모바일)")
	if sound_button:
		sound_button.text = "소리 설정 · 음소거" if GameState.audio["muted"] == true else "소리 설정"

## Mode cards, protagonist names, start planets (free only) and the slot's continue button.
func _refresh_mode() -> void:
	var story := selected_mode == "story"
	for id in mode_buttons:
		mode_buttons[id].set_pressed_no_signal(id == selected_mode)
	for id in _hero_labels:
		_hero_labels[id].visible = story
	for n in _planet_nodes:
		if is_instance_valid(n):
			n.visible = not story
	if _story_note:
		_story_note.visible = story
	if _start_btn and not confirm_pending:
		_start_btn.text = "새 이야기 시작" if story else "새 탐사 시작"
	if continue_button:
		var d := GameState.peek_slot(selected_mode)
		continue_button.visible = GameState.slot_progress(selected_mode)
		var pname: String = Regions.full_name(String(d.get("current_planet", "novaterra")), String(d.get("current_region", "main")))
		if story:
			continue_button.text = "이어하기 · %s · %s" % [StoryBook.hero(String(d.get("role_id", ""))).get("name", "스토리"), pname]
		else:
			continue_button.text = "이어하기 · %s" % pname

## Sound settings over the title (saved when closed).
func open_sound() -> void:
	if is_instance_valid(_sound_panel):
		return
	_sound_panel = SoundPanel.new()
	_sound_panel.closed.connect(_refresh)
	add_child(_sound_panel)

func _process(dt: float) -> void:
	_t += dt
	_bg.pivot_offset = size * 0.5
	_bg.scale = Vector2.ONE * (1.05 + sin(_t * 0.05) * 0.04)
	_fit_cards()

## Card text lives in a free child of the button, so grow each card to its wrapped text.
func _fit_cards() -> void:
	for b in role_buttons.values() + planet_buttons.values() + mode_buttons.values():
		var inner: Control = b.get_child(0)
		var need := maxf(float(b.get_meta("base_h")), inner.get_combined_minimum_size().y + 16.0)
		if not is_equal_approx(b.custom_minimum_size.y, need):
			b.custom_minimum_size.y = need

## Enter: continue a saved game, or start a new one (spec v3.1 §5).
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER):
		if GameState.slot_progress(selected_mode):
			continue_game()
		else:
			new_game()
		get_viewport().set_input_as_handled()

func new_game() -> void:
	if GameState.slot_progress(selected_mode) and not confirm_pending:
		confirm_pending = true
		_start_btn.text = "기존 기록을 덮어씁니다 — 한 번 더 누르면 시작"
		return
	confirm_pending = false
	var seen := GameState.intro_seen
	var q := GameState.quality
	var lv := GameState.edu_level
	GameState.reset()
	GameState.intro_seen = seen
	GameState.quality = q
	GameState.edu_level = lv
	GameState.role_id = selected_role
	GameState.current_planet = selected_planet
	GameState.current_region = selected_region
	if selected_mode == "story":   # spec v4 §9: a role's story starts at Nova Terra
		GameState.start_story(selected_role)
		GameState.current_planet = "novaterra"
		GameState.current_region = "main"
	Story.director.reset_runtime()
	GameState.save_game()
	_go(GameState.current_planet, GameState.current_region)

func continue_game() -> void:
	var q := GameState.quality
	var lv := GameState.edu_level   # the level picked on this screen wins over the save
	GameState.mode = selected_mode
	GameState.load_game()
	Story.director.reset_runtime()
	GameState.quality = q
	GameState.edu_level = lv
	GameState.save_game()
	_go(GameState.current_planet, GameState.current_region)

func _go(planet: String, region: String = "main") -> void:
	if standalone:
		return
	var t := get_tree()
	t.set_meta("next_planet", planet)
	t.set_meta("next_region", region)
	t.set_meta("spawn_at", "")
	# v4.5 §1: covered first (a press shows at once); the planet's loading screen takes its place
	SceneCover.change_scene(t, "res://scenes/world.tscn", "착륙 준비 중…")
