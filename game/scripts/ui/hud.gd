extends CanvasLayer
## In-game HUD, built in code (spec v2 §5): skewed planet banner, thick vitals with big
## numbers, icon tool cards, a full-width striped hazard band, toasts that slide in from
## the right. Reads GameState every frame; listens to Events. bind(world) gives it the
## player/planet for compass, radar and telemetry.

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Items = preload("res://data/items.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Minimap = preload("res://scripts/ui/minimap.gd")
const Compass = preload("res://scripts/ui/compass.gd")

const TOOLS := [["1", "스캐너", "scanner"], ["2", "포획기", "capture"], ["3", "레이저", "laser"]]
const TOAST_W := 380.0
const LEFT_W := 372.0          # left column (16 + 340 + 16)
const RIGHT_W := 282.0         # radar column (16 + 250 + 16)
const BOTTOM_CLEAR := 190.0    # interact prompt + hotbar live below this line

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
var warn_band: PanelContainer
var warn_banner: Label
var interact_label: Label
var target_title: Label
var target_sub: Label
var target_bar: ProgressBar
var toast_box: Control
var info_card: PanelContainer     # mural picture / vendor fact card (spec v3.1 §7)
var info_title: Label
var info_image: TextureRect
var info_body: Label
var quiz_toast: PanelContainer    # "렌즈 퀴즈 도착 — 지금 풀기 Y"
var _info_pending: Array = []
var _info_token := 0
var _quiz_token := 0
var hotbar: HBoxContainer
var minimap: Control
var compass: Control
var science_card: PanelContainer
var death_panel: PanelContainer
var death_dim: ColorRect
var flash: ColorRect
var hazard_icons: Label
var rocket_box: VBoxContainer
var rocket_bar: ProgressBar
var rocket_twr: Label
var note_title: Label
var note_body: Label
var death_cause: Label
var respawn_button: Button
var note_token := 0
var _warn_time := 0.0
var _glitch := false
var _note_queue: Array[String] = []
var _info_current: Array = []   # the picture card on screen: [title, body, image_path]
var _note_id := ""
var _panels: Array = []
var _left: VBoxContainer
var _radar: PanelContainer
var _stripes: Array = []
var _mode := "wide"            # wide | cramped (short landscape, e.g. 4:3) | portrait
var _toast_w := TOAST_W
var _rocket_shown := Vector2i(-1, -1)
var _info_t := 0.0             # world readouts refresh at 4 Hz (and at once on quest changes)
var _tool_box := {}
var _active_tool := ""

func _ready() -> void:
	layer = 10
	_build()
	Events.toast.connect(_on_toast)
	Events.toast_icon.connect(_on_toast)
	Events.quest_changed.connect(func(): _info_t = 0.0)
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
	UIStyle.slide_in(_left, 0.05)
	UIStyle.slide_in(_radar, 0.08, Vector2(48, 0))
	UIStyle.slide_in(hotbar, 0.18, Vector2(0, 40))

## The canvas keeps its short side at 720 logical px (project setting): landscape screens are
## 720 tall, phones in portrait ~720 wide. Three layouts keep every piece clear of the others:
## - wide: hazard band and science card in the centre column, toasts under the radar;
## - cramped (landscape too narrow for a centre column wider than 480, e.g. 4:3 tablets):
##   band and toasts stacked in the slim centre column, the science card above the hotbar;
## - portrait: band and toasts below the panels, the science card over the top panels.
static func mode_for(sz: Vector2) -> String:
	if sz.y > sz.x:
		return "portrait"
	return "cramped" if sz.x - LEFT_W - RIGHT_W < 480.0 else "wide"

func apply_layout(sz: Vector2) -> void:
	_mode = mode_for(sz)
	compass.visible = _mode == "wide"
	var centre_w := sz.x - LEFT_W - RIGHT_W
	# hazard band
	warn_band.anchor_left = 0.0
	warn_band.anchor_right = 1.0
	warn_band.offset_left = 0.0 if _mode == "portrait" else LEFT_W
	warn_band.offset_right = 0.0 if _mode == "portrait" else -RIGHT_W
	for st in _stripes:
		st.custom_minimum_size.x = 24.0 if _mode == "cramped" else 64.0
	warn_banner.add_theme_font_size_override("font_size", 20 if _mode == "cramped" else 24)
	# science card
	var w := minf(560.0, sz.x - 32.0)
	if _mode == "portrait":
		science_card.anchor_top = 0.0
		science_card.anchor_bottom = 0.0
		science_card.offset_top = 16.0
		science_card.offset_bottom = 16.0
		science_card.grow_vertical = Control.GROW_DIRECTION_END
	else:
		if _mode == "wide":
			w = minf(560.0, centre_w - 24.0)
		science_card.anchor_top = 1.0
		science_card.anchor_bottom = 1.0
		science_card.offset_bottom = -BOTTOM_CLEAR
		science_card.offset_top = -BOTTOM_CLEAR
		science_card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var cx := LEFT_W + centre_w * 0.5 if _mode == "wide" else sz.x * 0.5
	if _mode == "wide":   # v3.2 §1.5: end left of the toast column so no toast hides under the card
		var right := sz.x - 16.0 - TOAST_W - 12.0
		w = minf(w, right - (LEFT_W + 12.0))
		cx = LEFT_W + 12.0 + w * 0.5
	science_card.anchor_left = 0.0
	science_card.anchor_right = 0.0
	science_card.offset_left = cx - w * 0.5
	science_card.offset_right = cx + w * 0.5
	note_body.custom_minimum_size.x = w - 34.0
	for k in ["anchor_top", "anchor_bottom", "offset_top", "offset_bottom", "grow_vertical", "anchor_left", "anchor_right", "offset_left", "offset_right"]:
		info_card.set(k, science_card.get(k))   # the info card takes the science card's place
	info_body.custom_minimum_size.x = w - 34.0
	# toast column
	toast_box.anchor_top = 0.0
	toast_box.anchor_bottom = 1.0
	match _mode:
		"wide":
			_toast_w = TOAST_W
			toast_box.anchor_left = 1.0
			toast_box.anchor_right = 1.0
			toast_box.offset_left = -16.0 - TOAST_W
			toast_box.offset_right = -16.0
		"cramped":
			_toast_w = maxf(160.0, centre_w - 12.0)
			toast_box.anchor_left = 0.0
			toast_box.anchor_right = 0.0
			toast_box.offset_left = LEFT_W
			toast_box.offset_right = LEFT_W + _toast_w
		_:
			_toast_w = minf(TOAST_W, sz.x - 32.0)
			toast_box.anchor_left = 0.0
			toast_box.anchor_right = 0.0
			toast_box.offset_left = 16.0
			toast_box.offset_right = 16.0 + _toast_w
	_layout_dynamic()

## Positions that follow panel heights (hazard lines, quest text) — cheap, run every frame.
## Fuel gauge + thrust-to-weight line, shown only with the rocket suit.
func _update_rocket() -> void:
	rocket_box.visible = RocketSuit.enabled()
	if not rocket_box.visible:
		return
	var pl = world.player if world != null and world.get("player") != null else null
	var fuel: float = pl.rocket.fuel if pl else RocketSuit.FUEL_MAX
	var g_acc: float = pl.gravity * pl.external_gravity_scale if pl else Player.G_UNITS
	rocket_bar.value = fuel
	var r := RocketSuit.twr(g_acc)
	var key := Vector2i(int(fuel), int(r * 100.0))
	if key == _rocket_shown:
		return   # rewrite the labels only when a shown value changes
	_rocket_shown = key
	(rocket_box.get_meta("num") as Label).text = "%d%%" % int(fuel)
	rocket_twr.text = "추력 대 중량비 %.2f · %s" % [r, "상승 가능" if r > 1.0 else "상승 불가 (낙하만 감속)"]

func _layout_dynamic() -> void:
	var h := get_viewport().get_visible_rect().size.y
	var left_end := _left.position.y + _left.size.y
	var radar_end := _radar.position.y + _radar.size.y
	match _mode:
		"wide":
			warn_band.offset_top = 70.0
			toast_box.offset_top = radar_end + 12.0
			toast_box.offset_bottom = -BOTTOM_CLEAR
		"cramped":
			warn_band.offset_top = 16.0
			toast_box.offset_top = (warn_band.position.y + warn_band.size.y + 12.0) if warn_band.visible else 16.0
			toast_box.offset_bottom = -(h * 0.5 + 40.0)   # keep the reticle and target readout clear
		_:
			var below := maxf(left_end, radar_end) + 16.0
			warn_band.offset_top = below
			toast_box.offset_top = (below + warn_band.size.y + 12.0) if warn_band.visible else below
			toast_box.offset_bottom = -BOTTOM_CLEAR
	_place_quiz_toast(get_viewport().get_visible_rect().size)

## The lens-quiz notice (v3.1 review: at a fixed top-centre spot it covered the status panel on
## 4:3 and portrait screens). Wide layout: top of the centre column, under the hazard band.
## Otherwise: the head of the toast column, which those layouts keep clear of the panels; the
## toasts stack below it while it is shown.
func _place_quiz_toast(sz: Vector2) -> void:
	if quiz_toast == null:
		return
	var w := _toast_w
	var at := Vector2(toast_box.offset_left, toast_box.offset_top)
	if _mode == "wide":
		var centre_w := sz.x - LEFT_W - RIGHT_W
		w = minf(TOAST_W, centre_w - 24.0)
		at = Vector2(LEFT_W + (centre_w - w) * 0.5, warn_band.offset_top + (warn_band.size.y + 12.0 if warn_band.visible else 0.0))
	quiz_toast.custom_minimum_size.x = w
	var qh := quiz_toast.get_combined_minimum_size().y
	quiz_toast.position = at
	quiz_toast.size = Vector2(w, qh)
	if quiz_toast.visible and _mode != "wide":
		toast_box.offset_top += qh + 8.0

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

	_left = VBoxContainer.new()
	_left.name = "LeftColumn"
	_left.position = Vector2(16, 16)
	_left.custom_minimum_size = Vector2(340, 0)
	_left.add_theme_constant_override("separation", 12)
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_left)
	_build_status()
	_build_quest()
	_build_radar()
	_build_centre()
	_build_bottom()
	_build_warning()
	_build_cards()

