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
const TouchControls = preload("res://scripts/player/touch_controls.gd")

const TOOLS := [["1", "스캐너", "scanner"], ["2", "포획기", "capture"], ["3", "레이저", "laser"]]
const TOAST_W := 380.0
const LEFT_W := 372.0          # left column (16 + 340 + 16)
const RIGHT_W := 282.0         # radar column (16 + 250 + 16)
const BOTTOM_CLEAR := 190.0    # interact prompt + hotbar live below this line
## v4.2 §3: the education popups (science note, picture card) are a compact card at the top of
## the screen; each stays NOTE_SEC (a new one gets its own), and the interact key closes it.
const NOTE_SEC := 10.0
const CARD_TOP := 70.0         # wide layout: under the compass (16..58)
const CARD_GAP := 12.0
const CARD_LINES := 4          # body lines shown; a longer note ends in "…" (the terminal keeps it whole)
const CARD_LINES_NARROW := 6   # in the narrow gap between the panels of a 4:3 screen
const INFO_IMG := Vector2(148, 96)   # the picture card's image, beside its text
const MENU_W := 104.0          # v4.4: a radar menu button with touch (two to a row in the radar panel)
const MAP_MIN := 120.0         # v4.4: the radar map never shrinks below this

var world: Node = null
var root: Control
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
var note_tag: Label             # "SCIENCE NOTE" (left out in a narrow card: the title needs the room)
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
var _low_shown := Vector2i(-1, -1)   # oxygen / suit below 25 % as last coloured (v4.2 §8)
var _tool_box := {}
var _active_tool := ""
var reticle: Reticle              # tool modes (spec v3.2 §4)
var edge_tint: EdgeTint           # faint red screen edge while the laser fires
var threat_mark: ThreatMark       # v4.2 §6.3: direction and distance of a warning / attacking animal
var attack_edge: AttackEdge       # v4.2 §6.3: orange-red screen edge while an attack winds up
var _threat_t := 0.0
var capture_card: PanelContainer  # "포획 완료" (spec v3.2 §4.3), head of the toast column
var capture_swatch: Swatch
var capture_name: Label
var capture_hint: Label
var _capture_token := 0
var _target_on := false
var _target_prog := 0.0
var _bar_fills := {}
var _dialogue_hidden: Array = []   # [control, was visible] tucked away under a story dialogue
## v4.4: the touch controls once they are on screen (attach_touch): the HUD places their buttons clear
## of its panels and makes its own buttons finger-sized (UIStyle.TOUCH_CSS CSS px on the screen).
var touch: CanvasLayer = null
var touch_rects := {}              # where the touch buttons are (TouchControls.layout)
var _menu_buttons: Array = []      # 지도 · 터미널 · 손전등 · 조작 (radar panel)
var _card_buttons: Array = []      # close keys of the education cards, the quiz notice's button
var _css := 1.0                    # CSS px per logical px (UIStyle.css_per_px), at the last layout
var _map_px := 200.0               # radar map side (smaller on a phone in landscape with touch)

func _ready() -> void:
	layer = 10
	_build()
	Events.toast.connect(_on_toast)
	Events.toast_icon.connect(_on_toast)
	Events.quest_changed.connect(func(): _info_t = 0.0)
	Events.lens_say.connect(func(t): lens_label.text = "렌즈 · " + t)
	Events.hazard_warning.connect(_on_warning)
	Events.hazard_started.connect(func(_id): pass)
	Events.interact_prompt.connect(func(t): interact_label.text = prompt_text(t, touch != null); interact_label.visible = t != "")
	Events.target_info.connect(_on_target)
	Events.science_note.connect(_on_note)
	Events.screen_flash.connect(_on_flash)
	Events.sky_flash.connect(_on_flash)   # same soft full-screen flicker, without the post-FX hit glow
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
	if sz.y > sz.x or sz.x - LEFT_W - RIGHT_W < 160.0:   # (v4.4: a square screen has no centre column either)
		return "portrait"
	return "cramped" if sz.x - LEFT_W - RIGHT_W < 480.0 else "wide"

