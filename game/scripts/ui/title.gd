extends Control
## Title (v4.8 U1). First screen: the name of the game and big buttons — `이어하기` (where, who, how long
## ago) with a saved game, `새로 시작` without one — and `설정`. A new game is chosen one question at a
## time: ① 방식 (스토리 · 자유) → ② 역할 → ③ 출발 행성 (free exploration only; the story starts at Nova
## Terra). `이전` and `다음` stay at the bottom edge whatever the screen's size; the last `다음` is `출발`.
## (Until v4.7.1 everything stood on one long page, and the start button was at its very end on a phone.)
## Each mode has its own save slot (spec v4 §9). Keys: arrows choose, Enter goes on, Esc goes back.

const Roles = preload("res://data/roles.gd")
const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")

const STEPS := {"story": ["mode", "role"], "free": ["mode", "role", "planet"]}
const STEP_NAME := {"mode": "방식", "role": "역할", "planet": "출발 행성"}
const STEP_ASK := {"mode": "어떻게 탐험할까요?", "role": "누구로 떠날까요?", "planet": "어디에 먼저 내릴까요?"}
const MODE_NAME := {"story": "스토리", "free": "자유 탐사"}
const CHANGE_SEC := 0.18   # one page to the next (never waited for: the buttons work at once)

var standalone := false
var page := "home"                 # "home" or the step shown: "mode" | "role" | "planet"
var selected_role := "researcher"
var selected_planet := "novaterra"
var selected_region := "main"      # v4 §7: start planet -> region
var selected_mode := "free"
var mode_buttons := {}
var continue_button: Button        # the game played last
var continue_buttons := {}         # mode -> its button, for each slot with a game
var new_button: Button
var settings_button: Button
var role_buttons := {}
var planet_buttons := {}
var region_buttons := {}
var confirm_pending := false       # the overwrite question is up
var _confirm: UIKit.Confirm
var _settings: Control
var _home: Control
var _flow: Control
var _pages := {}                   # step -> its ScrollContainer
var _steps: UIKit.Steps
var _ask: Label
var _ask_sub: Label
var _bar: UIKit.ActionBar
var _back_btn: Button
var _start_btn: Button             # 다음, on the last step 출발
var _hero_labels := {}             # role id -> protagonist name label (story mode)
var _detail := {}                  # the chosen start planet: icon, name, stars, text, regions
var _region_row: BoxContainer
var _bg: TextureRect
var _t := 0.0
var _sections: Array = []          # what slides in now (no warm-up frame meanwhile)
var _narrow := false
var _shape := "wide"               # "wide" | "square" | "tall"
var _built_for := []               # [shape, finger, text scale, size] of the built screen
var _settle: SceneTreeTimer
var _by_keys := false              # the last input was a key: the focus shows where the arrows are

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Controls.ensure_actions()
	GameState.take_quality()   # (picked during the last visit)
	selected_role = GameState.role_id
	selected_mode = GameState.mode if GameState.MODES.has(GameState.mode) else "free"
	_build()
	get_viewport().size_changed.connect(_on_resize)
	GameState.text_size_changed.connect(_on_resize)   # (글자 크기 in the settings that lie over this screen)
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
	if rests_on_intro():
		return WarmupPre.NONE
	return WarmupPre.QUICK if page == "home" and continue_button.visible and _settings == null else WarmupPre.PACED

## v4.6 review: rests only on the planet the intro warmed (free mode offers every planet: another one is
## warmed here, or its draws compile in the first minute of play), and only after an intro that ran to its
## end (one skipped part-way warmed little).
func rests_on_intro() -> bool:
	return Warmup.cut_proxies > 0 and Warmup.cut_planet != "" and Warmup.cut_planet == warm_planet()

## The planet the button under the thumb lands on (what the warm-up warms): on the first screen the saved
## game's, in the steps of a new game the start planet chosen there.
func warm_planet() -> String:
	if page == "home" and GameState.slot_progress(selected_mode):
		return String(GameState.current_planet)
	return "novaterra" if selected_mode == "story" else selected_planet

func sliding() -> bool:
	for c in _sections:
		if is_instance_valid(c) and c.has_meta("slide_tween"):
			var tw = c.get_meta("slide_tween")
			if tw is Tween and (tw as Tween).is_valid() and (tw as Tween).is_running():
				return true
	return false

## One column (phones and tablets in portrait, foldables, narrow windows) or two.
func is_portrait() -> bool:
	return _narrow

