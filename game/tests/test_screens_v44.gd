extends "res://tests/test_case.gd"
## v4.4 B1 bug hunt — screens and touch: the touch buttons and the HUD panels on phones, tablets and
## desktops (portrait and landscape, inside the safe area), finger sizes on the screen, and the
## fingers (moving, looking and pressing at once, a finger that starts on a button, menus, focus
## loss, orientation change, a finger used again at once).

const HUDScript = preload("res://scripts/ui/hud.gd")
const TouchScript = preload("res://scripts/player/touch_controls.gd")

## The game canvas in CSS px (the screen minus the notch / home-indicator safe areas — the shell keeps
## the canvas inside them): [name, css width, css height].
const SCREENS := [
	["iPhone SE 1st portrait", 320, 568], ["iPhone SE portrait", 375, 667], ["iPhone SE landscape", 667, 375],
	["iPhone 14 portrait", 390, 763], ["iPhone 14 landscape", 750, 369],
	["iPhone Pro Max portrait", 430, 839], ["iPhone Pro Max landscape", 814, 409],
	["iPad portrait", 820, 1136], ["iPad landscape", 1180, 776], ["iPad 10.2 landscape", 1080, 766],
	["Android portrait", 412, 915], ["Android landscape", 915, 412],
	["touch laptop 1280", 1280, 720], ["desktop 1920", 1920, 1080], ["4:3 window", 1024, 768],
	# review I2: near-square screens (h/w 1.0-1.2: foldables, split views) and a Galaxy Z Fold outer screen in landscape
	["square window", 800, 800], ["near-square 1.03", 700, 720], ["Fold inner, Chrome bar", 673, 731], ["phone split view", 412, 450],
	["near-square 1.17", 700, 817], ["near-square 1.2", 690, 828], ["Fold outer landscape", 653, 280],
]
const MIN_CSS := 44.0   # the smallest finger target (CSS px)

func after_each(_t) -> void:
	UIStyle.css_override = 0.0

## The logical canvas (short side 720, project setting) for a canvas of css_w x css_h CSS px.
static func logical(css_w: float, css_h: float) -> Vector2:
	var k := 720.0 / minf(css_w, css_h)
	return Vector2(roundf(css_w * k), roundf(css_h * k))

func _hud_on(sz: Vector2, css: float) -> Array:
	UIStyle.css_override = css
	var vp := SubViewport.new()
	vp.size = Vector2i(sz)
	tree.root.add_child(vp)
	var hud = HUDScript.new()
	vp.add_child(hud)
	var tc = TouchScript.new()
	vp.add_child(tc)
	tc.visible = true
	if hud.has_method("attach_touch"):
		hud.attach_touch(tc)
	await tree.process_frame
	hud.apply_layout(sz)
	return [vp, hud, tc]

## Everything the HUD shows at once on a busy moment: toasts, a hazard warning, a science note, the
## lens-quiz notice, an interact prompt and a target readout.
func _busy(hud) -> void:
	hud.counters.text = "도감 12/119 · 코어 1/5\n1850 CR · 920 SP · 화물 3"   # two lines, as in a world
	Events.toast.emit("표본 등록 · 용암 도롱뇽")
	Events.toast.emit("기상 변화: 산성비 — 바위 그늘에서 기다리세요")
	Events.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
	Events.science_note.emit("acid")
	Events.quiz_ready.emit()
	Events.interact_prompt.emit("E · 탐사정 (보급 · 행성·지역 이동)")
	Events.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)

func _touch_buttons(tc) -> Array:
	return tc.find_children("*", "Button", true, false)

func _panels(hud) -> Dictionary:
	var out := {}
	out["status"] = hud._left.get_child(0).get_global_rect()
	out["mission"] = hud._left.get_child(1).get_global_rect()
	out["radar"] = hud._radar.get_global_rect()
	for b in hud.hotbar.get_children():
		out["hotbar " + b.name] = b.get_global_rect()
	if hud.compass.visible:
		out["compass"] = hud.compass.get_global_rect()
	for c in [hud.warn_band, hud.science_card, hud.quiz_toast, hud.interact_label]:
		if c.is_visible_in_tree():
			out[String(c.name) if c != hud.interact_label else "prompt"] = c.get_global_rect()
	var i := 0
	for t in hud.toast_box.get_children():
		if t.visible:
			out["toast %d" % i] = Rect2(t.global_position, t.size)
		i += 1
	return out

