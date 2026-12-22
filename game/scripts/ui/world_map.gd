class_name WorldMap
extends CanvasLayer
## Full planet map (M): baked colour map + pod, cave, river crossings, hazard zones,
## creatures nearby and the player. Click to set / clear a waypoint.
## v4.8 (U6): its own screen — nothing of the game shows through; the title, the legend and the buttons
## stand beside the map (under it on an upright screen), the names on it never cover one another, and
## it zooms to twice its size (a drag moves it).

const Planets = preload("res://data/planets.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")

const MARGIN := 14.0
const SIDE_W := 300.0              # the least room of the title and the legend beside the map, at 18 px words
const NEAR_M := 25.0               # a tap this near the mark takes it away
const NEAR_CSS := 22.0             # and at least this near on the screen (a finger)
## What the map marks: [kind, colour, its word in the legend].
const MARKS := {
	"me": [Color("#fef08a"), "나"], "goal": [UIStyle.HIGHLIGHT, "임무 목표"], "pod": [Color.WHITE, "탐사정"],
	"cave": [Color("#a78bfa"), "동굴"], "speciality": [Color("#fbbf24"), "지역 특산물"], "crossing": [Color("#5eead4"), "강 건너는 곳"],
	"hazard": [Color("#ff9a5c"), "위험 구역"], "life": [Color("#34d399"), "새로운 생물"], "mark": [Color("#fb7185"), "내 표시"],
}

var world: Node = null
var zoomed := false
var _view := Rect2(0, 0, 1, 1)     # the part of the map on show (0..1 each way)
var _map: Control
var _info: Label                   # the title
var _legend: Container
var _hint: Label
var _tex: Texture2D
var _bg: ColorRect
var _page: MarginContainer
var zoom_button: Button
var clear_button: Button
var close_button: Button
var _down := Vector2.INF           # where the press began on the map (INF: none)
var _dragged := false
var _labels: Array = []            # the names as drawn last: [text, Rect2] (tests)

func _ready() -> void:
	layer = 19
	visible = false
	Controls.ensure_actions()   # M and Esc below
	_bg = ColorRect.new()
	_bg.color = UIStyle.BG
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_bg)
	_build()
	Events.open_map.connect(toggle)
	get_viewport().size_changed.connect(_build)
	GameState.text_size_changed.connect(_build)

## The title, the legend and the buttons beside the map on a wide screen; else over and under it.
func _build() -> void:
	if _page != null:
		remove_child(_page)
		_page.queue_free()
	var sz := get_viewport().get_visible_rect().size
	var side := sz.x >= sz.y * 1.25
	_page = MarginContainer.new()
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for m in ["left", "top", "right", "bottom"]:
		_page.add_theme_constant_override("margin_" + m, int(MARGIN))
	add_child(_page)
	var square := AspectRatioContainer.new()   # the map is a square, as large as the room allows
	square.size_flags_vertical = Control.SIZE_EXPAND_FILL
	square.size_flags_horizontal = Control.SIZE_FILL if side else Control.SIZE_EXPAND_FILL
	_map = Control.new()
	_map.name = "map"
	_map.clip_contents = true
	_map.mouse_filter = Control.MOUSE_FILTER_STOP
	_map.draw.connect(_draw_map)
	_map.gui_input.connect(_on_input)
	square.add_child(_map)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	if world != null and world.get("planet_id") != null:
		head.add_child(PlanetIcon.make(world.planet_id, 56.0))   # v4 §8
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	words.add_theme_constant_override("separation", 0)
	words.add_child(UIStyle.label("지도", 17, UIStyle.PRIMARY, "heavy"))
	_info = UIStyle.para(title_text(world) if world != null else "", 22, UIStyle.TEXT)
	_info.add_theme_font_override("font", UIStyle.font("heavy"))
	words.add_child(_info)
	head.add_child(words)
	close_button = UIKit.close_button(toggle)   # touch screens have no M key (spec v1 §4.9)
	close_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(close_button)

	_legend = VBoxContainer.new() if side else HFlowContainer.new()
	_legend.name = "legend"
	if side:
		_legend.add_theme_constant_override("separation", 8)
	else:
		_legend.add_theme_constant_override("h_separation", 20)
		_legend.add_theme_constant_override("v_separation", 6)
	for k in (legend_of(world) if world != null else []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.add_child(Mark.new(k[0]))
		var l := UIStyle.para(k[1], 17, UIStyle.TEXT) if side else UIStyle.label(k[1], 17, UIStyle.TEXT)
		row.add_child(l)
		_legend.add_child(row)

	_hint = UIStyle.para("", 17, UIStyle.TEXT)
	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", 12)
	zoom_button = UIKit.button("", "zoom", UIStyle.PRIMARY, false, 19)
	zoom_button.name = "zoom"
	zoom_button.pressed.connect(func(): set_zoom(not zoomed))
	clear_button = UIKit.button("표시 지우기", "pin", MARKS["mark"][0], false, 19)
	clear_button.name = "clear"
	clear_button.pressed.connect(func(): _mark(null))
	for b in [zoom_button, clear_button]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		acts.add_child(b)

	if side:
		var box := HBoxContainer.new()
		box.add_theme_constant_override("separation", 18)
		_page.add_child(box)
		box.add_child(square)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", 14)
		box.add_child(v)
		v.add_child(head)
		var scroll := ScrollContainer.new()   # (large words on a small phone: the legend moves under the finger)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		UIStyle.touch_scroll(scroll)
		_legend.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(_legend)
		v.add_child(scroll)
		v.add_child(_hint)
		v.add_child(acts)
		_show_state()   # (the buttons' words are part of the width)
		var least := maxf(SIDE_W * UIStyle.fs(18) / 18.0, v.get_combined_minimum_size().x)
		square.custom_minimum_size.x = minf(sz.y - 2.0 * MARGIN, sz.x - 2.0 * MARGIN - 18.0 - least)
	else:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 12)
		_page.add_child(v)
		for c in [head, square, _legend, _hint, acts]:
			v.add_child(c)
	_show_state()

