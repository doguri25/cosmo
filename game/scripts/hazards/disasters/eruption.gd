class_name Eruption
extends Disaster
## Volcanic eruption (spec v4 §4). Data: "disaster": "eruption", optional "vent": [x, z] (else
## the layout's volcano — the crater with negative depth — else its highest peak), "flow_len"
## (m the lava may run).
##  WARNING  precursors: the ground bulges (tiltmeter reading on the HUD), volcanic gas
##           (SO₂) streams from the vent, micro-tremors (the event's warn_shake).
##  ACTIVE   an ash column rises from the vent; ash falls around the explorer (lower visibility,
##           suit wear outside shelter, the ground turns to ash); the event's own strikes
##           throw volcanic bombs (HazardDirector, "arc"); a lava flow runs downhill (LavaFlow)
##           and burns on contact.
##  COOLDOWN the column dies, the ash settles, the lava cools to a dark crust.

const ASH_SUIT := 1.2        # suit % per second in the ash fall outside shelter (gas channel)
const ASH_O2 := 0.4
const ASH_VIS := 1.8         # fog multiplier while ash falls
const ASH_LINGER := 12.0     # s the ash keeps falling after the eruption
const BULGE_CM := 14.0       # tiltmeter reading at the end of the warning
const COOL_SEC := 20.0       # lava cools to a harmless crust this long after the eruption
const FLOW_AFTER := 10.0     # s the flow keeps moving (fed less and less) after the eruption
const HIGH_M := 22.0         # m above the sea: high ground (the baker's highland), a refuge off the lava's path
const PATH_R := 25.0         # m from hot lava: in its path

var vent := Vector2.ZERO
var crater_r := 0.0
var flow: LavaFlow = null
var gas: CPUParticles3D = null
var column: CPUParticles3D = null
var ash: CPUParticles3D = null
var glow: OmniLight3D = null
var _acc := 0.0
var lava_dist := INF         # m from the explorer to the nearest hot lava (refreshed twice a second)
var safe_now := false        # Disaster.safe("eruption", shelter_ctx), refreshed twice a second (ash wear, HUD)
var _safe_t := 0.0
var _dist_key := []          # [flow, flow revision, x, z] of the last lava distance measured (v4.2 N10)
var _dist_val := INF
var _lava_look: Array = []   # v4.1: the lava flow's shader and tiles, kept loaded

## Vent position and crater radius for an eruption on a planet layout.
static func find_vent(d: Dictionary, lay: Dictionary) -> Dictionary:
	if d.has("vent"):
		return {"c": Vector2(float(d["vent"][0]), float(d["vent"][1])), "r": float(d.get("crater_r", 0.0))}
	var deepest = null
	for c in lay.get("craters", []):
		if float(c["depth"]) < 0.0 and (deepest == null or float(c["depth"]) < float(deepest["depth"])):
			deepest = c
	if deepest != null:
		return {"c": Layout.v2(deepest["c"]), "r": float(deepest["r"])}
	var best = null
	for p in lay.get("peaks", []):
		if best == null or float(p["h"]) > float(best["h"]):
			best = p
	if best != null:
		return {"c": Layout.v2(best["c"]), "r": 0.0}
	return {"c": Vector2(300, 300), "r": 0.0}

