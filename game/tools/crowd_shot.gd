extends SceneTree
## Market crowd shot (v4.2): xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/crowd_shot.gd
##   -- out.png cam_x cam_z cam_height target_x target_z target_height sim_seconds [fov] [quality]
## Loads Nova Terra (noon), lets the crowd run sim_seconds, then looks from the camera point at the target.

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0]
	root.size = Vector2i(1280, 720)
	var gs = root.get_node("GameState")
	gs.reset()
	gs.run_seed = 1234
	gs.forced_time = "noon"
	if a.size() > 9:
		gs.quality = a[9]
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet("novaterra")
	if w.get("hud") != null:
		w.hud.visible = false
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	var cam_p := Vector3(float(a[1]), 0, float(a[2]))
	cam_p.y = w.hf.height_at(cam_p.x, cam_p.z) + float(a[3])
	var tgt := Vector3(float(a[4]), 0, float(a[5]))
	tgt.y = w.hf.height_at(tgt.x, tgt.z) + float(a[6])
	w.player.global_position = cam_p + Vector3(0, -1.0, 0)
	w.player.visible = false
	var c = w.find_child("Crowd", true, false)
	c.set_process(false)
	var sim := float(a[7])
	var steps := int(sim * 30.0)
	for k in steps:
		c._process(1.0 / 30.0)
	c.set_process(true)
	var cam := Camera3D.new()
	cam.fov = float(a[8]) if a.size() > 8 else 50.0
	cam.far = 2000.0
	root.add_child(cam)
	cam.look_at_from_position(cam_p, tgt)
	cam.make_current()
	for i in 20:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out, " ", c.stats())
	quit()
