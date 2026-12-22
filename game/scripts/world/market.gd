class_name Market
extends Node3D
## Nova Terra market street (spec v3 §9): 12 stalls between the plaza and the landing pod,
## vendors with speech bubbles (planet goods + a science fact each), lantern strings,
## holo signs, cargo drones and shuttles overhead, a crowd and a positional murmur.
## v4.2 §7: the crowd runs errands between activity spots (activity_spots(): stall fronts,
## benches, chat circles, holo signs, the analysis drone, the landing pad, cargo piles and the
## stalls' crate stacks) instead of walking loops.

const M := "res://assets/models/market/"
const C := "res://assets/models/citizens/citizen_%s.glb"
const CROWD_HIGH := 60
const CROWD_LOW := 30
const STALL_Z := [48.0, 55.0, 62.0, 69.0, 76.0, 83.0]
const STALL_X := 12.0
const SIGNS := [[Vector2(-8, 44), 0.4], [Vector2(8, 44), -0.4], [Vector2(-8, 88), 2.7], [Vector2(8, 88), -2.7]]
## v4.2 crowd furniture and spots: benches (seat centre, yaw: the sitter faces +Z turned by yaw),
## two cargo piles behind the landing pod, and the centres of chat circles.
const BENCHES := [[Vector2(-11.6, 30.0), PI * 0.5], [Vector2(11.6, 30.5), -PI * 0.5], [Vector2(-5.2, 20.6), 0.0],
	[Vector2(5.0, 20.4), 0.0], [Vector2(-6.9, 91.3), PI * 0.5], [Vector2(6.6, 85.8), -PI * 0.5],
	[Vector2(-1.3, 60.6), -PI * 0.5], [Vector2(1.3, 72.6), PI * 0.5]]   # the last two: mid-street, facing the stalls
const CARGO := [[Vector2(-4.6, 99.2), 0.25], [Vector2(4.9, 99.6), -0.4]]
const CHATS := [Vector2(-4.6, 26.6), Vector2(4.4, 25.2), Vector2(-6.6, 36.2), Vector2(6.2, 36.6), Vector2(0.0, 41.6),
	Vector2(0.2, 54.2), Vector2(0.6, 66.4), Vector2(-0.5, 78.2)]
const NAV_AREA := Rect2(-21, 17, 42, 85)   # where the citizens walk (the deck and the plaza)
const CLOTH := ["#f43f5e", "#38e0f8", "#fbbf24", "#a78bfa", "#34d399", "#fb923c"]

## name, goods, citizen type, tint, lines (the first one is the bubble text)
const VENDORS := [
	["미라", "베르단트 열매", "trader", "#c68642", ["베르단트 열매 사세요! 산소 29% 행성에서 자라 껍질이 두꺼워요.", "광합성은 빛 에너지로 이산화탄소와 물에서 당과 산소를 만드는 일이랍니다."]],
	["오렌", "아에테르 수정", "colonist", "#c68642", ["아에테르 수정은 누르면 전기가 나요. 압전효과라고 하죠.", "손목시계 속 수정도 같은 원리로 1초를 정확히 셉니다."]],
	["카이", "메탄 얼음 과자", "alien", "#a7f3d0", ["글라시에스의 메탄은 영하 160도쯤에서야 액체예요.", "지구의 물이 0도에서 얼듯, 물질마다 녹는점과 끓는점이 달라요."]],
	["루나", "화산 유리 공예", "trader", "#8d5524", ["파이로-IV 흑요석이에요. 용암이 아주 빨리 식으면 결정이 못 자라서 유리가 되지요."]],
	["도브", "별지도", "colonist", "#e0ac69", ["밤하늘의 별빛은 아주 오래전에 출발한 빛이에요.", "광년은 시간이 아니라 빛이 1년 동안 가는 거리랍니다."]],
	["하나", "쌍성 향신료", "fox", "#e0782f", ["솔라리스 사막 향신료! 두 태양 아래서 말려 향이 진해요.", "솔라리스엔 해가 둘이라 그림자도 두 개가 생긴답니다."]],
	["보", "로봇 관절 수리", "raccoon", "#8a8d93", ["중력이 센 행성에선 관절 모터가 더 힘을 써요. 무게 = 질량 × 중력가속도!"]],
	["세라", "오로라 사진관", "colonist", "#f1c27d", ["오로라는 별에서 날아온 입자가 자기장을 따라 대기에 부딪혀 빛나는 거예요."]],
	["픽", "외계 기념품", "alien", "#fca5a5", ["우리 행성은 중력이 약해서 다들 키가 커요. 여긴 어깨가 무거워요!", "중력이 약하면 뼈와 근육이 덜 힘을 써도 돼요."]],
	["노아", "중고 탐사 장비", "trader", "#e0ac69", ["로켓 슈트는 추력이 무게보다 커야 떠요. 추력 대 중량비가 1을 넘어야 하죠."], "shop"],
	["이렌", "조석 시계", "rabbit", "#e9e1d4", ["달이 끌어당기는 힘 때문에 바다가 부풀어 밀물이 생겨요.", "거대한 행성 곁을 도는 아에테르에선 밀물과 썰물이 훨씬 크답니다."]],
	["제로", "블랙홀 엽서", "porter", "#8d5524", ["블랙홀 곁에선 빛도 휘어요. 그래서 뒤쪽 별이 고리처럼 보이죠."]],
]

