extends "res://tests/test_case.gd"
## v4.5 §2: the HUD clears the game view — compact panels that fold out, a note banner, notices at
## the bottom right, a touch menu, HUD modes (full → minimal → hidden), phone-sized text and finger
## sizes that follow a resize. Spec docs/superpowers/specs/2026-12-05-exolens-v4.5-design.md §2.

const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const Illustrations = preload("res://data/illustrations.gd")

## [name, logical canvas, CSS px per logical px, touch controls up]
const SCREENS := [
	["desktop 1280x720", Vector2(1280, 720), 1.0, false],
	["iPhone 14 landscape", Vector2(1463, 720), 0.5125, true],
	["iPhone 14 portrait", Vector2(720, 1409), 0.5417, true],
]
## The phones of the v4.4 screen list (canvas inside the safe area, CSS px).
const PHONES := [
	["iPhone SE 1st portrait", 320, 568], ["iPhone SE portrait", 375, 667], ["iPhone SE landscape", 667, 375],
	["iPhone 14 portrait", 390, 763], ["iPhone 14 landscape", 750, 369],
	["iPhone Pro Max portrait", 430, 839], ["iPhone Pro Max landscape", 814, 409],
	["Android portrait", 412, 915], ["Android landscape", 915, 412], ["Fold outer landscape", 653, 280],
]
## Every touch screen of the v4.4 list (test_screens_v44.SCREENS), for the touch menu.
const TOUCH_SCREENS := [
	["iPhone SE 1st portrait", 320, 568], ["iPhone SE portrait", 375, 667], ["iPhone SE landscape", 667, 375],
	["iPhone 14 portrait", 390, 763], ["iPhone 14 landscape", 750, 369],
	["iPhone Pro Max portrait", 430, 839], ["iPhone Pro Max landscape", 814, 409],
	["iPad portrait", 820, 1136], ["iPad landscape", 1180, 776], ["iPad 10.2 landscape", 1080, 766],
	["Android portrait", 412, 915], ["Android landscape", 915, 412], ["touch laptop 1280", 1280, 720],
	["square window", 800, 800], ["near-square 1.03", 700, 720], ["Fold inner, Chrome bar", 673, 731], ["phone split view", 412, 450],
	["near-square 1.17", 700, 817], ["near-square 1.2", 690, 828], ["Fold outer landscape", 653, 280],
]
const MIN_TEXT_CSS := 11.0
const MIN_CSS := 44.0

class StubSky extends RefCounted:
	func temperature() -> float:
		return 61.4

class StubPlayer extends RefCounted:
	var global_position := Vector3.ZERO
	var yaw := 0.0
	var flashlight := 0
	func toggle_flashlight() -> void:
		flashlight += 1

## A world with the HUD queries of Pyro-IV (its danger values: 61 °C, 2.85 μSv) and a picture card.
class StubWorld extends Node:
	var player = StubPlayer.new()
	var ui_open := false
	var creatures: Array = []
	var hud = null
	var sky = StubSky.new()
	var planet := {"base_radiation": 2.85}
	var quest := "[제2장] 첫 번째 코어 (코어 0/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
	var hazards := ""
	var opened: Array = []
	func telemetry_text() -> String:
		return "좌표 0, 12 · 고도 5m\n중력 1.22G · 몸무게 85 kg 상당 (지구 70 kg)\n61.4°C · 2.85μSv · 74.2μT\n대기 CO₂ 54% · N₂ 29% · SO₂ 12% · O₂ 0%"
	func biome_label() -> String:
		return "용암 계곡 · 착륙지 · 오후 · 열기 · 예보 · 산성비 (1분 21초 후)"
	func surface_text() -> String:
		return "암석 · 이동 100%"
	func active_hazard_text() -> String:
		return hazards
	func quest_text() -> String:
		return quest
	func current_tool() -> String:
		return "scanner"
	func compass_markers() -> Array:
		return []
	func radar_markers(_r: float) -> Array:
		return []
	func open_picture_card(concept_id: String) -> void:
		opened.append(concept_id)

## A world without a picture card (before task E's world method lands).
class PlainWorld extends Node:
	var player = null
	var ui_open := false
	var hud = null

