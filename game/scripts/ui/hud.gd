extends CanvasLayer
## In-game HUD, built in code (spec v2 §5). Reads GameState every frame; listens to Events. bind(world)
## gives it the player/planet for compass, radar and telemetry.
## v4.5 §2 (docs/technical.md §7.v45): the HUD clears the game view.
## - Left column: a compact status panel (planet chip, thin O₂ / suit bars; the details fold out for
##   DETAILS_SEC on the info key, a click or a tap), the mission on one line (it unfolds for MISSION_SEC
##   when it changes or the lens speaks) and the alerts (hazards, danger values as warning chips).
## - Right column: a small radar with one info line under it (도감 · 코어 · 크레딧); with touch, one
##   "메뉴" button that opens 지도 · 터미널 · 손전등 · 조작법 · 설정 (desktop: the keys).
## - Top: the compass (wide screens), the slim hazard band, the science-note banner.
## - Bottom: a small tool bar, the interact prompt, at most MAX_NOTICES notices at the bottom right.
## - HUD modes: full → minimal (bars, reticle, alerts) → hidden (alerts only), the U key / the menu,
##   kept in the settings file. Alerts show in every mode.
## - coverage(): the share of the screen the HUD covers (touch buttons not counted).

const Planets = preload("res://data/planets.gd")
const Species = preload("res://data/species.gd")
const Items = preload("res://data/items.gd")
const ScienceNotes = preload("res://data/science_notes.gd")
const Illustrations = preload("res://data/illustrations.gd")
const Minimap = preload("res://scripts/ui/minimap.gd")
const Compass = preload("res://scripts/ui/compass.gd")
const TouchControls = preload("res://scripts/player/touch_controls.gd")

const TOOLS := [["1", "스캐너", "scanner"], ["2", "포획기", "capture"], ["3", "레이저", "laser"]]
## The columns on a computer (phones widen the left one with their bigger text: _size_columns).
const PANEL_W := 300.0         # left column panels
const LEFT_W := 332.0          # 16 + PANEL_W + 16
const INFO_W := 250.0          # the radar's info line, the widest piece of the right column
const RIGHT_W := 282.0         # 16 + INFO_W + 16 (the radar itself is narrower, right-aligned)
const MODE_SIDES := 654.0      # mode_for keeps the v4.4 thresholds (side columns 372 + 282)
const MAP_PX := 150.0          # radar map side; with touch 120 (landscape) / 130 (portrait)
const HOT_PX := 64.0           # a tool button (with touch: at least HUD_FINGER_CSS)
const HUD_FINGER_CSS := 44.0   # the HUD's own finger targets (the touch controls keep UIStyle.TOUCH_CSS)
## v4.2 §3: an education popup stays NOTE_SEC (a new one gets its own), and the interact key closes it.
const NOTE_SEC := 10.0
const CAPTURE_SEC := 5.0       # the "포획 완료" card stays this long
const DETAILS_SEC := 8.0
const MISSION_SEC := 6.0
const MENU_SEC := 8.0
const TAP_SLIDE := 24.0        # v4.5.2 (D4): a menu item works on a tap: moved less than this
const TAP_SEC := 0.5           # and held less than this
const CARD_GAP := 12.0
const CARD_FRAC := 0.45        # wide screens: the banner is at most this share of the width
const THUMB := Vector2(96, 60) # the banner's picture
const NOTICE_W := 320.0
const MAX_NOTICES := 2
const QUIZ_AFTER := 60.0       # v4.8 U3: s after a landing before the quiz notice comes up
const NOTICE_GAP_CSS := 16.0   # v4.8 U3: in landscape the notices keep this clear of the touch buttons (CSS px)
const BANNER_LINES := 8        # the banner's text after 자세히 (no picture card)
## Danger values shown as warning chips (the details keep every reading).
const DANGER_HOT := 45.0
const DANGER_COLD := -40.0
const DANGER_RAD := 2.0
const MODE_NAMES := {"full": "기본", "minimal": "최소", "hidden": "숨김"}
const MENU_ITEMS := [["지도", "M", "map"], ["터미널", "T", "terminal"], ["손전등", "F", "flashlight"], ["조작법", "H", "help"],
	["설정", "O", "settings"]]   # v4.8 U2: 설정 took the HUD mode's place (it is one of them, and the U key)

var world: Node = null
var root: Control
var hud_mode := "full"            # full | minimal | hidden (GameState.hud_mode)
var status_panel: PanelContainer
var chip: HBoxContainer           # planet plate + region: a click unfolds the details (desktop)
var region_label: Label
var details: VBoxContainer        # folded readouts: location line, ground, telemetry, thrust
var quest_panel: PanelContainer
var alert_panel: PanelContainer
var o2_bar: ProgressBar
var suit_bar: ProgressBar
var o2_label: Label
var suit_label: Label
var planet_label: Label
var biome_label: Label
var surface_line: Label        # v4 §1: the ground underfoot and the move factor ("얼음 · 미끄러움")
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
var _info_left := 0.0          # seconds the picture card stays (tick_cards)
var _note_left := 0.0          # seconds the science note stays (tick_cards)
var _card_x := 0.0             # the education card's column (apply_layout)
var _card_w := 480.0
var hotbar: HBoxContainer
var minimap: Control
var compass: Control
var science_card: PanelContainer  # v4.5: the note banner
var note_thumb: TextureRect
var note_title: Label
var note_body: Label
var note_more: Button             # "자세히": the picture card (world.open_picture_card) or the whole note
var death_panel: PanelContainer
var death_dim: ColorRect
var flash: ColorRect
var hazard_icons: Label
var rocket_box: HBoxContainer
var rocket_bar: ProgressBar
var rocket_twr: Label
var death_cause: Label
var respawn_button: Button
var note_token := 0
var menu_button: Button
var menu_drawer: PanelContainer
var _menu_grid: GridContainer
var _menu_items := {}             # id -> Button (map, terminal, flashlight, help, settings)
var _warn_time := 0.0
var _warn_text := ""
var _warn_left := 0.0       # s until the hazard starts (the band stays at least 4 s)
var _band_on_top := false   # portrait: the band at the top between the columns (no room under the panels)
var _glitch := false
var _note_queue: Array = []       # waiting banners: [title, body, concept, note id]
var _note_current: Array = []     # the banner on screen: [title, body, concept, note id]
var _info_current: Array = []     # the picture card on screen: [title, body, image_path]
var _note_id := ""
var _note_concept := ""
var _note_pic := ""   # the banner's picture while it still loads (tick_cards shows it when it is there)
var _left: VBoxContainer
var _radar: PanelContainer
var _radar_info: PanelContainer
var _target_box: VBoxContainer
var _prompt_row: HBoxContainer
var _g_full: Control              # shown in the full mode only
var _g_aim: Control               # reticle, target readout, prompt: full and minimal
var _g_tools: Control             # the tool bar: full, and with touch in every mode
var _stripes: Array = []
var _mode := "wide"               # wide | cramped (short landscape, e.g. 4:3) | portrait
var _rocket_shown := Vector2i(-1, -1)
var _info_t := 0.0                # world readouts refresh at 4 Hz (and at once on quest changes)
var _low_shown := Vector2i(-1, -1)   # oxygen / suit below 25 % as last coloured (v4.2 §8)
var _tool_box := {}
var _tool_tags := {}              # tool id -> the label with its name
var _active_tool := ""
var _details_left := 0.0
var _mission_left := 0.0
var _menu_left := 0.0
var _item_down := {}           # v4.5.2 (D4): the press on a menu item: "at" (on the canvas), "ms", "moved"
var _quest_head := ""             # the mission's first line as last shown (a change unfolds it)
var _taps := {}                   # finger index -> [position, msec] for a tap on the status panel
var _banner_lines := 1            # the banner text's lines as asked (1; BANNER_LINES after 자세히)
var _card_fold_h := 0.0           # the open education card's height before 자세히 (v4.5.1 M3)
var reticle: Reticle              # tool modes (spec v3.2 §4)
var edge_tint: EdgeTint           # faint red screen edge while the laser fires
var threat_mark: ThreatMark       # v4.2 §6.3: direction and distance of a warning / attacking animal
var attack_edge: AttackEdge       # v4.2 §6.3: orange-red screen edge while an attack winds up
var _threat_t := 0.0
var capture_card: PanelContainer  # "포획 완료" (spec v3.2 §4.3), a notice
var capture_swatch: Swatch
var capture_name: Label
var capture_hint: Label
var _capture_left := 0.0
var _target_on := false
var _target_prog := 0.0
var _bar_fills := {}
var coach: Coach                  # v4.8 U3: the first landing's guide
var landed_sec := INF             # s since the landing on this planet (INF: no landing to wait after)
var goal := {}                    # v4.8 U3: the mission's place on this map (Objective)
var _coach_due := false
var _lens_held := false           # a lens line came while the guide was up: it shows after it
var _quiz_waiting := false        # a quiz came that may not show yet (tick_quiz)
var _quiz_left := 0.0
var _dialogue_hidden: Array = []   # [control, was visible] tucked away under a story dialogue
## v4.4: the touch controls once they are on screen (attach_touch): the HUD places their buttons clear
## of its panels and makes its own buttons finger-sized.
var touch: CanvasLayer = null
var touch_rects := {}              # where the touch buttons are (TouchControls.layout)
var _finger_buttons: Array = []    # the banner's 자세히 and the quiz notice's button
var _quiz_button: Button
var _css := 1.0                    # CSS px per logical px (UIStyle.css_per_px), at the last layout
var _map_px := MAP_PX
var _panel_w := PANEL_W
var _info_w := INFO_W
var _hot_px := HOT_PX
var _hot_w := HOT_PX              # a tool button's width: its name fits (v4.8 U4)
var _hot_rect := Rect2()           # the tool bar where it is (centred; moved left of touch buttons)
var _prompt_h := 34.0
var _right_end := 0.0              # bottom of the right column (radar, info line, menu button)
var _left_fold_h := 0.0            # the left column's height with everything folded

func _ready() -> void:
	layer = 10
	hud_mode = GameState.parse_hud_mode(GameState.hud_mode)
	_quiz_waiting = not GameState.pending_quiz.is_empty()   # (a cave or a warp made this HUD before it was told)
	_build()
	Events.toast.connect(_on_toast)
	Events.toast_icon.connect(_on_toast)
	Events.quest_changed.connect(func(): _info_t = 0.0)
	Events.lens_say.connect(_on_lens)
	Events.hazard_warning.connect(_on_warning)
	Events.hazard_started.connect(func(_id): pass)
	Events.interact_prompt.connect(func(t): interact_label.text = prompt_text(t, touch != null); interact_label.visible = t != "")
	Events.target_info.connect(_on_target)
	Events.science_note.connect(_on_note)
	Events.screen_flash.connect(_on_flash)
	Events.sky_flash.connect(_on_flash)   # same soft full-screen flicker, without the post-FX hit glow
	Events.planet_loaded.connect(func(_id): _coach_due = GameState.coach_pending and not GameState.coach_done)
	Events.hud_glitch.connect(func(a): _glitch = a; minimap.glitch = a; compass.glitch = a)
	GameState.died.connect(_on_died)
	get_viewport().size_changed.connect(func(): apply_layout(get_viewport().get_visible_rect().size))
	GameState.text_size_changed.connect(func(): apply_layout(get_viewport().get_visible_rect().size))
	apply_layout(get_viewport().get_visible_rect().size)
	UIStyle.slide_in(_left, 0.05)
	UIStyle.slide_in(_radar, 0.08, Vector2(48, 0))
	UIStyle.slide_in(hotbar, 0.18, Vector2(0, 40))

## The canvas keeps its short side at 720 logical px (project setting): landscape screens are
## 720 tall, phones in portrait ~720 wide. Three layouts:
## - wide: compass, band and banner at the top between the columns;
## - cramped (landscape too narrow for a centre column wider than 480, e.g. 4:3 tablets): no compass;
## - portrait: the band under the panels, the banner over the top panels (below them it would cover
##   the middle of the view).
## (v4.5 keeps the v4.4 thresholds: the side columns of v4.4, 372 + 282.)
static func mode_for(sz: Vector2) -> String:
	if sz.y > sz.x or sz.x - MODE_SIDES < 160.0:   # (v4.4: a square screen has no centre column either)
		return "portrait"
	return "cramped" if sz.x - MODE_SIDES < 480.0 else "wide"

## Font size in logical px for `design` px text: at least UIStyle.TEXT_CSS CSS px on this screen.
func _fs(design: int) -> int:
	return UIStyle.text_px(design, _css)

## A finger target of the HUD on this screen with touch: `design` logical px, or more where that is
## under HUD_FINGER_CSS CSS px.
func _fp(design: float) -> float:
	return maxf(design, ceilf(HUD_FINGER_CSS / maxf(_css, 0.01)))

## A touch-control button's size here (UIStyle.TOUCH_CSS, as TouchControls.button_size).
func _finger(design: float) -> float:
	return maxf(design, ceilf(UIStyle.TOUCH_CSS / maxf(_css, 0.01)))