# The known bug: on an iPhone in landscape the touch "사용" button sat under the radar panel (the HUD
# draws over the touch layer). On every screen the touch buttons stay on the canvas, clear of every
# HUD panel, toast, card and the hotbar, and clear of each other.
func test_touch_buttons_clear_of_every_hud_panel() -> void:
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		var got: Array = await _hud_on(sz, css)
		var hud = got[1]
		_busy(hud)
		for i in 4:
			await tree.process_frame
		await tree.create_timer(0.5).timeout   # toasts slide in
		var panels := _panels(hud)
		var btns := _touch_buttons(got[2])
		assert_eq(btns.size(), 3, "%s: three touch buttons" % s[0])
		for b in btns:
			var r: Rect2 = b.get_global_rect()
			assert_true(Rect2(Vector2.ZERO, sz).encloses(r), "%s: %s on the canvas (%s in %s)" % [s[0], b.text, r, sz])
			for k in panels:   # clear of: at least a 10 px gap (the HUD keeps 12 between its pieces)
				assert_false(r.grow(10.0).intersects(panels[k]), "%s: %s clear of the %s (%s vs %s)" % [s[0], b.text, k, r, panels[k]])
			for o in btns:
				if o != b:
					assert_false(r.intersects(o.get_global_rect()), "%s: %s clear of %s" % [s[0], b.text, o.text])
		got[0].queue_free()
		await tree.process_frame

# Finger-sized: every touch button, every HUD menu button (지도, 터미널, 손전등, 조작) and the buttons
# on the education card and the quiz notice are at least 44 CSS px on the screen once the touch
# controls are up (a 48 px button on a 720 px canvas is 25 CSS px on a phone in landscape).
func test_touch_targets_are_finger_sized() -> void:
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		var got: Array = await _hud_on(sz, css)
		var hud = got[1]
		_busy(hud)
		for i in 3:
			await tree.process_frame
		var targets: Array = _touch_buttons(got[2])
		targets.append_array(hud._radar.find_children("*", "Button", true, false))
		targets.append_array(hud.science_card.find_children("*", "Button", true, false))
		targets.append_array(hud.quiz_toast.find_children("*", "Button", true, false))
		for b in targets:
			var css_size: Vector2 = b.get_global_rect().size * css
			assert_true(css_size.x >= MIN_CSS - 0.5 and css_size.y >= MIN_CSS - 0.5, "%s: '%s' is %.0fx%.0f CSS px (at least %d)" % [s[0], b.text, css_size.x, css_size.y, MIN_CSS])
		got[0].queue_free()
		await tree.process_frame

# The HUD panels themselves never overlap on these screens either (with the touch controls up). In
# portrait the education card covers the top panels for its few seconds on purpose (v4.2 §3: below
# them it would cover the middle of the view).
func test_hud_panels_do_not_overlap_with_touch() -> void:
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		var got: Array = await _hud_on(sz, minf(s[1], s[2]) / 720.0)
		var hud = got[1]
		_busy(hud)
		for i in 4:
			await tree.process_frame
		await tree.create_timer(0.5).timeout
		var panels := _panels(hud)
		var keys := panels.keys()
		for i in keys.size():
			assert_true(Rect2(Vector2.ZERO, sz).encloses(panels[keys[i]].grow(-1.0)), "%s: the %s on the canvas (%s)" % [s[0], keys[i], panels[keys[i]]])
			for j in range(i + 1, keys.size()):
				var a: String = keys[i]
				var b: String = keys[j]
				if a.begins_with("hotbar") and b.begins_with("hotbar"):
					continue
				if a.begins_with("toast") and b.begins_with("toast"):
					continue
				if hud._mode == "portrait" and "ScienceCard" in [a, b] and (a in ["status", "mission", "radar"] or b in ["status", "mission", "radar"]):
					continue
				# near-square screens (review I2): no room under the panels; the notices cover the left column
				var notice := func(k: String) -> bool: return k.begins_with("toast") or k == "QuizToast"
				if hud._mode == "portrait" and sz.y < sz.x * 1.25 and ((notice.call(a) and b in ["status", "mission"]) or (notice.call(b) and a in ["status", "mission"])):
					continue
				assert_false(panels[a].intersects(panels[b]), "%s: the %s and the %s overlap (%s vs %s)" % [s[0], a, b, panels[a], panels[b]])
		got[0].queue_free()
		await tree.process_frame

