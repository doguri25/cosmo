class_name Crowd
extends Node3D
## Market crowd (spec v3 §9, v4 §3, v4.2 §7).
## v4.2: citizens run errands instead of walking loops. Each one picks an activity spot (a stall
## front to browse or haggle, a bench, a chat circle in the plaza or the street, a holo sign or the
## analysis drone to watch, the landing pad to inspect or service, the cargo piles and the stalls'
## crate stacks to fetch and deliver goods), walks there on a grid path that keeps clear of every
## ground obstacle (AStarGrid2D over the market, preferring the old street lanes, string-pulled
## and with rounded corners), turns to face what it came for and stays from a few seconds to
## about 40 s with small idle motions (weight shifts, head turns, hand gestures, nods), sits on
## the benches, crouches to work or lift a crate, then picks a different spot. Choices come from a
## per-person RNG seeded by the run seed: a run repeats, but no citizen walks a fixed cycle.
## Citizens step aside around the player (a smooth lateral dodge onto free ground, then back) and
## only update within 120 m of the player.
## Without activity spots (setup with loops only, the v4 tests) citizens walk their offset loops.
## v4: the citizens are jointed figures (tools/blender/gen_v4_characters.py) with the parts
## Body, Head, Thigh_L/R, Shin_L/R, UpperArm_L/R, Forearm_L/R (+ Tail), each with its origin at
## the joint. A walk cycle bends the knees and elbows, lifts the swinging foot and bobs the head;
## the body is lowered so the lowest foot always rests on the ground. Every part is one merged
## surface in one MultiMesh per type; the crowd shader tints skin or fur per person and picks
## clothing and hair colours from per-type palettes.
## v4.2: two models per type, the detailed one (citizen_<t>.glb) within LOD_NEAR of the camera and
## a light one (citizen_<t>_lod.glb) beyond it and at low quality; a person's instance moves
## between the two MultiMesh sets when it crosses the distance (compact slots, so nothing hidden
## is drawn).
## v4.2 §7c (film look, high quality): the nearest citizens (at most SKIN_MAX within SKIN_NEAR of
## the camera) are skinned meshes (citizen_<t>_film.glb: one seamless mesh on a Skeleton3D whose
## bones are named like the parts, plus hair / fur / lash cards); the walk, activity and gesture
## pose of the parts goes onto those bones unchanged, and extra bones add breathing, blinks and
## gaze (talk partner, stall, a nearby player), hip sway against the shoulders, heel-to-toe feet
## and the sway of coats, ponytails, tails and ears. The extras fade out before a person leaves
## the set (SKIN_FADE, and a short ramp when the set is full), so the MultiMesh takes over the
## very same pose. Everyone else stays on the MultiMesh parts: the detailed model with the baked
## film textures up to LOD_NEAR, the light one beyond it and at low quality (no skinning, no
## textures, the T5 shader). A soft contact shadow sits under each body and foot (high quality).

const TYPES := ["colonist", "trader", "alien", "porter", "raccoon", "fox", "rabbit"]
const TYPE_WEIGHT := [0.25, 0.2, 0.14, 0.11, 0.11, 0.1, 0.09]   # v3.2 §5.3: about 30 % animal-folk
const SPEED := {"porter": 0.8, "alien": 1.15, "raccoon": 0.85, "rabbit": 1.1}
const PARTS := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R",
	"Forearm_L", "Forearm_R", "Tail"]
const GROUP := "crowd"            # (planet_world.settle_view, warm_roots)
const MODEL := "res://assets/models/citizens/citizen_%s.glb"
const MODEL_LOD := "res://assets/models/citizens/citizen_%s_lod.glb"
const MODEL_FILM := "res://assets/models/citizens/citizen_%s_film.glb"
const TEX := "res://assets/textures/citizens/%s_%s.png"
const STRANDS := "res://assets/textures/citizens/strands.png"
## T10b faces: portrait-kit heads (tools/blender/filmfaces.py) for the human kinds and the city NPCs; the
## face comes from a shared atlas of tiles (one per person), the face island's rectangle in each kind's
## atlas is FACE_RECT (UV), the tile is carried in the tint's red (+ 2 x tile).
const FACE_ALBEDO := "res://assets/textures/citizens/faces_albedo.png"
const FACE_NORMAL := "res://assets/textures/citizens/faces_normal.png"
const FACE_KINDS := ["colonist", "trader", "porter", "elena", "victor"]
const FACE_RECT := Vector4(0.0, 0.83, 0.17, 1.0)
const FACE_GRID := Vector2(5, 2)
## T10c: the character fill of the film materials made from now on (the city sets it at landing,
## by day or night: Novaterra.FILM fill_day / fill_night; only the city has film materials)
static var film_fill := 0.0
## The faces a kind's people may have (filmfaces.FACE_SETS): the porters mostly men; Victor and Elena their own tile.
const FACE_SETS := {"colonist": [0, 1, 2, 3, 4, 5, 6, 7], "trader": [0, 1, 2, 3, 4, 5, 6, 7], "porter": [0, 1, 2, 3, 5, 7]}
const NPC_FACE := {"victor": 8, "elena": 9}
const SHADER := preload("res://shaders/crowd.gdshader")
const FILM_SHADER := preload("res://shaders/crowd_film.gdshader")
const FILM_SKIN_SHADER := preload("res://shaders/crowd_film_skin.gdshader")
const CARD_SHADER := preload("res://shaders/crowd_card.gdshader")
const CONTACT_SHADER := preload("res://shaders/crowd_contact.gdshader")
const SKIN_NEAR := 20.0          # skinned within this distance of the camera (m)
const SKIN_HYST := 1.5
const SKIN_MAX := 12
const SKIN_BUILD_PER_FRAME := 1   # T10b: skinned bodies built in one frame at most (each a 10-18k triangle scene)
const POOL_AT_LANDING := 2       # T10b: skinned bodies of each kind made at landing, behind the loading screen
const SKIN_FADE := 15.0          # secondary motion fades from here out to SKIN_NEAR
const SKIN_RAMP := 3.0           # 1/s: secondary motion ramps in after joining, out before leaving
const CONTACT_RANGE := 45.0      # contact shadows drawn within this distance
const CARD_PREFIX := ["HairCard", "BrowCard", "FurCard", "LashCard"]
const MAX_OFFSET := 1.4          # lateral spread around the path centre line (m)
const UPDATE_RANGE := 120.0      # spec v3 §12: citizens only update within 120 m of the player
const DRAW_RANGE := 160.0
const CLEAR := 1.0               # lateral distance kept from the player's centre while passing (m)
const LOOK_AHEAD := 3.2          # start stepping aside when the player stands this far ahead
const BLOCK := 1.8               # closer than this and not yet clear: wait (old yield rule)
const DODGE_SPEED := 1.1         # lateral speed of a sidestep (m/s)
const DODGE_MARGIN := 0.15       # a dodge may reach MAX_OFFSET + this from the path centre line
const DODGE_TURN := 1.6          # the dodge's side direction follows a turning lane at this rate (rad/s)
## Walk cycle (v4 §3). Angles in radians; + on a thigh / shin / upper arm swings it backward
## (about the model's +X axis), + on a forearm bends the elbow (hand forward).
const STEP := 0.8                # step length / leg length; the hip swing follows from it
const KNEE_SWING := 1.0          # knee bend in mid-swing
const KNEE_STANCE := 0.06
const ARM_SWING := 0.34
const ELBOW_REST := 0.14
const ELBOW_SWING := 0.36
## v4.2 errands
const LOD_NEAR := 25.0           # detailed model within this distance of the camera (m)
const LOD_HYST := 2.0
const LOD_EVERY := 3             # v4.8: distances, views and the models that go with them, every n-th frame
const FAR_STEP := 45.0           # v4.8: everybody farther than this is updated every 4th frame (update_every)
const MAX_WAIT := 0.1            # ... but nobody waits this long (s): at ten frames a second everybody moves in each
const VIEW_MARGIN := 3.0         # v4.8: a person this far outside the view's cone still counts as in view (m)
const CELL := 0.5                # navigation grid cell (m)
const NAV_MARGIN := 0.75         # a walkable cell centre keeps this far from every obstacle footprint
const SLOT_MARGIN := 0.42        # an activity slot keeps this far from obstacle footprints
const OFF_LANE := 1.8            # path cost off the old street lanes (on a lane: 1)
const NEAR_SLOT := 3.0           # path cost next to a place where people stand
const TURN_RATE := 3.2           # rad/s when turning in place
const GIVE_UP := 4.0             # s blocked by the player before choosing another errand
const RECENT := 3                # a citizen does not return to its last few spots
const PLANS_PER_FRAME := 2       # path searches per frame (the others stand a frame longer)
const COMPANY := 1.3             # v4.3: routes go round people standing, except this close to where they end
const PEOPLE_BOX := 4.0          # ... and only those within this of the box round the route's two ends
const BENCH_LEN := 1.5
const BENCH_DEPTH := 0.46
const SEAT_H := 0.45
## Seconds an activity lasts (min, max).
const ACT_TIME := {"browse": [8.0, 26.0], "haggle": [10.0, 36.0], "sit": [18.0, 42.0], "chat": [14.0, 40.0],
	"watch": [6.0, 16.0], "inspect": [10.0, 30.0], "maintain": [12.0, 34.0], "pickup": [2.5, 3.5],
	"dropoff": [2.0, 3.0], "linger": [3.0, 8.0]}
## How much each type likes each kind of spot (a missing kind uses BASE).
const BASE := {"stall": 1.6, "seat": 0.7, "chat": 0.8, "watch": 0.5, "pad": 0.35, "cargo": 0.25, "stock": 0.15}
const PREFS := {
	"colonist": {"pad": 0.6, "cargo": 0.35},
	"trader": {"stall": 2.2, "chat": 1.0, "cargo": 0.0, "stock": 0.0},
	"alien": {"watch": 1.2, "stall": 1.6, "cargo": 0.0, "stock": 0.0, "pad": 0.2},
	"porter": {"cargo": 1.4, "stock": 0.6, "pad": 0.8, "stall": 0.5},
	"raccoon": {"pad": 1.4, "cargo": 0.6, "stock": 0.4},
	"fox": {"stall": 2.0, "chat": 1.2, "cargo": 0.0, "stock": 0.0},
	"rabbit": {"cargo": 0.9, "stock": 0.6, "chat": 1.0},
}
## Gesture pools per activity (the chat pool depends on who is talking).
const GESTURES := {
	"browse": ["look", "reach", "hold", "chin", "look", "point"],
	"haggle": ["explain", "open", "nod", "point", "crossed", "explain"],
	"speak": ["explain", "open", "explain", "point"],
	"listen": ["nod", "crossed", "hips", "nod", "behind", "look"],
	"watch": ["look", "behind", "crossed", "point", "look"],
	"inspect": ["point", "chin", "look", "explain", "hips"],
	"maintain": ["work"], "pickup": ["low"], "dropoff": ["low"],
	"sit": ["rest", "rest", "talk", "lean", "look"],
	"linger": ["look", "behind", "phone", "hips", "look"],
}
## Joint keys the activity layer moves (added to the walk pose, blended by how still a person is).
const ACT_KEYS := ["Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R",
	"Head", "HeadYaw", "lean", "roll", "Spread_L", "Spread_R", "ArmIn_L", "ArmIn_R"]
## Fur palettes of the animal-folk (their "Skin" material is the fur).
const FUR := {
	"raccoon": ["#9a9ca0", "#85878a", "#aeaca6", "#8f877c"],   # T10b: a raccoon's grizzled grey, not charcoal
	"fox": ["#e0782f", "#c8551e", "#d99a5b", "#b9bcc4"],
	"rabbit": ["#e9e1d4", "#c9a98a", "#8f7a66", "#f4f1ec"],
}
## Human skin tones (colonist, trader, porter) and the visitors' skins (alien).
const SKINS := ["#f6d1b5", "#eebb99", "#e0ac69", "#c68642", "#a5683f", "#8d5524", "#6b3e26", "#f1c27d", "#d9a47a"]
const ALIEN_SKINS := ["#a7f3d0", "#c4b5fd", "#93c5fd", "#fca5a5", "#fde68a", "#99f6e4"]
## Clothing palettes per type: A = the main garment ("Cloth"), B = the second one ("ClothB").
## T10b: the colours of real workwear that has been worn and washed (WORKWEAR: the ranges they keep to):
## faded cotton and drill (khaki, olive, sage, slate, faded navy), denim and chambray, waxed and duck
## canvas (tan, brown, ochre), wool and leather browns, the porters' hi-vis gone dull with dirt. No
## saturated primaries: the weave, fading, dirt and folds of the film textures do the rest.
const CLOTH_A := {
	"colonist": ["#5d6145", "#6f7a60", "#3e4b5f", "#8f8466", "#6e5536", "#56657a", "#7f4a33", "#4a4b4e"],
	"trader": ["#5e2f2c", "#8a6f47", "#6a4b30", "#4b4e36", "#34405a", "#7a4030", "#4e3640", "#3d5a58"],
	"alien": ["#4f4a66", "#3f5a5c", "#6a5262", "#4a5668", "#5a5f44", "#6a5440", "#383848", "#5c4a6e"],
	"porter": ["#c8642e", "#bdb03e", "#d27a34", "#a9b244", "#b9582c", "#c69a36", "#9aa846", "#b44a30"],
	"raccoon": ["#52583e", "#6a5236", "#8a7350", "#3a4658", "#74402e", "#5a5a58", "#66705a", "#5a4a38"],
	"fox": ["#2f5560", "#5e2c2c", "#3a4060", "#2f5244", "#6a5a30", "#4a3048", "#2f4460", "#5a3626"],
	"rabbit": ["#3f5f8f", "#8a4a3e", "#3f6a4e", "#a2824a", "#5e4a78", "#8a4058", "#3e7a74", "#5d6a7a"],
}
const CLOTH_B := {
	"colonist": ["#3f4f66", "#3b3c3e", "#7d745c", "#4e5240", "#2c2c2e", "#4f3f30", "#5a5b5c", "#34405a"],
	"trader": ["#cfc4a8", "#a8843a", "#a0583a", "#b9ab8c", "#8e4a3e", "#6b6a48", "#7a8794", "#b88b3e"],
	"alien": ["#9a8fb8", "#8ab0a8", "#b89aa8", "#9cb0c8", "#c0ad84", "#a8b88c", "#b48e96", "#8e98b8"],
	"porter": ["#6e7f94", "#44546b", "#6b6b68", "#3e4044", "#7b735c", "#343f52", "#555a44", "#5a4838"],
	"raccoon": ["#5a4c3a", "#4a4a42", "#3d4758", "#66574a", "#45403a", "#574838", "#3a3a3a", "#6a6050"],
	"fox": ["#c08a30", "#a8503a", "#d8ccb0", "#5a9a98", "#8a4a66", "#c8a840", "#7a9050", "#b87a82"],
	"rabbit": ["#333a4d", "#2a2a2a", "#4a3a5a", "#3a4a3a", "#5a4040", "#404a5a", "#3a3a4a", "#4a4a4a"],
}
## The workwear ranges (HSV of the sRGB colour) the palettes keep to: hue free, saturation at most
## sat_max, value between val_min and val_max; the porters' hi-vis and the knitted scarves and woven
## shawls (`accents`: their B colours: saffron, ochre, rust yarns) may be more saturated.
const WORKWEAR := {"sat_max": 0.62, "val_min": 0.12, "val_max": 0.85, "hivis_sat_max": 0.8, "accent_sat_max": 0.78,
	"accents": ["trader", "fox"]}
const HAIR := ["#1a120d", "#3b2414", "#5a3a1e", "#8a6a3a", "#b0905a", "#2a2a2a", "#6a6a6a", "#8a3a1e"]

