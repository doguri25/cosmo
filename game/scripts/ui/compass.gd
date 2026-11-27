extends Control
## Horizontal heading strip. Shows N/E/S/W, degrees and markers (cave, pod, waypoint).

var world: Node = null
var glitch := false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(_dt: float) -> void:
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_style_box(UIStyle.panel(0.6), Rect2(Vector2.ZERO, size))
	if world == null or world.player == null:
		return
	var heading := fposmod(-rad_to_deg(world.player.yaw), 360.0)
	if glitch:
		heading += randf_range(-40, 40)
	var font := get_theme_default_font()
	var span := 120.0
	for d in range(0, 360, 15):
		var delta := wrapf(d - heading, -180.0, 180.0)
		if absf(delta) > span * 0.5:
			continue
		var x := w * 0.5 + delta / span * w
		var labels := {0: "N", 90: "E", 180: "S", 270: "W"}
		if labels.has(d):
			draw_string(font, Vector2(x - 5, h * 0.62), labels[d], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UIStyle.CYAN)
		else:
			draw_line(Vector2(x, h * 0.25), Vector2(x, h * 0.45), Color(1, 1, 1, 0.35), 1.0)
	for m in world.compass_markers():
		var delta := wrapf(m["bearing"] - heading, -180.0, 180.0)
		if absf(delta) > span * 0.5:
			continue
		var x := w * 0.5 + delta / span * w
		draw_circle(Vector2(x, h * 0.85), 3.5, m["color"])
	draw_line(Vector2(w * 0.5, 2), Vector2(w * 0.5, 8), Color.WHITE, 2.0)
	draw_string(font, Vector2(w - 44, h * 0.62), "%03d°" % int(heading), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UIStyle.MUTED)
