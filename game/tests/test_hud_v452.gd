extends "res://tests/test_case.gd"
## v4.5.2 — the HUD's small problems the v4.5.1 review left (spec
## docs/superpowers/specs/2026-12-06-exolens-v4.5.2-design.md): D1 the portrait banner over the radar's
## info line, D2 the open menu drawer moving when a band or a card comes up, D4 menu items pressed by a
## thumb that came down on them to walk.

const HUDTest = preload("res://tests/test_hud_v45.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")

const LONG := "화산이 터지면 녹은 돌 덩어리가 하늘로 날아올랐다가 떨어집니다. 단단한 바위 뒤에 숨으면 안전합니다. 떨어진 돌은 한동안 뜨겁습니다. 식으면 검은 현무암이 됩니다."
const LONG_WARNING := "조기 경보 · 지면 융기·화산 가스·미진 — 분화 임박! 용암류 경로 밖 고지대나 동굴로"

func after_each(_t) -> void:
	UIStyle.css_override = 0.0

## The HUD of a landed explorer on the canvas of a css_w x css_h CSS px touch screen: [viewport, world, hud, touch, size].
func _touch_hud(s: Array) -> Array:
	var sz := HUDTest.logical(s[1], s[2])
	UIStyle.css_override = minf(s[1], s[2]) / 720.0
	var vp := SubViewport.new()
	vp.size = Vector2i(sz)
	tree.root.add_child(vp)
	var w = HUDTest.StubWorld.new()
	vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	var tc = TouchScript.new()
	tc.world = w
	w.add_child(tc)
	tc.visible = true
	hud.attach_touch(tc)
	await tree.process_frame
	hud.apply_layout(sz)
	for i in 8:
		hud._process(0.3)
	await tree.process_frame
	return [vp, w, hud, tc, sz]

func _frames(hud, n: int = 3) -> void:
	for i in n:
		hud._process(0.05)
		await tree.process_frame

func _done(vp: Node) -> void:
	vp.queue_free()
	await tree.process_frame

# D1: in portrait the note banner ran over the left of the radar's info line ("도감 · 코어 · CR"). In
# portrait the info line folds into three lines inside the radar column; the banner, folded and
# unfolded, leaves it in sight, with all three numbers showing (also at 99999 CR).
func test_portrait_info_line_stays_in_the_radar_column() -> void:
	var old_cr: int = GameState.credits
	GameState.credits = 99999
	for s in HUDTest.TOUCH_SCREENS:
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		var sz: Vector2 = got[4]
		var c: Label = hud.counters
		if hud._mode != "portrait":
			assert_false(c.text.contains("\n"), "%s (%s): one line" % [s[0], hud._mode])
			await _done(got[0])
			continue
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		hud.show_banner("화산탄", LONG, "", "")
		await _frames(hud)
		var lines := c.text.split("\n")
		assert_eq(lines.size(), 3, "%s: three lines (%s)" % [s[0], c.text])
		assert_true(lines[0].begins_with("도감") and lines[1].begins_with("코어") and lines[2].ends_with("CR"), "%s: 도감 / 코어 / CR (%s)" % [s[0], c.text])
		var info: Rect2 = hud._radar_info.get_global_rect()
		var col_x := minf(hud._radar.get_global_rect().position.x, hud.menu_button.get_global_rect().position.x)
		assert_true(info.position.x >= col_x - 0.5, "%s: inside the radar column (info at x %.0f, column at %.0f)" % [s[0], info.position.x, col_x])
		assert_true(Rect2(Vector2.ZERO, sz).encloses(info), "%s: on the canvas (%s)" % [s[0], info])
		assert_true(info.size.y >= c.get_combined_minimum_size().y - 0.5 and c.get_visible_line_count() == 3, "%s: all three lines show (%d)" % [s[0], c.get_visible_line_count()])
		for b in lines:
			assert_true(HUDScript._text_w(c, b) <= c.size.x + 0.5, "%s: \"%s\" fits (%.0f in %.0f)" % [s[0], b, HUDScript._text_w(c, b), c.size.x])
		for unfolded in [false, true]:
			if unfolded:
				hud._on_more()
				await _frames(hud)
			var b: Rect2 = hud.science_card.get_global_rect()
			assert_true(hud.science_card.is_visible_in_tree(), "%s: the banner shows" % s[0])
			assert_false(b.intersects(info), "%s%s: the banner leaves the info line in sight (%s vs %s)" % [s[0], ", unfolded" if unfolded else "", b, info])
			assert_false(info.intersects(hud.menu_button.get_global_rect()), "%s: the menu button under it (%s vs %s)" % [s[0], info, hud.menu_button.get_global_rect()])
		await _done(got[0])
	GameState.credits = old_cr