func before_each(_t) -> void:
	GameState.set_hud_mode("full")

func after_each(_t) -> void:
	UIStyle.css_override = 0.0
	UIStyle.fit_fingers(null, false)
	GameState.set_hud_mode("full")

static func logical(css_w: float, css_h: float) -> Vector2:
	var k := 720.0 / minf(css_w, css_h)
	return Vector2(roundf(css_w * k), roundf(css_h * k))

## The HUD of a landed explorer on a `sz` canvas, `css` CSS px per logical px, with the touch
## controls up when `touch`: [viewport, world, hud, touch controls or null].
func _hud_on(sz: Vector2, css: float, touch: bool, w: Node = null) -> Array:
	UIStyle.css_override = css
	var vp := SubViewport.new()
	vp.size = Vector2i(sz)
	tree.root.add_child(vp)
	if w == null:
		w = StubWorld.new()
	vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	var tc = null
	if touch:
		tc = TouchScript.new()
		tc.world = w
		w.add_child(tc)
		tc.visible = true
		hud.attach_touch(tc)
	await tree.process_frame
	hud.apply_layout(sz)
	return [vp, w, hud, tc]

## After the landing: the lens says its landing line, then 8 s pass (the HUD's 4 Hz text, folds).
func _landed(hud) -> void:
	Events.lens_say.emit("파이로-IV 착륙. 용암 강은 절대 건너지 마세요 — 굳은 용암 다리만 안전합니다.")
	for i in 80:
		hud._process(0.1)
	await tree.process_frame
	await tree.process_frame

## A busy moment: an alert, a note, the quiz notice, toasts, a prompt and a target.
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

## The middle 50% × 50% of a canvas.
static func centre(sz: Vector2) -> Rect2:
	return Rect2(sz * 0.25, sz * 0.5)

# ------------------------------------------------------------------ coverage
# Spec §2: after landing (no note, no alert) the HUD covers at most 15% of the screen; the touch
# buttons are not counted. (v4.4: 38% on 1280×720, 35% on an iPhone in landscape.)
func test_landed_hud_covers_at_most_15_percent() -> void:
	for s in SCREENS:
		var got: Array = await _hud_on(s[1], s[2], s[3])
		var hud = got[2]
		await _landed(hud)
		var c: float = hud.coverage()
		assert_true(c > 0.03, "%s: the HUD is measured (%.1f%%)" % [s[0], c * 100.0])
		assert_true(c <= 0.15, "%s: the landed HUD covers %.1f%% of the screen (at most 15%%)" % [s[0], c * 100.0])
		await _done(got[0])

# With the science note banner up, still at most 20% (v4.4: 47%).
func test_note_banner_keeps_hud_under_20_percent() -> void:
	for s in SCREENS:
		var got: Array = await _hud_on(s[1], s[2], s[3])
		var hud = got[2]
		await _landed(hud)
		Events.science_note.emit("acid")
		await tree.process_frame
		await tree.process_frame
		assert_true(hud.science_card.is_visible_in_tree(), "%s: the note banner shows" % s[0])
		var c: float = hud.coverage()
		assert_true(c <= 0.20, "%s: with the note banner the HUD covers %.1f%% (at most 20%%)" % [s[0], c * 100.0])
		var r: Rect2 = hud.science_card.get_global_rect()
		assert_true(r.end.y <= s[1].y * 0.25 + 0.5, "%s: the banner stays above the middle of the view (bottom %.0f)" % [s[0], r.end.y])
		await _done(got[0])

# Nothing but the reticle (with its target readout), the threat mark and the interact prompt sits in
# the middle 50% × 50% of the screen — on a busy moment, and with the touch menu open.
func test_centre_of_the_screen_is_clear() -> void:
	for s in SCREENS:
		var got: Array = await _hud_on(s[1], s[2], s[3])
		var hud = got[2]
		await _landed(hud)
		await _busy(hud)
		if s[3]:
			hud.open_menu(true)
			await tree.process_frame
		var mid := centre(s[1])
		var seen := []
		for p in hud.pieces():
			seen.append(p[0])
			if p[0] in ["prompt", "target"]:
				continue
			assert_false((p[1] as Rect2).intersects(mid), "%s: the %s covers the middle of the view (%s vs %s)" % [s[0], p[0], p[1], mid])
		for want in ["status", "radar", "banner", "band", "quiz"]:
			assert_true(want in seen, "%s: the %s is on screen (%s)" % [s[0], want, seen])
		await _done(got[0])

