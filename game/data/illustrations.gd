extends RefCounted
## v4.5 §3: the science illustrations (spec 2026-12-05-exolens-v4.5-design.md).
## Each picture is a Blender render, res://assets/illustrations/<id>.jpg (1024×640), with
## res://assets/illustrations/<id>.json beside it: {"size": [w, h], "anchors": {key: [x, y]}}, the
## points the labels point at, 0..1 from the top-left. Words are never baked into a picture: the game
## draws the labels over it, in the words of the chosen level (ALL[id]["labels"][key][level]).
## Skeleton shared by the v4.5 tasks; the education task fills ALL, FOR_CONCEPT and FOR_NOTE.

const DIR := "res://assets/illustrations/"

## id -> {"title": String, "labels": {anchor key: {"elementary": String, "middle": String, "high": String}}}
const ALL := {}

## concept card id (data/education.gd CONCEPTS) -> illustration id
const FOR_CONCEPT := {}

## science note id (data/science_notes.gd) -> the concept card whose picture explains it (the HUD banner's "자세히")
const FOR_NOTE := {}

static var _textures := {}

## The illustration of a concept card, or "" when it has none.
static func for_concept(concept_id: String) -> String:
	return FOR_CONCEPT.get(concept_id, "")

## The concept card a science note opens with its "자세히", or "" when none fits.
static func concept_for_note(note_id: String) -> String:
	return FOR_NOTE.get(note_id, "")

static func path(id: String) -> String:
	return DIR + id + ".jpg"

## The picture (cached), or null when the file is missing.
static func texture(id: String) -> Texture2D:
	if id == "":
		return null
	if _textures.has(id):
		return _textures[id]
	var p := path(id)
	var t: Texture2D = null
	if ResourceLoader.exists(p):
		if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			t = ResourceLoader.load_threaded_get(p) as Texture2D
		else:
			t = load(p) as Texture2D
	if t != null:
		_textures[id] = t
	return t

## Starts loading a picture on a thread (a banner shows it soon); texture() picks it up.
static func warm(id: String) -> void:
	var p := path(id)
	if id != "" and not _textures.has(id) and ResourceLoader.exists(p) \
			and ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_request(p)

## The label points of a picture: {key: Vector2 (0..1)}.
static func anchors(id: String) -> Dictionary:
	var out := {}
	var p := DIR + id + ".json"
	if not FileAccess.file_exists(p):
		return out
	var j = JSON.parse_string(FileAccess.get_file_as_string(p))
	if j is Dictionary:
		for k in j.get("anchors", {}):
			var a = j["anchors"][k]
			out[k] = Vector2(float(a[0]), float(a[1]))
	return out

## A label's words at a level (elementary → middle → high fallback, then the key).
static func label(id: String, key: String, level: String) -> String:
	var l: Dictionary = ALL.get(id, {}).get("labels", {}).get(key, {})
	for lv in [level, "elementary", "middle", "high"]:
		if l.has(lv):
			return l[lv]
	return key
