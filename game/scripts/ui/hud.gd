extends CanvasLayer
## In-game HUD, built in code. Reads GameState every frame; listens to Events.
## bind(world) gives it the player/planet for compass, radar and telemetry.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Minimap = preload("res://scripts/ui/minimap.gd")
const Compass = preload("res://scripts/ui/compass.gd")

var world: Node = null
var root: Control
var o2_bar: ProgressBar
var suit_bar: ProgressBar
var o2_label: Label
var suit_label: Label
var planet_label: Label
var biome_label: Label
var telemetry: Label
var quest_label: Label
var lens_label: Label
var counters: Label
var warn_banner: Label
var interact_label: Label
var target_title: Label
var target_sub: Label
var target_bar: ProgressBar
var toast_box: VBoxContainer
var hotbar: HBoxContainer
var minimap: Control
var compass: Control
var science_card: PanelContainer
var death_panel: PanelContainer
var flash: ColorRect
var hazard_icons: Label
var note_title: Label
var note_body: Label
var death_cause: Label
var respawn_button: Button
var note_token := 0
var _warn_time := 0.0
var _glitch := false
var _note_queue: Array[String] = []

func _ready() -> void:
	layer = 10
	_build()
	Events.toast.connect(_on_toast)
	Events.lens_say.connect(func(t): lens_label.text = "렌즈 · " + t)
	Events.hazard_warning.connect(_on_warning)
	Events.hazard_started.connect(func(_id): pass)
	Events.interact_prompt.connect(func(t): interact_label.text = t; interact_label.visible = t != "")
	Events.target_info.connect(_on_target)
	Events.science_note.connect(_on_note)
	Events.screen_flash.connect(_on_flash)
	Events.hud_glitch.connect(func(a): _glitch = a; minimap.glitch = a; compass.glitch = a)
	GameState.died.connect(_on_died)
	get_viewport().size_changed.connect(func(): apply_layout(get_viewport().get_visible_rect().size))
	apply_layout(get_viewport().get_visible_rect().size)

## The canvas keeps its short side at 720 logical px (project setting), so phones in portrait
## get a ~720 px wide canvas. On narrow canvases the compass yields its space (the radar
## shows heading) and toasts move to the left, away from the touch buttons.
func apply_layout(sz: Vector2) -> void:
	var narrow := sz.x < 1000.0
	compass.visible = not narrow
	if narrow:
		toast_box.anchor_left = 0.0
		toast_box.anchor_right = 0.0
		toast_box.offset_left = 12
		toast_box.offset_right = 400
	else:
		toast_box.anchor_left = 1.0
		toast_box.anchor_right = 1.0
		toast_box.offset_left = -380
		toast_box.offset_right = -12

func bind(w: Node) -> void:
	world = w
	minimap.world = w
	compass.world = w