## v4.8 M2: what each of them does, above the head (CrowdJobs), under the name and the goods.
const VENDOR_JOBS := ["과일 상인", "수정 세공사", "과자 장수", "유리 공예가", "지도 제작자", "향신료 상인", "로봇 수리공",
	"사진사", "기념품 상인", "장비 상인", "시계공", "엽서 화가"]
const JOB_Y := 2.02
## The name and the words stand over the stall's front edge: behind it the awning hid them from the street.
const FRONT := 3.45            # m from the vendor to there
const NAME_Y := 2.95
const BUBBLE_Y := 3.5

var world: Node = null
var stalls: Array = []
var vendors: Array = []     # {node, label, lines, i, data}
var crowd: Crowd
## v3.2 §5.1: cargo drones wander between random points over the street (no more circles);
## shuttles cross the sky on random straight legs. Both seeded by the run seed.
const DRONE_BOX := AABB(Vector3(-32, 10, 28), Vector3(64, 11, 68))
const VENDOR_TAIL := 1.45         # rad: an animal-folk vendor's tail lies along the stall (v4: longer brushes)
const DRONE_ACCEL := 3.2
const DRONE_BRAKE := 7.0
const SHUTTLE_R := 460.0
const HUB_C := Vector3(0, 0, 40)
var flyers: Array = []      # {kind "drone"|"shuttle", node, vel, rotors, ...}
var _rng := RandomNumberGenerator.new()
var _t := 0.0

func build(w: Node) -> void:
	world = w
	name = "Market"
	var hf: HeightField = w.hf
	FlatBatch.keep(true)   # (vendors and citizens share their models: each is read back once)
	var k := 0
	for side in [-1, 1]:
		for z in STALL_Z:
			var x: float = side * STALL_X
			var y := hf.height_at(x, z)
			var st := _place(M + "stall.glb", Vector3(x, y, z), -side * PI * 0.5)
			if st:
				_dye(st, Color(CLOTH[k % CLOTH.size()]), Color("#fde68a"))
				_place(M + ("fruit_basket.glb" if k % 2 == 0 else "crate_stack.glb"), Vector3(x - side * 2.2, y, z + 1.1), 0.3 * k)
			stalls.append(st if st else Node3D.new())
			_vendor(k, Vector3(x + side * 1.4, y, z), side)
			k += 1
		for i in STALL_Z.size() - 1:
			var lz: float = (STALL_Z[i] + STALL_Z[i + 1]) * 0.5
			var lx: float = side * (STALL_X - 0.5)
			_place(M + "lantern_string.glb", Vector3(lx, hf.height_at(lx, lz), lz), PI * 0.5)
	for spec in SIGNS:
		var p: Vector2 = spec[0]
		_place(M + "holo_sign.glb", Vector3(p.x, hf.height_at(p.x, p.y), p.y), spec[1])
	for spec in CARGO:   # v4.2: cargo piles by the pad (porters fetch and deliver crates)
		var c: Vector2 = spec[0]
		_place(M + "crate_stack.glb", Vector3(c.x, hf.height_at(c.x, c.y), c.y), spec[1])
	_rng.seed = GameState.seed_for("novaterra:flyers")
	for i in 6:
		_flyer(M + "cargo_drone.glb", "drone")
	for i in 2:
		_flyer(M + "shuttle.glb", "shuttle")
	var murmur := AudioStreamPlayer3D.new()
	var s = load("res://assets/audio/market_murmur.ogg") if ResourceLoader.exists("res://assets/audio/market_murmur.ogg") else null
	if s is AudioStreamOggVorbis:
		s.loop = true
	murmur.stream = s
	murmur.position = Vector3(0, hf.height_at(0, 65) + 2.0, 65)
	murmur.unit_size = 14.0
	murmur.max_distance = 90.0
	murmur.volume_db = -6.0
	murmur.bus = &"Ambience"
	add_child(murmur)
	if s and not w.headless_fast:
		murmur.play()   # always: muting is the master bus, so unmuting brings it back
	crowd = Crowd.new()
	crowd.name = "Crowd"
	add_child(crowd)
	var stops := []
	for side in [-1, 1]:
		for z in STALL_Z:
			stops.append(Vector2(side * 6.8, z))   # the outer street lane, in front of the baskets
	crowd.setup(paths(), CROWD_LOW if GameState.quality == "low" else CROWD_HIGH, hf, w.player, stops,
		GameState.seed_for("novaterra:crowd"), {"spots": activity_spots(), "benches": BENCHES, "world": w, "area": NAV_AREA})
	for i in vendors.size():
		crowd.jobs.fix(vendors[i]["at"] + Vector3(0, JOB_Y, 0), VENDOR_JOBS[i])
		crowd.jobs.signs.append(vendors[i]["tag"])
		crowd.jobs.signs.append(vendors[i]["label"])
	FlatBatch.keep(false)

