class_name CityNpc
extends Node3D
## A city NPC of Nova Terra (spec v4.2 §7c): Elena (mission board) and Victor (workshop) as skinned
## film-look models from the citizens' kit (assets/models/characters/city_<id>.glb, textures in
## assets/textures/citizens/<id>_*.png), drawn with the citizens' film shader (low quality: the light
## crowd shader). While they stand at their stations they breathe, shift their weight, blink, look
## about and at the player who comes close (head and eyes), and gesture now and then: Elena checks
## the slate in her left hand and explains with the right, Victor folds his arms, sets his hands on
## his hips or wipes them. A contact shadow sits under the feet. The station itself (interaction,
## name tag, shelter) stays with novaterra.gd.

const LOOK_RANGE := 6.0
const GESTURES := {
	"elena": ["slate", "slate", "explain", "rest", "slate", "point"],
	"victor": ["crossed", "hips", "rest", "crossed", "wipe", "explain"],
}

var id := ""
var model_path := ""
var skel: Skeleton3D = null
var look := 0.0                  # head yaw relative to the body (rad)
var gaze_weight := 0.0           # 0 .. 1 how much they look at the player
var _b := {}                     # bone name -> index
var _rest := {}                  # bone name -> rest origin
var _clock := 0.0
var _g := "rest"
var _gt := 2.0
var _cur := {}                   # smoothed joint values
var _gz := Vector2.ZERO
var _seed := 0.0
var _player: Node3D = null

## Builds the NPC `npc_id` (elena | victor); `player` is looked at when close.
func setup(npc_id: String, player: Node3D) -> void:
	id = npc_id
	_player = player
	_seed = float(npc_id.hash() % 1000) / 100.0
	model_path = "res://assets/models/characters/city_%s.glb" % npc_id
	var scene: PackedScene = load(model_path)
	var root: Node3D = scene.instantiate()
	root.name = "Model"
	add_child(root)
	var mi: MeshInstance3D = root.find_children("*", "MeshInstance3D", true, false)[0]
	skel = root.find_children("*", "Skeleton3D", true, false)[0]
	var cols := _colours(mi.mesh)
	mi.mesh = Crowd.merge_film(mi.mesh, cols["Skin"])
	var low: bool = GameState.quality == "low"
	var body_mat: ShaderMaterial
	if low or not ResourceLoader.exists(Crowd.TEX % [npc_id, "albedo"]):
		body_mat = ShaderMaterial.new()
		body_mat.shader = Crowd.SHADER
	else:
		body_mat = Crowd.film_material(npc_id, Crowd.FILM_SKIN_SHADER)
	for key in ["pal_a", "pal_b", "pal_h"]:
		var c: Color = cols[{"pal_a": "Cloth", "pal_b": "ClothB", "pal_h": "Hair"}[key]]
		var arr := PackedVector3Array()
		for k in 8:
			arr.append(Vector3(c.r, c.g, c.b))
		body_mat.set_shader_parameter(key, arr)
	mi.set_surface_override_material(0, body_mat)
	if mi.mesh.get_surface_count() > 1:
		var card := Crowd.card_material(npc_id)
		var hc: Color = cols["Hair"]
		var arr2 := PackedVector3Array()
		for k in 8:
			arr2.append(Vector3(hc.r, hc.g, hc.b))
		card.set_shader_parameter("pal_h", arr2)
		mi.set_surface_override_material(1, card)
	var skin: Color = cols["Skin"]
	var tint := Color(skin.r, skin.g, skin.b, 0.0)
	if not low and Crowd.NPC_FACE.has(npc_id):   # T10b: their own face tile (the portrait kit's head)
		tint = Crowd.with_face(tint, Crowd.NPC_FACE[npc_id])
	mi.set_instance_shader_parameter("tint_cd", tint)
	for b in skel.get_bone_count():
		_b[skel.get_bone_name(b)] = b
		_rest[skel.get_bone_name(b)] = skel.get_bone_rest(b).origin
	if not low:
		var disc := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.9, 0.7)
		q.orientation = PlaneMesh.FACE_Y
		var m := ShaderMaterial.new()
		m.shader = Crowd.CONTACT_SHADER
		m.set_shader_parameter("darkness", 0.5)
		q.material = m
		disc.mesh = q
		disc.position = Vector3(0, 0.012, 0)
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(disc)
	_process(0.0)