func _build() -> void:
	root = Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	flash = ColorRect.new()
	flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	flash.color = Color(1, 1, 1, 0)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(flash)

	# --- status panel (top-left)
	var sp := PanelContainer.new()
	sp.name = "StatusPanel"
	sp.add_theme_stylebox_override("panel", UIStyle.panel())
	sp.position = Vector2(12, 12)
	sp.custom_minimum_size = Vector2(270, 0)
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(sp)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	sp.add_child(v)
	var head := HBoxContainer.new()
	planet_label = UIStyle.label("NOVA TERRA", 16, Color.WHITE)
	planet_label.add_theme_font_override("font", load("res://assets/fonts/Pretendard-Bold.otf"))
	biome_label = UIStyle.label("", 12, UIStyle.CYAN)
	biome_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	biome_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(planet_label)
	head.add_child(biome_label)
	v.add_child(head)
	var o2_row := HBoxContainer.new()
	o2_row.add_child(UIStyle.label("산소", 12, Color("#7dd3fc")))
	o2_label = UIStyle.label("100%", 12)
	o2_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o2_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	o2_row.add_child(o2_label)
	v.add_child(o2_row)
	o2_bar = UIStyle.bar(Color("#38bdf8"))
	v.add_child(o2_bar)
	var suit_row := HBoxContainer.new()
	suit_row.add_child(UIStyle.label("슈트", 12, Color("#c4b5fd")))
	suit_label = UIStyle.label("100%", 12)
	suit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	suit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	suit_row.add_child(suit_label)
	v.add_child(suit_row)
	suit_bar = UIStyle.bar(Color("#a78bfa"))
	v.add_child(suit_bar)
	telemetry = UIStyle.label("", 11, UIStyle.MUTED)
	v.add_child(telemetry)
	hazard_icons = UIStyle.label("", 12, UIStyle.AMBER)
	v.add_child(hazard_icons)

	var qp := PanelContainer.new()
	qp.add_theme_stylebox_override("panel", UIStyle.panel(0.6))
	qp.position = Vector2(12, 228)
	qp.custom_minimum_size = Vector2(270, 0)
	qp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(qp)
	var qv := VBoxContainer.new()
	qp.add_child(qv)
	quest_label = UIStyle.label("", 12, UIStyle.AMBER)
	quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	quest_label.custom_minimum_size = Vector2(250, 0)
	qv.add_child(quest_label)
	lens_label = UIStyle.label("렌즈 · 시스템 정상", 12, UIStyle.CYAN)
	lens_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lens_label.custom_minimum_size = Vector2(250, 0)
	qv.add_child(lens_label)

	# --- compass (top centre)
	compass = Compass.new()
	compass.anchor_left = 0.5
	compass.anchor_right = 0.5
	compass.offset_left = -130
	compass.offset_right = 130
	compass.offset_top = 12
	compass.offset_bottom = 46
	root.add_child(compass)

	warn_banner = UIStyle.label("", 18, Color.WHITE)
	warn_banner.anchor_left = 0.5
	warn_banner.anchor_right = 0.5
	warn_banner.offset_left = -330
	warn_banner.offset_right = 330
	warn_banner.offset_top = 56
	warn_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warn_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var wsb := StyleBoxFlat.new()
	wsb.bg_color = Color(0.6, 0.08, 0.12, 0.75)
	wsb.set_corner_radius_all(6)
	wsb.content_margin_left = 12
	wsb.content_margin_right = 12
	wsb.content_margin_top = 6
	wsb.content_margin_bottom = 6
	warn_banner.add_theme_stylebox_override("normal", wsb)
	warn_banner.visible = false
	root.add_child(warn_banner)

	# --- radar + counters (top-right)
	var rp := PanelContainer.new()
	rp.add_theme_stylebox_override("panel", UIStyle.panel())
	rp.anchor_left = 1.0
	rp.anchor_right = 1.0
	rp.offset_left = -178
	rp.offset_right = -12
	rp.offset_top = 12
	rp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rp)
	var rv := VBoxContainer.new()
	rp.add_child(rv)
	minimap = Minimap.new()
	minimap.custom_minimum_size = Vector2(146, 146)
	rv.add_child(minimap)
	counters = UIStyle.label("", 12)
	rv.add_child(counters)
	var btns := HFlowContainer.new()
	btns.add_theme_constant_override("h_separation", 4)
	btns.add_theme_constant_override("v_separation", 4)
	rv.add_child(btns)
	for spec in [["지도", "map"], ["터미널", "terminal"], ["손전등", "flashlight"]]:
		var b := UIStyle.style_button(Button.new())
		b.text = spec[0]
		b.add_theme_font_size_override("font_size", 12)
		b.focus_mode = Control.FOCUS_NONE
		var act: String = spec[1]
		b.pressed.connect(func(): _press_action(act))
		btns.add_child(b)

	# --- reticle + target readout (centre)
	var ret := Label.new()
	ret.text = "+"
	ret.add_theme_font_size_override("font_size", 22)
	ret.add_theme_color_override("font_color", Color(0.8, 0.97, 1, 0.85))
	ret.set_anchors_preset(Control.PRESET_CENTER)
	ret.offset_left = -6
	ret.offset_top = -16
	root.add_child(ret)
	var tv := VBoxContainer.new()
	tv.set_anchors_preset(Control.PRESET_CENTER)
	tv.offset_left = 26
	tv.offset_top = 10
	tv.custom_minimum_size = Vector2(220, 0)
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(tv)
	target_title = UIStyle.label("", 14, Color("#fef3c7"))
	target_sub = UIStyle.label("", 11, UIStyle.MUTED)
	target_bar = UIStyle.bar(UIStyle.GREEN)
	target_bar.custom_minimum_size = Vector2(180, 6)
	tv.add_child(target_title)
	tv.add_child(target_sub)
	tv.add_child(target_bar)
	_on_target("", "", 0.0)

	# --- interact prompt + hotbar (bottom)
	interact_label = UIStyle.label("", 15, Color("#fef3c7"))
	interact_label.anchor_left = 0.5
	interact_label.anchor_right = 0.5
	interact_label.anchor_top = 1.0
	interact_label.anchor_bottom = 1.0
	interact_label.offset_left = -260
	interact_label.offset_right = 260
	interact_label.offset_top = -120
	interact_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var isb := UIStyle.panel(0.75)
	interact_label.add_theme_stylebox_override("normal", isb)
	interact_label.visible = false
	root.add_child(interact_label)

	hotbar = HBoxContainer.new()
	hotbar.anchor_left = 0.5
	hotbar.anchor_right = 0.5
	hotbar.anchor_top = 1.0
	hotbar.anchor_bottom = 1.0
	hotbar.offset_left = -200
	hotbar.offset_right = 200
	hotbar.offset_top = -60
	hotbar.offset_bottom = -16
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.add_theme_constant_override("separation", 6)
	root.add_child(hotbar)
	for spec in [["1 스캐너", "scanner"], ["2 포획기", "capture"], ["3 레이저", "laser"]]:
		var b := UIStyle.style_button(Button.new())
		b.text = spec[0]
		b.name = spec[1]
		b.focus_mode = Control.FOCUS_NONE
		var tool_id: String = spec[1]
		b.pressed.connect(func(): if world and world.has_method("select_tool"): world.select_tool(tool_id))
		hotbar.add_child(b)

	toast_box = VBoxContainer.new()
	toast_box.anchor_left = 1.0
	toast_box.anchor_right = 1.0
	toast_box.anchor_top = 1.0
	toast_box.anchor_bottom = 1.0
	toast_box.offset_left = -380
	toast_box.offset_right = -12
	toast_box.offset_top = -260
	toast_box.offset_bottom = -70
	toast_box.alignment = BoxContainer.ALIGNMENT_END
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(toast_box)

	# --- science card
	science_card = PanelContainer.new()
	var scs := UIStyle.panel(0.9)
	scs.border_color = UIStyle.AMBER
	science_card.add_theme_stylebox_override("panel", scs)
	science_card.anchor_left = 0.5
	science_card.anchor_right = 0.5
	science_card.anchor_top = 0.5
	science_card.anchor_bottom = 0.5
	science_card.offset_left = -240
	science_card.offset_right = 240
	science_card.offset_top = 60
	science_card.visible = false
	root.add_child(science_card)
	var sv := VBoxContainer.new()
	science_card.add_child(sv)
	var stitle := UIStyle.label("", 16, UIStyle.AMBER)
	note_title = stitle
	var sbody := UIStyle.label("", 13)
	note_body = sbody
	sbody.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sbody.custom_minimum_size = Vector2(450, 0)
	var sclose := UIStyle.style_button(Button.new(), UIStyle.AMBER)
	sclose.text = "확인"
	sclose.focus_mode = Control.FOCUS_NONE
	sclose.pressed.connect(_close_note)
	sv.add_child(UIStyle.label("과학 노트", 11, UIStyle.MUTED))
	sv.add_child(stitle)
	sv.add_child(sbody)
	sv.add_child(sclose)

	# --- death overlay
	death_panel = PanelContainer.new()
	death_panel.add_theme_stylebox_override("panel", UIStyle.panel(0.92))
	death_panel.set_anchors_preset(Control.PRESET_CENTER)
	death_panel.offset_left = -220
	death_panel.offset_right = 220
	death_panel.offset_top = -80
	death_panel.visible = false
	root.add_child(death_panel)
	var dv := VBoxContainer.new()
	death_panel.add_child(dv)
	var dl := UIStyle.label("생명 유지 장치 정지", 20, UIStyle.RED)
	dv.add_child(dl)
	var dc := UIStyle.label("", 13)
	death_cause = dc
	dc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dc.custom_minimum_size = Vector2(400, 0)
	dv.add_child(dc)
	respawn_button = UIStyle.style_button(Button.new())
	respawn_button.text = "탐사정에서 다시 시작 (포획 화물 절반 손실)"
	respawn_button.pressed.connect(_respawn)
	dv.add_child(respawn_button)