var paths: Array = []            # Array of PackedVector2Array (closed loops; v4 loop mode and lane weights)
var people: Array = []           # see _new_person: type, colour, dress, rng ... and, while walking,
                                 # route / cum / len / s (metres along the route), dir, side, n, dodge;
                                 # state (plan, depart, walk, arrive, act, rise), act, slot, timer,
                                 # pause (> 0 while standing), pose, lowv (0 standing .. 1 seated or
                                 # crouched), carry, visits (spot history), odo (metres walked)
var hf = null
var player: Node3D = null
var _len: Array = []             # loop mode: path lengths
var _parts := {}                 # type -> {part -> {"xform": Transform3D}}
var _rig := {}                   # type -> joint offsets, foot points, step rate (see _build_rig)
var _mm := {}                    # type -> {part -> MultiMesh} (the detailed set, or the LOD set at low quality)
var _sets := {}                  # type -> [near {part -> MultiMesh} or null, far {part -> MultiMesh}]
var _owners := {}                # type -> [Array near owners, Array far owners] (person indices per slot)
var _stops: Array = []           # loop mode: Vector2 stall fronts where people like to pause
var _area := Rect2()             # bounding box of all paths / the navigation area (for the update range)
var _pt := Vector2.ZERO          # _walk() / _along() results (no per-frame allocation)
var _dir := Vector2(0, 1)
var _clock := 0.0                # seconds, for idle motions
var _lod_only := false
# errands
var _plan: Dictionary = {}       # {spots, benches, world, area} from Market
var _sched := false              # errand mode (activity spots given)
var _pending := false            # the navigation is built on the first update (all props are placed by then)
var _grid: AStarGrid2D = null
var _nav := Rect2()
var _rects: Array = []           # obstacle footprints (Rect2, world XZ) incl. the benches
var _bench_rects: Array = []
var _lane_cells: Array = []      # Vector2i cells on the lanes (spawn points)
var slots: Array = []            # {kind, spot, rank, pos, face, cell, look, seat, stand, y}
var _owner := PackedInt32Array()
var _spot_count := {}            # spot id -> reservations
var _plan_budget := 0
var _placed := 0                 # people placed at the start (the others are not standing anywhere yet)
var _tg := {}                    # activity joint targets (reused)
var jobs: CrowdJobs = null       # v4.8 M2: the jobs above the heads of those nearby
var _carry_mm: MultiMesh = null
var _bench_mm: MultiMesh = null
var _seed := 77
var _player2d := Vector2(1e6, 1e6)
var _frame := 0
# film look (v4.2 §7c)
var film_enabled := true         # false before setup: the T5 drawing (the cost test compares both)
var _film := false               # skinned near set, film textures and contact shadows in use
var _film_src := {}              # type -> {"scene": PackedScene, "mesh": ArrayMesh, "mats": [body, cards]}
var _film_near := {}             # types whose near set draws with the film shader (their slots carry the face tile)
var _pool := {}                  # type -> Array of free skinned entries
var _skinned: Array = []         # person indices drawn skinned
var _contact: MultiMesh = null   # 3 instances per person: body, left foot, right foot
var _cam := Vector3.ZERO
var _viewed := false             # v4.8: a camera shows the crowd (without one everybody counts as in view)
var _view = null                  # the camera's transform
var _lod_wait := 0.0
var _look := Vector3.FORWARD
var _cone := 0.0                 # cosine of the angle from the view's middle to its corner

func count() -> int:
	return people.size()

## The loop `offset` metres outside (positive) or inside (negative) a closed path, with round
## corners so a citizen keeps the same distance from the centre line and never jumps at a corner.
static func offset_loop(path: PackedVector2Array, offset: float) -> PackedVector2Array:
	if absf(offset) < 0.01:
		return path
	var best := PackedVector2Array()
	var best_area := 0.0
	for poly in Geometry2D.offset_polygon(path, offset, Geometry2D.JOIN_ROUND):
		var r := Rect2(poly[0], Vector2.ZERO)
		for v in poly:
			r = r.expand(v)
		if r.get_area() > best_area:
			best_area = r.get_area()
			best = poly
	return best if best.size() >= 3 else path

static func loop_length(loop: PackedVector2Array) -> float:
	var L := 0.0
	for i in loop.size():
		L += loop[i].distance_to(loop[(i + 1) % loop.size()])
	return L

static func distance_to_path(p: Vector2, path: PackedVector2Array) -> float:
	return p.distance_to(_closest_on(path, p))

static func _closest_on(path: PackedVector2Array, p: Vector2) -> Vector2:
	var best := INF
	var out := p
	for i in path.size():
		var q := Geometry2D.get_closest_point_to_segment(p, path[i], path[(i + 1) % path.size()])
		if p.distance_squared_to(q) < best:
			best = p.distance_squared_to(q)
			out = q
	return out

## Signed offset of a citizen's own loop from the path centre line, + = left of its walking
## direction (measured at the middle of the loop's longest side, away from corners).
static func lane_offset(path: PackedVector2Array, loop: PackedVector2Array) -> float:
	var k := 0
	for i in loop.size():
		if loop[i].distance_squared_to(loop[(i + 1) % loop.size()]) > loop[k].distance_squared_to(loop[(k + 1) % loop.size()]):
			k = i
	var a := loop[k]
	var b := loop[(k + 1) % loop.size()]
	var m := (a + b) * 0.5
	var d := (b - a).normalized()
	return (m - _closest_on(path, m)).dot(Vector2(-d.y, d.x))

## Lateral dodge (along the walking direction's left normal) that leaves the player at least
## CLEAR to one side: away from the player's side if the path band allows, else the other
## side when the player is far enough ahead to cross in front. lat_p / ahead: the player
## relative to the citizen; cur: current dodge; lane: the citizen's own lane offset.
static func dodge_target(lat_p: float, ahead: float, cur: float, lane: float) -> float:
	var lim := MAX_OFFSET + DODGE_MARGIN
	var away := cur + lat_p - CLEAR * signf(lat_p if absf(lat_p) > 0.01 else 1.0)
	var across := cur + lat_p + CLEAR * signf(lat_p if absf(lat_p) > 0.01 else 1.0)
	for t in [away, across]:
		if absf(lane + t) <= lim and (t == away or ahead > CLEAR):
			return t
	return clampf(away, -lim - lane, lim - lane)   # cannot pass yet: lean aside and wait

## loops: walking loops (v4 loop mode, and the lanes the errand paths prefer); stops: loop-mode
## browse points; plan: {"spots": Market.activity_spots(), "benches": [[centre, yaw]], "world": the
## planet world (its ground props are the obstacles), "area": Rect2 the citizens stay in}. With
## spots the citizens run errands, without them they walk the loops.
func setup(loops: Array, n: int, field, pl: Node3D, stops: Array = [], seed_value: int = 77, plan: Dictionary = {}) -> void:
	paths = loops
	hf = field
	player = pl
	_stops = stops
	_plan = plan
	_seed = seed_value
	_sched = plan.has("spots") and not (plan["spots"] as Array).is_empty()
	add_to_group(GROUP)
	_lod_only = GameState.quality == "low"
	_film = film_enabled and not _lod_only
	_area = Rect2(paths[0][0], Vector2.ZERO) if not paths.is_empty() else Rect2()
	for path in paths:
		_len.append(loop_length(path))
		for v in path:
			_area = _area.expand(v)
	if _sched and plan.has("area"):
		_area = _area.merge(plan["area"])
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var per_type := {}
	for i in n:
		var t := _pick_type(rng)
		per_type[t] = per_type.get(t, 0) + 1
		var tones: Array = skin_palette(t)
		var p := {"type": t, "speed": rng.randf_range(1.0, 1.6) * float(SPEED.get(t, 1.0)), "pause": 0.0,
			"phase": rng.randf() * TAU, "pos": Vector3.ZERO, "yaw": 0.0, "color": Color(tones[rng.randi() % tones.size()]),
			"dress": rng.randi() % 8 + 8 * (rng.randi() % 8) + 64 * (rng.randi() % 8),
			"rng": rng.randi(), "dir": Vector2(0, 1), "side": 0.0, "n": Vector2(-1, 0), "dodge": Vector2.ZERO,
			"walk": 1.0, "joints": {}, "feet": Vector2.ZERO, "lod": -1, "mi": -1, "odo": 0.0, "skin": -1, "sk": 0.0,
			"blink": float(posmod(i * 7919 + seed_value * 31, 997)) / 997.0 * 5.0, "gz": Vector2.ZERO}
		var c: Color = (p["color"] as Color).srgb_to_linear()
		p["cd"] = Color(c.r, c.g, c.b, float(p["dress"]))
		p["ftile"] = face_for(t, i, seed_value)   # (not "face": the errands' facing target has that key)
		p["cdf"] = with_face(p["cd"], p["ftile"])
		p["job"] = CrowdJobs.job_for(t, i, seed_value)
		if _sched:
			var r := RandomNumberGenerator.new()
			r.seed = seed_value * 7919 + i * 104729 + 13
			p.merge({"r": r, "state": "plan", "act": "", "slot": -1, "timer": 0.0, "pose": "stand", "lowv": 0.0,
				"carry": false, "deliver": "", "cv": 0.0, "visits": [], "route": PackedVector2Array(), "cum": PackedFloat32Array(),
				"len": 0.0, "s": 0.0, "seg": 0, "face": Vector2.ZERO, "blocked": 0.0, "g": "", "gt": 0.0,
				"ph": rng.randf() * TAU, "aj": {}, "cell": Vector2i(-1, -1), "spot": -1})
			for k in ACT_KEYS:
				p["aj"][k] = 0.0
		else:
			var pi := i % paths.size()
			var off := rng.randf_range(-MAX_OFFSET, MAX_OFFSET)
			var loop := offset_loop(paths[pi], off)
			var L := loop_length(loop)
			p.merge({"path": pi, "loop": loop, "len": L, "s": rng.randf() * L, "offset": off, "lat": lane_offset(paths[pi], loop)})
		people.append(p)
	for t in per_type:
		_build_type(t, int(per_type[t]))
	if _film:
		_build_contact()
		_fill_pool(per_type)
	if _sched:   # T10b: the benches and the carried crates exist at landing (the warm-up sees their materials)
		_build_props()
	jobs = CrowdJobs.new()
	add_child(jobs)
	jobs.setup(_area, hf.height_at(_area.get_center().x, _area.get_center().y) if hf else 0.0)
	for i in people.size():
		if _sets.has(people[i]["type"]):
			_assign(i, 1 if _lod_only or (_sets[people[i]["type"]] as Array)[0] == null else 0)
	if _sched:
		_pending = true
	else:
		_process(0.0, true)

func _pick_type(rng: RandomNumberGenerator) -> String:
	var x := rng.randf()
	for i in TYPES.size():
		x -= TYPE_WEIGHT[i]
		if x <= 0.0:
			return TYPES[i]
	return TYPES[-1]

static func skin_palette(t: String) -> Array:
	if FUR.has(t):
		return FUR[t]
	return ALIEN_SKINS if t == "alien" else SKINS

## The face tile of citizen i of kind t (T10b): from its own seeded generator, so the crowd's other
## random picks (types, colours, errands) stay as they were; -1 for the kinds without face tiles.
static func face_for(t: String, i: int, seed_value: int) -> int:
	var fs: Array = FACE_SETS.get(t, [])
	if fs.is_empty():
		return -1
	var r := RandomNumberGenerator.new()
	r.seed = seed_value * 7919 + i * 31 + 5
	return fs[r.randi() % fs.size()]

## The tint with the face tile in its red (+ 2 x tile; the skin's red is under 2).
static func with_face(cd: Color, face: int) -> Color:
	return Color(cd.r + 2.0 * float(maxi(face, 0)), cd.g, cd.b, cd.a)

## The tint a slot of set `lod` (0 near, 1 far) gets: the face tile only where the film shader draws.
func _custom(p: Dictionary, lod: int) -> Color:
	return p["cdf"] if lod == 0 and _film_near.has(p["type"]) else p["cd"]

# ------------------------------------------------------------------ models and draw sets
## Loads a citizen model (and its LOD) and makes a MultiMesh per part with `n` instances each.
func _build_type(t: String, n: int) -> void:
	var near_path := MODEL % t
	var far_path := MODEL_LOD % t if ResourceLoader.exists(MODEL_LOD % t) else near_path
	if not ResourceLoader.exists(near_path):
		return
	var mat := _material(t)
	var film_mat = film_material(t, FILM_SHADER) if _film else null
	var near = null if _lod_only else _load_set(t, near_path, n, film_mat if film_mat else mat, "", true)
	if near != null and film_mat:
		_film_near[t] = true
	var far := _load_set(t, far_path, n, mat, "_lod", near == null)
	_sets[t] = [near, far]
	_owners[t] = [[], []]
	_mm[t] = near if near != null else far
	_build_rig(t)
	if _film and film_mat and ResourceLoader.exists(MODEL_FILM % t):
		_load_film(t)

## The film material of a kind: its baked textures and palettes (null if the textures are missing).
static func film_material(t: String, shader: Shader) -> ShaderMaterial:
	if not ResourceLoader.exists(TEX % [t, "albedo"]):
		return null
	var m := ShaderMaterial.new()
	m.shader = shader
	m.set_shader_parameter("albedo_tex", load(TEX % [t, "albedo"]))
	m.set_shader_parameter("normal_tex", load(TEX % [t, "normal"]))
	m.set_shader_parameter("orm_tex", load(TEX % [t, "orm"]))
	m.set_shader_parameter("fur", 1.0 if FUR.has(t) else 0.0)
	m.set_shader_parameter("fill", film_fill)
	if FACE_KINDS.has(t) and ResourceLoader.exists(FACE_ALBEDO):
		m.set_shader_parameter("face_albedo", load(FACE_ALBEDO))
		m.set_shader_parameter("face_normal", load(FACE_NORMAL))
		m.set_shader_parameter("face_rect", FACE_RECT)
		m.set_shader_parameter("face_grid", FACE_GRID)
	_palettes(m, t)
	return m

static func _palettes(m: ShaderMaterial, t: String) -> void:
	for key in ["pal_a", "pal_b", "pal_h"]:
		var src: Array = HAIR if key == "pal_h" else (CLOTH_A if key == "pal_a" else CLOTH_B).get(t, HAIR)
		var arr := PackedVector3Array()
		for hex in src:
			var c := Color(hex).srgb_to_linear()
			arr.append(Vector3(c.r, c.g, c.b))
		m.set_shader_parameter(key, arr)

