extends "res://tests/test_case.gd"
## v4.5.2 S1 — iPhone: the warp tab of the terminal did not scroll. Godot's ScrollContainer scrolls by
## a finger drag (on a touch screen), but the drag goes up from the control the finger lands on, and
## cards (PanelContainer) and buttons stop it there (MOUSE_FILTER_STOP). The warp tab is planet cards
## from edge to edge, so nothing scrolled once the line above them went by. Inside a scroll box,
## cards and buttons now pass the drag on; a tap still presses a button.
## Headless has no touch screen: Input.emulate_touch_from_mouse makes Godot report one.

const PictureCard = preload("res://scripts/ui/picture_card.gd")

var _old_size := Vector2i.ZERO

func _phone() -> void:
	_old_size = tree.root.size
	Input.emulate_touch_from_mouse = true
	UIStyle.css_override = 390.0 / 720.0
	tree.root.size = Vector2i(720, 1409)   # iPhone 14 portrait, 720 px across
	await tree.process_frame

func _restore() -> void:
	Input.emulate_touch_from_mouse = false
	UIStyle.css_override = 0.0
	tree.root.size = _old_size
	await tree.process_frame

func _ev(e: InputEvent) -> void:
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await tree.process_frame

## A finger lands at `at`, slides `dy` px in ten steps and lifts.
func _swipe(at: Vector2, dy: float) -> void:
	var t := InputEventScreenTouch.new()
	t.position = at
	t.pressed = true
	await _ev(t)
	var p := at
	for i in 10:
		var d := InputEventScreenDrag.new()
		d.relative = Vector2(0, dy / 10.0)
		p += d.relative
		d.position = p
		d.velocity = Vector2(0, dy * 6.0)
		await _ev(d)
	var u := InputEventScreenTouch.new()
	u.position = p
	await _ev(u)
	for i in 3:
		await tree.process_frame

func _scroll_of(term) -> ScrollContainer:
	return term._content.get_parent()

func test_the_warp_tab_scrolls_from_a_card_and_a_button() -> void:
	await _phone()
	assert_true(DisplayServer.is_touchscreen_available(), "a touch screen (emulated)")
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("warp")
	for i in 4:
		await tree.process_frame
	var scroll := _scroll_of(term)
	var vb := scroll.get_v_scroll_bar()
	assert_true(vb.max_value - vb.page > 400.0, "the warp tab is longer than the screen (%.0f more)" % (vb.max_value - vb.page))
	var box := scroll.get_global_rect()
	var card: Control = term._content.find_children("*", "PanelContainer", true, false)[0]
	var chip: Button = term._content.find_children("*", "Button", true, false).filter(func(b): return box.encloses(b.get_global_rect()) and not b.disabled)[0]
	var presses := [0]
	chip.pressed.connect(func(): presses[0] += 1)
	var spots := {"a planet card": card.get_global_rect().position + Vector2(card.size.x * 0.5, 40.0), "a region button": chip.get_global_rect().get_center()}
	for what in spots:
		scroll.scroll_vertical = 0
		await tree.process_frame
		await _swipe(spots[what], -400.0)
		assert_true(scroll.scroll_vertical > 200, "a finger on %s scrolls the list (%d px)" % [what, scroll.scroll_vertical])
	assert_eq(presses[0], 0, "sliding over the region button does not press it")
	scroll.scroll_vertical = 0
	await tree.process_frame
	await _swipe(chip.get_global_rect().get_center(), 0.0)
	assert_eq(presses[0], 1, "a tap on it still does")
	term.queue_free()
	await _restore()

## Every scroll box a finger reads through: nothing inside it stops the drag (its own scroll bars
## drag the list themselves).
func _stoppers(n: Node) -> Array:
	var out := []
	for sc in n.find_children("*", "ScrollContainer", true, false):
		for c in sc.find_children("*", "Control", true, false):
			if (c as Control).mouse_filter == Control.MOUSE_FILTER_STOP and not c is ScrollBar:
				out.append("%s (%s)" % [c.name, c.get_class()])
	return out