func apply_layout(sz: Vector2) -> void:
	_mode = mode_for(sz)
	compass.visible = _mode == "wide"
	_css = UIStyle.css_per_px(get_viewport())
	_size_for_touch(sz)
	var centre_w := sz.x - LEFT_W - RIGHT_W
	# hazard band
	warn_band.anchor_left = 0.0
	warn_band.anchor_right = 1.0
	warn_band.offset_left = 0.0 if _mode == "portrait" else LEFT_W
	warn_band.offset_right = 0.0 if _mode == "portrait" else -RIGHT_W
	for st in _stripes:
		st.custom_minimum_size.x = 24.0 if _mode == "cramped" else 64.0
	warn_banner.add_theme_font_size_override("font_size", 20 if _mode == "cramped" else 24)
	# education cards (science note, picture card): one compact card at the top (v4.2 §3); its
	# height follows its text, so _layout_dynamic places it every frame
	var span := card_span(sz, _mode)
	_card_x = span.x
	_card_w = span.y
	var lines := CARD_LINES if _card_w >= 420.0 else CARD_LINES_NARROW
	note_tag.visible = _card_w >= 420.0
	note_body.max_lines_visible = lines
	info_body.max_lines_visible = lines - 1
	note_body.custom_minimum_size.x = _card_w - 34.0
	_size_info_body()
	# toast column
	toast_box.anchor_top = 0.0
	toast_box.anchor_bottom = 1.0
	match _mode:
		"wide" when touch != null:   # v4.4: the touch buttons take the radar column's foot: centre column
			_toast_w = minf(TOAST_W, centre_w - 24.0)
			toast_box.anchor_left = 0.0
			toast_box.anchor_right = 0.0
			toast_box.offset_left = LEFT_W + (centre_w - _toast_w) * 0.5
			toast_box.offset_right = toast_box.offset_left + _toast_w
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
		"wide" when touch != null:   # v4.4: toasts in the centre column, under the band, above the reticle
			warn_band.offset_top = CARD_TOP
			toast_box.offset_top = (warn_band.position.y + warn_band.size.y + 12.0) if warn_band.visible else CARD_TOP
			toast_box.offset_bottom = -(h * 0.5 + 40.0)
		"wide":
			warn_band.offset_top = CARD_TOP
			toast_box.offset_top = radar_end + 12.0
			toast_box.offset_bottom = -BOTTOM_CLEAR
		"cramped":
			warn_band.offset_top = 16.0
			toast_box.offset_top = (warn_band.position.y + warn_band.size.y + 12.0) if warn_band.visible else 16.0
			toast_box.offset_bottom = -(h * 0.5 + 40.0)   # keep the reticle and target readout clear
		_:
			var below := maxf(left_end, radar_end) + 16.0
			warn_band.offset_top = below
			var top := (below + warn_band.size.y + 12.0) if warn_band.visible else below
			var need := _notices_height()
			if h - BOTTOM_CLEAR - top < need:
				# v4.4 review: a near-square screen (a foldable, a split view) has no room for the notices
				# under the panels: they cover the left column for their few seconds (as the science card
				# does in portrait), never the alert strip, the prompt or the hotbar
				toast_box.offset_top = maxf(16.0, below - 12.0 - need)
				toast_box.offset_bottom = (below - 12.0) - h
			else:
				toast_box.offset_top = top
				toast_box.offset_bottom = -BOTTOM_CLEAR
	var card_end := _place_edu_card()
	if card_end > 0.0 and _centre_toasts():   # the card heads the centre column; the rest stacks under it
		toast_box.offset_top = maxf(toast_box.offset_top, card_end)
	var sz := get_viewport().get_visible_rect().size
	_place_quiz_toast(sz, card_end)
	_place_capture_card(sz)
	if touch != null:
		_place_touch(sz)

## The height the toast column needs now: the quiz notice and the capture card when shown, and the
## newest toast (gaps included).
func _notices_height() -> float:
	var need := 0.0
	if quiz_toast != null and quiz_toast.visible:
		need += quiz_toast.get_combined_minimum_size().y + 8.0
	if capture_card != null and capture_card.visible:
		need += capture_card.get_combined_minimum_size().y + 8.0
	var kids := toast_box.get_children()
	if not kids.is_empty():
		need += (kids[kids.size() - 1] as Control).size.y + 8.0
	return need

## The toasts stack in the centre column (under the band and the education card): a 4:3 screen, and
## v4.4 a wide one with the touch buttons (they take the foot of the radar column).
func _centre_toasts() -> bool:
	return _mode == "cramped" or (_mode == "wide" and touch != null)

