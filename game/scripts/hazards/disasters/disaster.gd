class_name Disaster
extends Node3D
## Base of the v4 natural disasters (spec §4). A hazard event with a "disaster" field
## (data/hazards.gd) gets one of these from HazardDirector: it follows the event's phases
## (IDLE -> WARNING with the science precursors -> ACTIVE -> COOLDOWN), draws its effects,
## and reports damage, view shake, sky visibility, HUD lines and ground changes back to the
## director. Each kind works on any planet from its data fields alone (the Lyra worlds append
## their own entries): eruption, quake, tsunami, meteor.

const SCRIPTS := {"eruption": "res://scripts/hazards/disasters/eruption.gd", "quake": "res://scripts/hazards/disasters/quake.gd",
	"tsunami": "res://scripts/hazards/disasters/tsunami.gd", "meteor": "res://scripts/hazards/disasters/meteor.gd"}
## Where you are safe (spec §4 대피). ctx keys: cave, pod, ruin (shelters), h (m above the sea as
## baked), high (well above the lava's reach), in_lava_path, steep_above (a cliff or loose slope
## above you), near_cave_mouth, in_strike (inside an impact's reach: its marker and shockwave),
## flood_h. Each module builds its ctx with shelter_ctx() and decides with safe() (v4.1): the HUD
## line and the damage it spares come from the same rule.
const SHELTER := {
	"eruption": "용암류 경로 밖 고지대·동굴·탐사정",
	"quake": "탁 트인 평지 (절벽·바위 아래와 동굴 입구는 피하기)",
	"tsunami": "높은 곳 (해발 표시 이상)",
	"meteor": "충돌 예상 원 밖 · 동굴·탐사정",
}

var def: Dictionary = {}
var kind := ""
var director: Node = null
var world: Node = null
var phase := HazardEvent.IDLE
var t := 0.0           # seconds since the phase began
var low := false       # phone quality: fewer particles and boulders, simpler looks
## What this disaster does to the explorer's walk now (m/s; 1 = nothing), set by tick(): the director
## hands both over once a physics step (v4.8: from a drawn frame they came more or less often than the
## explorer's own step used them up).
var push_now := Vector3.ZERO
var slow_now := 1.0

static func make(d: Dictionary) -> Disaster:
	var path: String = SCRIPTS.get(d.get("disaster", ""), "")
	if path == "":
		return null
	var n: Disaster = load(path).new()
	n.def = d
	n.kind = d["disaster"]
	n.name = "Disaster_" + String(d["id"])
	return n

## Safe from this kind of disaster in situation ctx?
static func safe(k: String, ctx: Dictionary) -> bool:
	var shelter: bool = ctx.get("cave", false) or ctx.get("pod", false) or ctx.get("ruin", false)
	match k:
		"eruption":
			return not ctx.get("in_lava_path", false) and (shelter or ctx.get("high", false))
		"quake":
			return ctx.get("landing", false) or (not ctx.get("steep_above", false) and not ctx.get("near_cave_mouth", false))
		"tsunami":
			return float(ctx.get("h", 0.0)) > float(ctx.get("flood_h", 0.0))
		"meteor":
			return shelter or not ctx.get("in_strike", false)
	return true

func setup(d: Node, w: Node) -> void:
	director = d
	world = w
	low = GameState.quality == "low"
	_build()

## Builds the looks once the world is known (override).
func _build() -> void:
	pass

func on_state(s: int) -> void:
	phase = s
	t = 0.0
	if s == HazardEvent.WARNING and world != null and not GameState.seen_notes.has("met_disaster:" + kind):
		GameState.seen_notes["met_disaster:" + kind] = true   # the first disaster of a kind: its lens quiz
		GameState.queue_quiz("disaster:" + kind)

func tick(dt: float, _pl: Player, _sheltered: bool) -> void:
	t += dt
	push_now = Vector3.ZERO
	slow_now = 1.0

func event() -> HazardEvent:
	return director.event(def["id"]) if director != null else null