func _build_status() -> void:
	var sp := PanelContainer.new()
	sp.name = "StatusPanel"
	sp.add_theme_stylebox_override("panel", UIStyle.panel(0.86))
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(sp)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	sp.add_child(v)
	var head := HBoxContainer.new()
	planet_label = UIStyle.plate("NOVA TERRA", UIStyle.PRIMARY, 26, "display")
	head.add_child(planet_label)
	v.add_child(head)
	biome_label = UIStyle.label("", 16, UIStyle.PRIMARY)
	biome_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # time + forecast can be long
	biome_label.custom_minimum_size = Vector2(300, 0)
	v.add_child(biome_label)
	var o2 := _vital("OXYGEN", "산소", UIStyle.PRIMARY)
	o2_label = o2[0]
	o2_bar = o2[1]
	v.add_child(o2[2])
	v.add_child(o2_bar)
	var suit := _vital("SUIT", "슈트", UIStyle.VIOLET)
	suit_label = suit[0]
	suit_bar = suit[1]
	v.add_child(suit[2])
	v.add_child(suit_bar)
	rocket_box = VBoxContainer.new()
	rocket_box.add_theme_constant_override("separation", 2)
	var rk := _vital("ROCKET", "로켓 연료", UIStyle.HIGHLIGHT)
	rocket_box.add_child(rk[2])
	rocket_bar = rk[1]
	rocket_box.set_meta("num", rk[0])
	rocket_box.add_child(rocket_bar)
	rocket_twr = UIStyle.label("", 16, UIStyle.HIGHLIGHT)
	rocket_box.add_child(rocket_twr)
	rocket_box.visible = false
	v.add_child(rocket_box)
	telemetry = UIStyle.label("", 16, UIStyle.MUTED)
	v.add_child(telemetry)
	hazard_icons = UIStyle.label("", 16, UIStyle.HIGHLIGHT)
	v.add_child(hazard_icons)

