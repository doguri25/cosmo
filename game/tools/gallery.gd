extends SceneTree
## Renders a contact sheet of generated models: xvfb-run -a tools/godot.sh --path game -s res://tools/gallery.gd -- <group> <out.png>

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var group := args[0] if args.size() > 0 else "creatures"
	var out := args[1] if args.size() > 1 else "user://gallery.png"
	var root3d := Node3D.new()
	root.add_child(root3d)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.08, 0.1, 0.14)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.55, 0.6)
	env.environment = e
	root3d.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -30, 0)
	root3d.add_child(sun)
	var dir := "res://assets/models/%s" % group if group != "thirdparty" else "res://assets/thirdparty"
	var files: Array = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".glb"):
			files.append(f)
	files.sort()
	var cols := 4
	var spacing := 9.0
	for i in files.size():
		var inst: Node3D = load(dir + "/" + files[i]).instantiate()
		var aabb := _aabb(inst)
		var s := 6.0 / maxf(0.01, maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)))
		inst.scale = Vector3.ONE * s
		inst.position = Vector3((i % cols) * spacing - spacing * (cols - 1) * 0.5 - aabb.get_center().x * s, -aabb.position.y * s, -(i / cols) * spacing - aabb.get_center().z * s)
		root3d.add_child(inst)
	var cam := Camera3D.new()
	var rows := int(ceil(files.size() / float(cols)))
	root3d.add_child(cam)
	cam.look_at_from_position(Vector3(0, 10 + rows * 4, 14), Vector3(0, 1, -(rows - 1) * spacing * 0.5))
	root.size = Vector2i(1280, 720)
	for i in 8:
		await process_frame
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("saved ", out, " ", files)
	quit()

func _aabb(n: Node) -> AABB:
	var box := AABB()
	var first := true
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = c.get_aabb()
		b = c.transform * b
		var p: Node = c.get_parent()
		while p != n and p is Node3D:
			b = p.transform * b
			p = p.get_parent()
		box = b if first else box.merge(b)
		first = false
	return box
