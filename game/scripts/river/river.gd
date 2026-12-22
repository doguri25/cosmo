class_name River
extends Node3D
## A dangerous river following the baked centreline [[x, z, surface_h], ...] (source -> mouth).
## Pure geometry + rules (testable); RiverSystem builds visuals and applies effects to the player.


const SURGE_HEIGHT := 2.5
## Fords (spec §4.5 "좁은 여울"): within FORD_R of a ford crossing the water is shallow enough to
## wade (no fluid damage, slow) — unless a surge deeper than FORD_MAX_SURGE floods it.
const FORD_R := 10.0
const FORD_MAX_SURGE := 0.3
## kind -> per-second effects inside the river. push = current speed (m/s) downstream.
## suit/dmg = main damage channel; optional "extra" = {channel: suit damage/s} burns at the same
## time, each part cut by its own resist gear (plasma: electric shock + radiation, spec §4.5).
const KINDS := {
	"tidal": {"push": 6.0, "surge_push": -9.0, "suit": 0.0, "o2": 0.0, "dmg": "push", "dry": false},
	"blackwater": {"push": 2.0, "surge_push": 2.0, "suit": 0.0, "o2": 6.0, "dmg": "gas", "dry": false},
	"flashflood": {"push": 0.0, "surge_push": 14.0, "suit": 4.0, "o2": 0.0, "dmg": "push", "dry": true},
	"lava": {"push": 1.0, "surge_push": 1.0, "suit": 35.0, "o2": 0.0, "dmg": "heat", "dry": false, "lift": 6.0},
	"acid": {"push": 2.0, "surge_push": 2.0, "suit": 8.0, "o2": 0.0, "dmg": "acid", "dry": false},
	"methane": {"push": 3.0, "surge_push": 3.0, "suit": 12.0, "o2": 2.0, "dmg": "cold", "dry": false},
	"plasma": {"push": 4.0, "surge_push": 4.0, "suit": 7.0, "o2": 0.0, "dmg": "electric", "dry": false, "extra": {"radiation": 3.0}},
}

var kind := "tidal"
var width := 18.0
var surge := 0.0              # 0..1, driven by hazard events (tidal surge, flash flood)
var fords: Array = []         # Vector2 xz centres of ford crossings (on the centreline)
var pts: PackedVector3Array   # x, surface, z
var _cum: PackedFloat32Array  # cumulative length
var _total := 1.0
## v4.2 N7: the drawn ribbon (RiverSystem.ribbon_sections), when one is drawn for this river: the
## RIBBON_POINTS points of each cross-section, section after section (x, drawn height, z).
const RIBBON_POINTS := 7
const RIBBON_SLOPE := 10.0      # m past EDGE_REACH the drawn surface may still run (its face into the bank)
var _rib := PackedVector3Array()

func setup(line: Array, w: float, k: String) -> void:
	_memo_pos = Vector3.INF
	_memo_pos2 = Vector3.INF
	_rib = PackedVector3Array()
	width = w
	kind = k if KINDS.has(k) else "tidal"
	pts = PackedVector3Array()
	for p in line:
		pts.append(Vector3(float(p[0]), float(p[2]), float(p[1])))
	_cum = PackedFloat32Array()
	_cum.append(0.0)
	for i in range(1, pts.size()):
		_cum.append(_cum[i - 1] + Vector2(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z).length())
	_total = maxf(0.001, _cum[_cum.size() - 1])
	_box = Rect2(Vector2(pts[0].x, pts[0].z), Vector2.ZERO) if not pts.is_empty() else Rect2()
	for q in pts:
		_box = _box.expand(Vector2(q.x, q.z))
	_box = _box.grow(width * 0.5 + EDGE_REACH + RIBBON_SLOPE + 1.0)

## v4.8 P5: the ground box beyond which nothing is in the river or at its edge: a quick no without a
## search of the centreline (a river's 200 points, several times a frame, however far the explorer was).
var _box := Rect2()

func spec() -> Dictionary:
	return KINDS[kind]

var searches := 0              # centreline searches actually run (tests: one per position)
var _memo_pos := Vector3.INF
var _memo := {}
var _memo_pos2 := Vector3.INF  # v4.8: the answer before it (the feet and the head ask in turn every frame)
var _memo2 := {}