## Returns [number label, bar, header row].
func _vital(tag: String, ko: String, col: Color) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var k := UIStyle.kicker(tag, col)
	k.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(k)
	var ko_l := UIStyle.label(ko, 16, UIStyle.MUTED)
	ko_l.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(ko_l)
	var num := UIStyle.label("100%", 28, UIStyle.TEXT, "display")
	num.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(num)
	return [num, UIStyle.bar(col, 14.0), row]

func _build_quest() -> void:
	var qp := PanelContainer.new()
	qp.name = "QuestPanel"
	qp.add_theme_stylebox_override("panel", UIStyle.panel(0.78, UIStyle.HIGHLIGHT))
	qp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(qp)
	var qv := VBoxContainer.new()
	qv.add_theme_constant_override("separation", 6)
	qp.add_child(qv)
	qv.add_child(UIStyle.kicker("MISSION", UIStyle.HIGHLIGHT))
	quest_label = UIStyle.label("", 17, UIStyle.HIGHLIGHT)
	quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	quest_label.custom_minimum_size = Vector2(300, 0)
	qv.add_child(quest_label)
	lens_label = UIStyle.label("렌즈 · 시스템 정상", 16, UIStyle.PRIMARY)
	lens_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lens_label.custom_minimum_size = Vector2(300, 0)
	qv.add_child(lens_label)