func toggle() -> void:
	if world == null or (world.has_method("in_cave") and world.in_cave()):
		Events.notify("동굴 안에서는 지도를 볼 수 없어요.")
		return
	visible = not visible
	world.ui_open = visible
	WebHooks.mark("map", "open" if visible else "closed")
	if visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_tex = load(map_path())
		zoomed = false
		_view = Rect2(0, 0, 1, 1)
		_build()
		if not InputMode.by_touch():
			zoom_button.grab_focus()   # ← → and Enter work at once

## The baked map of the world's region (v4 §7: <planet>__<region>_map.png outside "main").
func map_path() -> String:
	return "res://assets/terrain/%s_map.png" % Regions.stem(world.planet_id, Regions.region_of(world))

static func title_text(w: Node) -> String:
	return Regions.full_name(w.planet_id, Regions.region_of(w))

## What the legend explains: [kind, words], only what is on this map. The temple is "?" until an obelisk
## is read (v3.1 review). Regions have no cave: their legend shows the speciality instead.
static func legend_of(w: Node) -> Array:
	var out := [["me", MARKS["me"][1]]]
	var goal: String = Objective.of(w).get("name", "")   # (it stands in for the mark of the place itself)
	if goal != "":
		out.append(["goal", MARKS["goal"][1]])
	if goal != "탐사정":
		out.append(["pod", MARKS["pod"][1]])
	var lay: Dictionary = w.layout
	if lay.get("cave", {}).has("entrance"):
		if not w.temple_revealed():
			out.append(["cave", "신전 입구: ? (비석을 읽으면 나타나요)"])
		elif goal != "동굴" and goal != "성소":
			out.append(["cave", MARKS["cave"][1]])
	elif Regions.region_of(w) != "main":
		out.append(["speciality", MARKS["speciality"][1]])
	if not (lay.get("river", {}).get("crossings", []) as Array).is_empty():
		out.append(["crossing", MARKS["crossing"][1]])
	if not (lay.get("hazard_zones", []) as Array).is_empty():
		out.append(["hazard", MARKS["hazard"][1]])
	out.append(["life", MARKS["life"][1]])
	out.append(["mark", MARKS["mark"][1]])
	return out

## The title and the legend in words.
static func legend_text(w: Node) -> String:
	return "%s\n%s" % [title_text(w), "  ".join(legend_of(w).map(func(k): return k[1]))]

## The cave's name on the map, or "?" while an obelisk still hides the temple.
static func cave_label(w: Node) -> String:
	return Planets.get_planet(w.planet_id)["cave_name"] if w.temple_revealed() else "?"

func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("map") or event.is_action_pressed("pause")):
		toggle()
		get_viewport().set_input_as_handled()

