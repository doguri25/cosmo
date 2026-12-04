class_name Placement
extends RefCounted
## Finds sites for ruins, fossils and floating islands at run time (spec v3.1 §2.3):
## inside the world, away from the landing pod, the cave entrance and each other, on dry,
## flat ground that is not a river, sea, lake, crater, cave, landing pad or hazard zone.
##
## v4.2 grounding (spec v4.2 §4): structures stand on the ground, not above it. ground_y() is the
## lowest ground under a footprint; ground_structure() sets a structure's base a little below the
## ground at its centre (never under the lowest foot) and, on a slope, gives every foot whose
## ground falls away below that base a footing (add_footing: a stone plinth, or an earth mound)
## reaching FOOT_SINK below the lowest ground under it, so no foot shows a gap. Each grounded
## node keeps its feet as meta "footprint" ([{c, r, bottom}]) for the tests.

const FOOT_SINK := 0.4    # m a footing reaches below the lowest ground under its foot
const FOOT_GAP := 0.05    # a foot whose ground lies this much below the base gets a footing
static var _footing_mats := {}

const LIMIT := 640.0
const TRIES := 300
const BAD_BIOMES := [HeightField.BIOME_RIVER, HeightField.BIOME_OCEAN, HeightField.BIOME_LAKE,
	HeightField.BIOME_CRATER, HeightField.BIOME_CAVE, HeightField.BIOME_LANDING, HeightField.BIOME_ZONE]

## Height difference allowed under a footprint of radius r.
static func tolerance(r: float) -> float:
	return maxf(1.2, r * 0.25)

## True when the centre and eight points on the circle of radius r are dry, allowed ground
## whose heights differ by at most tol.
static func flat_enough(hf: HeightField, c: Vector2, r: float, tol: float) -> bool:
	var lo := INF
	var hi := -INF
	for i in 9:
		var p := c if i == 0 else c + Vector2.from_angle((i - 1) / 8.0 * TAU) * r
		if BAD_BIOMES.has(hf.biome_at(p.x, p.y)):
			return false
		var h := hf.height_at(p.x, p.y)
		if h < hf.water_level + 1.0:
			return false
		lo = minf(lo, h)
		hi = maxf(hi, h)
	return hi - lo <= tol

## How unsuitable a footprint is: 1000 per point on water or forbidden ground plus the height
## spread of the rest; INF when the centre itself is unusable (v3.2 §1: ranking fallbacks).
static func badness(hf: HeightField, c: Vector2, r: float) -> float:
	if BAD_BIOMES.has(hf.biome_at(c.x, c.y)) or hf.height_at(c.x, c.y) < hf.water_level + 1.0:
		return INF
	var bad := 0
	var lo := INF
	var hi := -INF
	for i in 8:
		var p := c + Vector2.from_angle(i / 8.0 * TAU) * r
		var h := hf.height_at(p.x, p.y)
		if BAD_BIOMES.has(hf.biome_at(p.x, p.y)) or h < hf.water_level + 1.0:
			bad += 1
			continue
		lo = minf(lo, h)
		hi = maxf(hi, h)
	return bad * 1000.0 + (hi - lo if hi >= lo else 0.0)

## opts: r (footprint radius), gap (min distance to taken sites), near/far (distance band
## around the landing), air (true: floating, skip the ground checks), fallback (Vector2).
## Returns {"c": Vector2, "fallback": bool}.
static func find_site(hf: HeightField, layout: Dictionary, opts: Dictionary, taken: Array, rng: RandomNumberGenerator) -> Dictionary:
	var land := Layout.v2(layout["landing"])
	var cave := Layout.v2(layout["cave"]["entrance"]) if layout["cave"].has("entrance") else Vector2(1e6, 1e6)
	var r := float(opts.get("r", 6.0))
	var gap := float(opts.get("gap", 40.0))
	var near := float(opts.get("near", 50.0))
	var far := float(opts.get("far", 520.0))
	var air: bool = opts.get("air", false)
	var best := Vector2.ZERO
	var best_bad := INF
	for i in TRIES:
		var c := land + Vector2.from_angle(rng.randf() * TAU) * lerpf(near, far, sqrt(rng.randf()))
		if absf(c.x) > LIMIT - r or absf(c.y) > LIMIT - r:
			continue
		if c.distance_to(cave) < 40.0 + r:
			continue
		var crowded := false
		for t in taken:
			if c.distance_to(t) < gap:
				crowded = true
				break
		if crowded:
			continue
		if not air and not flat_enough(hf, c, r, tolerance(r)):
			var b := badness(hf, c, r)
			if b < best_bad:
				best_bad = b
				best = c
			continue
		return {"c": c, "fallback": false}
	# nothing passed: the least bad dry candidate seen, else the layout position
	return {"c": best if best_bad < INF else opts.get("fallback", land + Vector2(near, 0)), "fallback": true}