# ------------------------------------------------------------------ folds
# The details (coordinates, height, gravity, weight, temperature, radiation, field, air, forecast)
# fold away; the info key or a tap on the planet chip unfolds them for 8 s.
func test_details_fold_and_unfold_for_8_seconds() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var hud = got[2]
	await _landed(hud)
	assert_false(hud.details_open(), "folded after the landing")
	assert_false(hud.telemetry.is_visible_in_tree(), "the telemetry is folded away")
	var folded: float = hud.coverage()
	Controls.ensure_actions()
	var key := InputEventKey.new()
	key.physical_keycode = KEY_I
	key.keycode = KEY_I
	key.pressed = true
	hud._unhandled_input(key)
	assert_true(hud.details_open() and hud.telemetry.is_visible_in_tree(), "the info key unfolds them")
	assert_true(hud.telemetry.text.contains("중력"), "with the readings")
	await tree.process_frame
	var line_h: float = hud.telemetry.get_line_height()
	assert_true(hud.telemetry.get_global_rect().size.y >= 4.0 * line_h, "every reading shows (%.0f px for 4+ lines)" % hud.telemetry.get_global_rect().size.y)
	assert_true(hud.biome_label.get_global_rect().size.y >= line_h, "the location line shows")
	hud.tick_folds(7.9)
	assert_true(hud.details_open(), "still open at 7.9 s")
	hud.tick_folds(0.2)
	assert_false(hud.details_open(), "folded again after 8 s")
	# a click on the planet chip (desktop)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	hud.chip.gui_input.emit(click)
	assert_true(hud.details_open(), "a click on the planet chip unfolds them")
	await tree.process_frame
	assert_true(hud.coverage() > folded, "unfolded, the panel is bigger")
	hud.tick_folds(8.1)
	assert_false(hud.details_open(), "and folds after 8 s")
	await _done(got[0])
	# a tap on the status panel with the touch controls up (the panel still lets the finger through)
	got = await _hud_on(Vector2(1463, 720), 0.5125, true)
	hud = got[2]
	await _landed(hud)
	var at: Vector2 = hud.status_panel.get_global_rect().get_center()
	for pressed in [true, false]:
		var t := InputEventScreenTouch.new()
		t.index = 3
		t.position = at
		t.pressed = pressed
		hud._input(t)
	assert_true(hud.details_open(), "a tap on the status panel unfolds them on a phone")
	assert_eq(hud.status_panel.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the panel lets the finger through")
	await _done(got[0])

# Danger values show as small warning chips while everything else is folded.
func test_danger_values_show_as_warning_chips() -> void:
	assert_eq(HUDScript.danger_text(22.0, 0.3), "", "a mild place: no chip")
	var hot: String = HUDScript.danger_text(61.4, 2.85)
	assert_true(hot.contains("61") and hot.contains("2.85"), "Pyro: heat and radiation (%s)" % hot)
	assert_true(HUDScript.danger_text(-60.0, 0.1).contains("-60"), "deep cold")
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var hud = got[2]
	await _landed(hud)
	assert_true(hud.alert_panel.is_visible_in_tree(), "the warning chips show on Pyro")
	assert_true(hud.hazard_icons.text.contains("61"), "with the temperature (%s)" % hud.hazard_icons.text)
	await _done(got[0])

# The mission is one line; when it changes (or the lens speaks) it unfolds for 6 s.
func test_mission_unfolds_for_6_seconds_on_change() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var w = got[1]
	var hud = got[2]
	await _landed(hud)
	assert_false(hud.mission_open(), "one line after the landing")
	assert_eq(hud.quest_label.max_lines_visible, 1, "the mission is one line")
	var line_h: float = hud.quest_label.get_line_height()
	assert_true(hud.quest_label.get_global_rect().size.y >= line_h, "the line shows")
	w.quest = "[제2장] 첫 번째 코어 (코어 1/5)\n보레아스 성계의 봉인 코어를 1개 모으세요 (전체 5개)."
	hud._process(0.3)
	assert_true(hud.mission_open(), "a new mission line unfolds the mission")
	assert_true(hud.quest_label.max_lines_visible != 1, "with its whole text")
	await tree.process_frame
	assert_true(hud.quest_label.get_global_rect().size.y >= 2.0 * line_h, "both lines show (%.0f px)" % hud.quest_label.get_global_rect().size.y)
	hud.tick_folds(5.9)
	assert_true(hud.mission_open(), "still open at 5.9 s")
	hud.tick_folds(0.2)
	assert_false(hud.mission_open(), "one line again after 6 s")
	hud._process(0.3)
	assert_false(hud.mission_open(), "the same text does not unfold it again")
	Events.lens_say.emit("코어 공명 확인.")
	assert_true(hud.mission_open() and hud.lens_label.is_visible_in_tree(), "the lens's words unfold it too")
	await tree.process_frame
	assert_true(hud.lens_label.get_global_rect().size.y >= line_h, "and show")
	hud.tick_folds(6.1)
	assert_false(hud.lens_label.is_visible_in_tree(), "and fold away")
	await _done(got[0])

# ------------------------------------------------------------------ modes
# One key cycles full → minimal → hidden → full; the mode is kept in the settings file.
func test_hud_modes_cycle_and_are_saved() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var hud = got[2]
	await _landed(hud)
	assert_eq(hud.hud_mode, "full", "full at first")
	assert_true(hud._radar.is_visible_in_tree() and hud.quest_panel.is_visible_in_tree() and hud.hotbar.is_visible_in_tree(), "full: radar, mission, tools")
	Controls.ensure_actions()
	assert_true(InputMap.has_action("hud_mode"), "a HUD mode action")
	var key := InputEventKey.new()
	key.physical_keycode = Controls.BINDINGS["hud_mode"][0]
	key.keycode = key.physical_keycode
	key.pressed = true
	hud._unhandled_input(key)
	assert_eq(hud.hud_mode, "minimal", "the key: minimal")
	assert_eq(GameState.hud_mode, "minimal", "kept in the game state")
	var saved = GameState.read_settings()
	assert_true(saved is Dictionary and saved.get("hud_mode") == "minimal", "and in the settings file (%s)" % str(saved))
	assert_true(hud.o2_bar.is_visible_in_tree() and hud.suit_bar.is_visible_in_tree(), "minimal: oxygen and suit bars")
	assert_true(hud.reticle.is_visible_in_tree(), "minimal: the reticle")
	for c in [hud._radar, hud.quest_panel, hud.compass, hud.hotbar, hud.chip]:
		assert_false(c.is_visible_in_tree(), "minimal: no %s" % c.name)
	var min_cov: float = hud.coverage()
	assert_true(min_cov < 0.05, "minimal covers little (%.1f%%)" % (min_cov * 100.0))
	hud.cycle_hud_mode()
	assert_eq(hud.hud_mode, "hidden", "then hidden")
	assert_false(hud.status_panel.is_visible_in_tree(), "hidden: no status panel")
	assert_false(hud.reticle.is_visible_in_tree(), "hidden: no reticle")
	var again = HUDScript.new()
	got[1].add_child(again)
	await tree.process_frame
	assert_eq(again.hud_mode, "hidden", "a new HUD starts in the saved mode")
	again.queue_free()
	hud.cycle_hud_mode()
	assert_eq(hud.hud_mode, "full", "and back to full")
	assert_true(hud._radar.is_visible_in_tree(), "the radar is back")
	# a bad value in the file is the full HUD
	assert_eq(GameState.parse_hud_mode("tiny"), "full", "unknown mode: full")
	assert_eq(GameState.parse_hud_mode(3), "full", "not a string: full")
	await _done(got[0])

# Alerts show in every mode: the hazard band, the warning chips, the threat mark, low vitals, death.
func test_alerts_show_in_every_mode() -> void:
	for mode in ["full", "minimal", "hidden"]:
		var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
		var w = got[1]
		var hud = got[2]
		await _landed(hud)
		hud.set_hud_mode(mode)
		w.hazards = "▲ 경보 화산탄 낙하 5초"
		hud._process(0.3)
		Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
		await tree.process_frame
		assert_true(hud.warn_band.is_visible_in_tree(), "%s: the hazard band" % mode)
		assert_true(hud.alert_panel.is_visible_in_tree() and hud.hazard_icons.text.contains("화산탄"), "%s: the hazard chips" % mode)
		hud.threat_mark.visible = true
		assert_true(hud.threat_mark.is_visible_in_tree(), "%s: the threat mark" % mode)
		hud.threat_mark.visible = false
		GameState.oxygen = 12.0
		hud._process(0.016)
		assert_true(hud.o2_bar.is_visible_in_tree(), "%s: low oxygen shows its bar" % mode)
		GameState.oxygen = 100.0
		hud._process(0.016)
		hud._on_died("유독가스")
		assert_true(hud.death_panel.is_visible_in_tree(), "%s: the death screen" % mode)
		hud.death_panel.visible = false
		hud.death_dim.visible = false
		await _done(got[0])

# ------------------------------------------------------------------ phones
# Deferred v4.4 #1: on a phone the HUD's text is at least 11 CSS px (it was 7-14).
func test_phone_hud_text_is_at_least_11_css_px() -> void:
	for s in PHONES:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		var got: Array = await _hud_on(sz, css, true)
		var hud = got[2]
		await _landed(hud)
		await _busy(hud)
		hud.unfold_details()
		Events.lens_say.emit("코어 공명 확인.")
		hud.open_menu(true)
		Events.captured.emit("lumina_mycelia")
		for i in 3:
			await tree.process_frame
		var small := []
		for c in hud.find_children("*", "Control", true, false):
			if not (c is Label or c is Button) or not c.is_visible_in_tree() or c.get("text") == "":
				continue
			var px: float = c.get_theme_font_size("font_size") * css
			if px < MIN_TEXT_CSS - 0.01:
				small.append("'%s' %.1f" % [String(c.text).left(16), px])
		for pair in [["compass", hud.compass.font_px()], ["threat mark", hud.threat_mark.font_px], ["counters", hud.counters.get_theme_font_size("font_size")]]:
			if pair[1] * css < MIN_TEXT_CSS - 0.01:
				small.append("%s %.1f" % [pair[0], pair[1] * css])
		assert_eq(small, [], "%s: HUD text under %d CSS px" % [s[0], MIN_TEXT_CSS])
		await _done(got[0])

# Deferred v4.4 #6: the finger size was set once at boot; an iPad going into split view (the short
# side of the canvas shrinks on the screen) kept 48 px buttons at 34 CSS px.
func test_finger_size_follows_a_resize() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1463, 720)
	tree.root.add_child(vp)
	UIStyle.css_override = 1180.0 / 1180.0 * (776.0 / 720.0)   # iPad landscape, full screen
	UIStyle.fit_fingers(vp, true)
	assert_eq(UIStyle.finger, float(UIStyle.TOUCH), "a full iPad: 48 px is big enough")
	UIStyle.css_override = 507.0 / 720.0                         # split view: 507 CSS px wide
	vp.size = Vector2i(720, 1102)
	await tree.process_frame
	assert_true(UIStyle.finger * UIStyle.css_override >= MIN_CSS - 0.5, "split view: the finger size follows (%.0f px = %.0f CSS px)" % [UIStyle.finger, UIStyle.finger * UIStyle.css_override])
	var w := StubWorld.new()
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
	UIStyle.css_override = 776.0 / 720.0                         # back to full screen
	vp.size = Vector2i(1180 * 720 / 776, 720)
	await tree.process_frame
	assert_eq(UIStyle.finger, float(UIStyle.TOUCH), "full screen again: 48 px")
	UIStyle.css_override = 507.0 / 720.0
	vp.size = Vector2i(720, 1102)
	await tree.process_frame
	await tree.process_frame
	for b in hud.find_children("*", "Button", true, false) + tc.find_children("*", "Button", true, false):
		if not b.is_visible_in_tree():
			continue
		var cs: Vector2 = b.get_global_rect().size * UIStyle.css_override
		assert_true(cs.x >= MIN_CSS - 0.5 and cs.y >= MIN_CSS - 0.5, "split view: '%s' is %.0fx%.0f CSS px" % [b.text, cs.x, cs.y])
	vp.queue_free()
	await tree.process_frame

