extends "res://tests/test_case.gd"
## v4.8 U4: the touch controls say what they are. 사용 · 상호 · 점프 show an icon with their name; 상호
## lights up and takes the name of what is there; every tool has its name under it; a faint ring shows
## where the thumb goes; and no key is named anywhere on a touch screen.

const P = preload("res://tests/ui_probe.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")
const StubWorld = preload("res://tests/stub_ui_world.gd")
const PlayerScript = preload("res://scripts/player/player.gd")

var _vp: SubViewport

func before_each(_t) -> void:
	GameState.reset()
	GameState.set_hud_mode("full")

func after_each(_t) -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	P.off()
	GameState.reset()

## [hud, world, touch controls or null] on a device.
func _hud(d: Array) -> Array:
	_vp = P.screen(tree, d)
	var w = StubWorld.new()
	_vp.add_child(w)
	var hud = HUDScript.new()
	w.add_child(hud)
	w.hud = hud
	hud.bind(w)
	var tc = null
	if d[3]:
		tc = TouchScript.new()
		tc.world = w
		w.add_child(tc)
	await P.frames(tree)
	for i in 3:
		hud._process(0.1)
	hud.apply_layout(_vp.get_visible_rect().size)   # (ends the entrance slides)
	await P.frames(tree)
	return [hud, w, tc]

func _done() -> void:
	_vp.queue_free()
	await tree.process_frame