func _press_action(act: String) -> void:
	match act:
		"map": Events.open_map.emit()
		"terminal": Events.open_terminal.emit("")
		"flashlight":
			if world and world.player:
				world.player.toggle_flashlight()

func _process(dt: float) -> void:
	o2_bar.value = GameState.oxygen
	suit_bar.value = GameState.suit
	o2_label.text = "%d%%" % int(GameState.oxygen)
	suit_label.text = "%d%%" % int(GameState.suit)
	o2_label.add_theme_color_override("font_color", UIStyle.RED if GameState.oxygen < 25 else UIStyle.TEXT)
	suit_label.add_theme_color_override("font_color", UIStyle.RED if GameState.suit < 25 else UIStyle.TEXT)
	var p: Dictionary = Planets.get_planet(GameState.current_planet)
	planet_label.text = p["short_name"]
	var sec := Sectors.of_planet(GameState.current_planet)
	counters.text = "도감 %d/%d · 코어 %d/%d\n%d CR · %d SP · 화물 %d" % [GameState.discovered.size(), Species.ALL.size(), Sectors.cores_collected(sec), Sectors.core_total(sec), GameState.credits, GameState.science, GameState.captured.size()]
	if world and world.has_method("telemetry_text"):
		telemetry.text = world.telemetry_text()
		biome_label.text = world.biome_label()
		hazard_icons.text = world.active_hazard_text()
		quest_label.text = world.quest_text()
	if _warn_time > 0.0:
		_warn_time -= dt
		warn_banner.modulate.a = 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.012)
		if _warn_time <= 0.0:
			warn_banner.visible = false
	if flash.color.a > 0.0:
		flash.color.a = maxf(0.0, flash.color.a - dt * 1.6)
	for b in hotbar.get_children():
		var active: bool = world != null and world.has_method("current_tool") and world.current_tool() == b.name
		b.modulate = Color(1, 1, 1, 1) if active else Color(1, 1, 1, 0.55)

