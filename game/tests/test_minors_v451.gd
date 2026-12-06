extends "res://tests/test_case.gd"
## v4.5.1 — the small problems the v4.5.0 review left (spec docs/superpowers/specs/2026-12-06-exolens-v4.5.1-design.md):
## M1 the target readout and the touch 사용 button, M2 status taps under a picture card, M3 the banner in
## portrait (the O₂ and suit rows, the menu button, the hazard band), M4 the touch menu drawer, M5 a
## lethal blow held behind a picture card, M7 quiz choices that give the answer away by their form.

const HUDTest = preload("res://tests/test_hud_v45.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const PictureCard = preload("res://scripts/ui/picture_card.gd")
const Education = preload("res://data/education.gd")

const LONG := "화산이 터지면 녹은 돌 덩어리가 하늘로 날아올랐다가 떨어집니다. 단단한 바위 뒤에 숨으면 안전합니다. 떨어진 돌은 한동안 뜨겁습니다. 식으면 검은 현무암이 됩니다. 화산탄은 크기가 주먹만 한 것부터 자동차만 한 것까지 있습니다."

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
	Events.lens_say.emit("파이로-IV 착륙. 용암 강은 절대 건너지 마세요 — 굳은 용암 다리만 안전합니다.")
	for i in 80:
		hud._process(0.1)
	await tree.process_frame
	return [vp, w, hud, tc, sz]

func _frames(hud, n: int = 3) -> void:
	for i in n:
		hud._process(0.05)
		await tree.process_frame

## A busy moment (test_hud_v45._busy): an alert, a note, the quiz notice, toasts, a prompt and a target.
func _busy(hud) -> void:
	Events.toast.emit("표본 등록 · 용암 도롱뇽")
	Events.toast.emit("기상 변화: 산성비 — 바위 그늘에서 기다리세요")
	Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
	Events.science_note.emit("acid")
	Events.quiz_ready.emit()
	Events.interact_prompt.emit("E · 탐사정 (보급 · 행성·지역 이동)")
	Events.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)
	for i in 4:
		await tree.process_frame
	await tree.create_timer(0.5).timeout

func _done(vp: Node) -> void:
	vp.queue_free()
	await tree.process_frame

# M1: on square and fold screens the target readout beside the reticle ran into the touch 사용 button.
# On every touch screen it stays clear of the touch buttons, on the canvas, off the reticle.
func test_target_readout_clear_of_the_touch_buttons() -> void:
	for s in HUDTest.TOUCH_SCREENS:
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		var sz: Vector2 = got[4]
		Events.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)
		await _frames(hud)
		var t: Rect2 = hud._target_box.get_global_rect()
		assert_true(Rect2(Vector2.ZERO, sz).encloses(t), "%s: the target readout on the canvas (%s)" % [s[0], t])
		assert_false(t.has_point(sz * 0.5), "%s: the readout leaves the reticle free (%s)" % [s[0], t])
		for b in (got[3] as CanvasLayer).find_children("*", "Button", true, false):
			var r: Rect2 = b.get_global_rect()
			assert_false(t.grow(10.0).intersects(r), "%s: the target readout clear of %s (%s vs %s)" % [s[0], b.text, t, r])
		await _done(got[0])

# M2: with a picture card open (it holds the world's menu shield) a tap on the status panel behind it
# does nothing; after the card closes the tap unfolds the details again.
func test_status_taps_wait_under_a_picture_card() -> void:
	var got: Array = await _touch_hud(["iPhone 14 landscape", 750, 369])
	var w = got[1]
	var hud = got[2]
	var card = PictureCard.open_in_world(w, "volcanoes")
	await tree.process_frame
	assert_true(w.ui_open, "the card holds the shield")
	var at: Vector2 = hud.status_panel.get_global_rect().get_center()
	for pressed in [true, false]:
		var t := InputEventScreenTouch.new()
		t.index = 2
		t.position = at
		t.pressed = pressed
		hud._input(t)
	assert_false(hud.details_open(), "a tap behind the picture card does not unfold the details")
	card.close()
	await tree.process_frame
	assert_false(w.ui_open, "the card let go of the shield")
	for pressed in [true, false]:
		var t := InputEventScreenTouch.new()
		t.index = 2
		t.position = at
		t.pressed = pressed
		hud._input(t)
	assert_true(hud.details_open(), "with the card closed a tap unfolds them")
	await _done(got[0])

