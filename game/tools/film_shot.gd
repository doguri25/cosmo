extends SceneTree
## City character shots (v4.2 §7c): xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3
##   -s res://tools/film_shot.gd -- <mode> out.png [quality] [time]
## Loads Nova Terra and freezes one citizen of every kind on the plaza (the rest of the crowd is
## moved out of sight), then
##   faces   a 4 x 2 sheet: each kind seen from 3 m at eye height (50 deg lens), 1:1 crops
##   bodies  all kinds side by side, full length, from 10 m (seen from the colony side)
##   npcs    Elena and Victor at their stations from 4 m
##   facesheet  the eight citizen faces (T10b), one person with each, from 1.6 m
##   torsos  T10c: a 4 x 2 sheet of the upper bodies (shoulders, jacket, hair) at a 3/4 view from 1.9 m;
##           torsos_back: the same from behind
##   crowd   the market street with the whole crowd running (no freezing)
## quality: high (default) or low; time: noon (default), dusk, night.

const SPOT := Vector2(0.0, 27.0)   # open plaza ground between the benches and the chat circles

var w: Node
var crowd

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var mode := a[0]
	var out := a[1]
	root.size = Vector2i(1280, 720)
	var gs = root.get_node("GameState")
	gs.reset()
	gs.run_seed = 1234
	gs.forced_time = a[3] if a.size() > 3 else "noon"
	gs.quality = a[2] if a.size() > 2 else "high"
	w = load("res://scripts/world/planet_world.gd").new()
	root.add_child(w)
	await process_frame
	await w.load_planet("novaterra")
	if w.get("hud") != null:
		w.hud.visible = false
	w.player.controls_enabled = false
	w.player.set_physics_process(false)
	w.player.visible = false
	crowd = w.find_child("Crowd", true, false)
	crowd.set_process(false)
	var dbg := OS.get_environment("FILM_DEBUG")   # nonormal | noorm | nocards: look at one map's share
	if dbg != "":
		for t in crowd._film_src:
			for m in crowd._film_src[t]["mats"]:
				if dbg == "nonormal":
					m.set_shader_parameter("normal_tex", null)
				elif dbg == "nocards" and m.shader == crowd.CARD_SHADER:   # T10b: the cards' share
					var clear := Image.create(4, 4, false, Image.FORMAT_RGBA8)
					clear.fill(Color(0, 0, 0, 0))
					m.set_shader_parameter("strand_tex", ImageTexture.create_from_image(clear))
				elif dbg == "noface_n" and m.shader != crowd.CARD_SHADER:   # T10c: the face tiles' normal map off
					var flat := Image.create(4, 4, false, Image.FORMAT_RGB8)
					flat.fill(Color(0.5, 0.5, 1.0))
					m.set_shader_parameter("face_normal", ImageTexture.create_from_image(flat))
				elif dbg == "noorm":
					var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
					img.fill(Color(1.0, 0.6, 0.0))
					m.set_shader_parameter("orm_tex", ImageTexture.create_from_image(img))
	for k in 300:   # 10 s of errands: everybody somewhere
		crowd._process(1.0 / 30.0)
	var cam := Camera3D.new()
	cam.far = 2000.0
	root.add_child(cam)
	cam.make_current()
	match mode:
		"faces":
			await _faces(cam, out)
		"bodies":
			await _bodies(cam, out)
		"npcs":
			await _npcs(cam, out)
		"facesheet":   # T10b: the eight citizen faces, one person of each, from 1.6 m
			await _facesheet(cam, out)
		"torsos":   # T10c: upper bodies at a 3/4 view
			await _torsos(cam, out, 35.0)
		"torsos_back":
			await _torsos(cam, out, 150.0)
		"face1":   # one kind, full frame: face1 out quality time kind dist fov yaw_deg
			await _face1(cam, out, a[4], float(a[5]), float(a[6]), float(a[7]) if a.size() > 7 else 0.0, float(a[8]) if a.size() > 8 else -1.0)
		_:
			cam.fov = 50.0
			var p := Vector3(0, 0, 36)
			p.y = w.hf.height_at(p.x, p.z) + 1.7
			w.player.global_position = p + Vector3(0, -1.0, 0)
			for k in 60:
				crowd._process(1.0 / 30.0)
			cam.look_at_from_position(p, Vector3(0, w.hf.height_at(0, 58) + 1.0, 58))
			await _settle(6)
			root.get_texture().get_image().save_jpg(out, 0.85) if out.ends_with(".jpg") else root.get_texture().get_image().save_png(out)
	print("saved ", out)
	quit()