# ------------------------------------------------------------------ v4.2 grounding
## The lowest ground under a footprint: the centre, 8 points at half the radius and 16 on the rim.
static func ground_y(hf: HeightField, center: Vector2, radius: float) -> float:
	var lo := hf.height_at(center.x, center.y)
	if radius <= 0.0:
		return lo
	for i in 16:
		var d := Vector2.from_angle(i / 16.0 * TAU)
		var p := center + d * radius
		lo = minf(lo, hf.height_at(p.x, p.y))
		if i % 2 == 0:
			var q := center + d * radius * 0.5
			lo = minf(lo, hf.height_at(q.x, q.y))
	return lo

## Lowest point of a node's meshes below its origin, in its parent's units (scale and turn included).
static func model_bottom(node: Node3D) -> float:
	var lo := INF
	var basis := node.transform.basis
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var rel := Transform3D.IDENTITY
		var n: Node = mi
		while n != node and n is Node3D:
			rel = (n as Node3D).transform * rel
			n = n.get_parent()
		var aabb: AABB = (mi as MeshInstance3D).get_aabb()
		for k in 8:
			lo = minf(lo, (basis * (rel * aabb.get_endpoint(k))).y)
	return 0.0 if lo == INF else lo

## Grounds `node` (already at its x, z, turn and scale): feet are the parts that touch the ground,
## [{"c": Vector2 (world), "r": float}]. The base goes `sink` m below the ground at the node's centre,
## kept between the lowest and highest ground under the feet; the node's lowest point sits on it.
## A foot whose ground drops below the base gets a footing under it (box: a plinth turned with
## `yaw`, else round; mound: earth instead of stone). `center`: the node's place in the world when its
## position is local to a parent that is not at the world origin. Returns the base height.
static func ground_structure(hf: HeightField, parent: Node3D, node: Node3D, feet: Array, color: Color,
		sink: float = 0.3, box: bool = false, yaw: float = 0.0, mound: bool = false, center: Vector2 = Vector2(INF, INF)) -> float:
	var at: Vector2 = center
	if not is_finite(at.x):
		at = Vector2(node.position.x, node.position.z) if node != null else feet[0]["c"]
	var lo := INF
	var hi := -INF
	var lows := []
	for f in feet:
		var g := ground_y(hf, f["c"], f["r"])
		lows.append(g)
		lo = minf(lo, g)
		hi = maxf(hi, hf.height_at(f["c"].x, f["c"].y))
	var base := clampf(hf.height_at(at.x, at.y) - sink, lo, maxf(lo, hi - sink))
	if node != null:
		node.position.y = base - model_bottom(node)
	var prints := []
	for i in feet.size():
		var f: Dictionary = feet[i]
		var bottom := base
		if base - float(lows[i]) > FOOT_GAP:
			bottom = float(lows[i]) - FOOT_SINK
			var top := base + 0.15   # overlaps the structure's foot: no seam
			add_footing(parent, Vector3(f["c"].x, top, f["c"].y), float(f["r"]) * 1.08, top - bottom, color, yaw, box, mound)
		prints.append({"c": f["c"], "r": float(f["r"]), "bottom": bottom})
	if node != null:
		node.set_meta("footprint", prints)
		node.set_meta("footprint_base", base)
	return base

## A footing whose top centre is at `pos`, reaching `depth` m down: a stone plinth (box turned by
## `yaw`, or an eight-sided pier) a little wider at the foot, or an earth mound (a flat cone; mound wins
## over box). It has a collider of its own shape (v4.3).
static func add_footing(parent: Node3D, pos: Vector3, radius: float, depth: float, color: Color,
		yaw: float = 0.0, box: bool = false, mound: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "Footing"
	if mound:
		var cm := CylinderMesh.new()
		cm.top_radius = radius * 0.8
		cm.bottom_radius = radius + depth * 1.1
		cm.height = depth
		cm.radial_segments = 14
		cm.rings = 1
		mi.mesh = cm
	elif box:
		var bm := BoxMesh.new()
		bm.size = Vector3(radius * 2.0, depth, radius * 2.0)
		mi.mesh = bm
	else:
		var pm := CylinderMesh.new()
		pm.top_radius = radius
		pm.bottom_radius = radius * 1.12
		pm.height = depth
		pm.radial_segments = 8
		pm.rings = 1
		mi.mesh = pm
	mi.material_override = footing_material(color, mound)
	mi.position = pos - Vector3(0, depth * 0.5, 0)
	mi.rotation.y = yaw
	mi.set_meta("footing_bottom", pos.y - depth)
	# v4.3: solid like the structure, so the explorer cannot walk through the footing downhill
	var body := StaticBody3D.new()
	body.name = "FootingBody"
	var cs := CollisionShape3D.new()
	if mi.mesh is BoxMesh:   # v4.4: the collider follows the mesh built (box and mound together: a mound)
		var bs := BoxShape3D.new()
		bs.size = (mi.mesh as BoxMesh).size
		cs.shape = bs
	else:
		cs.shape = mi.mesh.create_convex_shape()   # the pier's eight sides, the mound's cone
	body.add_child(cs)
	mi.add_child(body)
	parent.add_child(mi)
	return mi

static func footing_material(color: Color, mound: bool) -> Material:
	var key := color.to_html() + ("m" if mound else "s")
	if not _footing_mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color.darkened(0.06) if not mound else color   # the structure's own stone, a shade darker
		m.roughness = 0.92
		_footing_mats[key] = m
	return _footing_mats[key]
