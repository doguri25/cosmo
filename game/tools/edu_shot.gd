extends SceneTree
## v4.5 §3 screenshots of the picture cards:
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 --resolution <w>x<h> -s res://tools/edu_shot.gd -- <screen> <out.png> [w h [flags]]
##   (--resolution sets the window: without it the shot is 1280×720 whatever w h say. <out.png> is relative to
##   game/, so pass an absolute path.)
## screen: card:<concept> (a picture card over the world) | card_quiz:<quiz id> (its picture question)
##         | gallery (the academy's "그림 도감") | quiz:<quiz id> (the academy quiz) | banner:<concept> (a field card)
## flags (comma separated): css=<CSS px per canvas px> (a phone: 0.5125 for an iPhone 14 in landscape),
##   level=<elementary|middle|high>, placeholders (the generated stand-in pictures of the tests, in user://,
##   for when the real renders are not in yet).

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var screen := a[0] if a.size() > 0 else "card:water_cycle"
	var out := a[1] if a.size() > 1 else "user://edu.png"
	var sz := Vector2i(int(a[2]), int(a[3])) if a.size() > 3 else Vector2i(1280, 720)
	var flags := (a[4] if a.size() > 4 else "").split(",")
	var level := "elementary"
	for f in flags:
		if f.begins_with("css="):   # loaded at run time: class names that use autoloads do not compile in a -s script
			var us = load("res://scripts/ui/ui_style.gd")
			us.css_override = float(f.substr(4))
			us.fit_fingers(root, true)
		elif f.begins_with("level="):
			level = f.substr(6)
		elif f == "placeholders":
			load("res://tests/picture_fixtures.gd").install()
	root.size = sz
	var gs = root.get_node("GameState")
	gs.reset()
	gs.edu_level = level
	gs.credits = 1850
	gs.science = 920
	for c in ["water_cycle", "seasons", "food_chain", "gravity", "volcanoes", "acid_base"]:
		gs.cards_seen[c] = true
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet("aether")
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	for i in 30:
		await process_frame
	var ev = root.get_node("Events")
	var arg := screen.get_slice(":", 1)
	if screen.begins_with("card_quiz"):
		var q: Dictionary = load("res://data/education.gd").question(arg)
		var card = w.open_picture_card(q["concept"])
		await process_frame
		card.show_quiz(arg)
	elif screen.begins_with("card"):
		w.open_picture_card(arg)
	elif screen == "gallery":
		ev.open_terminal.emit("academy:concepts")
	elif screen.begins_with("quiz"):
		gs.pending_quiz = [arg]
		ev.open_terminal.emit("academy:quiz")
	elif screen.begins_with("banner"):
		var fc = load("res://scripts/ui/field_cards.gd")
		fc.reset()
		for i in 8:   # the landing's own notes step aside
			w.hud.close_note_by_interact()
		gs.seen_notes.erase("field:" + arg)
		gs.cards_seen.erase(arg)
		fc.queue = [arg]
		fc.tick(w, w.hud, fc.GAP + fc.SETTLE)
	for i in 40:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out)
	quit()