func _build_radar() -> void:
	var rp := PanelContainer.new()
	rp.name = "RadarPanel"
	rp.add_theme_stylebox_override("panel", UIStyle.panel(0.86))
	rp.anchor_left = 1.0
	rp.anchor_right = 1.0
	rp.offset_left = -266
	rp.offset_right = -16
	rp.offset_top = 16
	rp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rp)
	_radar = rp
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 6)
	rp.add_child(rv)
	rv.add_child(UIStyle.kicker("RADAR", UIStyle.PRIMARY))
	minimap = Minimap.new()
	minimap.custom_minimum_size = Vector2(200, 200)
	rv.add_child(minimap)
	counters = UIStyle.label("", 16)
	rv.add_child(counters)
	var btns := HFlowContainer.new()
	btns.add_theme_constant_override("h_separation", 8)
	btns.add_theme_constant_override("v_separation", 8)
	rv.add_child(btns)
	var touch := DisplayServer.is_touchscreen_available()
	for spec in [["지도", "M", "map"], ["터미널", "T", "terminal"], ["손전등", "F", "flashlight"], ["조작", "H", "help"]]:   # keys shown (spec v3.1 §5)
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 16)
		b.text = button_text(spec[0], spec[1], touch)
		_tight(b, 12.0)
		b.focus_mode = Control.FOCUS_NONE
		var act: String = spec[2]
		b.pressed.connect(func(): _press_action(act))
		btns.add_child(b)

## A HUD button's text: the key it stands for, except on touch screens, which have no keys.
static func button_text(label: String, key: String, touch: bool) -> String:
	return label if touch else "%s %s" % [label, key]

## Narrower side margins for small buttons in tight rows.
func _tight(b: Button, m: float) -> void:
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb: StyleBox = b.get_theme_stylebox(st)
		if sb:
			sb.content_margin_left = m
			sb.content_margin_right = m

func _build_centre() -> void:
	compass = Compass.new()
	compass.anchor_left = 0.5
	compass.anchor_right = 0.5
	compass.offset_left = -170
	compass.offset_right = 170
	compass.offset_top = 16
	compass.offset_bottom = 58
	root.add_child(compass)

	var ret := Reticle.new()
	ret.set_anchors_preset(Control.PRESET_CENTER)
	ret.offset_left = -18
	ret.offset_right = 18
	ret.offset_top = -18
	ret.offset_bottom = 18
	root.add_child(ret)
	var tv := VBoxContainer.new()
	tv.set_anchors_preset(Control.PRESET_CENTER)
	tv.offset_left = 34
	tv.offset_top = 14
	tv.custom_minimum_size = Vector2(260, 0)
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(tv)
	target_title = UIStyle.label("", 20, UIStyle.HIGHLIGHT, "heavy")
	target_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	target_title.add_theme_constant_override("shadow_offset_y", 2)
	target_sub = UIStyle.label("", 16, UIStyle.TEXT)
	target_sub.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	target_sub.add_theme_constant_override("shadow_offset_y", 2)
	target_bar = UIStyle.bar(UIStyle.GREEN, 8.0)
	target_bar.custom_minimum_size = Vector2(220, 8)
	tv.add_child(target_title)
	tv.add_child(target_sub)
	tv.add_child(target_bar)
	_on_target("", "", 0.0)