# ------------------------------------------------------------------ zoom and the player's mark
## Twice as large around the player, or the whole map again.
func set_zoom(on: bool) -> void:
	zoomed = on
	_view = Rect2(0, 0, 1, 1)
	if on:
		var at := Vector2(0.5, 0.5)
		if world != null and world.get("player") != null:
			var pp: Vector3 = world.player.global_position
			at = _uv(pp.x, pp.z)
		_view = Rect2(at - Vector2(0.25, 0.25), Vector2(0.5, 0.5))
		_pan(Vector2.ZERO)
	_show_state()

func _pan(by: Vector2) -> void:   # (by: in parts of the whole map)
	_view.position = (_view.position + by).clamp(Vector2.ZERO, Vector2.ONE - _view.size)

func _mark(at: Variant) -> void:
	world.waypoint = at
	Audio.play("ui_click", -12.0)
	_show_state()

## The buttons and the hint say what can be done now.
func _show_state() -> void:
	zoom_button.text = "전체 보기" if zoomed else "2배 확대"
	UIGlyph.on_button(zoom_button, "zoom_out" if zoomed else "zoom", zoom_button.get_meta("glyph_px"))
	var marked: bool = world != null and world.get("waypoint") != null
	clear_button.disabled = not marked
	var tap := "톡 눌러 표시 놓기" if InputMode.by_touch() else "클릭해서 표시 놓기"
	var move := " · 끌어서 옮기기" if zoomed else ""
	_hint.text = "지도를 " + tap + move + ("" if InputMode.by_touch() else " · Esc 닫기")
	if marked:
		_hint.text = "내 표시가 나침반에도 보여요" + move
	UIStyle.no_orphan(_hint, true)
	_map.queue_redraw()

func _on_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		if ev.pressed and ev.button_index == MOUSE_BUTTON_WHEEL_UP and not zoomed:
			set_zoom(true)
		elif ev.pressed and ev.button_index == MOUSE_BUTTON_WHEEL_DOWN and zoomed:
			set_zoom(false)
		elif ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			_down = ev.position
			_dragged = false
		elif ev.button_index == MOUSE_BUTTON_LEFT and _down != Vector2.INF:
			if not _dragged:
				_tap(ev.position)
			_down = Vector2.INF
	elif ev is InputEventMouseMotion and _down != Vector2.INF:
		var slop := UIStyle.TAP_SLOP_CSS / maxf(UIStyle.css_per_px(get_viewport()), 0.01) if InputMode.by_touch() else 6.0
		var by: Vector2 = ev.relative
		if not _dragged and ev.position.distance_to(_down) > slop:
			_dragged = true
			by = ev.position - _down   # (what it moved before it was a drag)
		if _dragged and zoomed:
			_pan(-by / _map.size * _view.size)
			_map.queue_redraw()

## A tap puts the player's mark there, or takes it away where it stands.
func _tap(at: Vector2) -> void:
	var r := _rect()
	if world == null or not r.has_point(at):
		return
	var uv := _view.position + (at - r.position) / r.size * _view.size
	var x := uv.x * HeightField.SIZE - HeightField.HALF
	var z := uv.y * HeightField.SIZE - HeightField.HALF
	var near := maxf(NEAR_M, NEAR_CSS / maxf(UIStyle.css_per_px(get_viewport()), 0.01) / r.size.x * _view.size.x * HeightField.SIZE)
	if world.waypoint != null and Vector2(world.waypoint.x, world.waypoint.z).distance_to(Vector2(x, z)) < near:
		_mark(null)
	else:
		_mark(Vector3(x, world.hf.height_at(x, z), z))

# ------------------------------------------------------------------ drawing
## The map square in its own coordinates; on the screen: _map.get_global_rect().
func _rect() -> Rect2:
	return Rect2(Vector2.ZERO, _map.size)

static func _uv(x: float, z: float) -> Vector2:
	return Vector2((x + HeightField.HALF) / HeightField.SIZE, (z + HeightField.HALF) / HeightField.SIZE)

func _to_screen(x: float, z: float) -> Vector2:
	var r := _rect()
	return r.position + (_uv(x, z) - _view.position) / _view.size * r.size

