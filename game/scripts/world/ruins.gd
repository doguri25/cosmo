class_name Ruins
extends Node3D
## World hook for layout "ruins" / "horror" / "floating" (spec v3 §2–§4): Architect murals
## (scannable), a seated colossus, base-6 obelisk puzzles, a stone observatory, aqueducts,
## giant rib fossils and floating crystal islands you can stand on.

const P := "res://assets/models/props/"
const MURALS := ["mural_seed", "mural_base6", "mural_starway", "mural_giants"]
const MURAL_TEXT := {
	"mural_seed": "키 큰 설계자들이 빛의 씨앗을 행성에 뿌리고, 그 자리에서 작은 생물들이 돋아난다.",
	"mural_base6": "여섯 손가락으로 수를 센다. 여섯이 모이면 한 묶음 — 설계자는 6진법을 썼다.",
	"mural_starway": "별과 별을 잇는 빛의 길. 두 성계 사이로 별길이 이어진다.",
	"mural_giants": "작은 사람들이 거대한 생물 곁에 서 있다. 설계자는 거신과 함께 살았다.",
}

var world: Node = null
var _islands: Array = []
var _t := 0.0

# ------------------------------------------------------------------ base-6 numerals
## Digits (most significant first) -> value.
static func decode_base6(digits: Array) -> int:
	var v := 0
	for d in digits:
		v = v * 6 + int(d)
	return v

static func encode_base6(n: int) -> Array:
	if n <= 0:
		return [0]
	var out := []
	while n > 0:
		out.push_front(n % 6)
		n /= 6
	return out

