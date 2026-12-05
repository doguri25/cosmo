extends Control
## Horizontal heading strip. Shows N/E/S/W, degrees and markers (cave, pod, waypoint).

var world: Node = null
var glitch := false
var text_px := 16          # v4.5: the degree readout's size (the HUD keeps it at least 11 CSS px)
var _bg: StyleBox = null

## The smallest text the compass draws, in logical px.
func font_px() -> int:
	return text_px

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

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
	var span := 120.0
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
	draw_colored_polygon(PackedVector2Array([Vector2(w * 0.5 - 6, 0), Vector2(w * 0.5 + 6, 0), Vector2(w * 0.5, 9)]), UIStyle.HIGHLIGHT)
	draw_string(UIStyle.font("label"), Vector2(10, h * 0.7), "%03d°" % int(heading), HORIZONTAL_ALIGNMENT_LEFT, -1, text_px, UIStyle.MUTED)