## Linear colours of the model's tinted materials (they become the palettes of the film shader).
static func _colours(mesh: Mesh) -> Dictionary:
	var out := {"Skin": Color(0.8, 0.6, 0.5), "Cloth": Color(0.3, 0.3, 0.35), "ClothB": Color(0.5, 0.5, 0.5), "Hair": Color(0.1, 0.08, 0.06)}
	for s in mesh.get_surface_count():
		var m: Material = mesh.surface_get_material(s)
		if m is BaseMaterial3D and out.has(m.resource_name):
			out[m.resource_name] = (m as BaseMaterial3D).albedo_color.srgb_to_linear()
	return out

func _bone(nm: String, xf: Transform3D) -> void:
	if _b.has(nm):
		skel.set_bone_pose(_b[nm], xf)

func _ease(key: String, v: float, dt: float, rate: float = 3.0) -> float:
	var c: float = lerpf(float(_cur.get(key, v)), v, clampf(dt * rate, 0.0, 1.0)) if dt > 0.0 else v
	_cur[key] = c
	return c

func _process(dt: float) -> void:
	if skel == null:
		return
	_clock += dt
	var c := _clock + _seed
	# gestures: a new one every few seconds; explaining when the player is close
	_gt -= dt
	var near := false
	var to := Vector3.ZERO
	var head_w: Vector3 = global_transform * ((_rest.get("Body", Vector3(0, 0.9, 0)) as Vector3) + (_rest.get("Head", Vector3(0, 0.6, 0)) as Vector3) + Vector3(0, 0.1, 0))
	if _player and is_instance_valid(_player):
		to = _player.global_position + Vector3(0, Player.EYE_HEIGHT, 0) - head_w   # (its origin is the middle of the body)
		near = to.length() < LOOK_RANGE and to.normalized().dot(global_transform.basis.z) > -0.2
	if _gt <= 0.0:
		var pool: Array = GESTURES.get(id, ["rest"])
		var k := int(floorf(c * 0.37 + _seed)) % pool.size()
		_g = "explain" if near and int(c) % 3 == 0 else pool[k]
		_gt = 3.5 + fposmod(c * 1.7, 4.0)
	var J := {"ua_l": 0.04, "ua_r": 0.04, "fa_l": 0.16, "fa_r": 0.16, "in_l": 0.0, "in_r": 0.0, "sp_l": 0.06, "sp_r": 0.06, "nod": 0.0}
	match _g:
		"slate":
			J.merge({"ua_l": -0.3, "fa_l": 1.35, "in_l": 0.45, "nod": 0.32}, true)
		"explain":
			J.merge({"ua_r": -0.4, "fa_r": 1.15 + 0.25 * sin(c * 4.6), "in_r": 0.35, "nod": 0.04 * sin(c * 2.3)}, true)
			if id == "elena":
				J.merge({"ua_l": -0.25, "fa_l": 1.2, "in_l": 0.4}, true)
		"point":
			J.merge({"ua_r": -1.2 + 0.05 * sin(c * 2.0), "fa_r": 0.1, "sp_r": 0.15, "ua_l": -0.25, "fa_l": 1.2, "in_l": 0.4}, true)
		"crossed":
			J.merge({"ua_l": -0.16, "ua_r": -0.16, "in_l": 1.15, "in_r": 1.15, "fa_l": 1.7, "fa_r": 1.7}, true)
		"hips":
			J.merge({"ua_l": 0.12, "ua_r": 0.12, "sp_l": 0.4, "sp_r": 0.4, "in_l": 1.35, "in_r": 1.35, "fa_l": 1.45, "fa_r": 1.45}, true)
		"wipe":
			var wv := sin(c * 5.0)
			J.merge({"ua_l": -0.5, "ua_r": -0.5, "fa_l": 1.3 + 0.15 * wv, "fa_r": 1.3 - 0.15 * wv, "in_l": 0.7, "in_r": 0.7, "nod": 0.3}, true)
	for k in J:
		J[k] = _ease(k, J[k], dt, 2.5)
	# weight shift and breathing
	var ws := sin(c * 0.55)
	var pel: Vector3 = _rest.get("Body", Vector3(0, 0.9, 0))
	_bone("Body", Transform3D(Basis(Vector3.BACK, 0.022 * ws) * Basis(Vector3.UP, 0.03 * sin(c * 0.31)), pel + Vector3(0.012 * ws, -0.004 * absf(ws), 0)))
	for s in ["L", "R"]:
		var ld := maxf(0.0, ws if s == "R" else -ws)
		_bone("Thigh_" + s, Transform3D(Basis(Vector3.RIGHT, -0.05 * ld), _rest.get("Thigh_" + s, Vector3.ZERO)))
		_bone("Shin_" + s, Transform3D(Basis(Vector3.RIGHT, 0.1 * ld), _rest.get("Shin_" + s, Vector3.ZERO)))
		_bone("Foot_" + s, Transform3D(Basis(Vector3.RIGHT, -0.05 * ld), _rest.get("Foot_" + s, Vector3.ZERO)))
	var br := 0.5 + 0.5 * sin(c * TAU * 0.23)
	_bone("Chest", Transform3D(Basis().scaled(Vector3(1.0 + 0.008 * br, 1.0 + 0.012 * br, 1.0 + 0.03 * br)), _rest.get("Chest", Vector3.ZERO)))
	_bone("UpperArm_L", Transform3D(Crowd._arm(J["ua_l"], J["sp_l"], -float(J["in_l"])), _rest.get("UpperArm_L", Vector3.ZERO)))
	_bone("UpperArm_R", Transform3D(Crowd._arm(J["ua_r"], -float(J["sp_r"]), J["in_r"]), _rest.get("UpperArm_R", Vector3.ZERO)))
	_bone("Forearm_L", Transform3D(Basis(Vector3.RIGHT, -float(J["fa_l"])), _rest.get("Forearm_L", Vector3.ZERO)))
	_bone("Forearm_R", Transform3D(Basis(Vector3.RIGHT, -float(J["fa_r"])), _rest.get("Forearm_R", Vector3.ZERO)))
	# the head looks about, and at the player who comes close; the eyes lead
	gaze_weight = move_toward(gaze_weight, 1.0 if near else 0.0, dt * 1.5)
	var want := Vector2(0.45 * sin(c * 0.21) + 0.15 * sin(c * 0.67), 0.05 * sin(c * 0.4))
	if near:
		var d := (global_transform.basis.inverse() * to)
		want = want.lerp(Vector2(clampf(atan2(d.x, d.z), -1.0, 1.0), clampf(-atan2(d.y, Vector2(d.x, d.z).length()), -0.4, 0.4)), gaze_weight)
	_gz = _gz.lerp(want, clampf(dt * 3.0, 0.0, 1.0)) if dt > 0.0 else want
	look = _gz.x * 0.8
	var nod: float = _gz.y * 0.7 + float(J["nod"]) * (1.0 - gaze_weight * 0.7)
	_bone("Head", Transform3D(Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, nod), _rest.get("Head", Vector3.ZERO)))
	var sac := floorf(c * 1.1)
	var eye := Vector2(clampf(_gz.x - look, -0.4, 0.4) + sin(sac * 12.9898) * 0.05, clampf(_gz.y - nod, -0.3, 0.3) + sin(sac * 78.233) * 0.03)
	var bt := fposmod(c, 3.4 + fposmod(_seed, 1.5))
	var blink := 0.0
	if bt < 0.07:
		blink = bt / 0.07
	elif bt < 0.2:
		blink = 1.0 - (bt - 0.07) / 0.13
	for s in ["L", "R"]:
		_bone("Eye_" + s, Transform3D(Basis(Vector3.UP, eye.x) * Basis(Vector3.RIGHT, eye.y), _rest.get("Eye_" + s, Vector3.ZERO)))
		_bone("Lid_" + s, Transform3D(Basis(Vector3.RIGHT, blink * 1.05 + maxf(eye.y, 0.0) * 0.5), _rest.get("Lid_" + s, Vector3.ZERO)))
	if _b.has("Coat"):
		_bone("Coat", Transform3D(Basis(Vector3.RIGHT, 0.015 * sin(c * 0.8)), _rest.get("Coat", Vector3.ZERO)))