## v4.4: the touch controls are on screen (TouchControls.show_controls): the HUD places their buttons
## clear of its panels and makes its own buttons finger-sized.
func attach_touch(tc: CanvasLayer) -> void:
	touch = tc
	tc.set("hud", self)
	apply_layout(get_viewport().get_visible_rect().size)

## A finger target on this screen: `design` logical px, or more where that is under UIStyle.TOUCH_CSS
## CSS px (a phone shows the 720 px canvas at about half size).
func _finger(design: float) -> float:
	return maxf(design, ceilf(UIStyle.TOUCH_CSS / maxf(_css, 0.01)))

## v4.4: with touch controls up the HUD's buttons are finger-sized — the radar's menu buttons two to a
## row (104 px wide each: still two to a row on the smallest phone), the cards' close keys and the quiz
## notice's button. On a phone in landscape the radar map gives up height so the radar ends above the
## touch buttons (two rows at the foot of the radar column).
func _size_for_touch(sz: Vector2) -> void:
	var on := touch != null
	var h := _finger(UIStyle.TOUCH) if on else UIStyle.finger
	# two to a row, each at least 44 CSS px wide: on a very short screen (a Fold's outer screen, 280 CSS
	# px) the radar panel gives up side margin for it (v4.4 review)
	var mw := maxf(MENU_W, ceilf(44.0 / maxf(_css, 0.01))) if on else UIStyle.finger_size().x
	var sb := _radar.get_theme_stylebox("panel") as StyleBoxFlat
	var spare := 250.0 - (2.0 * mw + 8.0)
	sb.content_margin_left = clampf(spare * 0.53, 4.0, 18.0)
	sb.content_margin_right = clampf(spare * 0.47, 4.0, 16.0)
	for b in _menu_buttons:
		b.custom_minimum_size = Vector2(mw, h)
		b.add_theme_font_size_override("font_size", int(roundf(16.0 * clampf(h / UIStyle.TOUCH, 1.0, 1.4))))
	for b in _card_buttons:
		b.custom_minimum_size = Vector2(h, h)
	_map_px = 200.0
	if on and _mode != "portrait":
		var btn := Vector2(_finger(TouchControls.DESIGN.x), _finger(TouchControls.DESIGN.y))
		var col_top := sz.y - TouchControls.MARGIN - btn.y * 3.0 - TouchControls.GAP * 2.0
		var rows_top := sz.y - TouchControls.MARGIN - btn.y * 2.0 - TouchControls.GAP
		var rest := _radar_height_without_map(h)
		if 16.0 + rest + 200.0 + 12.0 > col_top:   # no room for a column: two rows; the map makes room
			_map_px = clampf(rows_top - 12.0 - 16.0 - rest, MAP_MIN, 200.0)
	minimap.custom_minimum_size = Vector2(_map_px, _map_px)

## The radar panel's height without its map: margins, the RADAR tag, two lines of counters and two
## rows of menu buttons `btn_h` tall (the map's height comes on top).
func _radar_height_without_map(btn_h: float) -> float:
	var sb: StyleBox = _radar.get_theme_stylebox("panel")
	var sep := 6.0 * 3.0
	var kick: float = _radar.get_child(0).get_child(0).get_combined_minimum_size().y
	var lines: float = counters.get_theme_font("font").get_height(counters.get_theme_font_size("font_size")) * 2.0
	return sb.get_minimum_size().y + kick + sep + lines + btn_h * 2.0 + 8.0