## v4.8: the rocket suit's fuel row makes the vitals one row taller: on an iPhone SE the science card under
## them ran 6 px into the hazard band.
func test_the_card_keeps_off_the_band_with_a_rocket_suit() -> void:
	GameState.reset()
	GameState.set_item("rocket_suit", 4)
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		var got: Array = await _hud_on(sz, minf(s[1], s[2]) / 720.0)
		var hud = got[1]
		_busy(hud)
		for i in 4:
			await tree.process_frame
		await tree.create_timer(0.3).timeout
		assert_true(hud.rocket_box.visible, "%s: the fuel row" % s[0])
		var band: Rect2 = hud.warn_band.get_global_rect()
		var card: Rect2 = hud.science_card.get_global_rect()
		assert_false(band.intersects(card), "%s: the card %s keeps off the band %s" % [s[0], card, band])
		got[0].queue_free()
		await tree.process_frame
	GameState.reset()

# ------------------------------------------------------------------ fingers
class StubPlayer extends RefCounted:
	var yaw := 0.0
	var pitch := 0.0
	var input_move := Vector2.ZERO
	var touch_jump := false
	var touch_jump_held := false
	var controls_enabled := true
	func add_look(dx: float, dy: float) -> void:
		yaw -= dx
		pitch -= dy

class StubWorld extends Node:
	var player := StubPlayer.new()
	var hud = null
	var ui_open := false
	var tool_on := false
	var interacts := 0
	func set_tool_active(on: bool) -> void:
		tool_on = on
	func interact() -> void:
		interacts += 1

var _old_size := Vector2i.ZERO

func _touch_world() -> Array:
	_old_size = tree.root.size
	tree.root.size = Vector2i(1280, 720)
	await tree.process_frame
	var w := StubWorld.new()
	tree.root.add_child(w)
	var tc = TouchScript.new()
	tc.world = w
	w.add_child(tc)
	await tree.process_frame
	tc.visible = true
	await tree.process_frame
	return [w, tc]