## "wide" (computers, phones and tablets in landscape), "tall" (portrait), "square" (an unfolded phone,
## a split view: one column with no height to spare).
static func shape_of(sz: Vector2) -> String:
	if sz.x >= 1000.0:
		return "wide"
	return "tall" if sz.y >= sz.x * 1.25 else "square"

## A turned phone, an opened foldable or another text size builds the screen again at once, on the page
## and with the choices it had; a window being dragged, once it rests.
func _on_resize() -> void:
	var sz := get_viewport().get_visible_rect().size
	if _built_for.slice(0, 3) != [shape_of(sz), UIStyle.finger, UIStyle.text_scale]:
		_build()
	elif _settle == null and sz != _built_for[3]:
		_settle = get_tree().create_timer(0.25)
		_settle.timeout.connect(func():
			_settle = null
			if is_inside_tree() and get_viewport().get_visible_rect().size != _built_for[3]:
				_build())

func _build() -> void:
	for c in get_children():
		if c is WarmupPre or c == _settings:
			continue   # (the shader warm-up behind the screen goes on; the settings stay open)
		remove_child(c)
		c.queue_free()
	for d in [role_buttons, mode_buttons, continue_buttons, _hero_labels, planet_buttons, region_buttons, _pages, _detail]:
		d.clear()
	_sections.clear()
	var sz := get_viewport().get_visible_rect().size
	_shape = shape_of(sz)
	_narrow = _shape != "wide"
	_built_for = [_shape, UIStyle.finger, UIStyle.text_scale, sz]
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
	_home = _build_home(sz)
	add_child(_home)
	_flow = _build_flow(sz)
	add_child(_flow)
	if is_instance_valid(_settings):
		move_child(_settings, -1)
		UIKit.hold_focus(_settings)
	UIStyle.fit_tree(_home)   # v4.4: finger-sized on a phone
	UIStyle.fit_tree(_flow)
	_show_page(page)
	if confirm_pending:   # (the screen turned while the question was up)
		_ask_overwrite()

# ------------------------------------------------------------------ first screen
func _build_home(sz: Vector2) -> Control:
	var home := Control.new()
	home.set_anchors_preset(Control.PRESET_FULL_RECT)
	home.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home.add_child(_shade(_narrow))
	var scroll := _page_scroll()   # (scrolls only where the screen is too low for it)
	home.add_child(scroll)
	var margin := _margins(24 if _narrow else 56, 28)
	scroll.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _narrow else Control.SIZE_SHRINK_BEGIN
	v.custom_minimum_size.x = 0.0 if _narrow else clampf(sz.x * 0.45, 560.0, 640.0)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	margin.add_child(v)
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	head.add_child(UIStyle.kicker("EXO-LENS ARCADIA", UIStyle.PRIMARY, 20))
	var title := UIStyle.label("설계자의 별길", 84 if _shape == "tall" else 70, Color.WHITE, "heavy")
	title.add_theme_color_override("font_shadow_color", Color(UIStyle.ACCENT, 0.55))
	title.add_theme_constant_override("shadow_offset_x", 4)
	title.add_theme_constant_override("shadow_offset_y", 4)
	head.add_child(title)
	head.add_child(UIStyle.para("행성을 돌며 생물을 조사하고,\n동굴 속 코어를 모아 별길을 열어요.", 20, UIStyle.TEXT))
	v.add_child(head)
	_sections.append(head)
	var gap := Control.new()
	gap.custom_minimum_size.y = 18
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL if _shape == "tall" else Control.SIZE_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(gap)
	# the game played last is one press away; the other mode's game, when there is one, under it
	var last := last_mode()
	continue_button = _continue_card(last if last != "" else "free", true)
	continue_button.visible = last != ""
	v.add_child(continue_button)
	_sections.append(continue_button)
	if last != "":
		continue_buttons[last] = continue_button
		var other := "free" if last == "story" else "story"
		if GameState.slot_progress(other):
			continue_buttons[other] = _continue_card(other, false)
			v.add_child(continue_buttons[other])
			_sections.append(continue_buttons[other])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	new_button = UIKit.button("새로 시작", "plus" if last != "" else "play", UIStyle.PRIMARY if last != "" else UIStyle.ACCENT, last == "", 22 if last != "" else 34)
	new_button.name = "new_game"
	new_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_button.pressed.connect(start_new)
	settings_button = UIKit.button("설정", "gear", UIStyle.MUTED, false, 22)
	settings_button.name = "settings"
	settings_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_button.pressed.connect(open_settings)
	if last == "":   # a first visit: one big button
		new_button.custom_minimum_size.y = maxf(116.0, UIStyle.finger * 1.2)
		v.add_child(new_button)
		_sections.append(new_button)
	else:
		row.add_child(new_button)
	row.add_child(settings_button)
	for b in row.get_children():
		b.custom_minimum_size.y = maxf(64.0, UIStyle.finger)
	v.add_child(row)
	_sections.append(row)
	if not InputMode.is_mobile_device():
		v.add_child(UIStyle.para("화살표로 고르고 Enter로 눌러요.", 16, UIStyle.MUTED))
	return home