## The card material (hair, fur, lashes, brows) of a kind.
static func card_material(t: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = CARD_SHADER
	m.set_shader_parameter("strand_tex", load(STRANDS))
	m.set_shader_parameter("shine", 0.25 if FUR.has(t) else 0.55)   # T10b: strands caught too much light (streaks, speckled fur)
	var arr := PackedVector3Array()
	for hex in HAIR:
		var c := Color(hex).srgb_to_linear()
		arr.append(Vector3(c.r, c.g, c.b))
	m.set_shader_parameter("pal_h", arr)
	return m

## The skinned film model of a kind: its body surfaces merged into one (material classes in the
## vertex colours, like the parts) and its cards into another, bones and weights kept.
func _load_film(t: String) -> void:
	var scene: PackedScene = load(MODEL_FILM % t)
	var root: Node = scene.instantiate()
	var mis := root.find_children("*", "MeshInstance3D", true, false)
	if mis.is_empty():
		root.free()
		return
	var mi: MeshInstance3D = mis[0]
	var mesh := merge_film(mi.mesh, _skin_reference(root))
	root.free()
	_film_src[t] = {"scene": scene, "mesh": mesh, "mats": [film_material(t, FILM_SKIN_SHADER), card_material(t)]}
	_pool[t] = []

## A market vendor (a parts model of kind t) in the film look: every part one surface with the
## material classes in its vertex colours and the kind's film material, the vendor's skin and
## palette picks (`dress`, packed like a citizen's) and face tile (T10b, -1: none) as the material's
## own (`wear`). False (nothing changed) at low quality or when the model or textures are not the film ones.
static func dress_film(body: Node3D, t: String, skin: Color, dress: int, face: int = -1) -> bool:
	if GameState.quality == "low" or not ResourceLoader.exists(TEX % [t, "albedo"]):
		return false
	var mis := body.find_children("*", "MeshInstance3D", true, false)
	var ref := _skin_reference(body)
	var merged := []
	for mi in mis:
		var m := merge_surfaces((mi as MeshInstance3D).mesh, ref)
		if m.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV] == null:
			return false
		merged.append(m)
	var mat := film_material(t, FILM_SKIN_SHADER)
	var c := skin.srgb_to_linear()
	var cd := with_face(Color(c.r, c.g, c.b, float(dress)), face if FACE_SETS.has(t) else -1)
	for k in mis.size():
		var mi: MeshInstance3D = mis[k]
		mi.mesh = merged[k]
		mi.material_override = mat
	mat.set_shader_parameter("tint_cd", cd)   # the vendor's own material
	return true

## The skin or fur, clothes and face of the person drawn by `mi`, packed like a citizen's (`cd`), on each of
## the person's own materials (body and cards): nobody else may be drawn with them.
static func wear(mi: MeshInstance3D, cd: Color) -> void:
	for s in mi.mesh.get_surface_count():
		(mi.get_active_material(s) as ShaderMaterial).set_shader_parameter("tint_cd", cd)

## What the person drawn by `mi` wears (`wear`).
static func worn(mi: MeshInstance3D) -> Color:
	return (mi.get_active_material(0) as ShaderMaterial).get_shader_parameter("tint_cd")

static func is_card(nm: String) -> bool:
	for c in CARD_PREFIX:
		if nm.begins_with(c):
			return true
	return false

## Class code of a card surface: hair and brows take the hair palette, fur the fur tint, fixed-
## colour fur (pale ruffs, dark rings) and lashes keep their colour.
static func card_code(m: Material) -> Color:
	var nm := m.resource_name if m else ""
	var alb: Color = (m as BaseMaterial3D).albedo_color.srgb_to_linear() if m is BaseMaterial3D else Color(0.5, 0.5, 0.5)
	if nm.begins_with("HairCard") or nm.begins_with("BrowCard"):
		return Color(1, 1, 1, 0.2)
	if nm.begins_with("FurCardFix") or nm.begins_with("LashCard"):
		return Color(alb.r, alb.g, alb.b, 1.0)
	return Color(1, 1, 1, 0.4)

