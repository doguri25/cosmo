extends SceneTree
## v4.2 T6 screenshots (spec §6.3-§6.4): loads a planet like tools/shot.gd, then
##   under   <planet> out.png depth_m yaw_deg pitch_deg time species@dist@angle_deg@depth_m ...
##           the explorer under the sea (an open spot >= depth + 5 m deep is found), swimmers set
##           around the camera and left to swim for a few seconds; env UNDER_OFF=1 removes the
##           underwater screen and the swimmers (the v4.1 view, for a before picture)
##   hostile <planet> out.png dist_m yaw_deg time species
##           the explorer on open ground and one hostile animal ahead, run until its attack winds up,
##           with the HUD (threat arrow, attack edge)
## Env SHOT_SEED=n (default 1234), SHOT_QUALITY=low|high, SHOT_HUD=0 hides the HUD.

const Species := preload("res://data/species.gd")
const HALF_H := 0.9         # HALF_H (the Player class needs the autoloads: not named here)
const EYE := 0.65           # EYE
const OCEAN := 2            # OCEAN

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var mode := a[0]
	root.size = Vector2i(1280, 720)
	var gs = root.get_node("GameState")
	gs.reset()
	gs.run_seed = int(OS.get_environment("SHOT_SEED")) if OS.get_environment("SHOT_SEED").is_valid_int() else 1234
	if OS.get_environment("SHOT_QUALITY") in ["high", "low"]:
		gs.quality = OS.get_environment("SHOT_QUALITY")
	var time_arg := a[6] if mode == "under" else a[5]
	if time_arg != "" and time_arg != "-":
		gs.forced_time = time_arg
	var w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	print("t6_shot: loading %s" % a[1])
	await w.load_planet(a[1])
	print("t6_shot: loaded at %d ms" % Time.get_ticks_msec())
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	if mode == "under":
		await _under(w, a)
	else:
		await _hostile(w, a)
	root.get_texture().get_image().save_png(a[2])
	print("saved ", a[2])
	quit()

func _deep_spot(hf, depth: float) -> Vector2:
	var best := Vector2.INF
	var best_d := 0.0
	for x in range(-700, 700, 13):
		for z in range(-700, 700, 13):
			var d: float = hf.water_level - hf.height_at(x, z)
			if d > best_d and hf.biome_at(x, z) == OCEAN:
				var ok := true
				for k in 6:
					var q := Vector2(x, z) + Vector2(cos(k * TAU / 6.0), sin(k * TAU / 6.0)) * 14.0
					if hf.water_level - hf.height_at(q.x, q.y) < depth:
						ok = false
				if ok:
					best = Vector2(x, z)
					best_d = d
	return best

func _under(w, a: PackedStringArray) -> void:
	var depth := float(a[3])
	var yaw := deg_to_rad(float(a[4]))
	var spot := _deep_spot(w.hf, depth + 5.0)
	var off := OS.get_environment("UNDER_OFF") == "1"
	if off:
		for c in w.creatures.duplicate():
			if c.species["move"] == "swim":
				c.queue_free()
				w.creatures.erase(c)
		var uw = w.get_node_or_null("Underwater")
		if uw:
			uw.queue_free()
	w.player.global_position = Vector3(spot.x, w.hf.water_level - depth - EYE, spot.y)
	w.player.set_look(yaw, deg_to_rad(float(a[5])))
	var cam: Vector3 = w.player.camera.global_position
	var placed := []
	if not off:
		for spec in a.slice(7):
			var p: PackedStringArray = spec.split("@")
			var sp: Dictionary = Species.by_id(p[0])
			var ang := yaw - deg_to_rad(float(p[2]))
			var pos := cam + Vector3(-sin(ang), 0, -cos(ang)) * float(p[1])
			pos.y = w.hf.water_level - float(p[3]) if p.size() > 3 else cam.y
			if sp.get("swim", "") == "bottom":
				pos.y = w.hf.height_at(pos.x, pos.z)
			var script := "res://scripts/creatures/swim_school.gd" if sp.get("swim", "") == "school" else "res://scripts/creatures/creature.gd"
			var c: Node3D = load(script).new()
			c.player = w.player
			w.add_child(c)
			c.setup(sp, pos, w.hf, w.hf.water_level, float(w.creatures.size()))
			w.creatures.append(c)
			placed.append(c)
	for c in placed:   # a fixed few seconds of swimming (the same picture at any frame rate)
		c.player = null
		for i in 75:
			c._process(1.0 / 30.0)
		c.player = w.player
		c.process_mode = Node.PROCESS_MODE_DISABLED
	for i in 2:
		await process_frame
	for l in w.find_children("*", "Label3D", true, false):
		l.visible = false
	if OS.get_environment("SHOT_HUD") == "0" and w.get("hud") != null:
		w.hud.visible = false
	for i in 90:   # let them swim (and the fog settle)
		await process_frame
		root.get_node("GameState").refill(100.0, 100.0)   # (no drowning while the picture is set up)

func _hostile(w, a: PackedStringArray) -> void:
	var dist := float(a[3])
	var yaw := deg_to_rad(float(a[4]))
	var sp: Dictionary = Species.by_id(a[6])
	var gs = root.get_node("GameState")
	gs.seen_notes["first:hostile"] = true   # (the territory note would cover the view)
	gs.seen_notes["territory"] = true
	gs.discovered[sp["id"]] = true   # its name on the threat arrow
	var land := Vector2(w.layout["landing"][0], w.layout["landing"][1]) + Vector2(60, 40)
	w.player.global_position = Vector3(land.x, w.hf.height_at(land.x, land.y) + HALF_H, land.y)
	w.player.set_look(yaw, deg_to_rad(-4.0))
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	var pos: Vector3 = w.player.global_position + fwd * dist
	pos.y = w.hf.height_at(pos.x, pos.z)
	var c: Node3D = load("res://scripts/creatures/creature.gd").new()
	c.player = w.player
	w.add_child(c)
	c.setup(sp, pos, w.hf, w.hf.water_level, 0.0)
	c.leash = 2.0   # it stays where it was set down (in frame) while it warns and winds up
	w.creatures.append(c)
	for l in w.find_children("*", "Label3D", true, false):
		l.visible = false
	if OS.get_environment("SHOT_HUD") == "0" and w.get("hud") != null:
		w.hud.visible = false
	var t := 0.0
	while t < 20.0:
		await process_frame
		t += 1.0 / 60.0
		if c.brain.phase == "windup" and c.brain.telegraph() > 0.55:
			break
		w.player.global_position = Vector3(w.player.global_position.x, w.hf.height_at(w.player.global_position.x, w.player.global_position.z) + HALF_H, w.player.global_position.z)
	c.process_mode = Node.PROCESS_MODE_DISABLED
	for i in 3:
		await process_frame
