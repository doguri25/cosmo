extends SceneTree
## Screenshot a v4 disaster mid-phase (spec v4 §4):
##   xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/disaster_shot.gd -- \
##       <planet> <out.png> <event_id> <warning|active|meteor> <sim_seconds> <x> <z> <yaw_deg> <pitch_deg> [height] [time]
## Env: SHOT_HUD=0 hides the HUD, SHOT_QUALITY=low|high. The event is forced into the phase, then
## the hazard director runs sim_seconds of game time (lava flows, waves travel, strikes fall)
## while frames render, so particles are alive in the picture. "meteor" stages two strikes 45 m
## ahead instead: one just landed, one coming in. v4 screenshots:
##   pyro … volcanic_bombs active 28 10 330 137 6 26 afternoon        -> docs/screenshots/v4-eruption.jpg
##   aether … aether_tsunami active 8.0 -252 197 128 6 2.0 morning     -> v4-tsunami.jpg
##   glacies … micrometeorites meteor 0 60 80 37 6 6 noon              -> v4-meteor.jpg

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var planet: String = a[0]
	var out: String = a[1]
	var ev_id: String = a[2]
	var phase: String = a[3]
	var sim := float(a[4])
	root.size = Vector2i(1280, 720)
	var gs = root.get_node("GameState")
	gs.reset()
	if OS.get_environment("SHOT_QUALITY") in ["high", "low"]:
		gs.quality = OS.get_environment("SHOT_QUALITY")
	if a.size() > 10 and a[10] != "":
		gs.forced_time = a[10]
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet(planet)
	var x := float(a[5])
	var z := float(a[6])
	var h := float(a[9]) if a.size() > 9 else 1.6
	w.player.global_position = Vector3(x, w.hf.height_at(x, z) + h, z)
	w.player.set_look(deg_to_rad(float(a[7])), deg_to_rad(float(a[8])))
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	if OS.get_environment("SHOT_HUD") == "0" and w.get("hud") != null:
		w.hud.visible = false
	var hd = w.get_node("HazardDirector")
	hd.set_process(false)   # only the steps below advance it (rendering here is slower than real time)
	var ev = hd.event(ev_id)
	var dis = hd.disaster(ev_id)
	for p in dis.find_children("*", "CPUParticles3D", true, false):
		p.preprocess = 6.0
	if phase == "meteor":
		await _meteor_scene(w, hd, dis, ev.def, x, z, h)
	else:
		if phase == "warning":
			ev.force_warning()
		else:
			ev.force_active()
		var steps := int(sim / 0.1)
		for i in steps:
			hd._process(0.1)
			w.player.global_position = Vector3(x, w.hf.height_at(x, z) + h, z)
			if i % 4 == 0:
				await process_frame
		for i in 40:
			hd._process(1.0 / 60.0)
			await process_frame
	root.get_texture().get_image().save_png(out)
	print("saved ", out, " — ", hd.status_text().replace("\n", " | "))
	quit()

## Phase "meteor": two strikes 45 m ahead of the camera — the first has just hit (flash, debris,
## a fresh crater), the second is a fireball halfway down its slanted path, in view.
func _meteor_scene(w, hd, dis, d: Dictionary, x: float, z: float, h: float) -> void:
	var cam: Camera3D = w.player.camera
	var fwd := -cam.global_basis.z
	fwd = Vector3(fwd.x, 0, fwd.z).normalized()
	var right := Vector3(-fwd.z, 0, fwd.x)
	var target := Vector3(x, 0, z) + fwd * 45.0
	target.y = w.hf.height_at(target.x, target.z)
	hd._spawn_strike(d, target, w.player)
	for i in 42:
		hd._process(1.0 / 30.0)
		w.player.global_position = Vector3(x, w.hf.height_at(x, z) + h, z)
		await process_frame
	var second := target + right * 22.0 + fwd * 10.0
	second.y = w.hf.height_at(second.x, second.z)
	hd._spawn_strike(d, second, w.player)
	var s: Dictionary = hd._strikes[-1]
	var from: Vector3 = s["pos"] - right * 130.0 + Vector3(0, 95.0, 0) + fwd * 30.0
	s["from"] = from
	(s["bomb"] as Node3D).position = from
	for i in 39:
		hd._process(1.0 / 30.0)
		w.player.global_position = Vector3(x, w.hf.height_at(x, z) + h, z)
		await process_frame
	for i in 3:
		hd._process(1.0 / 60.0)
		await process_frame