## Per-second effects at pos for HazardDirector.exposure(): suit, o2, visibility, causes.
func exposure(_pos: Vector3, _sheltered: bool) -> Dictionary:
	return {}

func shake() -> float:
	return 0.0

## Where the explorer stands, as safe() reads it: the shelters every kind shares (a cave; the pod's
## shield or another cover the world knows, as "pod"), and each module adds its own keys. at: a
## point the module asks about (a meteor's impact), else null.
func shelter_ctx(pl: Node3D, _at = null) -> Dictionary:
	var ctx := {"cave": false, "pod": false, "ruin": false}
	if world == null:
		return ctx
	ctx["cave"] = world.has_method("in_cave") and world.in_cave()
	if pl != null and world.has_method("player_shelter_at"):
		ctx["pod"] = world.player_shelter_at(pl.global_position)
	return ctx

func status_lines() -> Array:
	return []

## The most urgent lines (a countdown to the danger, like the quake's P–S gap): the hazard panel
## puts them before everything else, so an early warning or another hazard never pushes them off.
func countdown_lines() -> Array:
	return []

## Overrides the warning banner text (default: the data's warn_text).
func warn_text(base: String) -> String:
	return base

func surface_override(_pos: Vector3) -> String:
	return ""

## Meteor strikes: move a new impact point / dress the falling body (override).
func place_strike(p: Vector2) -> Vector2:
	return p

func dress_strike(_s: Dictionary) -> void:
	pass

func on_impact(_s: Dictionary, _ppos: Vector3, _sheltered: bool) -> void:
	pass

# ------------------------------------------------------------------ helpers
func layout() -> Dictionary:
	return world.get("layout") if world != null and world.get("layout") != null else {}

func hf():
	return world.get("hf") if world != null else null

func ground(p: Vector2) -> float:
	var f = hf()
	return f.height_at(p.x, p.y) if f != null else 0.0

## The sea level the planet was baked with (tsunamis move the live one).
func base_sea() -> float:
	if world != null and world.get("base_water_level") != null:
		return float(world.base_water_level)
	var f = hf()
	return f.water_level if f != null else 0.0

func pod_xz() -> Vector2:
	if world != null and world.has_method("pod_position") and world.pod_position() != Vector3.ZERO:
		var p: Vector3 = world.pod_position()
		return Vector2(p.x, p.z)
	return Layout.v2(layout().get("landing", [0, 0]))

func cave_xz():
	var c: Dictionary = layout().get("cave", {})
	return Layout.v2(c["entrance"]) if c.has("entrance") else null

static var _soft: Texture2D = null

## A soft round puff (radial gradient) so smoke and ash read as blobs, not squares.
static func soft_texture() -> Texture2D:
	if _soft == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 64
		t.height = 64
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(0.5, 0.0)
		_soft = t
	return _soft

## Billboard particles (smoke, ash, debris). amount is cut on phones.
func particles(amount: int, lifetime: float, col: Color, size_min: float, size_max: float, unshaded: bool = true) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = maxi(4, amount / 3 if low else amount)
	p.lifetime = lifetime
	p.scale_amount_min = size_min
	p.scale_amount_max = size_max
	p.direction = Vector3.UP
	p.spread = 20.0
	p.gravity = Vector3.ZERO
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if unshaded else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true   # without it the Compatibility renderer draws every puff 1 m wide
	m.vertex_color_use_as_albedo = true
	m.albedo_color = col
	m.albedo_texture = soft_texture()
	q.material = m
	p.mesh = q
	p.emitting = false
	p.local_coords = true
	# particles left behind in world space (trails, ash) are drawn from an identity transform:
	# a wide cull margin keeps them from being culled by the emitter's own bounds
	p.extra_cull_margin = 4000.0
	return p

## A flat decal-like ring or disc lying on the terrain (craters, cracks use boxes).
static func flat_mat(col: Color, emissive: Color = Color.BLACK) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.95
	if emissive != Color.BLACK:
		m.emission_enabled = true
		m.emission = emissive
	return m

func note_once(note_id: String, key: String = "") -> void:
	if director != null and director.has_method("note_once"):
		director.note_once(note_id, key)
