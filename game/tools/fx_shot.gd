extends SceneTree
## Screenshots of the v3.2 effects (spec §4), rendered for real (shaders do not compile headless):
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/fx_shot.gd -- <mode> <out.png> [args]
## (FX_QUALITY=low in the environment renders the low-quality versions; FX_STATS=1 prints the warp frame's
## draw calls and triangles)
## modes:
##   warp <target[:region]> <seconds> [from[:region]] [WxH]   the warp scene at that time (charge < 1 s, then jump, arrival);
##                                             the same planet as "from" shows the short region flight
##   laser <planet> <species|-> <dist> [WxH]   firing at a creature placed ahead ("-": at the ground, dist 1 = released)
##   capture <planet> <species> <progress|resist> [WxH]  capture field + spiral at that progress
##   captured <planet> <species> [frames]      right after a capture: dissolve particles + HUD card
##   scan <planet> <species> <dist> [WxH]      scanner cone and segmented ring
##   ship <yaw°> <pitch°> <distance m> [WxH]   the v4.1 warp ship (arcadia.glb) alone in a studio light
##                                             (yaw 0 = from behind, 90 = from the port side)

const Species = preload("res://data/species.gd")

func _size(a: Array, i: int) -> Vector2i:
	if a.size() > i and a[i].contains("x"):
		return Vector2i(int(a[i].get_slice("x", 0)), int(a[i].get_slice("x", 1)))
	return Vector2i(1280, 720)

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var mode: String = a[0]
	var out: String = a[1]
	var gs = root.get_node("GameState")
	gs.reset()
	gs.forced_time = "afternoon"
	if OS.get_environment("FX_QUALITY") != "":
		gs.quality = OS.get_environment("FX_QUALITY")   # e.g. FX_QUALITY=low
	if mode == "ship":
		_ship_shot(a)
		return
	if mode == "warp":
		root.size = Vector2i(1280, 720)
		var from: String = a[4] if a.size() > 4 else "novaterra"   # v4: "planet:region" for regions
		gs.current_planet = from.get_slice(":", 0)
		gs.current_region = from.get_slice(":", 1) if from.contains(":") else "main"
		set_meta("warp_target", a[2].get_slice(":", 0))
		set_meta("warp_region", a[2].get_slice(":", 1) if a[2].contains(":") else "main")
		var vp := SubViewport.new()   # any canvas size (portrait phones too)
		vp.size = _size(a, 5)
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(vp)
		var w = load("res://scenes/warp.tscn").instantiate()
		w.change_scene = false
		vp.add_child(w)
		await process_frame
		w.set_process(false)
		var until := float(a[3])
		while w._t < until - 0.001:
			w.advance(minf(1.0 / 60.0, until - w._t))
			await process_frame
		for i in 3:
			await process_frame
		await process_frame
		if OS.get_environment("FX_STATS") != "":   # draw calls and triangles of the saved frame
			var vrid := vp.get_viewport_rid()
			print("stats draw_calls=%d primitives=%d objects=%d" % [
				RenderingServer.viewport_get_render_info(vrid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
				RenderingServer.viewport_get_render_info(vrid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
				RenderingServer.viewport_get_render_info(vrid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME)])
		vp.get_texture().get_image().save_png(out)
		print("saved ", out)
		quit()
		return
	var size_i: int = {"laser": 5, "capture": 5, "captured": 5, "scan": 5}[mode]
	root.size = _size(a, size_i)
	gs.visited[a[2]] = true   # no first-landing cards over the shot
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet(a[2])
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	w.sky.set_weather("clear", true)
	for i in 20:
		await process_frame
	if a[3] == "-":   # laser at the ground: sparks and scorch marks
		w.player.set_look(w.player.yaw, -0.42)
		w.select_tool("laser")
		w.tools.holding = true
		for i in 30:
			if i == 15:
				w.player.set_look(w.player.yaw + 0.12, -0.42)   # sweep: a trail of marks
			await process_frame
		if a[4] == "1":   # release: the scorch marks alone
			w.tools.holding = false
			await create_timer(1.6).timeout   # the embers cool to dark marks
		_save(out)
		return
	var c = load("res://scripts/creatures/creature.gd").new()
	c.player = w.player
	w.add_child(c)
	var sp: Dictionary = Species.by_id(a[3])
	var dist := float(a[4]) if mode in ["laser", "scan"] else 7.0
	var cam: Camera3D = w.player.camera
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var p: Vector3 = w.player.global_position + fwd * dist + Vector3(fwd.z, 0, -fwd.x) * 0.6
	c.setup(sp, Vector3(p.x, w.hf.height_at(p.x, p.z), p.z), w.hf, w.hf.water_level, 0.0)
	c.set_process(false)
	w.creatures.append(c)
	var eye: Vector3 = cam.global_position
	var look: Vector3 = c.aim_point() - eye
	w.player.set_look(atan2(-look.x, -look.z), atan2(look.y, Vector2(look.x, look.z).length()) - 0.04)
	var t = w.tools
	match mode:
		"laser":
			w.select_tool("laser")
			t.holding = true
			for i in 26:
				c.hp = maxf(c.hp, float(sp["max_hp"]) * 0.62)   # keep it standing for the shot
				await process_frame
		"scan":
			w.select_tool("scanner")
			t.holding = true
			for i in 30:
				await process_frame
		"capture":
			if a[4] != "resist":
				c.hp = float(sp["max_hp"]) * 0.3
			w.select_tool("capture")
			t.holding = true
			c.capture_progress = 0.0 if a[4] == "resist" else float(a[4])
			var keep: float = c.capture_progress
			for i in 30:
				c.capture_progress = keep   # hold the shot at this progress
				await process_frame
		"captured":
			w.select_tool("capture")
			t.holding = true
			c.capture_progress = 0.97
			for i in 30:
				await process_frame
				if c.state == "captured":
					break
			t.holding = false
			for i in int(a[4]) if a.size() > 4 and not a[4].contains("x") else 9:
				await process_frame
	_save(out)

## The warp ship alone in a studio light: ship <out.png> <yaw°> <pitch°> <distance m> [WxH]
## (yaw 0 = from behind, 90 = from the port side; the ship flies toward -Z as in the warp scene).
func _ship_shot(a: Array) -> void:
	root.size = _size(a, 5)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#0b1220")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.5, 0.62)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = false   # Compatibility glow lifts the whole backdrop in this studio set
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.0
	env.glow_intensity = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38, -35, 0)
	key.light_energy = 1.6
	root.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-10, 160, 0)
	rim.light_energy = 0.8
	rim.light_color = Color("#9ad7ff")
	root.add_child(rim)
	var ship: Node3D = (load("res://assets/models/ship/arcadia.glb") as PackedScene).instantiate()
	ship.rotation.y = PI
	root.add_child(ship)
	var yaw := deg_to_rad(float(a[2]))
	var pitch := deg_to_rad(float(a[3]))
	var dist := float(a[4])
	var cam := Camera3D.new()
	cam.fov = 40
	cam.far = 500.0
	root.add_child(cam)
	var dir := Vector3(-sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	cam.look_at_from_position(dir * dist + Vector3(0, 0.3, 0), Vector3(0, 0.3, 0))
	for i in 12:
		await process_frame
	_save(a[1])

func _save(out: String) -> void:
	await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out)
	quit()