func _done(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	tree.root.size = _old_size
	await tree.process_frame

func _touch(index: int, pos: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = pos
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

func _drag(index: int, from: Vector2, to: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = to
	e.relative = to - from
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

func _centre(tc, act: String) -> Vector2:
	for b in _touch_buttons(tc):
		if b.name == act or b.text == {"use": "사용", "interact": "상호", "jump": "점프"}[act]:
			return b.get_global_rect().get_center()
	return Vector2.ZERO

# Moving with the left thumb and pressing 점프 / 사용 with the right one at the same time.
func test_buttons_work_while_moving() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	var tc = got[1]
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 440))
	assert_true(w.player.input_move.y > 0.5, "the left thumb walks forward (%s)" % w.player.input_move)
	var jump := _centre(tc, "jump")
	await _touch(1, jump, true)
	assert_true(w.player.touch_jump_held, "a second finger holds 점프 while walking")
	await _touch(1, jump, false)
	assert_false(w.player.touch_jump_held, "and lets it go")
	var use := _centre(tc, "use")
	await _touch(2, use, true)
	assert_true(w.tool_on, "a third finger fires the tool while walking")
	await _touch(2, use, false)
	assert_false(w.tool_on, "and stops it")
	assert_true(w.player.input_move.y > 0.5, "still walking")
	await _touch(0, Vector2(200, 440), false)
	assert_eq(w.player.input_move, Vector2.ZERO, "the thumb lifted: standing")
	await _done(w)

# A finger that starts on 점프 or 상호 and slides does not turn the view, and leaves the view to another
# finger; a finger on 사용 aims while it slides (hold to fire, slide to aim).
func test_a_finger_on_a_button_is_the_buttons() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	var tc = got[1]
	var jump := _centre(tc, "jump")
	await _touch(0, jump, true)
	await _drag(0, jump, jump + Vector2(-60, -30))
	assert_near(w.player.yaw, 0.0, 1e-6, "sliding off 점프 does not turn the view")
	assert_true(w.player.touch_jump_held, "점프 stays held while the finger is down")
	var before: float = w.player.yaw
	await _touch(1, Vector2(900, 300), true)
	await _drag(1, Vector2(900, 300), Vector2(980, 300))
	assert_true(absf(w.player.yaw - before) > 0.1, "another finger on the right half turns the view while 점프 is held (%.3f)" % (w.player.yaw - before))
	await _touch(1, Vector2(980, 300), false)
	await _touch(0, jump + Vector2(-60, -30), false)
	assert_false(w.player.touch_jump_held, "점프 let go where the finger lifted")
	var yaw: float = w.player.yaw
	var inter := _centre(tc, "interact")
	await _touch(0, inter, true)
	assert_eq(w.interacts, 1, "상호 interacts")
	await _drag(0, inter, inter + Vector2(50, 0))
	assert_near(w.player.yaw, yaw, 1e-6, "sliding on 상호 does not turn the view")
	await _touch(0, inter + Vector2(50, 0), false)
	var use := _centre(tc, "use")
	await _touch(0, use, true)
	await _drag(0, use, use + Vector2(-80, 0))
	assert_true(w.tool_on, "사용 fires")
	assert_true(absf(w.player.yaw - yaw) > 0.1, "and aims while the finger slides")
	await _touch(0, use + Vector2(-80, 0), false)
	assert_false(w.tool_on, "and stops on lift")
	await _done(w)

# A finger keeps its job when it crosses the middle of the screen.
func test_a_finger_crossing_the_middle_keeps_its_job() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	await _touch(0, Vector2(500, 400), true)
	await _drag(0, Vector2(500, 400), Vector2(800, 400))
	assert_true(w.player.input_move.x > 0.9, "the joystick finger walks right after crossing (%s)" % w.player.input_move)
	assert_near(w.player.yaw, 0.0, 1e-6, "and does not turn the view")
	await _touch(0, Vector2(800, 400), false)
	await _touch(1, Vector2(800, 300), true)
	await _drag(1, Vector2(800, 300), Vector2(400, 300))
	assert_true(absf(w.player.yaw) > 0.5, "the view finger turns after crossing to the left")
	assert_eq(w.player.input_move, Vector2.ZERO, "and does not walk")
	await _touch(1, Vector2(400, 300), false)
	await _done(w)

# A menu (terminal, map, help, story dialogue) takes the screen: a drag that scrolls it must not turn
# the view behind it, and a thumb that was walking lets go.
func test_menus_let_go_of_the_fingers() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 420))
	await _touch(1, Vector2(900, 300), true)
	w.ui_open = true
	await tree.process_frame
	await _drag(1, Vector2(900, 300), Vector2(900, 100))
	assert_near(w.player.pitch, 0.0, 1e-6, "scrolling a menu does not turn the view behind it")
	assert_eq(w.player.input_move, Vector2.ZERO, "the walking thumb is let go when a menu opens")
	await _touch(2, Vector2(1000, 400), true)
	await _drag(2, Vector2(1000, 400), Vector2(1100, 400))
	assert_near(w.player.yaw, 0.0, 1e-6, "a new finger on an open menu does not turn the view")
	await _touch(2, Vector2(1100, 400), false)
	await _touch(1, Vector2(900, 100), false)
	await _touch(0, Vector2(200, 420), false)
	w.ui_open = false
	await tree.process_frame
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 420))
	assert_true(w.player.input_move.y > 0.5, "after the menu the joystick works again")
	await _touch(0, Vector2(200, 420), false)
	await _done(w)

