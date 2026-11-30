class_name Creature
extends Node3D

## One alien creature. Movement styles: static, ground, patrol, fly, water.
## Tools interact through receive_scan / receive_capture / receive_laser.

signal removed(c: Creature)

const HEAD_TURN_MAX := deg_to_rad(70.0)   # walking creatures turn their head at most this far
const DRAW_RANGE := 240.0          # ordinary creatures: drawn to 240 m, animated to 260 m
const ANIM_RANGE := 260.0
const GIANT_SCALE := 3.0           # leviathan, void jelly: seen from afar (spec v3 §12)
const GIANT_RANGE := 600.0         # giants are drawn and keep walking / bobbing to 600 m

const MODEL_DIR := "res://assets/models/creatures/creature_%s.glb"
const LOD_DIR := "res://assets/models/creatures/creature_%s_lod.glb"   # v4.2: one-piece far model
const LOD_NEAR := 32.0             # the far model is drawn beyond this (x scale / 1.5 for big species;
const LOD_NEAR_LOW := 20.0         # phones switch sooner; giants keep the full model to GIANT_RANGE)

var species: Dictionary
var home := Vector3.ZERO
var hp := 100.0
var radius := 1.4
var state := "idle"          # idle | wander | chase | captured | dead
var scan_progress := 0.0
var capture_progress := 0.0
var hf  # HeightField or CaveHeight (same query API)
var water_level := 0.0
var player: Node3D = null
var _model: Node3D
var _label: Label3D
var _t := 0.0
var _phase := 0.0
var _target := Vector3.ZERO
var _attack_cd := 0.0
var _wing_l: Node3D
var _wing_r: Node3D
var head: Node3D = null      # eye flowers / sentinels turn this toward the player
var _legs: Array = []        # Leg_0..Leg_5 of giant walkers
var _pulse: Node3D = null    # flesh-tree pods
var _far: Node3D = null      # the far model (child of _model), its wings flap with the near ones
var _far_wing_l: Node3D = null
var _far_wing_r: Node3D = null
var _flash := 0.0
var leash := 0.0             # >0: never move further than this from home (cave guardians)
var _call_cd := randf_range(4.0, 20.0)   # spec v3.2 §3.2: an occasional call when the player is near

func setup(sp: Dictionary, pos: Vector3, field, wl: float, phase: float) -> void:
	species = sp
	home = pos
	hf = field
	water_level = wl
	_phase = phase
	hp = float(sp["max_hp"])
	position = pos
	_target = pos
	var col := Color(sp["color"])
	var skin := col.lerp(Color(0.85, 0.85, 0.85), 0.35)
	_model = CreatureLook.instance(MODEL_DIR % sp["archetype"], skin, col)
	var s := float(sp.get("scale", 1.0))
	_model.scale = Vector3.ONE * s
	add_child(_model)
	radius = 1.2 * s
	_wing_l = _model.find_child("Wing_L", true, false)
	_wing_r = _model.find_child("Wing_R", true, false)
	head = _model.find_child("Head", true, false)
	_pulse = _model.find_child("Pulse", true, false)
	for i in 8:
		var leg := _model.find_child("Leg_%d" % i, true, false)
		if leg:
			_legs.append(leg)
	var far_end := GIANT_RANGE if is_giant() else DRAW_RANGE
	var lod_at := 0.0
	if not is_giant() and ResourceLoader.exists(LOD_DIR % sp["archetype"]):
		lod_at = (LOD_NEAR_LOW if GameState.quality == "low" else LOD_NEAR) * maxf(1.0, s / 1.5)
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		mi.visibility_range_end = lod_at if lod_at > 0.0 else far_end
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if lod_at > 0.0:
		_far = CreatureLook.instance(LOD_DIR % sp["archetype"], skin, col, CreatureLook.atlas_of(_model))
		_far.name = "FarModel"
		_far_wing_l = _far.find_child("Wing_L", true, false)
		_far_wing_r = _far.find_child("Wing_R", true, false)
		for mi in _far.find_children("*", "MeshInstance3D", true, false):
			mi.visibility_range_begin = lod_at
			mi.visibility_range_end = far_end
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_model.add_child(_far)
	Lighting.add_rim(_model, col.lightened(0.25), 0.75)
	_label = ModelLib.label3d("", 36, Color(0.75, 1.0, 0.9))
	_label.position.y = 2.6 * s + 0.6
	_label.visibility_range_end = 32.0
	add_child(_label)
	refresh_label()