## Closest point on the centreline: {dist, t, point (y = base surface), tangent, index}.
## The last two answers are kept: the many questions asked about the same feet and head each frame
## (inside, edge, surface, current, effects) cost one search each (v4.1 review, v4.8).
func closest(pos: Vector3) -> Dictionary:
	if pos.distance_squared_to(_memo_pos) < 1e-8:
		return _memo
	if pos.distance_squared_to(_memo_pos2) < 1e-8:
		return _memo2
	_memo_pos2 = _memo_pos
	_memo2 = _memo
	_memo_pos = pos
	_memo = _closest(pos)
	return _memo

func _closest(pos: Vector3) -> Dictionary:
	searches += 1
	var best_d := 1e12
	var best := {}
	var p2 := Vector2(pos.x, pos.z)
	for i in pts.size() - 1:
		var a := Vector2(pts[i].x, pts[i].z)
		var b := Vector2(pts[i + 1].x, pts[i + 1].z)
		var ab := b - a
		var l2 := maxf(ab.length_squared(), 1e-6)
		var u := clampf((p2 - a).dot(ab) / l2, 0.0, 1.0)
		var q := a + ab * u
		var d := p2.distance_squared_to(q)
		if d < best_d:
			best_d = d
			var y := lerpf(pts[i].y, pts[i + 1].y, u)
			var tan := Vector3(ab.x, 0, ab.y).normalized()
			best = {"dist": sqrt(d), "t": (_cum[i] + u * sqrt(l2)) / _total, "point": Vector3(q.x, y, q.y), "tangent": tan, "index": i}
	return best

func is_dry() -> bool:
	return spec()["dry"] and surge < 0.05

func surface_at(pos: Vector3) -> float:
	var c := closest(pos)
	return float(c["point"].y) + surge * SURGE_HEIGHT

## True when a point (the player's feet) is in the liquid.
func is_inside(pos: Vector3) -> bool:
	if not _box.has_point(Vector2(pos.x, pos.z)) or is_dry() or pts.size() < 2:
		return false
	var c := closest(pos)
	return c["dist"] < width * 0.5 and pos.y < float(c["point"].y) + surge * SURGE_HEIGHT + 0.2

## v4.1: the drawn surface fills the baked valley up to the bank line, up to EDGE_REACH m past the
## channel (RiverSystem.FILL_REACH). Where it lies over the ground the liquid still acts — scaled by
## its depth there, with only a trickle of current (edge_effects).
const EDGE_REACH := 30.0
const EDGE_PUSH := 0.15        # share of the channel's current at the edge
const EDGE_FULL_DEPTH := 1.2   # m of liquid at which the edge hurts as much as the channel

## True when pos (feet, standing on ground at ground_h) is in the river's visible edge: outside the
## channel, within reach, and with the ground under the liquid surface. Where the ground lies under
## the sea (sea_level: the world's water level) the sea's own rules hold instead (a river mouth).
## v4.2 N7: with a drawn ribbon (set_ribbon) the surface is the drawn one — where the ribbon does
## not reach (past the ends of the line, beyond its banks) there is no edge, and a surge lifts it
## as it lifts the ribbon. Without one (a bare River) the surface is the centreline's level.
func in_edge(pos: Vector3, ground_h: float, sea_level: float = -INF) -> bool:
	if not _box.has_point(Vector2(pos.x, pos.z)) or is_dry() or pts.size() < 2 or ground_h < sea_level:
		return false
	var c := closest(pos)
	var d: float = c["dist"]
	if d < width * 0.5 or d > width * 0.5 + EDGE_REACH + (RIBBON_SLOPE if not _rib.is_empty() else 0.0):
		return false
	var surf: float
	if _rib.is_empty():
		surf = float(c["point"].y) + surge * SURGE_HEIGHT
	else:
		surf = ribbon_surface(pos)
		if is_nan(surf):
			return false
	return ground_h < surf - 0.05 and pos.y < surf + 0.2

## Takes the drawn ribbon's cross-sections (RiverSystem.ribbon_sections: p, acr, lat, y per
## centreline point) as the river's visible surface.
func set_ribbon(secs: Array) -> void:
	_rib = PackedVector3Array()
	if secs.size() != pts.size():
		return
	for sec in secs:
		var p: Vector3 = sec["p"]
		var acr: Vector3 = sec["acr"]
		var lat: PackedFloat32Array = sec["lat"]
		var ys: PackedFloat32Array = sec["y"]
		for k in RIBBON_POINTS:
			_rib.append(Vector3(p.x + acr.x * lat[k], ys[k], p.z + acr.z * lat[k]))
	_memo_rib_pos = Vector3.INF

var _memo_rib_pos := Vector3.INF
var _memo_rib := NAN