## Walking loops, kept clear of the stalls, baskets, holo signs, NPCs and the landing pod
## (test_crowd_clears_obstacles_and_walks_smoothly): two street loops between the stall
## fronts, an alley behind each row of stalls, and a ring around the plaza inside the NPCs.
static func paths() -> Array:
	var ring := PackedVector2Array()
	for i in 16:
		var a := i / 16.0 * TAU
		ring.append(Vector2(cos(a) * 9.0, 31.0 + sin(a) * 6.5))
	return [
		PackedVector2Array([Vector2(-4, 46), Vector2(-4, 82), Vector2(4, 82), Vector2(4, 46)]),
		PackedVector2Array([Vector2(-6, 48), Vector2(6, 48), Vector2(6, 80), Vector2(-6, 80)]),
		PackedVector2Array([Vector2(-15.8, 46), Vector2(-15.8, 85), Vector2(-19.2, 85), Vector2(-19.2, 46)]),
		PackedVector2Array([Vector2(15.8, 46), Vector2(19.2, 46), Vector2(19.2, 85), Vector2(15.8, 85)]),
		ring,
	]

## v4.2 §7: where citizens stop to do something. Each spot: kind, centre "at" (a blocked slot
## steps back from it), slots [position, point to face] and an optional head pitch "look"
## (+ down). The crowd adds the bench seats itself (BENCHES).
static func activity_spots() -> Array:
	var out := []
	for side in [-1, 1]:
		for k in STALL_Z.size():
			var z: float = STALL_Z[k]
			# two shoppers at the counter (street side), clear of the basket / crates at z + 1.1
			out.append({"kind": "stall", "at": Vector2(side * 9.0, z - 1.8), "look": 0.12, "slots": [
				[Vector2(side * 9.25, z - 1.1), Vector2(side * 12.0, z - 0.8)],
				[Vector2(side * 9.3, z - 2.5), Vector2(side * 11.2, z - 1.4)]]})
			if k % 2 == 1:   # the crate stacks (build: k odd) take and give goods
				out.append({"kind": "stock", "at": Vector2(side * 9.8, z + 1.1), "slots": [
					[Vector2(side * 7.5, z + 1.1), Vector2(side * 9.8, z + 1.1)]]})
	for spec in SIGNS:   # read the holo signs
		var p: Vector2 = spec[0]
		var f := Vector2(sin(spec[1]), cos(spec[1]))
		var a := Vector2(f.y, -f.x)
		out.append({"kind": "watch", "at": p, "look": -0.12, "slots": [[p + f * 2.6 + a * 0.6, p], [p + f * 2.7 - a * 0.65, p]]})
	out.append({"kind": "watch", "at": Vector2(0, 32), "look": -0.42, "slots": [   # the analysis drone overhead
		[Vector2(-2.4, 29.2), Vector2(0, 32)], [Vector2(2.5, 29.6), Vector2(0, 32)], [Vector2(0.6, 35.2), Vector2(0, 32)]]})
	out.append({"kind": "pad", "at": Vector2(0, 90), "slots": [   # look over and service the landing pod
		[Vector2(-5.0, 89.4), Vector2(0, 90)], [Vector2(4.7, 88.2), Vector2(0, 90)], [Vector2(0.6, 84.9), Vector2(0, 89)],
		[Vector2(-1.8, 95.2), Vector2(0, 91)], [Vector2(2.4, 95.4), Vector2(0, 91)]]})
	for spec in CARGO:
		var cp: Vector2 = spec[0]
		out.append({"kind": "cargo", "at": cp, "slots": [[cp + Vector2(0.0, -2.0), cp], [cp + Vector2(-cp.x * 0.45, -0.4), cp]]})
	for cc in CHATS:   # pairs face each other across the circle, a third joins at the side
		var a0 := fposmod(cc.x * 1.7 + cc.y * 0.37, PI)
		var ss := []
		for a in [a0, a0 + PI, a0 + PI * 0.5]:
			ss.append([cc + Vector2(cos(a), sin(a)) * 0.62, cc])
		out.append({"kind": "chat", "at": cc, "slots": ss})
	return out