## Huge species (scale >= 3: leviathan, void jelly) are landmarks seen across the plains.
func is_giant() -> bool:
	return float(species.get("scale", 1.0)) >= GIANT_SCALE

func refresh_label() -> void:
	if GameState.discovered.has(species["id"]):
		_label.text = species["name"]
		_label.modulate = Color(0.75, 1.0, 0.9)
	else:
		_label.text = "미확인 생체 신호"
		_label.modulate = Color(1.0, 0.85, 0.5)

func is_alive() -> bool:
	return state != "dead" and state != "captured"

func aim_point() -> Vector3:
	return global_position + Vector3(0, radius * 0.9, 0)

func receive_scan(amount: float) -> bool:
	scan_progress = minf(1.0, scan_progress + amount)
	return scan_progress >= 1.0

## Predators must be weakened first: aggressive and above half health.
func resists_capture() -> bool:
	return species["aggressive"] and hp > float(species["max_hp"]) * 0.5

func receive_capture(amount: float) -> bool:
	if resists_capture():
		return false
	capture_progress = minf(1.0, capture_progress + amount)
	if capture_progress >= 1.0:
		state = "captured"
		_vanish()
		return true
	return false

func receive_laser(dmg: float) -> bool:
	hp -= dmg
	_flash = 0.15
	if species["aggressive"] or species["move"] == "patrol":
		state = "chase"
	if hp <= 0.0:
		state = "dead"
		_vanish()
		return true
	return false

func _vanish() -> void:
	if state == "captured":
		_dissolve()
		return
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE * 0.05, 0.4)
	tw.tween_callback(func(): visible = false; removed.emit(self))

## Captured (spec v3.2 §4.3): the body breaks into particles drawn into the capture device
## in front of the explorer's eye, while the model shrinks away.
func _dissolve() -> void:
	var sink := Callable()
	var cam = player.get("camera") if player != null else null
	if cam is Camera3D:
		sink = func() -> Vector3: return ExplorerTools.muzzle(cam) if is_instance_valid(cam) else global_position
	if get_parent() != null:
		ToolFX.dissolve(get_parent(), self, Color(species["color"]), sink)
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE * 0.05, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(func(): visible = false; removed.emit(self))

func revive() -> void:
	hp = float(species["max_hp"])
	state = "idle"
	scan_progress = 0.0
	capture_progress = 0.0
	scale = Vector3.ONE
	position = home
	visible = true

func _process(dt: float) -> void:
	if not visible:
		return
	_t += dt
	var dist_p := 9999.0
	if player:
		dist_p = global_position.distance_to(player.global_position)
		if dist_p > (GIANT_RANGE if is_giant() else ANIM_RANGE):
			return   # far away: skip animation (giants stay alive on the horizon)
	_call_cd -= dt
	if _call_cd <= 0.0:
		_call_cd = randf_range(10.0, 26.0)
		if is_alive() and dist_p < (300.0 if is_giant() else 45.0):
			Audio.creature_call(species, aim_point())
	match species["move"]:
		"static":
			_model.rotation.z = sin(_t * 0.9 + _phase) * 0.04
			_model.scale.y = _model.scale.x * (1.0 + sin(_t * 1.7 + _phase) * 0.03)
		"water":
			position.y = water_level + sin(_t * 1.1 + _phase) * 0.12
			rotation.y += dt * 0.08
		"fly":
			var a := _t * 0.25 + _phase
			var target := home + Vector3(cos(a) * 14.0, 5.0 + sin(_t * 0.7 + _phase) * 1.5, sin(a) * 14.0)
			_face(target - position)
			position = position.lerp(target, clampf(dt * 1.5, 0, 1))
			_flap(2.2)
		"ground", "patrol":
			_walk(dt, dist_p)
	_animate_parts(dt, dist_p)
	if _flash > 0.0:
		_flash -= dt
		_model.visible = fmod(_flash, 0.06) > 0.03 or _flash <= 0.0

