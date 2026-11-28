class_name StoryPortrait
extends Control
## A speaker's picture for the story dialogue and ending (spec v4 §9): the portrait PNG
## (res://assets/portraits/<role>.png / npc_<id>.png) in a framed square, or — while a portrait
## is not there — a coloured circle with the speaker's initials.

var has_texture := false
var mono := ""
var color := Color("#38e0f8")
var _tex: Texture2D = null

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func setup(info: Dictionary) -> void:
	mono = String(info.get("mono", String(info.get("name", "?")).left(1)))
	color = Color(String(info.get("color", "#38e0f8")))
	var p := String(info.get("portrait", ""))
	_tex = load(p) if p != "" and ResourceLoader.exists(p) else null
	has_texture = _tex != null
	queue_redraw()

func _draw() -> void:
	var side := minf(size.x, size.y)
	if side <= 2.0:
		return
	var c := size * 0.5
	if has_texture:
		var r := Rect2(c - Vector2(side, side) * 0.5, Vector2(side, side))
		draw_rect(r.grow(3.0), Color(color, 0.9))
		draw_texture_rect(_tex, r, false)
		draw_rect(r, Color(color.lightened(0.3), 0.6), false, 2.0)
		return
	var rad := side * 0.5 - 3.0
	draw_circle(c, rad, color.darkened(0.55))
	draw_circle(c, rad * 0.82, Color(color.darkened(0.3), 0.6))
	draw_arc(c, rad, 0.0, TAU, 64, color, 3.0, true)
	var f := UIStyle.font("heavy")
	var fs := int(rad * (0.95 if mono.length() <= 1 else (0.62 if mono.length() == 2 else 0.46)))
	var ts := f.get_string_size(mono, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	draw_string(f, c + Vector2(-ts.x * 0.5, fs * 0.36), mono, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