## Places the touch buttons (TouchControls.layout) and keeps the hotbar and the interact prompt clear of
## them: on a 4:3 screen the hotbar moves left; the prompt row narrows on both sides (still centred).
func _place_touch(sz: Vector2) -> void:
	var btn := Vector2(_finger(TouchControls.DESIGN.x), _finger(TouchControls.DESIGN.y))
	var radar_end := _radar.position.y + _radar.get_combined_minimum_size().y
	var full_end := radar_end + (200.0 - _map_px)   # the radar with its full map decides the arrangement
	var min_end := full_end - (200.0 - MAP_MIN)     # and with its smallest map
	var hotbar_top := sz.y - 124.0
	var rects := {}
	if _mode == "portrait":   # (review I2) below the panels and the alert strip, or beside the hotbar under the radar
		var left_end := _left.position.y + _left.get_combined_minimum_size().y
		var band_h := warn_band.get_combined_minimum_size().y
		var strip_end := maxf(left_end, full_end) + 16.0 + band_h
		rects = TouchControls.layout(sz, true, btn, strip_end + 12.0, hotbar_top, -1.0, min_end + 12.0)
	else:
		rects = TouchControls.layout(sz, false, btn, min_end + 12.0, hotbar_top, full_end + 12.0)
	if rects != touch_rects:
		touch_rects = rects
		touch.place(rects)
	var b: Rect2 = rects["bounds"]
	# the alert strip runs the full width in portrait: it stops short of buttons beside the hotbar
	warn_band.offset_right = (-(sz.x - b.position.x + 12.0) if _mode == "portrait" and b.end.y > hotbar_top else (0.0 if _mode == "portrait" else -RIGHT_W))
	# under the radar: the map gives up (or takes back) what the radar needs to end above them
	var over := radar_end + 12.0 - b.position.y
	var want := clampf(_map_px - over, MAP_MIN, 200.0) if over > 0.5 or _map_px < 200.0 else _map_px
	if absf(want - _map_px) > 0.5:
		_map_px = want
		minimap.custom_minimum_size = Vector2(_map_px, _map_px)
	var hb := Rect2(sz.x * 0.5 - 230.0, hotbar_top, 460.0, 108.0)
	var shift := minf(0.0, b.position.x - 12.0 - hb.end.x) if hb.intersects(b.grow(12.0)) else 0.0
	hotbar.offset_left = -230.0 + shift
	hotbar.offset_right = 230.0 + shift
	var prompt := interact_label.get_parent() as Control
	var m := (sz.x - b.position.x + 12.0) if Rect2(0.0, sz.y - 182.0, sz.x, 44.0).intersects(b) else 0.0
	if sz.x - 2.0 * m < interact_label.get_combined_minimum_size().x + 8.0:
		prompt.offset_left = 16.0   # no room centred (two rows above the hotbar): left of the buttons
		prompt.offset_right = -m
	else:
		prompt.offset_left = m
		prompt.offset_right = -m

## Where the education card goes across the screen: (x, width). Wide: centred in the free space
## between the left column and the radar, at most half the screen wide; cramped (4:3): the gap
## between them; portrait: nearly full width (it covers the top panels for its few seconds — below
## them it would cover the middle of the view).
static func card_span(sz: Vector2, mode: String) -> Vector2:
	if mode == "portrait":
		return Vector2(16.0, sz.x - 32.0)
	var left := LEFT_W - 16.0 + CARD_GAP           # the left column ends at LEFT_W - 16
	var right := sz.x - RIGHT_W + 16.0 - CARD_GAP  # the radar starts at sz.x - RIGHT_W + 16
	var w := right - left
	if mode == "wide":
		w = minf(w, sz.x * 0.5)
	return Vector2((left + right - w) * 0.5, w)

## The open education card (science note or picture card; never both), or null.
func edu_card() -> Control:
	if science_card.visible:
		return science_card
	return info_card if info_card.visible else null

## Places the open education card at the top: under the hazard band (wide and cramped: the band
## heads the centre column), at the very top in portrait. Returns the y under it (0: none open).
func _place_edu_card() -> float:
	var card := edu_card()
	if card == null:
		return 0.0
	var top := 16.0
	if _mode != "portrait":
		top = warn_band.offset_top + (warn_band.size.y + CARD_GAP if warn_band.visible else 0.0)
	var ch := card.get_combined_minimum_size().y
	card.position = Vector2(_card_x, top)
	card.size = Vector2(_card_w, ch)
	return top + ch + CARD_GAP

## The picture card's text sits beside its image (when it has one).
func _size_info_body() -> void:
	var img := INFO_IMG.x + 12.0 if info_image.visible else 0.0
	info_body.custom_minimum_size.x = _card_w - 34.0 - img

## An education card's title: one line, cut with "…" when it does not fit beside the close key.
func _card_title(col: Color) -> Label:
	var l := UIStyle.label("", 21, col, "heavy")
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return l

## An education card's text: a few wrapped lines (max_lines_visible, set by apply_layout), the
## last one cut with "…" when there is more.
func _card_body() -> Label:
	var l := UIStyle.label("", 17)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.max_lines_visible = CARD_LINES
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size = Vector2(_card_w - 34.0, 0)
	return l