func apply_layout(sz: Vector2) -> void:
	_settle_slides()
	_mode = mode_for(sz)
	_css = UIStyle.css_per_px(get_viewport())
	counters.text = _counters_text(Sectors.of_planet(GameState.current_planet))
	var isb := _radar_info.get_theme_stylebox("panel") as StyleBoxFlat   # narrow sides in the radar column (D1)
	isb.content_margin_left = 6 if _mode == "portrait" else 12
	isb.content_margin_right = 6 if _mode == "portrait" else 10
	_fit_text(root)
	compass.text_px = _fs(16)
	threat_mark.font_px = _fs(15)
	minimap.text_px = _fs(16)
	_size_columns(sz)
	_size_for_touch(sz)
	_size_bottom(sz)
	var span := card_span(sz, _mode, 16.0 + _panel_w + 16.0, 16.0 + maxf(_map_px + 16.0, _info_w) + 16.0)
	_card_x = span.x
	_card_w = span.y
	if _mode == "portrait":   # v4.5.1 (M3): left of the radar and the menu button under it
		var col := maxf(_radar.get_combined_minimum_size().x, menu_button.get_combined_minimum_size().x if touch != null else 0.0)
		_card_w = sz.x - 16.0 - col - CARD_GAP - _card_x
	_size_banner()
	_size_info_body()
	# compass: centred on the reticle, slim
	var ch := float(compass.text_px) + 20.0
	compass.offset_left = -150.0
	compass.offset_right = 150.0
	compass.offset_top = 16.0
	compass.offset_bottom = 16.0 + ch
	for st in _stripes:
		st.custom_minimum_size.x = 16.0 if _mode == "cramped" else 28.0
	_apply_mode()
	_layout_dynamic(1.0)
	if menu_drawer.visible:   # v4.5.2 (D2): the drawer's spot is chosen on open and on a new layout only
		_place_menu(sz)

## A new layout ends the entrance slides (they would carry a piece back to where it rested before:
## the tool bar grows when the touch controls come up).
func _settle_slides() -> void:
	for c in [_left, _radar, hotbar]:
		var tw = c.get_meta("slide_tween") if c.has_meta("slide_tween") else null
		if tw is Tween and (tw as Tween).is_valid() and (tw as Tween).is_running():
			(tw as Tween).kill()
			c.modulate.a = 1.0
	_left.position = Vector2(16, 16)

## v4.5 §2: every label and button of the HUD at least UIStyle.TEXT_CSS CSS px on the screen (a 16 px
## label on a phone's 720 px canvas was 8 CSS px). Each keeps its design size in meta "fs".
func _fit_text(n: Node) -> void:
	for c in n.find_children("*", "Control", true, false) + [n]:
		if c is Label or c is Button:
			if not c.has_meta("fs"):
				c.set_meta("fs", c.get_theme_font_size("font_size"))
			c.add_theme_font_size_override("font_size", _fs(int(c.get_meta("fs"))))

## The left column follows the text size (a phone: up to 340 px); the radar's info line is as wide as
## its text needs (at least INFO_W), never into the left column.
func _size_columns(sz: Vector2) -> void:
	var k := float(_fs(16)) / 16.0
	_panel_w = minf(340.0, PANEL_W + (k - 1.0) * 100.0)
	_left.custom_minimum_size.x = _panel_w
	var inner := _panel_w - 22.0
	for l in [biome_label, surface_line, telemetry, rocket_twr, quest_label, lens_label]:
		l.custom_minimum_size.x = inner
	_fit_alert()
	var f: Font = counters.get_theme_font("font")
	var need := f.get_string_size("도감 000 · 코어 0/0 · 00000 CR", HORIZONTAL_ALIGNMENT_LEFT, -1, counters.get_theme_font_size("font_size")).x + 22.0
	_info_w = minf(maxf(INFO_W, ceilf(need)), sz.x - (16.0 + _panel_w + 12.0) - 16.0)

## v4.4: with touch controls up the HUD's buttons are finger-sized (HUD_FINGER_CSS: the menu button and
## its items, the banner's 자세히, the quiz notice's button, the tools). The radar map is smaller then.
func _size_for_touch(sz: Vector2) -> void:
	var on := touch != null
	var h := _fp(UIStyle.TOUCH) if on else UIStyle.finger
	var mw := _fp(UIStyle.TOUCH) if on else UIStyle.finger_size().x
	for b in _finger_buttons + [menu_button]:
		b.custom_minimum_size = Vector2(mw, h)
		b.size = b.size.max(b.custom_minimum_size)
	var iw := mw
	for id in _menu_items:
		(_menu_items[id] as Button).custom_minimum_size = Vector2.ZERO   # what its words need now (not what they needed with a key)
		iw = maxf(iw, (_menu_items[id] as Button).get_combined_minimum_size().x)
	for id in _menu_items:
		(_menu_items[id] as Button).custom_minimum_size = Vector2(iw, h)
	_map_px = 120.0 if on else MAP_PX
	minimap.custom_minimum_size = Vector2(_map_px, _map_px)
	_radar.offset_left = -(16.0 + _map_px + 16.0)
	_radar.offset_right = -16.0
	_radar.offset_bottom = _radar.offset_top   # (as tall as its map again when that shrinks: the counters stand right under it)
	_hot_px = _fp(HOT_PX) if on else maxf(HOT_PX, UIStyle.finger)
	_show_tool_tags()
	var any: Label = _tool_tags["scanner"]
	var words := 0.0
	for id in _tool_tags:
		words = maxf(words, any.get_theme_font("font").get_string_size(_tool_tags[id].text, HORIZONTAL_ALIGNMENT_LEFT, -1, any.get_theme_font_size("font_size")).x)
	_hot_w = maxf(_hot_px, ceilf(words) + 14.0)
	_hot_px = maxf(_hot_px, 30.0 + any.get_theme_font("font").get_height(any.get_theme_font_size("font_size")))

## The tool bar (centred at the bottom) and the interact prompt above it.
func _size_bottom(sz: Vector2) -> void:
	var w := _hot_w * 3.0 + 16.0
	var name_h := 0.0
	for id in _tool_tags:
		name_h = maxf(name_h, (_tool_tags[id] as Label).get_combined_minimum_size().y)
	for b in hotbar.get_children():
		b.custom_minimum_size = Vector2(_hot_w, _hot_px)
		var ic: Control = b.get_meta("icon")
		ic.custom_minimum_size = Vector2.ONE * floorf(_hot_px - name_h - 6.0)
	_hot_rect = Rect2(sz.x * 0.5 - w * 0.5, sz.y - 16.0 - _hot_px, w, _hot_px)
	hotbar.offset_left = -w * 0.5
	hotbar.offset_right = w * 0.5
	hotbar.offset_top = -(16.0 + _hot_px)
	hotbar.offset_bottom = -16.0
	_prompt_h = ceilf(interact_label.get_theme_font("font").get_height(interact_label.get_theme_font_size("font_size")) + 10.0)
	_prompt_row.offset_bottom = -(16.0 + _hot_px + 8.0)
	_prompt_row.offset_top = _prompt_row.offset_bottom - _prompt_h
	_prompt_row.offset_left = 0.0
	_prompt_row.offset_right = 0.0

## Shows what the HUD mode keeps: full (everything), minimal (the vitals, the reticle, alerts), hidden
## (alerts only; the vitals come back below 25 %). With touch the tool bar and the menu button stay.
func _apply_mode() -> void:
	var full := hud_mode == "full"
	_g_full.visible = full
	if full:
		_resume_cards()
	else:
		_shelve_cards()
	_g_aim.visible = hud_mode != "hidden"
	_g_tools.visible = full or touch != null
	chip.visible = full
	quest_panel.visible = full
	details.visible = full and _details_left > 0.0
	_show_vitals()

func _show_vitals() -> void:
	var low := GameState.oxygen < 25.0 or GameState.suit < 25.0
	status_panel.visible = hud_mode != "hidden" or low

## v4.5 §2: the next HUD mode (full → minimal → hidden → full), kept in the settings file.
func cycle_hud_mode() -> void:
	var i: int = GameState.HUD_MODES.find(hud_mode)
	set_hud_mode(GameState.HUD_MODES[(i + 1) % GameState.HUD_MODES.size()])

func set_hud_mode(m: String) -> void:
	hud_mode = GameState.parse_hud_mode(m)
	GameState.set_hud_mode(hud_mode)
	_apply_mode()
	_layout_dynamic(1.0)

## Positions that follow panel heights and what is shown — cheap, run every frame.
func _layout_dynamic(dt: float) -> void:
	var sz := get_viewport().get_visible_rect().size
	if not details_open() and not mission_open():
		_left_fold_h = _left.get_combined_minimum_size().y
	_place_right_column(sz)
	compass.visible = _mode == "wide" and not warn_band.visible
	_place_band(sz)
	_place_edu_card(sz)
	if touch != null:
		_place_touch(sz)
	_place_target(sz)
	_place_notices(sz, dt)

## The radar at the top right, its info line under it, the menu button (touch) under that.
func _place_right_column(sz: Vector2) -> void:
	var radar_end := 16.0 + _radar.get_combined_minimum_size().y
	var ih := _radar_info.get_combined_minimum_size().y
	var tw := 0.0
	for line in counters.text.split("\n"):
		tw = maxf(tw, _text_w(counters, line))
	var iw := minf(_info_w, tw + _radar_info.get_theme_stylebox("panel").get_minimum_size().x + 2.0)   # as wide as its text
	if _mode == "portrait":   # v4.5.2 (D1): inside the radar column (the banner keeps left of it)
		iw = minf(iw, maxf(_radar.get_combined_minimum_size().x, menu_button.get_combined_minimum_size().x if touch != null else 0.0))
	_radar_info.position = Vector2(sz.x - 16.0 - iw, radar_end + 6.0)
	_radar_info.size = Vector2(iw, ih)
	var end := radar_end + 6.0 + ih
	if touch != null:
		var ms := menu_button.get_combined_minimum_size()
		menu_button.position = Vector2(sz.x - 16.0 - ms.x, end + 6.0)
		menu_button.size = ms
		end += 6.0 + ms.y
	_right_end = end

## The hazard band: wide and cramped at the top between the columns (in the compass's place); portrait
## the whole width under the panels (short of touch buttons beside it).
func _place_band(sz: Vector2) -> void:
	if not warn_band.visible:
		return
	var bh := warn_band.get_combined_minimum_size().y
	if _mode == "portrait":
		# under the panels it would sit in the middle of the view (a near-square screen, or a long alert
		# column): at the top between the columns instead (final review #4)
		_band_on_top = true
		for row in _band_rows(sz):
			var right: float = row[1]
			bh = _band_height(right - 16.0)
			if touch != null and (row[2] as Rect2).position.y < row[0] + bh + 12.0:
				right = minf(right, (row[2] as Rect2).position.x - 12.0)
				bh = _band_height(right - 16.0)
			if row[0] + bh <= sz.y * 0.25:
				_band_on_top = false
				warn_band.position = Vector2(16.0, row[0])
				warn_band.size = Vector2(right - 16.0, bh)
				return
		var x0 := 16.0 + _panel_w + 12.0
		var w := maxf(120.0, _radar.get_global_rect().position.x - 12.0 - x0)
		warn_band.position = Vector2(x0, 16.0)
		warn_band.size = Vector2(w, _band_height(w))
	else:
		warn_band.position = Vector2(_card_x, 16.0)
		warn_band.size = Vector2(_card_w, bh)

## The portrait band's rows, first that fits: [top, right edge, touch bounds]. The width under the
## panels; v4.5.2: else under the status column and the radar's info line, short of the menu button
## (the radar column, with the info line in three lines and the menu button under it, often reaches
## lower than the status column: a band under it went to the top on an iPhone 14).
func _band_rows(sz: Vector2) -> Array:
	var b: Rect2 = touch_rects.get("bounds", Rect2())
	var rows := [[panels_bottom() + 12.0, sz.x - 16.0, b]]
	if touch != null:
		var mb := menu_button.get_global_rect()
		var top := maxf(_left.position.y + _left.get_combined_minimum_size().y, mb.position.y - 6.0) + 12.0
		if top < rows[0][0]:
			rows.append([top, mb.position.x - 12.0, b])
	return rows

## The band's height at width `w`: its words wrapped in what the margins and stripes leave (measured
## from the font, so it holds on the frame the band appears).
func _band_height(w: float) -> float:
	var sb := warn_band.get_theme_stylebox("panel")
	var inner := w - sb.get_minimum_size().x - 16.0   # the two gaps beside the words
	for st in _stripes:
		inner -= st.custom_minimum_size.x
	var f: Font = warn_banner.get_theme_font("font")
	var fs := warn_banner.get_theme_font_size("font_size")
	var t := f.get_multiline_string_size(warn_banner.text, HORIZONTAL_ALIGNMENT_CENTER, maxf(40.0, inner), fs)
	return ceilf(t.y) + sb.get_minimum_size().y

## Places the touch buttons (TouchControls.layout) and keeps the tool bar and the interact prompt
## clear of them: on a 4:3 screen the tool bar moves left; the prompt row narrows on both sides.
func _place_touch(sz: Vector2) -> void:
	var btn := Vector2(_finger(TouchControls.DESIGN.x), _finger(TouchControls.DESIGN.y))
	var hotbar_top := sz.y - 16.0 - _hot_px
	var rects := {}
	if _mode == "portrait":   # below the panels and the alert strip, or beside the tool bar under the radar
		var band_h := warn_band.get_combined_minimum_size().y
		var strip_end := maxf(_left.position.y + _left_fold_h, _right_end) + 12.0 + band_h
		rects = TouchControls.layout(sz, true, btn, strip_end + 12.0, hotbar_top, -1.0, _right_end + 12.0)
	else:
		rects = TouchControls.layout(sz, false, btn, _right_end + 12.0, hotbar_top, _right_end + 12.0)
	if rects != touch_rects:
		touch_rects = rects
		touch.place(rects)
	var b: Rect2 = rects["bounds"]
	var w := _hot_w * 3.0 + 16.0
	var hb := Rect2(sz.x * 0.5 - w * 0.5, hotbar_top, w, _hot_px)
	var shift := minf(0.0, b.position.x - 12.0 - hb.end.x) if hb.intersects(b.grow(12.0)) else 0.0
	hotbar.offset_left = -w * 0.5 + shift
	hotbar.offset_right = w * 0.5 + shift
	_hot_rect = Rect2(hb.position + Vector2(shift, 0.0), hb.size)
	touch.set_rest(sz, _hot_rect)
	var row_top := hotbar_top - 8.0 - _prompt_h
	var m := (sz.x - b.position.x + 12.0) if Rect2(0.0, row_top, sz.x, _prompt_h).intersects(b) else 0.0
	if sz.x - 2.0 * m < interact_label.get_combined_minimum_size().x + 8.0:
		_prompt_row.offset_left = 16.0   # no room centred: left of the buttons
		_prompt_row.offset_right = -m
	else:
		_prompt_row.offset_left = m
		_prompt_row.offset_right = -m

