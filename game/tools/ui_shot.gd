extends SceneTree
## UI screenshots: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/ui_shot.gd -- <screen> <out.png> [width height]
## screen: title | hud | terminal:<tab> | death

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var screen := a[0] if a.size() > 0 else "title"
	var out := a[1] if a.size() > 1 else "user://ui.png"
	var sz := Vector2i(int(a[2]), int(a[3])) if a.size() > 3 else Vector2i(1280, 720)
	root.size = sz
	var gs = root.get_node("GameState")
	gs.reset()
	gs.credits = 1850
	gs.science = 920
	gs.owned["heat_coat"] = true
	if screen == "title":
		var t = load("res://scenes/title.tscn").instantiate()
		t.standalone = true
		root.add_child(t)
	else:
		var w = load("res://scripts/world/planet_world.gd").new()
		root.add_child(w)
		await process_frame
		await w.load_planet("novaterra" if screen.begins_with("terminal") else "pyro")
		w.player.controls_enabled = false
		w.player.set_physics_process(false)
		var ev = root.get_node("Events")
		if screen == "hud":
			ev.hazard_warning.emit("lava_bomb", 6.0, "화산탄 낙하 — 바위 뒤로 대피")
			ev.toast.emit("표본 등록 · 용암 도롱뇽")
			ev.toast.emit("기상 변화: 산성비")
			ev.target_info.emit("용암 도롱뇽", "거리 12.4m · 스캔 64%", 0.64)
			ev.interact_prompt.emit("E · 탐사정 (보급 · 행성 이동)")
		elif screen == "death":
			gs.died.emit("유독가스")
		else:
			ev.open_terminal.emit(screen.get_slice(":", 1))
	for i in 30:
		await process_frame
	if screen == "hud":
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
	quit()