func _draw_map() -> void:
	if world == null or _tex == null:
		return
	var r := _rect()
	var ts := _tex.get_size()
	_map.draw_texture_rect_region(_tex, r, Rect2(_view.position * ts, _view.size * ts))
	var u := UIStyle.fs(16) / 16.0     # marks grow with the words
	var scale := r.size.x / (HeightField.SIZE * _view.size.x)   # px per metre
	var lay: Dictionary = world.layout
	for z in lay.get("hazard_zones", []):
		var c := _to_screen(z["c"][0], z["c"][1])
		var rad := maxf(5.0, float(z["r"]) * scale)
		_map.draw_circle(c, rad, Color(MARKS["hazard"][0], 0.28))
		_map.draw_arc(c, rad, 0, TAU, 40, Color(MARKS["hazard"][0], 0.8), 1.5, true)
	for c in lay.get("river", {}).get("crossings", []):
		draw_mark(_map, "crossing", _to_screen(c[0], c[1]), 5.0 * u)
	for c in world.creatures:
		if c.visible and not GameState.discovered.has(c.species["id"]) and c.global_position.distance_to(world.player.global_position) < 200.0:
			draw_mark(_map, "life", _to_screen(c.global_position.x, c.global_position.z), 3.0 * u)
	for p in _places():
		if p[0] != "me":
			draw_mark(_map, p[0], p[1], 7.0 * u)
	draw_mark(_map, "me", _to_screen(world.player.global_position.x, world.player.global_position.z), 11.0 * u, world.player.yaw)
	_place_names()
	var font := UIStyle.font("heavy")
	var fs := UIStyle.fs(16)
	for l in _labels:
		var box: Rect2 = l[1]
		if box.get_center().distance_to(l[3]) > box.size.length() * 0.5 + 26.0 * u:   # moved away: a line back to its place
			_map.draw_line(l[3], box.get_center(), Color(l[2], 0.7), 1.5, true)
		_map.draw_style_box(_plate(), box)
		_map.draw_string(font, box.position + Vector2(5.0, 2.0 + font.get_ascent(fs)), l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, l[2])
	_map.draw_rect(r, Color(UIStyle.PRIMARY, 0.7), false, 3.0)

## The places with a mark and a name: [kind, spot, name], the most useful first; "" for a name another
## mark at the same place has (the mission's cave).
func _places() -> Array:
	var out: Array = []
	var pp: Vector3 = world.player.global_position
	out.append(["me", _to_screen(pp.x, pp.z), MARKS["me"][1]])
	var goal := Objective.of(world)
	var goal_at := Vector2.INF
	if not goal.is_empty():
		goal_at = _to_screen(goal["pos"].x, goal["pos"].z)
		out.append(["goal", goal_at, "%s %s" % [goal["name"], Objective.distance_text(Objective.distance(goal, pp))]])
	if world.waypoint != null:
		out.append(["mark", _to_screen(world.waypoint.x, world.waypoint.z), MARKS["mark"][1]])
	var more: Array = [["pod", world.pod_position(), MARKS["pod"][1]]]
	var cave: Dictionary = world.layout.get("cave", {})
	if cave.has("entrance") and world.temple_revealed():
		more.append(["cave", Vector3(cave["entrance"][0], 0, cave["entrance"][1]), cave_label(world)])
	var rl = world.get_node_or_null("RegionLog")
	if rl != null and rl.site != Vector3.ZERO:
		more.append(["speciality", rl.site, "특산물"])
	for m in more:
		var at := _to_screen(m[1].x, m[1].z)
		if goal_at == Vector2.INF or at.distance_to(goal_at) > 4.0:
			out.append([m[0], at, m[2]])
	return out

## Finds a spot for every name (_labels).
func _place_names() -> void:
	_labels = []
	if _map.size.x < 40.0:   # not laid out yet
		return
	var u := UIStyle.fs(16) / 16.0
	var wants: Array = []
	var marks: Array = []
	for p in _places():
		var r: float = (11.0 if p[0] == "me" else 8.0) * u
		marks.append(Rect2(p[1], Vector2.ZERO).grow(r))
		wants.append([p[2], p[1], r, (MARKS[p[0]][0] as Color).lerp(Color.WHITE, 0.35)])
	var zones: Array = world.layout.get("hazard_zones", []).duplicate()
	zones.sort_custom(func(a, b): return float(a["r"]) > float(b["r"]))
	var named := {}
	for z in zones:
		if zoomed or not named.has(z["type"]):   # the whole map: each kind once, on its largest zone
			named[z["type"]] = true
			wants.append([Hazards.by_id(z["type"]).get("name", z["type"]), _to_screen(z["c"][0], z["c"][1]), 0.0, Color("#ffd9b8")])
	_labels = place_labels(wants, marks, _rect().grow(-4.0), UIStyle.font("heavy"), UIStyle.fs(16))

