extends Control
## Horizontal heading strip. Shows N/E/S/W, degrees and markers (cave, pod, waypoint).

var world: Node = null
var glitch := false
var text_px := 16          # v4.5: the degree readout's size (the HUD keeps it at least 11 CSS px)
var _bg: StyleBox = null
var goal := {}             # v4.8 U3: the mission's place (Objective), marked with its distance
const SPAN := 120.0        # degrees across the strip
const EDGE := 7.0          # px at each end that belong to the frame
const MARK := 8.0          # the goal's diamond, from its middle
const LETTERS := {0: "N", 90: "E", 180: "S", 270: "W"}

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
	var x := size.x * (0.5 + delta / SPAN)
	var left := _number_rect().end.x + 12.0   # the left end is the number's; a strip too short for both leaves the number out
	if left + MARK + 4.0 + _goal_w() + 7.0 > size.x * 0.5 - text_px * 0.6:
		left = EDGE + 10.0
	var right := size.x - EDGE - 10.0
	if x >= left and x <= right:
		return {"x": x, "side": 0}
	return {"x": left if delta < 0.0 else right, "side": -1 if delta < 0.0 else 1}

func goal_text() -> String:
	return Objective.distance_text(Objective.distance(goal, world.player.global_position))

func _goal_w() -> float:
	return UIStyle.font("heavy").get_string_size(goal_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, text_px).x

func _process(_dt: float) -> void:
	queue_redraw()

# ------------------------------------------------------------------ what stands where
## The heading in degrees at the left end ("359°": always the room of three digits).
func _number_rect() -> Rect2:
	var f := UIStyle.font("label")
	return Rect2(10.0, size.y * 0.7 - f.get_ascent(text_px), f.get_string_size("000°", HORIZONTAL_ALIGNMENT_LEFT, -1, text_px).x, f.get_height(text_px))

## Everything on the strip, so that nothing is drawn through anything else (v4.8): the number, the
## ticks and letters that touch neither it nor the frame, and the goal with its distance on a dark plate
## that keeps off the letter under the pointer where it can. {"number": Rect2 (empty: left out), "ticks": [Rect2],
## "letters": [[text, Rect2]], "goal": {"spot", "at", "plate": Rect2, "text": x}}
func layout(heading: float) -> Dictionary:
	var number := _number_rect()
	var room := Rect2(EDGE, 0.0, size.x - EDGE * 2.0, size.y)
	var letters: Array = []
	var ticks: Array = []
	var lf := UIStyle.font("display")
	for d in range(0, 360, 15):
		var delta := wrapf(d - heading, -180.0, 180.0)
		var x := size.x * (0.5 + delta / SPAN)
		var r := Rect2(x - 1.0, size.y * 0.22, 2.0, size.y * 0.24)
		if LETTERS.has(d):
			var w := lf.get_string_size(LETTERS[d], HORIZONTAL_ALIGNMENT_LEFT, -1, text_px + 4).x
			r = Rect2(x - w * 0.5, size.y * 0.72 - lf.get_ascent(text_px + 4), w, lf.get_height(text_px + 4))
		if r.position.x < room.position.x or r.end.x > room.end.x or _beside(r, number, 4.0):
			continue
		if LETTERS.has(d):
			letters.append([LETTERS[d], r])
		else:
			ticks.append(r)
	var out := {"number": number, "ticks": ticks, "letters": letters, "goal": {}}
	if goal.is_empty():
		return out
	var s := goal_spot()
	var at := Vector2(s["x"], size.y * 0.5)
	var tw := _goal_w()
	var pick := {}
	var best := INF
	for tx in [at.x + MARK + 4.0, at.x - MARK - 4.0 - tw]:   # the distance right of the mark, or left of it
		var plate := Rect2(minf(tx, at.x - MARK) - 3.0, 3.0, tw + MARK * 2.0 + 10.0, size.y - 6.0)
		var cost := 0.0
		if plate.position.x < room.position.x - 4.0 or plate.end.x > room.end.x + 4.0:
			cost += 100.0
		if _beside(plate, number, 0.0):
			cost += 2.0
		for l in letters:
			if _beside(l[1], plate, 0.0):
				cost += 10.0 if absf(l[1].get_center().x - size.x * 0.5) < size.x * 0.12 else 1.0   # (the one under the pointer counts most)
		if cost < best:
			best = cost
			pick = {"spot": s, "at": at, "plate": plate, "text": tx}
	out["goal"] = pick
	# what the plate would cut is left out whole
	out["letters"] = letters.filter(func(l): return not _beside(l[1], pick["plate"], 0.0))
	out["ticks"] = ticks.filter(func(t): return not _beside(t, pick["plate"], 0.0))
	if _beside(number, pick["plate"], 0.0):
		out["number"] = Rect2()
	return out

## Two pieces of the strip meet side by side (their heights do not matter on a strip this low).
static func _beside(a: Rect2, b: Rect2, gap: float) -> bool:
	return a.position.x < b.end.x + gap and b.position.x < a.end.x + gap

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
	var lay := layout(heading)
	for t in lay["ticks"]:
		draw_rect(t, Color(1, 1, 1, 0.4))
	for l in lay["letters"]:
		draw_string(UIStyle.font("display"), Vector2(l[1].position.x, h * 0.72), l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, text_px + 4, UIStyle.PRIMARY)
	for m in world.compass_markers():
		var delta := wrapf(m["bearing"] - heading, -180.0, 180.0)
		var x := w * 0.5 + delta / SPAN * w
		if absf(delta) <= SPAN * 0.5 and x > EDGE + 5.0 and x < w - EDGE - 5.0:
			draw_circle(Vector2(x, h * 0.84), 4.5, m["color"])
	if lay["number"].has_area():
		draw_string(UIStyle.font("label"), Vector2(10, h * 0.7), "%03d°" % int(fposmod(heading, 360.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, text_px, UIStyle.MUTED)
	if not lay["goal"].is_empty():
		_draw_goal(lay["goal"])
	draw_colored_polygon(PackedVector2Array([Vector2(w * 0.5 - 6, 0), Vector2(w * 0.5 + 6, 0), Vector2(w * 0.5, 9)]), UIStyle.HIGHLIGHT)

func _draw_goal(g: Dictionary) -> void:
	var c: Vector2 = g["at"]
	var side: int = g["spot"]["side"]
	var k := MARK
	var shape := PackedVector2Array([c + Vector2(0, -k), c + Vector2(k, 0), c + Vector2(0, k), c + Vector2(-k, 0)]) if side == 0 \
			else PackedVector2Array([c + Vector2(k * side, 0), c + Vector2(-k * 0.6 * side, -k), c + Vector2(-k * 0.6 * side, k)])
	var f := UIStyle.font("heavy")
	draw_rect(g["plate"], Color(UIStyle.BG, 0.85))
	draw_colored_polygon(shape, UIStyle.HIGHLIGHT)
	draw_string(f, Vector2(g["text"], (size.y - f.get_height(text_px)) * 0.5 + f.get_ascent(text_px)), goal_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, text_px, UIStyle.HIGHLIGHT)
