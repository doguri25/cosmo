extends SceneTree
## In-world close-up of creatures (v4.2 creature models): loads a planet like tools/shot.gd, then sets
## the given species down in front of the camera (in the planet's own light, fog and sky).
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/creature_world_shot.gd --
##       <planet> out.png x z yaw_deg pitch_deg height time species@dist@angle_deg[@lift_m[@turn_deg[@pose]]] ...
## pose (v4.4 horrors): "open" opens a split face wide, "head<deg>" turns the head that far.
## angle: 0 = straight ahead, + = to the right; lift raises fliers / floaters above the ground; turn
## rotates the creature from facing the camera. Env SHOT_SEED=n (default 1234), SHOT_QUALITY=low|high.

const Species := preload("res://data/species.gd")

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	root.size = Vector2i(1280, 720)
	var gs = root.get_node("GameState")
	gs.reset()
	gs.run_seed = int(OS.get_environment("SHOT_SEED")) if OS.get_environment("SHOT_SEED").is_valid_int() else 1234
	if OS.get_environment("SHOT_QUALITY") in ["high", "low"]:
		gs.quality = OS.get_environment("SHOT_QUALITY")
	if a.size() > 7 and a[7] != "" and a[7] != "-":
		gs.forced_time = a[7]
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet(a[0])
	var x := float(a[2])
	var z := float(a[3])
	var yaw := deg_to_rad(float(a[4]))
	w.player.global_position = Vector3(x, w.hf.height_at(x, z) + float(a[6]), z)
	w.player.set_look(yaw, deg_to_rad(float(a[5])))
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	if w.get("hud") != null:
		w.hud.visible = false
	var cam: Vector3 = w.player.global_position
	for spec in a.slice(8):
		var p: PackedStringArray = spec.split("@")
		var sp: Dictionary = Species.by_id(p[0])
		if sp.is_empty():
			push_error("unknown species " + p[0])
			continue
		var ang := yaw - deg_to_rad(float(p[2]))
		var fwd := Vector3(-sin(ang), 0, -cos(ang))
		var pos := cam + fwd * float(p[1])
		pos.y = w.hf.height_at(pos.x, pos.z) + (float(p[3]) if p.size() > 3 else 0.0)
		var script_path := "res://scripts/creatures/horror_creature.gd" if sp.has("horror") else "res://scripts/creatures/creature.gd"
		var c: Node3D = load(script_path).new()   # (loaded at run time: it needs the autoloads)
		c.player = w.player
		w.add_child(c)
		c.setup(sp, pos, w.hf, w.hf.water_level, 0.0)
		var pose := p[5] if p.size() > 5 else ""
		if pose == "open" and c.get("_face_l") != null:
			c._face_l.rotation.y = 0.85
			c._face_r.rotation.y = -0.85
		elif pose.begins_with("head") and c.get("head") != null:
			c.head.rotation.y = deg_to_rad(float(pose.substr(4)))
		var to_cam := cam - pos
		c.rotation.y = atan2(to_cam.x, to_cam.z) + (deg_to_rad(float(p[4])) if p.size() > 4 else 0.0)
		c.process_mode = Node.PROCESS_MODE_DISABLED   # hold the pose where it was set down
		w.creatures.append(c)
	for i in 2:
		await process_frame
	for l in w.find_children("*", "Label3D", true, false):
		l.visible = false   # the creature name tags would cover the models
	for i in 28:
		await process_frame
	root.get_texture().get_image().save_png(a[1])
	print("saved ", a[1])
	quit()