# Switching apps (focus lost: the browser may never send the lift) and turning the phone let go of
# every finger and held button: no walking on by itself, no laser stuck on.
func test_focus_loss_and_rotation_let_go() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	var tc = got[1]
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 420))
	await _touch(1, _centre(tc, "use"), true)
	assert_true(w.tool_on and w.player.input_move.length() > 0.5, "walking and firing")
	tc.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_eq(w.player.input_move, Vector2.ZERO, "focus lost: the joystick lets go")
	assert_false(w.tool_on, "focus lost: the tool stops")
	await _touch(1, Vector2(0, 0), false)
	await _touch(0, Vector2(0, 0), false)
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 420))
	tree.root.size = Vector2i(720, 1280)   # the phone turns
	await tree.process_frame
	await tree.process_frame
	assert_eq(w.player.input_move, Vector2.ZERO, "rotation: the joystick lets go")
	await _touch(0, Vector2(0, 0), false)
	await _done(w)

# A finger lifted and put down again at once can come back with the same index before its lift was
# seen: the new touch starts fresh (a joystick from the new spot, or the view on the other side).
func test_a_quick_retouch_starts_fresh() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(260, 500))
	# the lift is lost; the same finger index lands on the right half
	await _touch(0, Vector2(900, 400), true)
	assert_eq(w.player.input_move, Vector2.ZERO, "the old joystick is let go")
	await _drag(0, Vector2(900, 400), Vector2(960, 400))
	assert_true(absf(w.player.yaw) > 0.1, "the new touch turns the view")
	assert_eq(w.player.input_move, Vector2.ZERO, "and does not walk")
	await _touch(0, Vector2(960, 400), false)
	await _done(w)

# ------------------------------------------------------------------ menus on a phone
## Labels of `box` that are cut: their text is wider than the label (clip_text) or the label is
## pushed past the box's right edge.
func _cut_labels(box: Control) -> Array:
	var out := []
	for l in box.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text == "":
			continue
		var f: Font = l.get_theme_font("font")
		var w: float = f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
		var r: Rect2 = l.get_global_rect()
		if l.autowrap_mode == TextServer.AUTOWRAP_OFF and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and w > r.size.x + 1.0:
			out.append("'%s' %.0f px in %.0f" % [l.text, w, r.size.x])
		elif r.end.x > box.get_global_rect().end.x + 1.0:
			out.append("'%s' past the edge" % l.text)
	return out

# The terminal's heading row on a phone in portrait cut its title mid-word ("아르카디아 E") right
# against the credits. Every heading fits (or steps aside) on every screen, and no two overlap.
func test_terminal_heading_fits_every_screen() -> void:
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		UIStyle.css_override = minf(s[1], s[2]) / 720.0
		UIStyle.fit_fingers(null, true)   # finger-sized buttons (as at boot on a phone or tablet)
		var vp := SubViewport.new()
		vp.size = Vector2i(sz)
		tree.root.add_child(vp)
		var term = load("res://scripts/ui/terminal.gd").new()
		vp.add_child(term)
		term.visible = true
		term._badge.text = "%d CR  %d SP" % [1850, 920]
		for i in 3:
			await tree.process_frame
		var head: Control = term._frame.get_child(0).get_child(0)
		assert_eq(_cut_labels(head), [], "%s: terminal heading text cut" % s[0])
		var kids: Array = head.get_children().filter(func(c): return c.is_visible_in_tree())
		for i in kids.size():
			for j in range(i + 1, kids.size()):
				assert_false(kids[i].get_global_rect().grow(-1.0).intersects(kids[j].get_global_rect().grow(-1.0)), "%s: heading pieces overlap" % s[0])
		assert_true(head.get_global_rect().end.x <= sz.x, "%s: the heading row on the screen" % s[0])
		var rail: Control = term._rail
		assert_true(rail.get_global_rect().end.x <= sz.x + 1.0 and rail.get_global_rect().end.y <= sz.y + 1.0, "%s: the tabs on the screen (%s)" % [s[0], rail.get_global_rect()])
		vp.queue_free()
		await tree.process_frame
	UIStyle.fit_fingers(null, false)