## The close key of an education card ("닫기 E": the interact key closes it too).
func _card_close(col: Color, cb: Callable) -> Button:
	var b := UIStyle.style_button(Button.new(), col, 15)
	b.text = button_text("닫기", "E", DisplayServer.is_touchscreen_available())
	_tight(b, 14.0)
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(cb)
	_card_buttons.append(b)
	return b

## The lens-quiz notice (v3.1 review: at a fixed top-centre spot it covered the status panel on
## 4:3 and portrait screens). Wide layout: top of the centre column, under the hazard band.
## Otherwise: the head of the toast column, which those layouts keep clear of the panels; the
## toasts stack below it while it is shown.
func _place_quiz_toast(sz: Vector2, card_end: float = 0.0) -> void:
	if quiz_toast == null:
		return
	var w := _toast_w
	var at := Vector2(toast_box.offset_left, toast_box.offset_top)
	if _mode == "wide" and touch == null:   # under the band, and under an open education card (v4.2: both at the top)
		var centre_w := sz.x - LEFT_W - RIGHT_W
		w = minf(TOAST_W, centre_w - 24.0)
		at = Vector2(LEFT_W + (centre_w - w) * 0.5, maxf(warn_band.offset_top + (warn_band.size.y + 12.0 if warn_band.visible else 0.0), card_end))
	quiz_toast.custom_minimum_size.x = w
	var qh := quiz_toast.get_combined_minimum_size().y
	quiz_toast.position = at
	quiz_toast.size = Vector2(w, qh)
	if quiz_toast.visible and _centre_or_portrait():
		toast_box.offset_top += qh + 8.0

## The quiz notice heads the toast column (everywhere but the wide layout without touch).
func _centre_or_portrait() -> bool:
	return not (_mode == "wide" and touch == null)

## The capture card takes the head of the toast column (below the quiz notice outside the wide
## layout); the toasts glide down under it. The column is kept clear of every panel by layout.
func _place_capture_card(sz: Vector2) -> void:
	if capture_card == null or not capture_card.visible:
		return
	var w := _toast_w
	var x := sz.x - 16.0 - TOAST_W if (_mode == "wide" and touch == null) else toast_box.offset_left
	capture_card.custom_minimum_size.x = w
	capture_name.custom_minimum_size.x = w - 84.0
	capture_hint.custom_minimum_size.x = w - 40.0
	var ch := capture_card.get_combined_minimum_size().y
	capture_card.position = Vector2(x, toast_box.offset_top)
	capture_card.size = Vector2(w, ch)
	toast_box.offset_top += ch + 8.0

## Story dialogue (spec v4 §9): the dialogue takes the bottom of the screen while the world is
## paused, so the bottom and centre pieces (hotbar, prompt, toasts, cards, target readout) and
## the lens line tuck away; the status, mission and radar panels stay.
func dialogue_mode(on: bool) -> void:
	if on:
		if not _dialogue_hidden.is_empty():
			return
		for c in [hotbar, interact_label, toast_box, quiz_toast, capture_card, info_card, science_card, warn_band, lens_label, reticle, target_title.get_parent(), touch]:   # (v4.4: the touch buttons too)
			if c != null:
				_dialogue_hidden.append([c, c.visible])
				c.visible = false
	else:
		for pair in _dialogue_hidden:
			if is_instance_valid(pair[0]):
				pair[0].visible = pair[1]
		_dialogue_hidden.clear()

## Bottom edge of the side panels (left column, radar): the story dialogue starts below it.
func panels_bottom() -> float:
	return maxf(_left.position.y + _left.get_combined_minimum_size().y, _radar.position.y + _radar.get_combined_minimum_size().y)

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
	let_fingers_through(root)

