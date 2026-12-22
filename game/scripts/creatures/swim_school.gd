class_name SwimSchool
extends Creature
## v4.2 §6.4: a school of small fish (species "swim": "school") — one creature for the tools (the
## scanner reads the school, the capture tool takes one fish at a time, the laser kills one) drawn
## as a MultiMesh of the fish's one-piece far model, with the near model's atlas.
## Boids: every fish steers by separation (away from neighbours closer than SEP_R), alignment (its
## neighbours' mean velocity) and cohesion (their centre), plus a pull toward the school's goal and
## away from the surface, the seabed and shallow water. The rules run at BOID_HZ (4 Hz far away,
## staggered by phase); positions move every frame and are held inside the water band (see
## Creature.water_band): 1-30 m under the surface, above the seabed, never over dry or shallow ground.
## A swimming explorer draws a curious school round them and scatters a shy one.

const BOID_HZ := 12.0
const BOID_HZ_FAR := 4.0
const NEIGHBOUR_R := 2.6
const SEP_R := 0.85
const W_SEP := 3.0
const W_ALI := 0.9
const W_COH := 0.6
const W_GOAL := 1.0
const W_EDGE := 3.0
const CRUISE := 1.8            # m/s
const FLEE := 4.6
const ACCEL := 4.0             # m/s² the rules may steer by
const GOAL_R := 24.0           # the school wanders this far from home
const DRAW_R := 140.0          # drawn and simulated to here (the sea hides fish further away)

static var _meshes := {}       # species id | quality -> Mesh with the tinted materials

var count := 0
var capacity := 0
var fish_pos := PackedVector3Array()
var fish_vel := PackedVector3Array()
var min_separation := INF      # closest pair at the last rules step (tests)
var _mm: MultiMeshInstance3D
var _goal := Vector3.ZERO
var _goal_t := 0.0
var _boid_acc := 0.0
var _rng := RandomNumberGenerator.new()
var _aim_at := Vector3.INF     # a single fish's position while it is captured (dissolve effect)

func setup(sp: Dictionary, pos: Vector3, field, wl: float, phase: float) -> void:
	species = sp
	speed_mult = float(sp.get("speed_mult", 1.0))   # v4.6 §C (this setup does not call Creature's)
	home = pos
	hf = field
	water_level = wl
	_phase = phase
	hp = float(sp["max_hp"])
	position = pos
	_boid_acc = fposmod(phase * 0.37, 1.0) / BOID_HZ   # schools run their rules on different frames
	_rng.seed = hash("%s:%d:%d:%d" % [sp["id"], int(pos.x), int(pos.z), GameState.run_seed])
	var r: Array = sp.get("school", [12, 18])
	capacity = _rng.randi_range(int(r[0]), int(r[1]))
	if GameState.quality == "low":
		capacity = maxi(8, int(capacity * 0.65))
	_mm = MultiMeshInstance3D.new()
	_mm.name = "School"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _fish_mesh(sp)
	mm.instance_count = capacity
	_mm.multimesh = mm
	_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mm.visibility_range_end = DRAW_R
	add_child(_mm)
	_scatter_fish()
	_label = ModelLib.label3d("", 36, Color(0.75, 1.0, 0.9))
	Legible.leave(_label)   # (_size_name keeps it readable)
	_label.visibility_range_end = NAME_RANGE
	_name_y = 1.2
	add_child(_label)
	refresh_label()
	_size_name(0.0)
	_pick_goal()
	_update_drawing(0.0)

## The fish model: the far model's one mesh with the near model's tinted, textured materials.
static func _fish_mesh(sp: Dictionary) -> Mesh:
	var key := "%s|%s" % [sp["id"], GameState.quality]
	if _meshes.has(key):
		return _meshes[key]
	var col := Color(sp["color"])
	var skin := col.lerp(Color(0.85, 0.85, 0.85), 0.35)
	var near := CreatureLook.instance(MODEL_DIR % sp["archetype"], skin, col)
	var far := CreatureLook.instance(LOD_DIR % sp["archetype"], skin, col, CreatureLook.atlas_of(near))
	var mi := far.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var mesh: Mesh = mi.mesh.duplicate()
	for s in mesh.get_surface_count():
		mesh.surface_set_material(s, mi.get_surface_override_material(s))
	near.free()
	far.free()
	_meshes[key] = mesh
	return mesh