# The map's heading and legend ran under its close button on a phone in portrait.
func test_map_legend_clear_of_its_close_button() -> void:
	for s in SCREENS:
		var sz := logical(s[1], s[2])
		var vp := SubViewport.new()
		vp.size = Vector2i(sz)
		tree.root.add_child(vp)
		var w = load("res://tests/test_map_help_v48.gd").MapWorld.new()   # v4.8: the legend is made of what the world has
		vp.add_child(w)
		var m = load("res://scripts/ui/world_map.gd").new()
		m.world = w
		w.add_child(m)
		m.toggle()
		for i in 3:
			await tree.process_frame
		var close: Rect2 = m.close_button.get_global_rect()
		var map: Rect2 = m._map.get_global_rect()
		for c in [m._info, m._legend]:
			var r: Rect2 = c.get_global_rect()
			assert_false(r.intersects(close), "%s: %s runs under the close button (%s vs %s)" % [s[0], c.name, r, close])
			assert_true(r.end.x <= sz.x and close.end.x <= sz.x, "%s: %s and close button on the screen" % [s[0], c.name])
			assert_false(r.intersects(map), "%s: %s stays off the map (%s vs %s)" % [s[0], c.name, r, map])   # (v4.8: beside it on a wide screen)
		vp.queue_free()
		await tree.process_frame

const PHONES := [["iPhone SE 1st portrait", 320, 568], ["iPhone 14 portrait", 390, 763], ["iPhone 14 landscape", 750, 369], ["Android landscape", 915, 412]]

## Every visible button under `n`: at least 44 CSS px each way, and on the screen (sz).
func _check_buttons(n: Node, sz: Vector2, css: float, what: String) -> void:
	for b in n.find_children("*", "BaseButton", true, false):
		if not b.is_visible_in_tree():
			continue
		var r: Rect2 = b.get_global_rect()
		var cs := r.size * css
		assert_true(cs.x >= MIN_CSS - 0.5 and cs.y >= MIN_CSS - 0.5, "%s: '%s' is %.0fx%.0f CSS px" % [what, b.get("text"), cs.x, cs.y])
		assert_true(r.position.x >= -1.0 and r.end.x <= sz.x + 1.0, "%s: '%s' runs off the screen (%s)" % [what, b.get("text"), r])

# Menus on a phone: the terminal (every tab, the academy quiz), the map and help close buttons, the
# sound settings, a story dialogue's choices and the death screen are finger-sized (a 48 px button on
# the 720 px canvas is about 25 CSS px on a phone), and none runs off the screen.
func test_menu_buttons_are_finger_sized_on_phones() -> void:
	GameState.reset()
	for s in PHONES:
		var sz := logical(s[1], s[2])
		var css := minf(s[1], s[2]) / 720.0
		UIStyle.css_override = css
		UIStyle.fit_fingers(null, true)
		var vp := SubViewport.new()
		vp.size = Vector2i(sz)
		tree.root.add_child(vp)
		var term = load("res://scripts/ui/terminal.gd").new()
		vp.add_child(term)
		term.visible = true
		for t in ["shop", "codex", "mission", "academy", "academy:quiz", "planet", "warp"]:
			var tab: String = t
			if t.begins_with("academy:"):
				term.academy_view = t.substr(8)
				tab = "academy"
			term.show_tab(tab)
			for i in 3:
				await tree.process_frame
			_check_buttons(term._frame, sz, css, "%s terminal %s" % [s[0], t])
		var snd = load("res://scripts/ui/sound_panel.gd").new()
		term.add_child(snd)
		await tree.process_frame
		await tree.process_frame
		_check_buttons(snd, sz, css, "%s sound settings" % s[0])
		var m = load("res://scripts/ui/world_map.gd").new()
		vp.add_child(m)
		m.visible = true
		var help = load("res://scripts/ui/help_panel.gd").new()
		vp.add_child(help)
		help.visible = true
		var hud = HUDScript.new()
		vp.add_child(hud)
		await tree.process_frame
		hud._on_died("유독가스")
		var dp = load("res://scripts/ui/dialogue_panel.gd").new()
		vp.add_child(dp)
		dp.setup([{"name": "리라", "title": "분석관", "text": "신호가 잡혔어요. 어떻게 할까요?"}], [{"text": "신호를 따라간다"}, {"text": "탐사정으로 돌아간다"}, {"text": "렌즈에게 분석을 맡긴다"}], hud)
		dp._finish_typing()
		for i in 3:
			await tree.process_frame
		for pair in [[m, "map"], [help, "help"], [hud.death_panel, "death screen"], [dp, "dialogue"]]:
			_check_buttons(pair[0], sz, css, "%s %s" % [s[0], pair[1]])
		assert_true(dp.box.get_global_rect().end.y <= sz.y + 1.0, "%s: the dialogue's choices on the screen (%s)" % [s[0], dp.box.get_global_rect()])
		assert_true(Rect2(Vector2.ZERO, sz).encloses(help._panel.get_global_rect()), "%s: the help panel on the screen (%s in %s)" % [s[0], help._panel.get_global_rect(), sz])
		vp.queue_free()
		await tree.process_frame
		var tv := SubViewport.new()
		tv.size = Vector2i(sz)
		tree.root.add_child(tv)
		var title = load("res://scenes/title.tscn").instantiate()
		title.standalone = true
		tv.add_child(title)
		for i in 3:
			await tree.process_frame
		_check_buttons(title, sz, css, "%s title" % s[0])
		tv.queue_free()
		await tree.process_frame
	UIStyle.fit_fingers(null, false)