func _place(path: String, pos: Vector3, rot: float) -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var n: Node3D = load(path).instantiate()
	n.position = pos
	n.rotation.y = rot
	add_child(n)
	return n

var _dyed := {}   # colours -> the stalls' material with them

## A stall's cloth and lamps in its own colours (FlatBatch slots: its surfaces are one, tools/flat_import.gd).
func _dye(st: Node, cloth: Color, glow: Color) -> void:
	for mi in st.find_children("*", "MeshInstance3D", true, false):
		var base := mi.mesh.surface_get_material(0) as ShaderMaterial
		if base == null:
			continue
		if not _dyed.has(cloth):
			var m: ShaderMaterial = base.duplicate()
			m.set_shader_parameter("cloth", cloth)
			m.set_shader_parameter("glow", glow)
			_dyed[cloth] = m
		mi.set_surface_override_material(0, _dyed[cloth])

func _vendor(i: int, pos: Vector3, side: int) -> void:
	var d: Array = VENDORS[i % VENDORS.size()]
	var body: Node3D = null
	var path: String = C % d[2]
	if ResourceLoader.exists(path):
		body = ModelLib.instance_tinted(path, Color(d[3]), Color("#7dd3fc"))
		# v4.2 §7c: the film look (baked textures, the citizens' shader) with the same palette picks as _dress
		var faces: Array = Crowd.FACE_SETS.get(d[2], [0])
		if not Crowd.dress_film(body, d[2], Color(d[3]), (i * 3 + 5) % 8 + 8 * ((i * 3 + 6) % 8) + 64 * ((i * 3 + 4) % 8),
				faces[(i * 5 + 3) % faces.size()]):
			_dress(body, d[2], i, Color(d[3]))
			for mi in body.find_children("*", "MeshInstance3D", true, false):   # v4.2: the models' baked shading (vertex colours)
				for s in mi.mesh.get_surface_count():
					var om = mi.get_surface_override_material(s)
					if om is StandardMaterial3D:
						om.vertex_color_use_as_albedo = true
		var up: Node3D = body.find_child("UpperArm_R*", true, false)
		var fa: Node3D = body.find_child("Forearm_R*", true, false)
		if up and fa:   # parts are siblings in the model: hang the forearm on the upper arm to gesture
			var xf := fa.transform
			fa.owner = null
			fa.get_parent().remove_child(fa)
			up.add_child(fa)
			fa.transform = up.transform.affine_inverse() * xf
		body.position = pos
		body.rotation.y = -side * PI * 0.5   # models face +Z: turn toward the street (x = 0)
		add_child(body)
	var tag := ModelLib.label3d("%s · %s" % [d[0], d[1]], 30, Color("#fef3c7"))
	tag.position = pos + Vector3(-side * FRONT, NAME_Y, 0)
	tag.visibility_range_end = 28.0
	add_child(tag)
	var bubble := ModelLib.label3d(d[4][0], 24, Color("#e0f2fe"))
	bubble.position = pos + Vector3(-side * FRONT, BUBBLE_Y, 0)
	bubble.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM   # v4.9: long words grow upwards, not over the name
	bubble.width = 520.0
	bubble.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bubble.visibility_range_end = 16.0
	add_child(bubble)
	var tail: Node3D = body.find_child("Tail*", true, false) if body else null
	if body:   # v4.8 P6: a draw per part that moves, not one per part and colour (40 a vendor at low quality)
		var tint = _film_tint(body)
		FlatBatch.merge(body, [body.find_child("Head*", true, false), body.find_child("UpperArm_R*", true, false),
			body.find_child("Forearm_R*", true, false), tail])
		if tint != null:
			for mi in body.find_children("*", "MeshInstance3D", true, false):
				mi.set_instance_shader_parameter("tint_cd", tint)
	if tail:
		tail.rotation.y = VENDOR_TAIL   # swept along the stall, out of the walkway behind it
	var v := {"node": body, "label": bubble, "tag": tag, "at": pos, "lines": d[4], "i": 0, "data": d, "base_y": pos.y, "tail": tail,
		"head": body.find_child("Head*", true, false) if body else null,
		"arm": body.find_child("Forearm_R*", true, false) if body else null,
		"upper": body.find_child("UpperArm_R*", true, false) if body else null}
	vendors.append(v)
	var idx := vendors.size() - 1
	var opens_shop: bool = d.size() > 5 and d[5] == "shop"
	var prompt := "E · %s의 노점 (%s)" % [d[0], "상점 열기" if opens_shop else "상인 이야기"]
	world.interactables.append({"pos": pos + Vector3(-side * 2.6, 0, 0), "r": 3.0, "prompt": prompt, "action": func(): talk(idx)})