func _settle(n: int) -> void:
	for i in n:
		crowd._process(1.0 / 30.0)
		await process_frame

## One person of each kind (the first of that kind in the crowd), others hidden underground.
func _pick() -> Dictionary:
	var out := {}
	for i in crowd.people.size():
		var t: String = crowd.people[i]["type"]
		if not out.has(t):
			out[t] = i
	return out

## Freezes person i standing at `at` facing `face` (no gesture, idle sway only).
func _pose(i: int, at: Vector2, face: Vector2) -> void:
	var p: Dictionary = crowd.people[i]
	if p.has("slot") and int(p["slot"]) >= 0:
		crowd._release(i)
	p["state"] = "act"
	p["act"] = "linger"
	p["timer"] = 1e9
	p["pose"] = "stand"
	p["lowv"] = 0.0
	p["carry"] = false
	p["cv"] = 0.0
	p["g"] = ""
	p["gt"] = 1e9
	p["walk"] = 0.0
	p["face"] = face
	p["pos"] = Vector3(at.x, w.hf.height_at(at.x, at.y), at.y)
	var d := face - at
	p["yaw"] = atan2(d.x, d.y)
	p["dir"] = d.normalized()

func _hide_all_but(keep: Array) -> void:
	for i in crowd.people.size():
		if keep.has(i):
			continue
		var p: Dictionary = crowd.people[i]
		_pose(i, Vector2(p["pos"].x, p["pos"].z), Vector2(p["pos"].x, p["pos"].z + 1.0))
		p["pos"] = Vector3(p["pos"].x, -60.0, p["pos"].z)

func _save_tile(sheet: Image, cam: Camera3D, head: Vector3, tile: Vector2i, size: Vector2i) -> void:
	var img := root.get_texture().get_image()
	var sp := cam.unproject_position(head)
	var x0 := clampi(int(sp.x) - size.x / 2, 0, img.get_width() - size.x)
	var y0 := clampi(int(sp.y) - int(size.y * 0.35), 0, img.get_height() - size.y)
	sheet.blit_rect(img, Rect2i(x0, y0, size.x, size.y), tile)

func _faces(cam: Camera3D, out: String) -> void:
	cam.fov = 50.0
	var pick := _pick()
	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("#10141c"))
	var k := 0
	for t in crowd.TYPES:
		if not pick.has(t):
			continue
		var i: int = pick[t]
		_hide_all_but([i])
		var cam_at := SPOT + Vector2(0, 3.0)
		_pose(i, SPOT, cam_at)
		w.player.global_position = Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + 0.2, cam_at.y)
		await _settle(4)
		var xf: Transform3D = crowd.people[i]["xf"]
		var eye_h: float = _head_height(i)
		var head := Vector3(SPOT.x, xf.origin.y + eye_h, SPOT.y)
		var cp := Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + eye_h, cam_at.y)
		cam.look_at_from_position(cp, head)
		await _settle(3)
		_save_tile(sheet, cam, head, Vector2i((k % 4) * 320, (k / 4) * 360), Vector2i(320, 360))
		k += 1
	_save(sheet, out)

func _facesheet(cam: Camera3D, out: String) -> void:
	cam.fov = 30.0
	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("#10141c"))
	for f in 8:
		var i := -1
		for j in crowd.people.size():
			var pj: Dictionary = crowd.people[j]
			if int(pj.get("ftile", -1)) == f:
				i = j
				break
		if i < 0:
			continue
		_hide_all_but([i])
		var cam_at := SPOT + Vector2(0.35, 1.6)
		_pose(i, SPOT, SPOT + Vector2(0, 3.0))
		w.player.global_position = Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + 0.2, cam_at.y)
		await _settle(4)
		var xf: Transform3D = crowd.people[i]["xf"]
		var eye_h: float = _head_height(i) + 0.02
		var head := Vector3(SPOT.x, xf.origin.y + eye_h, SPOT.y)
		cam.look_at_from_position(Vector3(cam_at.x, xf.origin.y + eye_h, cam_at.y), head)
		await _settle(3)
		_save_tile(sheet, cam, head, Vector2i((f % 4) * 320, (f / 4) * 360), Vector2i(320, 360))
	_save(sheet, out)

