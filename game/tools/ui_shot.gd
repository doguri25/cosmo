extends SceneTree
## UI screenshots: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/ui_shot.gd -- <screen> <out.png> [width height [flags]]
## screen: title | title_story | intro | hud | hud_calm | hud_note | hud_min | note | terminal:<tab> | quiz | map | help |
##         death | cave | warp | dialogue:<role>:<node id> | ending:<role> (story mode, v4)
## v4.5: hud = a busy moment (alert, note, quiz notice, toasts, target, prompt); hud_calm = landed, nothing
##   else; hud_note = landed with the science note banner; hud_min = the busy moment in the minimal HUD mode
## flags (v4.4, comma separated): touch (the touch controls on screen, as after the first touch),
##   css=<CSS px per canvas px> (a phone: e.g. 0.5125 for an iPhone in landscape; sizes finger targets)

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var screen := a[0] if a.size() > 0 else "title"
	var out := a[1] if a.size() > 1 else "user://ui.png"
	var sz := Vector2i(int(a[2]), int(a[3])) if a.size() > 3 else Vector2i(1280, 720)
	var flags := (a[4] if a.size() > 4 else "").split(",")
	for f in flags:
		if f.begins_with("css="):   # UIStyle loaded at run time: class names that use autoloads do not compile in a -s script
			var us = load("res://scripts/ui/ui_style.gd")
			us.css_override = float(f.substr(4))
			us.fit_fingers(root, true)
	root.size = sz
	var gs = root.get_node("GameState")
	gs.reset()
	gs.credits = 1850
	gs.science = 920
	gs.owned["heat_coat"] = true
	var saved_mode: String = gs.hud_mode   # v4.5: shots start in the full HUD; hud_min puts it back after
	gs.hud_mode = "full"
	if screen.begins_with("ending"):   # a role's ending screen, second paragraph, stills cross-faded
		var role := screen.get_slice(":", 1)
		gs.start_story(role)
		var book = load("res://scripts/story/story_book.gd")
		var e = load("res://scripts/ui/story_ending.gd").new()
		root.add_child(e)
		e.setup(role, book.branch(role, gs.story["vars"]))
		e.advance()
		await create_timer(3.0).timeout
	elif screen == "intro":
		root.add_child(load("res://scenes/intro.tscn").instantiate())
		await create_timer(2.5).timeout
	elif screen == "warp":   # the warp scene a few seconds in (its HUD over the jump)
		gs.current_planet = "novaterra"
		set_meta("warp_target", "aether")
		var wp = load("res://scenes/warp.tscn").instantiate()
		wp.change_scene = false
		root.add_child(wp)
		await create_timer(4.0).timeout
	elif screen == "cave":
		var cw = load("res://scripts/cave/cave_world.gd").new()
		root.add_child(cw)
		await process_frame
		cw.build("glacies")
		_touch(cw, flags)
		for i in 60:
			await process_frame
	elif screen.begins_with("title"):
		var t = load("res://scenes/title.tscn").instantiate()
		t.standalone = true
		root.add_child(t)
		if screen == "title_story":   # spec v4 §9: the mode choice with story mode picked
			await process_frame
			t.select_mode("story")
			t.select_role("explorer")
	else:
		var w = load("res://scripts/world/planet_world.gd").new()
		root.add_child(w)
		await process_frame
		await w.load_planet("novaterra" if screen.begins_with("terminal") or screen.begins_with("dialogue") or screen == "quiz" else "pyro")
		w.player.controls_enabled = false
		w.player.set_physics_process(false)
		_touch(w, flags)
		var ev = root.get_node("Events")
		if screen == "map":
			ev.open_map.emit()
		elif screen == "help":
			ev.open_help.emit()
		elif screen == "quiz":
			ev.open_terminal.emit("academy:quiz")
		elif screen == "note" or screen == "hud_note":
			ev.science_note.emit("acid")
		elif screen == "hud" or screen == "hud_min":
			if screen == "hud_min" and w.hud.has_method("set_hud_mode"):
				w.hud.set_hud_mode("minimal")
			ev.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
			ev.toast.emit("표본 등록 · 용암 도롱뇽")
			ev.toast.emit("기상 변화: 산성비")
			ev.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)
			ev.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
		elif screen == "death":
			gs.died.emit("유독가스")
		elif screen.begins_with("dialogue"):   # a story scene over the paused world
			for i in 60:   # let the HUD slide in first (the director waits for a calm moment too)
				await process_frame
			var role := screen.get_slice(":", 1)
			gs.start_story(role)
			gs.current_planet = "novaterra"
			var d = root.get_node("Story").director
			d.world_override = w
			var n: Dictionary = load("res://scripts/story/story_book.gd").node(role, screen.get_slice(":", 2))   # loaded at run time: class names that use autoloads do not compile in a -s script
			d._pause_world(w)
			d.panel = load("res://scripts/ui/dialogue_panel.gd").new()
			d.panel.finished.connect(d._on_panel_finished)
			d.add_child(d.panel)
			d._play(n)
			for i in 40:
				if d.panel.waiting_choice():
					break
				d.panel.advance()
		elif screen.begins_with("terminal"):
			ev.open_terminal.emit(screen.get_slice(":", 1))
	for i in 30:
		await process_frame
	if screen == "hud" or screen == "hud_min":
		# late events so tweens and timers have not faded them by capture time
		var ev2 = root.get_node("Events")
		ev2.science_note.emit("acid")
		ev2.toast.emit("표본 등록 · 용암 도롱뇽")
		ev2.toast.emit("기상 변화: 산성비")
		ev2.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
		await create_timer(0.6).timeout
		ev2.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
	for i in 10:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out)
	if gs.hud_mode != saved_mode:
		gs.set_hud_mode(saved_mode)
	quit()

## v4.4: the touch controls as a phone shows them after the first touch (flag "touch").
func _touch(w: Node, flags: PackedStringArray) -> void:
	if not "touch" in flags:
		return
	var tc = load("res://scripts/player/touch_controls.gd").new()
	tc.world = w
	w.add_child(tc)
	w.set("touch", tc)
	tc.show_controls()