## v4.4: the touch controls are on screen (TouchControls.show_controls): the HUD places their buttons
## clear of its panels and makes its own buttons finger-sized.
func attach_touch(tc: CanvasLayer) -> void:
	touch = tc
	tc.set("hud", self)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE   # a tap on the status panel unfolds instead (_input)
	menu_button.visible = true
	_key_labels(true)   # a finger has no keys (a touch laptop learns it at the first touch)
	coach.set_touch(true)
	apply_layout(get_viewport().get_visible_rect().size)

## The buttons' texts with their keys (keyboards) or without (touch): the menu items, the quiz notice.
func _key_labels(touch_on: bool) -> void:
	for spec in MENU_ITEMS:
		(_menu_items[spec[2]] as Button).text = button_text(spec[0], spec[1], touch_on)
	_quiz_button.text = button_text("지금 풀기", "Y", touch_on)

## Where the education banner goes across the screen: (x, width). Wide: centred in the free space
## between the left column and the right column, at most CARD_FRAC of the screen; cramped (4:3): the
## gap between them; portrait: nearly full width (over the top panels for its few seconds).
static func card_span(sz: Vector2, mode: String, left_w: float = LEFT_W, right_w: float = RIGHT_W) -> Vector2:
	if mode == "portrait":
		return Vector2(16.0, sz.x - 32.0)
	var left := left_w - 16.0 + CARD_GAP           # the left column ends at left_w - 16
	var right := sz.x - right_w + 16.0 - CARD_GAP  # the right column starts at sz.x - right_w + 16
	var w := right - left
	if mode == "wide":
		w = minf(w, sz.x * CARD_FRAC)
	return Vector2((left + right - w) * 0.5, w)

## The open education card (science note banner or picture card; never both), or null.
func edu_card() -> Control:
	if coach.visible:   # (nothing else comes up while it is there: cards_on)
		return coach
	if science_card.visible:
		return science_card
	return info_card if info_card.visible else null

## Places the open education card at the top: under the band or the compass (wide and cramped). In
## portrait (v4.5.1 M3) left of the radar column and under the O₂ and suit rows, so the vitals and the
## menu button stay in sight — at the very top (under a band there) where that would reach into the
## middle of the view (near-square screens); unfolded by 자세히 it keeps above a band under the panels.
## Returns the y under it (0: none open).
func _place_edu_card(sz: Vector2) -> float:
	var card := edu_card()
	if card == null:
		return 0.0
	if card == coach:
		return _place_coach(sz)
	var top := 16.0
	if _mode == "portrait" and warn_band.visible and _band_on_top:
		top = warn_band.position.y + warn_band.size.y + 8.0
	elif _mode != "portrait":
		if warn_band.visible:
			top = warn_band.position.y + warn_band.size.y + 8.0
		elif compass.visible:
			top = compass.offset_bottom + 8.0
	var ch := card.get_combined_minimum_size().y
	if card != science_card or _banner_lines <= 1:
		_card_fold_h = ch
	if _mode == "portrait":
		# (v4.8: and above a hazard band under the panels — with the rocket suit's fuel row the card ran into
		# it on an iPhone SE; the gap to the vitals gives a little before the card goes up over them)
		var last := sz.y * 0.25
		if warn_band.visible and not _band_on_top:
			last = minf(last, warn_band.position.y - 2.0)
		var under := minf(maxf(top, _vitals_bottom() + 8.0), last - _card_fold_h)
		if under >= maxf(top, _vitals_bottom() - 2.0):
			top = under
	if card == science_card and _banner_lines > 1:
		ch = _fit_banner_lines(top, sz)
	card.position = Vector2(_card_x, top)
	card.size = Vector2(_card_w, ch)
	return top + ch + CARD_GAP

## The guide of the first landing stays longer than a banner, so it covers nothing: wide screens have it
## under the compass; elsewhere it takes the left column's place beside the radar (the mission waits for
## its end, and the status panel too where there is no room under it — not when the vitals are low).
func _place_coach(sz: Vector2) -> float:
	var x := _card_x
	var w := _card_w
	var top := compass.offset_bottom + 4.0 if compass.visible else 16.0
	if _mode != "wide":
		x = 16.0
		var side := maxf(_radar.get_combined_minimum_size().x, _radar_info.size.x)
		if touch != null:
			side = maxf(side, menu_button.get_combined_minimum_size().x)
		w = sz.x - 16.0 - side - CARD_GAP - x
	quest_panel.visible = false
	_fit_coach(w)
	var h := coach.get_combined_minimum_size().y
	if _mode != "wide":
		_show_vitals()
		var under := _left.position.y + _left.get_combined_minimum_size().y + 8.0
		if under + h > sz.y * 0.25 and GameState.oxygen >= 25.0 and GameState.suit >= 25.0:
			status_panel.visible = false
			under = _left.position.y + _left.get_combined_minimum_size().y + 8.0 if alert_panel.visible else 16.0
		top = under
	coach.position = Vector2(x, top)
	coach.size = Vector2(w, h)
	return top + h + CARD_GAP

## The bottom of the vitals in the status panel (the O₂ and suit rows, the fuel row when it shows).
func _vitals_bottom() -> float:
	var row: Control = rocket_box if rocket_box.visible else suit_bar.get_parent()
	return row.get_global_rect().end.y

## The banner unfolded by 자세히: in portrait as many of its lines as keep it above a hazard band under
## the panels and above the middle of the screen (elsewhere all BANNER_LINES). The lines are counted
## from the font at the text's narrowest width (as _band_height does), so the count holds on the frame
## the banner unfolds and the label changes only when the count does. Returns the banner's height.
func _fit_banner_lines(top: float, sz: Vector2) -> float:
	var n := _banner_lines
	if _mode == "portrait":
		var limit := sz.y * 0.5
		if warn_band.visible and not _band_on_top:
			limit = minf(limit, warn_band.position.y - 8.0)
		# what the text may take: the room less the rest of the banner (its title, margins)
		var room := limit - top - (science_card.get_combined_minimum_size().y - note_body.get_combined_minimum_size().y)
		while n > 1 and _body_lines_h(n) > room:
			n -= 1
	if note_body.max_lines_visible != n:
		_limit_lines(note_body, n)
	return science_card.get_combined_minimum_size().y

## The height of the banner text's first `n` lines at the width it is given (the label's line gaps too).
func _body_lines_h(n: int) -> float:
	var f: Font = note_body.get_theme_font("font")
	var fs := note_body.get_theme_font_size("font_size")
	var brk := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE   # AUTOWRAP_WORD_SMART
	var h := f.get_multiline_string_size(note_body.text, HORIZONTAL_ALIGNMENT_LEFT, note_body.custom_minimum_size.x, fs, n, brk).y
	var lines := maxi(1, roundi(h / f.get_height(fs)))
	return h + float(lines - 1) * note_body.get_theme_constant("line_spacing")

## v4.5.1 (M1): the target readout sits right of the reticle; where that runs into the touch buttons
## (square and fold screens), left of it.
func _place_target(sz: Vector2) -> void:
	var w := _target_box.get_combined_minimum_size().x
	var left := 34.0
	if touch != null and touch_rects.has("bounds"):
		var r := Rect2(sz * 0.5 + Vector2(left, _target_box.offset_top), _target_box.get_combined_minimum_size())
		if r.grow(12.0).intersects(touch_rects["bounds"]):
			left = -34.0 - w
	if _target_box.offset_left != left:
		_target_box.offset_left = left
		_target_box.offset_right = left + w

## The banner's text width: the card less its picture and its 자세히.
func _size_banner() -> void:
	var w := _card_w - 22.0
	if note_thumb.visible:
		w -= THUMB.x + 10.0
	if note_more.visible:
		w -= note_more.get_combined_minimum_size().x + 10.0
	note_body.custom_minimum_size.x = maxf(80.0, w)
	note_title.custom_minimum_size.x = maxf(80.0, w)

## The picture card's text sits beside its image (when it has one).
func _size_info_body() -> void:
	var img := THUMB.x + 10.0 if info_image.visible else 0.0
	info_body.custom_minimum_size.x = maxf(80.0, _card_w - 22.0 - img)
	info_title.custom_minimum_size.x = info_body.custom_minimum_size.x

## v4.5 §2: the notices (the quiz notice, the capture card, toasts: MAX_NOTICES at most, in that order)
## are small lines at the bottom right, the newest lowest; with touch left of the touch buttons and
## clear of the tool bar and the prompt (above them when there is no room beside them). Portrait: at
## the bottom left above the prompt.
func _place_notices(sz: Vector2, dt: float) -> void:
	var items := _notice_list()
	var want := minf(NOTICE_W * float(_fs(16)) / 16.0, 380.0)
	var b: Rect2 = touch_rects.get("bounds", Rect2()) if touch != null else Rect2()
	var prompt := interact_label.get_global_rect() if interact_label.is_visible_in_tree() else Rect2()
	var slot_top := _hot_rect.position.y - 8.0 - _prompt_h   # the prompt's row
	var gap := 12.0 if _mode == "portrait" else maxf(12.0, NOTICE_GAP_CSS / maxf(_css, 0.01))
	var x1 := sz.x - 16.0
	var bottom := sz.y - 12.0
	var w := want
	if _mode == "portrait":
		bottom = slot_top - 8.0
		if b.has_area() and b.position.y < bottom:
			x1 = b.position.x - gap
		w = minf(want, x1 - 16.0)
		x1 = 16.0 + w
		# a near-square screen: above the prompt they would reach into the middle of the view — beside
		# the tool bar at the bottom left instead, when there is room (final review #4)
		var side := minf(_hot_rect.position.x, prompt.position.x if prompt.has_area() else _hot_rect.position.x) - 12.0 - 16.0
		if bottom - _stack_height(items, w) < sz.y * 0.75 and side >= 200.0:
			w = minf(want, side)
			x1 = 16.0 + w
			bottom = sz.y - 12.0
			if b.has_area() and b.position.x < x1 + 12.0:
				bottom = minf(bottom, b.position.y - 12.0)
	else:
		if b.has_area():
			x1 = b.position.x - gap
		w = minf(want, x1 - (_hot_rect.end.x + 12.0))
		var h := _stack_height(items, w)
		if prompt.has_area() and prompt.intersects(Rect2(x1 - w, bottom - h, w, h)):
			w = minf(w, x1 - (prompt.end.x + 12.0))
		if w < 200.0:   # no room beside the tool bar: above the prompt's row
			bottom = minf(slot_top, prompt.position.y if prompt.has_area() else slot_top) - 8.0
			w = minf(want, x1 - 16.0)
			# ...unless that reaches into the middle of the view (a near-square screen): left of the
			# tool bar at the bottom, when there is room (final review #4)
			var side := minf(_hot_rect.position.x, prompt.position.x if prompt.has_area() else _hot_rect.position.x) - 12.0 - 16.0
			if bottom - _stack_height(items, w) < sz.y * 0.75 and side >= 200.0:
				w = minf(want, side)
				x1 = 16.0 + w
				bottom = sz.y - 12.0
	# the smallest phones: what does not fit under the middle of the view waits (the quiz notice first)
	while items.size() > 1 and bottom - _stack_height(items, w) < sz.y * 0.75:
		items.pop_back()
	var x0 := x1 - w
	var total := _stack_height(items, w)
	var top_lim := minf(sz.y * 0.5, bottom - total)
	toast_box.position = Vector2(x0, top_lim)
	toast_box.size = Vector2(w, bottom - top_lim)
	var shown := {}
	var y := bottom
	for c in items:
		var h := (c as Control).get_combined_minimum_size().y
		y -= h
		shown[c] = true
		if c.get_parent() == toast_box:
			var t: Control = c
			var ty := y - top_lim
			t.position.y = lerpf(t.position.y, ty, clampf(dt * 12.0, 0.0, 1.0)) if t.has_meta("placed") else ty
			t.set_meta("placed", true)
			t.size = Vector2(w, h)
		else:
			(c as Control).position = Vector2(x0, y)
			(c as Control).size = Vector2(w, h)
		y -= 8.0
	for t in toast_box.get_children():
		(t as Control).visible = shown.has(t)

## The notices shown now, bottom first: the quiz notice, the capture card, then the newest toasts.
func _notice_list() -> Array:
	var out := []
	if quiz_toast.visible:
		out.append(quiz_toast)
	if capture_card.visible:
		out.append(capture_card)
	var kids := toast_box.get_children()
	for i in range(kids.size() - 1, -1, -1):
		if not (kids[i] as Node).is_queued_for_deletion():
			out.append(kids[i])
	return out.slice(0, MAX_NOTICES)

## Sets the notices' widths and returns their stacked height.
func _stack_height(items: Array, w: float) -> float:
	var h := 0.0
	for c in items:
		_notice_width(c, w)
		h += (c as Control).get_combined_minimum_size().y + 8.0
	return maxf(0.0, h - 8.0)

