extends SceneTree
## Screenshot a planet: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/shot.gd -- <planet[:region]> <out.png> [x z yaw_deg pitch_deg height [menu|- [time]]]  (env SHOT_HUD=0 hides the HUD, SHOT_QUALITY=low|high, SHOT_SEED=n; v4: "aether:tidal" lands in a region)

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var planet := a[0] if a.size() > 0 else "aether"
	var out := a[1] if a.size() > 1 else "user://shot.png"
	root.size = Vector2i(1280, 720)
	root.get_node("GameState").reset()
	if OS.get_environment("SHOT_QUALITY") in ["high", "low"]:   # SHOT_QUALITY=low: the phone settings
		root.get_node("GameState").quality = OS.get_environment("SHOT_QUALITY")
	if OS.get_environment("SHOT_SEED").is_valid_int():   # SHOT_SEED=n: the same props / weather for comparisons
		root.get_node("GameState").run_seed = int(OS.get_environment("SHOT_SEED"))
	if a.size() > 8 and a[8] != "":
		root.get_node("GameState").forced_time = a[8]   # arg 9: time of day (dawn ... night)
	var w
	if planet.begins_with("cave:"):
		w = load("res://scripts/cave/cave_world.gd").new()
		root.add_child(w)
		await process_frame
		w.build(planet.substr(5))
		w.hf = w.hf
	else:
		w = load("res://scripts/world/planet_world.gd").new()
		root.add_child(w)
		await process_frame
		await w.load_planet(planet.get_slice(":", 0), planet.get_slice(":", 1) if planet.contains(":") else "main")
	if a.size() >= 6:
		var x := float(a[2]); var z := float(a[3])
		var h := float(a[6]) if a.size() > 6 else 1.6
		w.player.global_position = Vector3(x, w.hf.height_at(x, z) + h, z)
		w.player.set_look(deg_to_rad(float(a[4])), deg_to_rad(float(a[5])))
	if a.size() > 7 and a[7] != "-":   # "-" = no menu
		if a[7] == "map":
			root.get_node("Events").open_map.emit()
		elif a[7] == "help":
			root.get_node("Events").open_help.emit()
		else:
			root.get_node("Events").open_terminal.emit(a[7])
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	if OS.get_environment("SHOT_HUD") == "0" and w.get("hud") != null:   # SHOT_HUD=0: the view without the HUD
		w.hud.visible = false
	for i in 30:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out)
	quit()