func _build_bottom() -> void:
	var prompt_row := HBoxContainer.new()
	prompt_row.name = "PromptRow"
	prompt_row.anchor_left = 0.0
	prompt_row.anchor_right = 1.0
	prompt_row.anchor_top = 1.0
	prompt_row.anchor_bottom = 1.0
	prompt_row.offset_top = -182
	prompt_row.offset_bottom = -138
	prompt_row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	prompt_row.alignment = BoxContainer.ALIGNMENT_CENTER
	prompt_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(prompt_row)
	interact_label = UIStyle.plate("", UIStyle.HIGHLIGHT, 20)
	interact_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	interact_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	interact_label.visible = false
	prompt_row.add_child(interact_label)

	hotbar = HBoxContainer.new()
	hotbar.anchor_left = 0.5
	hotbar.anchor_right = 0.5
	hotbar.anchor_top = 1.0
	hotbar.anchor_bottom = 1.0
	hotbar.offset_left = -230
	hotbar.offset_right = 230
	hotbar.offset_top = -124
	hotbar.offset_bottom = -16
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.add_theme_constant_override("separation", 10)
	root.add_child(hotbar)
	for spec in TOOLS:
		var b := UIStyle.style_button(Button.new())
		b.name = spec[2]
		b.custom_minimum_size = Vector2(138, 108)
		b.focus_mode = Control.FOCUS_NONE
		var normal := UIStyle.slant(Color(UIStyle.PANEL, 0.82), Color(UIStyle.PRIMARY, 0.45), 2)
		var active := UIStyle.slant(Color(UIStyle.PRIMARY, 0.3), UIStyle.PRIMARY, 3)
		active.shadow_color = Color(UIStyle.PRIMARY, 0.45)
		active.shadow_size = 12
		_tool_box[spec[2]] = [normal, active]
		b.add_theme_stylebox_override("normal", normal)
		var inner := VBoxContainer.new()
		inner.set_anchors_preset(Control.PRESET_FULL_RECT)
		inner.alignment = BoxContainer.ALIGNMENT_CENTER
		inner.add_theme_constant_override("separation", 0)
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(inner)
		var ic := UIStyle.icon(Items.icon_path("tool_" + spec[2]), 60.0)
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		inner.add_child(ic)
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(UIStyle.label(spec[0], 18, UIStyle.PRIMARY, "display"))
		row.add_child(UIStyle.label(spec[1], 18, UIStyle.TEXT, "heavy"))
		inner.add_child(row)
		var tool_id: String = spec[2]
		b.pressed.connect(func(): if world and world.has_method("select_tool"): world.select_tool(tool_id))
		hotbar.add_child(b)

	toast_box = Control.new()
	toast_box.name = "Toasts"
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(toast_box)

func _build_warning() -> void:
	warn_band = PanelContainer.new()
	warn_band.name = "WarningBand"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UIStyle.ACCENT.darkened(0.35), 0.88)
	sb.border_color = UIStyle.ACCENT
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	warn_band.add_theme_stylebox_override("panel", sb)
	warn_band.anchor_left = 0.0
	warn_band.anchor_right = 1.0
	warn_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	warn_band.visible = false
	root.add_child(warn_band)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	warn_band.add_child(h)
	for side in 2:
		var st := UIStyle.Stripes.new(Color(UIStyle.HIGHLIGHT, 0.85))
		st.custom_minimum_size = Vector2(64, 0)
		_stripes.append(st)
		if side == 0:
			h.add_child(st)
		else:
			warn_banner = UIStyle.label("", 24, Color.WHITE, "heavy")
			warn_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			warn_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			warn_banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h.add_child(warn_banner)
			h.add_child(st)