func _notice_width(c: Control, w: float) -> void:
	c.custom_minimum_size.x = w
	if c == capture_card:
		capture_hint.custom_minimum_size.x = w - 24.0
	elif c.has_meta("text"):
		(c.get_meta("text") as Label).custom_minimum_size.x = w - 24.0 - (c.get_meta("icon_w") as float)

## v4.5.2 (D2): where the hazard band shows when one comes up, for the open drawer to keep clear of
## (the drawer no longer moves while open). Portrait: its rows under the panels (_band_rows) down to a
## quarter of the height (a band that would reach lower goes to the top), and the top between the
## columns; wide screens: the top between the columns, down to a quarter of the height.
func _band_slots(sz: Vector2) -> Array:
	var sb := warn_band.get_theme_stylebox("panel")
	var f: Font = warn_banner.get_theme_font("font")
	var one := ceilf(f.get_height(warn_banner.get_theme_font_size("font_size"))) + sb.get_minimum_size().y
	if _mode != "portrait":
		return [Rect2(_card_x, 16.0, _card_w, maxf(one, sz.y * 0.25 - 16.0))]
	var x0 := 16.0 + _panel_w + 12.0
	var out := [Rect2(x0, 16.0, maxf(120.0, _radar.get_global_rect().position.x - 12.0 - x0), maxf(one, panels_bottom() - 16.0))]
	for row in _band_rows(sz):
		if row[0] + one <= sz.y * 0.25:
			out.append(Rect2(16.0, row[0], row[1] - 16.0, sz.y * 0.25 - row[0]))
	return out

## The touch menu's drawer: the first spot that fits on the screen, clear of the middle of the view, the
## touch buttons and the menu button — a grid at the top right (5, 3, 2 to a row), then at the top left,
## then a column under the menu button; first clear of the status panel, then over it.
## v4.5.2 (D2): chosen when the drawer opens (and on a new layout), clear of the band's places too.
func _place_menu(sz: Vector2) -> void:
	var item: Vector2 = (_menu_items["map"] as Button).custom_minimum_size
	var sb: StyleBox = menu_drawer.get_theme_stylebox("panel")
	var pad := sb.get_minimum_size()
	var screen := Rect2(Vector2.ZERO, sz)
	var avoid := [Rect2(sz * 0.25, sz * 0.5), menu_button.get_global_rect().grow(8.0), _hot_rect]
	if touch_rects.has("bounds"):
		avoid.append((touch_rects["bounds"] as Rect2).grow(12.0))
	var status := _left.get_global_rect()
	# v4.5.1 (M4): first clear of what is read while it is open too — the status column, the radar and
	# its info line, the hazard band, the open education card, the notices, the prompt and the tool bar
	var keep := [status, _radar.get_global_rect(), _radar_info.get_global_rect(), _hot_rect]
	var slots := _band_slots(sz)
	keep.append_array(slots)
	for c in [warn_band, coach, science_card, info_card]:
		if c.is_visible_in_tree():
			keep.append(c.get_global_rect())
	var brief := []   # what comes and goes by itself at the bottom: the first to give way
	for c in [quiz_toast, capture_card, interact_label]:
		if c.is_visible_in_tree():
			brief.append(c.get_global_rect())
	for t in toast_box.get_children():
		if t.visible:
			brief.append(Rect2(t.global_position, t.size))
	var grid := func(cols: int) -> Vector2:
		var rows := ceili(5.0 / cols)
		return Vector2(cols * item.x + (cols - 1) * 8.0, rows * item.y + (rows - 1) * 8.0) + pad
	var tries := []
	for cols in [5, 3, 2]:
		var s: Vector2 = grid.call(cols)
		tries.append([cols, Rect2(Vector2(sz.x - 16.0 - s.x, 16.0), s)])
		tries.append([cols, Rect2(Vector2(16.0, 16.0), s)])
	var cs := Vector2(item.x, 5.0 * item.y + 32.0) + pad
	var mb := menu_button.get_global_rect()
	tries.append([1, Rect2(Vector2(sz.x - 16.0 - cs.x, mb.end.y + 8.0), cs)])
	var band_end := mb.end.y   # under a band that runs the width (portrait), or where one would
	for r in slots + ([warn_band.get_global_rect()] if warn_band.is_visible_in_tree() else []):
		if (r as Rect2).position.x <= 16.0:
			band_end = maxf(band_end, (r as Rect2).end.y)
	tries.append([1, Rect2(Vector2(sz.x - 16.0 - cs.x, band_end + 8.0), cs)])
	var under_left := status.end.y   # under the status column and a card at the top left (portrait)
	for c in [science_card, info_card]:
		if c.is_visible_in_tree():
			under_left = maxf(under_left, c.get_global_rect().end.y)
	for y in [under_left, maxf(under_left, band_end)]:
		for cols in [2, 1]:   # there, beside the middle (square screens, small phones): nearer the edge if need be
			var s: Vector2 = grid.call(cols)
			tries.append([cols, Rect2(Vector2(clampf(sz.x * 0.25 - s.x, 4.0, 16.0), y + 8.0), s)])
	for cols in [5, 3, 2]:   # the bottom left corner (the joystick's side: the drawer shields the world)
		var s: Vector2 = grid.call(cols)
		tries.append([cols, Rect2(Vector2(16.0, sz.y - 16.0 - s.y), s)])
	var pick: Array = tries[0]
	var found := false
	for pass_n in 4:   # clear of all that; of all but the brief notices; of the status column; of the middle and the buttons
		for t in tries:
			var r: Rect2 = t[1]
			if not screen.encloses(r) or avoid.any(func(a): return (a as Rect2).intersects(r)):
				continue
			if pass_n == 0 and brief.any(func(a): return (a as Rect2).grow(8.0).intersects(r)):
				continue
			if pass_n <= 1 and keep.any(func(a): return (a as Rect2).grow(8.0 if pass_n == 0 else 0.0).intersects(r)):
				continue
			if pass_n == 2 and r.intersects(status):
				continue
			pick = t
			found = true
			break
		if found:
			break
	_menu_grid.columns = pick[0]
	menu_drawer.position = (pick[1] as Rect2).position
	menu_drawer.size = (pick[1] as Rect2).size

## Opens (or closes) the touch menu; it closes by itself after MENU_SEC.
func open_menu(on: bool) -> void:
	menu_drawer.visible = on
	_menu_left = MENU_SEC if on else 0.0
	if on:
		_item_down = {}
		_place_menu(get_viewport().get_visible_rect().size)

func menu_open() -> bool:
	return menu_drawer.visible

## v4.5.2 (D4): in landscape the drawer may open on the joystick's side, and a thumb put down there to
## walk pressed a menu item when it lifted. A finger that slides more than TAP_SLIDE from a menu item
## meant to walk: the drawer closes (the item is not pressed); one held over TAP_SEC does not press it.
func _item_input(b: Button, e: InputEvent) -> void:
	var down: bool = (e is InputEventScreenTouch or (e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT)) and e.pressed
	if down:
		_item_down = {"at": b.get_global_transform_with_canvas() * e.position, "ms": Time.get_ticks_msec(), "moved": false}
	elif (e is InputEventScreenDrag or e is InputEventMouseMotion) and not _item_down.is_empty() and not _item_down["moved"]:
		if (b.get_global_transform_with_canvas() * e.position).distance_to(_item_down["at"]) > TAP_SLIDE:
			_item_down["moved"] = true
			open_menu(false)

## The menu item's press that just ended was a tap (see _item_input); a press with no finger or mouse
## button seen (the screen reader, a script) counts.
func _was_tap() -> bool:
	var d := _item_down
	_item_down = {}
	return d.is_empty() or (not d["moved"] and Time.get_ticks_msec() - int(d["ms"]) <= int(TAP_SEC * 1000.0))

## A touch menu item: "map", "terminal", "flashlight", "help", "settings".
func menu_item(id: String) -> Button:
	return _menu_items.get(id)

## Story dialogue (spec v4 §9): the dialogue takes the bottom of the screen while the world is
## paused, so the bottom and centre pieces (tool bar, prompt, notices, cards, target readout) and
## the lens line tuck away; the status, mission and radar panels stay.
func dialogue_mode(on: bool) -> void:
	if on:
		if not _dialogue_hidden.is_empty():
			return
		for c in [hotbar, interact_label, toast_box, quiz_toast, capture_card, info_card, science_card, coach, warn_band, lens_label, reticle, _target_box, touch, menu_button, menu_drawer]:   # (v4.4: the touch buttons too)
			if c != null:
				_dialogue_hidden.append([c, c.visible])
				c.visible = false
	else:
		for pair in _dialogue_hidden:
			if is_instance_valid(pair[0]):
				pair[0].visible = pair[1]
		_dialogue_hidden.clear()

## Bottom edge of the side columns (left column; radar, its info line and menu button): the story
## dialogue starts below it.
func panels_bottom() -> float:
	return maxf(_left.position.y + _left.get_combined_minimum_size().y, _right_end)

func bind(w: Node) -> void:
	world = w
	if w != null and w.get("first_landing") != null:   # a planet: the quiz lets the explorer look around first
		landed_sec = 0.0
	minimap.world = w
	compass.world = w

# ------------------------------------------------------------------ folds
## The details (location line, ground, telemetry, science and cargo, thrust) are open.
func details_open() -> bool:
	return _details_left > 0.0

## Unfolds the details for DETAILS_SEC (the info key, a click on the planet chip, a tap on the panel).
func unfold_details() -> void:
	_details_left = DETAILS_SEC
	details.visible = hud_mode == "full"

func fold_details() -> void:
	_details_left = 0.0
	details.visible = false

func _toggle_details() -> void:
	if details_open():
		fold_details()
	else:
		unfold_details()

## The mission shows its whole text (and the lens's last words).
func mission_open() -> bool:
	return _mission_left > 0.0

func unfold_mission() -> void:
	_mission_left = MISSION_SEC
	_show_mission(true)

func _show_mission(on: bool) -> void:
	_limit_lines(quest_label, 0 if on else 1)
	lens_label.visible = on and lens_label.text != ""

## A lens line unfolds the mission — not while the hazard band shows (the hazard director says the
## band's own words; on a phone in portrait the longer column pushed the band into the view, final review #4).
func _on_lens(t: String) -> void:
	lens_label.text = "렌즈 · " + t
	_lens_held = GameState.coach_pending or coach.active()   # one thing at a time: after the guide
	if not warn_band.visible and not _lens_held:
		unfold_mission()

## Counts the folds down (every frame; tests drive it): details, mission, the touch menu.
func tick_folds(dt: float) -> void:
	if _details_left > 0.0:
		_details_left -= dt
		if _details_left <= 0.0:
			fold_details()
	if _mission_left > 0.0:
		_mission_left -= dt
		if _mission_left <= 0.0:
			_mission_left = 0.0
			_show_mission(false)
	if _menu_left > 0.0:
		_menu_left -= dt
		if _menu_left <= 0.0:
			open_menu(false)

# ------------------------------------------------------------------ build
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
	flash.visible = false   # v4.3: shown only while it flashes (clear, it still blended every pixel)
	root.add_child(flash)
	edge_tint = EdgeTint.new()
	edge_tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(edge_tint)
	attack_edge = AttackEdge.new()
	attack_edge.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(attack_edge)

	_left = VBoxContainer.new()
	_left.name = "LeftColumn"
	_left.position = Vector2(16, 16)
	_left.custom_minimum_size = Vector2(PANEL_W, 0)
	_left.add_theme_constant_override("separation", 8)
	root.add_child(_left)
	_g_aim = _layer("AimLayer")
	_g_tools = _layer("ToolLayer")
	_g_full = _layer("FullLayer")
	_build_status()
	_build_quest()
	_build_alerts()
	_build_radar()
	_build_centre()
	_build_bottom()
	_build_warning()
	_build_cards()
	_build_menu()
	_build_death()
	let_fingers_through(root)
	chip.mouse_filter = Control.MOUSE_FILTER_STOP   # desktop: a click on the planet chip unfolds the details
	chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	chip.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_toggle_details())

func _layer(n: String) -> Control:
	var c := Control.new()
	c.name = n
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(c)
	return c

## v4.4 review (I1): the HUD's panels, cards, bars and rows are not controls. PanelContainer and
## ProgressBar stop the mouse by default, and a touch the GUI takes never reaches the touch controls'
## _unhandled_input. Only buttons and the radar map (it opens the full map) take a touch.
func let_fingers_through(n: Node) -> void:
	for c in n.find_children("*", "Control", true, false) + [n]:
		if c is Control and not c is BaseButton and c != minimap:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE

## A slim panel: the HUD's own (tighter margins than UIStyle.panel).
static func slim_panel(alpha: float, accent: Color, mv: float = 6.0) -> StyleBoxFlat:
	var sb := UIStyle.panel(alpha, accent)
	sb.content_margin_left = 12
	sb.content_margin_right = 10
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	sb.corner_radius_top_right = 12
	sb.corner_radius_bottom_left = 12
	sb.shadow_size = 6
	return sb

## A one-line label cut with "…".
static func _line(text: String, size: int, col: Color, kind: String = "body") -> Label:
	var l := UIStyle.label(text, size, col, kind)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	return l

