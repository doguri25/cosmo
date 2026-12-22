extends Control
## North-up radar: crop of the baked colour map around the player + markers.

## v4.8 P5: the radar is drawn this many times a second (it was drawn every frame, markers and all).
const RADAR_HZ := 20.0

var world: Node = null
var glitch := false
var range_m := 160.0
var text_px := 16          # v4.5: the cave notice's size (the HUD keeps it at least 11 CSS px)
var _tex: Texture2D = null
var _tex_planet := ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:
			Events.open_map.emit())

## How far the radar shows (m): range_m, wider with the AI radar (v4.6: by its level, bare when broken).
func radar_range() -> float:
	return range_m * GameState.gear("exp_radar")

var _since := 1.0   # since the last drawing

func _process(dt: float) -> void:
	_since += dt
	if _since >= 1.0 / RADAR_HZ - 0.001:
		_since = 0.0
		queue_redraw()

func _draw() -> void:
	var sz := size
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0.02, 0.05, 0.08, 1.0))
	if world == null or world.player == null:
		return
	var pid: String = GameState.current_planet
	if _tex_planet != pid:
		_tex = load("res://assets/terrain/%s_map.png" % pid)
		_tex_planet = pid
	var r := radar_range()
	var pp: Vector3 = world.player.global_position
	if world.has_method("in_cave") and world.in_cave():
		draw_multiline_string(UIStyle.font("body"), Vector2(12, sz.y * 0.45), "동굴 내부\n레이더 제한", HORIZONTAL_ALIGNMENT_LEFT, sz.x - 24, text_px, -1, UIStyle.MUTED)
		return
	if _tex:
		var px_per_m := _tex.get_width() / HeightField.SIZE
		var src := Rect2((pp.x - r + HeightField.HALF) * px_per_m, (pp.z - r + HeightField.HALF) * px_per_m, 2 * r * px_per_m, 2 * r * px_per_m)
		draw_texture_rect_region(_tex, Rect2(Vector2.ZERO, sz), src, Color(1, 1, 1, 0.85))
	var scale := sz.x / (2.0 * r)
	for m in world.radar_markers(r):
		var rel: Vector2 = (Vector2(m["x"], m["z"]) - Vector2(pp.x, pp.z)) * scale + sz * 0.5
		if glitch:
			rel += Vector2(randf_range(-12, 12), randf_range(-12, 12))
		if Rect2(Vector2.ZERO, sz).has_point(rel):
			draw_circle(rel, m.get("size", 3.0), m["color"])
	# player arrow
	var c := sz * 0.5
	var f := Vector2(-sin(world.player.yaw), -cos(world.player.yaw))
	var side := Vector2(-f.y, f.x)
	draw_colored_polygon(PackedVector2Array([c + f * 8, c - f * 5 + side * 5, c - f * 5 - side * 5]), Color.WHITE)
	if glitch:
		for i in 6:
			var y := randf() * sz.y
			draw_line(Vector2(0, y), Vector2(sz.x, y), Color(0.5, 1, 1, 0.25), 2.0)
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0.22, 0.88, 0.97, 0.5), false, 1.0)
