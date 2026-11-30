extends SceneTree
## Model sheet of the creature archetypes, each one set up exactly as the game does it (Creature.setup:
## species tint, rim light, model choice) and framed in its own cell.
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/creature_sheet.gd --
##       out.png [cols] [yaw_deg] [archetype ...]
## No archetypes = every ordinary archetype (the colossi have their own tool). The tint is the first
## species that uses the archetype. SHEET_SIZE=WxH changes the image size (default 1280x720).

const Species := preload("res://data/species.gd")
const COLOSSI := ["horizon_strider", "tide_chorister", "eye_cluster"]

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://creature_sheet.png"
	var cols := int(a[1]) if a.size() > 1 else 7
	var yaw := deg_to_rad(float(a[2])) if a.size() > 2 else deg_to_rad(35.0)
	var wanted: Array = a.slice(3) if a.size() > 3 else []
	var size := Vector2i(1280, 720)
	var env_size := OS.get_environment("SHEET_SIZE")
	if env_size.contains("x"):
		size = Vector2i(int(env_size.get_slice("x", 0)), int(env_size.get_slice("x", 1)))
	root.size = size
	root.get_node("GameState").reset()
	var arch: Array = []
	for k in Species.ARCHETYPES:
		if COLOSSI.has(k):
			continue
		if wanted.is_empty() or wanted.has(k):
			arch.append(k)
	var rows := int(ceil(arch.size() / float(cols)))
	var cell := Vector2i(size.x / cols, size.y / rows)
	var bg := ColorRect.new()
	bg.color = Color("#10151f")
	bg.size = size
	root.add_child(bg)
	for i in arch.size():
		var sp := _species_for(arch[i])
		var svc := SubViewportContainer.new()
		svc.position = Vector2((i % cols) * cell.x, (i / cols) * cell.y)
		svc.size = cell
		svc.stretch = true
		root.add_child(svc)
		var vp := SubViewport.new()
		vp.own_world_3d = true
		vp.size = cell
		vp.msaa_3d = Viewport.MSAA_4X
		svc.add_child(vp)
		_stage(vp)
		var c: Node3D = load("res://scripts/creatures/creature.gd").new()
		vp.add_child(c)
		c.setup(sp, Vector3.ZERO, null, 0.0, 0.0)
		c.process_mode = Node.PROCESS_MODE_DISABLED   # the pose of the model file, no wandering
		c.rotation.y = yaw
		for l in c.find_children("*", "Label3D", true, false):
			l.visible = false
		var box := _bounds(c)
		var cam := Camera3D.new()
		cam.fov = 30.0
		vp.add_child(cam)
		var centre := box.get_center()
		var r := box.size.length() * 0.5
		var tan_v := tan(deg_to_rad(cam.fov * 0.5))
		var tan_h := tan_v * float(cell.x) / float(cell.y)
		var w := maxf(box.size.x, box.size.z)   # the yawed model: either side may face the camera
		var dist := maxf(box.size.y * 0.5 / tan_v, w * 0.5 / tan_h) * 1.12 + w * 0.5
		if OS.get_environment("SHEET_FAR") == "1":   # past the far-model switch, zoomed in: shows the LOD
			var far: float = load("res://scripts/creatures/creature.gd").LOD_NEAR * maxf(1.0, float(sp.get("scale", 1.0)) / 1.5) + r + 4.0
			cam.fov = rad_to_deg(2.0 * atan(tan_v * dist / far))
			dist = far
		var dir := Vector3(0, sin(deg_to_rad(20.0)), cos(deg_to_rad(20.0)))
		var eye := centre + dir * dist
		cam.transform = Transform3D(Basis.looking_at(centre - eye, Vector3.UP), eye)
		cam.near = maxf(0.02, dist - r * 2.0)
		cam.far = dist + r * 2.0
		var lbl := Label.new()
		lbl.text = "%s  %s" % [arch[i], sp["name"]]
		lbl.add_theme_font_override("font", ModelLib.korean_font())
		lbl.add_theme_font_size_override("font_size", maxi(11, cell.y / 14))
		lbl.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))
		lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0))
		lbl.add_theme_constant_override("outline_size", 4)
		lbl.position = svc.position + Vector2(6, 2)
		root.add_child(lbl)
	for i in 12:
		await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out, "  (", arch.size(), " archetypes)")
	quit()

func _species_for(archetype: String) -> Dictionary:
	for s in Species.ALL:
		if s["archetype"] == archetype:
			return s
	return {"id": archetype, "name": archetype, "color": "#9ca3af", "archetype": archetype, "scale": 1.0, "max_hp": 50}

## Neutral daylight: key sun, cool fill, ambient — the same for the before and after sheets.
func _stage(vp: SubViewport) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#1b2333")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 35, 0)
	sun.light_energy = 1.5
	vp.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-15, -140, 0)
	fill.light_energy = 0.45
	fill.light_color = Color(0.7, 0.8, 1.0)
	vp.add_child(fill)

## Bounds in the parent's space (the tree is not running yet, so no global transforms).
func _bounds(n: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var p: Node = mi
		while p != null and p != n.get_parent():
			if p is Node3D:
				xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var b: AABB = xf * (mi as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box