## `이어하기` with the saved game's place, role and how long ago it was played; big for the last one.
func _continue_card(m: String, big: bool) -> Button:
	var d := GameState.peek_slot(m)
	var pid := String(d.get("current_planet", "novaterra"))
	var place: String = Regions.full_name(pid, String(d.get("current_region", "main")))
	var role := String(d.get("role_id", ""))
	var who: String = Roles.get_role(role)["title"]
	if m == "story":
		who = "%s(%s)" % [StoryBook.hero(role).get("name", who), who]
	var line := "%s · %s · %s" % [MODE_NAME[m], who, ago(Time.get_unix_time_from_system() - float(d.get("saved_at", 0.0)))]
	var ink := UIStyle.BG if big else UIStyle.TEXT
	var b := UIKit.button("", "", UIStyle.ACCENT if big else UIStyle.PRIMARY, big, 22)
	b.name = "continue_" + m
	b.accessibility_name = "이어하기 · %s · %s" % [place, line]
	var box := HBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 30
	box.offset_right = -26
	box.add_theme_constant_override("separation", 18)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	box.add_child(PlanetIcon.make(pid, (104.0 if _narrow else 84.0) if big else 60.0))
	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", 0)
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(tv)
	tv.add_child(_cut(UIStyle.label("이어하기" if big else "%s 이어하기" % MODE_NAME[m], 36 if big else 20, ink, "heavy")))
	if big:
		tv.add_child(_cut(UIStyle.label(place, 22, ink, "heavy")))
	tv.add_child(_cut(UIStyle.label(line if big else place, 17, ink)))
	box.add_child(UIGlyph.make("play" if big else "next", 44.0 if big else 26.0, ink))
	b.set_meta("base_h", 148.0 if big else maxf(76.0, UIStyle.finger))
	b.set_meta("inner", box)
	b.pressed.connect(func(): continue_game(m))
	return b

## A line that is cut with "…" rather than wrapped or pushed off its card.
static func _cut(l: Label) -> Label:
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

## How long ago, in words: "방금 전", "12분 전", "3시간 전", "어제", "5일 전".
static func ago(sec: float) -> String:
	if sec < 60.0:
		return "방금 전"
	if sec < 3600.0:
		return "%d분 전" % int(sec / 60.0)
	if sec < 86400.0:
		return "%d시간 전" % int(sec / 3600.0)
	var days := int(sec / 86400.0)
	if days == 1:
		return "어제"
	return "%d일 전" % days if days <= 60 else "오래전"

## The mode of the game played last ("" with no saved game).
static func last_mode() -> String:
	var best := ""
	var best_t := -1.0
	for m in GameState.MODES:
		if GameState.slot_progress(m):
			var t := float(GameState.peek_slot(m).get("saved_at", 0.0))
			if t > best_t:
				best_t = t
				best = m
	return best

