extends "res://tests/test_case.gd"
## v4 §8: planet icons (256²) and region thumbnails (128²), shown on the title start cards, the
## terminal warp and planet tabs, the warp route card and the world map heading; a coloured
## circle stands in for a missing file.

const Planets = preload("res://data/planets.gd")
const Regions = preload("res://data/regions.gd")
const LYRA := ["thalassia", "meteora", "nyx"]

func _icons_in(n: Node) -> Array:
	return n.find_children("PlanetIcon*", "Control", true, false)

func test_icon_files_for_every_planet_and_region() -> void:
	for pid in Planets.ALL.keys() + LYRA:
		var path := PlanetIcon.path(pid)
		assert_true(ResourceLoader.exists(path), "icon of " + pid)
		if ResourceLoader.exists(path):
			var tex: Texture2D = load(path)
			assert_eq(Vector2i(tex.get_width(), tex.get_height()), Vector2i(256, 256), "256x256 " + pid)
			var img := tex.get_image()
			assert_true(img.detect_alpha() != Image.ALPHA_NONE, "transparent around the planet: " + pid)
	assert_eq(Planets.icon_path("aether"), "res://assets/icons/planets/aether.png", "planets.gd icon path")
	for pid in Regions.REGIONS:
		for r in Regions.REGIONS[pid]:
			var stem := Regions.stem(pid, r["id"])
			if not FileAccess.file_exists("res://assets/terrain/%s_map.png" % stem):
				continue   # a Lyra main map comes with its planet (re-run the tool then)
			var path := PlanetIcon.path(pid, r["id"])
			assert_true(ResourceLoader.exists(path), "thumbnail of %s:%s" % [pid, r["id"]])
			if ResourceLoader.exists(path):
				var tex: Texture2D = load(path)
				assert_eq(Vector2i(tex.get_width(), tex.get_height()), Vector2i(128, 128), "128x128 %s:%s" % [pid, r["id"]])

func test_icons_differ_between_planets() -> void:
	var seen := {}
	for pid in Planets.ALL:
		var img: Image = load(PlanetIcon.path(pid)).get_image()
		img.convert(Image.FORMAT_RGBA8)
		var c := img.get_pixel(128, 128)
		var key := "%d,%d,%d" % [int(c.r * 20), int(c.g * 20), int(c.b * 20)]
		seen[pid] = c
	var same := 0
	var ids := seen.keys()
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			var a: Color = seen[ids[i]]
			var b: Color = seen[ids[j]]
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.02:
				same += 1
	assert_true(same <= 1, "planet icons look different (%d look-alike pairs)" % same)

func test_fallback_circle_for_a_missing_icon() -> void:
	var real := PlanetIcon.make("aether", 64.0)
	assert_true(real is TextureRect and real.texture != null, "a real icon is a picture")
	var missing := PlanetIcon.make("nowhere", 64.0)
	assert_true(missing is PlanetIcon.Fallback, "a missing icon is a coloured circle")
	assert_eq(missing.custom_minimum_size, Vector2(64, 64), "of the asked size")
	assert_true(PlanetIcon.make("aether", 48.0, "nowhere") is TextureRect, "a missing thumbnail falls back to the planet icon")
	var c := PlanetIcon.fallback_color("aether")
	assert_true(c.is_equal_approx(Color("#2f5a52").lerp(Color("#55707a"), 0.3)), "fallback colour from the planet's ground")
	assert_true(PlanetIcon.fallback_color("thalassia").is_equal_approx(Color("#4f8f6a")) or Planets.ALL.has("thalassia"), "Lyra colours from the v4 plan")
	tree.root.add_child(missing)
	await tree.process_frame
	missing.queue_free()
	real.free()

func test_title_cards_show_icons() -> void:
	GameState.reset()
	var t = load("res://scenes/title.tscn").instantiate()
	t.standalone = true
	tree.root.add_child(t)
	await tree.process_frame
	for pid in t.planet_buttons:
		var icons := _icons_in(t.planet_buttons[pid])
		assert_eq(icons.size(), 1, "start card of %s has its icon" % pid)
		if not icons.is_empty():
			assert_eq(icons[0].get_meta("planet"), pid, "the right icon on " + pid)
	t.queue_free()
	await tree.process_frame

class PodWorld extends Node:
	var ui_open := false
	var player = null
	func near_pod() -> bool:
		return true
	func request_warp(_pid: String, _rid: String = "main") -> void:
		pass
	func in_cave() -> bool:
		return false

func test_terminal_warp_and_planet_tabs_show_icons() -> void:
	GameState.reset()
	var fw := PodWorld.new()
	tree.root.add_child(fw)
	var term = load("res://scripts/ui/terminal.gd").new()
	term.world = fw
	tree.root.add_child(term)
	await tree.process_frame
	term.open("warp")
	var shown := {}
	for ic in _icons_in(term):
		shown[ic.get_meta("planet")] = true
	for pid in Planets.ORDER:
		assert_true(shown.has(pid), "warp tab shows the icon of " + pid)
	term.open("planet")
	var icons := _icons_in(term)
	assert_true(icons.any(func(ic): return ic.get_meta("planet") == "novaterra" and ic.get_meta("region") == ""), "planet tab heading icon")
	assert_true(icons.any(func(ic): return ic.get_meta("region") == "outskirts"), "planet tab region thumbnails")
	term.queue_free()
	fw.queue_free()
	await tree.process_frame

func test_warp_route_card_and_map_heading_show_icons() -> void:
	expect_error("material_get_instance_shader_parameters")
	GameState.reset()
	tree.set_meta("warp_target", "verdant")
	tree.set_meta("warp_region", "main")
	var warp = load("res://scripts/warp.gd").new()
	warp.change_scene = false
	tree.root.add_child(warp)
	await tree.process_frame
	var icons := _icons_in(warp.ui)
	assert_true(icons.any(func(ic): return ic.get_meta("planet") == "verdant"), "the route card shows the destination icon")
	warp.queue_free()
	await tree.process_frame
	tree.remove_meta("warp_region")
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro", "caldera")
	var m = load("res://scripts/ui/world_map.gd").new()
	m.world = w
	tree.root.add_child(m)
	await tree.process_frame
	m.toggle()
	var mi := _icons_in(m)
	assert_eq(mi.size(), 1, "the map heading has the planet icon")
	if not mi.is_empty():
		assert_eq(mi[0].get_meta("planet"), "pyro", "of this planet")
	m.toggle()
	m.queue_free()
	w.queue_free()
	await tree.process_frame