## The skin, clothes and face of a vendor in the film look (Crowd.dress_film), null in the plain one.
func _film_tint(body: Node3D):
	for mi: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
		if mi.material_override != null:
			return mi.get_instance_shader_parameter("tint_cd")
	return null

## v4: vendors wear clothes from their type's crowd palettes (Cloth, ClothB, Hair) so two
## colonist vendors do not look like twins; lips are a shade darker than the skin.
func _dress(body: Node3D, t: String, i: int, skin: Color) -> void:
	var picks := {"Cloth": Crowd.CLOTH_A.get(t, Crowd.HAIR), "ClothB": Crowd.CLOTH_B.get(t, Crowd.HAIR), "Hair": Crowd.HAIR}
	var cache := {}
	for mi in body.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var base: Material = mi.mesh.surface_get_material(s)
			var nm := base.resource_name if base else ""
			var key := ""
			if nm.begins_with("SkinLip"):
				key = "SkinLip"
			else:
				for k in ["ClothB", "Cloth", "Hair"]:
					if nm.begins_with(k):
						key = k
						break
			if key == "":
				continue
			if not cache.has(nm):
				var m := StandardMaterial3D.new()
				m.roughness = 0.85
				if key == "SkinLip":
					m.albedo_color = skin.darkened(0.22).lerp(Color("#b5514a"), 0.25)
				else:
					var pal: Array = picks[key]
					var c := Color(pal[(i * 3 + key.length()) % pal.size()])
					m.albedo_color = c.darkened(0.38) if nm.contains("Dark") else c
				cache[nm] = m
			mi.set_surface_override_material(s, cache[nm])

## Vendors look along the street and now and then lift a hand toward their goods.
func _gesture(v: Dictionary, i: int) -> void:
	if v["head"]:
		(v["head"] as Node3D).rotation.y = sin(_t * 0.45 + i * 1.3) * 0.45
	var wave := maxf(0.0, sin(_t * 0.7 + i * 2.1))
	wave = wave * wave * wave
	if v["upper"]:
		(v["upper"] as Node3D).rotation.x = -0.55 * wave
	if v["arm"]:
		(v["arm"] as Node3D).rotation.x = -0.15 - 1.1 * wave

## Vendor i says the next line (the shop vendor also opens the shop).
func talk(i: int) -> void:
	var v: Dictionary = vendors[i]
	var lines: Array = v["lines"]
	var line: String = lines[v["i"] % lines.size()]
	v["i"] = v["i"] + 1
	(v["label"] as Label3D).text = line
	Events.say("%s: %s" % [v["data"][0], line])
	GameState.facts["vendor:%d:%d" % [i % VENDORS.size(), (v["i"] - 1) % lines.size()]] = true
	Events.info_card.emit("%s의 상식 · %s" % [v["data"][0], v["data"][1]], line, "")   # spec v3.1 §7.1
	if v["data"].size() > 5 and v["data"][5] == "shop":
		Events.open_terminal.emit("shop")

func _flyer(path: String, kind: String) -> void:
	var n := _place(path, Vector3.ZERO, 0.0)
	if n == null:
		return
	var f := {"kind": kind, "node": n, "vel": Vector3.ZERO, "rotors": n.find_children("Rotor_*", "Node3D", true, false)}
	if kind == "drone":
		n.position = _box_point()
		f["target"] = _box_point()
		f["max_speed"] = _rng.randf_range(3.5, 7.5)
		f["hover"] = 0.0
		f["bob"] = _rng.randf() * TAU
	else:
		f["wait"] = _rng.randf_range(0.0, 6.0)
		n.visible = false
	flyers.append(f)