# ------------------------------------------------------------------ the steps of a new game
func _build_flow(sz: Vector2) -> Control:
	var flow := Control.new()
	flow.set_anchors_preset(Control.PRESET_FULL_RECT)
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color(UIStyle.BG, 0.86)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_child(dim)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.add_theme_constant_override("separation", 0)
	flow.add_child(v)
	var side := 24 if _narrow else 56
	var top := _margins(side, 16)
	top.size_flags_vertical = Control.SIZE_FILL
	top.add_theme_constant_override("margin_bottom", 8)
	v.add_child(top)
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	top.add_child(head)
	_steps = UIKit.Steps.new()
	_ask = UIStyle.label("", 32 if _shape != "square" else 28, UIStyle.TEXT, "heavy")
	_ask_sub = UIStyle.para("", 18, UIStyle.MUTED.lightened(0.15))
	if _narrow:
		head.add_child(_steps)
		head.add_child(_ask)
	else:   # (a phone in landscape has no height for both)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 40)
		row.add_child(_ask)
		_ask.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_steps.custom_minimum_size.x = sz.x * 0.42
		row.add_child(_steps)
		head.add_child(row)
	head.add_child(_ask_sub)
	var stack := Control.new()
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(stack)
	_bar = UIKit.ActionBar.new(side)
	v.add_child(_bar)
	_back_btn = _bar.put(UIKit.button("이전", "back", UIStyle.PRIMARY, false, 22), 1.0 if _narrow else 0.0)
	_back_btn.name = "back"
	_back_btn.pressed.connect(prev_step)
	if not _narrow:
		_back_btn.custom_minimum_size.x = 240
		var space := Control.new()
		space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		space.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bar.row.add_child(space)
	_start_btn = _bar.put(UIKit.button("다음", "", UIStyle.ACCENT, true, 26), 2.0 if _narrow else 0.0)
	_start_btn.name = "next"
	_start_btn.custom_minimum_size.x = 0.0 if _narrow else 360.0
	_start_btn.pressed.connect(next_step)
	_back_btn.focus_neighbor_right = _back_btn.get_path_to(_start_btn)
	_start_btn.focus_neighbor_left = _start_btn.get_path_to(_back_btn)
	# the room a page has: the screen without the heading (two lines of words under the question) and the bar
	var room := sz.y - _bar.get_combined_minimum_size().y - (UIStyle.fs(18) * (3.0 if _narrow else 1.5) + UIStyle.fs(32) * (3.2 if _narrow else 1.6) + 30.0)
	for id in ["mode", "role", "planet"]:
		var scroll := _page_scroll()
		stack.add_child(scroll)
		_pages[id] = scroll
		var m := _margins(side, 8)
		scroll.add_child(m)
		m.add_child(call("_page_" + id, sz.x - side * 2.0, room - 16.0))
	return flow

func _page_scroll() -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	UIStyle.touch_scroll(scroll)
	return scroll

func _margins(side: int, tb: int) -> MarginContainer:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for s in ["left", "right"]:
		m.add_theme_constant_override("margin_" + s, side)
	for s in ["top", "bottom"]:
		m.add_theme_constant_override("margin_" + s, tb)
	return m

## ① two cards: the story, or free exploration.
func _page_mode(w: float, h: float) -> Control:
	var box := BoxContainer.new()
	box.vertical = _narrow
	box.add_theme_constant_override("separation", 16)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var cell := Vector2(w, (h - 16.0) * 0.5) if _narrow else Vector2((w - 16.0) * 0.5, h)
	var pic := minf((cell.x - 52.0 - 40.0) / 6.0, cell.y * 0.4)   # six pictures across the card
	for m in ["story", "free"]:
		var story: bool = m == "story"
		var col := UIStyle.ACCENT if story else UIStyle.PRIMARY
		var b := _card(m, col, mode_buttons)
		b.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var inner: VBoxContainer = b.get_meta("inner")
		inner.add_theme_constant_override("separation", 10)
		var pics := HBoxContainer.new()
		pics.add_theme_constant_override("separation", 8)
		pics.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(pics)
		if story:
			for id in Roles.ORDER:
				pics.add_child(_portrait(id, pic))
		else:
			for id in ["novaterra", "aether", "verdant", "pyro", "glacies", "abyssia"]:
				pics.add_child(PlanetIcon.make(id, pic))
		inner.add_child(UIStyle.label("스토리" if story else "자유 탐사", 32, UIStyle.TEXT, "heavy"))
		inner.add_child(UIStyle.para("여섯 주인공 가운데 한 명이 되어 이야기와 임무를 따라가요." if story else "이야기 없이, 가고 싶은 행성을 골라 자유롭게 탐험해요.", 19, UIStyle.TEXT))
		var saved := HBoxContainer.new()   # (which game a new one would replace)
		saved.name = "saved"
		saved.add_theme_constant_override("separation", 6)
		saved.mouse_filter = Control.MOUSE_FILTER_IGNORE
		saved.visible = GameState.slot_progress(m)
		saved.add_child(UIGlyph.make("clock", UIStyle.fs(17), UIStyle.HIGHLIGHT))
		saved.add_child(UIStyle.label("저장된 기록이 있어요", 17, UIStyle.HIGHLIGHT, "heavy"))
		inner.add_child(saved)
		var mid: String = m
		b.pressed.connect(func(): select_mode(mid))
		box.add_child(b)
	return box