func _scatter_fish() -> void:
	count = capacity
	fish_pos.resize(capacity)
	fish_vel.resize(capacity)
	for i in capacity:
		var p := home + Vector3(_rng.randf_range(-2.0, 2.0), _rng.randf_range(-0.6, 0.6), _rng.randf_range(-2.0, 2.0))
		p = _hold(p, home)
		fish_pos[i] = p
		var a := _rng.randf() * TAU
		fish_vel[i] = Vector3(cos(a), 0.0, sin(a)) * CRUISE * 0.5
	position = _centre()

## Keeps a fish inside the water band; a step into shallow water is refused (it stays at `from`).
func _hold(p: Vector3, from: Vector3) -> Vector3:
	var band := Creature.water_band(hf, p.x, p.z, hf.water_level)
	if band.is_empty():
		p.x = from.x
		p.z = from.z
		band = Creature.water_band(hf, p.x, p.z, hf.water_level)
	if band.is_empty():
		p.y = minf(p.y, hf.water_level - SWIM_MIN_DEPTH)
		return p
	p.y = clampf(p.y, band[0], band[1])
	return p

func _centre() -> Vector3:
	var c := Vector3.ZERO
	for i in count:
		c += fish_pos[i]
	return c / maxf(1.0, float(count))

func _pick_goal() -> void:
	for i in 10:
		var a := _rng.randf() * TAU
		var r := sqrt(_rng.randf()) * GOAL_R
		var x := home.x + cos(a) * r
		var z := home.z + sin(a) * r
		var band := _depth_band(x, z)
		if not band.is_empty():
			_goal = Vector3(x, _rng.randf_range(band[0], band[1]), z)
			_goal_t = 18.0
			return
	_goal = home
	_goal_t = 10.0

func is_swimmer() -> bool:
	return true

func aim_point() -> Vector3:
	return _aim_at if _aim_at != Vector3.INF else global_position

## Review (v4.2): fish the capture tool takes from one school (a school is not a money press).
const SPECIMENS := 2
var taken := 0

## Why the capture tool takes no more from this school ("" while it still does).
func capture_refusal() -> String:
	return "이 떼에서는 표본을 충분히 얻었습니다" if taken >= SPECIMENS else ""

func receive_capture(amount: float) -> bool:
	if resists_capture() or count <= 0 or taken >= SPECIMENS:
		return false
	capture_progress = minf(1.0, capture_progress + amount)
	if capture_progress < 1.0:
		return false
	capture_progress = 0.0
	taken += 1
	_take_one(true)
	return true

func receive_laser(dmg: float) -> bool:
	if laser_absorbed():
		return false
	hp -= dmg
	_flee_t = 5.0
	if hp > 0.0:
		return false
	hp = float(species["max_hp"])
	_take_one(false)
	return true

## One fish leaves the school (captured or lost to the laser); the school goes when none are left.
func _take_one(captured: bool) -> void:
	var i := count - 1
	_aim_at = fish_pos[i]
	if captured and get_parent() != null:
		var cam = player.get("camera") if player != null else null
		var sink := Callable()
		if cam is Camera3D:
			sink = func() -> Vector3: return ExplorerTools.muzzle(cam) if is_instance_valid(cam) else global_position
		var keep := radius
		radius = 0.4
		ToolFX.dissolve(get_parent(), self, Color(species["color"]), sink)
		radius = keep
	_aim_at = Vector3.INF
	count -= 1
	_mm.multimesh.visible_instance_count = count
	_flee_t = 4.0
	if count <= 0:
		state = "captured" if captured else "dead"
		visible = false
		removed.emit(self)

func revive() -> void:
	hp = float(species["max_hp"])
	state = "idle"
	scan_progress = 0.0
	capture_progress = 0.0
	taken = 0   # a new school: its own specimens
	visible = true
	_scatter_fish()
	_mm.multimesh.visible_instance_count = -1

func _process(dt: float) -> void:
	if not visible:
		return
	_t += dt
	var dist_p := 9999.0
	if player:
		dist_p = global_position.distance_to(player.global_position)
		if dist_p > DRAW_R:
			return
	_size_name(dist_p)
	step(dt, dist_p)