func _build() -> void:
	var v := find_vent(def, layout())
	vent = v["c"]
	crater_r = v["r"]
	var base := Vector3(vent.x, ground(vent), vent.y)
	_lava_look = LavaLook.warm(low)   # the lava flow's crust tiles, loaded before the lava runs
	gas = particles(60, 6.0, Color(0.95, 0.92, 0.7, 0.35), 6.0, 14.0)
	gas.position = base + Vector3(0, 8, 0)
	gas.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	gas.emission_sphere_radius = maxf(6.0, crater_r * 0.25)
	gas.initial_velocity_min = 4.0
	gas.initial_velocity_max = 8.0
	gas.gravity = Vector3(1.0, 1.5, 0.0)
	add_child(gas)
	# the ash column: dense dark puffs lit orange from below, swelling and paling as they rise
	column = particles(260, 12.0, Color(1, 1, 1, 0.9), 18.0, 32.0)
	column.position = base + Vector3(0, 10, 0)
	column.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	column.emission_sphere_radius = maxf(8.0, crater_r * 0.25)
	column.initial_velocity_min = 26.0
	column.initial_velocity_max = 38.0
	column.spread = 7.0
	column.gravity = Vector3(1.5, 0.4, 0.0)
	column.damping_min = 1.2
	column.damping_max = 2.2
	var grow := Curve.new()
	grow.max_value = 3.0
	grow.add_point(Vector2(0.0, 0.45))
	grow.add_point(Vector2(0.35, 1.2))
	grow.add_point(Vector2(1.0, 2.6))
	column.scale_amount_curve = grow
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.08, 0.35, 0.85, 1.0])
	ramp.colors = PackedColorArray([Color(1.0, 0.55, 0.2, 0.95), Color(0.24, 0.15, 0.11, 0.96), Color(0.15, 0.13, 0.12, 0.94),
		Color(0.25, 0.23, 0.22, 0.78), Color(0.3, 0.28, 0.27, 0.0)])
	column.color_ramp = ramp
	# a plume kilometres high stands above the haze: the ash fall's fog must not swallow it
	((column.mesh as QuadMesh).material as StandardMaterial3D).disable_fog = true
	add_child(column)
	# ash falling around the explorer: small dark flakes drifting down
	ash = particles(240, 5.0, Color(0.22, 0.2, 0.19, 0.8), 0.04, 0.1)
	ash.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	ash.emission_box_extents = Vector3(26, 6, 26)
	ash.direction = Vector3.DOWN
	ash.initial_velocity_min = 1.0
	ash.initial_velocity_max = 2.0
	ash.gravity = Vector3(0.5, -1.8, 0.2)
	ash.local_coords = false
	add_child(ash)
	glow = OmniLight3D.new()
	glow.light_color = Color(1.0, 0.45, 0.15)
	glow.omni_range = 140.0
	glow.light_energy = 0.0
	glow.shadow_enabled = false
	glow.position = base + Vector3(0, 30, 0)
	add_child(glow)

func on_state(s: int) -> void:
	super.on_state(s)
	match s:
		HazardEvent.WARNING:
			gas.emitting = true
			note_once("plate_volcano")
		HazardEvent.ACTIVE:
			gas.emitting = false
			column.emitting = true
			glow.light_energy = 6.0
			Audio.boom_at("eruption_roar", Vector3(vent.x, ground(vent), vent.y), 4.0, 4000.0)
			Events.sky_flash.emit(Color(1.0, 0.5, 0.2), 0.25)
			_start_flow()
		HazardEvent.COOLDOWN:
			column.emitting = false
			glow.light_energy = 1.5
		HazardEvent.IDLE:
			gas.emitting = false
			glow.light_energy = 0.0
			if flow != null:
				flow.queue_free()
				flow = null

func _start_flow() -> void:
	if flow != null:
		flow.queue_free()
	flow = LavaFlow.new()
	flow.name = "LavaFlow"
	var avoid := [{"c": pod_xz(), "r": LavaFlow.POD_CLEAR}]
	var cv = cave_xz()
	if cv != null:
		avoid.append({"c": cv, "r": LavaFlow.CAVE_CLEAR})
	add_child(flow)
	flow.setup(hf(), vent, float(def.get("flow_len", 260.0)), crater_r, avoid, low)
	flow.request_rebuild()   # built over the next frames (v4.2 N5), like every later one
	_acc = 0.0

func tick(dt: float, pl: Player, sheltered: bool) -> void:
	super.tick(dt, pl, sheltered)
	_safe_t -= dt
	if pl != null and _safe_t <= 0.0:   # twice a second: the lava distance once, then the shelter decision (which reuses it)
		_safe_t = 0.5
		lava_dist = lava_dist_at(Vector2(pl.global_position.x, pl.global_position.z))
		safe_now = Disaster.safe("eruption", shelter_ctx(pl))
	var falling := ash_falling()
	if ash.emitting != falling:
		ash.emitting = falling
	if pl != null and falling:
		ash.global_position = pl.global_position + Vector3(0, 16, 0)
	if flow != null:
		var feeding := 0.0
		if phase == HazardEvent.ACTIVE:
			feeding = 1.0
		elif phase == HazardEvent.COOLDOWN and t < FLOW_AFTER:
			feeding = 1.0 - t / FLOW_AFTER
		if feeding > 0.0:
			_acc += dt
			var stepped := false
			while _acc >= LavaFlow.STEP_SEC:
				_acc -= LavaFlow.STEP_SEC
				flow.step(LavaFlow.EMIT * feeding)
				stepped = true
			if stepped:
				flow._steps += 1
				if flow._steps % flow.rebuild_every == 0:
					flow.request_rebuild()
		flow.rebuild_tick()   # v4.2 N5: the mesh is rebuilt a slice a frame (LavaFlow.SLICE_USEC)
		if phase == HazardEvent.COOLDOWN or phase == HazardEvent.IDLE:
			flow.set_heat(1.0 - t / COOL_SEC if phase == HazardEvent.COOLDOWN else 0.0)
		if pl != null:
			var feet := pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
			var dps := flow.dps_at(feet)
			if dps > 0.0:
				GameState.apply_damage(dps * director.resist("heat") * dt, 0.0, "용암류")
				slow_now = 0.5
				director.note_once("river_lava")
		if flow.heat > 0.5:
			Audio.spot("lava_flow", "lava_loop", Vector3(vent.x, ground(vent), vent.y), 2.0, 160.0, 40.0)