## A wrapping label `lines` lines at most (0: no limit), the last cut with "…".
static func _wrap(text: String, size: int, col: Color, lines: int = 0) -> Label:
	var l := UIStyle.label(text, size, col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_limit_lines(l, lines)
	return l

## Shows at most `lines` lines of a wrapping label (0: all), the last cut with "…". (A wrapping label
## that may trim has no height without a line limit: trimming goes with the limit only.)
## v4.5.1: Godot 4.7 keeps a wrapping label's height until the label reshapes, and a new line limit
## alone does not reshape it; passing through "no trimming" makes it measure the new limit at once.
static func _limit_lines(l: Label, lines: int) -> void:
	l.max_lines_visible = lines if lines > 0 else -1
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	if lines > 0:
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

func _build_status() -> void:
	status_panel = PanelContainer.new()
	status_panel.name = "StatusPanel"
	status_panel.add_theme_stylebox_override("panel", slim_panel(0.82, UIStyle.PRIMARY))
	_left.add_child(status_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	status_panel.add_child(v)
	chip = HBoxContainer.new()
	chip.name = "Chip"
	chip.add_theme_constant_override("separation", 8)
	v.add_child(chip)
	planet_label = UIStyle.plate("NOVA TERRA", UIStyle.PRIMARY, 18, "display")
	var ps: StyleBoxFlat = planet_label.get_theme_stylebox("normal")
	ps.content_margin_left = 10
	ps.content_margin_right = 10
	ps.content_margin_top = 1
	ps.content_margin_bottom = 1
	planet_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.add_child(planet_label)
	region_label = _line("", 16, UIStyle.PRIMARY)
	region_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	region_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.add_child(region_label)
	var o2 := _vital("O₂", UIStyle.PRIMARY)
	o2_label = o2[0]
	o2_bar = o2[1]
	v.add_child(o2[2])
	var suit := _vital("슈트", UIStyle.VIOLET)
	suit_label = suit[0]
	suit_bar = suit[1]
	v.add_child(suit[2])
	var rk := _vital("연료", UIStyle.HIGHLIGHT)
	rocket_box = rk[2]
	rocket_bar = rk[1]
	rocket_box.set_meta("num", rk[0])
	rocket_box.visible = false
	v.add_child(rocket_box)
	details = VBoxContainer.new()
	details.name = "Details"
	details.add_theme_constant_override("separation", 2)
	details.visible = false
	v.add_child(details)
	biome_label = _wrap("", 16, UIStyle.PRIMARY)   # time + forecast can be long
	details.add_child(biome_label)
	surface_line = UIStyle.label("", 16, UIStyle.MUTED)
	surface_line.name = "SurfaceLine"
	details.add_child(surface_line)
	telemetry = _wrap("", 16, UIStyle.MUTED)
	details.add_child(telemetry)
	rocket_twr = _wrap("", 16, UIStyle.HIGHLIGHT)
	details.add_child(rocket_twr)

## One vital on one row: [tag, thin bar, number]. Returns [number label, bar, row].
func _vital(tag: String, col: Color) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var k := UIStyle.label(tag, 16, col, "heavy")
	k.custom_minimum_size.x = 40
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(k)
	var bar := UIStyle.bar(col, 8.0)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(bar)
	var num := UIStyle.label("100%", 16, UIStyle.TEXT, "display")
	num.custom_minimum_size.x = 52
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	num.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(num)
	return [num, bar, row]

func _build_quest() -> void:
	quest_panel = PanelContainer.new()
	quest_panel.name = "QuestPanel"
	quest_panel.add_theme_stylebox_override("panel", slim_panel(0.78, UIStyle.HIGHLIGHT))
	_left.add_child(quest_panel)
	var qv := VBoxContainer.new()
	qv.add_theme_constant_override("separation", 4)
	quest_panel.add_child(qv)
	quest_label = _wrap("", 16, UIStyle.HIGHLIGHT, 1)
	qv.add_child(quest_label)
	lens_label = _wrap("", 16, UIStyle.PRIMARY)
	lens_label.visible = false
	qv.add_child(lens_label)

## Alerts: the world's hazard lines and the danger values (warning chips); shown in every HUD mode.
func _build_alerts() -> void:
	alert_panel = PanelContainer.new()
	alert_panel.name = "AlertPanel"
	alert_panel.add_theme_stylebox_override("panel", slim_panel(0.86, UIStyle.ACCENT))
	alert_panel.visible = false
	alert_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # a chip: as wide as its text
	_left.add_child(alert_panel)
	hazard_icons = _wrap("", 16, UIStyle.HIGHLIGHT, 4)
	alert_panel.add_child(hazard_icons)

func _build_radar() -> void:
	_radar = PanelContainer.new()
	_radar.name = "RadarPanel"
	var sb := slim_panel(0.82, UIStyle.PRIMARY)
	sb.content_margin_left = 10
	sb.content_margin_right = 6
	_radar.add_theme_stylebox_override("panel", sb)
	_radar.anchor_left = 1.0
	_radar.anchor_right = 1.0
	_radar.offset_left = -(16.0 + MAP_PX + 16.0)
	_radar.offset_right = -16
	_radar.offset_top = 16
	_g_full.add_child(_radar)
	minimap = Minimap.new()
	minimap.custom_minimum_size = Vector2(MAP_PX, MAP_PX)
	_radar.add_child(minimap)
	_radar_info = PanelContainer.new()
	_radar_info.name = "RadarInfo"
	_radar_info.add_theme_stylebox_override("panel", slim_panel(0.78, UIStyle.PRIMARY, 4.0))
	_g_full.add_child(_radar_info)
	counters = _line("", 16, UIStyle.TEXT)
	counters.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_radar_info.add_child(counters)

## The interact prompt ("E · 탐사정 …"). v4.8 U4: with the touch controls up the 상호 button itself
## lights up and is named after the thing, so the line says only what is there.
static func prompt_text(t: String, touch_on: bool) -> String:
	return t.substr(4) if touch_on and t.begins_with("E · ") else t

## A HUD button's text: the key it stands for, except on touch screens, which have no keys.
static func button_text(label: String, key: String, touch_on: bool) -> String:
	return label if touch_on else "%s %s" % [label, key]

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
	_g_full.add_child(compass)

	threat_mark = ThreatMark.new()
	threat_mark.set_anchors_preset(Control.PRESET_CENTER)
	root.add_child(threat_mark)
	reticle = Reticle.new()
	reticle.set_anchors_preset(Control.PRESET_CENTER)
	reticle.offset_left = -18
	reticle.offset_right = 18
	reticle.offset_top = -18
	reticle.offset_bottom = 18
	_g_aim.add_child(reticle)
	_target_box = VBoxContainer.new()
	_target_box.name = "TargetReadout"
	_target_box.set_anchors_preset(Control.PRESET_CENTER)
	_target_box.offset_left = 34
	_target_box.offset_top = 14
	_target_box.custom_minimum_size = Vector2(260, 0)
	_g_aim.add_child(_target_box)
	target_title = UIStyle.label("", 20, UIStyle.HIGHLIGHT, "heavy")
	target_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	target_title.add_theme_constant_override("shadow_offset_y", 2)
	target_sub = UIStyle.label("", 16, UIStyle.TEXT)
	target_sub.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	target_sub.add_theme_constant_override("shadow_offset_y", 2)
	target_bar = UIStyle.bar(UIStyle.GREEN, 8.0)
	target_bar.custom_minimum_size = Vector2(220, 8)
	_target_box.add_child(target_title)
	_target_box.add_child(target_sub)
	_target_box.add_child(target_bar)
	_on_target("", "", 0.0)

func _build_bottom() -> void:
	_prompt_row = HBoxContainer.new()
	_prompt_row.name = "PromptRow"
	_prompt_row.anchor_left = 0.0
	_prompt_row.anchor_right = 1.0
	_prompt_row.anchor_top = 1.0
	_prompt_row.anchor_bottom = 1.0
	_prompt_row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompt_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_g_aim.add_child(_prompt_row)
	interact_label = UIStyle.plate("", UIStyle.HIGHLIGHT, 20)
	interact_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	interact_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	interact_label.visible = false
	_prompt_row.add_child(interact_label)

	hotbar = HBoxContainer.new()
	hotbar.name = "ToolBar"
	hotbar.anchor_left = 0.5
	hotbar.anchor_right = 0.5
	hotbar.anchor_top = 1.0
	hotbar.anchor_bottom = 1.0
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.add_theme_constant_override("separation", 8)
	_g_tools.add_child(hotbar)
	for spec in TOOLS:
		var b := UIStyle.style_button(Button.new())
		b.name = spec[2]
		b.custom_minimum_size = Vector2(HOT_PX, HOT_PX)
		b.focus_mode = Control.FOCUS_NONE
		var normal := UIStyle.slant(Color(UIStyle.PANEL, 0.78), Color(UIStyle.PRIMARY, 0.45), 2, 6.0, 4.0)
		var active := UIStyle.slant(Color(UIStyle.PRIMARY, 0.3), UIStyle.PRIMARY, 3, 6.0, 4.0)
		active.shadow_color = Color(UIStyle.PRIMARY, 0.45)
		active.shadow_size = 8
		_tool_box[spec[2]] = [normal, active]
		b.add_theme_stylebox_override("normal", normal)
		var inner := VBoxContainer.new()
		inner.set_anchors_preset(Control.PRESET_FULL_RECT)
		inner.alignment = BoxContainer.ALIGNMENT_CENTER
		inner.add_theme_constant_override("separation", 0)
		b.add_child(inner)
		var ic := UIStyle.icon(Items.icon_path("tool_" + spec[2]), 34.0)
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		inner.add_child(ic)
		b.set_meta("icon", ic)
		var tag := UIStyle.label(spec[1], 16, UIStyle.TEXT, "heavy")
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		inner.add_child(tag)
		_tool_tags[spec[2]] = tag
		var tool_id: String = spec[2]
		b.pressed.connect(func(): if world and world.has_method("select_tool"): world.select_tool(tool_id))
		hotbar.add_child(b)

	toast_box = Control.new()
	toast_box.name = "Toasts"
	_g_full.add_child(toast_box)

## v4.8 U4: under each tool its name, on a keyboard with its key ("1 스캐너").
func _show_tool_tags() -> void:
	for spec in TOOLS:
		(_tool_tags[spec[2]] as Label).text = spec[1] if touch != null else "%s %s" % [spec[0], spec[1]]

func _build_warning() -> void:
	warn_band = PanelContainer.new()
	warn_band.name = "WarningBand"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UIStyle.ACCENT.darkened(0.35), 0.88)
	sb.border_color = UIStyle.ACCENT
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	warn_band.add_theme_stylebox_override("panel", sb)
	warn_band.visible = false
	root.add_child(warn_band)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	warn_band.add_child(h)
	for side in 2:
		var st := UIStyle.Stripes.new(Color(UIStyle.HIGHLIGHT, 0.85))
		st.custom_minimum_size = Vector2(28, 0)
		_stripes.append(st)
		if side == 0:
			h.add_child(st)
		else:
			warn_banner = UIStyle.label("", 18, Color.WHITE, "heavy")
			warn_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			warn_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			warn_banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			h.add_child(warn_banner)
			h.add_child(st)

func _build_cards() -> void:
	_build_info_cards()
	_build_capture_card()
	# v4.5 §2: the science note is a small banner at the top: picture, title, one line, 자세히
	science_card = PanelContainer.new()
	science_card.name = "ScienceCard"
	science_card.add_theme_stylebox_override("panel", slim_panel(0.95, UIStyle.HIGHLIGHT))
	science_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_edu_card
	science_card.visible = false
	_g_full.add_child(science_card)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	science_card.add_child(row)
	note_thumb = TextureRect.new()
	note_thumb.custom_minimum_size = THUMB
	note_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	note_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	note_thumb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	note_thumb.visible = false
	row.add_child(note_thumb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(v)
	note_title = _line("", 18, UIStyle.HIGHLIGHT, "heavy")
	v.add_child(note_title)
	note_body = _wrap("", 16, UIStyle.TEXT, 1)
	v.add_child(note_body)
	note_more = UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT, 16)
	note_more.name = "More"
	note_more.text = "자세히"
	_tight(note_more, 12.0)
	note_more.focus_mode = Control.FOCUS_NONE
	note_more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	note_more.pressed.connect(_on_more)
	note_more.visible = false
	row.add_child(note_more)
	_finger_buttons.append(note_more)

## The touch menu: one button opens 지도 · 터미널 · 손전등 · 조작 and the HUD mode (desktop: their keys
## and the help panel; the items exist there too, hidden).
func _build_menu() -> void:
	var touch_screen := DisplayServer.is_touchscreen_available()
	menu_button = UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 16)
	menu_button.name = "MenuButton"
	menu_button.text = "메뉴"
	_tight(menu_button, 12.0)
	menu_button.focus_mode = Control.FOCUS_NONE
	menu_button.visible = false
	menu_button.pressed.connect(func(): open_menu(not menu_open()))
	root.add_child(menu_button)
	menu_drawer = PanelContainer.new()
	menu_drawer.name = "MenuDrawer"
	var sb := slim_panel(0.92, UIStyle.PRIMARY, 8.0)
	sb.content_margin_right = 8
	menu_drawer.add_theme_stylebox_override("panel", sb)
	menu_drawer.visible = false
	root.add_child(menu_drawer)
	_menu_grid = GridContainer.new()
	_menu_grid.columns = 5
	_menu_grid.add_theme_constant_override("h_separation", 8)
	_menu_grid.add_theme_constant_override("v_separation", 8)
	menu_drawer.add_child(_menu_grid)
	for spec in MENU_ITEMS:   # keys shown (spec v3.1 §5): _key_labels
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 16)
		b.text = button_text(spec[0], spec[1], touch_screen)
		_tight(b, 10.0)
		b.focus_mode = Control.FOCUS_NONE
		var act: String = spec[2]
		b.gui_input.connect(func(e: InputEvent): _item_input(b, e))
		b.pressed.connect(func():
			if not _was_tap():
				return
			open_menu(false)
			_press_action(act))
		_menu_grid.add_child(b)
		_menu_items[act] = b