## Tangents (1, 0, 0, 1) for a surface that came without any.
static func plain_tangents(n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array([1.0, 0.0, 0.0, 1.0])
	while out.size() < n * 4:
		out.append_array(out.duplicate())
	out.resize(n * 4)
	return out

## A skinned mesh with two surfaces: 0 = body (film shader), 1 = cards (card shader).
static func merge_film(mesh: Mesh, skin_ref: Color) -> ArrayMesh:
	var out := ArrayMesh.new()
	var flags := 0
	for pass_cards in [false, true]:
		var acc := {Mesh.ARRAY_VERTEX: PackedVector3Array(), Mesh.ARRAY_NORMAL: PackedVector3Array(), Mesh.ARRAY_TANGENT: PackedFloat32Array(),
			Mesh.ARRAY_TEX_UV: PackedVector2Array(), Mesh.ARRAY_COLOR: PackedColorArray(), Mesh.ARRAY_BONES: PackedInt32Array(),
			Mesh.ARRAY_WEIGHTS: PackedFloat32Array(), Mesh.ARRAY_INDEX: PackedInt32Array()}
		for s in mesh.get_surface_count():
			var m: Material = mesh.surface_get_material(s)
			if is_card(m.resource_name if m else "") != pass_cards:
				continue
			flags = mesh.surface_get_format(s) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
			var a := FlatBatch.arrays(mesh, s)
			var sv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var base: int = (acc[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			acc[Mesh.ARRAY_VERTEX].append_array(sv)
			acc[Mesh.ARRAY_NORMAL].append_array(a[Mesh.ARRAY_NORMAL])
			var tg = a[Mesh.ARRAY_TANGENT]
			if tg == null or (tg as PackedFloat32Array).size() != sv.size() * 4:
				tg = plain_tangents(sv.size())
			acc[Mesh.ARRAY_TANGENT].append_array(tg)
			var uv = a[Mesh.ARRAY_TEX_UV]
			if uv == null:
				uv = PackedVector2Array()
				uv.resize(sv.size())
			acc[Mesh.ARRAY_TEX_UV].append_array(uv)
			var code := card_code(m) if pass_cards else surface_code(m, skin_ref)
			var seg := PackedColorArray()
			seg.resize(sv.size())
			seg.fill(code)
			acc[Mesh.ARRAY_COLOR].append_array(seg)
			acc[Mesh.ARRAY_BONES].append_array(a[Mesh.ARRAY_BONES])
			acc[Mesh.ARRAY_WEIGHTS].append_array(a[Mesh.ARRAY_WEIGHTS])
			acc[Mesh.ARRAY_INDEX].append_array(FlatBatch.shifted(a[Mesh.ARRAY_INDEX], base, sv.size()))
		if (acc[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			continue
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		for key in acc:
			arr[key] = acc[key]
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
	return out

func _load_set(t: String, path: String, n: int, mat: Material, tag: String, rig: bool) -> Dictionary:
	var root: Node3D = (load(path) as PackedScene).instantiate()
	if rig:
		_parts[t] = {}
	var out := {}
	var skin_ref := _skin_reference(root)
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var part := _part_name(mi)
		if part == "":
			continue
		if rig:
			var xf := Transform3D.IDENTITY
			var node: Node = mi
			while node != root and node is Node3D:
				xf = (node as Node3D).transform * xf
				node = node.get_parent()
			_parts[t][part] = {"xform": xf}
			if part.begins_with("Shin"):
				_parts[t][part]["foot"] = foot_points(mi.mesh)
			elif part == "Head":
				_parts[t][part]["top"] = (xf * mi.get_aabb()).end.y
		var mesh := merge_surfaces(mi.mesh, skin_ref)
		mesh.surface_set_material(0, mat)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.use_colors = true   # white: COLOR keeps the vertex colours (instance colour multiplies them)
		mm.mesh = mesh
		mm.instance_count = n
		for k in n:
			mm.set_instance_color(k, Color.WHITE)
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%s%s" % [t, part, tag]
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = DRAW_RANGE
		add_child(mmi)
		out[part] = mm
	root.free()
	return out

## Puts person i into a slot of its type's near (0) or far (1) set; its tints go with it.
func _assign(i: int, lod: int) -> void:
	var p: Dictionary = people[i]
	var t: String = p["type"]
	var own: Array = _owners[t][lod]
	p["lod"] = lod
	p["mi"] = own.size()
	own.append(i)
	var cd := _custom(p, lod)
	for part in _sets[t][lod]:
		var mm: MultiMesh = _sets[t][lod][part]
		mm.set_instance_custom_data(p["mi"], cd)
		mm.visible_instance_count = own.size()

## Frees person i's slot: the last person of the set moves into it (it is drawn again this frame).
func _unassign(i: int) -> void:
	var p: Dictionary = people[i]
	var t: String = p["type"]
	var own: Array = _owners[t][p["lod"]]
	var k: int = p["mi"]
	var last: int = own[own.size() - 1]
	own[k] = last
	people[last]["mi"] = k
	own.pop_back()
	var cd := _custom(people[last], p["lod"])
	for part in _sets[t][p["lod"]]:
		var mm: MultiMesh = _sets[t][p["lod"]][part]
		if last != i:
			mm.set_instance_custom_data(k, cd)
			mm.set_instance_transform(k, mm.get_instance_transform(own.size()))
		mm.visible_instance_count = own.size()
	p["mi"] = -1

## Detailed model near the camera, the LOD model beyond LOD_NEAR (with a little hysteresis).
func _lod_pass(cam: Vector3) -> void:
	_cam = cam
	for i in people.size():
		var p: Dictionary = people[i]
		var to: Vector3 = p["pos"] - cam
		var d := to.length()
		p["cam"] = d
		p["view"] = not _viewed or to.dot(_look) > d * _cone - VIEW_MARGIN
		if int(p["skin"]) >= 0:
			continue
		var s = _sets.get(p["type"])
		if s == null or s[0] == null:
			continue
		var want: int = p["lod"]
		if want == 0 and d > LOD_NEAR + LOD_HYST:
			want = 1
		elif want == 1 and d < LOD_NEAR - LOD_HYST:
			want = 0
		if want != p["lod"]:
			_unassign(i)
			_assign(i, want)
	if _film:
		_skin_pass()
	jobs.choose(people, cam, _rig, _view)

# ------------------------------------------------------------------ skinned near set (v4.2 §7c)
## Who is skinned: the nearest SKIN_MAX people within SKIN_NEAR (members keep their place out to
## SKIN_NEAR + SKIN_HYST and win ties by that margin). A member that is no longer wanted first
## ramps its secondary motion out (sk -> 0), then goes back to the MultiMesh; newcomers only take
## free places, so there are never more than SKIN_MAX.
func _skin_pass() -> void:
	var want := {}
	var cand := []
	for i in people.size():
		var p: Dictionary = people[i]
		var member: bool = int(p["skin"]) >= 0
		if float(p["cam"]) < SKIN_NEAR + (SKIN_HYST if member else 0.0) and _film_src.has(p["type"]):
			cand.append(i)
	if cand.size() > SKIN_MAX:
		cand.sort_custom(func(a: int, b: int) -> bool: return _skin_key(a) < _skin_key(b))
		cand.resize(SKIN_MAX)
	for i in cand:
		want[i] = true
	for i in _skinned.duplicate():
		people[i]["leave"] = not want.has(i)
		if people[i]["leave"] and float(people[i]["sk"]) <= 0.0:
			_unskin(i)
	# newcomers, nearest first; a body that has to be built is built SKIN_BUILD_PER_FRAME a frame at
	# most (T10b: twelve at once was a hitch at the market) - the others stay on the MultiMesh, in the
	# same pose, and join on the next frames
	cand.sort_custom(func(a: int, b: int) -> bool: return _skin_key(a) < _skin_key(b))
	var built := 0
	for i in cand:
		if int(people[i]["skin"]) < 0 and _skinned.size() < SKIN_MAX:
			if (_pool[people[i]["type"]] as Array).is_empty():
				if built >= SKIN_BUILD_PER_FRAME:
					continue
				built += 1
			_skin(i)

func _skin_key(i: int) -> float:
	var p: Dictionary = people[i]
	return float(p["cam"]) - (SKIN_HYST if int(p["skin"]) >= 0 else 0.0)

func _skin(i: int) -> void:
	var p: Dictionary = people[i]
	var t: String = p["type"]
	if int(p["mi"]) >= 0:
		_unassign(i)
	var e: Dictionary
	if not (_pool[t] as Array).is_empty():
		e = (_pool[t] as Array).pop_back()
	else:
		e = _new_skinned(t)
	e["node"].visible = true
	wear(e["mi"], p["cdf"])
	p["skin"] = 1
	p["entry"] = e
	p["sk"] = 0.0
	p["leave"] = false
	p["lod"] = 0
	_skinned.append(i)
	_put_now(i)

func _unskin(i: int) -> void:
	var p: Dictionary = people[i]
	var e: Dictionary = p["entry"]
	e["node"].visible = false
	(_pool[p["type"]] as Array).append(e)
	p["skin"] = -1
	p.erase("entry")
	_skinned.erase(i)
	_assign(i, 1 if float(p["cam"]) > LOD_NEAR else 0)
	_put_now(i)

## Draws person i's current pose where it is drawn now (bones or MultiMesh slot) without moving
## time on: no gesture is picked and no random number drawn (the errands stay as they are).
func _put_now(i: int) -> void:
	var p: Dictionary = people[i]
	var r: Dictionary = _rig.get(p["type"], {})
	if r.is_empty() or not p.has("xf") or (p["joints"] as Dictionary).is_empty():
		return
	var J: Dictionary = p["joints"]
	if int(p["skin"]) >= 0:
		var x := part_transforms(i)
		_pose_skin(i, p, J, r, p["xf"], (p["xf"] as Transform3D).affine_inverse() * (x["Body"] as Transform3D),
			Transform3D(Basis(Vector3.RIGHT, J["Thigh_L"]), r["hip_L"]), Transform3D(Basis(Vector3.RIGHT, J["Thigh_R"]), r["hip_R"]), p.has("aj"), 0.0)
		return
	var lod: int = p["lod"]
	if lod < 0 or int(p["mi"]) < 0 or not _sets.has(p["type"]):
		return
	var mm: Dictionary = _sets[p["type"]][lod]
	var x2 := part_transforms(i)
	for part in x2:
		_put(mm, part, p["mi"], x2[part])

## The world transforms of person i's parts as the MultiMesh draws them, from its current joints
## (the same factors as _draw; tests compare them with the skinned bones).
func part_transforms(i: int) -> Dictionary:
	var p: Dictionary = people[i]
	var r: Dictionary = _rig[p["type"]]
	var J: Dictionary = p["joints"]
	var root: Transform3D = p["xf"]
	var errands := p.has("aj")
	var body := Transform3D(Basis(Vector3.UP, J["twist"]) * Basis(Vector3.RIGHT, J["lean"]) * Basis(Vector3.BACK, J["roll"]), r["pelvis"])
	var rb := root * body
	var thigh_l := Transform3D(Basis(Vector3.RIGHT, J["Thigh_L"]), r["hip_L"])
	var thigh_r := Transform3D(Basis(Vector3.RIGHT, J["Thigh_R"]), r["hip_R"])
	var look: float = J["HeadYaw"] if errands else sin(_clock * 0.5 + i * 1.7) * 0.35 * (1.0 - float(p["walk"]))
	var up_l := rb * Transform3D(_arm(J["UpperArm_L"], J["Spread_L"], -float(J["ArmIn_L"])), r["shoulder_L"])
	var up_r := rb * Transform3D(_arm(J["UpperArm_R"], -float(J["Spread_R"]), J["ArmIn_R"]), r["shoulder_R"])
	var out := {"Body": rb, "Thigh_L": root * thigh_l, "Thigh_R": root * thigh_r,
		"Shin_L": root * thigh_l * Transform3D(Basis(Vector3.RIGHT, J["Shin_L"]), r["knee_L"]),
		"Shin_R": root * thigh_r * Transform3D(Basis(Vector3.RIGHT, J["Shin_R"]), r["knee_R"]),
		"Head": rb * Transform3D(Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, J["Head"]), r["neck"]),
		"UpperArm_L": up_l, "UpperArm_R": up_r,
		"Forearm_L": up_l * Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_L"])), r["elbow_L"]),
		"Forearm_R": up_r * Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_R"])), r["elbow_R"])}
	if (_parts[p["type"]] as Dictionary).has("Tail"):
		out["Tail"] = rb * Transform3D(Basis(Vector3.UP, p["tail"]), r["tail"])
	return out

## Skinned bodies made at landing (T10b): POOL_AT_LANDING of each kind in the crowd, hidden in the pool,
## so walking up to the market takes them instead of building them, and the warm-up finds their
## materials (it looks at hidden nodes too).
func _fill_pool(per_type: Dictionary) -> void:
	for t in _film_src:
		for k in mini(POOL_AT_LANDING, int(per_type.get(t, 0))):
			var e := _new_skinned(t)
			e["node"].visible = false
			(_pool[t] as Array).append(e)

## A new skinned body of kind t: the film scene with the merged mesh and the film materials.
func _new_skinned(t: String) -> Dictionary:
	var src: Dictionary = _film_src[t]
	var node: Node3D = (src["scene"] as PackedScene).instantiate()
	node.name = "%s_skinned" % t
	node.set_meta("skinned", t)
	add_child(node)
	var mi: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	mi.mesh = src["mesh"]
	mi.set_surface_override_material(0, (src["mats"][0] as Material).duplicate())   # their own (wear)
	if mi.mesh.get_surface_count() > 1:
		mi.set_surface_override_material(1, (src["mats"][1] as Material).duplicate())
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sk: Skeleton3D = node.find_children("*", "Skeleton3D", true, false)[0]
	var bones := {}
	for b in sk.get_bone_count():
		bones[sk.get_bone_name(b)] = b
	var rest := {}
	for nm in bones:
		rest[nm] = sk.get_bone_rest(bones[nm]).origin
	return {"node": node, "mi": mi, "skel": sk, "b": bones, "rest": rest}

## People of kind t drawn skinned (tests).
func skinned_count(t: String = "") -> int:
	var n := 0
	for i in _skinned:
		if t == "" or people[i]["type"] == t:
			n += 1
	return n

# ------------------------------------------------------------------ contact shadows
func _build_contact() -> void:
	_contact = MultiMesh.new()
	_contact.transform_format = MultiMesh.TRANSFORM_3D
	_contact.use_colors = true
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	q.orientation = PlaneMesh.FACE_Y
	var m := ShaderMaterial.new()
	m.shader = CONTACT_SHADER
	q.material = m
	_contact.mesh = q
	_contact.instance_count = people.size() * 3
	var gone := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
	for k in _contact.instance_count:
		_contact.set_instance_transform(k, gone)
		_contact.set_instance_color(k, Color(1, 1, 1, 0))
	var mi := MultiMeshInstance3D.new()
	mi.name = "ContactShadows"
	mi.multimesh = _contact
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

## The discs of person i: a broad soft one under the body, a small darker one under each foot
## (fainter as the foot lifts); hidden beyond CONTACT_RANGE.
func _contact_put(i: int, p: Dictionary, root: Transform3D, fl: Vector3, fr: Vector3) -> void:
	var k := i * 3
	if float(p.get("cam", 0.0)) > CONTACT_RANGE:
		if p.get("cs", false):
			var gone := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
			for j in 3:
				_contact.set_instance_transform(k + j, gone)
			p["cs"] = false
		return
	p["cs"] = true
	var gy: float = float(p["pos"].y) + 0.012
	p["cs0"] = Vector3(root.origin.x, gy, root.origin.z)
	var feet: Vector2 = p["feet"]
	var hip: float = float((_rig[p["type"]]["hip_L"] as Vector3).y)
	var low := float(p.get("lowv", 0.0))
	var w := hip * 0.62
	_contact.set_instance_transform(k, Transform3D(Basis(Vector3.UP, p["yaw"]).scaled(Vector3(w, 1.0, w * 0.8)), Vector3(root.origin.x, gy, root.origin.z)))
	_contact.set_instance_color(k, Color(1, 1, 1, 0.55 + 0.25 * low))
	for j in 2:
		var f: Vector3 = fl if j == 0 else fr
		var lift: float = feet.x if j == 0 else feet.y
		var s := clampf(1.0 - lift / 0.25, 0.0, 1.0)
		_contact.set_instance_transform(k + 1 + j, Transform3D(Basis(Vector3.UP, p["yaw"]).scaled(Vector3(hip * 0.2, 1.0, hip * 0.34) * (0.6 + 0.4 * s)),
			Vector3(f.x, gy + 0.002, f.z)))
		_contact.set_instance_color(k + 1 + j, Color(1, 1, 1, 0.9 * s))

## Joint offsets of a type from its part origins, the step rate and the hip swing for its legs.
func _build_rig(t: String) -> void:
	var P: Dictionary = _parts[t]
	if not (P.has("Thigh_L") and P.has("Shin_L") and P.has("Body")):
		return
	var o := func(k: String) -> Vector3: return (P[k]["xform"] as Transform3D).origin if P.has(k) else Vector3.ZERO
	var pelvis: Vector3 = o.call("Body")
	var r := {"pelvis": pelvis}
	for sd in ["L", "R"]:
		r["hip_" + sd] = o.call("Thigh_" + sd)
		r["knee_" + sd] = o.call("Shin_" + sd) - o.call("Thigh_" + sd)
		r["shoulder_" + sd] = o.call("UpperArm_" + sd) - pelvis
		r["elbow_" + sd] = o.call("Forearm_" + sd) - o.call("UpperArm_" + sd)
		r["foot_" + sd] = P["Shin_" + sd].get("foot", [Vector3.ZERO, Vector3.ZERO])
	r["neck"] = o.call("Head") - pelvis
	r["top"] = P["Head"].get("top", 1.8) if P.has("Head") else 1.8
	r["tail"] = o.call("Tail") - pelvis
	var leg: float = maxf(0.3, (r["hip_L"] as Vector3).y)
	r["swing"] = asin(clampf(STEP * 0.5, 0.0, 0.9))   # half a step each way: the stance foot stays planted
	r["rate"] = PI / (STEP * leg)                       # gait phase per metre walked (one step = half a cycle)
	r["thigh_r"] = leg * 0.105                          # thigh half thickness: what rests on a seat
	# a carried crate sits between the hands with the arms held forward (see _act_joints "carry")
	var sh: Vector3 = r["shoulder_L"]
	r["crate"] = Vector3(0, sh.y - 0.25 * leg, 0.38 * leg)
	_rig[t] = r

## Heel and toe of a shin part (lowest vertices at the back and the front), relative to the knee.
static func foot_points(mesh: Mesh) -> Array:
	var lo := INF
	var verts := []
	for s in mesh.get_surface_count():
		for v in FlatBatch.arrays(mesh, s)[Mesh.ARRAY_VERTEX]:
			verts.append(v)
			lo = minf(lo, v.y)
	var heel := Vector3(0, lo, INF)
	var toe := Vector3(0, lo, -INF)
	for v in verts:
		if v.y < lo + 0.012:
			if v.z < heel.z:
				heel = v
			if v.z > toe.z:
				toe = v
	return [heel, toe]

## Albedo of the model's "Skin" material: other Skin* materials (lips, ears) keep their ratio to it.
static func _skin_reference(root: Node) -> Color:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.mesh.surface_get_material(s)
			if m is BaseMaterial3D and m.resource_name == "Skin":
				return (m as BaseMaterial3D).albedo_color.srgb_to_linear()
	return Color(0.8, 0.8, 0.8)

## Vertex colour of a surface for the crowd shader: linear base colour + material class in alpha.
static func surface_code(m: Material, skin_ref: Color) -> Color:
	var nm := m.resource_name if m else ""
	var alb: Color = (m as BaseMaterial3D).albedo_color.srgb_to_linear() if m is BaseMaterial3D else Color(0.8, 0.8, 0.8)
	if nm.begins_with("Glow"):
		return Color(alb.r, alb.g, alb.b, 0.0)
	if nm.begins_with("Hair"):
		return Color(1, 1, 1, 0.2)
	if nm.begins_with("Skin"):
		var f := Color(clampf(alb.r / maxf(skin_ref.r, 0.01), 0.0, 1.3), clampf(alb.g / maxf(skin_ref.g, 0.01), 0.0, 1.3),
			clampf(alb.b / maxf(skin_ref.b, 0.01), 0.0, 1.3))
		return Color(f.r, f.g, f.b, 0.4)
	if nm.begins_with("ClothB"):
		return Color(1, 1, 1, 0.6)
	if nm.begins_with("Cloth"):
		var k := 0.62 if nm.contains("Dark") else 1.0
		return Color(k, k, k, 0.8)
	return Color(alb.r, alb.g, alb.b, 1.0)

## One surface from all surfaces of a part (one draw call), the material classes in the colours.
## v4.2: a model's own vertex colours (baked ambient occlusion: folds, seams, armpits) darken
## the class colour; the alpha (material class) is kept.
static func merge_surfaces(mesh: Mesh, skin_ref: Color) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var uvs := PackedVector2Array()        # v4.2 §7c: the film textures (when every surface has UVs)
	var tans := PackedFloat32Array()
	var keep_uv := true
	for s in mesh.get_surface_count():
		var a := FlatBatch.arrays(mesh, s)
		var sv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		if a[Mesh.ARRAY_TEX_UV] == null or (a[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() != sv.size():
			keep_uv = false
		elif keep_uv:
			uvs.append_array(a[Mesh.ARRAY_TEX_UV])
			var tg = a[Mesh.ARRAY_TANGENT]
			if tg == null or (tg as PackedFloat32Array).size() != sv.size() * 4:
				tg = plain_tangents(sv.size())
			tans.append_array(tg)
		var base := verts.size()
		verts.append_array(sv)
		var sn = a[Mesh.ARRAY_NORMAL]
		if sn == null or (sn as PackedVector3Array).size() != sv.size():
			sn = PackedVector3Array()
			sn.resize(sv.size())
			sn.fill(Vector3.UP)
		norms.append_array(sn)
		var code := surface_code(mesh.surface_get_material(s), skin_ref)
		var seg := PackedColorArray()
		seg.resize(sv.size())
		var vc = a[Mesh.ARRAY_COLOR]
		if vc != null and (vc as PackedColorArray).size() == sv.size():
			var shade: PackedColorArray = vc
			for i in shade.size():
				var ao := shade[i].r
				seg[i] = Color(code.r * ao, code.g * ao, code.b * ao, code.a)
		else:
			seg.fill(code)
		cols.append_array(seg)
		idx.append_array(FlatBatch.shifted(a[Mesh.ARRAY_INDEX], base, sv.size()))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	if keep_uv and uvs.size() == verts.size():
		arr[Mesh.ARRAY_TEX_UV] = uvs
		arr[Mesh.ARRAY_TANGENT] = tans
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return out

func _part_name(mi: Node) -> String:
	for n in [mi, mi.get_parent()]:
		if n:
			for p in PARTS:
				if String(n.name).begins_with(p):
					return p
	return ""

## The crowd shader with the type's clothing and hair palettes (linear colours).
func _material(t: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	_palettes(m, t)
	return m

# ------------------------------------------------------------------ navigation (errand mode)
## Ground-level footprints (XZ) of the meshes in `area`: stalls, signs, NPCs, the pod, props.
## Flying things, terrain, the player and the crowd itself are left out (as the market tests do).
static func ground_rects(world: Node, field, area: Rect2, skip: Node = null) -> Array:
	var out := []
	var pl = world.get("player")
	for mi in world.find_children("*", "MeshInstance3D", true, false):
		if (skip and skip.is_ancestor_of(mi)) or not mi.is_visible_in_tree() or (pl is Node and (pl as Node).is_ancestor_of(mi)):
			continue
		var up: Node = mi.get_parent()
		var person := false
		for k in 4:   # a skinned citizen of any crowd (v4.2 §7c) walks about: not a ground obstacle
			if up == null:
				break
			if up.has_meta("skinned"):
				person = true
				break
			up = up.get_parent()
		if person:
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		if box.size.x > 40.0 or box.size.z > 40.0:
			continue
		var mid := box.get_center()
		if field and box.position.y > field.height_at(mid.x, mid.z) + 2.0:
			continue
		var r := Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
		if r.intersects(area):
			out.append(r)
	return out

## Footprint of a bench (seat centre, yaw; the sitter faces +Z turned by yaw).
static func bench_rect(c: Vector2, yaw: float) -> Rect2:
	var f := Vector2(sin(yaw), cos(yaw))
	var a := Vector2(f.y, -f.x)
	var r := Rect2(c, Vector2.ZERO)
	for s in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		r = r.expand(c + a * s.x * BENCH_LEN * 0.5 + f * s.y * BENCH_DEPTH * 0.5 - f * 0.04)
	return r

func _init_errands() -> void:
	_pending = false
	_nav = _plan.get("area", _area)
	var world = _plan.get("world")
	_rects = ground_rects(world, hf, _nav.grow(2.0), self) if world is Node else (_plan.get("rects", []) as Array).duplicate()
	for b in _plan.get("benches", []):
		var r := bench_rect(b[0], b[1])
		_bench_rects.append(r)
		_rects.append(r)
	_build_nav()
	_build_slots()
	for i in people.size():
		_spawn(i)
		_placed = i + 1
	_draw_all()

func _build_nav() -> void:
	var w := int(ceil(_nav.size.x / CELL))
	var h := int(ceil(_nav.size.y / CELL))
	_grid = AStarGrid2D.new()
	_grid.region = Rect2i(0, 0, w, h)
	_grid.cell_size = Vector2(CELL, CELL)
	_grid.offset = _nav.position + Vector2(CELL, CELL) * 0.5
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.update()
	_grid.fill_weight_scale_region(_grid.region, OFF_LANE)
	var lane := {}
	for loop in paths:   # the old street lanes are the cheapest way
		for i in loop.size():
			var a: Vector2 = loop[i]
			var b: Vector2 = loop[(i + 1) % loop.size()]
			var n := int(a.distance_to(b) / CELL) + 1
			for k in n + 1:
				var c := _cell(a.lerp(b, float(k) / n))
				var reg := Rect2i(c - Vector2i(3, 3), Vector2i(7, 7)).intersection(_grid.region)
				if reg.has_area():
					_grid.fill_weight_scale_region(reg, 1.0)
					lane[c] = true
	for r in _rects:
		var g: Rect2 = (r as Rect2).grow(NAV_MARGIN)
		var c0 := Vector2i(ceili((g.position.x - _nav.position.x) / CELL - 0.5), ceili((g.position.y - _nav.position.y) / CELL - 0.5))
		var c1 := Vector2i(floori((g.end.x - _nav.position.x) / CELL - 0.5), floori((g.end.y - _nav.position.y) / CELL - 0.5))
		var reg := Rect2i(c0, c1 - c0 + Vector2i.ONE).intersection(_grid.region)
		if reg.has_area():
			_grid.fill_solid_region(reg, true)
	for c in lane:
		if _grid.region.has_point(c) and not _grid.is_point_solid(c):
			_lane_cells.append(c)
	_lane_cells.sort()

func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori((p.x - _nav.position.x) / CELL), floori((p.y - _nav.position.y) / CELL))

func _centre(c: Vector2i) -> Vector2:
	return _nav.position + (Vector2(c) + Vector2(0.5, 0.5)) * CELL

## Walkable ground: inside the area and at least NAV_MARGIN from every footprint (cell centres).
func is_free(p: Vector2) -> bool:
	var c := _cell(p)
	return _grid != null and _grid.region.has_point(c) and not _grid.is_point_solid(c)

## Distance of p from the nearest footprint (INF if none within 3 m); `rects` defaults to all.
func clearance(p: Vector2, rects = null) -> float:
	var best := INF
	for r in (_rects if rects == null else rects):
		var rr: Rect2 = r
		var dx := maxf(maxf(rr.position.x - p.x, 0.0), p.x - rr.end.x)
		var dy := maxf(maxf(rr.position.y - p.y, 0.0), p.y - rr.end.y)
		if dx < 3.0 and dy < 3.0:
			best = minf(best, sqrt(dx * dx + dy * dy) if dx > 0.0 or dy > 0.0 else 0.0)
	return best

## Straight line a -> b over free cells (end points not checked: they may be activity slots).
func _los(a: Vector2, b: Vector2) -> bool:
	var n := int(a.distance_to(b) / (CELL * 0.5)) + 1
	for k in range(1, n):
		if not is_free(a.lerp(b, float(k) / n)):
			return false
	return true

## Straight line a -> b keeping `m` from the raw footprints (slot approaches).
func _clear_line(a: Vector2, b: Vector2, m: float, rects = null) -> bool:
	var n := int(a.distance_to(b) / 0.15) + 1
	for k in n + 1:
		if clearance(a.lerp(b, float(k) / n), rects) < m:
			return false
	return true

func _rects_near(p: Vector2, d: float) -> Array:
	var out := []
	var box := Rect2(p - Vector2(d, d), Vector2(d, d) * 2.0)
	for r in _rects:
		if (r as Rect2).intersects(box):
			out.append(r)
	return out

## The nearest free cell from which p can be reached in a straight line keeping `m` clear.
func _approach(p: Vector2, m: float = 0.34) -> Vector2i:
	var c0 := _cell(p)
	if is_free(p):
		return c0
	var best := Vector2i(-1, -1)
	var bd := INF
	var near := _rects_near(p, 4.5)
	for rad in range(1, 7):
		for dx in range(-rad, rad + 1):
			for dy in range(-rad, rad + 1):
				if maxi(absi(dx), absi(dy)) != rad:
					continue
				var c := c0 + Vector2i(dx, dy)
				if not _grid.region.has_point(c) or _grid.is_point_solid(c):
					continue
				var d := _centre(c).distance_squared_to(p)
				if d < bd and _clear_line(_centre(c), p, m, near):
					bd = d
					best = c
		if best.x >= 0:
			return best
	return best

## Path from `from` (its start cell fc) to `to` (cell tc): A* over the grid, string-pulled, with
## rounded corners. Empty if there is no way.
func route(from: Vector2, fc: Vector2i, to: Vector2, tc: Vector2i) -> PackedVector2Array:
	var out := PackedVector2Array()
	if fc.x < 0 or tc.x < 0:
		return out
	var cells := _grid.get_point_path(fc, tc)
	if cells.is_empty():
		return out
	var pts := PackedVector2Array([from])
	for k in cells.size():   # corners of the cell path only
		if k == 0 or k == cells.size() - 1 or (cells[k] - cells[k - 1]).normalized().dot((cells[k + 1] - cells[k]).normalized()) < 0.999:
			pts.append(cells[k])
	pts.append(to)
	# string pulling: skip every corner the straight line can do without
	var keep := PackedVector2Array([pts[0]])
	var anchor := 0
	for i in range(1, pts.size() - 1):
		if not _los(pts[anchor], pts[i + 1]):
			keep.append(pts[i])
			anchor = i
	keep.append(pts[pts.size() - 1])
	# drop zero-length legs
	var clean := PackedVector2Array([keep[0]])
	for i in range(1, keep.size()):
		if keep[i].distance_to(clean[clean.size() - 1]) > 0.05:
			clean.append(keep[i])
	if clean.size() < 2:
		clean.append(to)
	# round the corners where the arc stays on free ground
	out.append(clean[0])
	for i in range(1, clean.size() - 1):
		var a := clean[i - 1]
		var c := clean[i]
		var b := clean[i + 1]
		var r := minf(1.1, minf(a.distance_to(c), c.distance_to(b)) * 0.45)
		var p0 := c + (a - c).normalized() * r
		var p1 := c + (b - c).normalized() * r
		var arc := PackedVector2Array()
		var ok := r > 0.15
		for k in 5:
			var t := k / 4.0
			var q := p0.lerp(c, t).lerp(c.lerp(p1, t), t)
			arc.append(q)
			if ok and not is_free(q) and is_free(c):
				ok = false
		if ok:
			out.append_array(arc)
		else:
			out.append(c)
	out.append(clean[clean.size() - 1])
	return out

# ------------------------------------------------------------------ activity spots (errand mode)
func _build_slots() -> void:
	var spots: Array = (_plan["spots"] as Array).duplicate()
	for b in _plan.get("benches", []):   # a bench seats two
		var c: Vector2 = b[0]
		var f := Vector2(sin(b[1]), cos(b[1]))
		var a := Vector2(f.y, -f.x)
		var ss := []
		for s in [-1.0, 1.0]:
			var seat: Vector2 = c + a * float(s) * 0.4 + f * 0.04
			ss.append([seat + f * 0.62, seat + f * 4.0, seat])
		spots.append({"kind": "seat", "at": c, "slots": ss})
	for si in spots.size():
		var sp: Dictionary = spots[si]
		var rank := 0
		for e in sp["slots"]:
			var pos: Vector2 = e[0]
			var at: Vector2 = sp["at"]
			if clearance(pos) < SLOT_MARGIN:   # a prop is in the way: step back from it (e.g. a bigger lander)
				var away := (pos - at).normalized() if pos.distance_to(at) > 0.01 else Vector2(0, -1)
				var moved := Vector2.INF
				for k in 16:
					var q := pos + away * 0.2 * (k + 1)
					if clearance(q) >= SLOT_MARGIN:
						moved = q
						break
				if moved == Vector2.INF:
					continue
				pos = moved
			if not _nav.has_point(pos):
				continue
			var cell := _approach(pos)
			if cell.x < 0:
				continue
			var sl := {"kind": sp["kind"], "spot": si, "rank": rank, "pos": pos, "face": e[1], "cell": cell,
				"look": float(sp.get("look", 0.0)), "y": hf.height_at(pos.x, pos.y) if hf else 0.0}
			if e.size() > 2:
				sl["seat"] = e[2]
				sl["seat_y"] = (hf.height_at(e[2].x, e[2].y) if hf else 0.0) + SEAT_H
			slots.append(sl)
			rank += 1
	_owner.resize(slots.size())
	_owner.fill(-1)
	for sl in slots:   # walkers go round the places where people stand
		if sl["kind"] != "seat":
			var c := _cell(sl["pos"])
			var reg := Rect2i(c - Vector2i.ONE, Vector2i(3, 3)).intersection(_grid.region)
			if reg.has_area():
				_grid.fill_weight_scale_region(reg, NEAR_SLOT)

## Benches (one MultiMesh) and the crates people carry (one MultiMesh, an instance per person).
func _build_props() -> void:
	var benches: Array = _plan.get("benches", [])
	if not benches.is_empty():
		_bench_mm = MultiMesh.new()
		_bench_mm.transform_format = MultiMesh.TRANSFORM_3D
		_bench_mm.mesh = _bench_mesh()
		_bench_mm.instance_count = benches.size()
		for k in benches.size():
			var c: Vector2 = benches[k][0]
			_bench_mm.set_instance_transform(k, Transform3D(Basis(Vector3.UP, benches[k][1]), Vector3(c.x, hf.height_at(c.x, c.y) if hf else 0.0, c.y)))
		var mi := MultiMeshInstance3D.new()
		mi.name = "Benches"
		mi.multimesh = _bench_mm
		add_child(mi)
	_carry_mm = MultiMesh.new()
	_carry_mm.transform_format = MultiMesh.TRANSFORM_3D
	_carry_mm.mesh = _crate_mesh()
	_carry_mm.instance_count = people.size()
	var gone := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
	for k in people.size():
		_carry_mm.set_instance_transform(k, gone)
	var ci := MultiMeshInstance3D.new()
	ci.name = "CarriedCrates"
	ci.multimesh = _carry_mm
	ci.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ci.visibility_range_end = DRAW_RANGE
	add_child(ci)

static func _box(st: SurfaceTool, c: Vector3, s: Vector3, col: Color) -> void:
	var h := s * 0.5
	var faces := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.UP, Vector3.FORWARD],
		[Vector3.UP, Vector3.BACK, Vector3.RIGHT], [Vector3.DOWN, Vector3.FORWARD, Vector3.RIGHT],
		[Vector3.BACK, Vector3.UP, Vector3.LEFT], [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var o := c + n * h
		var du := u * h
		var dv := v * h
		var q := [o - du - dv, o - du + dv, o + du + dv, o + du - dv]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_color(col * (0.85 + 0.15 * maxf(0.0, n.y)))
			st.set_normal(n)
			st.add_vertex(q[k])

## A slatted park bench: metal side frames and a backrest (local +Z is where the sitter looks).
static func _bench_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wood := Color("#8a6038")
	var metal := Color("#3b4350")
	var L := BENCH_LEN
	for k in 4:   # seat slats
		var z := -0.17 + k * 0.115
		_box(st, Vector3(0, SEAT_H - 0.02, z), Vector3(L, 0.035, 0.09), wood.darkened(0.06 * (k % 2)))
	for k in 2:   # backrest slats
		_box(st, Vector3(0, SEAT_H + 0.2 + k * 0.13, -0.235 - k * 0.025), Vector3(L, 0.09, 0.03), wood)
	for s in [-1.0, 1.0]:
		var x: float = s * (L * 0.5 - 0.12)
		_box(st, Vector3(x, SEAT_H * 0.5 - 0.02, 0.15), Vector3(0.05, SEAT_H - 0.04, 0.05), metal)
		_box(st, Vector3(x, (SEAT_H + 0.45) * 0.5, -0.23), Vector3(0.05, SEAT_H + 0.45, 0.05), metal)
		_box(st, Vector3(x, SEAT_H - 0.06, -0.04), Vector3(0.05, 0.05, 0.44), metal)
		_box(st, Vector3(x, 0.02, -0.04), Vector3(0.09, 0.04, 0.5), metal)
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.75
	var mesh := st.commit()
	mesh.surface_set_material(0, m)
	return mesh

## A small cargo crate with dark corner bands and a glowing tag.
static func _crate_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var s := Vector3(0.44, 0.3, 0.32)
	_box(st, Vector3.ZERO, s, Color("#b98a52"))
	for x in [-1.0, 1.0]:
		_box(st, Vector3(x * (s.x * 0.5 - 0.03), 0, 0), Vector3(0.065, s.y + 0.012, s.z + 0.012), Color("#4a3a2a"))
	_box(st, Vector3(0, 0, s.z * 0.5 + 0.004), Vector3(0.12, 0.06, 0.01), Color("#7dd3fc"))
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.8
	var mesh := st.commit()
	mesh.surface_set_material(0, m)
	return mesh

# ------------------------------------------------------------------ errands
## The first errand: about 60 % already busy at a spot when the player arrives, the rest walking.
func _spawn(i: int) -> void:
	var p: Dictionary = people[i]
	var r: RandomNumberGenerator = p["r"]
	var start := Vector2.ZERO
	if not _lane_cells.is_empty():
		start = _centre(_lane_cells[r.randi() % _lane_cells.size()])
	p["pos"] = Vector3(start.x, hf.height_at(start.x, start.y) if hf else 0.0, start.y)
	if r.randf() < 0.6:
		var k := _choose(i, p, true)
		if k >= 0:
			var sl: Dictionary = slots[k]
			_reserve(i, k)
			var at: Vector2 = sl["pos"]
			p["pos"] = Vector3(at.x, sl["y"], at.y)
			p["cell"] = sl["cell"]
			var f: Vector2 = sl["face"] - at
			p["yaw"] = atan2(f.x, f.y)
			p["dir"] = f.normalized()
			_begin_act(i, p)
			p["timer"] = float(p["timer"]) * r.randf_range(0.2, 1.0)
			if p["pose"] != "stand":
				p["lowv"] = 1.0
				_place_low(p)
			p["walk"] = 0.0
			return
	p["cell"] = _cell(start)
	_plan_errand(i, p)
	if p["state"] == "depart":   # already on the way
		p["state"] = "walk"
		p["yaw"] = atan2(p["dir"].x, p["dir"].y)
		p["s"] = minf(float(p["len"]) * r.randf_range(0.0, 0.5), maxf(0.0, float(p["len"]) - 2.0))
		_along(p, p["s"])
		p["dir"] = _dir
		p["yaw"] = atan2(_dir.x, _dir.y)
		p["pos"] = Vector3(_pt.x, hf.height_at(_pt.x, _pt.y) if hf else 0.0, _pt.y)

func _reserve(i: int, k: int) -> void:
	_owner[k] = i
	people[i]["slot"] = k
	var sp: int = slots[k]["spot"]
	_spot_count[sp] = int(_spot_count.get(sp, 0)) + 1

func _release(i: int) -> void:
	var p: Dictionary = people[i]
	var k: int = p["slot"]
	if k >= 0 and _owner[k] == i:
		_owner[k] = -1
		var sp: int = slots[k]["spot"]
		_spot_count[sp] = maxi(0, int(_spot_count.get(sp, 0)) - 1)
	p["slot"] = -1

## A free slot for person i, weighted by its type's taste, distance and company; -1 if none.
## Never one of its last RECENT spots; a crate carrier only goes where it can put the crate down;
## a chat circle fills its places in order (the first two face each other).
func _choose(i: int, p: Dictionary, anywhere: bool = false) -> int:
	var r: RandomNumberGenerator = p["r"]
	var prefs: Dictionary = PREFS.get(p["type"], {})
	var here := Vector2(p["pos"].x, p["pos"].z)
	var recent: Array = p["visits"].slice(-RECENT)
	var cands := []
	var ws := []
	var total := 0.0
	var prev_spot := -1
	var prev_free := false
	for k in slots.size():
		var sl: Dictionary = slots[k]
		var kind: String = sl["kind"]
		var lower_free := prev_free and prev_spot == int(sl["spot"])
		if sl["spot"] != prev_spot:
			prev_free = false
		prev_spot = sl["spot"]
		if _owner[k] == -1:
			prev_free = true
		else:
			continue
		if kind == "chat" and lower_free:
			continue
		if p["carry"]:
			if kind != p["deliver"]:
				continue
		elif anywhere and kind in ["cargo", "stock"]:
			continue
		if recent.has(sl["spot"]):
			continue
		var w := float(prefs.get(kind, BASE.get(kind, 0.5)))
		if w <= 0.0:
			continue
		if not anywhere:
			var d := here.distance_to(sl["pos"])
			if d < 2.0:
				continue
			w *= exp(-d / 10.0)   # mostly somewhere nearby (short walks between errands)
		if kind == "chat" and int(_spot_count.get(sl["spot"], 0)) > 0:
			w *= 5.0   # someone is there or on the way: join the conversation
		cands.append(k)
		ws.append(w)
		total += w
	if cands.is_empty():
		return -1
	var x := r.randf() * total
	for j in cands.size():
		x -= ws[j]
		if x <= 0.0:
			return cands[j]
	return cands[cands.size() - 1]

## Picks the next errand and the way there (or a short linger nearby when nothing is free).
func _plan_errand(i: int, p: Dictionary) -> void:
	var here := Vector2(p["pos"].x, p["pos"].z)
	# start from the person's own cell; at a slot inside an obstacle's margin, from the slot's
	# approach cell (checked straight line); otherwise from the nearest such cell
	var fc: Vector2i = p["cell"]
	if fc.x < 0 or _centre(fc).distance_to(here) > CELL * 4.0:
		fc = _cell(here)
	if not _grid.region.has_point(fc) or _grid.is_point_solid(fc):
		fc = _approach(here)
	var blocked := []   # after waiting for the player: plan round the place where the player stands
	if p.get("avoid", false):
		p["avoid"] = false
		var pc := _cell(_player2d)
		for dx in range(-2, 3):
			for dy in range(-2, 3):
				var cc := pc + Vector2i(dx, dy)
				if _grid.region.has_point(cc) and not _grid.is_point_solid(cc) and cc != fc:
					_grid.set_point_solid(cc, true)
					blocked.append(cc)
	var k := _choose(i, p)
	var crowd := []   # v4.3: the cells round the people standing, blocked while planning
	_block_people(i, here, slots[k]["pos"] if k >= 0 else here, fc, slots[k]["cell"] if k >= 0 else fc, crowd)
	var rt := PackedVector2Array()
	if k >= 0:
		var sl: Dictionary = slots[k]
		rt = route(here, fc, sl["pos"], sl["cell"])
		if rt.size() < 2 and not crowd.is_empty():   # hemmed in by people: the way past them after all
			_unblock(crowd)
			rt = route(here, fc, sl["pos"], sl["cell"])
		if rt.size() >= 2:
			_reserve(i, k)
			p["face"] = sl["face"]
			p["spot"] = sl["spot"]
	if rt.size() < 2:   # linger: a few metres away on free ground, looking about
		rt = _linger(p, here, fc)
		if rt.size() < 2 and not crowd.is_empty():   # v4.4: hemmed in by people (a full chat circle): past them after all
			_unblock(crowd)
			rt = _linger(p, here, fc)
	_unblock(crowd)
	_unblock(blocked)
	if rt.size() < 2:
		p["state"] = "plan"
		p["timer"] = 1.0
		return
	p["route"] = rt
	var cum := PackedFloat32Array([0.0])
	for j in range(1, rt.size()):
		cum.append(cum[j - 1] + rt[j - 1].distance_to(rt[j]))
	p["cum"] = cum
	p["len"] = cum[cum.size() - 1]
	p["s"] = 0.0
	p["seg"] = 0
	p["side"] = 0.0
	p["blocked"] = 0.0
	p["dir"] = (rt[1] - rt[0]).normalized() if rt[0].distance_to(rt[1]) > 0.001 else p["dir"]
	p["state"] = "depart"

## A short linger route for person p (no slot to go to): a few metres away on free ground, looking
## about (sets its facing target; spot -1). Empty when twelve tries find no way.
func _linger(p: Dictionary, here: Vector2, fc: Vector2i) -> PackedVector2Array:
	var r: RandomNumberGenerator = p["r"]
	for attempt in 12:
		var a := r.randf() * TAU
		var q := here + Vector2(cos(a), sin(a)) * r.randf_range(3.0, 9.0)
		if is_free(q):
			var rt := route(here, fc, q, _cell(q))
			if rt.size() >= 2:
				p["face"] = q + Vector2(cos(a), sin(a)) * 3.0
				p["spot"] = -1
				return rt
	return PackedVector2Array()

## v4.3: while a route is planned the cells round everyone standing (at a stall, a bench, in a chat
## circle, turning or waiting: every state but "walk") are blocked like a prop, so A* and the string
## pulling go round them — not through them. Not the people within COMPANY of the route's end (the
## company it joins), nor the route's own start and end cells, nor anyone further than PEOPLE_BOX
## outside the box spanned by the route's ends (cheap: a detour that far is rare). The cells blocked
## go into `out` (_unblock frees them after the search). 3 × 3 cells a person: 0.5-1 m clear of them.
func _block_people(i: int, from: Vector2, to: Vector2, fc: Vector2i, tc: Vector2i, out: Array) -> void:
	var c2 := COMPANY * COMPANY
	var box := Rect2(from, Vector2.ZERO).expand(to).grow(PEOPLE_BOX)
	for j in _placed:
		var o: Dictionary = people[j]
		if j == i or o["state"] == "walk":
			continue
		var op := Vector2(o["pos"].x, o["pos"].z)
		if not box.has_point(op) or op.distance_squared_to(to) < c2:
			continue
		var c := _cell(op)
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				var cc := c + Vector2i(dx, dy)
				if cc == fc or cc == tc or not _grid.region.has_point(cc) or _grid.is_point_solid(cc):
					continue
				_grid.set_point_solid(cc, true)
				out.append(cc)

func _unblock(cells: Array) -> void:
	for cc in cells:
		_grid.set_point_solid(cc, false)
	cells.clear()

## Position `s` metres along person p's route -> _pt, _dir.
func _along(p: Dictionary, s: float) -> void:
	var rt: PackedVector2Array = p["route"]
	var cum: PackedFloat32Array = p["cum"]
	var k: int = p["seg"]
	while k > 0 and cum[k] > s:
		k -= 1
	while k < rt.size() - 2 and cum[k + 1] < s:
		k += 1
	p["seg"] = k
	var L := cum[k + 1] - cum[k]
	if L > 0.0001:
		_dir = (rt[k + 1] - rt[k]) / L
	_pt = rt[k].lerp(rt[k + 1], clampf((s - cum[k]) / maxf(L, 0.0001), 0.0, 1.0))

func _begin_act(i: int, p: Dictionary) -> void:
	var r: RandomNumberGenerator = p["r"]
	var kind := "linger"
	var k: int = p["slot"]
	p["cell"] = _cell(Vector2(p["pos"].x, p["pos"].z))
	if k >= 0:
		kind = slots[k]["kind"]
		p["face"] = slots[k]["face"]
		p["cell"] = slots[k]["cell"]
		p["visits"].append(slots[k]["spot"])
		if p["visits"].size() > 64:
			p["visits"].pop_front()
	var act: String = {"stall": "browse" if r.randf() < 0.5 else "haggle", "seat": "sit", "chat": "chat", "watch": "watch",
		"pad": "inspect" if r.randf() < 0.55 else "maintain", "cargo": "pickup", "stock": "pickup", "linger": "linger"}.get(kind, "linger")
	if p["carry"] and kind in ["cargo", "stock"]:
		act = "dropoff"
	p["act"] = act
	p["pose"] = "sit" if act == "sit" else ("crouch" if act in ["maintain", "pickup", "dropoff"] else "stand")
	var span: Array = ACT_TIME[act]
	p["timer"] = r.randf_range(span[0], span[1])
	p["state"] = "act"
	p["gt"] = 0.0
	p["side"] = 0.0

func _end_act(i: int, p: Dictionary) -> void:
	var k: int = p["slot"]
	if p["act"] == "pickup" and k >= 0:
		p["carry"] = true
		p["deliver"] = "stock" if slots[k]["kind"] == "cargo" else "cargo"
	elif p["act"] == "dropoff":
		p["carry"] = false
	p["act"] = ""
	p["state"] = "rise"   # the slot is kept until standing (a seat slides back to its stand point)

## Sitting: the root slides from the stand point in front of the bench onto the seat.
func _place_low(p: Dictionary) -> void:
	var k: int = p["slot"]
	if k < 0 or not slots[k].has("seat"):
		return
	var sl: Dictionary = slots[k]
	var t := smoothstep(0.0, 1.0, float(p["lowv"]))
	var q: Vector2 = (sl["pos"] as Vector2).lerp(sl["seat"], t)
	p["pos"] = Vector3(q.x, sl["y"], q.y)

## Turns in place toward `d` (shuffling the feet); true once facing it.
func _turn_to(p: Dictionary, d: Vector2, dt: float) -> bool:
	if d.length_squared() < 1e-6:
		return true
	var target := atan2(d.x, d.y)
	var diff := angle_difference(p["yaw"], target)
	var step := TURN_RATE * dt
	if absf(diff) <= step + 0.02:
		p["yaw"] = target
		return true
	p["yaw"] = p["yaw"] + signf(diff) * step
	p["phase"] = p["phase"] + dt * 3.0
	return false

## v4.8 P5: how often a citizen is updated (every n-th frame, with the time of all n): walkers in view near
## the camera every frame; people standing at a spot (slow idle motions) every 2nd frame, every 3rd beyond
## 12 m; walkers beyond LOD_NEAR every 2nd, standing ones every 4th; everybody out of the camera's view, and
## walkers beyond FAR_STEP, every 4th. (Until v4.8 only the pose waited, and people behind the camera had
## their full rate: the city's 60 people were its dearest script.)
func update_every(p: Dictionary) -> int:
	var lv: float = p["lowv"]
	var still: bool = p["state"] == "act" and (lv == 0.0 or lv == 1.0)
	var d := float(p.get("cam", 0.0))
	if not p.get("view", true) or d > FAR_STEP:
		return 4
	if p["lod"] == 1 or d > LOD_NEAR:
		return 4 if still else 2
	if still:
		return 3 if d > 12.0 else 2
	return 1

## One update of a citizen in errand mode.
func _step(i: int, p: Dictionary, dt: float, pl: Vector2) -> void:
	var every := update_every(p)
	dt += float(p.get("ddt", 0.0))
	if every > 1 and (_frame + i) % every != 0 and dt < MAX_WAIT:
		p["ddt"] = dt
		return
	p["ddt"] = 0.0
	var walk_to := 0.0
	var st: String = p["state"]
	p["timer"] = float(p["timer"]) - dt
	match st:
		"walk":
			walk_to = 1.0 if _walk_route(i, p, dt, pl) else 0.0
		"depart":   # face the first leg before walking off
			if _turn_to(p, p["dir"], dt):
				p["state"] = "walk"
			walk_to = 0.25
		"arrive":
			var here := Vector2(p["pos"].x, p["pos"].z)
			if _turn_to(p, (p["face"] as Vector2) - here, dt):
				_begin_act(i, p)
			walk_to = 0.25
		"act":
			if p["act"] == "chat" and p["timer"] > 1.0 and p["slot"] >= 0 and int(_spot_count.get(slots[p["slot"]]["spot"], 0)) < 2:
				p["alone"] = float(p.get("alone", 0.0)) + dt   # nobody to talk to: give up after a few seconds
				if p["alone"] > 5.0:
					p["timer"] = 0.5
			else:
				p["alone"] = 0.0
			if p["timer"] <= 0.0:
				_end_act(i, p)
		"rise":
			if p["lowv"] <= 0.02:
				_release(i)
				p["state"] = "plan"
				p["timer"] = 0.0
		"plan":
			if _plan_budget > 0 and p["timer"] <= 0.0:
				_plan_budget -= 1
				_plan_errand(i, p)
	var low := 1.0 if (p["state"] == "act" and p["pose"] != "stand") else 0.0
	if p["lowv"] != low:
		p["lowv"] = move_toward(p["lowv"], low, dt / 0.9)
		_place_low(p)
	p["cv"] = move_toward(p["cv"], 1.0 if p["carry"] else 0.0, dt * 3.0)
	p["pause"] = 0.0 if p["state"] == "walk" else maxf(0.05, float(p["timer"]))
	_draw(i, p, walk_to, dt)

## Walks person p along its route, stepping aside for the player onto free ground. Returns
## whether it is moving (false while waiting for the player).
func _walk_route(i: int, p: Dictionary, dt: float, pl: Vector2) -> bool:
	var moving := true
	var dir: Vector2 = p["dir"]
	var nrm := Vector2(-dir.y, dir.x)
	var side: float = p["side"]
	var here := Vector2(p["pos"].x, p["pos"].z)
	var rp := pl - here
	var ahead := rp.dot(dir)
	var lat_p := rp.dot(nrm)
	var want := 0.0
	var left: float = float(p["len"]) - float(p["s"])
	if rp.length() < LOOK_AHEAD + CLEAR and ahead > -0.8:
		if ahead < LOOK_AHEAD and absf(lat_p) < CLEAR:
			want = _free_dodge(here - nrm * side, nrm, dir, lat_p, ahead, side)
		else:
			want = side
		if ahead > 0.0 and ahead < BLOCK and absf(lat_p) < CLEAR - 0.02:
			moving = false   # not clear yet: wait while sidestepping
	if left < 1.2:
		want = 0.0           # come back to the line before the spot
		if ahead > 0.0 and ahead < left + 0.6 and absf(lat_p) < CLEAR:
			moving = false
	if moving:
		var walk: float = p["walk"]
		var v: float = float(p["speed"]) * dt * clampf(walk * 1.4, 0.3, 1.0)
		p["s"] = minf(float(p["s"]) + v, float(p["len"]))
		p["phase"] = p["phase"] + v * float(_rig.get(p["type"], {}).get("rate", 4.2))
		p["blocked"] = 0.0
	else:
		p["blocked"] = float(p["blocked"]) + dt
	_along(p, p["s"])
	nrm = Vector2(-_dir.y, _dir.x)
	var n: Vector2 = p["n"]
	var new_side := move_toward(side, want, DODGE_SPEED * dt)
	if new_side == 0.0 and side == 0.0:
		n = nrm
	else:   # the side direction turns smoothly with the path: the dodge sweeps an arc
		n = n.rotated(clampf(n.angle_to(nrm), -DODGE_TURN * dt, DODGE_TURN * dt))
	var at := _pt + n * new_side
	if new_side != 0.0 and not is_free(at):   # never step aside into a prop: straighten up instead
		new_side = move_toward(side, 0.0, DODGE_SPEED * dt)
		at = _pt + n * new_side
		if new_side != 0.0 and not is_free(at):
			new_side = side
			at = here
	var side_v := (new_side - side) / maxf(dt, 0.001)
	if not moving and new_side != side:
		p["phase"] = p["phase"] + dt * 3.0   # shuffling sideways
	p["side"] = new_side
	p["n"] = n
	p["dodge"] = at - _pt
	p["dir"] = _dir
	p["odo"] = float(p["odo"]) + at.distance_to(here)
	p["pos"] = Vector3(at.x, hf.height_at(at.x, at.y) if hf else 0.0, at.y)
	var head := atan2(_dir.x, _dir.y) - clampf(side_v * 0.35, -0.45, 0.45)   # lean into the sidestep
	p["yaw"] = lerp_angle(p["yaw"], head, clampf(dt * 8.0, 0.0, 1.0)) if dt > 0.0 else head
	if float(p["s"]) >= float(p["len"]) - 0.001 and absf(new_side) < 0.01:
		p["state"] = "arrive"
	elif float(p["blocked"]) > GIVE_UP:   # the player keeps standing in the way: go round or elsewhere
		_release(i)
		p["state"] = "plan"
		p["timer"] = 0.3
		p["cell"] = Vector2i(-1, -1)
		p["avoid"] = true
	return moving or absf(side_v) > 0.05

## dodge_target() on free ground: the preferred side if it is walkable, else the other one,
## else stay (and wait).
func _free_dodge(line: Vector2, nrm: Vector2, dir: Vector2, lat_p: float, ahead: float, side: float) -> float:
	var lim := MAX_OFFSET + DODGE_MARGIN
	var sg := signf(lat_p if absf(lat_p) > 0.01 else 1.0)
	var away := side + lat_p - CLEAR * sg
	var across := side + lat_p + CLEAR * sg
	var abreast := line + dir * clampf(ahead, 0.0, LOOK_AHEAD)   # the room beside the player is what counts
	for t in [away, across]:
		if absf(t) <= lim and (t == away or ahead > CLEAR) and is_free(abreast + nrm * t) and is_free(abreast + nrm * t * 0.5):
			return t
	return side

## Everybody where the next frame draws them, with the body that goes with their distance (v4.8.1).
func settle() -> void:
	_process(0.0, true)

func _process(dt: float, force: bool = false) -> void:
	if _pending:
		_init_errands()
	_clock += dt
	var pp := player.global_position if player and is_instance_valid(player) else Vector3(1e6, 0, 1e6)
	var near := _area.grow(UPDATE_RANGE).has_point(Vector2(pp.x, pp.z))
	if not near and not force:
		return
	var pl := Vector2(pp.x, pp.z)
	_player2d = pl
	var cam := get_viewport().get_camera_3d() if is_inside_tree() and get_viewport() else null
	_viewed = cam != null
	_view = cam.global_transform if _viewed else null
	if _viewed:
		_look = -cam.global_transform.basis.z
		var size := cam.get_viewport().get_visible_rect().size
		var half := tan(deg_to_rad(cam.fov) * 0.5)   # (the view's corner, a little wide of its sides)
		_cone = 1.0 / sqrt(1.0 + half * half * (1.0 + pow(size.x / maxf(size.y, 1.0), 2.0)))
	_lod_wait += dt
	var eye := cam.global_position if cam else pp
	if not _sched or not _viewed or _frame % LOD_EVERY == 0 or _lod_wait >= MAX_WAIT or eye.distance_squared_to(_cam) > 4.0:   # (a landing, a respawn)
		_lod_wait = 0.0
		_lod_pass(eye)
	if _sched:
		_frame += 1
		_plan_budget = PLANS_PER_FRAME
		for i in people.size():
			_step(i, people[i], dt, pl)
		jobs.follow(people, _rig)
		return
	for i in people.size():
		var p: Dictionary = people[i]
		var moving := true
		if p["pause"] > 0.0:
			p["pause"] = maxf(0.0, p["pause"] - dt)
			moving = false
		# step aside for the player standing on (or near) the lane just ahead
		var dir: Vector2 = p["dir"]
		var nrm := Vector2(-dir.y, dir.x)
		var side: float = p["side"]
		var rp := pl - Vector2(p["pos"].x, p["pos"].z)
		var ahead := rp.dot(dir)
		var lat_p := rp.dot(nrm)
		var want := 0.0
		if rp.length() < LOOK_AHEAD + CLEAR and ahead > -0.8:
			# in our lane ahead: pick a side; beside us: hold the side until we are past
			want = dodge_target(lat_p, ahead, side, p["lat"]) if ahead < LOOK_AHEAD and absf(lat_p) < CLEAR else side
			if ahead > 0.0 and ahead < BLOCK and absf(lat_p) < CLEAR - 0.02:
				moving = false   # not clear yet: wait while sidestepping
		if moving:
			p["s"] = p["s"] + p["speed"] * dt
			p["phase"] = p["phase"] + dt * p["speed"] * float(_rig.get(p["type"], {}).get("rate", 4.2))
			# browse: sometimes stop in front of a stall
			for st in _stops:
				if Vector2(p["pos"].x, p["pos"].z).distance_to(st) < 1.2 and (int(p["s"] * 7.0 + p["rng"]) % 9) == 0:
					p["pause"] = 2.0 + float(p["rng"] % 4)
					break
		_walk(p["loop"], p["len"], p["s"])
		nrm = Vector2(-_dir.y, _dir.x)
		var n: Vector2 = p["n"]
		var new_side := move_toward(side, want, DODGE_SPEED * dt)
		if new_side == 0.0 and side == 0.0:
			n = nrm
		else:   # the side direction turns smoothly at lane corners: the dodge sweeps an arc
			n = n.rotated(clampf(n.angle_to(nrm), -DODGE_TURN * dt, DODGE_TURN * dt))
		var at := _pt + n * new_side
		if new_side != 0.0:
			var cp := _closest_on(paths[p["path"]], at)   # keep the dodge inside the path band
			var lim := MAX_OFFSET + DODGE_MARGIN
			if at.distance_to(cp) > lim:
				at = cp + (at - cp).normalized() * lim
			if not moving:
				p["phase"] = p["phase"] + dt * 3.0   # shuffling sideways
		var side_v := (new_side - side) / maxf(dt, 0.001)
		p["side"] = new_side
		p["n"] = n
		p["dodge"] = at - _pt
		p["dir"] = _dir
		var y: float = hf.height_at(at.x, at.y) if hf else 0.0
		p["pos"] = Vector3(at.x, y, at.y)
		var head := atan2(_dir.x, _dir.y) - clampf(side_v * 0.35, -0.45, 0.45)   # lean into the sidestep
		p["yaw"] = lerp_angle(p["yaw"], head, clampf(dt * 6.0, 0.0, 1.0)) if dt > 0.0 else head
		_draw(i, p, 1.0 if moving or absf(side_v) > 0.05 else 0.0, dt)
	jobs.follow(people, _rig)

## Position `s` metres along a citizen's own loop -> _pt, _dir (loop mode).
func _walk(loop: PackedVector2Array, L: float, s: float) -> void:
	s = fposmod(s, L)
	var n := loop.size()
	for i in n:
		var a := loop[i]
		var b := loop[(i + 1) % n]
		var seg := a.distance_to(b)
		if s <= seg or i == n - 1:
			_dir = (b - a) / maxf(seg, 0.0001)
			_pt = a + _dir * clampf(s, 0.0, seg)
			return
		s -= seg

func _draw_all() -> void:
	for i in people.size():
		_draw(i, people[i], 1.0 if people[i].get("state", "") == "walk" else 0.0, 0.0)

# ------------------------------------------------------------------ poses
## Joint angles of the walk cycle at gait phase `phase`; walk = 0 standing .. 1 walking.
## Thighs swing half a step each way; a knee bends most just after its foot leaves the ground;
## the arms swing against the legs with the elbows bending as the arm comes forward.
static func pose(phase: float, walk: float, swing: float, out: Dictionary) -> void:
	var sn := sin(phase)
	out["Thigh_L"] = swing * sn * walk
	out["Thigh_R"] = -swing * sn * walk
	out["Shin_L"] = (KNEE_STANCE + KNEE_SWING * pow(maxf(0.0, -cos(phase + 0.3)), 1.5)) * walk
	out["Shin_R"] = (KNEE_STANCE + KNEE_SWING * pow(maxf(0.0, cos(phase + 0.3)), 1.5)) * walk
	out["UpperArm_L"] = -ARM_SWING * sn * walk
	out["UpperArm_R"] = ARM_SWING * sn * walk
	out["Forearm_L"] = ELBOW_REST + ELBOW_SWING * maxf(0.0, sn) * walk
	out["Forearm_R"] = ELBOW_REST + ELBOW_SWING * maxf(0.0, -sn) * walk
	out["Head"] = 0.04 * sin(phase * 2.0) * walk
	out["twist"] = 0.06 * sn * walk
	out["lean"] = 0.05 * walk
	out["HeadYaw"] = 0.0
	out["roll"] = 0.0
	out["Spread_L"] = 0.0
	out["Spread_R"] = 0.0
	out["ArmIn_L"] = 0.0
	out["ArmIn_R"] = 0.0

## Gesture -> joint offsets in _tg (both arms unless named). `o` = the person's own phase.
func _gesture(g: String, o: float) -> void:
	var c := _clock
	match g:
		"look":
			_tg["HeadYaw"] += 0.55 * sin(c * 0.45 + o) + 0.18 * sin(c * 1.3 + o * 2.0)
		"reach":   # takes something from the counter and looks at it
			var k := 0.5 + 0.5 * sin(c * 1.6 + o)
			_tg["UpperArm_R"] += -0.95 * k - 0.2
			_tg["Forearm_R"] += 0.25 + 0.9 * (1.0 - k)
			_tg["ArmIn_R"] += 0.3
			_tg["lean"] += 0.1 * k
			_tg["Head"] += 0.22
		"hold":
			_tg["UpperArm_L"] += -0.3
			_tg["UpperArm_R"] += -0.3
			_tg["Forearm_L"] += 1.2
			_tg["Forearm_R"] += 1.2 + 0.1 * sin(c * 2.2 + o)
			_tg["ArmIn_L"] += 0.4
			_tg["ArmIn_R"] += 0.4
			_tg["Head"] += 0.38
		"chin":
			_tg["UpperArm_R"] += -0.2
			_tg["ArmIn_R"] += 0.95
			_tg["Forearm_R"] += 2.05
			_tg["UpperArm_L"] += -0.12
			_tg["ArmIn_L"] += 1.15
			_tg["Forearm_L"] += 1.45
			_tg["Head"] += 0.06 + 0.04 * sin(c * 0.7 + o)
		"point":
			_tg["UpperArm_R"] += -1.3 + 0.08 * sin(c * 2.0 + o)
			_tg["Forearm_R"] += 0.05
			_tg["Spread_R"] += 0.12
			_tg["Head"] += -0.08
		"explain":
			_tg["UpperArm_R"] += -0.38
			_tg["Forearm_R"] += 1.15 + 0.28 * sin(c * 5.2 + o)
			_tg["ArmIn_R"] += 0.35
			_tg["UpperArm_L"] += -0.12
			_tg["Forearm_L"] += 0.45 + 0.15 * sin(c * 3.1 + o)
			_tg["Head"] += 0.05 * sin(c * 2.6 + o)
		"open":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += -0.3
				_tg["Forearm_" + sd] += 1.0 + 0.14 * sin(c * 3.4 + o + (0.0 if sd == "L" else 1.3))
				_tg["Spread_" + sd] += 0.2
				_tg["ArmIn_" + sd] += -0.35
			_tg["Head"] += -0.04
		"nod":
			var s := maxf(0.0, sin(c * 6.5 + o))
			_tg["Head"] += 0.04 + 0.13 * s * s * maxf(0.0, sin(c * 0.9 + o))
		"crossed":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += -0.16
				_tg["ArmIn_" + sd] += 1.15
				_tg["Forearm_" + sd] += 1.7
		"hips":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += 0.12
				_tg["Spread_" + sd] += 0.4
				_tg["ArmIn_" + sd] += 1.35
				_tg["Forearm_" + sd] += 1.45
		"behind":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += 0.3
				_tg["ArmIn_" + sd] += 2.0
				_tg["Forearm_" + sd] += 0.95
			_tg["HeadYaw"] += 0.35 * sin(c * 0.35 + o)
		"phone":
			_tg["UpperArm_L"] += -0.22
			_tg["ArmIn_L"] += 0.6
			_tg["Forearm_L"] += 1.65
			_tg["Head"] += 0.42
			_tg["HeadYaw"] += 0.12
		"work":
			for sd in ["L", "R"]:
				var w := sin(c * 4.2 + o + (0.0 if sd == "L" else 1.7))
				_tg["UpperArm_" + sd] += -0.85 + 0.14 * w
				_tg["Forearm_" + sd] += 0.55 + 0.25 * w
				_tg["ArmIn_" + sd] += 0.25
			_tg["Head"] += 0.3
		"low":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += -0.75
				_tg["Forearm_" + sd] += 0.3
				_tg["ArmIn_" + sd] += 0.2
			_tg["Head"] += 0.35
		"rest":   # seated: hands on the thighs
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += -0.5
				_tg["Forearm_" + sd] += 0.85
				_tg["ArmIn_" + sd] += 0.15
			_tg["HeadYaw"] += 0.4 * sin(c * 0.3 + o)
		"talk":
			_tg["UpperArm_L"] += -0.5
			_tg["Forearm_L"] += 0.85
			_tg["UpperArm_R"] += -0.4
			_tg["Forearm_R"] += 1.3 + 0.25 * sin(c * 4.5 + o)
			_tg["ArmIn_R"] += 0.3
			_tg["HeadYaw"] += 0.5 * signf(sin(o)) + 0.1 * sin(c * 2.0)
		"lean":
			for sd in ["L", "R"]:
				_tg["UpperArm_" + sd] += 0.25
				_tg["Spread_" + sd] += 0.12
				_tg["Forearm_" + sd] += 0.25
			_tg["lean"] += -0.12
			_tg["Head"] += -0.12

## The activity layer (errand mode): sit / crouch, weight shifts, head turns, gestures, carrying.
## Targets are smoothed per person and added to the walk pose by how still the person stands.
func _act_joints(i: int, p: Dictionary, J: Dictionary, dt: float) -> void:
	var st: String = p["state"]
	var cv: float = p["cv"]
	if st == "walk" and float(p["walk"]) >= 0.999 and cv <= 0.0 and float(p["lowv"]) <= 0.0:
		if not p.get("aj0", false):   # striding: the activity layer is off (and starts from rest next time)
			var aj0: Dictionary = p["aj"]
			for k in ACT_KEYS:
				aj0[k] = 0.0
			p["aj0"] = true
		return
	p["aj0"] = false
	for k in ACT_KEYS:
		_tg[k] = 0.0
	var o: float = p["ph"]
	if st == "act":
		var act: String = p["act"]
		p["gt"] = float(p["gt"]) - dt
		if float(p["gt"]) <= 0.0:
			var pool: Array = GESTURES.get(act, GESTURES["linger"])
			if act == "chat":
				var k: int = p["slot"]
				var rank: int = slots[k]["rank"] if k >= 0 else 0
				var spot: int = slots[k]["spot"] if k >= 0 else 0
				pool = GESTURES["speak"] if int((_clock + spot * 1.37) / 3.4) % 3 == rank else GESTURES["listen"]
			var r: RandomNumberGenerator = p["r"]
			p["g"] = pool[r.randi() % pool.size()]
			p["gt"] = r.randf_range(1.6, 4.2) if act != "chat" else 3.4 - fposmod(_clock + float(slots[p["slot"]]["spot"] if p["slot"] >= 0 else 0) * 1.37, 3.4) + 0.05
		_gesture(p["g"], o)
		var k2: int = p["slot"]
		if k2 >= 0:
			_tg["Head"] += float(slots[k2]["look"])
		if act == "browse":
			_tg["Head"] += 0.15
	if p["pose"] == "stand" or st != "act":   # weight shift: the unloaded knee bends, the torso rolls
		var ws := sin(_clock * (0.7 + 0.15 * sin(o)) + o)
		_tg["Shin_L"] += 0.11 * maxf(0.0, ws)
		_tg["Shin_R"] += 0.11 * maxf(0.0, -ws)
		_tg["Thigh_L"] += -0.05 * maxf(0.0, ws)
		_tg["Thigh_R"] += -0.05 * maxf(0.0, -ws)
		_tg["roll"] += 0.03 * ws
		_tg["HeadYaw"] += 0.12 * sin(_clock * 0.5 + o * 1.7)
	var a := 1.0 - exp(-dt * 5.0)
	var aj: Dictionary = p["aj"]
	var still := 1.0 - float(p["walk"])
	for k in ACT_KEYS:
		var v: float = lerpf(aj[k], _tg[k], a)
		aj[k] = v
		J[k] = float(J[k]) + v * still
	# seated or crouched (blended with the root lowering in _draw)
	var lv := smoothstep(0.0, 1.0, float(p["lowv"]))
	if lv > 0.0:
		var seated: bool = p["pose"] == "sit"
		var th := -1.42 if seated else -1.2
		var sh := 1.47 if seated else 1.95
		J["Thigh_L"] = lerpf(J["Thigh_L"], th, lv)
		J["Thigh_R"] = lerpf(J["Thigh_R"], th, lv)
		J["Shin_L"] = lerpf(J["Shin_L"], sh, lv)
		J["Shin_R"] = lerpf(J["Shin_R"], sh, lv)
		J["lean"] = J["lean"] + (-0.06 if seated else 0.42) * lv
	# carrying a crate: both arms forward round it, no swing
	if cv > 0.0:
		J["UpperArm_L"] = lerpf(J["UpperArm_L"], -0.55, cv)
		J["UpperArm_R"] = lerpf(J["UpperArm_R"], -0.55, cv)
		J["Forearm_L"] = lerpf(J["Forearm_L"], 1.2, cv)
		J["Forearm_R"] = lerpf(J["Forearm_R"], 1.2, cv)
		J["ArmIn_L"] = lerpf(J["ArmIn_L"], 0.22, cv)
		J["ArmIn_R"] = lerpf(J["ArmIn_R"], 0.22, cv)

func _draw(i: int, p: Dictionary, walk_to: float, dt: float = 0.0) -> void:
	var t: String = p["type"]
	p["walk"] = move_toward(float(p["walk"]), walk_to, dt * 4.0)
	var r: Dictionary = _rig.get(t, {})
	var J: Dictionary = p["joints"]
	pose(p["phase"], p["walk"], float(r.get("swing", 0.4)), J)
	var errands := p.has("aj")
	if errands:
		_act_joints(i, p, J, dt)
	# the models face +Z, so the walking heading is the yaw itself (v3.2 §5.2: no extra half turn)
	var basis := Basis(Vector3.UP, p["yaw"])
	# tails swish with the stride, and slowly while standing (animal-folk)
	p["tail"] = sin(p["phase"] * 0.5) * 0.45 if walk_to >= 1.0 else sin(_clock * 1.9 + i) * 0.24
	if r.is_empty():
		p["xf"] = Transform3D(basis, p["pos"])
		return
	# legs in model space; then lower the body so the lowest heel or toe rests on the ground
	var thigh_l := Transform3D(Basis(Vector3.RIGHT, J["Thigh_L"]), r["hip_L"])
	var thigh_r := Transform3D(Basis(Vector3.RIGHT, J["Thigh_R"]), r["hip_R"])
	var shin_l := thigh_l * Transform3D(Basis(Vector3.RIGHT, J["Shin_L"]), r["knee_L"])
	var shin_r := thigh_r * Transform3D(Basis(Vector3.RIGHT, J["Shin_R"]), r["knee_R"])
	var fl: Array = r["foot_L"]
	var fr: Array = r["foot_R"]
	var yl := minf((shin_l * (fl[0] as Vector3)).y, (shin_l * (fl[1] as Vector3)).y)
	var yr := minf((shin_r * (fr[0] as Vector3)).y, (shin_r * (fr[1] as Vector3)).y)
	var lift := -minf(yl, yr)
	if errands and p["lowv"] > 0.0 and p["slot"] >= 0 and slots[p["slot"]].has("seat"):
		# seated: the thighs rest on the seat (short legs dangle, long ones keep the feet down)
		var sl: Dictionary = slots[p["slot"]]
		var seat_lift: float = float(sl["seat_y"]) - float(p["pos"].y) + float(r["thigh_r"]) - (r["hip_L"] as Vector3).y
		lift = maxf(lift, lerpf(lift, seat_lift, smoothstep(0.6, 1.0, p["lowv"])))
	p["feet"] = Vector2(yl + lift, yr + lift)
	var root := Transform3D(basis, p["pos"] + Vector3(0, lift, 0))
	p["xf"] = root
	var body := Transform3D(Basis(Vector3.UP, J["twist"]) * Basis(Vector3.RIGHT, J["lean"]) * Basis(Vector3.BACK, J["roll"]), r["pelvis"])
	if _contact:
		_contact_put(i, p, root, root * (shin_l * (((fl[0] as Vector3) + (fl[1] as Vector3)) * 0.5)),
			root * (shin_r * (((fr[0] as Vector3) + (fr[1] as Vector3)) * 0.5)))
	if int(p["skin"]) >= 0:
		_pose_skin(i, p, J, r, root, body, thigh_l, thigh_r, errands, dt)
		_carry(i, p, root * body, r)
		return
	var lod: int = p["lod"]
	if lod < 0 or not _sets.has(t) or int(p["mi"]) < 0:
		return
	var mm: Dictionary = _sets[t][lod]
	var k: int = p["mi"]
	_put(mm, "Body", k, root * body)
	_put(mm, "Thigh_L", k, root * thigh_l)
	_put(mm, "Thigh_R", k, root * thigh_r)
	_put(mm, "Shin_L", k, root * shin_l)
	_put(mm, "Shin_R", k, root * shin_r)
	var look: float = J["HeadYaw"] if errands else sin(_clock * 0.5 + i * 1.7) * 0.35 * (1.0 - float(p["walk"]))   # standing: looks around
	_put(mm, "Head", k, root * body * Transform3D(Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, J["Head"]), r["neck"]))
	var rb := root * body
	var up_l := rb * Transform3D(_arm(J["UpperArm_L"], J["Spread_L"], -float(J["ArmIn_L"])), r["shoulder_L"])
	var up_r := rb * Transform3D(_arm(J["UpperArm_R"], -float(J["Spread_R"]), J["ArmIn_R"]), r["shoulder_R"])
	_put(mm, "UpperArm_L", k, up_l)
	_put(mm, "UpperArm_R", k, up_r)
	_put(mm, "Forearm_L", k, up_l * Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_L"])), r["elbow_L"]))
	_put(mm, "Forearm_R", k, up_r * Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_R"])), r["elbow_R"]))
	if mm.has("Tail"):
		_put(mm, "Tail", k, root * body * Transform3D(Basis(Vector3.UP, p["tail"]), r["tail"]))
	_carry(i, p, rb, r)

func _carry(i: int, p: Dictionary, rb: Transform3D, r: Dictionary) -> void:
	if _carry_mm and float(p.get("cv", 0.0)) > 0.0:
		var s: float = p["cv"]
		_carry_mm.set_instance_transform(i, rb * Transform3D(Basis().scaled(Vector3.ONE * s), r["crate"]))
		p["crate_shown"] = true
	elif p.get("crate_shown", false):
		_carry_mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO))
		p["crate_shown"] = false

## Bone order of a skinned entry (indices cached per entry).
const BONES := ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R", "Tail",
	"Chest", "Eye_L", "Eye_R", "Lid_L", "Lid_R", "Foot_L", "Foot_R", "Coat", "Tail_1", "Tail_2", "Hair", "Ear_L", "Ear_R"]

## The parts' pose on the bones of person i's skinned body (local poses: the same factors as the
## MultiMesh transforms, so with no secondary motion both draw the very same pose), plus the
## secondary motion scaled by f (ramp in / out and the fade toward SKIN_NEAR).
func _pose_skin(i: int, p: Dictionary, J: Dictionary, r: Dictionary, root: Transform3D, body: Transform3D, thigh_l: Transform3D,
		thigh_r: Transform3D, errands: bool, dt: float) -> void:
	var e: Dictionary = p["entry"]
	if not e.has("ix"):
		var ix := PackedInt32Array()
		var ro := []
		for nm in BONES:
			ix.append(int(e["b"].get(nm, -1)))
			ro.append(e["rest"].get(nm, Vector3.ZERO))
		e["ix"] = ix
		e["ro"] = ro
	var ix: PackedInt32Array = e["ix"]
	var ro: Array = e["ro"]
	var sk: Skeleton3D = e["skel"]
	(e["node"] as Node3D).transform = root
	p["sk"] = move_toward(float(p["sk"]), 0.0 if p.get("leave", false) else 1.0, dt * SKIN_RAMP)
	var f: float = float(p["sk"]) * (1.0 - smoothstep(SKIN_FADE, SKIN_NEAR, float(p.get("cam", 0.0))))
	var walk: float = p["walk"]
	var ph: float = p["phase"]
	var c := _clock + float(p["blink"])
	# hips sway against the shoulders while walking; the gaze turns the head
	var bb := body
	if f > 0.0:
		bb = Transform3D(body.basis * Basis(Vector3.BACK, 0.045 * sin(ph) * walk * f), body.origin + Vector3(0, -0.012 * absf(cos(ph)) * walk * f, 0))
	sk.set_bone_pose(ix[0], bb)
	var look: float = J["HeadYaw"] if errands else sin(_clock * 0.5 + i * 1.7) * 0.35 * (1.0 - walk)
	var nod: float = J["Head"]
	var eye := Vector2.ZERO
	if f > 0.0:
		var g := _gaze(i, p, root * bb, r, dt)
		var gw: float = g.z * f
		look = lerpf(look, g.x, gw * 0.75)
		nod = lerpf(nod, g.y, gw * 0.6)
		eye = Vector2(clampf(g.x - look, -0.45, 0.45), clampf(g.y - nod, -0.3, 0.3)) * gw
		# small eye movements between fixations
		var sac := floorf(c * 1.3)
		eye += Vector2(sin(sac * 12.9898) * 0.06, sin(sac * 78.233) * 0.03) * f
	sk.set_bone_pose(ix[1], Transform3D(Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, nod), r["neck"]))
	sk.set_bone_pose(ix[2], thigh_l)
	sk.set_bone_pose(ix[3], thigh_r)
	sk.set_bone_pose(ix[4], Transform3D(Basis(Vector3.RIGHT, J["Shin_L"]), r["knee_L"]))
	sk.set_bone_pose(ix[5], Transform3D(Basis(Vector3.RIGHT, J["Shin_R"]), r["knee_R"]))
	sk.set_bone_pose(ix[6], Transform3D(_arm(J["UpperArm_L"], J["Spread_L"], -float(J["ArmIn_L"])), r["shoulder_L"]))
	sk.set_bone_pose(ix[7], Transform3D(_arm(J["UpperArm_R"], -float(J["Spread_R"]), J["ArmIn_R"]), r["shoulder_R"]))
	sk.set_bone_pose(ix[8], Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_L"])), r["elbow_L"]))
	sk.set_bone_pose(ix[9], Transform3D(Basis(Vector3.RIGHT, -float(J["Forearm_R"])), r["elbow_R"]))
	if ix[10] >= 0:
		sk.set_bone_pose(ix[10], Transform3D(Basis(Vector3.UP, p["tail"]), r["tail"]))
	# breathing (slower standing, quicker walking) and the chest turning against the hips
	if ix[11] >= 0:
		var br := 0.5 + 0.5 * sin(c * TAU * (0.24 + 0.16 * walk))
		var s := Vector3(1.0 + 0.008 * br * f, 1.0 + 0.012 * br * f, 1.0 + 0.03 * br * f)
		sk.set_bone_pose(ix[11], Transform3D(Basis(Vector3.UP, -1.6 * float(J["twist"]) * f).scaled(s), ro[11]))
	# eyes and blinks (the upper lids follow the gaze down)
	var bt := fposmod(c, 2.6 + 0.7 * float(p["blink"]))
	var blink := 0.0
	if bt < 0.07:
		blink = bt / 0.07
	elif bt < 0.2:
		blink = 1.0 - (bt - 0.07) / 0.13
	for k in 2:
		if ix[12 + k] >= 0:
			sk.set_bone_pose(ix[12 + k], Transform3D(Basis(Vector3.UP, eye.x) * Basis(Vector3.RIGHT, eye.y), ro[12 + k]))
		if ix[14 + k] >= 0:
			sk.set_bone_pose(ix[14 + k], Transform3D(Basis(Vector3.RIGHT, (blink * 1.05 + maxf(eye.y, 0.0) * 0.5) * f), ro[14 + k]))
	# heel to toe: the feet stay level on the ground and roll over heel and toe with the stride
	for k in 2:
		if ix[16 + k] >= 0:
			var leg: float = float(J["Thigh_L" if k == 0 else "Thigh_R"]) + float(J["Shin_L" if k == 0 else "Shin_R"])
			var g2 := clampf(leg, -0.3, 0.38) * 0.6 * walk
			sk.set_bone_pose(ix[16 + k], Transform3D(Basis(Vector3.RIGHT, (g2 - leg) * f), ro[16 + k]))
	# a long coat swings behind the stride; tails, ponytails and ears follow with a lag
	if ix[18] >= 0:
		sk.set_bone_pose(ix[18], Transform3D(Basis(Vector3.RIGHT, (0.06 * sin(ph - 1.1) * walk + 0.02 * sin(c * 1.1)) * f), ro[18]))
	for k in 2:
		if ix[19 + k] >= 0:
			var lag := float(k + 1) * 0.8
			var a := (0.26 + 0.1 * walk) * sin(c * 2.1 + i - lag) * f
			sk.set_bone_pose(ix[19 + k], Transform3D(Basis(Vector3.UP, a) * Basis(Vector3.RIGHT, 0.08 * sin(c * 1.7 - lag) * f), ro[19 + k]))
	if ix[21] >= 0:
		sk.set_bone_pose(ix[21], Transform3D(Basis(Vector3.RIGHT, (0.14 * sin(ph * 2.0 - 0.9) * walk + 0.04 * sin(c * 1.3)) * f)
			* Basis(Vector3.BACK, 0.06 * sin(c * 0.9 + i) * f), ro[21]))
	for k in 2:
		if ix[22 + k] >= 0:
			var tw := fposmod(c * 0.7 + float(k) * 1.3, 5.0)
			var twitch := (sin(tw / 0.35 * PI) if tw < 0.35 else 0.0) * 0.3
			sk.set_bone_pose(ix[22 + k], Transform3D(Basis(Vector3.BACK, (twitch + 0.05 * sin(c * 1.2 + k)) * (1.0 if k == 0 else -1.0) * f), ro[22 + k]))

## Where person i looks: (yaw, pitch relative to the body, weight). A player close in front wins,
## then the talk partner, then what the errand is about (the stall, the sign, the pad).
func _gaze(i: int, p: Dictionary, body_g: Transform3D, r: Dictionary, dt: float) -> Vector3:
	var target := Vector3.ZERO
	var w := 0.0
	var head := body_g * (r["neck"] as Vector3) + Vector3(0, 0.1, 0)
	var pl := Vector3(_player2d.x, 0.0, _player2d.y)
	if player and is_instance_valid(player):
		pl = player.global_position + Vector3(0, Player.EYE_HEIGHT, 0)   # (its origin is the middle of the body)
	var to_pl := pl - head
	if to_pl.length() < 5.0 and to_pl.normalized().dot(body_g.basis.z) > -0.1:
		target = pl
		w = 0.9
	elif p.get("act", "") == "chat":
		p["gt2"] = float(p.get("gt2", 0.0)) - dt
		if float(p["gt2"]) <= 0.0:
			p["gt2"] = 1.5
			p["mate"] = -1
			var sp: int = p.get("spot", -1)
			if int(p.get("slot", -1)) >= 0:
				sp = slots[p["slot"]]["spot"]
			for j in people.size():
				var q: Dictionary = people[j]
				if j != i and q.get("act", "") == "chat" and int(q.get("slot", -1)) >= 0 and slots[q["slot"]]["spot"] == sp:
					p["mate"] = j
					break
		var m: int = p.get("mate", -1)
		if m >= 0:
			target = (people[m]["pos"] as Vector3) + Vector3(0, 1.5, 0)
			w = 0.8
	elif p.get("state", "") == "act" and p.get("act", "") in ["browse", "haggle", "watch", "inspect"]:
		var fc: Vector2 = p["face"]
		target = Vector3(fc.x, float(p["pos"].y) + 1.1, fc.y)
		w = 0.5
	var gz: Vector2 = p["gz"]
	if w > 0.0:
		var d := body_g.affine_inverse() * target - (r["neck"] as Vector3)
		var want := Vector2(clampf(atan2(d.x, d.z), -1.1, 1.1), clampf(-atan2(d.y, Vector2(d.x, d.z).length()), -0.45, 0.45))
		gz = gz.lerp(want, clampf(dt * 4.0, 0.0, 1.0))
	p["gz"] = gz
	p["gw"] = move_toward(float(p.get("gw", 0.0)), w, dt * 2.0)
	return Vector3(gz.x, gz.y, p["gw"])

## Shoulder rotation: twist about the arm (in: + turns the elbow's bend toward the body for the
## left arm), swing forward / back, then spread sideways (+ outward for the left arm).
static func _arm(swing: float, spread: float, twist: float) -> Basis:
	var b := Basis(Vector3.RIGHT, swing)
	if spread != 0.0:
		b = Basis(Vector3.BACK, spread) * b
	if twist != 0.0:
		b = b * Basis(Vector3.UP, twist)
	return b

func _put(mm: Dictionary, part: String, k: int, xf: Transform3D) -> void:
	if mm.has(part):
		(mm[part] as MultiMesh).set_instance_transform(k, xf)

## Counts per state and activity (debugging and tests).
func stats() -> Dictionary:
	var out := {}
	for p in people:
		var key: String = "%s:%s" % [p.get("state", "loop"), p.get("act", "")]
		out[key] = int(out.get(key, 0)) + 1
	return out