## The rows of the O₂ and suit bars.
func _vitals(hud) -> Array:
	return [hud.o2_bar.get_parent().get_global_rect(), hud.suit_bar.get_parent().get_global_rect()]

# M3: on phones in portrait the note banner sat over the O₂ and suit bars (at a hazard's first meeting,
# when they matter most), and under a band at the top over the menu button. The banner — also unfolded
# with 자세히 — leaves the O₂ and suit rows, the menu button and the hazard band in sight.
func test_portrait_banner_leaves_vitals_menu_and_band_in_sight() -> void:
	for s in HUDTest.PHONES:
		if s[1] > s[2]:
			continue
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		var sz: Vector2 = got[4]
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		hud.show_banner("화산탄", LONG, "", "")
		await _frames(hud)
		for unfolded in [false, true]:
			if unfolded:
				hud._on_more()
				await _frames(hud)
			var what := "%s%s" % [s[0], ", unfolded" if unfolded else ""]
			var b: Rect2 = hud.science_card.get_global_rect()
			assert_true(hud.science_card.is_visible_in_tree(), "%s: the banner shows" % what)
			assert_true(Rect2(Vector2.ZERO, sz).encloses(b), "%s: on the canvas (%s)" % [what, b])
			for v in _vitals(hud):
				assert_false(b.intersects(v), "%s: the banner leaves the O₂/suit rows in sight (%s vs %s)" % [what, b, v])
			assert_false(b.intersects(hud.menu_button.get_global_rect()), "%s: and the menu button (%s vs %s)" % [what, b, hud.menu_button.get_global_rect()])
			assert_false(b.intersects(hud.warn_band.get_global_rect()), "%s: and the hazard band (%s vs %s)" % [what, b, hud.warn_band.get_global_rect()])
			if not unfolded:
				assert_true(b.end.y <= sz.y * 0.25 + 0.5, "%s: above the middle of the view (bottom %.0f)" % [what, b.end.y])
		await _done(got[0])

# M3 (final review): 자세히 on a portrait phone with the hazard band under the panels and a real note with
# no picture card, driven by frames only as in the game. The unfolded banner stays above the band and
# shows as many lines as fit there (more than one): Godot 4.7 kept a wrapping label's height when only
# its line limit changed, so the banner kept its full height over the band with one line showing.
func test_unfolded_banner_shows_what_fits_above_the_band() -> void:
	var old_level: String = GameState.edu_level
	GameState.edu_level = "high"
	var cut := 0
	for s in [["iPhone 14 portrait", 390, 763], ["Android portrait", 412, 915]]:
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		Events.hazard_warning.emit("crevasse", 6.0, "빙하 틈 감지 — 발밑을 확인하세요")
		Events.science_note.emit("crevasse")
		for i in 3:
			await tree.process_frame
		hud._on_more()
		for i in 4:
			await tree.process_frame
		var nb: Label = hud.note_body
		var b: Rect2 = hud.science_card.get_global_rect()
		var band: Rect2 = hud.warn_band.get_global_rect()
		assert_true(hud.warn_band.is_visible_in_tree() and not hud._band_on_top, "%s: the band under the panels" % s[0])
		assert_false(b.intersects(band), "%s: the unfolded banner stays above the band (%s vs %s)" % [s[0], b, band])
		assert_true(nb.get_visible_line_count() > 1, "%s: and shows more than its folded line (%d)" % [s[0], nb.get_visible_line_count()])
		# v4.5.2: the radar's info line in three lines put the band lower on some phones, where the whole
		# note now fits; at least one of them still cuts it
		if nb.get_line_count() > nb.get_visible_line_count():
			cut += 1
			var line := nb.get_line_height() + nb.get_theme_constant("line_spacing")
			assert_true(b.end.y + line > band.position.y - 8.0, "%s: as many lines as fit (bottom %.0f, a line %.0f, band at %.0f)" % [s[0], b.end.y, line, band.position.y])
		await _done(got[0])
	assert_true(cut > 0, "a note longer than the room on at least one phone")
	GameState.edu_level = old_level