func _build_death() -> void:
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
			if world and world.get("player") != null:
				world.player.toggle_flashlight()
		"help": Events.open_help.emit()
		"settings": Events.open_terminal.emit("settings")

# ------------------------------------------------------------------ input
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if death_panel and death_panel.visible and (event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER):
		_respawn()   # Enter starts again from the death panel (spec v3.1 §5)
		get_viewport().set_input_as_handled()
		return
	if death_panel and death_panel.visible or world != null and world.get("ui_open") == true:
		return
	if quiz_toast and quiz_toast.visible and event.physical_keycode == KEY_Y:
		_open_quiz()
		get_viewport().set_input_as_handled()
	elif _is_action(event, "hud_mode"):
		cycle_hud_mode()
		get_viewport().set_input_as_handled()
	elif _is_action(event, "settings"):
		_press_action("settings")
		get_viewport().set_input_as_handled()
	elif _is_action(event, "hud_info"):
		_toggle_details()
		get_viewport().set_input_as_handled()

static func _is_action(event: InputEvent, action: String) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action)

## With touch: a tap on the status panel unfolds the details (the finger still moves or looks: the
## panel lets it through); a tap outside the open menu closes it.
func _input(event: InputEvent) -> void:
	if touch == null or not event is InputEventScreenTouch:
		return
	if world != null and world.get("ui_open") == true:   # v4.5.1 (M2): a menu or a picture card is over the HUD
		_taps.clear()
		return
	if event.pressed:
		if menu_drawer.visible and not menu_drawer.get_global_rect().has_point(event.position) \
				and not menu_button.get_global_rect().has_point(event.position):
			open_menu(false)
		if status_panel.is_visible_in_tree() and status_panel.get_global_rect().has_point(event.position):
			_taps[event.index] = [event.position, Time.get_ticks_msec()]
	elif _taps.has(event.index):
		var t: Array = _taps[event.index]
		_taps.erase(event.index)
		if event.position.distance_to(t[0]) < 16.0 and Time.get_ticks_msec() - int(t[1]) < 350:
			_toggle_details()

# ------------------------------------------------------------------ every frame
func _process(dt: float) -> void:
	o2_bar.value = GameState.oxygen
	suit_bar.value = GameState.suit
	o2_label.text = "%d%%" % int(GameState.oxygen)
	suit_label.text = "%d%%" % int(GameState.suit)
	var low := Vector2i(int(GameState.oxygen < 25), int(GameState.suit < 25))
	if low != _low_shown:   # v4.2 §8: a theme override re-lays the label out; set it only when it changes
		_low_shown = low
		o2_label.add_theme_color_override("font_color", UIStyle.ACCENT if low.x == 1 else UIStyle.TEXT)
		suit_label.add_theme_color_override("font_color", UIStyle.ACCENT if low.y == 1 else UIStyle.TEXT)
		_show_vitals()
	_update_rocket()
	tick_folds(dt)
	_info_t -= dt
	if _info_t <= 0.0:   # 4 Hz: text that does not need every frame (spec v3.1 §6.6)
		_info_t = 0.25
		_refresh_texts()
	alert_panel.visible = hazard_icons.text != ""
	if _warn_time > 0.0:
		_warn_time -= dt
		_warn_left -= dt
		_show_warning()
		warn_band.modulate.a = 0.8 + 0.2 * sin(Time.get_ticks_msec() * 0.012)
		if _warn_time <= 0.0:
			warn_band.visible = false
	if flash.color.a > 0.0:
		flash.color.a = maxf(0.0, flash.color.a - dt * 1.6)
		flash.visible = flash.color.a > 0.0
	var cur: String = world.current_tool() if world != null and world.has_method("current_tool") else ""
	if cur != _active_tool:
		_active_tool = cur
		for b in hotbar.get_children():
			var on: bool = b.name == cur
			b.add_theme_stylebox_override("normal", _tool_box[String(b.name)][1 if on else 0])
			b.modulate = Color.WHITE if on else Color(1, 1, 1, 0.72)
		target_bar.add_theme_stylebox_override("fill", _bar_fill(UIStyle.ROSE if cur == "laser" else (UIStyle.PRIMARY if cur != "" else UIStyle.GREEN)))
	_update_reticle(cur, dt)
	update_threat(dt)
	tick_cards(dt)
	if capture_card.visible:   # v4.8.1: in the HUD's own time (it stands still under a story dialogue)
		_capture_left -= dt
		capture_card.visible = _capture_left > 0.0
	tick_coach(dt)
	tick_quiz(dt)
	_layout_dynamic(dt)

## The radar's info line. v4.5.2 (D1): in portrait three lines (도감 / 코어 / CR) inside the radar column
## (in one line it reached left past the radar, under the note banner).
func _counters_text(sec: String) -> String:
	var parts := ["도감 %d" % GameState.discovered.size(), "코어 %d/%d" % [Sectors.cores_collected(sec), Sectors.core_total(sec)], "%d CR" % GameState.credits]
	return "\n".join(parts) if _mode == "portrait" else " · ".join(parts)

## The 4 Hz readouts: planet, counters, the world's telemetry, location, hazards and mission.
func _refresh_texts() -> void:
	var p: Dictionary = Planets.get_planet(GameState.current_planet)
	planet_label.text = p["short_name"]
	var sec := Sectors.of_planet(GameState.current_planet)
	counters.text = _counters_text(sec)
	if world == null or not world.has_method("telemetry_text"):
		return
	telemetry.text = world.telemetry_text() + "\n과학 %d SP · 화물 %d" % [GameState.science, GameState.captured.size()]
	var loc: String = world.biome_label()
	biome_label.text = loc
	region_label.text = " · ".join(Array(loc.split(" · ")).slice(0, 2))
	surface_line.text = world.surface_text() if world.has_method("surface_text") else ""
	surface_line.visible = surface_line.text != ""
	var lines := []
	var hz: String = world.active_hazard_text()
	if hz != "":
		lines.append(hz)
	var dg := danger_text(_world_temperature(), _world_radiation())
	if dg != "":
		lines.append(dg)
	var alert := "\n".join(lines)
	if alert != hazard_icons.text:
		hazard_icons.text = alert
		_fit_alert()
	goal = Objective.of(world)
	minimap.goal = goal
	compass.goal = goal
	var q: String = world.quest_text() + Story.hud_line()   # story mode: the role mission line
	if q != quest_label.text:
		quest_label.text = q
	var head := q.get_slice("\n", 0)
	if _quest_head != "" and head != _quest_head:
		unfold_mission()   # a new mission line: the whole mission for MISSION_SEC
	_quest_head = head

## The alert chip is as wide as its longest line (at most the column).
func _fit_alert() -> void:
	var w := 0.0
	for l in hazard_icons.text.split("\n"):
		w = maxf(w, _text_w(hazard_icons, l))
	hazard_icons.custom_minimum_size.x = minf(_panel_w - 22.0, ceilf(w) + 2.0)

## A one-line string's width in `l`'s font and size.
static func _text_w(l: Label, t: String) -> float:
	return l.get_theme_font("font").get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x

func _world_temperature() -> float:
	var sky = world.get("sky") if world != null else null
	return float(sky.temperature()) if sky != null and sky.has_method("temperature") else NAN

func _world_radiation() -> float:
	var pl = world.get("planet") if world != null else null
	return float(pl.get("base_radiation", 0.0)) if pl is Dictionary else 0.0

## v4.5 §2: the danger values as one warning line ("" in a mild place): heat at DANGER_HOT °C and
## above, cold at DANGER_COLD and below, radiation at DANGER_RAD μSv and above.
static func danger_text(temp: float, rad: float) -> String:
	var parts := []
	if not is_nan(temp):
		if temp >= DANGER_HOT:
			parts.append("고온 %d°C" % roundi(temp))
		elif temp <= DANGER_COLD:
			parts.append("극저온 %d°C" % roundi(temp))
	if rad >= DANGER_RAD:
		parts.append("방사선 %.2fμSv" % rad)
	return "" if parts.is_empty() else "▲ " + " · ".join(parts)

## Fuel gauge + thrust-to-weight line, shown only with the rocket suit.
func _update_rocket() -> void:
	rocket_box.visible = RocketSuit.enabled()
	rocket_twr.visible = rocket_box.visible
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

## v4.2 §6.3: the most urgent hostile animal (attacking before warning, then the nearest) within
## THREAT_R is shown as an arrow round the reticle with its distance; while any attack winds up (or
## a glob flies) the screen edge glows orange-red, stronger as the windup nears its end. The scan
## runs at 10 Hz; the arrow follows the view every frame.
const THREAT_R := 60.0

func update_threat(dt: float) -> void:
	_threat_t -= dt
	var pl = world.get("player") if world != null else null
	var cam: Camera3D = pl.camera if pl != null and pl.get("camera") is Camera3D else null
	if cam == null or world.get("creatures") == null:
		threat_mark.visible = false
		attack_edge.set_level(0.0, dt)
		return
	if _threat_t <= 0.0:
		_threat_t = 0.1
		var pick := threat_scan(world.creatures, cam.global_position)
		threat_mark.target = pick["target"]
		threat_mark.level = pick["level"]
		attack_edge.goal = pick["telegraph"]
	var c = threat_mark.target
	if c == null or not is_instance_valid(c) or not c.is_alive() or not c.visible:
		threat_mark.visible = false
	else:
		var rel: Vector3 = cam.global_transform.affine_inverse() * (c as Node3D).global_position
		threat_mark.angle = atan2(rel.x, -rel.z)
		threat_mark.distance = cam.global_position.distance_to((c as Node3D).global_position)
		threat_mark.label = String(c.species["name"]) if GameState.discovered.has(c.species["id"]) else "미확인 생체 신호"
		threat_mark.visible = true
		threat_mark.queue_redraw()
	attack_edge.set_level(attack_edge.goal, dt)

## {target, level (1 warning / chasing, 2 attacking), telegraph (0..1, the strongest windup)}.
static func threat_scan(creatures: Array, from: Vector3) -> Dictionary:
	var best = null
	var best_level := 0
	var best_d := INF
	var tele := 0.0
	for c in creatures:
		if c == null or not is_instance_valid(c) or not c.visible or not c.has_method("threat_level"):
			continue
		var lv: int = c.threat_level()
		if lv <= 0:
			continue
		var d := from.distance_to((c as Node3D).global_position)
		if d > THREAT_R:
			continue
		if lv >= 2:
			tele = maxf(tele, c.telegraph())
		if lv > best_level or (lv == best_level and d < best_d):
			best = c
			best_level = lv
			best_d = d
	return {"target": best, "level": best_level, "telegraph": tele}

# ------------------------------------------------------------------ coverage
## v4.5 §2: what the HUD shows now, [name, Rect2] per visible piece: status, mission, alerts, radar,
## info, menu, menu:<item>, compass, band, banner, picture, quiz, capture, toast<i>, prompt, target,
## tools. Not pieces: the reticle, the threat mark, the screen-edge glows, the flash, the death screen
## and the touch buttons.
func pieces() -> Array:
	var out := []
	var add := func(n: String, c: Control):
		if c != null and c.is_visible_in_tree() and c.modulate.a > 0.02:
			out.append([n, c.get_global_rect()])
	add.call("status", status_panel)
	add.call("mission", quest_panel)
	add.call("alerts", alert_panel)
	add.call("radar", _radar)
	add.call("info", _radar_info)
	add.call("menu", menu_button)
	if menu_drawer.is_visible_in_tree():
		add.call("menu_drawer", menu_drawer)
	add.call("compass", compass)
	add.call("band", warn_band)
	add.call("coach", coach)
	add.call("banner", science_card)
	add.call("picture", info_card)
	add.call("quiz", quiz_toast)
	add.call("capture", capture_card)
	var i := 0
	for t in toast_box.get_children():
		add.call("toast%d" % i, t)
		i += 1
	add.call("prompt", interact_label)
	if target_title.is_visible_in_tree():
		add.call("target", _target_box)
	add.call("tools", hotbar)
	return out

## The share of the screen the HUD covers now (0..1): the union of pieces() over the viewport.
func coverage() -> float:
	var vr := get_viewport().get_visible_rect()
	var rects := []
	for p in pieces():
		var c: Rect2 = (p[1] as Rect2).intersection(vr)
		if c.has_area():
			rects.append(c)
	return union_area(rects) / maxf(vr.get_area(), 1.0)

## Area of the union of rectangles (coordinate compression).
static func union_area(rects: Array) -> float:
	if rects.is_empty():
		return 0.0
	var xs := []
	var ys := []
	for r in rects:
		xs.append_array([r.position.x, r.end.x])
		ys.append_array([r.position.y, r.end.y])
	xs.sort()
	ys.sort()
	var area := 0.0
	for i in xs.size() - 1:
		var x0: float = xs[i]
		var x1: float = xs[i + 1]
		if x1 <= x0:
			continue
		for j in ys.size() - 1:
			var y0: float = ys[j]
			var y1: float = ys[j + 1]
			if y1 <= y0:
				continue
			var mid := Vector2((x0 + x1) * 0.5, (y0 + y1) * 0.5)
			for r in rects:
				if (r as Rect2).has_point(mid):
					area += (x1 - x0) * (y1 - y0)
					break
	return area

