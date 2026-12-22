extends "res://tests/test_case.gd"
## v4.5 §3, task A: the science illustrations rendered in Blender (tools/blender/gen_v45_illustrations.py
## with illustration_kit.py). One picture per id below, 1024 x 640 JPEG, with the label points beside it in
## <id>.json. The anchor keys are the fixed contract with the labels in data/illustrations.gd: every key is
## there, inside the frame (0.04..0.96) and apart from the others, so the labels have room. The pictures
## import as lossy WebP and stay inside the phone pack's 8 MB budget.

const Illustrations = preload("res://data/illustrations.gd")
## id -> its anchor keys (the plan's table, 2026-12-05-exolens-v4.5.md, task A).
const TABLE := {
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
const SIZE := Vector2i(1024, 640)
const EDGE := 0.04          # every label point is at least this far inside the frame (0..1)
const APART := 0.08         # two label points of one picture are at least this far apart (0..1 units)
const BUDGET := 8 * 1024 * 1024   # bytes: all the .jpg files, and all the imported textures, each total

func _jpg(id: String) -> String:
	return Illustrations.path(id)

func _json(id: String) -> Dictionary:
	var p := Illustrations.DIR + id + ".json"
	if not FileAccess.file_exists(p):
		return {}
	var j = JSON.parse_string(FileAccess.get_file_as_string(p))
	return j if j is Dictionary else {}

static func _file_size(p: String) -> int:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return n

func test_the_table_has_34_pictures() -> void:
	assert_eq(TABLE.size(), 34, "16 new elementary cards and 18 existing concept cards")
	for id in TABLE:
		assert_true(TABLE[id].size() >= 3 and TABLE[id].size() <= 6, id + ": 3 to 6 labels")

func test_every_picture_is_a_1024x640_jpeg() -> void:
	for id in TABLE:
		var p := _jpg(id)
		assert_true(FileAccess.file_exists(p), id + ".jpg exists")
		if not FileAccess.file_exists(p):
			continue
		var head := FileAccess.get_file_as_bytes(p).slice(0, 3)
		assert_eq(head, PackedByteArray([0xFF, 0xD8, 0xFF]), id + " is a JPEG file")
		var img := Image.load_from_file(ProjectSettings.globalize_path(p))
		assert_true(img != null and img.get_size() == SIZE, "%s is %s (got %s)" % [id, SIZE, img.get_size() if img else "nothing"])
		var tex := Illustrations.texture(id)
		assert_true(tex != null and Vector2i(tex.get_size()) == SIZE, id + ": the imported texture loads at 1024 x 640")

## The banners' and the gallery's small copy: its own 256 x 160 file (final review #2).
func test_every_picture_has_a_256x160_thumbnail_file() -> void:
	for id in TABLE:
		var p := "res://assets/illustrations/thumbs/%s.jpg" % id
		assert_true(ResourceLoader.exists(p), id + ": thumbs/" + id + ".jpg")
		if not ResourceLoader.exists(p):
			continue
		var t := load(p) as Texture2D
		assert_true(t != null and Vector2i(t.get_size()) == Vector2i(256, 160), id + ": 256 x 160")

func test_every_anchor_key_is_inside_the_frame_and_apart() -> void:
	for id in TABLE:
		var j := _json(id)
		assert_false(j.is_empty(), id + ".json exists and parses")
		if j.is_empty():
			continue
		# JSON numbers parse as floats: compare as a Vector2i
		var sz: Array = j.get("size", [])
		assert_eq(Vector2i(int(sz[0]), int(sz[1])) if sz.size() == 2 else Vector2i.ZERO, Vector2i(1024, 640),
				id + ": the size the points were made for")
		var raw: Dictionary = j.get("anchors", {})
		var keys: Array = raw.keys()
		keys.sort()
		var want: Array = TABLE[id].duplicate()
		want.sort()
		assert_eq(keys, want, id + ": exactly the contract's anchor keys")
		var a := Illustrations.anchors(id)
		for k in TABLE[id]:
			if not a.has(k):
				continue
			var v: Vector2 = a[k]
			assert_true(v.x >= EDGE and v.x <= 1.0 - EDGE and v.y >= EDGE and v.y <= 1.0 - EDGE,
				"%s.%s at %s is inside %.2f..%.2f" % [id, k, v, EDGE, 1.0 - EDGE])
		var ks: Array = TABLE[id]
		for i in ks.size():
			for m in range(i + 1, ks.size()):
				if a.has(ks[i]) and a.has(ks[m]):
					var d: float = (a[ks[i]] as Vector2).distance_to(a[ks[m]])
					assert_true(d >= APART, "%s: %s and %s are %.3f apart (>= %.2f)" % [id, ks[i], ks[m], d, APART])

func test_pictures_import_as_lossy_webp() -> void:
	for id in TABLE:
		var p := _jpg(id) + ".import"
		assert_true(FileAccess.file_exists(p), id + ".jpg.import exists")
		if not FileAccess.file_exists(p):
			continue
		var text := FileAccess.get_file_as_string(p)
		assert_true(text.contains("\ncompress/mode=1\n"), id + ": lossy compression (compress/mode=1)")
		var q := -1.0
		for line in text.split("\n"):
			if line.begins_with("compress/lossy_quality="):
				q = float(line.get_slice("=", 1))
		assert_true(q >= 0.7 and q <= 0.9, "%s: lossy quality about 0.8 (got %s)" % [id, q])

func test_pictures_fit_the_8_mb_budget() -> void:
	var jpg := 0
	var imported := 0
	for id in TABLE:
		jpg += maxi(_file_size(_jpg(id)), 0)
		var imp := FileAccess.get_file_as_string(_jpg(id) + ".import")
		for line in imp.split("\n"):
			if line.begins_with("path=\"res://.godot/imported/"):
				imported += maxi(_file_size(line.get_slice("\"", 1)), 0)
	print("  illustrations: jpg %.2f MB, imported %.2f MB (budget 8 MB each)" % [jpg / 1048576.0, imported / 1048576.0])
	assert_true(jpg > 0 and jpg <= BUDGET, "the .jpg files total %d bytes (<= 8 MB)" % jpg)
	assert_true(imported > 0 and imported <= BUDGET, "the imported textures total %d bytes (<= 8 MB)" % imported)