## v4.4 review (I1): the HUD's panels, cards, bars and rows are not controls. PanelContainer and
## ProgressBar stop the mouse by default, and a touch the GUI takes never reaches the touch controls'
## _unhandled_input: a finger landing on the quiz notice (mid-screen for 10 s after a landing), an
## education card or a status bar did not move or look. Only buttons and the radar map (it opens the
## full map) take a touch.
func let_fingers_through(n: Node) -> void:
	for c in n.find_children("*", "Control", true, false) + [n]:
		if c is Control and not c is BaseButton and c != minimap:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE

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
	surface_line = UIStyle.label("", 14, UIStyle.MUTED)
	surface_line.name = "SurfaceLine"
	v.add_child(surface_line)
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
	var touch_screen := DisplayServer.is_touchscreen_available()
	for spec in [["지도", "M", "map"], ["터미널", "T", "terminal"], ["손전등", "F", "flashlight"], ["조작", "H", "help"]]:   # keys shown (spec v3.1 §5)
		var b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 16)
		b.text = button_text(spec[0], spec[1], touch_screen)
		_tight(b, 12.0)
		b.focus_mode = Control.FOCUS_NONE
		var act: String = spec[2]
		b.pressed.connect(func(): _press_action(act))
		btns.add_child(b)
		_menu_buttons.append(b)

## v4.4: the interact prompt ("E · 탐사정 …") names the 상호 button once the touch controls are up.
static func prompt_text(t: String, touch_on: bool) -> String:
	return "상호 · " + t.substr(4) if touch_on and t.begins_with("E · ") else t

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

	threat_mark = ThreatMark.new()
	threat_mark.set_anchors_preset(Control.PRESET_CENTER)
	root.add_child(threat_mark)
	reticle = Reticle.new()
	reticle.set_anchors_preset(Control.PRESET_CENTER)
	reticle.offset_left = -18
	reticle.offset_right = 18
	reticle.offset_top = -18
	reticle.offset_bottom = 18
	root.add_child(reticle)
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
	_build_capture_card()
	# v4.2 §3: a compact card at the top — tag, title and close key on one row, a few body lines
	science_card = PanelContainer.new()
	science_card.name = "ScienceCard"
	science_card.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.HIGHLIGHT))
	science_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_edu_card
	science_card.visible = false
	root.add_child(science_card)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 4)
	science_card.add_child(sv)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	note_tag = UIStyle.kicker("SCIENCE NOTE", UIStyle.HIGHLIGHT)
	note_tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(note_tag)
	note_title = _card_title(UIStyle.HIGHLIGHT)
	head.add_child(note_title)
	head.add_child(_card_close(UIStyle.HIGHLIGHT, _close_note))
	sv.add_child(head)
	note_body = _card_body()
	sv.add_child(note_body)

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
	var low := Vector2i(int(GameState.oxygen < 25), int(GameState.suit < 25))
	if low != _low_shown:   # v4.2 §8: a theme override re-lays the label out; set it only when it changes
		_low_shown = low
		o2_label.add_theme_color_override("font_color", UIStyle.ACCENT if low.x == 1 else UIStyle.TEXT)
		suit_label.add_theme_color_override("font_color", UIStyle.ACCENT if low.y == 1 else UIStyle.TEXT)
	_update_rocket()
	_info_t -= dt
	if _info_t <= 0.0:   # 4 Hz: text that does not need every frame (spec v3.1 §6.6)
		_info_t = 0.25
		var p: Dictionary = Planets.get_planet(GameState.current_planet)
		planet_label.text = p["short_name"]
		var sec := Sectors.of_planet(GameState.current_planet)
		counters.text = "도감 %d/%d · 코어 %d/%d\n%d CR · %d SP · 화물 %d" % [GameState.discovered.size(), Species.codex().size(), Sectors.cores_collected(sec), Sectors.core_total(sec), GameState.credits, GameState.science, GameState.captured.size()]
		if world and world.has_method("telemetry_text"):
			telemetry.text = world.telemetry_text()
			biome_label.text = world.biome_label()
			surface_line.text = world.surface_text() if world.has_method("surface_text") else ""
			surface_line.visible = surface_line.text != ""
			hazard_icons.text = world.active_hazard_text()
			quest_label.text = world.quest_text() + Story.hud_line()   # story mode: the role mission line
	if _warn_time > 0.0:
		_warn_time -= dt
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
	_layout_dynamic()
	_stack_toasts(dt)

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