# ------------------------------------------------------------------ cards and notices
## Picture / fact card (spec v3.1 §7), a banner like the science note: the image, the title and two
## lines of text.
func _build_info_cards() -> void:
	info_card = PanelContainer.new()
	info_card.name = "InfoCard"
	info_card.add_theme_stylebox_override("panel", slim_panel(0.95, UIStyle.VIOLET))
	info_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_edu_card
	info_card.visible = false
	_g_full.add_child(info_card)
	var irow := HBoxContainer.new()
	irow.add_theme_constant_override("separation", 10)
	info_card.add_child(irow)
	info_image = TextureRect.new()
	info_image.custom_minimum_size = THUMB
	info_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	info_image.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	irow.add_child(info_image)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	irow.add_child(v)
	info_title = _line("", 18, UIStyle.VIOLET, "heavy")
	v.add_child(info_title)
	info_body = _wrap("", 16, UIStyle.TEXT, 2)
	v.add_child(info_body)
	quiz_toast = PanelContainer.new()
	quiz_toast.name = "QuizToast"
	quiz_toast.add_theme_stylebox_override("panel", slim_panel(0.92, UIStyle.HIGHLIGHT, 4.0))
	quiz_toast.visible = false
	quiz_toast.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_notices
	_g_full.add_child(quiz_toast)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	quiz_toast.add_child(row)
	var ql := _line("렌즈 퀴즈 도착 (선택)", 16, UIStyle.TEXT, "heavy")
	ql.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ql.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ql)
	var qb := UIStyle.style_button(Button.new(), UIStyle.HIGHLIGHT, 16)
	qb.text = button_text("지금 풀기", "Y", DisplayServer.is_touchscreen_available())
	_quiz_button = qb
	_tight(qb, 12.0)
	qb.focus_mode = Control.FOCUS_NONE
	qb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	qb.pressed.connect(_open_quiz)
	row.add_child(qb)
	_finger_buttons.append(qb)
	coach = Coach.new()
	coach.add_theme_stylebox_override("panel", slim_panel(0.95, UIStyle.HIGHLIGHT))
	coach.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_edu_card
	root.add_child(coach)
	_tight(coach.skip_button, 12.0)
	_finger_buttons.append(coach.skip_button)
	coach.finished.connect(_after_coach)
	Events.info_card.connect(_on_info_card)
	Events.quiz_ready.connect(_on_quiz_ready)

## Picture / fact card; waits while a science note is open, hides itself after NOTE_SEC.
func _on_info_card(title: String, body: String, image_path: String) -> void:
	if science_card.visible or not cards_on():
		_info_pending.append([title, body, image_path])
		return
	info_title.text = title
	info_body.text = body
	info_image.texture = load(image_path) if image_path != "" and ResourceLoader.exists(image_path) else null
	info_image.visible = info_image.texture != null
	_size_info_body()
	_info_current = [title, body, image_path]
	info_card.visible = true
	UIStyle.slide_in(info_card, 0.0, Vector2.ZERO)
	_info_token += 1
	_info_left = NOTE_SEC

## Closes the picture card (the interact key, its time); a waiting one follows.
func _close_info() -> void:
	info_card.visible = false
	_info_token += 1
	if not science_card.visible and not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

## v4.8 U3: the notice of a waiting quiz comes up QUIZ_AFTER seconds after the landing at the earliest,
## and never while an animal is after the explorer or the guide is up; one that came too soon waits.
func _on_quiz_ready() -> void:
	if quiz_time():
		_show_quiz()
	else:
		_quiz_waiting = true

func quiz_time() -> bool:
	return landed_sec >= QUIZ_AFTER and not threat_mark.visible and not coach_on()

func _show_quiz() -> void:
	_quiz_waiting = false
	_quiz_left = NOTE_SEC
	quiz_toast.visible = true

func tick_quiz(dt: float) -> void:
	landed_sec += dt
	if quiz_toast.visible:
		_quiz_left -= dt
		if threat_mark.visible:   # fighting now: later
			quiz_toast.visible = false
			_quiz_waiting = true
		elif _quiz_left <= 0.0:
			quiz_toast.visible = false
	elif _quiz_waiting and quiz_time():
		_quiz_waiting = false
		if not GameState.pending_quiz.is_empty():   # (answered in the academy meanwhile: nothing to tell)
			_show_quiz()

# ------------------------------------------------------------------ the first landing's guide
func coach_on() -> bool:
	return coach.active() or _coach_due

## Starts the guide once the landing is over and nothing covers the game (a menu, a story scene), and
## tells it what the player did. Hidden behind a hazard band's warning, a menu or the death screen it waits.
func tick_coach(dt: float) -> void:
	if not coach_on():
		return
	var busy: bool = GameState.dead or not _dialogue_hidden.is_empty() or (world != null and world.get("ui_open") == true)
	if _coach_due:
		if busy:
			return
		_coach_due = false
		GameState.coach_pending = false
		_shelve_cards()
		coach.start(touch != null or InputMode.by_touch())
		return
	coach.visible = not busy and not warn_band.visible
	if coach.visible:
		coach.watch(world, dt)
	elif quest_panel.visible != (hud_mode == "full"):   # (what gave way to it is back meanwhile)
		_apply_mode()

func _after_coach() -> void:
	_apply_mode()   # the panels that gave way, the waiting cards
	if _lens_held:
		_lens_held = false
		unfold_mission()

## The guide's words take what the icon and the button leave of a place `w` wide.
func _fit_coach(w: float) -> void:
	var sb: StyleBox = coach.get_theme_stylebox("panel")
	var skip := coach.skip_button.get_combined_minimum_size().x + 12.0 if coach.skip_button.visible else 0.0
	coach.text_label.custom_minimum_size.x = maxf(80.0, w - sb.get_minimum_size().x - 34.0 - 12.0 - skip - 1.0)

func _open_quiz() -> void:
	quiz_toast.visible = false
	_quiz_waiting = false
	Events.open_terminal.emit("academy:quiz")

## A toast: one small line (two when long) in the notices; it slides in and fades after 3.4 s.
func _on_toast(text: String, icon_path: String = "") -> void:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", slim_panel(0.9, UIStyle.PRIMARY, 4.0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	pc.add_child(row)
	var iw := 0.0
	if icon_path != "":
		var ic := UIStyle.icon(icon_path, 28.0)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(ic)
		iw = 36.0
	var l := _wrap(text, 16, UIStyle.TEXT, 2)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	pc.set_meta("text", l)
	pc.set_meta("icon_w", iw)
	toast_box.add_child(pc)
	_notice_width(pc, toast_box.size.x if toast_box.size.x > 0.0 else NOTICE_W)
	_fit_text(pc)
	let_fingers_through(pc)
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
	_warn_text = text
	_warn_left = seconds
	_warn_time = maxf(4.0, seconds)
	_show_warning()
	warn_band.visible = true
	_mission_left = 0.0   # the band says it: the mission and the lens line fold
	_show_mission(false)

func _show_warning() -> void:
	var n := int(ceil(_warn_left))
	var t := "경보 · %s  (%d초)" % [_warn_text, n] if n > 0 else "경보 · " + _warn_text
	if warn_banner.text != t:
		warn_banner.text = t

## Reticle mode = the world's tool; heat, hits and resistance come from its ExplorerTools.
func _update_reticle(cur: String, dt: float) -> void:
	var tl = world.get("tools") if world != null else null
	var fire := false
	var heat := 0.0
	var resist := false
	if tl is ExplorerTools:
		fire = tl.firing()
		heat = tl.heat
		resist = tl.resisting
		reticle.note_hits(tl.hits)
	reticle.set_state(cur, _target_on, _target_prog, resist, fire, heat)
	edge_tint.set_active(fire, dt)

## Same fill as UIStyle.bar, in another colour (the target bar is rose in laser mode).
func _bar_fill(col: Color) -> StyleBoxFlat:
	if not _bar_fills.has(col):
		var fg := UIStyle.slant(col, col.lightened(0.35), 0, 0.0, 0.0)
		fg.shadow_color = Color(col, 0.4)
		fg.shadow_size = 6
		_bar_fills[col] = fg
	return _bar_fills[col]