func _build_cards() -> void:
	_build_info_cards()
	science_card = PanelContainer.new()
	science_card.name = "ScienceCard"
	science_card.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.HIGHLIGHT))
	science_card.visible = false
	root.add_child(science_card)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 8)
	science_card.add_child(sv)
	var tag := HBoxContainer.new()
	tag.add_theme_constant_override("separation", 10)
	tag.add_child(UIStyle.kicker("SCIENCE NOTE", UIStyle.HIGHLIGHT))
	tag.add_child(UIStyle.label("과학 노트", 16, UIStyle.MUTED))
	sv.add_child(tag)
	note_title = UIStyle.label("", 26, UIStyle.HIGHLIGHT, "heavy")
	sv.add_child(note_title)
	note_body = UIStyle.label("", 18)
	note_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note_body.custom_minimum_size = Vector2(480, 0)
	sv.add_child(note_body)
	var sclose := UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT)
	sclose.text = "확인"
	sclose.focus_mode = Control.FOCUS_NONE
	sclose.size_flags_horizontal = Control.SIZE_SHRINK_END
	sclose.custom_minimum_size = Vector2(140, 52)
	sclose.pressed.connect(_close_note)
	sv.add_child(sclose)

	death_dim = ColorRect.new()
	death_dim.color = Color(UIStyle.BG, 0.6)
	death_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	death_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_dim.visible = false
	root.add_child(death_dim)
	death_panel = PanelContainer.new()
	death_panel.name = "DeathPanel"
	death_panel.add_theme_stylebox_override("panel", UIStyle.panel(0.96, UIStyle.ACCENT))
	death_panel.set_anchors_preset(Control.PRESET_CENTER)
	death_panel.offset_left = -290
	death_panel.offset_right = 290
	death_panel.offset_top = -130
	death_panel.visible = false
	root.add_child(death_panel)
	var dv := VBoxContainer.new()
	dv.add_theme_constant_override("separation", 10)
	death_panel.add_child(dv)
	dv.add_child(UIStyle.kicker("SIGNAL LOST", UIStyle.ACCENT))
	dv.add_child(UIStyle.label("생명 유지 장치 정지", 36, UIStyle.ACCENT, "heavy"))
	death_cause = UIStyle.label("", 18)
	death_cause.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	death_cause.custom_minimum_size = Vector2(520, 0)
	dv.add_child(death_cause)
	respawn_button = UIStyle.cta_button(Button.new(), UIStyle.ACCENT, 22)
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
		"help": Events.open_help.emit()

## Enter starts again from the death panel (spec v3.1 §5).
func _unhandled_input(event: InputEvent) -> void:
	if death_panel and death_panel.visible and event is InputEventKey and event.pressed and not event.echo \
			and (event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER):
		_respawn()
		get_viewport().set_input_as_handled()
	elif quiz_toast and quiz_toast.visible and event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_Y \
			and not (world != null and world.get("ui_open") == true):
		_open_quiz()
		get_viewport().set_input_as_handled()

func _process(dt: float) -> void:
	o2_bar.value = GameState.oxygen
	suit_bar.value = GameState.suit
	o2_label.text = "%d%%" % int(GameState.oxygen)
	suit_label.text = "%d%%" % int(GameState.suit)
	o2_label.add_theme_color_override("font_color", UIStyle.ACCENT if GameState.oxygen < 25 else UIStyle.TEXT)
	suit_label.add_theme_color_override("font_color", UIStyle.ACCENT if GameState.suit < 25 else UIStyle.TEXT)
	_update_rocket()
	_info_t -= dt
	if _info_t <= 0.0:   # 4 Hz: text that does not need every frame (spec v3.1 §6.6)
		_info_t = 0.25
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
		warn_band.modulate.a = 0.8 + 0.2 * sin(Time.get_ticks_msec() * 0.012)
		if _warn_time <= 0.0:
			warn_band.visible = false
	if flash.color.a > 0.0:
		flash.color.a = maxf(0.0, flash.color.a - dt * 1.6)
	var cur: String = world.current_tool() if world != null and world.has_method("current_tool") else ""
	if cur != _active_tool:
		_active_tool = cur
		for b in hotbar.get_children():
			var on: bool = b.name == cur
			b.add_theme_stylebox_override("normal", _tool_box[String(b.name)][1 if on else 0])
			b.modulate = Color.WHITE if on else Color(1, 1, 1, 0.72)
	_layout_dynamic()
	_stack_toasts(dt)