# The interact prompt names the E key; with the touch controls up it names no key: v4.8 the button itself
# lights up and takes the name of the thing (test_touch_v48), so the prompt is what happens alone.
func test_interact_prompt_names_the_touch_button() -> void:
	assert_eq(HUDScript.prompt_text("E · 탐사정 (보급 · 행성·지역 이동)", true), "탐사정 (보급 · 행성·지역 이동)", "touch: no key")
	assert_eq(HUDScript.prompt_text("E · 탐사정 (보급 · 행성·지역 이동)", false), "E · 탐사정 (보급 · 행성·지역 이동)", "keyboard: E")
	assert_eq(HUDScript.prompt_text("", true), "", "no prompt")
	var got: Array = await _hud_on(Vector2(1463, 720), 0.5125)
	Events.interact_prompt.emit("E · 지표로 나가기")
	assert_eq(got[1].interact_label.text, "지표로 나가기", "the HUD shows the touch wording once the touch controls are up")
	got[0].queue_free()
	await tree.process_frame


# A hidden page (another app, the iOS home screen, closing the tab) is a focus loss for the whole game
# (the web engine reports only the canvas's focus): the touch controls let go, the worlds save.
func test_a_hidden_page_is_a_focus_loss() -> void:
	var got: Array = await _touch_world()
	var w: StubWorld = got[0]
	await _touch(0, Vector2(200, 500), true)
	await _drag(0, Vector2(200, 500), Vector2(200, 420))
	assert_true(w.player.input_move.length() > 0.5, "walking")
	WebHooks.page_shown(tree, false)
	assert_eq(w.player.input_move, Vector2.ZERO, "the page hidden: the joystick lets go")
	WebHooks.page_shown(tree, true)
	await _touch(0, Vector2(200, 420), false)
	await _done(w)

# A story dialogue takes the bottom of the screen: the touch buttons stepped out from under its top
# edge on a phone in landscape. They go away with the hotbar while it is up, and come back after.
func test_touch_buttons_step_aside_for_a_dialogue() -> void:
	var got: Array = await _hud_on(Vector2(1463, 720), 0.5125)
	var hud = got[1]
	var tc = got[2]
	hud.dialogue_mode(true)
	assert_false(tc.visible, "no touch buttons under a dialogue")
	hud.dialogue_mode(false)
	assert_true(tc.visible, "back after it")
	got[0].queue_free()
	await tree.process_frame

# On a phone or tablet the touch buttons waited for the first touch: a player landing saw no way to
# move or jump, and the HUD changed its layout under the first finger. Handheld devices show them at
# once (touch-screen laptops still wait: they may be played with a mouse).
func test_phones_show_the_touch_buttons_at_once() -> void:
	for handheld in [1, 0]:
		InputMode._handheld = handheld
		var vp := SubViewport.new()
		vp.size = Vector2i(1463, 720)
		tree.root.add_child(vp)
		var w := StubWorld.new()
		vp.add_child(w)
		var hud = HUDScript.new()
		w.add_child(hud)
		w.hud = hud
		var tc = TouchScript.new()
		tc.world = w
		w.add_child(tc)
		await tree.process_frame
		await tree.process_frame
		assert_eq(tc.visible, handheld == 1, "handheld %d: touch buttons shown at once" % handheld)
		assert_eq(hud.touch == tc, handheld == 1, "handheld %d: the HUD lays out for them" % handheld)
		vp.queue_free()
		await tree.process_frame
	InputMode.reset()