## "포획 완료" as a notice: the species' colour, its name, and where to analyse it.
func _build_capture_card() -> void:
	capture_card = PanelContainer.new()
	capture_card.name = "CaptureCard"
	capture_card.add_theme_stylebox_override("panel", slim_panel(0.92, UIStyle.PRIMARY, 4.0))
	capture_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_notices
	capture_card.visible = false
	_g_full.add_child(capture_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	capture_card.add_child(v)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	capture_swatch = Swatch.new()
	capture_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(capture_swatch)
	var head := UIStyle.label("포획 완료", 16, UIStyle.PRIMARY, "heavy")
	head.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(head)
	capture_name = _line("", 16, UIStyle.TEXT, "heavy")
	capture_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	capture_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(capture_name)
	v.add_child(row)
	capture_hint = _wrap("", 16, UIStyle.MUTED, 1)
	v.add_child(capture_hint)
	Events.captured.connect(_on_captured)

func _on_captured(species_id: String) -> void:
	var sp: Dictionary = Species.by_id(species_id)
	if sp.is_empty():
		return
	capture_name.text = sp["name"]
	capture_swatch.color = Color(sp["color"])
	capture_hint.text = "노바 테라 분석소에서 분석하세요 · 화물 %d" % GameState.captured.size()
	capture_card.visible = true
	_layout_dynamic(1.0)
	UIStyle.slide_in(capture_card, 0.0, Vector2.ZERO)   # fade: the layout places it every frame
	_capture_left = CAPTURE_SEC

func _on_target(title: String, sub: String, progress: float) -> void:
	_target_on = title != ""
	_target_prog = progress
	target_title.text = title
	target_sub.text = sub
	target_bar.value = progress * 100.0
	target_title.visible = title != ""
	target_sub.visible = title != ""
	target_bar.visible = title != "" and progress > 0.0

func _on_note(note_id: String) -> void:
	var n: Dictionary = ScienceNotes.get_note(note_id)
	show_banner(n["title"], ScienceNotes.text(note_id, GameState.edu_level), Illustrations.concept_for_note(note_id), note_id)

## v4.5 §2: the note banner at the top — the picture of `concept_id` (Illustrations), `title`, the
## first line of `body` and "자세히". 자세히 opens the picture card of `concept_id` through the world
## (world.open_picture_card) when there is one, else shows the whole text in the banner. `note_id`:
## the science note shown ("" for other text). A banner already up: this one waits its turn.
func show_banner(title: String, body: String, concept_id: String = "", note_id: String = "") -> void:
	if science_card.visible or not cards_on():   # one at a time; none in the minimal HUD or on the death screen
		_note_queue.append([title, body, concept_id, note_id])
		return
	if info_card.visible:   # a note matters more than a picture card: it waits
		info_card.visible = false
		_info_token += 1
		_info_pending.push_front(_info_current)
	_note_current = [title, body, concept_id, note_id]
	note_title.text = title
	note_body.text = body
	_banner_lines = 1
	_limit_lines(note_body, 1)
	_note_id = note_id
	_note_concept = concept_id
	_note_pic = Illustrations.for_concept(concept_id) if concept_id != "" else ""
	note_thumb.texture = null
	note_thumb.visible = false
	_show_thumb()
	note_more.visible = _picture_card_ready()
	_size_banner()
	if not note_more.visible and _body_cut():
		note_more.visible = true
		_size_banner()
	science_card.visible = true
	UIStyle.slide_in(science_card, 0.0, Vector2.ZERO)
	note_token += 1
	_note_left = NOTE_SEC   # each note gets its own NOTE_SEC (v4.2 §3)

## Puts the banner's picture up once its small copy is there (never waits: the picture loads on a
## thread, so a note never stalls the frame it opens in). True when it went up.
func _show_thumb() -> bool:
	if _note_pic == "":
		return false
	var t := Illustrations.thumb(_note_pic)
	if t == null:
		return false
	_note_pic = ""
	note_thumb.texture = t
	note_thumb.visible = true
	return true

## Education cards (the note banner, the picture card) can show now: the full HUD, not the death screen.
## Otherwise they wait in their queues — never used up unseen (final review #3).
func cards_on() -> bool:
	return hud_mode == "full" and not GameState.dead and not (coach != null and coach_on())

## Puts the cards on screen back at the head of their queues (the HUD went minimal, the explorer died).
func _shelve_cards() -> void:
	if science_card.visible:
		science_card.visible = false
		note_token += 1
		_note_queue.push_front(_note_current)
		_note_id = ""
		_note_concept = ""
		_note_pic = ""
	if info_card.visible:
		info_card.visible = false
		_info_token += 1
		_info_pending.push_front(_info_current)

## Shows the next waiting card when cards can show again (full HUD, respawned).
func _resume_cards() -> void:
	if not cards_on() or science_card.visible or info_card.visible:
		return
	if not _note_queue.is_empty():
		var n: Array = _note_queue.pop_front()
		show_banner(n[0], n[1], n[2], n[3])
	elif not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

## The banner's 자세히 can open a picture card (the world has them, and this note has one).
func _picture_card_ready() -> bool:
	return _note_concept != "" and world != null and world.has_method("open_picture_card")

## The banner's text runs past its one line.
func _body_cut() -> bool:
	var f: Font = note_body.get_theme_font("font")
	var w := f.get_string_size(note_body.text, HORIZONTAL_ALIGNMENT_LEFT, -1, note_body.get_theme_font_size("font_size")).x
	return note_body.text.contains("\n") or w > note_body.custom_minimum_size.x

func _on_more() -> void:
	if _picture_card_ready():
		var c := _note_concept
		_close_note()   # the banner gives way to the picture card
		world.open_picture_card(c)
		return
	_banner_lines = BANNER_LINES
	_limit_lines(note_body, BANNER_LINES)   # no picture: the whole note in the banner
	note_more.visible = false
	_size_banner()
	_note_left = maxf(_note_left, NOTE_SEC)

## Counts the open education card's time down (called every frame; tests drive it): a note closes
## after NOTE_SEC — the next waiting note or picture card follows — and so does a picture card.
## v4.3: the time stands still while a terminal or map menu covers the screen (world.ui_open).
func tick_cards(dt: float) -> void:
	if world != null and world.get("ui_open") == true:
		return
	if science_card.visible:
		if _note_pic != "" and _show_thumb():
			_size_banner()
		_note_left -= dt
		if _note_left <= 0.0:
			_auto_close(note_token)
	elif info_card.visible:
		_info_left -= dt
		if _info_left <= 0.0:
			_close_info()

## Closes the note only if it is still the one this timer was started for.
func _auto_close(token: int) -> void:
	if token == note_token and science_card.visible:
		_close_note()

func _close_note() -> void:
	science_card.visible = false
	_note_id = ""
	_note_concept = ""
	_note_pic = ""
	if not _note_queue.is_empty():   # waiting notes first, then the waiting picture cards
		var n: Array = _note_queue.pop_front()
		show_banner(n[0], n[1], n[2], n[3])
	elif not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

## The interact key (E, the touch '상호' button) closes an open education card first (v4.2 §3):
## true when it did — the world then uses the press for nothing else.
func close_note_by_interact() -> bool:
	if science_card.is_visible_in_tree():
		_close_note()
		return true
	if info_card.is_visible_in_tree():
		_close_info()
		return true
	return false

func _on_flash(col: Color, strength: float) -> void:
	flash.color = Color(col.r, col.g, col.b, clampf(strength, 0.0, 0.8))
	flash.visible = flash.color.a > 0.0

func _on_died(cause: String) -> void:
	death_cause.text = "원인: %s\n산소 또는 슈트가 바닥났습니다. 재해 경보가 울리면 대피하고, 탐사정에서 보급하세요." % (cause if cause != "" else "알 수 없음")
	var in_cave: bool = world != null and world.has_method("in_cave") and world.in_cave()
	respawn_button.text = ("동굴 입구에서 다시 시작" if in_cave else "탐사정에서 다시 시작") + " (포획 화물 절반 손실)"
	_shelve_cards()   # their 자세히 must not open a card over the death screen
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
	_resume_cards()

## Tool reticle (spec v3.2 §4): corner brackets and a centre dot, plus a mode per tool —
## scanner: thin cyan segmented ring that fills with scan progress;
## capture: thick cyan segmented ring (capture progress), red warning glyph while the target resists;
## laser: rose ring of three rotating arcs, a heat arc on the left while firing, hit-marker ticks.
## Draws outside its 36 px box; redraws only when its state changes or while something moves.
class Reticle extends Control:
	const R_RING := 24.0
	const R_HEAT := 31.0
	const HIT_TIME := 0.18
	const SHADOW := Color(0.0, 0.02, 0.06, 0.45)
	var mode := ""
	var has_target := false
	var progress := 0.0
	var resist := false
	var firing := false
	var heat := 0.0
	var hit_flash := 0.0
	var redraws := 0
	var _spin := 0.0
	var _blink := 0.0
	var _hits_seen := 0
	var _was_animating := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_state(m: String, target: bool, p: float, res: bool, fire: bool, h: float) -> void:
		if m == mode and target == has_target and absf(p - progress) < 0.004 and res == resist and fire == firing and absf(h - heat) < 0.01:
			return
		mode = m
		has_target = target
		progress = p
		resist = res
		firing = fire
		heat = h
		_redraw()

	## A new damage tick since the last call flashes the hit marker.
	func note_hits(n: int) -> void:
		if n > _hits_seen:
			hit_flash = HIT_TIME
			_redraw()
		_hits_seen = n

	func animating() -> bool:
		return hit_flash > 0.0 or (resist and has_target) or (mode == "laser" and (firing or has_target))

	func _process(dt: float) -> void:
		hit_flash = maxf(0.0, hit_flash - dt)
		if mode == "laser":
			_spin += dt * (6.0 if firing else 1.4)
		_blink += dt
		var anim := animating()
		if anim or _was_animating:
			_redraw()
		_was_animating = anim

	func _redraw() -> void:
		redraws += 1
		queue_redraw()

	func _draw() -> void:
		var s := size
		var c := s * 0.5
		var col := Color(UIStyle.ROSE if mode == "laser" else UIStyle.PRIMARY, 0.9)
		var k := 8.0
		for corner in [Vector2(0, 0), Vector2(s.x, 0), Vector2(0, s.y), s]:
			var dx := k if corner.x == 0.0 else -k
			var dy := k if corner.y == 0.0 else -k
			draw_line(corner, corner + Vector2(dx, 0), col, 2.0)
			draw_line(corner, corner + Vector2(0, dy), col, 2.0)
		draw_circle(c, 2.5, Color(UIStyle.TEXT, 0.95))
		match mode:
			"scanner":
				_segments(c, 16, progress if has_target else 0.0, UIStyle.PRIMARY, 2.0, 0.6 if has_target else 0.25)
			"capture":
				_segments(c, 10, progress if has_target else 0.0, UIStyle.ROSE if resist else UIStyle.PRIMARY, 3.5, 0.6 if has_target else 0.25)
				if resist and has_target:
					_resist_glyph(c)
			"laser":
				_laser(c)
		if hit_flash > 0.0:
			var a := hit_flash / HIT_TIME
			for i in 4:
				var d := Vector2.from_angle(PI / 4.0 + i * PI / 2.0)
				draw_line(c + d * 7.0, c + d * 15.0, Color(1, 1, 1, a), 2.5, true)

	## n arcs around the ring from 12 o'clock; filled ones bright, the rest faint.
	func _segments(c: Vector2, n: int, p: float, col: Color, w: float, base_a: float) -> void:
		var step := TAU / n
		var gap := 0.12
		var fill := p * n
		for i in n:
			var a0 := -PI / 2.0 + i * step + gap * 0.5
			var a1 := a0 + step - gap
			draw_arc(c, R_RING, a0, a1, 6, SHADOW, w + 3.0, true)   # readable over bright fields
			draw_arc(c, R_RING, a0, a1, 6, Color(col, base_a * 0.5), w, true)
			var f := clampf(fill - i, 0.0, 1.0)
			if f > 0.0:
				draw_arc(c, R_RING, a0, lerpf(a0, a1, f), 6, Color(col, 0.95), w + 0.5, true)

	func _laser(c: Vector2) -> void:
		var a := 0.95 if (firing or has_target) else 0.5
		for i in 3:
			var a0 := _spin + i * TAU / 3.0
			draw_arc(c, R_RING, a0, a0 + TAU / 3.0 - 0.75, 10, SHADOW, 5.5, true)
			draw_arc(c, R_RING, a0, a0 + TAU / 3.0 - 0.75, 10, Color(UIStyle.ROSE, a), 2.5, true)
		for i in 4:
			var d := Vector2.from_angle(i * PI / 2.0)
			draw_line(c + d * 17.0, c + d * 20.0, Color(UIStyle.ROSE, a * 0.8), 2.0)
		if heat > 0.01:   # heat arc on the left, filling from the bottom (visual only)
			var start := deg_to_rad(130.0)
			var span := deg_to_rad(100.0)
			draw_arc(c, R_HEAT, start, start + span, 16, SHADOW, 6.0, true)
			draw_arc(c, R_HEAT, start, start + span, 16, Color(1, 1, 1, 0.14), 3.0, true)
			draw_arc(c, R_HEAT, start, start + span * heat, 16, Color(UIStyle.HIGHLIGHT.lerp(UIStyle.ROSE, heat), 0.95), 3.5, true)

	## Red warning triangle above the reticle: the target must be weakened first.
	func _resist_glyph(c: Vector2) -> void:
		var g := c + Vector2(0, -48)
		var a := 0.8 + 0.2 * sin(_blink * 12.0)
		var tri := PackedVector2Array([g + Vector2(0, -13), g + Vector2(14, 10), g + Vector2(-14, 10)])
		draw_polyline(tri + PackedVector2Array([tri[0]]), SHADOW, 5.0, true)
		draw_colored_polygon(tri, Color(UIStyle.ROSE, a))
		draw_line(g + Vector2(0, -6), g + Vector2(0, 2), UIStyle.BG, 2.5)
		draw_circle(g + Vector2(0, 6), 1.6, UIStyle.BG)

## Faint rose glow on the screen edges while the laser fires (4 gradient quads, no shader pass).
class EdgeTint extends Control:
	var _t := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func set_active(on: bool, dt: float) -> void:
		visible = on
		if on:
			_t += dt
			modulate.a = 0.8 + 0.2 * sin(_t * 13.0)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			queue_redraw()

	func _draw() -> void:
		var s := size
		var e := minf(s.x, s.y) * 0.17
		var o := Color(UIStyle.ROSE, 0.24)
		var i := Color(UIStyle.ROSE, 0.0)
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(s.x, 0), Vector2(s.x - e, e), Vector2(e, e)]), PackedColorArray([o, o, i, i]))
		draw_polygon(PackedVector2Array([Vector2(0, s.y), Vector2(e, s.y - e), Vector2(s.x - e, s.y - e), s]), PackedColorArray([o, i, i, o]))
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(e, e), Vector2(e, s.y - e), Vector2(0, s.y)]), PackedColorArray([o, i, i, o]))
		draw_polygon(PackedVector2Array([Vector2(s.x, 0), s, Vector2(s.x - e, s.y - e), Vector2(s.x - e, e)]), PackedColorArray([o, o, i, i]))

## v4.2 §6.3: an arrow on a ring round the reticle pointing at the threatening animal (amber while it
## warns or chases, rose and pulsing while it attacks), with its distance and name.
class ThreatMark extends Control:
	const R := 96.0
	const SHADOW := Color(0.0, 0.02, 0.06, 0.5)
	var target = null
	var level := 0
	var angle := 0.0          # 0 = straight ahead, + to the right (radians)
	var distance := 0.0
	var label := ""
	var font_px := 15         # v4.5: at least UIStyle.TEXT_CSS CSS px (the HUD sets it)
	var _t := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func _process(dt: float) -> void:
		if visible:
			_t += dt
			queue_redraw()

	func text() -> String:
		return "%s · %s %dm" % [label, "공격" if level >= 2 else "경고", int(round(distance))]

	func _draw() -> void:
		var col := UIStyle.ROSE if level >= 2 else UIStyle.AMBER
		var a := 0.95 if level >= 2 else 0.85
		if level >= 2:
			a = 0.7 + 0.3 * absf(sin(_t * 12.0))
		var d := Vector2(sin(angle), -cos(angle))
		var tip := d * (R + 18.0)
		var base := d * R
		var side := Vector2(-d.y, d.x) * 11.0
		var tri := PackedVector2Array([tip, base + side, base - side])
		draw_polyline(tri + PackedVector2Array([tri[0]]), SHADOW, 5.0, true)
		draw_colored_polygon(tri, Color(col, a))
		draw_arc(Vector2.ZERO, R - 6.0, angle - PI / 2.0 - 0.35, angle - PI / 2.0 + 0.35, 12, SHADOW, 6.0, true)
		draw_arc(Vector2.ZERO, R - 6.0, angle - PI / 2.0 - 0.35, angle - PI / 2.0 + 0.35, 12, Color(col, a * 0.8), 3.0, true)
		var f := UIStyle.font("heavy")
		var txt := text()
		var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x
		var at := d * (R + 36.0) + Vector2(-w * 0.5 * (1.0 - d.x), 5.0)
		draw_string_outline(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, 5, SHADOW)
		draw_string(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px, Color(col, 1.0))

## v4.2 §6.3: the attack telegraph — an orange-red glow on the screen edges while an attack winds up,
## brighter and faster as it nears the strike (4 gradient quads, no shader pass).
class AttackEdge extends Control:
	const COLOR := Color(1.0, 0.36, 0.16)
	var level := 0.0
	var goal := 0.0
	var _t := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false

	func set_level(v: float, dt: float) -> void:
		level = move_toward(level, v, dt * 5.0)
		visible = level > 0.01
		if visible:
			_t += dt
			modulate.a = clampf(0.35 + 0.65 * level, 0.0, 1.0) * (0.75 + 0.25 * sin(_t * (8.0 + 10.0 * level)))
			queue_redraw()

	func _draw() -> void:
		var s := size
		var e := minf(s.x, s.y) * (0.14 + 0.12 * level)
		var o := Color(COLOR, 0.8)
		var i := Color(COLOR, 0.0)
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(s.x, 0), Vector2(s.x - e, e), Vector2(e, e)]), PackedColorArray([o, o, i, i]))
		draw_polygon(PackedVector2Array([Vector2(0, s.y), Vector2(e, s.y - e), Vector2(s.x - e, s.y - e), s]), PackedColorArray([o, i, i, o]))
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(e, e), Vector2(e, s.y - e), Vector2(0, s.y)]), PackedColorArray([o, i, i, o]))
		draw_polygon(PackedVector2Array([Vector2(s.x, 0), s, Vector2(s.x - e, s.y - e), Vector2(s.x - e, e)]), PackedColorArray([o, o, i, i]))

## Slanted colour chip (species colour on the capture card).
class Swatch extends Control:
	var color := Color.WHITE:
		set(v):
			color = v
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(26, 18)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var s := size
		var k := 6.0
		var poly := PackedVector2Array([Vector2(k, 0), Vector2(s.x, 0), Vector2(s.x - k, s.y), Vector2(0, s.y)])
		draw_colored_polygon(poly, color)
		draw_polyline(poly + PackedVector2Array([poly[0]]), Color(UIStyle.TEXT, 0.85), 1.5, true)