## Eruption shelter context: high ground (HIGH_M above the sea) and the lava's path (within
## PATH_R of hot lava).
func shelter_ctx(pl: Node3D, at = null) -> Dictionary:
	var ctx := super.shelter_ctx(pl, at)
	if pl == null:
		return ctx
	var xz := Vector2(pl.global_position.x, pl.global_position.z)
	ctx["high"] = ground(xz) - base_sea() >= HIGH_M
	ctx["in_lava_path"] = lava_dist_at(xz) < PATH_R
	return ctx

## m from a point to the nearest hot lava (INF: no flow, or it has cooled): measured once per
## place and lava state — the 0.5 s refresh (lava_dist) and the shelter decision share it.
func lava_dist_at(xz: Vector2) -> float:
	if flow == null or flow.heat <= 0.4:
		return INF
	var key := [flow.get_instance_id(), flow.revision, xz.x, xz.y]
	if key != _dist_key:
		_dist_key = key
		_dist_val = flow.distance_to_lava(xz)
	return _dist_val

## Ash fall: lower visibility, and suit wear unless under a roof — sheltered is the director's own
## shelter test (pod, cave). Ash falls on high ground too: being off the lava's path
## (Disaster.safe, safe_now) is safety from the lava, not from the ash (v4.1 review).
func exposure(_pos: Vector3, sheltered: bool) -> Dictionary:
	if not ash_falling():
		return {}
	var out := {"visibility": ASH_VIS}
	if not sheltered:
		var r: float = director.resist("gas") if director != null else 1.0
		out["suit"] = ASH_SUIT * r
		out["o2"] = ASH_O2 * r
		out["causes"] = ["화산재"]
	return out

func shake() -> float:
	return 0.05 if phase == HazardEvent.ACTIVE else 0.0

## The ground is coated with ash while it falls and for a while after — dry ground only (v4.1):
## not in the sea or a lake, a river or a creek, and not on a rock or ruin (TerrainSurface.at
## checks the hazard overrides before props and liquid, so this rule keeps them).
func surface_override(pos: Vector3) -> String:
	if not ash_falling():
		return ""
	var f = hf()
	if f != null:
		if pos.y > f.height_at(pos.x, pos.z) + TerrainSurface.PROP_GAP:
			return ""   # standing on a prop: its rock
		if pos.y < f.water_level + 0.05:
			return ""   # in the sea or a lake (the live level: a tsunami moves it)
	if world != null:
		for key in ["river", "creek"]:
			if world.has_meta(key) and (world.get_meta(key) as River).is_inside(pos):
				return ""
		if world.has_method("in_shallow_river") and world.in_shallow_river(pos):
			return ""
	return "ash"

## Ash falls while the volcano erupts and for ASH_LINGER seconds after.
func ash_falling() -> bool:
	return phase == HazardEvent.ACTIVE or (phase == HazardEvent.COOLDOWN and t < ASH_LINGER)

func bulge_cm() -> float:
	var ev := event()
	if ev == null or phase != HazardEvent.WARNING:
		return 0.0
	var w := maxf(1.0, float(def["warn_sec"]))
	return BULGE_CM * clampf(1.0 - ev.timer / w, 0.05, 1.0)

func status_lines() -> Array:
	var out := []
	if phase == HazardEvent.WARNING:
		out.append("▲ 지면 융기 +%d cm · SO₂ 증가 · 미진" % int(round(bulge_cm())))
	if ash_falling():
		out.append("■ 화산재 — 시야 감소 · 슈트 손상 (동굴·탐사정에서 피하기)")
		if safe_now:
			out.append("● 용암류 경로 밖 — 용암에서는 안전")
	if flow != null and lava_dist < 80.0:
		out.append(("● 용암류 %d m" if safe_now else "▲ 용암류 %d m — 경로 밖 높은 곳으로") % int(lava_dist))   # (already off its path: only how far)
	return out