## Height of the drawn ribbon at pos (with the surge's lift), or NAN where it is not drawn (no
## ribbon, past the ends, beyond its banks). The ribbon's triangles of the sections around the
## nearest centreline segment are searched (as ribbon_arrays lays them out).
func ribbon_surface(pos: Vector3) -> float:
	if _rib.is_empty():
		return NAN
	if pos.distance_squared_to(_memo_rib_pos) >= 1e-8:
		_memo_rib_pos = pos
		_memo_rib = NAN   # the drawn height without the surge (which may change between questions)
		var i: int = closest(pos)["index"]
		var p := Vector2(pos.x, pos.z)
		var n := pts.size()
		for j in [i, i - 1, i + 1, i - 2, i + 2]:
			if j < 0 or j > n - 2:
				continue
			var y := _strip_y(j, p)
			if not is_nan(y):
				_memo_rib = y
				break
	return _memo_rib + surge * SURGE_HEIGHT

## The drawn height over p between sections j and j + 1 (NAN when p is outside that strip).
func _strip_y(j: int, p: Vector2) -> float:
	var m := RIBBON_POINTS
	var b := j * m
	for k in m - 1:
		var a := _rib[b + k]
		var bb := _rib[b + k + 1]
		var c := _rib[b + k + m]
		var d := _rib[b + k + m + 1]
		var y := _tri_y(a, bb, c, p)   # the strip's two triangles per quad (ribbon_arrays)
		if is_nan(y):
			y = _tri_y(bb, d, c, p)
		if not is_nan(y):
			return y
	return NAN

static func _tri_y(a: Vector3, b: Vector3, c: Vector3, p: Vector2) -> float:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var ac := Vector2(c.x - a.x, c.z - a.z)
	var den := ab.cross(ac)
	if absf(den) < 1e-9:
		return NAN
	var ap := Vector2(p.x - a.x, p.y - a.z)
	var u := ap.cross(ac) / den
	var v := ab.cross(ap) / den
	if u < -1e-5 or v < -1e-5 or u + v > 1.00001:
		return NAN
	return a.y + (b.y - a.y) * u + (c.y - a.y) * v

## Per-second effects in the edge (see effects()), for liquid `depth` m deep there.
func edge_effects(pos: Vector3, depth: float) -> Dictionary:
	var fx := effects(pos)
	var k := clampf(depth / EDGE_FULL_DEPTH, 0.3, 1.0)
	fx["suit"] = float(fx["suit"]) * k
	fx["o2"] = float(fx["o2"]) * k
	fx["push"] = (fx["push"] as Vector3) * EDGE_PUSH
	return fx

## True when pos (in the river) is wading through a ford rather than in deep water.
func in_ford(pos: Vector3) -> bool:
	if surge > FORD_MAX_SURGE:
		return false
	for f in fords:
		if Vector2(pos.x, pos.z).distance_to(f) < FORD_R:
			return true
	return false

func flow_force(pos: Vector3, _time: float = 0.0) -> Vector3:
	var c := closest(pos)
	var s := spec()
	var speed := lerpf(float(s["push"]), float(s["surge_push"]), clampf(surge, 0.0, 1.0))
	# current is strongest in the middle of the channel
	var mid := clampf(1.0 - float(c["dist"]) / (width * 0.5), 0.25, 1.0)
	var f: Vector3 = c["tangent"] * speed * mid
	return f

## The share of a channel's harm the explorer's gear lets through (v4.6: by its level; worn while it works).
static func _resist(channel: String) -> float:
	return GameState.resist_factor(channel)

## Per-second effects for a point in the river, after resist gear:
## {suit, o2, push: Vector3, dmg (main channel), dmgs (every channel that burns)}
func effects(pos: Vector3) -> Dictionary:
	var s := spec()
	var resist := _resist(s["dmg"])
	var suit := float(s["suit"]) * resist
	var dmgs: Array = [s["dmg"]]
	var extra: Dictionary = s.get("extra", {})
	for ch in extra:
		suit += float(extra[ch]) * _resist(ch)
		dmgs.append(ch)
	if kind == "flashflood":
		suit *= surge
	var push := flow_force(pos)
	if s["dmg"] == "push":
		push *= resist   # the jet boots' grip against a push (their "resist" part)
	else:
		push *= GameState.gear("jet_boots", "current")   # any other current
	return {"suit": suit, "o2": float(s["o2"]) * resist, "push": push, "dmg": s["dmg"], "dmgs": dmgs}