func _on_toast(text: String) -> void:
	var l := UIStyle.label(text, 13)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_stylebox_override("normal", UIStyle.panel(0.8))
	toast_box.add_child(l)
	var tw := create_tween()
	tw.tween_interval(3.2)
	tw.tween_property(l, "modulate:a", 0.0, 0.5)
	tw.tween_callback(l.queue_free)
	l.set_meta("tween", tw)
	while toast_box.get_child_count() > 5:
		var old: Node = toast_box.get_child(0)
		if old.has_meta("tween"):
			(old.get_meta("tween") as Tween).kill()
		toast_box.remove_child(old)
		old.queue_free()

func _on_warning(_id: String, seconds: float, text: String) -> void:
	warn_banner.text = "경보 · %s (%d초)" % [text, int(ceil(seconds))]
	warn_banner.visible = true
	_warn_time = maxf(4.0, seconds)

func _on_target(title: String, sub: String, progress: float) -> void:
	target_title.text = title
	target_sub.text = sub
	target_bar.value = progress * 100.0
	target_title.visible = title != ""
	target_sub.visible = title != ""
	target_bar.visible = title != "" and progress > 0.0

func _on_note(note_id: String) -> void:
	if science_card.visible:
		_note_queue.append(note_id)
		return
	var n: Dictionary = ScienceNotes.get_note(note_id)
	note_title.text = n["title"]
	note_body.text = n["body"]
	science_card.visible = true
	note_token += 1
	var token := note_token
	var tw := create_tween()
	tw.tween_interval(12.0)
	tw.tween_callback(func(): _auto_close(token))

## Closes the note only if it is still the one this timer was started for.
func _auto_close(token: int) -> void:
	if token == note_token and science_card.visible:
		_close_note()

func _close_note() -> void:
	science_card.visible = false
	if not _note_queue.is_empty():
		_on_note(_note_queue.pop_front())

func _on_flash(col: Color, strength: float) -> void:
	flash.color = Color(col.r, col.g, col.b, clampf(strength, 0.0, 0.8))

func _on_died(cause: String) -> void:
	death_cause.text = "원인: %s\n산소 또는 슈트가 바닥났습니다. 재해 경보가 울리면 대피하고, 탐사정에서 보급하세요." % (cause if cause != "" else "알 수 없음")
	var in_cave: bool = world != null and world.has_method("in_cave") and world.in_cave()
	respawn_button.text = ("동굴 입구에서 다시 시작" if in_cave else "탐사정에서 다시 시작") + " (포획 화물 절반 손실)"
	death_panel.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _respawn() -> void:
	death_panel.visible = false
	GameState.respawn()
	if world and world.has_method("respawn_player"):
		world.respawn_player()