static var _plate_sb: StyleBoxFlat
static func _plate() -> StyleBoxFlat:
	if _plate_sb == null:
		_plate_sb = StyleBoxFlat.new()
		_plate_sb.bg_color = Color(UIStyle.BG, 0.8)
		_plate_sb.set_corner_radius_all(4)
	return _plate_sb

## Names beside their places: right, left, under, over, then farther out — the first spot inside `room`
## that covers no other name and no mark. A name with no such spot is left out (the legend has it).
## wants: [text, spot, radius, colour] in order of use. Gives [text, Rect2, colour, spot].
static func place_labels(wants: Array, marks: Array, room: Rect2, font: Font, fs: int) -> Array:
	var out: Array = []
	for w in wants:
		var at: Vector2 = w[1]
		if not room.has_point(at):   # off this part of the map
			continue
		var sz := font.get_string_size(w[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs) + Vector2(10.0, 4.0)
		var found := false
		for far in [5.0, 24.0, 48.0, 80.0]:
			var d: float = w[2] + far
			for c in [Vector2(d, -sz.y * 0.5), Vector2(-d - sz.x, -sz.y * 0.5), Vector2(-sz.x * 0.5, d), Vector2(-sz.x * 0.5, -d - sz.y),
					Vector2(d, d), Vector2(-d - sz.x, d), Vector2(d, -d - sz.y), Vector2(-d - sz.x, -d - sz.y)]:
				var box := Rect2(at + c, sz)
				if room.encloses(box) and not out.any(func(o): return (o[1] as Rect2).grow(3.0).intersects(box)) \
						and not marks.any(func(m): return (m as Rect2).intersects(box)):
					out.append([w[0], box, w[3], at])
					found = true
					break
			if found:
				break
	return out

## One mark, the same on the map and in the legend; each kind has its own shape, not only its colour.
static func draw_mark(on: CanvasItem, kind: String, at: Vector2, r: float, yaw: float = 0.0) -> void:
	var col: Color = MARKS[kind][0]
	var rim := Color(UIStyle.BG, 0.9)
	var pts := PackedVector2Array()
	match kind:
		"me":
			var f := Vector2(-sin(yaw), -cos(yaw))
			var side := Vector2(-f.y, f.x)
			pts = PackedVector2Array([at + f * r, at - f * r * 0.7 + side * r * 0.7, at - f * r * 0.3, at - f * r * 0.7 - side * r * 0.7])
		"goal":
			pts = PackedVector2Array([at + Vector2(0, -r) * 1.25, at + Vector2(r, 0) * 1.25, at + Vector2(0, r) * 1.25, at + Vector2(-r, 0) * 1.25])
		"mark":
			pts = PackedVector2Array([at, at + Vector2(-r * 0.75, -r * 1.1), at + Vector2(-r * 0.45, -r * 1.9), at + Vector2(r * 0.45, -r * 1.9), at + Vector2(r * 0.75, -r * 1.1)])
		"cave":
			pts = PackedVector2Array([at + Vector2(-r, r * 0.8), at + Vector2(-r, -r * 0.1), at + Vector2(-r * 0.55, -r * 0.8), at + Vector2(r * 0.55, -r * 0.8), at + Vector2(r, -r * 0.1), at + Vector2(r, r * 0.8)])
		"speciality":
			for i in 10:
				pts.append(at + Vector2.UP.rotated(i * PI / 5.0) * r * (1.2 if i % 2 == 0 else 0.55))
		"hazard":
			on.draw_circle(at, r, Color(col, 0.35))
			on.draw_arc(at, r, 0, TAU, 24, col, 2.0, true)
			return
		_:   # pod, crossing, life
			on.draw_circle(at, r + 1.5, rim)
			on.draw_circle(at, r, col)
			return
	on.draw_colored_polygon(pts, col)
	pts.append(pts[0])
	on.draw_polyline(pts, rim, 1.5, true)

## A mark in the legend.
class Mark extends Control:
	var kind := ""

	func _init(k: String) -> void:
		kind = k
		var px := UIStyle.fs(17) * 1.3
		custom_minimum_size = Vector2(px, px)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := size.x * 0.34
		WorldMap.draw_mark(self, kind, size * 0.5 + (Vector2(0, r) if kind == "mark" else Vector2.ZERO), r)