## ② the six roles: portrait, what they do, what they are good at (one line each).
func _page_role(w: float, h: float) -> Control:
	var grid := GridContainer.new()
	grid.columns = 2 if _narrow else 3
	var rows := 6 / grid.columns
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var cell := Vector2((w - 12.0 * (grid.columns - 1)) / grid.columns, (h - 12.0 * (rows - 1)) / rows)
	var upright := _shape == "tall"   # the portrait over the words, or beside them
	var need := 0.0   # the widest line of words: it stays one line, the portrait takes what is left
	for id in Roles.ORDER:
		for part in String(Roles.ALL[id]["bonus"]).split(" · "):
			need = maxf(need, UIStyle.font("body").get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, UIStyle.fs(16)).x)
	var pic := clampf(cell.y - UIStyle.fs(16) * 5.6 - UIStyle.fs(24) * 1.5 - 28.0, 60.0, 170.0) if upright \
			else clampf(minf(cell.y - 28.0, cell.x - 28.0 - 14.0 - need - 4.0), 56.0, 150.0)
	for id in Roles.ORDER:
		var r: Dictionary = Roles.ALL[id]
		var b := _card(id, UIStyle.PRIMARY, role_buttons, 14.0)
		b.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var card: VBoxContainer = b.get_meta("inner")
		var row := BoxContainer.new()   # spec v4 §3: the protagonist's portrait on the role card
		row.vertical = upright
		row.alignment = BoxContainer.ALIGNMENT_CENTER if upright else BoxContainer.ALIGNMENT_BEGIN
		row.add_theme_constant_override("separation", 6 if upright else 14)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(row)
		var p := _portrait(id, pic)
		p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		row.add_child(p)
		var inner := VBoxContainer.new()
		inner.add_theme_constant_override("separation", 2)
		inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(inner)
		inner.add_child(UIStyle.label(r["title"], 24, UIStyle.TEXT, "heavy"))
		var hero := StoryBook.hero(id)
		var hn := UIStyle.label("%s · %d세" % [hero.get("name", ""), int(hero.get("age", 0))], 17, UIStyle.HIGHLIGHT, "heavy")
		inner.add_child(hn)
		_hero_labels[id] = hn
		for part in String(r["bonus"]).split(" · "):   # one thing a line: no word left alone on a second one
			inner.add_child(UIStyle.para(part, 16, UIStyle.PRIMARY))
		var rid: String = id
		b.pressed.connect(func(): select_role(rid))
		grid.add_child(b)
	return grid

## ③ (free exploration) every planet a game can start on, and the chosen one: what it is like, and which
## of its regions to land in (v4 §7).
func _page_planet(w: float, h: float) -> Control:
	var box := BoxContainer.new()
	box.vertical = _narrow
	box.add_theme_constant_override("separation", 16)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var ids := Sectors.start_planets("free")   # any planet but a gate (v4.6 §F)
	var grid := GridContainer.new()
	grid.columns = 3 if _shape == "tall" else (6 if _narrow and w > 740.0 else 4)
	var rows := ceili(ids.size() / float(grid.columns))
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid.size_flags_stretch_ratio = 1.75
	box.add_child(grid)
	var gh := h if not _narrow else h * 0.62
	if _shape == "square":
		gh = h - UIStyle.finger - UIStyle.fs(17) * 6.5 - 40.0
	var icon := clampf((gh - 10.0 * (rows - 1)) / rows - UIStyle.fs(18) * 2.7 - 22.0, 36.0, 96.0)
	for id in ids:
		var p: Dictionary = Planets.ALL[id]
		var b := _card(id, UIStyle.VIOLET, planet_buttons, 14.0, 8.0)
		b.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var inner: VBoxContainer = b.get_meta("inner")
		inner.add_theme_constant_override("separation", 2)
		var ic := PlanetIcon.make(id, icon)
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		inner.add_child(ic)
		var nm := _cut(UIStyle.label(short_name(id), 18, UIStyle.TEXT, "heavy"))
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		inner.add_child(nm)
		var st := UIStyle.label("★".repeat(int(p["difficulty"])) if p["difficulty"] > 0 else "추천", 16, UIStyle.HIGHLIGHT)
		st.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		inner.add_child(_cut(st))
		var pid: String = id
		b.pressed.connect(func(): select_planet(pid))
		grid.add_child(b)
	var panel := PanelContainer.new()
	panel.name = "Chosen"
	panel.add_theme_stylebox_override("panel", UIStyle.panel(0.94, UIStyle.VIOLET))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(panel)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 8)
	panel.add_child(pv)
	# (a low screen — a phone in landscape, an unfolded one — keeps the room for the buttons: no description)
	var roomy := _shape == "tall" and h * 0.38 > UIStyle.finger + UIStyle.fs(17) * 9.0 or not _narrow and h > UIStyle.finger * 3.0 + 250.0
	_detail["name"] = UIStyle.label("", 26, UIStyle.TEXT, "heavy")
	_detail["type"] = UIStyle.para("", 17, UIStyle.HIGHLIGHT) if roomy else _cut(UIStyle.label("", 17, UIStyle.HIGHLIGHT))
	pv.add_child(_detail["name"])
	pv.add_child(_detail["type"])
	if roomy:
		_detail["desc"] = UIStyle.para("", 17, UIStyle.TEXT)
		pv.add_child(_detail["desc"])
	var space := Control.new()
	space.size_flags_vertical = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(space)
	pv.add_child(UIStyle.label("내릴 곳", 17, UIStyle.GREEN, "heavy"))
	_region_row = BoxContainer.new()
	_region_row.vertical = not _narrow
	_region_row.add_theme_constant_override("separation", 8)
	pv.add_child(_region_row)
	_build_region_row()
	return box

