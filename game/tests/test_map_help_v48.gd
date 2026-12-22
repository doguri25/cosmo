extends "res://tests/test_case.gd"
## v4.8 U6: the map is a screen of its own — the title, the legend and the buttons outside it, names
## that cover nothing, a zoom and a way to take the mark back; the help shows what this player uses:
## a drawing of the touch controls, or the keys in three groups.

const P = preload("res://tests/ui_probe.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const Hazards = preload("res://data/hazards.gd")
const LAPTOP := 9

class Flat extends RefCounted:
	func height_at(_x: float, _z: float) -> float:
		return 0.0

## A landed world with a map: a pod, a cave, crossings and crowded hazard zones.
class MapWorld extends "res://tests/stub_ui_world.gd":
	var planet_id := "pyro"
	var region_id := "main"
	var hf := Flat.new()
	var creatures := []
	var interactables := []
	var temple := true
	var pod := Vector3(20, 0, 30)
	var layout := {
		"cave": {"entrance": [60.0, 40.0]}, "river": {"crossings": [[-120.0, 80.0], [200.0, -40.0]]},
		"hazard_zones": [{"c": [30.0, 10.0], "r": 60.0, "type": "volcanic_bombs"}, {"c": [-300.0, 220.0], "r": 90.0, "type": "volcanic_bombs"},
			{"c": [50.0, 70.0], "r": 40.0, "type": "fumarole"}, {"c": [760.0, 10.0], "r": 40.0, "type": "acid_rain"}],
	}
	func temple_revealed() -> bool:
		return temple
	func pod_position() -> Vector3:
		return pod
	func cave_position() -> Vector3:
		return Vector3(60, 0, 40)

var _vp: SubViewport

func before_each(_t) -> void:
	GameState.reset()

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	GameState.reset()

func _map(d: Array) -> Array:
	if is_instance_valid(_vp):
		_vp.free()
	_vp = P.screen(tree, d)
	var w := MapWorld.new()
	w.goal = {"name": "동굴", "pos": Vector3(60, 0, 40)}
	_vp.add_child(w)
	var m := WorldMap.new()
	m.world = w
	w.add_child(m)
	await P.frames(tree)
	m.toggle()
	await P.frames(tree)
	return [m, w]

func _click(m: WorldMap, at: Vector2, by := Vector2.ZERO) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at if down else at + by
		m._on_input(e)
		if down and by != Vector2.ZERO:
			for i in 10:
				var mv := InputEventMouseMotion.new()
				mv.relative = by / 10.0
				mv.position = at + by * (i + 1) / 10.0
				m._on_input(mv)

func _help(d: Array) -> HelpPanel:
	if is_instance_valid(_vp):
		_vp.free()
	_vp = P.screen(tree, d)
	var h := HelpPanel.new()
	_vp.add_child(h)
	h.open()
	await P.frames(tree, 4)
	return h

# ------------------------------------------------------------------ the map
func test_the_map_covers_the_game() -> void:
	var m: WorldMap = (await _map(P.DEVICES[LAPTOP]))[0]
	assert_eq(m._bg.color.a, 1.0, "nothing of the game shows through")
	assert_eq(m._bg.get_global_rect(), _vp.get_visible_rect(), "on the whole screen")

func test_title_legend_and_buttons_stand_outside_the_map() -> void:
	for large in [false, true]:
		for d in P.DEVICES:
			P.on(d)
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			var m: WorldMap = (await _map(d))[0]
			var tag := "%s%s" % [d[0], ", large words" if large else ""]
			var map := m._map.get_global_rect()
			var screen := _vp.get_visible_rect()
			assert_true(screen.encloses(map), "%s: the map on the screen (%s)" % [tag, map])
			assert_near(map.size.x, map.size.y, 1.0, tag + ": a square")
			assert_true(map.size.x >= minf(screen.size.x, screen.size.y) * (0.55 if large else 0.6), "%s: a large one (%.0f of %s)" % [tag, map.size.x, screen.size])
			for c in [m._info, m._legend, m._hint, m.zoom_button, m.clear_button, m.close_button]:
				var r: Rect2 = c.get_global_rect()
				assert_false(map.intersects(r), "%s: %s outside the map (%s, map %s)" % [tag, c.name, r, map])
			var leaves: Array = m._page.find_children("*", "Label", true, false) + m._page.find_children("*", "Button", true, false)
			assert_eq(P.overlaps(leaves), [], tag + ": nothing covers anything")
			assert_eq(P.cut_texts(m, _vp), [], tag + ": no word cut")
			assert_eq(P.bad_buttons(m, _vp), [], tag + ": buttons for a finger")
			assert_eq(P.low_contrast(m), [], tag + ": readable")
			if d[3]:
				assert_eq(P.small_texts(m, _vp, 13.0), [], tag + ": words of 13 CSS px or more")
			if not large:
				assert_true(screen.encloses(m._legend.get_global_rect()), "%s: the whole legend at once (%s)" % [tag, m._legend.get_global_rect()])
	UIStyle.text_scale = 1.0

func test_names_on_the_map_never_overlap() -> void:
	for d in P.DEVICES:
		for zoom in [false, true]:
			var got := await _map(d)
			var m: WorldMap = got[0]
			got[1].waypoint = Vector3(40, 0, 30)
			m.set_zoom(zoom)
			var tag := "%s%s" % [d[0], ", zoomed" if zoom else ""]
			m._map.queue_redraw()
			await P.frames(tree)
			if m._labels.is_empty():   # (no drawing without a renderer: place them as the drawing does)
				m._place_names()
			var names := m._labels.map(func(l): return l[0])
			assert_true(names.size() >= 4, "%s: the places are named (%s)" % [tag, str(names)])
			for i in m._labels.size():
				var a: Rect2 = m._labels[i][1]
				assert_true(m._rect().encloses(a), "%s: '%s' on the map" % [tag, names[i]])
				for j in range(i + 1, m._labels.size()):
					assert_false(a.intersects(m._labels[j][1]), "%s: '%s' over '%s'" % [tag, names[i], names[j]])

func test_two_zones_of_a_kind_have_one_name_on_the_whole_map() -> void:
	var m: WorldMap = (await _map(P.DEVICES[LAPTOP]))[0]
	m._place_names()
	var bomb: String = Hazards.by_id("volcanic_bombs")["name"]
	assert_eq(m._labels.filter(func(l): return l[0] == bomb).size(), 1, "one %s" % bomb)

func test_a_tap_puts_a_mark_and_the_button_takes_it_away() -> void:
	var got := await _map(P.DEVICES[0])
	var m: WorldMap = got[0]
	var w = got[1]
	assert_true(m._hint.text.contains("톡 눌러 표시 놓기"), "touch: what a tap does (%s)" % m._hint.text)
	assert_true(m.clear_button.disabled, "nothing to clear yet")
	var at := m._map.size * Vector2(0.75, 0.25)
	_click(m, at)
	assert_true(w.waypoint != null and Vector2(w.waypoint.x, w.waypoint.z).distance_to(Vector2(384, -384)) < 2.0, "the mark is where the finger was (%s)" % str(w.waypoint))
	assert_eq(m.clear_button.text, "표시 지우기", "the button")
	assert_false(m.clear_button.disabled, "works now")
	m.clear_button.pressed.emit()
	assert_true(w.waypoint == null, "and takes it away")
	_click(m, at)
	_click(m, at + Vector2(10, 6))
	assert_true(w.waypoint == null, "a tap on the mark takes it away too")

func test_the_zoom_doubles_the_map_and_a_drag_moves_it() -> void:
	var got := await _map(P.DEVICES[0])
	var m: WorldMap = got[0]
	var w = got[1]
	w.player.position = Vector3(300, 0, 300)
	assert_eq(m.zoom_button.text, "2배 확대", "the button says what it does")
	var a := m._to_screen(300, 300).distance_to(m._to_screen(400, 300))
	m.zoom_button.pressed.emit()
	assert_near(m._to_screen(300, 300).distance_to(m._to_screen(400, 300)), a * 2.0, 0.5, "twice as large")
	assert_true(m._to_screen(300, 300).distance_to(m._map.size * 0.5) < 1.0, "around the player")
	assert_eq(m.zoom_button.text, "전체 보기", "and back")
	var before := m._to_screen(300, 300)
	_click(m, m._map.size * 0.5, Vector2(80, 0))
	assert_near(m._to_screen(300, 300).x - before.x, 80.0, 1.0, "the map follows the finger")
	assert_true(w.waypoint == null, "a drag puts no mark")
	_click(m, m._map.size * 0.5, Vector2(4000, 4000))
	assert_eq(m._view.position, Vector2.ZERO, "and stops at the edge")
	_click(m, m._map.size * 0.5)
	assert_near(w.waypoint.x, -HeightField.SIZE * 0.25, 2.0, "a tap on the zoomed map hits the right place")
	m.zoom_button.pressed.emit()
	assert_eq(m._view, Rect2(0, 0, 1, 1), "the whole map again")

func test_the_map_names_keys_only_on_a_computer() -> void:
	var m: WorldMap = (await _map(P.DEVICES[1]))[0]
	assert_true(RegEx.create_from_string("Esc|닫기 M|M/|클릭").search(P.texts(m)) == null, "touch: %s" % P.texts(m))
	m = (await _map(P.DEVICES[LAPTOP]))[0]
	assert_true(P.texts(m).contains("Esc 닫기") and P.texts(m).contains("클릭해서 표시 놓기"), "a computer: %s" % P.texts(m))
	assert_true(m.is_ancestor_of(_vp.gui_get_focus_owner()), "and the buttons take the arrow keys")
	P.key(_vp, KEY_ENTER)
	assert_true(m.zoomed, "Enter presses")
	P.key(_vp, KEY_ESCAPE)
	assert_false(m.visible, "Esc closes")

func test_the_map_takes_the_new_shape_of_the_screen() -> void:
	var m: WorldMap = (await _map(P.DEVICES[0]))[0]
	m.set_zoom(true)
	for d in [P.DEVICES[1], P.DEVICES[6], P.DEVICES[7]]:
		P.on(d)
		_vp.size = Vector2i(P.logical(d))
		await P.frames(tree)
		assert_true(_vp.get_visible_rect().encloses(m._map.get_global_rect()), "%s: the map on the screen" % d[0])
		assert_true(m.zoomed and m.zoom_button.text == "전체 보기", "%s: still zoomed" % d[0])
		assert_eq(P.bad_buttons(m, _vp), [], "%s: buttons on the screen" % d[0])

# ------------------------------------------------------------------ the help
func test_a_touch_screen_gets_a_drawing_and_no_keys() -> void:
	for d in P.DEVICES:
		if not d[3]:
			continue
		var h := await _help(d)
		var words := P.texts(h, false)
		assert_true(h._panel.find_child("TouchPicture", true, false) != null, "%s: the drawing" % d[0])
		for w in ["걷기", "둘러보기", "사용", "상호", "점프", "장비", "메뉴"]:
			assert_true(words.contains(w), "%s: explains %s" % [d[0], w])
		var hit := RegEx.create_from_string("WASD|Shift|Space|Esc|Tab|마우스|클릭|(?<![A-Za-z])[A-Z](?![A-Za-z])").search(words)
		assert_true(hit == null, "%s: no key: %s" % [d[0], hit.get_string() if hit else ""])
		var pic: Control = h._picture
		assert_true(pic.size.x * P.css(d) >= 220.0, "%s: large enough to see (%.0f CSS px)" % [d[0], pic.size.x * P.css(d)])
		assert_true(h._scroll.get_global_rect().encloses(pic.get_global_rect()), "%s: the whole drawing at once (%s in %s)" % [d[0], pic.get_global_rect(), h._scroll.get_global_rect()])

func test_a_computer_gets_its_keys_in_three_groups() -> void:
	var h := await _help(P.DEVICES[LAPTOP])
	assert_true(h._panel.find_child("TouchPicture", true, false) == null, "no drawing of a phone")
	var cards := h._body.get_children()
	assert_eq(cards.size(), 3, "three groups")
	assert_eq(cards.map(func(c): return P.texts(c).get_slice("\n", 0)), ["이동", "장비", "메뉴"], "by what they are for")
	for pair in [[0, "WASD"], [0, "점프"], [1, "스캐너"], [1, "E"], [2, "지도"], [2, "O"]]:
		assert_true(P.texts(cards[pair[0]]).contains(pair[1]), "%s in group %d" % [pair[1], pair[0]])
	assert_true(h._panel.size.y <= 720.0 - 24.0 + 1.0 and h._scroll.get_v_scroll_bar().max_value <= h._scroll.size.y + 1.0, "all of it at once on a laptop (%.0f of %.0f)" % [h._scroll.get_v_scroll_bar().max_value, h._scroll.size.y])

func test_the_help_fits_every_device() -> void:
	for large in [false, true]:
		for d in P.DEVICES:
			P.on(d)
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			var h := await _help(d)
			var tag := "%s%s" % [d[0], ", large words" if large else ""]
			assert_true(_vp.get_visible_rect().encloses(h._panel.get_global_rect()), "%s: on the screen (%s)" % [tag, h._panel.get_global_rect()])
			assert_eq(P.cut_texts(h, _vp), [], tag + ": no word cut")
			assert_eq(P.bad_buttons(h, _vp), [], tag + ": the way out for a finger")
			assert_eq(P.low_contrast(h), [], tag + ": readable")
			if d[3]:
				assert_eq(P.small_texts(h, _vp, 13.0), [], tag + ": words of 13 CSS px or more")
	UIStyle.text_scale = 1.0