## Picture / fact card (spec v3.1 §7), compact at the top like the science note (v4.2): the image
## beside the title and a few lines of text.
func _build_info_cards() -> void:
	info_card = PanelContainer.new()
	info_card.name = "InfoCard"
	info_card.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.VIOLET))
	info_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_edu_card
	info_card.visible = false
	root.add_child(info_card)
	var irow := HBoxContainer.new()
	irow.add_theme_constant_override("separation", 12)
	info_card.add_child(irow)
	info_image = TextureRect.new()
	info_image.custom_minimum_size = INFO_IMG
	info_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	info_image.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	irow.add_child(info_image)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	irow.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	info_title = _card_title(UIStyle.VIOLET)
	head.add_child(info_title)
	head.add_child(_card_close(UIStyle.VIOLET, _close_info))
	v.add_child(head)
	info_body = _card_body()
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
	_card_buttons.append(qb)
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
	_size_info_body()
	_info_current = [title, body, image_path]
	info_card.visible = true
	UIStyle.slide_in(info_card, 0.0, Vector2.ZERO)
	_info_token += 1
	_info_left = NOTE_SEC

## Closes the picture card (its close key, the interact key, its time); a waiting one follows.
func _close_info() -> void:
	info_card.visible = false
	_info_token += 1
	if not science_card.visible and not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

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
	warn_banner.text = "경보 · %s  (%d초)" % [text, int(ceil(seconds))]
	warn_band.visible = true
	_warn_time = maxf(4.0, seconds)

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

func _build_capture_card() -> void:
	capture_card = PanelContainer.new()
	capture_card.name = "CaptureCard"
	capture_card.add_theme_stylebox_override("panel", UIStyle.panel(0.95, UIStyle.PRIMARY))
	capture_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	capture_card.set_anchors_preset(Control.PRESET_TOP_LEFT)   # placed by _place_capture_card
	capture_card.visible = false
	root.add_child(capture_card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	capture_card.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	head.add_child(UIStyle.plate("포획 완료", UIStyle.PRIMARY, 20))
	var k := UIStyle.kicker("CAPTURED", UIStyle.PRIMARY)
	k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(k)
	v.add_child(head)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	capture_swatch = Swatch.new()
	capture_swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(capture_swatch)
	capture_name = UIStyle.label("", 20, UIStyle.TEXT, "heavy")
	capture_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(capture_name)
	v.add_child(row)
	capture_hint = UIStyle.label("", 16, UIStyle.MUTED)
	capture_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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
	_layout_dynamic()
	UIStyle.slide_in(capture_card, 0.0, Vector2.ZERO)   # fade: the layout places it every frame
	_capture_token += 1
	var token := _capture_token
	get_tree().create_timer(5.0).timeout.connect(func(): if token == _capture_token: capture_card.visible = false)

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
	load("res://scripts/ui/field_cards.gd").note_shown(self, note_id)   # v4.5 §3: "자세히" opens its picture card
	science_card.visible = true
	UIStyle.slide_in(science_card, 0.0, Vector2.ZERO)
	note_token += 1
	_note_left = NOTE_SEC   # each note gets its own NOTE_SEC (v4.2 §3)

## Counts the open education card's time down (called every frame; tests drive it): a note closes
## after NOTE_SEC — the next waiting note or picture card follows — and so does a picture card.
## v4.3: the time stands still while a terminal or map menu covers the screen (world.ui_open).
func tick_cards(dt: float) -> void:
	if world != null and world.get("ui_open") == true:
		return
	if science_card.visible:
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
	if not _note_queue.is_empty():   # waiting notes first, then the waiting picture cards
		_on_note(_note_queue.pop_front())
	elif not _info_pending.is_empty():
		var c: Array = _info_pending.pop_front()
		_on_info_card(c[0], c[1], c[2])

## The interact key (E, the touch '상호' button) closes an open education card first (v4.2 §3):
## true when it did — the world then uses the press for nothing else.
func close_note_by_interact() -> bool:
	if science_card.visible:
		_close_note()
		return true
	if info_card.visible:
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
		var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		var at := d * (R + 36.0) + Vector2(-w * 0.5 * (1.0 - d.x), 5.0)
		draw_string_outline(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, SHADOW)
		draw_string(f, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(col, 1.0))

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
		custom_minimum_size = Vector2(34, 26)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var s := size
		var k := 7.0
		var poly := PackedVector2Array([Vector2(k, 0), Vector2(s.x, 0), Vector2(s.x - k, s.y), Vector2(0, s.y)])
		draw_colored_polygon(poly, color)
		draw_polyline(poly + PackedVector2Array([poly[0]]), Color(UIStyle.TEXT, 0.85), 1.5, true)