## "므네모시네-II" as it stands on a small card: without its catalogue number.
static func short_name(pid: String) -> String:
	return String(Planets.ALL[pid]["name"]).get_slice("-", 0)

func _portrait(id: String, px: float) -> Control:
	var pic := UIStyle.icon("res://assets/portraits/%s.png" % id, px)
	pic.name = "Portrait"
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return pic

## Left-to-right darkening so text stays readable over the key art.
func _shade(narrow: bool) -> TextureRect:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	g.colors = PackedColorArray([Color(UIStyle.BG, 0.9), Color(UIStyle.BG, 0.3 if narrow else 0.6), Color(UIStyle.BG, 0.95 if narrow else 0.05)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1) if narrow else Vector2(1, 0)
	var tr := TextureRect.new()
	tr.texture = gt
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr

## Selectable card: dark plate, glowing border when chosen (text stays light). The arrow keys
## choose as they move, as in any list of one choice; Enter goes on to the next step.
func _card(id: String, col: Color, group: Dictionary, mx: float = 26.0, my: float = 10.0) -> Button:
	var b := UIStyle.style_button(Button.new(), col)
	b.name = id
	b.toggle_mode = true
	b.set_meta("base_h", maxf(96.0, UIStyle.finger))   # v4.4: finger-sized on a phone
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var chosen := UIStyle.card(Color(col.darkened(0.55), 0.95), col, 4)
	chosen.shadow_color = Color(col, 0.5)
	chosen.shadow_size = 14
	b.add_theme_stylebox_override("normal", UIStyle.card(Color(UIStyle.PANEL, 0.86), Color(col, 0.45)))
	b.add_theme_stylebox_override("hover", UIStyle.card(Color(UIStyle.PANEL, 0.95), col))
	b.add_theme_stylebox_override("pressed", chosen)
	b.add_theme_stylebox_override("hover_pressed", chosen)
	b.add_theme_stylebox_override("focus", UIStyle.card(Color(0, 0, 0, 0), UIStyle.TEXT, 3))
	var inner := VBoxContainer.new()
	inner.set_anchors_preset(Control.PRESET_FULL_RECT)
	inner.offset_left = mx
	inner.offset_right = -mx
	inner.offset_top = my
	inner.offset_bottom = -my
	inner.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(inner)
	b.set_meta("inner", inner)
	b.gui_input.connect(_on_card_key.bind(b, group))
	group[id] = b
	return b

const ARROWS := {"ui_left": SIDE_LEFT, "ui_right": SIDE_RIGHT, "ui_up": SIDE_TOP, "ui_down": SIDE_BOTTOM}

func _on_card_key(e: InputEvent, b: Button, group: Dictionary) -> void:
	if not (e is InputEventKey and e.pressed):
		return
	if e.is_action_pressed("ui_accept"):
		if not b.button_pressed:
			b.pressed.emit()
		if e.physical_keycode != KEY_SPACE:
			next_step()
		b.accept_event()
		return
	for a in ARROWS:
		if e.is_action_pressed(a, true):
			var n := b.find_valid_focus_neighbor(ARROWS[a])
			var over := _across(group, ARROWS[a])
			if n != null and group.values().has(n) and (over == null or _in_line(b, n, ARROWS[a])):
				n.grab_focus()
				(n as Button).pressed.emit()
				b.accept_event()
			elif over != null:
				over.grab_focus()
				b.accept_event()
			return

## Between the planets and the places to land on the chosen one, which stand beside them (under them in
## one column), the arrow that leads there goes to what is chosen there. (The button nearest to it is
## often a planet of another row, or in the bar at the bottom: the places were out of the keys' reach.)
func _across(group: Dictionary, side: int) -> Button:
	if is_same(group, planet_buttons) and side == (SIDE_BOTTOM if _narrow else SIDE_RIGHT):
		return region_buttons.get(selected_region)
	if is_same(group, region_buttons) and side == (SIDE_TOP if _narrow else SIDE_LEFT):
		return planet_buttons.get(selected_planet)
	return null

## `n` stands straight beside `b` (or above, below it), not at an angle.
static func _in_line(b: Control, n: Control, side: int) -> bool:
	var i := Vector2.AXIS_Y if side in [SIDE_LEFT, SIDE_RIGHT] else Vector2.AXIS_X
	var p := b.get_global_rect()
	var q := n.get_global_rect()
	return p.position[i] < q.end[i] and q.position[i] < p.end[i]

# ------------------------------------------------------------------ pages
func steps() -> Array:
	return STEPS[selected_mode]

func _show_page(id: String) -> void:
	page = id
	_home.visible = id == "home"
	_flow.visible = id != "home"
	for k in _pages:
		(_pages[k] as Control).visible = k == id
	_refresh()
	if not standalone:
		WebHooks.mark("title", id)   # (the browser tests follow the steps)
	if id == "home":
		UIStyle.stagger(_sections, 0.05, UIStyle.STAGGER)
	else:
		var c: Control = _pages[id]
		_sections = [c]
		UIStyle.slide_in(c, 0.0, Vector2.ZERO, CHANGE_SEC)
	if _by_keys and not is_instance_valid(_settings):   # (built again under the open settings: the focus is theirs)
		_focus_main()

## The button Enter would mean here: the chosen card, or the first screen's big button.
func _main_control() -> Control:
	match page:
		"home":
			return continue_button if continue_button.visible else new_button
		"mode":
			return mode_buttons[selected_mode]
		"role":
			return role_buttons.get(selected_role)
	return planet_buttons.get(selected_planet)

func _focus_main() -> void:
	var c := _main_control()
	if c != null and c.is_visible_in_tree():
		c.grab_focus()

## `새로 시작`: the first question.
func start_new() -> void:
	_show_page("mode")

func next_step() -> void:
	var at := steps().find(page)
	if at < 0:
		return
	if at == steps().size() - 1:
		new_game()
	else:
		_show_page(steps()[at + 1])

func prev_step() -> void:
	var at := steps().find(page)
	_show_page("home" if at <= 0 else steps()[at - 1])

func select_mode(m: String) -> void:
	if not GameState.MODES.has(m):
		return
	selected_mode = m
	_refresh()

func select_role(id: String) -> void:
	selected_role = id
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

## The chosen start planet's regions (v4 §7: planet -> region).
func _build_region_row() -> void:
	if _region_row == null:
		return
	for c in _region_row.get_children():
		_region_row.remove_child(c)
		c.queue_free()
	region_buttons.clear()
	for r in Regions.list(selected_planet):
		var b := UIStyle.style_button(Button.new(), UIStyle.GREEN, 17)
		b.text = r["name"]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.clip_text = true
		var rid: String = r["id"]
		b.name = rid
		b.pressed.connect(func(): select_region(rid))
		b.gui_input.connect(_on_card_key.bind(b, region_buttons))
		_region_row.add_child(b)
		region_buttons[rid] = b

func _refresh() -> void:
	for pair in [[mode_buttons, selected_mode], [role_buttons, selected_role], [planet_buttons, selected_planet], [region_buttons, selected_region]]:
		for id in pair[0]:
			(pair[0][id] as Button).set_pressed_no_signal(id == pair[1])
	var story := selected_mode == "story"
	for id in _hero_labels:
		_hero_labels[id].visible = story
	if not _detail.is_empty():
		var p: Dictionary = Planets.ALL[selected_planet]
		_detail["name"].text = p["name"]
		if _detail.has("desc"):
			_detail["type"].text = p["type_label"]
			_detail["desc"].text = p["desc"]
			UIStyle.no_orphan(_detail["desc"], true)
		else:
			_detail["type"].text = String(p["type_label"]).get_slice(" (", 0)
	var at := steps().find(page)
	if at < 0:
		return
	_steps.show_steps(steps().map(func(s): return STEP_NAME[s]), at)
	_ask.text = STEP_ASK[page]
	match page:
		"mode":
			_ask_sub.text = "나중에 다른 방식으로도 시작할 수 있어요."
		"role":
			var r: Dictionary = Roles.get_role(selected_role)
			_ask_sub.text = "%s: %s" % [StoryBook.hero(selected_role).get("name", ""), StoryBook.hero(selected_role).get("motive", "")] if story else String(r["motive"])
		"planet":
			_ask_sub.text = "처음이라면 노바 테라를 추천해요."
	UIStyle.no_orphan(_ask_sub, true)
	var last := at == steps().size() - 1
	_start_btn.text = "출발" if last else "다음"
	UIGlyph.on_button(_start_btn, "warp" if last else "next", UIStyle.fs(26), true)
	var up: Button = region_buttons.get(selected_region) if page == "planet" else _main_control()
	for b in [_back_btn, _start_btn]:   # up from the bar: to what is chosen, not to the card that is nearest
		b.focus_neighbor_top = b.get_path_to(up)

## v4.8 U2: every setting in one place.
func open_settings() -> void:
	if is_instance_valid(_settings):
		return
	_settings = SettingsPanel.new()
	_settings.closed.connect(func():
		_settings = null
		if _by_keys:
			settings_button.grab_focus())
	add_child(_settings)
	if _by_keys:
		_settings.focus_first()

func _process(dt: float) -> void:
	_t += dt
	_bg.pivot_offset = size * 0.5
	_bg.scale = Vector2.ONE * (1.05 + sin(_t * 0.05) * 0.04)
	_fit_cards()

## Card text lives in a free child of the button, so grow each card to its wrapped text.
func _fit_cards() -> void:
	for b in role_buttons.values() + planet_buttons.values() + mode_buttons.values() + [continue_button] + continue_buttons.values():
		var inner: Control = b.get_meta("inner")
		var need := maxf(float(b.get_meta("base_h")), inner.get_combined_minimum_size().y + 20.0)
		if not is_equal_approx(b.custom_minimum_size.y, need):
			b.custom_minimum_size.y = need

func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		_by_keys = true
	elif event is InputEventMouseButton or event is InputEventScreenTouch:
		_by_keys = false

## Keys that no focused control took: Enter is the page's main button (이어하기, 새로 시작, 다음, 출발),
## Esc is 이전, an arrow brings the focus to the page's choice. A button with the focus acts when Enter
## comes up and lets the key going down through to here: that Enter is the button's, not the page's.
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER:
		var f := get_viewport().gui_get_focus_owner()
		if f is BaseButton and is_ancestor_of(f):
			return
		if page != "home":
			next_step()
		elif continue_button.visible:
			continue_game(last_mode())
		else:
			start_new()
	elif event.is_action_pressed("ui_cancel"):
		if page == "home":
			return
		prev_step()
	elif ARROWS.keys().any(func(a): return event.is_action_pressed(a)):
		_focus_main()
	else:
		return
	if is_inside_tree():
		get_viewport().set_input_as_handled()

## A new game over a saved one asks first (v4.8 U1: a question in the middle of the screen; until
## v4.7.1 only the button's own words changed). Called again while the question is up: yes.
func new_game() -> void:
	if GameState.slot_progress(selected_mode) and not confirm_pending:
		confirm_pending = true
		_ask_overwrite()
		return
	confirm_pending = false
	if is_instance_valid(_confirm):
		_confirm.queue_free()
	_confirm = null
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
	GameState.coach_pending = not GameState.coach_done   # v4.8 U3: its first landing shows the guide, once
	GameState.save_game()
	_go(GameState.current_planet, GameState.current_region)

func _ask_overwrite() -> void:
	var d := GameState.peek_slot(selected_mode)
	var place: String = Regions.full_name(String(d.get("current_planet", "novaterra")), String(d.get("current_region", "main")))
	_confirm = UIKit.Confirm.new("새로 시작할까요?", "%s 기록(%s)이 지워지고 처음부터 시작해요. 지운 기록은 되돌릴 수 없어요." % [MODE_NAME[selected_mode], place],
		"지우고 시작", "그대로 두기")
	_confirm.answered.connect(func(yes: bool):
		_confirm = null
		if yes:
			new_game()
		else:
			confirm_pending = false)
	add_child(_confirm)

func continue_game(m: String = selected_mode) -> void:
	selected_mode = m
	var q := GameState.quality
	GameState.mode = selected_mode
	GameState.load_game()
	Story.director.reset_runtime()
	GameState.quality = q   # (?quality= holds for the visit)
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