# D2: the menu drawer, open, moved by 44–46 px when a hazard band came up (it was placed again every
# frame). Opened on a quiet moment, it stays where it opened through a band (also a long one), a note
# banner and notices, and is clear of the band.
func test_open_drawer_stays_put_and_clear_of_a_band() -> void:
	for s in HUDTest.TOUCH_SCREENS:
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		var sz: Vector2 = got[4]
		hud.open_menu(true)
		await _frames(hud, 2)
		var d0: Rect2 = hud.menu_drawer.get_global_rect()
		assert_true(Rect2(Vector2.ZERO, sz).encloses(d0), "%s: the drawer on the canvas (%s)" % [s[0], d0])
		for warning in ["화산탄 낙하 — 바위 뒤로 대피", LONG_WARNING]:
			Events.hazard_warning.emit("lava_bomb", 6.0, warning)
			Events.science_note.emit("acid")
			Events.toast.emit("표본 등록 · 용암 도롱뇽")
			Events.quiz_ready.emit()
			await _frames(hud, 4)
			var d: Rect2 = hud.menu_drawer.get_global_rect()
			var band: Rect2 = hud.warn_band.get_global_rect()
			assert_true(hud.menu_open() and hud.warn_band.is_visible_in_tree(), "%s: drawer and band up" % s[0])
			assert_true(d.position.is_equal_approx(d0.position) and d.size.is_equal_approx(d0.size), "%s: the drawer stays where it opened (%s, was %s)" % [s[0], d, d0])
			assert_false(d.intersects(band), "%s: clear of the band \"%s\" (%s vs %s)" % [s[0], warning.left(12), d, band])
		await _done(got[0])

## A finger on the HUD's canvas (its own viewport).
func _finger(vp: SubViewport, e: InputEvent) -> void:
	vp.push_input(e)
	await tree.process_frame

func _press(vp: SubViewport, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.position = at
	e.pressed = down
	await _finger(vp, e)

func _slide(vp: SubViewport, from: Vector2, by: Vector2) -> void:
	for i in 4:
		var e := InputEventScreenDrag.new()
		e.index = 0
		e.relative = by / 4.0
		e.position = from + by * (i + 1) / 4.0
		await _finger(vp, e)

# D4: in landscape the drawer opens on the joystick's side, and a thumb put down there to walk pressed
# a menu item. A menu item works on a tap only: slid more than 24 px it does nothing and the drawer
# closes (the thumb meant to walk); held more than half a second it does nothing.
func test_menu_items_work_on_a_tap_only() -> void:
	var maps := [0]
	var count := func(): maps[0] += 1
	Events.open_map.connect(count)
	for s in [["iPhone 14 landscape", 750, 369], ["iPhone SE portrait", 375, 667]]:
		var got: Array = await _touch_hud(s)
		var vp: SubViewport = got[0]
		var hud = got[2]
		var item := func() -> Vector2: return (hud.menu_item("map") as Button).get_global_rect().get_center()
		hud.open_menu(true)
		await _frames(hud, 2)
		var at: Vector2 = item.call()
		await _press(vp, at, true)
		await _slide(vp, at, Vector2(-40, 10))
		await _press(vp, at + Vector2(-40, 10), false)
		assert_eq(maps[0], 0, "%s: a slide from the item does not open the map" % s[0])
		assert_false(hud.menu_open(), "%s: and closes the drawer (the thumb walks)" % s[0])
		hud.open_menu(true)
		await _frames(hud, 2)
		at = item.call()
		await _press(vp, at, true)
		await tree.create_timer(0.6).timeout
		await _press(vp, at, false)
		assert_eq(maps[0], 0, "%s: a long hold does not open the map" % s[0])
		hud.open_menu(true)
		await _frames(hud, 2)
		at = item.call()
		await _press(vp, at, true)
		await _slide(vp, at, Vector2(6, 4))   # a tap wobbles a little
		await _press(vp, at + Vector2(6, 4), false)
		assert_eq(maps[0], 1, "%s: a tap opens it" % s[0])
		assert_false(hud.menu_open(), "%s: and closes the drawer" % s[0])
		maps[0] = 0
		await _done(vp)
	Events.open_map.disconnect(count)