func _finger(index: int, at: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = at
	e.pressed = down
	_vp.push_input(e)

# ------------------------------------------------------------------ a finger on a touch laptop
## The touch controls that come up later make the radar smaller: the counters under it move up with its
## edge, and never onto it (found on the web build: the radar kept its height).
func test_the_counters_stay_under_a_radar_that_shrinks() -> void:
	for d in P.DEVICES:
		P.on(d)
		var got: Array = await _hud([d[0], d[1], d[2], false])
		var hud = got[0]
		var tc = TouchScript.new()
		tc.world = got[1]
		got[1].add_child(tc)
		tc.show_controls()
		for i in 4:
			await tree.process_frame
			hud._process(0.1)
		assert_true(hud.touch != null, "%s: the touch controls are up" % d[0])
		var r: Rect2 = hud._radar.get_global_rect()
		var c: Rect2 = hud._radar_info.get_global_rect()
		assert_near(r.size.y, hud._radar.get_combined_minimum_size().y, 0.5, "%s: the radar is as tall as its map" % d[0])
		assert_false(r.intersects(c), "%s: the counters keep off the radar (%s, %s)" % [d[0], r, c])
		await _done()

# ------------------------------------------------------------------ 사용 · 상호 · 점프
func test_the_three_buttons_show_an_icon_and_their_name() -> void:
	for large in [false, true]:
		for d in P.DEVICES:
			if not d[3]:
				continue
			P.on(d)
			UIStyle.text_scale = UIStyle.LARGE_TEXT if large else 1.0
			var tc = (await _hud(d))[2]
			var names := {"use": "사용", "interact": "상호", "jump": "점프"}
			for act in names:
				var b: Button = tc.buttons[act]
				assert_eq(b.text, names[act], "%s: the name of %s" % [d[0], act])
				assert_true(UIGlyph.has(b.get_meta("glyph", "")) and b.has_meta("glyph_top"), "%s: %s has its icon, over the name" % [d[0], act])
				assert_true(b.get_meta("glyph_px") * P.css(d) >= 20.0, "%s: and the icon is big enough to know (%.0f px)" % [d[0], b.get_meta("glyph_px")])
				var f: Font = b.get_theme_font("font")
				var fs: int = b.get_theme_font_size("font_size")
				assert_true(fs * P.css(d) >= 11.0, "%s: the name of %s %.1f CSS px" % [d[0], act, fs * P.css(d)])
				assert_true(b.get_meta("glyph_px") + f.get_height(fs) <= b.size.y + 0.5, "%s: icon and name fit in %s (%s + %.0f in %.0f)" % [d[0], act, b.get_meta("glyph_px"), f.get_height(fs), b.size.y])
			for a in tc.buttons.values():
				assert_true(tc.bounds().size.y <= (_vp.get_visible_rect().size.y) and tc.bounds().end.y <= _vp.get_visible_rect().size.y, "%s: the column stays on the screen (%s)" % [d[0], tc.bounds()])
				for b in tc.buttons.values():
					assert_true(a == b or not a.get_rect().grow(-1.0).intersects(b.get_rect()), "%s: %s clear of %s" % [d[0], a.name, b.name])
			for t in ["E · 탐사정 (보급 · 행성·지역 이동)", "E · 빅터 정비장 · 정비소"]:   # the longest names
				tc.set_prompt(t)
				var b: Button = tc.buttons["interact"]
				assert_true(b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x <= b.size.x - 8.0, "%s: '%s' fits its button" % [d[0], b.text])
			UIStyle.text_scale = 1.0
			await _done()
	_vp = null

func test_the_interact_button_is_named_by_what_is_there() -> void:
	var got: Array = await _hud(P.DEVICES[1])
	var tc = got[2]
	var b: Button = tc.buttons["interact"]
	var idle: Color = (b.get_theme_stylebox("normal") as StyleBoxFlat).bg_color
	for c in [["E · 탐사정 (보급 · 행성·지역 이동)", "탐사정"], ["E · 유황 동굴 진입", "동굴"], ["E · 지표로 나가기", "나가기"],
			["E · 6진법 오벨리스크 해독", "비석"], ["E · 빅터 정비장 · 정비소", "정비소"], ["E · 엘레나 국장 · 임무", "대화"],
			["E · 표본 분석소", "분석소"], ["E · 모루의 노점 (상점 열기)", "상점"], ["E · 모루의 노점 (상인 이야기)", "대화"],
			["E · 중력 실험기 (10 m 공 낙하)", "실험"], ["E · 처음 보는 것", "조사"]]:
		Events.interact_prompt.emit(c[0])
		assert_eq(b.text, c[1], "'%s'" % c[0])
		assert_true(UIGlyph.has(b.get_meta("glyph", "")), "with an icon")
		var lit: Color = (b.get_theme_stylebox("normal") as StyleBoxFlat).bg_color
		assert_true(lit.a >= idle.a + 0.3, "and it is brighter than at rest (%.2f vs %.2f)" % [lit.a, idle.a])
	Events.interact_prompt.emit("")
	assert_eq(b.text, "상호", "nothing there: its own name")
	assert_near((b.get_theme_stylebox("normal") as StyleBoxFlat).bg_color.a, idle.a, 0.001, "at rest again")
	Events.interact_prompt.emit("E · 탐사정 (보급 · 행성·지역 이동)")
	assert_eq(got[0].interact_label.text, "탐사정 (보급 · 행성·지역 이동)", "the line over the tools says what it is; the button how")

## The label is read every frame by the world: the same prompt again changes nothing (no new styles).
func test_the_same_prompt_again_costs_nothing() -> void:
	var tc = (await _hud(P.DEVICES[1]))[2]
	tc.set_prompt("E · 탐사정")
	var sb: StyleBox = tc.buttons["interact"].get_theme_stylebox("normal")
	tc.set_prompt("E · 탐사정")
	assert_true(tc.buttons["interact"].get_theme_stylebox("normal") == sb, "the same style")

# ------------------------------------------------------------------ tools
func test_every_tool_has_its_name() -> void:
	for d in P.DEVICES:
		var hud = (await _hud(d))[0]
		var i := 0
		for id in ["scanner", "capture", "laser"]:
			i += 1
			var tag: Label = hud._tool_tags[id]
			var full: String = {"scanner": "스캐너", "capture": "포획기", "laser": "레이저"}[id]
			assert_true(tag.is_visible_in_tree(), "%s: %s has its name" % [d[0], id])
			assert_eq(tag.text, full if d[3] else "%d %s" % [i, full], "%s: the name%s" % [d[0], "" if d[3] else " and its key"])
			var b: Button = hud.hotbar.get_node(id)
			assert_true(b.get_global_rect().grow(0.5).encloses(tag.get_global_rect()), "%s: inside its button (%s in %s)" % [d[0], tag.get_global_rect(), b.get_global_rect()])
		assert_eq(P.cut_texts(hud.hotbar, _vp), [], d[0] + ": not cut")
		assert_eq(P.small_texts(hud.hotbar, _vp, 11.0 if d[3] else 0.0), [], d[0] + ": readable")
		assert_true(hud._hot_rect.grow(1.0).encloses(hud.hotbar.get_global_rect()), "%s: the bar is where the HUD keeps it clear (%s in %s)" % [d[0], hud.hotbar.get_global_rect(), hud._hot_rect])
		await _done()
	_vp = null

# ------------------------------------------------------------------ the thumb's ring
func test_a_faint_ring_shows_where_to_walk() -> void:
	for d in P.DEVICES:
		if not d[3]:
			continue
		var got: Array = await _hud(d)
		var hud = got[0]
		var tc = got[2]
		var sz := _vp.get_visible_rect().size
		var r: Rect2 = tc.rest_rect()
		assert_true(Rect2(Vector2.ZERO, sz).encloses(r), "%s: on the screen (%s)" % [d[0], r])
		assert_true(r.get_center().x < sz.x * 0.35 and r.get_center().y > sz.y * 0.6, "%s: at the lower left (%s of %s)" % [d[0], r, sz])
		assert_false(r.intersects(hud._hot_rect), "%s: clear of the tools (%s vs %s)" % [d[0], r, hud._hot_rect])
		assert_false(r.intersects(tc.bounds()), "%s: clear of the buttons" % d[0])
		assert_false(r.intersects(Rect2(sz * 0.25, sz * 0.5)), "%s: clear of the middle" % d[0])
		assert_true(tc.shows_rest(), "%s: there while no thumb walks" % d[0])
		_finger(0, r.get_center(), true)
		assert_false(tc.shows_rest(), "%s: a thumb on it: the stick itself" % d[0])
		_finger(0, r.get_center(), false)
		assert_true(tc.shows_rest(), "%s: lifted: the ring again" % d[0])
		await _done()
	_vp = null

# ------------------------------------------------------------------ no keys
## A word that names a key: "Space", "Esc", "Enter", "WASD", or a lone capital beside Korean words.
static func keys_in(text: String) -> Array:
	var out := []
	for m in RegEx.create_from_string("(?<![A-Za-z0-9°])(Space|Esc|Enter|Tab|Shift|WASD|[A-Z])(?![A-Za-z0-9₂])").search_all(text):
		out.append("%s (…%s…)" % [m.get_string(), text.substr(maxi(0, m.get_start() - 12), 26)])
	return out

func test_the_hud_names_no_key_on_a_touch_screen() -> void:
	var got: Array = await _hud(P.DEVICES[0])
	var hud = got[0]
	Events.interact_prompt.emit("E · 유황 동굴 진입")
	Events.quiz_ready.emit()
	Events.science_note.emit("acid")
	hud.open_menu(true)
	hud._process(0.1)
	assert_eq(keys_in(P.texts(hud, false)), [], "no key in the HUD")
	assert_eq(keys_in(P.texts(got[2], false)), [], "nor on the buttons")
	_vp.queue_free()
	got = await _hud(P.DEVICES[9])
	Events.interact_prompt.emit("E · 유황 동굴 진입")
	assert_true(got[0].interact_label.text.begins_with("E · "), "a keyboard reads its key")

func test_swimming_names_the_button_not_the_key() -> void:
	var pl = PlayerScript.new()
	for s in [[0, false, false], [-1, false, false], [0, true, false], [0, true, true], [1, true, false]]:
		var touch: String = pl.swim_words(s[0], s[1], s[2], 30.0, true)
		assert_eq(keys_in(touch), [], "touch: %s" % touch)
		assert_false(pl.swim_words(s[0], s[1], s[2], 30.0, false).contains("점프 버튼"), "a keyboard has no 점프 button")
	assert_true(pl.swim_words(-1, true, false, 30.0, true).contains("점프"), "how to come up: 점프")
	assert_true(pl.swim_words(0, false, false, 30.0, true).contains("아래를 보며"), "how to dive")
	assert_true(pl.swim_words(-1, true, false, 30.0, false).contains("Space"), "a keyboard: Space")
	pl.free()

func test_hints_follow_how_the_player_plays() -> void:
	assert_false(InputMode.by_touch(), "a computer: keys")
	var got: Array = await _hud(["touch laptop", 1280, 720, false])
	assert_false(InputMode.by_touch(), "a touch laptop too")
	var tc = TouchScript.new()
	tc.world = got[1]
	got[1].add_child(tc)
	_finger(0, Vector2(300, 400), true)
	assert_true(InputMode.by_touch(), "until a finger plays")
	_finger(0, Vector2(300, 400), false)
	P.off()
	assert_false(InputMode.by_touch(), "(forgotten)")
