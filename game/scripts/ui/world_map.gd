class_name WorldMap
extends CanvasLayer
## Full planet map (M): baked colour map + pod, cave, river crossings, hazard zones,
## creatures nearby and the player. Click to set / clear a waypoint.

const Planets = preload("res://data/planets.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")

var world: Node = null
var _map: Control
var _info: Label
var _tex: Texture2D
var _icon: Control = null          # v4 §8: planet icon in the map heading
const CLOSE_W := 126.0             # the close button's room at the top right

func _ready() -> void:
	layer = 19
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0.02, 0.05, 0.85)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_map = Control.new()
	_map.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map.draw.connect(_draw_map)
	_map.gui_input.connect(_on_input)
	add_child(_map)
	_info = UIStyle.label("", 18, UIStyle.TEXT)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART   # v4.4: wraps short of the close button (phones in portrait)
	_info.anchor_right = 1.0
	_info.offset_left = 92.0
	_info.offset_top = 16.0
	_info.offset_right = -CLOSE_W - 28.0
	add_child(_info)
	var close := UIStyle.style_button(Button.new(), UIStyle.ACCENT)
	close.text = "닫기 M"
	close.focus_mode = Control.FOCUS_NONE
	close.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	close.offset_left = -CLOSE_W - 14.0
	close.offset_right = -14.0
	close.offset_top = 14.0
	close.pressed.connect(toggle)   # touch screens have no M key (spec v1 §4.9)
	add_child(close)
	Events.open_map.connect(toggle)

func toggle() -> void:
	if world == null or (world.has_method("in_cave") and world.in_cave()):
		Events.notify("동굴 안에서는 지도를 사용할 수 없습니다.")
		return
	visible = not visible
	world.ui_open = visible
	if visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_tex = load(map_path())
		_info.text = legend_text(world)
		if _icon == null:
			_icon = PlanetIcon.make(world.planet_id, 64.0)
			_icon.position = Vector2(18, 10)
			_icon.size = Vector2(64, 64)
			add_child(_icon)
		_map.queue_redraw()

## The baked map of the world's region (v4 §7: <planet>__<region>_map.png outside "main").
func map_path() -> String:
	return "res://assets/terrain/%s_map.png" % Regions.stem(world.planet_id, Regions.region_of(world))

## The map's heading and legend; the temple is "?" until an obelisk is read (v3.1 review).
## Regions have no cave: their legend shows the speciality instead.
static func legend_text(w: Node) -> String:
	var rid := Regions.region_of(w)
	var cave := "● 보라 동굴" if w.temple_revealed() else "신전 입구: ? (오벨리스크 해독)"
	if not w.layout.get("cave", {}).has("entrance") and rid != "main":
		cave = "● 금색 지역 특산물"
	return "%s 전체 지도 — 클릭: 웨이포인트 설정 · M/Esc: 닫기\n● 흰색 탐사정  %s  ● 청록 건널목  ● 주황 위험 구역  ● 분홍 웨이포인트" % [Regions.full_name(w.planet_id, rid), cave]

## The cave's name on the map, or "?" while an obelisk still hides the temple.
static func cave_label(w: Node) -> String:
	return Planets.get_planet(w.planet_id)["cave_name"] if w.temple_revealed() else "?"

func _unhandled_input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("map") or event.is_action_pressed("pause")):
		toggle()
		get_viewport().set_input_as_handled()

## The map square: centred, below the legend (v4.4: the legend may wrap to more lines on a narrow screen).
func _rect() -> Rect2:
	var vs := _map.size
	var top := maxf(80.0, _info.position.y + _info.get_combined_minimum_size().y + 12.0)
	var s := minf(minf(vs.x, vs.y) - 110.0, vs.x - 40.0)
	s = minf(s, vs.y - top - 16.0)
	var y := maxf(top, (vs.y - s) * 0.5 + 25.0)
	return Rect2((vs.x - s) * 0.5, y, s, s)

func _to_screen(x: float, z: float) -> Vector2:
	var r := _rect()
	return r.position + Vector2((x + HeightField.HALF) / HeightField.SIZE, (z + HeightField.HALF) / HeightField.SIZE) * r.size

func _draw_map() -> void:
	if world == null or _tex == null:
		return
	var r := _rect()
	_map.draw_texture_rect(_tex, r, false)
	_map.draw_rect(r, Color(0.22, 0.88, 0.97, 0.6), false, 2.0)
	var font := _map.get_theme_default_font()
	var lay: Dictionary = world.layout
	for z in lay.get("hazard_zones", []):
		var c := _to_screen(z["c"][0], z["c"][1])
		_map.draw_circle(c, maxf(4.0, float(z["r"]) / HeightField.SIZE * r.size.x), Color(1, 0.5, 0.2, 0.3))
		_map.draw_string(font, c + Vector2(-20, 4), Hazards.by_id(z["type"]).get("name", z["type"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 0.8, 0.6))
	for c in lay["river"]["crossings"]:
		_map.draw_circle(_to_screen(c[0], c[1]), 5.0, Color("#5eead4"))
	if lay["cave"].has("entrance") and world.temple_revealed():
		var cp := _to_screen(lay["cave"]["entrance"][0], lay["cave"]["entrance"][1])
		_map.draw_circle(cp, 7.0, Color("#a78bfa"))
		_map.draw_string(font, cp + Vector2(10, 4), cave_label(world), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("#ddd6fe"))
	var rl = world.get_node_or_null("RegionLog")
	if rl != null and rl.site != Vector3.ZERO:
		var sp2 := _to_screen(rl.site.x, rl.site.z)
		_map.draw_circle(sp2, 6.0, Color("#fbbf24"))
	var pod: Vector3 = world.pod_position()
	_map.draw_circle(_to_screen(pod.x, pod.z), 6.0, Color.WHITE)
	for c in world.creatures:
		if c.visible and not GameState.discovered.has(c.species["id"]) and c.global_position.distance_to(world.player.global_position) < 200.0:
			_map.draw_circle(_to_screen(c.global_position.x, c.global_position.z), 2.5, Color("#34d399"))
	if world.waypoint != null:
		_map.draw_circle(_to_screen(world.waypoint.x, world.waypoint.z), 6.0, Color("#fb7185"))
	var pp: Vector3 = world.player.global_position
	var sp := _to_screen(pp.x, pp.z)
	var f := Vector2(-sin(world.player.yaw), -cos(world.player.yaw))
	var side := Vector2(-f.y, f.x)
	_map.draw_colored_polygon(PackedVector2Array([sp + f * 12, sp - f * 7 + side * 7, sp - f * 7 - side * 7]), Color("#fef08a"))

func _on_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed:
		var r := _rect()
		if r.has_point(ev.position):
			var uv: Vector2 = (ev.position - r.position) / r.size
			var x := uv.x * HeightField.SIZE - HeightField.HALF
			var z := uv.y * HeightField.SIZE - HeightField.HALF
			if world.waypoint != null and Vector2(world.waypoint.x, world.waypoint.z).distance_to(Vector2(x, z)) < 25.0:
				world.waypoint = null
			else:
				world.waypoint = Vector3(x, world.hf.height_at(x, z), z)
			_map.queue_redraw()