## Three questions for the obelisk: read a base-6 numeral (high school also writes one).
## Each: {digits: Array, answer: int, choices: Array[int], ask: String}
static func puzzle(level: String, seed_value: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lo := 6
	var hi := 35
	match level:
		"elementary":
			lo = 6; hi = 30
		"middle":
			lo = 36; hi = 200
		"high":
			lo = 216; hi = 1200
	var out := []
	for i in 3:
		var n := rng.randi_range(lo, hi)
		var choices := [n]
		while choices.size() < 4:
			var wrong := n + rng.randi_range(-12, 12)
			if wrong > 0 and not choices.has(wrong):
				choices.append(wrong)
		choices.shuffle()
		var ask := "이 6진법 숫자는 10진법으로 얼마일까요?"
		out.append({"digits": encode_base6(n), "answer": n, "choices": choices, "ask": ask})
	return out

# ------------------------------------------------------------------ building
func setup(w: Node) -> void:
	world = w
	var L: Dictionary = w.layout
	if not (L.has("ruins") or L.has("horror") or L.has("floating")):
		queue_free()
		return
	name = "Ruins"
	var land := Layout.v2(L["landing"])
	var mural_i := 0
	var obelisk_i := 0
	for r in L.get("ruins", []):
		var c := Layout.v2(r["c"])
		var y: float = w.hf.height_at(c.x, c.y)
		var face := atan2(land.x - c.x, land.y - c.y)
		match r["type"]:
			"mural":
				_mural(c, y, face, MURALS[mural_i % MURALS.size()] if w.planet_id == "mnemosyne" else _mural_for(w.planet_id), mural_i)
				mural_i += 1
			"statue":
				_prop("statue_seated", Vector3(c.x, y - 0.3, c.y), face, 1.0, Vector3(9, 20, 9), "앉은 거상")
			"obelisk":
				_obelisk(c, y, face, obelisk_i)
				obelisk_i += 1
			"observatory":
				_observatory(c, y)
			"aqueduct":
				for k in 3:
					var p := c + Vector2(cos(face + PI * 0.5), sin(face + PI * 0.5)) * (k * 10.5)
					_prop("aqueduct_arch", Vector3(p.x, w.hf.height_at(p.x, p.y) - 0.3, p.y), face + PI * 0.5, 1.0, Vector3(10, 10, 2), "")
	for h in L.get("horror", []):
		var c := Layout.v2(h["c"])
		var y: float = w.hf.height_at(c.x, c.y)
		_prop("rib_fossil", Vector3(c.x, y - 0.4, c.y), c.angle(), 1.2, Vector3(6, 9, 18), "거대 늑골 화석")
		w.poi_targets.append({"pos": Vector3(c.x, y + 5.0, c.y), "radius": 8.0, "title": "거대 늑골 화석", "sub": "스캔하여 기록",
			"on_scan": func(): _once("fossil_%d_%d" % [int(c.x), int(c.y)], 50, "거대 늑골 화석", "늑골 하나가 집채만 하다. 아비시아의 거신은 아주 오래전부터 이곳을 걸었다.")})
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for f in L.get("floating", []):
		var c := Layout.v2(f["c"])
		_floating(Vector3(c.x, w.hf.height_at(c.x, c.y) + float(f["h"]), c.y), float(f["s"]), rng.randf() * TAU)

func _mural_for(pid: String) -> String:
	return "mural_seed" if pid == "verdant" else "mural_starway"

func _prop(model: String, pos: Vector3, rot: float, s: float, box: Vector3, tag: String) -> Node3D:
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	var path := P + model + ".glb"
	var n: Node3D = null
	if ResourceLoader.exists(path):
		n = ModelLib.instance_tinted(path, Color(style["rock"]).lightened(0.15), Color(style["glow"]))
		n.position = pos
		n.rotation.y = rot
		n.scale = Vector3.ONE * s
		add_child(n)
	if box != Vector3.ZERO:
		world._static_box(pos + Vector3(0, box.y * 0.5, 0), box * s, rot)
	if tag != "":
		var l := ModelLib.label3d(tag, 40, Color(style["glow"]).lightened(0.3))
		l.position = pos + Vector3(0, box.y * s + 2.0, 0)
		l.visibility_range_end = 90.0
		add_child(l)
	return n

func _mural(c: Vector2, y: float, face: float, mural: String, i: int) -> void:
	var n := _prop("mural_wall", Vector3(c.x, y - 0.2, c.y), face, 1.0, Vector3(14, 8, 1.5), "")
	if n:
		var tex_path := "res://assets/murals/%s.png" % mural
		if ResourceLoader.exists(tex_path):
			var tex: Texture2D = load(tex_path)
			var m := StandardMaterial3D.new()
			m.albedo_texture = tex
			m.emission_enabled = true
			m.emission_texture = tex
			m.emission_energy_multiplier = 0.55
			m.roughness = 0.9
			for mi in n.find_children("*", "MeshInstance3D", true, false):
				for s in mi.mesh.get_surface_count():
					var base: Material = mi.mesh.surface_get_material(s)
					if base and base.resource_name.begins_with("Mural"):
						mi.set_surface_override_material(s, m)
	var key := "mural_%s_%d" % [world.planet_id, i]
	var front := Vector3(sin(face), 0, cos(face))
	world.poi_targets.append({"pos": Vector3(c.x, y + 4.0, c.y) + front * 0.8, "radius": 7.0, "title": "설계자 벽화", "sub": "스캔하여 해독",
		"on_scan": func():
			if not GameState.seen_notes.has("ancient_murals"):
				GameState.seen_notes["ancient_murals"] = true
				Events.science_note.emit("ancient_murals")
			_once(key, 40, "벽화 해독", MURAL_TEXT.get(mural, ""))})

func _obelisk(c: Vector2, y: float, face: float, i: int) -> void:
	_prop("obelisk_glyph", Vector3(c.x, y - 0.2, c.y), face, 1.0, Vector3(2.2, 8, 2.2), "6진법 오벨리스크")
	var key := "obelisk_%s_%d" % [world.planet_id, i]
	world.interactables.append({"pos": Vector3(c.x, y, c.y), "r": 5.0, "prompt": "E · 6진법 오벨리스크 해독",
		"action": func(): Events.open_terminal.emit("puzzle:" + key)})

## Eight standing stones in a ring; the gap lines up with the sun (a sunrise sight line).
func _observatory(c: Vector2, y: float) -> void:
	var sun_az := float(world.planet.get("sky", {}).get("sun_az", 215.0))
	var gap := deg_to_rad(sun_az)
	for k in 9:
		var a := gap + (k + 0.5) / 9.0 * TAU
		if k == 8:
			continue   # the open slot faces the sun
		var p := c + Vector2(sin(a), -cos(a)) * 14.0
		_prop("observatory_stone", Vector3(p.x, world.hf.height_at(p.x, p.y) - 0.2, p.y), atan2(c.x - p.x, c.y - p.y), 1.0, Vector3(2, 5, 1.2), "")
	world.poi_targets.append({"pos": Vector3(c.x, y + 2.5, c.y), "radius": 10.0, "title": "별 관측소", "sub": "스캔하여 기록",
		"on_scan": func(): _once("observatory_" + world.planet_id, 50, "별 관측소", "돌기둥 사이의 빈틈이 해 뜨는 방향을 가리킨다. 설계자는 태양의 위치로 계절과 시간을 쟀다.")})

func _floating(pos: Vector3, s: float, phase: float) -> void:
	var body := AnimatableBody3D.new()
	body.sync_to_physics = true
	body.position = pos
	body.add_to_group("floating_island")
	body.set_meta("bob", phase)
	body.set_meta("base_y", pos.y)
	_islands.append(body)
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 5.2 * s
	cyl.height = 1.6 * s
	shape.shape = cyl
	shape.position = Vector3(0, -0.8 * s, 0)
	body.add_child(shape)
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	var path := P + "floating_rock.glb"
	if ResourceLoader.exists(path):
		var n := ModelLib.instance_tinted(path, Color(style["rock"]).lightened(0.2), Color(style["glow"]))
		n.scale = Vector3.ONE * s
		body.add_child(n)
	add_child(body)

func _physics_process(dt: float) -> void:
	_t += dt
	for b in _islands:
		(b as Node3D).position.y = float(b.get_meta("base_y")) + sin(_t * 0.5 + float(b.get_meta("bob"))) * 0.6

## Pays a one-time reward and logs it; returns false when already done.
func _once(key: String, sp: int, title: String, text: String) -> bool:
	if GameState.claimed.has("poi:" + key) or GameState.seen_notes.has("poi:" + key):
		Events.say(text)
		return false
	GameState.seen_notes["poi:" + key] = true
	var g := GameState.add_rewards(0, sp)
	GameState.add_journal(title, "%s (+%d SP)" % [text, g.y])
	Events.notify("%s · +%d SP" % [title, g.y])
	Events.say(text)
	return true
