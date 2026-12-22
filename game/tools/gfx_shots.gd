extends SceneTree
## v4.8 §G: many fixed viewpoints in one run (before / after pictures of the graphics).
##   xvfb-run -a -s "-screen 0 1920x1200x24" tools/godot.sh --path game --rendering-driver opengl3
##       -s res://tools/gfx_shots.gd -- <spec.json> <out dir> [only: name filter]
## spec: [{"planet": "pyro", "region": "main", "quality": "high", "phone": false, "time": "noon",
##         "weather": "clear", "size": [1280, 720], "shots": [["land"], ["vista", x, z, yaw, pitch, height]]}, ...]
## "planet": "cave:glacies" builds the cave, "warp:pyro" the warp there. A shot with a name alone is the
## landing view; in a cave ["name", "room", n, yaw, pitch] stands in its n-th room. Pictures are <planet>_<quality|phone>_<shot name>.png. The world is built without the
## loading screen, HUD and warm-up (headless_fast), so a run is short.

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var spec: Array = JSON.parse_string(FileAccess.get_file_as_string(a[0]))
	var out: String = a[1]
	var only: String = a[2] if a.size() > 2 else ""
	DirAccess.make_dir_recursive_absolute(out)
	root.get_node("GameState").save_path = "user://gfx_shots_save.json"
	for s in spec:
		await _scene(s, out, only)
	quit()

func _scene(s: Dictionary, out: String, only: String) -> void:
	var phone: bool = s.get("phone", false)
	var quality: String = "low" if phone else s.get("quality", "high")
	var planet: String = s["planet"]
	var tag := "%s_%s" % [planet.replace(":", "_"), "phone" if phone else quality]
	if s.has("tag"):
		tag = s["tag"]
	var shots: Array = s["shots"].filter(func(sh): return only == "" or (tag + "_" + str(sh[0])).contains(only))
	if shots.is_empty():
		return
	var size: Array = s.get("size", [1560, 720] if phone else [1280, 720])
	root.size = Vector2i(int(size[0]), int(size[1]))
	for i in 3:
		await process_frame   # (the window takes its size a frame later)
	load("res://scripts/world/render_budget.gd").mobile_override = 1 if phone else 0   # (loaded at run time: it needs the autoloads)
	var gs = root.get_node("GameState")
	gs.reset()
	gs.quality = quality
	gs.run_seed = int(s.get("seed", 1234))
	gs.forced_time = s.get("time", "")
	seed(77)   # wandering, particles: the same dice in both runs
	if planet.begins_with("warp:"):
		await _warp(planet.substr(5), s, shots, out, tag)
		return
	var cave := planet.begins_with("cave:")
	var w: Node = load("res://scripts/cave/cave_world.gd" if cave else "res://scripts/world/planet_world.gd").new()
	w.headless_fast = true
	root.add_child(w)
	await process_frame
	if cave:
		w.build(planet.substr(5))
	else:
		await w.load_planet(planet, s.get("region", "main"))
		w.sky.locked = true   # the weather stays as asked
		w.sky.set_weather(s.get("weather", "clear"), true)
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	for sh in shots:
		if cave and sh.size() > 2 and str(sh[1]) == "room":   # [name, "room", n, yaw, pitch]: from the edge of a cave's n-th room
			var rooms: Array = w.layout["cells"].keys().filter(func(k): return w.layout["cells"][k]["room"])
			var c: Vector2 = CaveHeight.cell_center(rooms[int(sh[2]) % rooms.size()])
			var a := deg_to_rad(float(sh[3]))
			c += Vector2(sin(a), cos(a)) * 6.0
			sh = [sh[0], c.x, c.y, sh[3], sh[4], 1.7]
		if sh.size() > 1:
			var x := float(sh[1])
			var z := float(sh[2])
			var y: float = float(sh[5]) if sh.size() > 5 else 1.6
			w.player.global_position = Vector3(x, (0.0 if sh.size() > 6 else w.hf.height_at(x, z)) + y, z)   # 7th: an absolute height
			w.player.set_look(deg_to_rad(float(sh[3])), deg_to_rad(float(sh[4])))
			if not cave and w.get("ground_cover") != null:
				w.ground_cover.fill_all(w.player.global_position)
		for i in int(s.get("frames", 14)):
			await process_frame
		for l in w.find_children("*", "Label3D", true, false):
			l.visible = false   # name tags
		await process_frame
		await process_frame
		_save(out, tag, str(sh[0]))
		if OS.get_environment("GFX_INFO") != "":
			print("%s_%s draws %d tris %d" % [tag, sh[0], root.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
				root.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)])
	w.queue_free()
	await process_frame
	await process_frame

func _warp(target: String, s: Dictionary, shots: Array, out: String, tag: String) -> void:
	set_meta("warp_target", target)
	set_meta("warp_region", "main")
	var w = load("res://scenes/warp.tscn").instantiate()
	root.add_child(w)
	for sh in shots:   # [name, frames to wait]
		for i in int(sh[1]):
			await process_frame
		_save(out, tag, str(sh[0]))
	w.queue_free()
	await process_frame

func _save(out: String, tag: String, shot: String) -> void:
	var path := "%s/%s_%s.png" % [out, tag, shot]
	root.get_texture().get_image().save_png(path)
	print("saved ", path)
