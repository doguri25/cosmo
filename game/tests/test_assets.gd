extends "res://tests/test_case.gd"

const Species = preload("res://data/species.gd")

const PROPS := ["rock_a", "rock_b", "rock_c", "crystal_cluster", "alien_tree_jungle", "alien_tree_mushroom",
	"cactus_prism", "obsidian_pillar", "ice_spire", "ruin_arch", "bridge_architect", "stepping_stone",
	"geyser_vent", "fumarole", "core_altar", "monolith"]
const CAVE := ["cave_floor", "cave_ceiling", "cave_wall", "cave_pillar", "cave_stalactites", "cave_crystals"]
const THIRDPARTY := ["crew_lander", "cruiser_core", "colony_overview", "dome_hab", "cyl_hab", "radar_dome",
	"beacon", "rover_long", "astronaut_standing", "android", "quadcopter"]

static func tri_count(node: Node) -> int:
	var n := 0
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var arr: Array = node.mesh.surface_get_arrays(s)
			var idx = arr[Mesh.ARRAY_INDEX]
			n += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	for c in node.get_children():
		n += tri_count(c)
	return n

func _check(path: String, budget: int) -> void:
	var ps = load(path)
	assert_true(ps is PackedScene, "loads " + path)
	if ps is PackedScene:
		var inst: Node = ps.instantiate()
		var t := tri_count(inst)
		assert_true(t > 0, "has geometry " + path)
		assert_true(t <= budget, "%s triangles %d <= %d" % [path, t, budget])
		inst.free()

func test_models_load_and_fit_budget() -> void:
	for p in PROPS:
		_check("res://assets/models/props/%s.glb" % p, 6500 if p.begins_with("alien_tree") else 2500)   # v4.1 trees: branches and leaf cards
	for a in Species.ARCHETYPES:
		var giant := {"leviathan": 8000, "horizon_strider": 8000, "tide_chorister": 8000, "eye_cluster": 12000}
		# v4.2 §6.1: the detailed organic models are 3-8k triangles (each has a <= 1.5k far LOD,
		# test_creature_models_v42.gd); the v4 colossi keep their own budgets
		_check("res://assets/models/creatures/creature_%s.glb" % a, giant.get(a, 8000))
	for c in CAVE:
		_check("res://assets/models/cave/%s.glb" % c, 6000)
	for t in THIRDPARTY:
		_check("res://assets/thirdparty/%s.glb" % t, 80000)

func test_creatures_have_named_parts() -> void:
	for a in ["manta", "drake"]:
		var inst: Node = load("res://assets/models/creatures/creature_%s.glb" % a).instantiate()
		assert_true(inst.find_child("Wing_L", true, false) != null, a + " has Wing_L")
		assert_true(inst.find_child("Wing_R", true, false) != null, a + " has Wing_R")
		inst.free()

func test_thirdparty_licenses_listed() -> void:
	var txt := FileAccess.get_file_as_string("res://assets/thirdparty/LICENSES.md")
	for t in THIRDPARTY:
		assert_true(txt.contains(t + ".glb"), "license entry " + t)
	assert_true(txt.contains("CC0"), "CC0 stated")

func test_audio_files_load() -> void:
	for n in Audio.SFX:
		var s = load("res://assets/audio/%s.ogg" % n)
		assert_true(s is AudioStream, "sfx " + n)
	for id in ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect"]:
		var a = load("res://assets/audio/amb_%s.ogg" % id)
		assert_true(a is AudioStream, "ambience " + id)
	assert_true(load("res://assets/audio/music_intro.ogg") is AudioStream, "intro music")

## v3 §12 web size: mural textures are 512x256 (a 12 m x 6 m wall, ~43 px per metre).
func test_murals_web_size() -> void:
	for m in ["mural_seed", "mural_base6", "mural_starway", "mural_giants"]:
		var tex: Texture2D = load("res://assets/murals/%s.png" % m)
		assert_true(tex != null, m + " loads")
		if tex:
			assert_eq(Vector2i(tex.get_width(), tex.get_height()), Vector2i(512, 256), m + " is 512x256")