func test_no_scroll_box_stops_a_finger() -> void:
	await _phone()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("shop")
	for t in term.TABS:
		term.show_tab(t[0])
		for i in 2:
			await tree.process_frame
		var s := _stoppers(term)
		assert_true(s.is_empty(), "terminal tab %s: %s" % [t[0], s.slice(0, 6)])
	term.queue_free()
	var title = load("res://scripts/ui/title.gd").new()
	title.standalone = true
	tree.root.add_child(title)
	for i in 2:
		await tree.process_frame
	var st := _stoppers(title)
	assert_true(st.is_empty(), "title: %s" % [st.slice(0, 6)])
	title.queue_free()
	var help := HelpPanel.new()
	tree.root.add_child(help)
	help.open()
	await tree.process_frame
	var sh := _stoppers(help)
	assert_true(sh.is_empty(), "help: %s" % [sh.slice(0, 6)])
	help.queue_free()
	var host := Control.new()
	tree.root.add_child(host)
	var card: Control = PictureCard.open(host, "water_cycle", "elementary")
	for i in 3:
		await tree.process_frame
	var sp := _stoppers(card)
	assert_true(sp.is_empty(), "picture card: %s" % [sp.slice(0, 6)])
	host.queue_free()
	await _restore()

## Taps on a finger: down at `at`, small slides `wobble`, up where it ended.
func _tap(at: Vector2, wobble: Array) -> void:
	var t := InputEventScreenTouch.new()
	t.position = at
	t.pressed = true
	await _ev(t)
	var p := at
	for w in wobble:
		var d := InputEventScreenDrag.new()
		d.relative = w
		p += w
		d.position = p
		await _ev(d)
	var u := InputEventScreenTouch.new()
	u.position = p
	await _ev(u)
	for i in 2:
		await tree.process_frame

func _counted(term) -> Array:
	var presses := [0]
	for b in term._content.find_children("*", "Button", true, false):
		(b as Button).pressed.connect(func(): presses[0] += 1)
	return presses

# Final review C1: the scroll box began a scroll at the first pixel a finger moved (Godot's deadzone is
# 0), and a scroll that begins lets go of the button under the finger: a real tap wobbles a pixel or
# two, so taps on the list's buttons often did nothing. A tap that wobbles a few pixels still presses;
# a swipe still scrolls without pressing.
func test_a_wobbly_tap_still_presses() -> void:
	await _phone()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("warp")
	for tab in ["warp", "shop"]:
		term.show_tab(tab)
		for i in 3:
			await tree.process_frame
		var scroll := _scroll_of(term)
		var box := scroll.get_global_rect()
		var b: Button = term._content.find_children("*", "Button", true, false).filter(func(x): return box.encloses(x.get_global_rect()) and not x.disabled)[0]
		var presses := [0]
		var label := b.text   # (a press may rebuild the tab)
		b.pressed.connect(func(): presses[0] += 1)
		await _tap(b.get_global_rect().get_center(), [Vector2(0, 2), Vector2(1, -1), Vector2(0, 3)])
		assert_eq(presses[0], 1, "%s tab: a tap that wobbles 4 px presses \"%s\"" % [tab, label])
		assert_eq(scroll.scroll_vertical, 0, "%s tab: and does not scroll" % tab)
	term.queue_free()
	await _restore()

# Final review I1: a finger that stops a gliding list (after a flick) also pressed the button it came
# down on — a 구입, a 워프 or a quiz answer. The tap that stops the glide presses nothing; the next does.
func test_a_tap_that_stops_a_glide_presses_nothing() -> void:
	await _phone()
	var term = load("res://scripts/ui/terminal.gd").new()
	tree.root.add_child(term)
	term.open("warp")
	for i in 4:
		await tree.process_frame
	var scroll := _scroll_of(term)
	var box := scroll.get_global_rect()
	var presses := _counted(term)
	var start := box.position + Vector2(box.size.x * 0.5, box.size.y * 0.8)
	await _swipe(start, -240.0)   # a flick: the list glides on
	var y0 := scroll.scroll_vertical
	await tree.process_frame
	assert_true(scroll.scroll_vertical != y0, "the list glides after the flick (%d → %d)" % [y0, scroll.scroll_vertical])
	var b: Button = term._content.find_children("*", "Button", true, false).filter(func(x): return box.grow_individual(0, -40, 0, -40).encloses(x.get_global_rect()) and not x.disabled)[0]   # (v4.8: a planet's header is as wide as the list)
	await _tap(b.get_global_rect().get_center(), [])
	assert_eq(presses[0], 0, "the tap that stops the glide presses nothing")
	var y1 := scroll.scroll_vertical
	for i in 3:
		await tree.process_frame
	assert_eq(scroll.scroll_vertical, y1, "the glide stopped")
	if not is_instance_valid(b):   # (pressed: the tab was rebuilt)
		presses = _counted(term)
		presses[0] = 0
		b = term._content.find_children("*", "Button", true, false).filter(func(x): return box.grow_individual(0, -40, 0, -40).encloses(x.get_global_rect()) and not x.disabled)[0]
	await _tap(b.get_global_rect().get_center(), [])
	assert_eq(presses[0], 1, "the next tap presses")
	term.queue_free()
	await _restore()