## Toasts stack top-down in time order inside their column; only the newest that fit are shown.
func _stack_toasts(dt: float) -> void:
	var kids := toast_box.get_children()
	var avail := toast_box.size.y
	var used := 0.0
	var first := kids.size()
	for i in range(kids.size() - 1, -1, -1):
		var hgt: float = kids[i].size.y + 8.0
		if used + hgt > avail and i < kids.size() - 1:
			break
		used += hgt
		first = i
	var y := 0.0
	for i in kids.size():
		var t: Control = kids[i]
		t.visible = i >= first
		if not t.visible:
			continue
		t.position.y = lerpf(t.position.y, y, clampf(dt * 12.0, 0.0, 1.0)) if t.has_meta("placed") else y
		t.set_meta("placed", true)
		y += t.size.y + 8.0

func _build_info_cards() -> void:
	info_card = PanelContainer.new()
	info_card.name = "InfoCard"
	info_card.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.VIOLET))
	info_card.visible = false
	root.add_child(info_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	info_card.add_child(v)
	info_title = UIStyle.label("", 22, UIStyle.VIOLET, "heavy")
	v.add_child(info_title)
	info_image = TextureRect.new()
	info_image.custom_minimum_size = Vector2(320, 160)
	info_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	v.add_child(info_image)
	info_body = UIStyle.label("", 18)
	info_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_body.custom_minimum_size = Vector2(480, 0)
	v.add_child(info_body)
	quiz_toast = PanelContainer.new()
	quiz_toast.name = "QuizToast"
	quiz_toast.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.HIGHLIGHT))
	quiz_toast.visible = false
	quiz_toast.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_quiz_toast
	root.add_child(quiz_toast)
	var row := HFlowContainer.new()   # the button drops under the text in a narrow column
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 8)
	quiz_toast.add_child(row)
	var ql := UIStyle.label("렌즈 퀴즈 도착 (선택)", 18, UIStyle.TEXT, "heavy")
	ql.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ql)
	var qb := UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT, 17)
	qb.text = button_text("지금 풀기", "Y", DisplayServer.is_touchscreen_available())
	qb.focus_mode = Control.FOCUS_NONE
	qb.pressed.connect(_open_quiz)
	row.add_child(qb)
	Events.info_card.connect(_on_info_card)
	Events.quiz_ready.connect(_on_quiz_ready)

## Picture / fact card; waits while a science note is open, hides itself after 8 s.
func _on_info_card(title: String, body: String, image_path: String) -> void:
	if science_card.visible:
		_info_pending.append([title, body, image_path])
		return
	info_title.text = title
	info_body.text = body
	info_image.texture = load(image_path) if image_path != "" and ResourceLoader.exists(image_path) else null
	info_image.visible = info_image.texture != null
	_info_current = [title, body, image_path]
	info_card.visible = true
	UIStyle.slide_in(info_card, 0.0, Vector2.ZERO)
	_info_token += 1
	var token := _info_token
	get_tree().create_timer(8.0).timeout.connect(func(): if token == _info_token: info_card.visible = false)

func _on_quiz_ready() -> void:
	quiz_toast.visible = true
	_quiz_token += 1
	var token := _quiz_token
	get_tree().create_timer(10.0).timeout.connect(func(): if token == _quiz_token: quiz_toast.visible = false)

func _open_quiz() -> void:
	quiz_toast.visible = false
	Events.open_terminal.emit("academy:quiz")

