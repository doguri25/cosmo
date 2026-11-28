class_name PlanetIcon
extends RefCounted
## Planet icons and region thumbnails (v4 §8), rendered offline by game/tools/planet_icons.gd:
## assets/icons/planets/<planet>.png (256²) and <planet>__<region>.png (128²). A missing file
## falls back to a circle in the planet's ground colour, so UI never shows an empty slot.

const Planets = preload("res://data/planets.gd")
const DIR := "res://assets/icons/planets/"
## Colours for worlds whose data is not in this build yet (the Lyra worlds, v4 plan table).
const FALLBACK := {"thalassia": "#4f8f6a", "meteora": "#776a60", "nyx": "#3d2346"}

## The planet icon, or a region's thumbnail when region is given.
static func path(pid: String, region: String = "") -> String:
	return Planets.icon_path(pid) if region == "" else DIR + "%s__%s.png" % [pid, region]

static func has_icon(pid: String, region: String = "") -> bool:
	return ResourceLoader.exists(path(pid, region))

## An icon control px wide: the picture, the planet icon for a missing region thumbnail, or a
## coloured circle (Fallback) when there is no picture at all.
static func make(pid: String, px: float, region: String = "") -> Control:
	var p := path(pid, region)
	if not ResourceLoader.exists(p) and region != "":
		p = path(pid)
	var c: Control
	if ResourceLoader.exists(p):
		c = UIStyle.icon(p, px)
	else:
		var f := Fallback.new()
		f.color = fallback_color(pid)
		f.custom_minimum_size = Vector2(px, px)
		c = f
	c.name = "PlanetIcon"
	c.set_meta("planet", pid)
	c.set_meta("region", region)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return c

static func fallback_color(pid: String) -> Color:
	if Planets.ALL.has(pid):
		var g: Dictionary = Planets.ALL[pid].get("ground", {})
		return Color(g.get("mid", "#64748b")).lerp(Color(g.get("high", "#94a3b8")), 0.3)
	return Color(FALLBACK.get(pid, "#64748b"))

## A lit disc with a rim of light: the stand-in for a missing icon.
class Fallback extends Control:
	var color := Color("#64748b")

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.42
		var c := size * 0.5
		draw_circle(c, r * 1.12, Color(color.lightened(0.5), 0.18))
		draw_circle(c, r, color.darkened(0.35))
		draw_circle(c - Vector2(r, r) * 0.18, r * 0.78, color)
		draw_circle(c - Vector2(r, r) * 0.32, r * 0.35, color.lightened(0.25))
		draw_arc(c, r, 0.0, TAU, 48, Color(color.lightened(0.6), 0.8), 2.0, true)