# M4: the touch menu drawer covered the radar, the hazard band and the banner (every landscape screen).
# On every touch screen, on a busy moment, the open drawer stays clear of the status column, the radar
# and its info line, the band, the banner, the tool bar, the touch buttons and the middle of the view.
func test_menu_drawer_leaves_the_panels_in_sight() -> void:
	for s in HUDTest.TOUCH_SCREENS:
		var got: Array = await _touch_hud(s)
		var hud = got[2]
		var sz: Vector2 = got[4]
		await _busy(hud)
		hud.open_menu(true)
		await _frames(hud, 2)
		var d: Rect2 = hud.menu_drawer.get_global_rect()
		assert_true(Rect2(Vector2.ZERO, sz).encloses(d), "%s: the drawer on the canvas (%s)" % [s[0], d])
		var keep := {"status column": hud._left.get_global_rect(), "radar": hud._radar.get_global_rect(),
			"info line": hud._radar_info.get_global_rect(), "band": hud.warn_band.get_global_rect(),
			"banner": hud.science_card.get_global_rect(), "tool bar": hud._hot_rect,
			"touch buttons": (hud.touch_rects["bounds"] as Rect2), "middle": HUDTest.centre(sz),
			"menu button": hud.menu_button.get_global_rect()}
		assert_true(hud.warn_band.is_visible_in_tree() and hud.science_card.is_visible_in_tree(), "%s: band and banner up" % s[0])
		for k in keep:
			assert_false(d.intersects(keep[k]), "%s: the drawer clear of the %s (%s vs %s)" % [s[0], k, d, keep[k]])
		await _done(got[0])

# M5: a lethal blow held behind a picture card lands when the card closes: in that same frame the death
# screen is up, the card is gone and the shield is down, with no error.
func test_a_lethal_blow_held_behind_a_picture_card() -> void:
	expect_error("material_get_instance_shader_parameters")
	expect_error("instance_set_shader_parameter")
	GameState.reset()
	var w = load("res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	tree.root.add_child(w)
	await tree.process_frame
	await w.load_planet("pyro", "main")
	w.set_process(false)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	await tree.process_frame
	GameState.suit = 10.0
	GameState.oxygen = 100.0
	var card = w.open_picture_card("volcanoes")
	await tree.process_frame
	GameState.apply_damage(80.0, 0.0, "화산탄", true)   # lethal, held behind the card
	assert_false(GameState.dead, "nothing lands behind the card")
	card.close()
	assert_true(GameState.dead, "the held blow lands as the card closes")
	assert_true(hud.death_panel.visible, "the death screen is up in the same frame")
	assert_false(w.ui_open or GameState.menu_open, "the shield is down")
	assert_true(card.is_queued_for_deletion() or not card.is_inside_tree(), "the card is going")
	await tree.process_frame
	assert_false(is_instance_valid(card) and card.is_inside_tree(), "the card is gone")
	assert_eq(w.find_children("PictureCardLayer*", "CanvasLayer", false, false).size(), 0, "its layer too")
	assert_true(hud.death_panel.visible, "the death screen stays")
	w.queue_free()
	await tree.process_frame
	GameState.reset()

# M7: an elementary question whose choices are sentences ("…요") has no choice in another form — the odd
# one out gave the answer away ("반대쪽은 밤" among "…요" choices).
func test_quiz_choices_share_one_form() -> void:
	for q in Education.QUIZ:
		if q["level"] != "elementary":
			continue
		var ends := 0
		for c in q["choices"]:
			if String(c).ends_with("요"):
				ends += 1
		assert_true(ends <= 1 or ends == q["choices"].size(), "%s: the choices end alike (%s)" % [q["id"], q["choices"]])
		if ends == 1:
			assert_false(String(q["choices"][int(q["answer"])]).ends_with("요"), "%s: the one '…요' choice is not the answer (%s)" % [q["id"], q["choices"]])
