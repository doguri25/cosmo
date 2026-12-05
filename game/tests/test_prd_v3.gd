extends "res://tests/test_case.gd"
## v3 W1: leftover PRD items (v1 render scale) and the v2 deferred minors.

const Items = preload("res://data/items.gd")
const Planets = preload("res://data/planets.gd")

func _world(id: String, q: String) -> Node:
	GameState.reset()
	GameState.quality = q
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet(id)
	return w

func test_low_quality_render_scale() -> void:
	var lo = await _world("aether", "low")
	assert_true(is_equal_approx(lo.get_viewport().scaling_3d_scale, 0.75), "low quality renders 3D at 0.75x")
	lo.queue_free()
	await tree.process_frame
	var hi = await _world("aether", "high")
	assert_true(is_equal_approx(hi.get_viewport().scaling_3d_scale, 1.0), "high quality renders at 1x")
	hi.queue_free()
	await tree.process_frame

func test_hud_quest_text_throttled() -> void:
	var w = load("res://tests/fake_world.gd").new()
	tree.root.add_child(w)
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	hud.bind(w)
	for i in 30:
		hud._process(0.016)
	assert_true(w.quest_calls >= 1 and w.quest_calls <= 3, "quest text asked %d times in 0.48 s (4 Hz)" % w.quest_calls)
	var before: int = w.quest_calls
	Events.quest_changed.emit()
	hud._process(0.016)
	assert_true(w.quest_calls > before, "quest change refreshes at once")
	hud.queue_free()
	w.queue_free()

func test_zero_core_sector_gate_open() -> void:
	var only_gate := {"architect": Planets.ALL["architect"]}
	assert_true(Progression.gate_unlocked("boreas", only_gate), "a sector with no core worlds has its gate open")

func test_cave_message_without_gate() -> void:
	var CaveWorld = load("res://scripts/cave/cave_world.gd")
	var msg: String = CaveWorld.core_message(false, 3, 3, "")
	assert_false(msg.contains("노바 테라"), "no hub name for a sector without a gate: " + msg)
	assert_true(msg.contains("모두"), "says all cores are in")
	assert_true(CaveWorld.core_message(false, 3, 3, "아키텍트-0").contains("아키텍트-0"), "names the gate when there is one")

func test_slide_in_retrigger_keeps_rest() -> void:
	var c := Control.new()
	c.position = Vector2(100, 50)
	tree.root.add_child(c)
	UIStyle.slide_in(c)
	await tree.create_timer(0.1).timeout
	UIStyle.slide_in(c)
	await tree.create_timer(0.6).timeout
	assert_true(c.position.is_equal_approx(Vector2(100, 50)), "rests where it started: %s" % c.position)
	c.queue_free()

func test_tool_lights_free_without_attach() -> void:
	var t := ExplorerTools.new()
	var lights := [t.muzzle_light, t.impact_light, t.scan_light]
	t.free()
	for l in lights:
		assert_false(is_instance_valid(l), "unattached tool light freed with the tools")

# v4.5 §2: the menu buttons left the radar for the touch menu's drawer (desktop: the keys); the
# drawer keeps the 8 px spacing.
func test_radar_button_spacing_8() -> void:
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	assert_eq(hud.root.find_child("RadarPanel", true, false).find_children("*", "Button", true, false).size(), 0, "no buttons on the radar")
	var grids: Array = hud.menu_drawer.find_children("*", "GridContainer", true, false)
	assert_true(grids.size() > 0, "menu drawer grid")
	for g in grids:
		assert_true(g.get_theme_constant("h_separation") >= 8 and g.get_theme_constant("v_separation") >= 8, "button spacing >= 8")
	hud.queue_free()

func test_purchase_toast_shows_icon() -> void:
	var hud = load("res://scripts/ui/hud.gd").new()
	tree.root.add_child(hud)
	Events.notify_icon("구입: 내열 코팅", Items.icon_path("heat_coat"))
	await tree.process_frame
	var last: Node = hud.toast_box.get_child(hud.toast_box.get_child_count() - 1)
	var icons := last.find_children("*", "TextureRect", true, false).filter(func(t): return t.texture and t.texture.resource_path == Items.icon_path("heat_coat"))
	assert_eq(icons.size(), 1, "purchase toast shows the item icon")
	hud.queue_free()

func test_rim_and_pulse_off_at_low() -> void:
	var lo = await _world("aether", "low")
	var lit = lo.find_child("Lighting", true, false)
	assert_eq(lit.pulse_count(), 0, "no emissive pulse at low quality")
	var rims := 0
	for c in lo.creatures.slice(0, 5):
		for mi in c.find_children("*", "MeshInstance3D", true, false):
			for s in mi.mesh.get_surface_count():
				var m = mi.get_surface_override_material(s)
				if m and m.next_pass:
					rims += 1
	assert_eq(rims, 0, "no rim pass at low quality")
	lo.queue_free()
	await tree.process_frame

func test_icons_have_mipmaps() -> void:
	for f in DirAccess.get_files_at("res://assets/icons"):
		if f.ends_with(".png.import"):
			var txt := FileAccess.get_file_as_string("res://assets/icons/" + f)
			assert_true(txt.contains("mipmaps/generate=true"), f + " generates mipmaps")

## Web debug parameter terminal=<tab> (smoke test opens the academy): the world opens it once loaded.
func test_world_opens_requested_terminal_tab() -> void:
	var opened := []
	var cb := func(t): opened.append(t)
	Events.open_terminal.connect(cb)
	tree.set_meta("open_terminal", "academy")
	var w = await _world("novaterra", "high")
	Events.open_terminal.disconnect(cb)
	assert_eq(opened, ["academy"], "the requested tab opens after landing")
	assert_false(tree.has_meta("open_terminal"), "the request is used once")
	assert_eq(load("res://scripts/boot.gd").terminal_tab({"terminal": "academy"}), "academy", "known tab accepted")
	assert_eq(load("res://scripts/boot.gd").terminal_tab({"terminal": "bogus"}), "", "unknown tab ignored")
	w.queue_free()
	await tree.process_frame