# The radar's menu buttons are gone from the desktop (the keys are in the help); with touch one
# "메뉴" button opens 지도 · 터미널 · 손전등 · 조작 and the HUD mode — on the screen, clear of the touch
# buttons and of the middle of the view, on every touch screen.
func test_touch_menu_button_opens_map_terminal_flashlight_help() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	assert_false(got[2].menu_button.is_visible_in_tree(), "desktop: no menu button")
	for b in got[2].find_children("*", "Button", true, false):
		assert_false(b.is_visible_in_tree() and String(b.text).begins_with("지도"), "desktop: no map button on the HUD")
	await _done(got[0])
	got = await _hud_on(Vector2(1463, 720), 0.5125, true)
	var w = got[1]
	var hud = got[2]
	await _landed(hud)
	assert_true(hud.menu_button.is_visible_in_tree(), "touch: a menu button")
	assert_false(hud.menu_open(), "closed at first")
	assert_eq(hud.menu_item("map").text, "지도", "a finger has no keys: no key on the items")
	assert_eq(hud.quiz_toast.find_children("*", "Button", true, false)[0].text, "지금 풀기", "nor on the quiz notice")
	hud.menu_button.pressed.emit()
	assert_true(hud.menu_open(), "it opens the menu")
	var seen := {}
	var on_map := func(): seen["map"] = true
	var on_term := func(t): seen["settings" if t == "settings" else "terminal"] = t
	var on_help := func(): seen["help"] = true
	Events.open_map.connect(on_map)
	Events.open_terminal.connect(on_term)
	Events.open_help.connect(on_help)
	for spec in [["지도", "map"], ["터미널", "terminal"], ["손전등", "flashlight"], ["조작", "help"], ["설정", "settings"]]:
		if not hud.menu_open():
			hud.menu_button.pressed.emit()
		var b: Button = hud.menu_item(spec[1])
		assert_true(b != null and b.is_visible_in_tree() and String(b.text).begins_with(spec[0]), "the menu has %s" % spec[0])
		b.pressed.emit()
		assert_false(hud.menu_open(), "%s closes the menu" % spec[0])
	assert_true(seen.has("map") and seen.has("help") and seen.has("terminal") and seen.has("settings"), "map, terminal, help and settings open (%s)" % str(seen))
	assert_eq(w.player.flashlight, 1, "the flashlight turns on")
	hud.set_hud_mode("minimal")   # v4.8 U2: the HUD mode is one of the settings (설정 in the menu)
	assert_true(hud.menu_button.is_visible_in_tree(), "the menu button stays in every mode")
	hud.set_hud_mode("full")
	Events.open_map.disconnect(on_map)
	Events.open_terminal.disconnect(on_term)
	Events.open_help.disconnect(on_help)
	await _done(got[0])
	for s in TOUCH_SCREENS:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		got = await _hud_on(sz, css, true)
		hud = got[2]
		await _landed(hud)
		await _busy(hud)
		hud.open_menu(true)
		await tree.process_frame
		var tb: Array = got[3].find_children("*", "Button", true, false)
		var items: Array = hud.menu_drawer.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree())
		assert_eq(items.size(), 5, "%s: five menu items" % s[0])
		for b in items + [hud.menu_button]:
			var r: Rect2 = b.get_global_rect()
			assert_true(Rect2(Vector2.ZERO, sz).encloses(r), "%s: '%s' on the screen (%s)" % [s[0], b.text, r])
			assert_true(r.size.x * css >= MIN_CSS - 0.5 and r.size.y * css >= MIN_CSS - 0.5, "%s: '%s' finger-sized (%.0fx%.0f CSS px)" % [s[0], b.text, r.size.x * css, r.size.y * css])
			assert_false(r.intersects(centre(sz)), "%s: '%s' clear of the middle of the view" % [s[0], b.text])
			for t in tb:
				assert_false(r.grow(10.0).intersects(t.get_global_rect()), "%s: '%s' clear of the touch button %s" % [s[0], b.text, t.text])
		await _done(got[0])