## v3 archetypes: watching heads, swinging giant legs, pulsing pods, giants' tremor.
func _animate_parts(dt: float, dist_p: float) -> void:
	if head and player and dist_p < 45.0:
		var local := global_transform.affine_inverse() * player.global_position - head.position
		var want := atan2(local.x, local.z)
		if species.get("move", "") != "static":
			want = clampf(want, -HEAD_TURN_MAX, HEAD_TURN_MAX)   # animals: no owl-like spins; rooted plants may swivel
		head.rotation.y = lerp_angle(head.rotation.y, want, clampf(dt * 2.5, 0.0, 1.0))
	if not _legs.is_empty():
		for i in _legs.size():
			(_legs[i] as Node3D).rotation.x = sin(_t * 1.4 + i * PI / 3.0) * 0.32
	if _pulse:
		_pulse.scale = Vector3.ONE * (1.0 + 0.09 * sin(_t * 2.2 + _phase))
	var R := float(species.get("tremor", 0.0))
	if R > 0.0 and player and dist_p < R and is_alive():
		var k := (1.0 - dist_p / R) * (0.4 + 0.6 * absf(sin(_t * 1.4)))
		player.shake = maxf(player.shake, 0.14 * k)
		if dist_p < radius + 3.0:
			GameState.apply_damage(dt * 2.0, 0.0, species["name"] + "의 발걸음")

func _walk(dt: float, dist_p: float) -> void:
	var aggressive: bool = species["aggressive"]
	if aggressive and dist_p < 16.0:
		state = "chase"
	if state == "chase" and player:
		_target = player.global_position
		if leash > 0.0:
			var off := Vector3(_target.x - home.x, 0, _target.z - home.z)
			if off.length() > leash:
				_target = home + off.normalized() * leash
		if dist_p > 34.0:
			state = "wander"
	elif position.distance_to(_target) < 1.5 or state == "idle":
		var r := 18.0 if species["move"] == "patrol" else 7.0
		if float(species.get("scale", 1.0)) >= 3.0:
			r = 140.0   # giants roam the plains
		if leash > 0.0:
			r = minf(r, leash)
		var a := randf() * TAU
		_target = home + Vector3(cos(a) * r, 0, sin(a) * r)
		state = "wander"
	var to := _target - position
	to.y = 0.0
	var speed := (5.5 if state == "chase" else 1.6) * (1.0 if species["move"] == "patrol" else 0.6)
	if float(species.get("scale", 1.0)) >= 3.0:
		speed = 2.2
	if to.length() > 0.2:
		var step := to.normalized() * speed * dt
		var nx := position.x + step.x
		var nz := position.z + step.z
		if hf.height_at(nx, nz) > water_level + 0.3 and hf.biome_at(nx, nz) != HeightField.BIOME_RIVER:
			position.x = nx
			position.z = nz
		else:
			_target = home
		_face(to)
	position.y = hf.height_at(position.x, position.z)
	_model.position.y = absf(sin(_t * 7.0)) * 0.05
	_attack_cd -= dt
	if state == "chase" and aggressive and dist_p < radius + 1.6 and _attack_cd <= 0.0:
		_attack_cd = 1.4
		GameState.apply_damage(8.0, 0.0, species["name"] + "의 공격")
		Events.screen_flash.emit(Color(1, 0.2, 0.2), 0.35)

func _face(dir: Vector3) -> void:
	if Vector2(dir.x, dir.z).length() < 0.01:
		return
	# models look along local +Z (see tools/blender/gen_creatures.py)
	rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), 0.1)

func _flap(speed: float) -> void:
	var a := sin(_t * speed * 3.0) * 0.5
	for w in [_wing_l, _far_wing_l]:
		if w:
			w.rotation.z = a
	for w in [_wing_r, _far_wing_r]:
		if w:
			w.rotation.z = -a
