extends Control
## Horizontal heading strip. Shows N/E/S/W, degrees and markers (cave, pod, waypoint).

var world: Node = null
var glitch := false
var text_px := 16          # v4.5: the degree readout's size (the HUD keeps it at least 11 CSS px)
var _bg: StyleBox = null
var goal := {}             # v4.8 U3: the mission's place (Objective), marked with its distance
const SPAN := 120.0        # degrees across the strip

## The smallest text the compass draws, in logical px.
func font_px() -> int:
	return text_px

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## The goal's place on the strip: {"x", "side": 0 on it, -1 / 1 past its left / right end (turn that way)}.
func goal_spot() -> Dictionary:
	var pp: Vector3 = world.player.global_position
	var g: Vector3 = goal["pos"]
	var delta := wrapf(rad_to_deg(atan2(g.x - pp.x, -(g.z - pp.z))) + rad_to_deg(world.player.yaw), -180.0, 180.0)
	if absf(delta) <= SPAN * 0.5 - 6.0:
		return {"x": size.x * (0.5 + delta / SPAN), "side": 0}
	return {"x": 14.0 if delta < 0.0 else size.x - 14.0, "side": -1 if delta < 0.0 else 1}

func goal_text() -> String:
	return Objective.distance_text(Objective.distance(goal, world.player.global_position))

func _draw_goal() -> void:
	var s := goal_spot()
	var c := Vector2(s["x"], size.y * 0.5)
	var k := 8.0
	var shape := PackedVector2Array([c + Vector2(0, -k), c + Vector2(k, 0), c + Vector2(0, k), c + Vector2(-k, 0)]) if s["side"] == 0 \
			else PackedVector2Array([c + Vector2(k * s["side"], 0), c + Vector2(-k * 0.6 * s["side"], -k), c + Vector2(-k * 0.6 * s["side"], k)])
	var f := UIStyle.font("heavy")
	var t := goal_text()
	var tw := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, text_px).x
	var tx := c.x + k + 4.0 if c.x + k + 8.0 + tw < size.x else c.x - k - 4.0 - tw
	draw_rect(Rect2(minf(tx, c.x - k) - 3.0, 3.0, tw + k * 2.0 + 10.0, size.y - 6.0), Color(UIStyle.BG, 0.85))   # over the letters
	draw_colored_polygon(shape, UIStyle.HIGHLIGHT)
	draw_string(f, Vector2(tx, (size.y - f.get_height(text_px)) * 0.5 + f.get_ascent(text_px)), t, HORIZONTAL_ALIGNMENT_LEFT, -1, text_px, UIStyle.HIGHLIGHT)

func _process(_dt: float) -> void:
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	if _bg == null:
		_bg = UIStyle.panel(0.6)
	draw_style_box(_bg, Rect2(Vector2.ZERO, size))
	if world == null or world.player == null:
		return
	var heading := fposmod(-rad_to_deg(world.player.yaw), 360.0)
	if glitch:
		heading += randf_range(-40, 40)
	var span := SPAN
	for d in range(0, 360, 15):
		var delta := wrapf(d - heading, -180.0, 180.0)
		if absf(delta) > span * 0.5:
			continue
		var x := w * 0.5 + delta / span * w
		var labels := {0: "N", 90: "E", 180: "S", 270: "W"}
		if labels.has(d):
			draw_string(UIStyle.font("display"), Vector2(x - text_px * 0.36, h * 0.72), labels[d], HORIZONTAL_ALIGNMENT_LEFT, -1, text_px + 4, UIStyle.PRIMARY)
		else:
			draw_line(Vector2(x, h * 0.22), Vector2(x, h * 0.46), Color(1, 1, 1, 0.4), 2.0)
	for m in world.compass_markers():
		var delta := wrapf(m["bearing"] - heading, -180.0, 180.0)
		if absf(delta) > span * 0.5:
			continue
		var x := w * 0.5 + delta / span * w
		draw_circle(Vector2(x, h * 0.84), 4.5, m["color"])
	if not goal.is_empty():
		_draw_goal()
	draw_colored_polygon(PackedVector2Array([Vector2(w * 0.5 - 6, 0), Vector2(w * 0.5 + 6, 0), Vector2(w * 0.5, 9)]), UIStyle.HIGHLIGHT)
	draw_string(UIStyle.font("label"), Vector2(10, h * 0.7), "%03d°" % int(heading), HORIZONTAL_ALIGNMENT_LEFT, -1, text_px, UIStyle.MUTED)