## One frame of the school (also driven by the tests).
func step(dt: float, dist_p: float = 9999.0) -> void:
	_flee_t = maxf(0.0, _flee_t - dt)
	_goal_t -= dt
	var pp := player.global_position if player else home
	var near := player != null and dist_p < SWIM_SENSE and explorer_in_water()
	var temper: String = species.get("temper", "shy")
	if near and temper == "shy":
		_flee_t = maxf(_flee_t, 1.0)
	if _flee_t > 0.0:
		var away := global_position - pp
		away.y = 0.0
		_goal = global_position + (away.normalized() if away.length() > 0.1 else Vector3.FORWARD) * 12.0
		_goal_t = 2.0
	elif near and temper == "curious":
		var side := Vector3(cos(_t * 0.35 + _phase), 0.0, sin(_t * 0.35 + _phase)) * 4.0
		_goal = pp + side
		_goal_t = 1.0
	elif _goal_t <= 0.0 or global_position.distance_to(_goal) < 2.5:
		_pick_goal()
	_boid_acc += dt
	var hz := BOID_HZ if dist_p < 60.0 else BOID_HZ_FAR
	if _boid_acc >= 1.0 / hz:
		rules(_boid_acc)
		_boid_acc = 0.0
	var top := (FLEE if _flee_t > 0.0 else CRUISE) * speed_mult
	for i in count:
		var v := fish_vel[i]
		if v.length() > top:
			v = v.normalized() * top
			fish_vel[i] = v
		var p := fish_pos[i]
		var np := _hold(p + v * dt, p)
		if np.x == p.x and np.z == p.z and v.length() > 0.01:
			var back := home - p
			back.y = 0.0
			fish_vel[i] = back.normalized() * CRUISE * 0.6   # shallow water ahead: turn for home
		fish_pos[i] = np
	_update_drawing(dt)

## The boids rules (separation, alignment, cohesion) plus the goal and the water's edges, applied
## as accelerations for `dt` seconds.
func rules(dt: float) -> void:
	var goal_pull := W_GOAL * (2.2 if _flee_t > 0.0 else 1.0)
	var closest := INF
	var wl: float = hf.water_level
	for i in count:
		var p := fish_pos[i]
		var sep := Vector3.ZERO
		var ali := Vector3.ZERO
		var coh := Vector3.ZERO
		var n := 0
		for j in count:
			if j == i:
				continue
			var d := p - fish_pos[j]
			var l := d.length()
			if l < closest and j > i:
				closest = l
			if l < NEIGHBOUR_R:
				n += 1
				ali += fish_vel[j]
				coh += fish_pos[j]
				if l < SEP_R:
					sep += d.normalized() * (SEP_R - l) / SEP_R if l > 1e-4 else Vector3(0.1, 0, 0)
		var acc := sep * W_SEP
		if n > 0:
			acc += (ali / n - fish_vel[i]) * W_ALI
			acc += (coh / n - p) * W_COH
		var g := _goal - p
		acc += g.normalized() * goal_pull if g.length() > 0.5 else Vector3.ZERO
		var band := Creature.water_band(hf, p.x, p.z, wl)
		if not band.is_empty():
			if p.y > band[1] - 0.4:
				acc.y -= W_EDGE
			elif p.y < band[0] + 0.4:
				acc.y += W_EDGE
		var ahead := p + fish_vel[i] * 1.5
		if Creature.water_band(hf, ahead.x, ahead.z, wl).is_empty():
			var back := home - p
			back.y = 0.0
			acc += back.normalized() * W_EDGE
		if acc.length() > ACCEL:
			acc = acc.normalized() * ACCEL
		var nv := fish_vel[i] + acc * dt
		nv.y *= 0.9   # fish swim mostly level
		fish_vel[i] = nv
	min_separation = closest
	var c := _centre()
	var spread := 0.0
	for i in count:
		spread = maxf(spread, fish_pos[i].distance_to(c))
	radius = clampf(spread * 0.8, 1.0, 3.5)

func _update_drawing(_dt: float) -> void:
	var c := _centre()
	position = c
	var s := float(species.get("scale", 1.0))
	var mm := _mm.multimesh
	for i in count:
		var v := fish_vel[i]
		var hv := Vector2(v.x, v.z).length()
		var dir := Vector3(v.x, clampf(v.y, -hv * 0.6, hv * 0.6), v.z)
		if dir.length() < 0.01:
			dir = Vector3(0, 0, 1)
		var b := Basis.looking_at(dir.normalized(), Vector3.UP, true)   # the model looks along +Z
		b = b * Basis(Vector3.UP, sin(_t * 9.0 + float(i) * 1.7) * 0.18)   # the tail beat sways the body
		mm.set_instance_transform(i, Transform3D(b.scaled(Vector3.ONE * s), fish_pos[i] - c))