func _on_toast(text: String, icon_path: String = "") -> void:
	var pc := PanelContainer.new()
	var sb := UIStyle.panel(0.92, UIStyle.PRIMARY)
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	pc.add_theme_stylebox_override("panel", sb)
	pc.custom_minimum_size = Vector2(_toast_w, 0)
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	pc.add_child(row)
	if icon_path != "":
		row.add_child(UIStyle.icon(icon_path, 40.0))
	var l := UIStyle.label(text, 17)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(_toast_w - (90 if icon_path != "" else 40), 0)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	toast_box.add_child(pc)
	pc.position.x = 90.0
	pc.modulate.a = 0.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(pc, "position:x", 0.0, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(pc, "modulate:a", 1.0, 0.2)
	tw.chain().tween_interval(3.4)
	tw.chain().tween_property(pc, "modulate:a", 0.0, 0.4)
	tw.chain().tween_callback(pc.queue_free)
	pc.set_meta("tween", tw)
	while toast_box.get_child_count() > 5:
		var old: Node = toast_box.get_child(0)
		if old.has_meta("tween"):
			(old.get_meta("tween") as Tween).kill()
		toast_box.remove_child(old)
		old.queue_free()

func _on_warning(_id: String, seconds: float, text: String) -> void:
	warn_banner.text = "경보 · %s  (%d초)" % [text, int(ceil(seconds))]
	warn_band.visible = true
	_warn_time = maxf(4.0, seconds)

func _on_target(title: String, sub: String, progress: float) -> void:
	target_title.text = title
	target_sub.text = sub
	target_bar.value = progress * 100.0
	target_title.visible = title != ""
	target_sub.visible = title != ""
	target_bar.visible = title != "" and progress > 0.0

func _on_note(note_id: String) -> void:
	if info_card.visible:   # a science note matters more than a picture card: it waits
		info_card.visible = false
		_info_token += 1
		_info_pending.push_front(_info_current)
	if science_card.visible:
		_note_queue.append(note_id)
		return
	var n: Dictionary = ScienceNotes.get_note(note_id)
	note_title.text = n["title"]
	note_body.text = ScienceNotes.text(note_id, GameState.edu_level)
	_note_id = note_id
	science_card.visible = true
	UIStyle.slide_in(science_card, 0.0, Vector2.ZERO)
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
	_note_id = ""
	if not _note_queue.is_empty():   # waiting notes first, then the waiting picture cards
		_on_note(_note_queue.pop_front())
	elif not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

func _on_flash(col: Color, strength: float) -> void:
	flash.color = Color(col.r, col.g, col.b, clampf(strength, 0.0, 0.8))

func _on_died(cause: String) -> void:
	death_cause.text = "원인: %s\n산소 또는 슈트가 바닥났습니다. 재해 경보가 울리면 대피하고, 탐사정에서 보급하세요." % (cause if cause != "" else "알 수 없음")
	var in_cave: bool = world != null and world.has_method("in_cave") and world.in_cave()
	respawn_button.text = ("동굴 입구에서 다시 시작" if in_cave else "탐사정에서 다시 시작") + " (포획 화물 절반 손실)"
	death_panel.visible = true
	death_dim.visible = true
	UIStyle.slide_in(death_panel, 0.0, Vector2.ZERO)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _respawn() -> void:
	death_panel.visible = false
	death_dim.visible = false
	GameState.respawn()
	if world and world.has_method("respawn_player"):
		world.respawn_player()

## Corner-bracket reticle with a centre dot.
class Reticle extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var s := size
		var c := s * 0.5
		var col := Color(UIStyle.PRIMARY, 0.9)
		var k := 8.0
		for corner in [Vector2(0, 0), Vector2(s.x, 0), Vector2(0, s.y), s]:
			var dx := k if corner.x == 0.0 else -k
			var dy := k if corner.y == 0.0 else -k
			draw_line(corner, corner + Vector2(dx, 0), col, 2.0)
			draw_line(corner, corner + Vector2(0, dy), col, 2.0)
		draw_circle(c, 2.5, Color(UIStyle.TEXT, 0.95))