# ------------------------------------------------------------------ note banner
# The banner's "자세히" opens the picture card of the note's concept through the world (task E adds
# world.open_picture_card); without a picture it shows the whole note in the banner.
## The banner's picture never stalls the frame it opens in: the full picture loads on a thread and
## the banner shows its small copy (Illustrations.THUMB) when it is there.
func test_note_banner_picture_loads_off_the_main_thread() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var hud = got[2]
	# a clean start: a load another test asked for and never took would be picked up at once (no decode)
	var p: String = Illustrations.path(Illustrations.for_concept("water_cycle"))
	if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_get(p)
	Illustrations.clear_cache()
	hud.show_banner("물의 여행", "짧은 글", "water_cycle")
	assert_false(Illustrations._textures.has(Illustrations.for_concept("water_cycle")), "no picture read on the main thread")
	var frames := 0
	while not hud.note_thumb.visible and frames < 600:
		hud.tick_cards(0.0)
		await tree.process_frame
		frames += 1
	assert_true(hud.note_thumb.visible, "the picture shows once it has loaded")
	assert_eq(Vector2i(hud.note_thumb.texture.get_size()), Illustrations.THUMB, "as its small copy")
	await _done(got[0])

func test_note_banner_more_opens_the_picture_card_when_there_is_one() -> void:
	var got: Array = await _hud_on(Vector2(1280, 720), 1.0, false)
	var w = got[1]
	var hud = got[2]
	await _landed(hud)
	hud.show_banner("물의 여행", "바닷물이 햇빛에 데워지면 수증기가 되어 하늘로 올라가요. 구름이 되었다가 비가 되어 내려요.", "water_cycle")
	await tree.process_frame
	assert_true(hud.science_card.is_visible_in_tree(), "the banner shows")
	assert_true(hud.note_more.is_visible_in_tree() and hud.note_more.text.begins_with("자세히"), "with 자세히")
	hud.note_more.pressed.emit()
	assert_eq(w.opened, ["water_cycle"], "자세히 opens the picture card of its concept")
	assert_false(hud.science_card.visible, "and the banner gives way to it")
	# a note with no picture: 자세히 shows the whole note
	Events.science_note.emit("quicksand")   # a long note with no picture card
	await tree.process_frame
	assert_eq(hud.note_body.max_lines_visible, 1, "one line in the banner")
	assert_true(hud.note_more.is_visible_in_tree(), "자세히 for the rest of a long note")
	hud.note_more.pressed.emit()
	assert_eq(w.opened, ["water_cycle"], "no picture card without a picture")
	assert_true(hud.science_card.visible and hud.note_body.max_lines_visible != 1, "the banner shows the whole note")
	hud._close_note()
	# a world without picture cards: the banner never calls it
	await _done(got[0])
	got = await _hud_on(Vector2(1280, 720), 1.0, false, PlainWorld.new())
	hud = got[2]
	hud.show_banner("물의 여행", "짧은 글", "water_cycle")
	await tree.process_frame
	assert_false(hud.note_more.is_visible_in_tree(), "no picture card to open and nothing more to read: no 자세히")
	await _done(got[0])

# The quiz notice and the toasts are small lines at the bottom right, two at most.
func test_notices_are_two_small_lines_at_the_bottom_right() -> void:
	for s in SCREENS:
		var got: Array = await _hud_on(s[1], s[2], s[3])
		var hud = got[2]
		await _landed(hud)
		await _busy(hud)
		Events.toast.emit("세 번째 알림")
		await tree.create_timer(0.4).timeout
		var shown := []
		for p in hud.pieces():
			if p[0] in ["quiz", "capture"] or String(p[0]).begins_with("toast"):
				shown.append(p)
		assert_true(shown.size() <= 2, "%s: at most two notices (%s)" % [s[0], shown.map(func(p): return p[0])])
		for p in shown:
			var r: Rect2 = p[1]
			assert_true(r.end.y > s[1].y * 0.6, "%s: the %s sits low (%s)" % [s[0], p[0], r])
			if s[1].x > s[1].y:
				assert_true(r.position.x > s[1].x * 0.5, "%s: the %s sits on the right (%s)" % [s[0], p[0], r])
		await _done(got[0])