# ------------------------------------------------------------------ review fixes (v4.4)
## A spot inside `r` that no visible button (nor the radar map, which opens the full map) covers.
func _free_spot(r: Rect2, blockers: Array) -> Vector2:
	for gy in [0.5, 0.25, 0.75, 0.1, 0.9]:
		for gx in [0.5, 0.25, 0.75, 0.1, 0.9]:
			var p := r.position + r.size * Vector2(gx, gy)
			if not blockers.any(func(b): return (b as Rect2).has_point(p)):
				return p
	return Vector2(-1, -1)

# I1: the HUD's cards and bars are not controls: a finger that lands on the quiz notice, an education
# card, a toast, the hazard band or a status bar still moves or looks (they were MOUSE_FILTER_STOP
# PanelContainers and ProgressBars, so the GUI took the touch and the joystick never started; the
# quiz notice sits mid-screen for 10 s after a landing).
func test_hud_panels_let_fingers_through() -> void:
	for s in [["iPhone 14 landscape", 750, 369], ["iPhone 14 portrait", 390, 763], ["iPad landscape", 1180, 776]]:
		var sz := logical(s[1], s[2])
		UIStyle.css_override = minf(s[1], s[2]) / 720.0
		_old_size = tree.root.size
		tree.root.size = Vector2i(sz)
		await tree.process_frame
		var w := StubWorld.new()
		tree.root.add_child(w)
		var hud = HUDScript.new()
		w.add_child(hud)
		w.hud = hud
		var tc = TouchScript.new()
		tc.world = w
		w.add_child(tc)
		await tree.process_frame
		tc.visible = true
		hud.attach_touch(tc)
		for round in 2:
			if round == 0:
				_busy(hud)
			else:   # the picture card (it waits while a science note is open)
				hud._close_note()
				Events.info_card.emit("설계자의 벽화", "별길의 두 번째 관문을 가리키는 그림이다. 네 개의 원은 성계의 코어를 뜻한다.", "")
			for i in 4:
				await tree.process_frame
			await tree.create_timer(0.5).timeout
			var blockers: Array = []
			for b in hud.find_children("*", "BaseButton", true, false) + tc.find_children("*", "BaseButton", true, false):
				if b.is_visible_in_tree():
					blockers.append(b.get_global_rect())
			blockers.append(hud.minimap.get_global_rect())
			var panels := _panels(hud)
			if hud.info_card.is_visible_in_tree():
				panels["InfoCard"] = hud.info_card.get_global_rect()
			for k in panels:
				if k.begins_with("hotbar") or k == "compass":
					continue
				var at := _free_spot(panels[k], blockers)
				if at.x < 0.0:
					continue
				await _touch(7, at, true)
				var owned: bool = tc._move_id == 7 or tc._look_id == 7
				assert_true(owned, "%s: a finger on the %s at %s starts the joystick or the view" % [s[0], k, at])
				await _touch(7, at, false)
		w.queue_free()
		await tree.process_frame
		tree.root.size = _old_size
		await tree.process_frame

# Review M3: the save made as the page hides is copied to localStorage; at boot a copy newer than the
# slot file (its saved_at) wins, an older one or garbage never does.
func test_a_hidden_page_save_copy_wins_only_when_newer() -> void:
	var older := JSON.stringify({"saved_at": 100.0, "credits": 1})
	var newer := JSON.stringify({"saved_at": 200.0, "credits": 2})
	assert_true(WebHooks.mirror_is_newer(newer, older), "the hide-time copy is newer than the last autosave on disk")
	assert_false(WebHooks.mirror_is_newer(older, newer), "a later save on disk wins over an old copy")
	assert_false(WebHooks.mirror_is_newer(newer, newer), "the same save: nothing to do")
	assert_true(WebHooks.mirror_is_newer(newer, ""), "no file yet: the copy")
	assert_false(WebHooks.mirror_is_newer("", older), "no copy")
	assert_false(WebHooks.mirror_is_newer("{not json", older), "a broken copy never wins")

