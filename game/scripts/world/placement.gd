class_name Placement
extends RefCounted
## Finds sites for ruins, fossils and floating islands at run time (spec v3.1 §2.3):
## inside the world, away from the landing pod, the cave entrance and each other, on dry,
## flat ground that is not a river, sea, lake, crater, cave, landing pad or hazard zone.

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
