extends SceneTree
## Preview models side by side: xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3
##   -s res://tools/model_shot.gd -- out.png yaw_deg res://a.glb res://b.glb ...
## Models face +Z; yaw 0 looks at their fronts.

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0]
	var yaw := deg_to_rad(float(a[1]))
	root.size = Vector2i(1280, 720)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#1b2333")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 30, 0)
	sun.light_energy = 1.4
	root.add_child(sun)
	var n := a.size() - 2
	for i in n:
		var m: Node3D = (load(a[i + 2]) as PackedScene).instantiate()
		m.position = Vector3((i - (n - 1) * 0.5) * 1.0, 0, 0)
		m.rotation.y = yaw
		root.add_child(m)
	var cam := Camera3D.new()
	cam.fov = 40
	root.add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.0, 3.6), Vector3(0, 0.75, 0))
	for i in 10:
		await process_frame
	root.get_texture().get_image().save_png(out)
	quit()