func _box_point() -> Vector3:
	var b := DRONE_BOX
	return b.position + Vector3(_rng.randf() * b.size.x, _rng.randf() * b.size.y, _rng.randf() * b.size.z)

## A new straight leg across the sky: in on one side of the hub, out on the other.
func _new_leg(f: Dictionary) -> void:
	var a := _rng.randf() * TAU
	var d := Vector3(sin(a), 0, cos(a))
	var side := Vector3(d.z, 0, -d.x) * _rng.randf_range(-160.0, 160.0)
	var h := _rng.randf_range(55.0, 95.0)
	var n: Node3D = f["node"]
	n.position = HUB_C - d * SHUTTLE_R + side + Vector3(0, h, 0)
	f["end"] = HUB_C + d * SHUTTLE_R + side + Vector3(0, h, 0)
	f["vel"] = d * _rng.randf_range(22.0, 40.0)
	n.rotation = Vector3(0, atan2(d.x, d.z), 0)   # models face +Z
	n.visible = true

func _fly_drone(f: Dictionary, dt: float) -> void:
	var n: Node3D = f["node"]
	var vel: Vector3 = f["vel"]
	if float(f["hover"]) > 0.0:
		f["hover"] = float(f["hover"]) - dt
		vel = vel.move_toward(Vector3.ZERO, DRONE_BRAKE * dt)
	else:
		var to: Vector3 = f["target"] - n.position
		var dist := to.length()
		if dist < 1.5:
			f["target"] = _box_point()
			if _rng.randf() < 0.35:
				f["hover"] = _rng.randf_range(1.5, 3.5)   # stop and look around
		var want := to / maxf(dist, 0.001) * minf(float(f["max_speed"]), dist * 0.8)
		vel = vel.move_toward(want, DRONE_ACCEL * dt)
	f["vel"] = vel
	var b := DRONE_BOX
	n.position = (n.position + vel * dt).clamp(b.position, b.end)
	var flat := Vector2(vel.x, vel.z)
	var prev := n.rotation.y
	if flat.length() > 0.4:
		n.rotation.y = lerp_angle(prev, atan2(vel.x, vel.z), clampf(dt * 2.5, 0.0, 1.0))
	var turn := angle_difference(prev, n.rotation.y) / maxf(dt, 0.001)
	n.rotation.z = lerpf(n.rotation.z, clampf(-turn * 0.35, -0.4, 0.4), clampf(dt * 3.0, 0.0, 1.0))   # bank into turns
	n.rotation.x = lerpf(n.rotation.x, clampf(flat.length() * 0.03, 0.0, 0.22), clampf(dt * 2.0, 0.0, 1.0))   # nose down when fast
	for rotor in f["rotors"]:
		(rotor as Node3D).rotation.y += dt * (32.0 + vel.length() * 4.0)

func _fly_shuttle(f: Dictionary, dt: float) -> void:
	var n: Node3D = f["node"]
	if not n.visible:
		f["wait"] = float(f["wait"]) - dt
		if float(f["wait"]) <= 0.0:
			_new_leg(f)
		return
	var vel: Vector3 = f["vel"]
	n.position += vel * dt
	if (f["end"] - n.position).dot(vel) <= 0.0:   # passed the far side: gone for a while
		n.visible = false
		f["wait"] = _rng.randf_range(2.0, 10.0)

func _process(dt: float) -> void:
	_t += dt
	for f in flyers:
		if f["kind"] == "drone":
			_fly_drone(f, dt)
		else:
			_fly_shuttle(f, dt)
	# vendors: idle bob, bubbles rotate every 6 s
	for i in vendors.size():
		var v: Dictionary = vendors[i]
		if v["node"]:
			(v["node"] as Node3D).position.y = float(v["base_y"]) + sin(_t * 2.0 + i) * 0.03
		if v["tail"]:
			(v["tail"] as Node3D).rotation.y = VENDOR_TAIL + sin(_t * 1.4 + i) * 0.25
		_gesture(v, i)
	if fmod(_t, 6.0) < dt and _t > 1.0:
		for v in vendors:
			var lines: Array = v["lines"]
			(v["label"] as Label3D).text = lines[int(_t / 6.0) % lines.size()]
