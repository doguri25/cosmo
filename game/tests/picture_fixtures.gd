extends RefCounted
## v4.5 tests and screenshots: placeholder pictures standing in for the illustrations
## (res://assets/illustrations/<id>.jpg + .json) until the real renders arrive. They are written to
## user:// — never to res:// — and Illustrations.override_dir points the game at them.
## ANCHORS is the plan's anchor table (Task A): the label points each picture has.

const Illustrations = preload("res://data/illustrations.gd")
const DIR := "user://v45_picture_fixtures/"

const ANCHORS := {
	"water_cycle": ["sea", "evaporation", "cloud", "rain", "river", "mountain"],
	"strata_fossils": ["layer_old", "layer_new", "fossil", "cliff"],
	"rocks_minerals": ["crystal", "sulfur", "basalt", "sandstone"],
	"food_chain": ["sun", "plant", "grazer", "hunter", "decomposer"],
	"animal_life_cycle": ["egg", "larva", "pupa", "adult"],
	"plant_growth": ["light", "water", "air", "soil", "leaf", "root"],
	"solar_system": ["star", "rocky_planet", "gas_giant", "orbit", "moon"],
	"day_night": ["sun", "day_side", "night_side", "axis"],
	"seasons": ["sun", "tilt", "summer_side", "winter_side", "orbit"],
	"shadow_sun": ["sun_high", "sun_low", "shadow_short", "shadow_long"],
	"light_reflection": ["light_source", "mirror", "ray_in", "ray_out", "moon"],
	"acid_base": ["acid", "neutral", "base", "litmus"],
	"camouflage": ["hidden_animal", "visible_animal", "background"],
	"fire_needs": ["fuel", "oxygen", "heat", "flame"],
	"breathing": ["nose", "lungs", "oxygen_in", "co2_out", "tank"],
	"habitats": ["desert_animal", "ice_animal", "water_animal", "fur", "fins"],
	"gravity": ["scale_light", "scale_heavy", "small_planet", "big_planet"],
	"atmosphere": ["air_layer", "planet", "space", "gas"],
	"radiation": ["star", "shield_rock", "explorer", "rays"],
	"states_of_matter": ["ice", "water", "vapor", "steam", "heat"],
	"tides": ["moon", "bulge", "low_tide", "high_tide"],
	"photosynthesis": ["sun", "leaf", "co2", "water", "oxygen", "sugar"],
	"classification": ["group_legs", "group_wings", "group_plants", "tree"],
	"volcanoes": ["magma", "vent", "lava", "ash", "crust"],
	"star_life": ["red_dwarf", "sun_like", "giant", "pulsar"],
	"planet_sky": ["moon_full", "moon_half", "moon_new", "sunlight"],
	"magnetism": ["compass", "field_lines", "aurora", "pole"],
	"sound": ["source", "waves", "ear", "no_air"],
	"weather": ["cloud", "wind", "rain", "sun"],
	"electricity": ["crystal", "spark", "charge"],
	"rocket": ["thrust", "exhaust", "gravity_pull"],
	"bioluminescence": ["glow_organ", "light", "deep_sea"],
	"ocean_life": ["gills", "buoyancy", "pressure", "deep_glow"],
	"earth_hazards": ["quake", "tsunami", "meteor"],
}

## Where the placeholder puts a picture's label points: a loose grid with a little jitter.
static func anchor_points(id: String) -> Dictionary:
	var keys: Array = ANCHORS[id]
	var cols := 2 if keys.size() <= 4 else 3
	var rows := ceili(keys.size() / float(cols))
	var out := {}
	for i in keys.size():
		var c := i % cols
		var r := i / cols
		var jx := (float(hash([id, i, "x"]) % 100) / 100.0 - 0.5) * 0.12
		var jy := (float(hash([id, i, "y"]) % 100) / 100.0 - 0.5) * 0.12
		out[keys[i]] = Vector2(clampf((c + 0.5) / cols + jx, 0.08, 0.92), clampf((r + 0.5) / rows + jy, 0.1, 0.9))
	return out

## Writes the placeholders (once) and points the game at them. Returns the directory.
static func install(dir: String = DIR) -> String:
	DirAccess.make_dir_recursive_absolute(dir)
	for id in ANCHORS:
		var jpg: String = dir + id + ".jpg"
		var pts := anchor_points(id)
		if not FileAccess.file_exists(jpg):
			_paint(id, pts).save_jpg(jpg, 0.8)
		var anchors := {}
		for k in pts:
			anchors[k] = [snappedf(pts[k].x, 0.001), snappedf(pts[k].y, 0.001)]
		var f := FileAccess.open(dir + String(id) + ".json", FileAccess.WRITE)
		f.store_string(JSON.stringify({"size": [1024, 640], "anchors": anchors}))
		f.close()
	Illustrations.override_dir = dir
	Illustrations.clear_cache()
	return dir

static func uninstall() -> void:
	Illustrations.override_dir = ""
	Illustrations.clear_cache()

## A wordless 1024×640 stand-in: a sky-to-ground gradient and a light disc under every label point.
static func _paint(id: String, pts: Dictionary) -> Image:
	var img := Image.create(1024, 640, false, Image.FORMAT_RGB8)
	var hue := float(hash(id) % 360) / 360.0
	for band in 40:
		var t := band / 39.0
		img.fill_rect(Rect2i(0, band * 16, 1024, 16), Color.from_hsv(hue, 0.45, lerpf(0.75, 0.3, t)))
	for k in pts:
		var p: Vector2 = pts[k] * Vector2(1024, 640)
		for ring in [[44, 0.55], [30, 0.8], [12, 0.95]]:
			var r: int = ring[0]
			for dy in range(-r, r + 1, 4):
				var w := int(sqrt(float(r * r - dy * dy)))
				img.fill_rect(Rect2i(int(p.x) - w, int(p.y) + dy, w * 2, 4), Color.from_hsv(fmod(hue + 0.5, 1.0), 0.35, ring[1]))
	return img