func _face1(cam: Camera3D, out: String, kind: String, dist: float, fov: float, yaw: float, aim: float = -1.0) -> void:
	cam.fov = fov
	var i: int = _pick().get(kind, 0)
	_hide_all_but([i])
	var dir := Vector2(sin(deg_to_rad(yaw)), cos(deg_to_rad(yaw)))
	var cam_at := SPOT + dir * dist
	_pose(i, SPOT, SPOT + Vector2(0, 3.0))
	w.player.global_position = Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + 0.2, cam_at.y)
	await _settle(4)
	var xf: Transform3D = crowd.people[i]["xf"]
	var eye_h: float = _head_height(i) if aim < 0.0 else aim
	var head := Vector3(SPOT.x, xf.origin.y + eye_h, SPOT.y)
	cam.look_at_from_position(Vector3(cam_at.x, xf.origin.y + eye_h, cam_at.y), head)
	await _settle(3)
	var pp: Dictionary = crowd.people[i]
	print("face1: person %d %s skinned=%s lod=%d mi=%d cam=%.1f film=%s src=%s" % [i, kind, pp["skin"], pp["lod"], pp["mi"], pp.get("cam", -1.0), crowd._film, crowd._film_src.keys()])
	_save(root.get_texture().get_image(), out)

func _torsos(cam: Camera3D, out: String, yaw: float) -> void:
	cam.fov = 50.0
	var pick := _pick()
	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("#10141c"))
	var k := 0
	for t in crowd.TYPES:
		if not pick.has(t):
			continue
		var i: int = pick[t]
		_hide_all_but([i])
		var dir := Vector2(sin(deg_to_rad(yaw)), cos(deg_to_rad(yaw)))
		var cam_at := SPOT + dir * 1.9
		_pose(i, SPOT, SPOT + Vector2(0, 3.0))
		w.player.global_position = Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + 0.2, cam_at.y)
		await _settle(4)
		var xf: Transform3D = crowd.people[i]["xf"]
		var chest := Vector3(SPOT.x, xf.origin.y + _head_height(i) - 0.3, SPOT.y)
		cam.look_at_from_position(Vector3(cam_at.x, chest.y + 0.12, cam_at.y), chest)
		await _settle(3)
		_save_tile(sheet, cam, chest + Vector3(0, 0.2, 0), Vector2i((k % 4) * 320, (k / 4) * 360), Vector2i(320, 360))
		k += 1
	_save(sheet, out)

## Height of the head pivot plus a little (eye level) above the person's root.
func _head_height(i: int) -> float:
	var t: String = crowd.people[i]["type"]
	var rig: Dictionary = crowd._rig.get(t, {})
	if rig.is_empty():
		return 1.6
	return float((rig["pelvis"] as Vector3).y + (rig["neck"] as Vector3).y) + 0.1

func _bodies(cam: Camera3D, out: String) -> void:
	cam.fov = 40.0
	var pick := _pick()
	var ids := []
	for t in crowd.TYPES:
		if pick.has(t):
			ids.append(pick[t])
	_hide_all_but(ids)
	var cam_at := SPOT + Vector2(0, -10.0)   # from the colony side: the specimen lab (T2) stands on the other
	for j in ids.size():
		var at := SPOT + Vector2((j - (ids.size() - 1) * 0.5) * 1.15, 0.0)
		_pose(ids[j], at, at + Vector2(0, -5))
	w.player.global_position = Vector3(cam_at.x, w.hf.height_at(cam_at.x, cam_at.y) + 0.2, cam_at.y)
	await _settle(6)
	var gy: float = w.hf.height_at(SPOT.x, SPOT.y)
	cam.look_at_from_position(Vector3(cam_at.x, gy + 1.3, cam_at.y), Vector3(SPOT.x, gy + 0.9, SPOT.y))
	await _settle(3)
	_save(root.get_texture().get_image(), out)

func _npcs(cam: Camera3D, out: String) -> void:
	cam.fov = 50.0
	_hide_all_but([])
	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	var k := 0
	for spot in [Vector2(-14, 40), Vector2(14, 40)]:
		var gy: float = w.hf.height_at(spot.x, spot.y)
		var cam_at: Vector2 = spot + Vector2(0, -4.0)   # the NPCs face -Z (the plaza and the colony)
		w.player.global_position = Vector3(cam_at.x, gy + 0.2, cam_at.y)
		await _settle(6)
		cam.look_at_from_position(Vector3(cam_at.x, gy + 1.55, cam_at.y), Vector3(spot.x, gy + 1.1, spot.y))
		await _settle(3)
		var img := root.get_texture().get_image()
		sheet.blit_rect(img, Rect2i(320, 0, 640, 720), Vector2i(k * 640, 0))
		k += 1
	_save(sheet, out)

func _save(img: Image, out: String) -> void:
	if out.ends_with(".jpg"):
		img.convert(Image.FORMAT_RGB8)
		img.save_jpg(out, 0.85)
	else:
		img.save_png(out)
