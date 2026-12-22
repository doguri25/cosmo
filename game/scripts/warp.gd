extends Node3D
## Warp sequence (spec v4.1 §6, v3.2 §4.1). The exploration cruiser Arcadia (an original model,
## tools/blender/gen_v41_ship.py -> assets/models/ship/arcadia.glb) goes through three phases:
##   charge  — the warp-coil rings light up from the tail to the nose, the main engines spool up,
##             electric arcs crawl over the hull, particles stream into the drive and a shimmering warp
##             bubble forms; nav lights blink
##   jump    — a blinding flash, an expanding shockwave ring and a lens flare, then the star-streak
##             tunnel (warp_tunnel.gdshader: parallax layers, nebula clouds, blue shift, colour
##             fringes) whose light washes over the hull, engine trails
##   arrival — an exit flash with the streaks thrown outward, retro thrusters firing as the ship
##             brakes over the destination (clouds, scattering rim, day / night terminator, sun flare)
## v4.4: the camera is fixed for the whole trip — one chase view behind the ship (CHASE_POS looking
## at CHASE_LOOK), no swing, orbit or roll; only the field of view widens with the speed and a light
## shake runs through the lens (h/v offset, not the view direction).
## v4 §7: a trip to another region of the same planet is a short flight with the same ship at low
## intensity (a few coils, no arcs or bubble; the planet below all the way). Low quality: fewer
## particles, no arcs, bubble, engine trails or hull light overlay.
## UI in the HUD style: route card, destination card, phase plate and a segmented bar.
## Enter, Space or a tap skips to the arrival; another press lands at once. The planet loads
## exactly once (tree metas next_planet / next_region / spawn_at, then world.tscn).

const Planets = preload("res://data/planets.gd")
const Items = preload("res://data/items.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")
const TUNNEL := preload("res://shaders/warp_tunnel.gdshader")
const SH_BUBBLE := preload("res://shaders/warp_bubble.gdshader")
const SH_ARC := preload("res://shaders/warp_arc.gdshader")
const SH_TRAIL := preload("res://shaders/warp_trail.gdshader")
const SH_EXHAUST := preload("res://shaders/warp_exhaust.gdshader")
const SH_SHOCK := preload("res://shaders/warp_shock.gdshader")
const SH_PLANET := preload("res://shaders/warp_planet.gdshader")
const Globes = preload("res://data/globes.gd")   # v4.2 §5b: the worlds' globe maps
const SH_ATMO := preload("res://shaders/warp_atmo.gdshader")
const SH_SKY := preload("res://shaders/warp_sky.gdshader")
const SH_HULL := preload("res://shaders/warp_hull.gdshader")
const SHIP_PATH := "res://assets/models/ship/arcadia.glb"
const ANCHORS_PATH := "res://assets/models/ship/arcadia_anchors.json"
const SKIP_ARRIVAL := 0.6      # arrival seconds left after a skip
const INPUT_GRACE := 0.15      # presses this early belong to the button that started the warp
const PRESS_GAP := 0.3         # a tap also sends a mouse click: one press per 0.3 s
const TUBE_LEN := 640.0
const TUBE_R := 28.0
const COIL_COL := Color(0.35, 0.85, 1.0)
const ARC_COL := Color(0.45, 0.62, 1.0)
const ARC_COUNT := 9
const SUN_CHARGE := Vector3(-0.62, 0.40, -0.42)     # toward the departure sun (normalised in use)
const SUN_ORIGIN := Vector3(-0.30, 0.45, -0.84)     # lights the departure world from ahead: a terminator in the side view
const SUN_ARRIVE := Vector3(-0.42, 0.28, -0.86)     # toward the destination's sun, just above its horizon
const CHASE_POS := Vector3(0, 5.6, 27.0)
const CHASE_LOOK := Vector3(0, 1.2, -14.0)
const PLANET_HERO := Vector3(-154, -336, -525)      # destination centre in the hero shot (lower right)
const PLANET_HERO_R := 300.0
const PLANET_ORIGIN := Vector3(1000, -900, 250)     # departure world, its horizon under the side view
const PLANET_ORIGIN_R := 640.0
const PLANET_LOW := Vector3(0, -1590, -420)         # short flight: the planet below, a horizon
const PLANET_LOW_R := 1500.0
const SUN_LOW := Vector3(-0.25, 0.62, -0.74)        # short flight: a high sun over the planet
const PHASES := {
	"charge": ["PHASE 1 / 3 · CHARGE", "워프 드라이브 충전"],
	"jump": ["PHASE 2 / 3 · JUMP", "초광속 도약"],
	"arrival": ["PHASE 3 / 3 · ARRIVAL", "%s 궤도 진입"],
}
const PHASES_SHORT := {
	"charge": ["PHASE 1 / 3 · LIFT-OFF", "탐사정 이륙"],
	"jump": ["PHASE 2 / 3 · FLIGHT", "저궤도 비행"],
	"arrival": ["PHASE 3 / 3 · LANDING", "%s 착륙"],
}

var target := "aether"
var origin := ""
var target_region := "main"    # v4 §7 (tree meta warp_region)
var origin_region := "main"
var short := false             # another region of the same planet: a short flight
var change_scene := true       # tests keep the warp scene
var loads := 0                 # scene changes requested (must end at 1)
var low := false
var ui: CanvasLayer
var phase_label: Label
var _bottom_row: BoxContainer
var _bottom_gap: Control
var _skip_b: Button
var _info_extra: Array = []   # destination facts hidden on an upright phone (gravity, air, breathing, gear)
var phase_kicker: Label
var remaining_label: Label
var progress_bar: SegmentBar
# v4.1 effects (tests read these)
var coils: Array = []          # CoilRing_* MeshInstance3D, rear -> front
var arcs: MeshInstance3D = null       # electric arcs: high quality, full warp only
var bubble: MeshInstance3D = null     # warp bubble: high quality, full warp only
var trails: Array = []         # engine trail ribbons: high quality, full warp only
var shock_count := 0           # shockwaves fired (one at the jump)
var retro := 0.0               # retro-thruster power 0..1 (arrival)
var _p: Dictionary
var _t := 0.0
var _dur := 4.0
var _charge := 1.0
var _arrive := 1.2
var _done := false
var _phase := ""
var _last_press := -10.0
var _scroll := 0.0
var _shake := 0.0
var _remain_shown := -1
var _rng := RandomNumberGenerator.new()
var _cam: Camera3D
var _rig: Node3D               # moves the ship and everything attached to it
var _ship: Node3D
var _tex_cache := {}            # soft sprite textures by colour pair, shared within the scene
var _parts := {}
var _tint: Color
var _tint2: Color
var _tunnel: MeshInstance3D
var _tunnel_mat: ShaderMaterial
var _end_glow: MeshInstance3D
var _sky_mat: ShaderMaterial
var _sky: MeshInstance3D
var _sun: DirectionalLight3D
var _fill: DirectionalLight3D
var _sun_sprite: MeshInstance3D
var _dest: Dictionary = {}
var _orig: Dictionary = {}
var _hull_fx: ShaderMaterial
var _coil_mats: Array = []
var _coil_energy: Array = []
var _coil_sprites: Array = []  # [sprite, material, ring index]
var _engines: Array = []       # {mat, plume, plume_mat, core, core_mat, sprite, sprite_mat}
var _engine_light: OmniLight3D
var _nav: Array = []           # {mat, sprite, sprite_mat, kind, col, phase}
var _thrusters: Array = []     # {mat, plume, plume_mat, puff}
var _bubble_mat: ShaderMaterial
var _arc_mesh: ImmediateMesh
var _arc_light: OmniLight3D
var _arcs: Array = []          # {a, b, pts, fork, glow}
var _arc_next := 0.0
var _anchors := PackedVector3Array()
var _anchor_n := PackedVector3Array()
var _anchor_next: Array = []
var _intake: CPUParticles3D
var _shock: Array = []         # [mesh, material] x 2
var _burst: MeshInstance3D
var _burst_mat: StandardMaterial3D
var _shock_t := -10.0
var _exit_t := -10.0
var _wash: Array = []
var _flare: FlareLayer
var _flash: ColorRect
var _top: BoxContainer
var _route_card: PanelContainer
var _info_card: PanelContainer
var _spacer: Control
var _bottom: VBoxContainer

func _ready() -> void:
	if warm_only:
		_ready_warm()
		return
	target = get_tree().get_meta("warp_target", "aether")
	target_region = get_tree().get_meta("warp_region", "main")
	if not Regions.has_region(target, target_region):
		target_region = "main"
	origin = GameState.current_planet
	origin_region = GameState.current_region
	short = Travel.is_short(target)
	low = GameState.quality == "low"
	WebHooks.mark("warp", target)
	RenderBudget.apply_base(get_viewport(), GameState.quality)   # v4.3: the device's 3D scale and MSAA
	_p = Regions.planet_view(target, target_region)
	_dur = Travel.trip_time(get_tree(), short)   # v4.7 B3: as the drive gave it before this warp wore it
	_charge = minf(1.0, _dur * 0.3)
	_arrive = _dur * 0.3
	if SceneCover.is_up(get_tree()):   # v4.5 §1: a warp from the world (Travel.go covered the screen)
		_prepare()
		return
	Audio.stop_all()
	Audio.warp_sequence(_dur, _charge, _dur - _arrive)   # sounds on this screen's own phase times
	_build_scene()
	_build_ui()
	_first_layout()
	_slide_cards()
	advance(0.0)

func _first_layout() -> void:
	get_viewport().size_changed.connect(func(): _layout(get_viewport().get_visible_rect().size))
	_layout(get_viewport().get_visible_rect().size)

func _slide_cards() -> void:
	UIStyle.slide_in(_route_card, 0.05)
	UIStyle.slide_in(_info_card, 0.12, Vector2(48, 0))
	UIStyle.slide_in(_bottom, 0.2, Vector2(0, 40))

# ------------------------------------------------------------------ v4.5 §1: built behind the cover
const PREP_PER_FRAME := 16     # warm-up proxies drawn per frame behind the cover (a light state's in one at low)
var preparing := false         # building behind the cover: the trip's clock, input and sounds wait
var prep_log: Array = []       # {step, frame, covered, t} per build step (tests)

## A warp from the world: the cover Travel.go raised is up. The scene is built a part a frame behind it
## (the ship model's load, the tunnel, the effects: each frame draws what the part shows, so its shaders
## compile under the cover), then the trip's first frame is drawn once, and the draws it shows only
## later (the jump's flash and tunnel, the arrival's planet and thrusters) are drawn as proxies — unless
## this session has warmed the warp already (WarmupIdle, WarmupPre). Then the cover lifts and the trip
## starts: its clock, its sounds, its cards. Nothing stalls while the trip is on screen.
func _prepare() -> void:
	preparing = true
	set_process(false)
	set_process_unhandled_input(false)
	Audio.stop_all()
	var steps: Array = [_build_base]
	steps.append_array(_parts_builders())
	steps.append_array([_build_ui, _first_layout])
	for step in steps:
		_prep_log(str((step as Callable).get_method()))
		(step as Callable).call()
		await get_tree().process_frame
		if not is_inside_tree():
			return
	advance(0.0)   # the trip's first frame, drawn once under the cover
	_prep_log("first_frame")
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await _warm_later_draws()
	if not is_inside_tree():
		return
	preparing = false
	set_process(true)
	set_process_unhandled_input(true)
	Audio.warp_sequence(_dur, _charge, _dur - _arrive)
	SceneCover.lift(get_tree())
	_slide_cards()

func _prep_log(step: String) -> void:
	var c := SceneCover.of(get_tree())
	prep_log.append({"step": step, "frame": Engine.get_process_frames(), "t": _t,
		"covered": c != null and c.is_covered and c.alpha() >= 1.0})

## The warp's draws (Warmup.warp_draws), each in the light states it is not warmed in, a few a frame on a
## stage far above the scene (its camera sees only the proxies), as WarmupIdle does in a hidden viewport.
func _warm_later_draws() -> void:
	var ctx := "warp:" + str(GameState.quality)
	if Warmup.is_drawn(ctx):
		return
	_warm_lights()
	var draws := Warmup.warp_draws(self, Warmup.draws(self, ctx), low)
	var screen_fx := Warmup.canvas_rig(self, SceneCover.LAYER)   # (hidden screen effects, under the cover)
	var stage := Warmup.stage(self, Vector3.ZERO)
	(stage.get_node("WarmCam") as Camera3D).current = true
	# the warp's effects take base-pass light variants at both qualities (T7), in the states its lights give:
	# unlit and omni-lit (no spot light in the trip)
	for st in Warmup.states_of(Warmup.lights_under(self)):
		var todo := draws.filter(func(e): return not Warmup.drawn_in(e["sig"], st))
		var i := 0
		while i < todo.size():
			Warmup.stage_draw(stage, todo.slice(i, i + PREP_PER_FRAME), st)
			_prep_log("warm " + st)
			i += PREP_PER_FRAME
			await get_tree().process_frame
			if not is_inside_tree():
				return
	_cam.current = true
	stage.queue_free()
	if screen_fx != null:
		screen_fx.queue_free()
	Warmup.retain(self, draws)
	Warmup.mark_drawn(ctx)

# ------------------------------------------------------------------ v4.2 §8 warm-up
var warm_only := false         # built quietly in a hidden viewport (warm_host): no sound, UI or phases
var warm_quality := ""         # the quality it is warmed for ("": GameState.quality)

var _warm_parts: Array = []    # the scene's parts still to build (warm_build_step)

## The 3D scene only, for the planet the explorer stands on, held still: its environment, sun and
## camera now, the rest a part a step (warm_build_step: the ship alone is a heavy frame).
func _ready_warm() -> void:
	target = GameState.current_planet if Planets.ALL.has(GameState.current_planet) else "aether"
	origin = target
	low = (warm_quality if warm_quality != "" else GameState.quality) == "low"
	_p = Regions.planet_view(target, "main")
	_build_base()
	_warm_parts = _parts_builders()
	_done = true
	set_process(false)
	set_process_unhandled_input(false)

## Builds the next part of the scene (warm-up); false when it is all built. Its own positional
## lights do not reach the warm-up proxies (their light state is the warm lights' alone).
func warm_build_step() -> bool:
	if _warm_parts.is_empty():
		return false
	(_warm_parts.pop_front() as Callable).call()
	_warm_lights()
	return true

## The warm-up camera sees only the proxy layer, and a light it does not see is culled with the
## scene: the sun and fill light join that layer (the proxies compile the variants the warp draws
## with them); the scene's own omni and spot lights do not reach the proxies.
func _warm_lights() -> void:
	for l in find_children("*", "Light3D", true, false):
		if l.has_meta("warmup_proxy"):
			continue
		if l is DirectionalLight3D:
			(l as Light3D).layers |= Warmup.PROXY_LAYER
		else:
			Warmup.exclude_proxy_layer(l)

## Once a session: the warp scene is built in a small hidden viewport with its own environment and
## lights (they pick the shader variants), so a proxy of each of its materials can draw there and the
## first warp compiles nothing. Returns [viewport, warp, [] (its draws: Warmup.draws(warp, ctx) once
## warm_build_step() has built every part), rig (in front of the warp's camera, with the warm-up
## lights)]; the caller builds the scene a part a step, then draws the proxies a step at a time
## (WarmupIdle, WarmupPre: the viewport draws once per step, its camera sees only the proxies), keeps
## each drawn material, marks `ctx` drawn and frees the viewport. [] when already warm, or (v4.8 P) while
## the ship's pack is not here: a scene without the ship would count as warmed.
static func warm_host(parent: Node, ctx: String) -> Array:
	if Warmup.is_drawn(ctx) or not PlanetPacks.try_mount(PlanetPacks.SHIP):
		return []
	var vp := SubViewport.new()
	vp.name = "WarpWarmup"
	vp.size = Vector2i(64, 64)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	parent.add_child(vp)
	var w = Warmup.load_shared("res://scenes/warp.tscn").instantiate()   # kept: its shaders stay compiled
	w.warm_only = true
	w.warm_quality = ctx.get_slice(":", 1)
	vp.add_child(w)
	w._cam.cull_mask = Warmup.PROXY_LAYER   # it draws the proxies, not the scene (its environment and lights stay)
	w._warm_lights()
	var r := Node3D.new()
	r.name = "WarmupRig"
	r.set_meta("warmup_proxy", true)
	w._cam.add_child(r)
	Warmup.lights_for(r)
	return [vp, w, [], r]

func duration() -> float:
	return _dur

func charge_time() -> float:
	return _charge

func arrival_time() -> float:
	return _arrive

func phase() -> String:
	if _t < _charge:
		return "charge"
	if _t < _dur - _arrive:
		return "jump"
	return "arrival"

func tunnel_material() -> ShaderMaterial:
	return _tunnel_mat

## A named node of the ship model (Hull, Canopy, CoilRing_0, Engine_L, Thruster_FL, NavLight_Port ...).
func ship_part(part: String) -> Node3D:
	return _parts.get(part)

## Coil rings glowing right now.
func lit_coils() -> int:
	var n := 0
	for e in _coil_energy:
		if float(e) > 0.3:
			n += 1
	return n

func retro_on() -> bool:
	return retro > 0.1

func _process(dt: float) -> void:
	advance(minf(dt, 0.1))   # a loading hitch must not swallow the charge

## Moves the sequence on by dt seconds (tests drive it directly).
func advance(dt: float) -> void:
	if _done:
		return
	_t += dt
	var ph := phase()
	if ph != _phase:
		if ph == "jump" or (ph == "arrival" and _phase == "charge"):
			_flash.color.a = 0.85      # light-speed entry (or a skip straight to the arrival)
			_shake = 0.16
		if ph == "jump":
			_fire_shock()
		elif ph == "arrival":
			_exit_t = _t
			_flash.color.a = maxf(_flash.color.a, 0.6)   # dropping out of warp
			_shake = maxf(_shake, 0.12)
		_phase = ph
		_show_phase(ph)
	_animate(dt)
	_update_ui()
	if _t >= _dur:
		_finish()

## Enter / tap: first to the arrival, then straight down to the surface.
func skip() -> void:
	if _done:
		return
	if phase() != "arrival":
		var was := _phase
		_t = maxf(_t, _dur - minf(_arrive, SKIP_ARRIVAL))
		_flash.color.a = 0.85
		_shake = 0.12
		_phase = "arrival"
		_exit_t = _t
		_show_phase("arrival")
		Audio.warp_phase("arrive")   # the arrival sound now, not on the skipped timeline
		if was == "charge":
			_scroll += 200.0
	else:
		_finish()

func _unhandled_input(e: InputEvent) -> void:
	var press := false
	if e is InputEventKey:
		press = e.pressed and not e.echo and e.physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]
	elif e is InputEventScreenTouch:
		press = e.pressed
	elif e is InputEventMouseButton:
		press = e.pressed and e.button_index == MOUSE_BUTTON_LEFT
	if not press:
		return
	get_viewport().set_input_as_handled()
	if _t < INPUT_GRACE or _t - _last_press < PRESS_GAP:
		return
	_last_press = _t
	skip()

func _finish() -> void:
	if _done:
		return
	_done = true
	loads += 1
	var tr := get_tree()
	tr.set_meta("next_planet", target)
	tr.set_meta("next_region", target_region)
	tr.set_meta("spawn_at", "")
	if change_scene:   # (v4.5 §1: covered first; the planet's loading screen takes the cover's place)
		SceneCover.change_scene(tr, "res://scenes/world.tscn", "착륙 준비 중…")

# ------------------------------------------------------------------ 3D scene
## The environment, the sun and fill light, the camera and the rig (the parts go on the rig).
func _build_base() -> void:
	_rng.seed = 4141   # the same arcs and shake on every run (screenshots)
	var sky_col := Color(_p["weather"]["clear"]["sky_bot"])
	_tint = Color("#7DD3FC").lerp(sky_col, 0.35)
	_tint2 = Color("#A78BFA").lerp(sky_col, 0.2)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.003, 0.012)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.36, 0.42, 0.55)
	env.ambient_light_energy = 0.4
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0
	env.glow_enabled = not low
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 0.9
	env.glow_intensity = 0.9
	env.glow_strength = 1.1
	for lv in 7:
		env.set_glow_level(lv, 1.0 if lv in [1, 2, 3, 4, 5] else 0.0)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	SteadyLights.add(self, "low" if low else "high")
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.5
	_sun.shadow_enabled = not low
	_sun.directional_shadow_max_distance = 80.0
	add_child(_sun)
	_aim_light(_sun, SUN_CHARGE)
	_fill = DirectionalLight3D.new()   # cool bounce light from below (planet shine)
	_fill.light_energy = 0.35
	_fill.light_color = Color(0.5, 0.65, 0.9)
	add_child(_fill)
	_aim_light(_fill, Vector3(0.3, -1.0, 0.2))
	_cam = Camera3D.new()
	_cam.fov = 50.0
	_cam.near = 0.1
	_cam.far = 4000.0
	add_child(_cam)
	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)

## The scene's parts in build order (the warm-up builds one a step: warm_build_step).
func _parts_builders() -> Array:
	return [_build_sky, _build_ship, _build_engines, _build_tunnel, _build_planets, _build_charge_fx, _build_jump_fx, _build_overlay]

func _build_scene() -> void:
	_build_base()
	for part in _parts_builders():
		(part as Callable).call()

## The screen flare layer, and the camera at its start.
func _build_overlay() -> void:
	var fx_layer := CanvasLayer.new()
	fx_layer.layer = 4   # under the UI cards
	add_child(fx_layer)
	_flare = FlareLayer.new()
	_flare.lite = low
	fx_layer.add_child(_flare)
	_place_camera(CHASE_POS, CHASE_LOOK, 0.0)   # v4.4: the fixed chase view from the first frame

static func _aim_light(l: DirectionalLight3D, toward_light: Vector3) -> void:
	l.basis = Basis.looking_at(-toward_light.normalized(), Vector3.UP if absf(toward_light.normalized().y) < 0.99 else Vector3.FORWARD)

## A soft additive billboard (its own material, so each can glow on its own).
## The ship model. High quality keeps it for the session (Engine meta): every warp after the first
## starts without a disk load. Low quality (phones) loads it for the warp and lets it go with the
## warp scene, so its textures (VRAM-compressed, ~6.7 MB) don't stay in memory while exploring.
static func ship_scene(low_quality: bool = false) -> PackedScene:
	if low_quality:
		if Engine.has_meta("warp_ship_scene"):
			Engine.remove_meta("warp_ship_scene")
		return load(SHIP_PATH)
	if not Engine.has_meta("warp_ship_scene"):
		Engine.set_meta("warp_ship_scene", load(SHIP_PATH))
	return Engine.get_meta("warp_ship_scene")

## Lets the kept ship go (game exit), so no textures are reported leaked at shutdown.
static func release_ship() -> void:
	if Engine.has_meta("warp_ship_scene"):
		Engine.remove_meta("warp_ship_scene")

## ToolFX.sprite_material with the soft texture shared between sprites of the same colours.
func _sprite_material(inner: Color, outer: Color) -> StandardMaterial3D:
	var key := inner.to_html() + outer.to_html()
	if not _tex_cache.has(key):
		_tex_cache[key] = ToolFX.radial_texture(inner, outer)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.disable_fog = true
	m.albedo_texture = _tex_cache[key]
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m

func _sprite(inner: Color, outer: Color, size: float) -> MeshInstance3D:
	var s := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = _sprite_material(inner, outer)
	s.mesh = q
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return s

static func _sprite_mat(s: MeshInstance3D) -> StandardMaterial3D:
	return (s.mesh as QuadMesh).material

func _shader_mat(sh: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = sh
	return m

func _build_sky() -> void:
	_sky = MeshInstance3D.new()
	_sky.name = "SkyDome"
	var sm := SphereMesh.new()
	sm.radius = 2500.0
	sm.height = 5000.0
	sm.radial_segments = 32
	sm.rings = 16
	_sky_mat = _shader_mat(SH_SKY)
	_sky_mat.set_shader_parameter("detail", 0.0 if low else 1.0)
	_sky_mat.render_priority = -10
	sm.material = _sky_mat
	_sky.mesh = sm
	_sky.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sky.extra_cull_margin = 16384.0
	add_child(_sky)
	_sky_tint(Planets.ALL.get(origin, _p))
	_sun_sprite = _sprite(Color("#FFF8E8"), Color("#FFD9A0"), 300.0)
	_sun_sprite.name = "Sun"
	add_child(_sun_sprite)

func _sky_tint(view: Dictionary) -> void:
	var w: Dictionary = view.get("weather", {}).get("clear", {})
	var a := Color(w.get("sky_mid", "#3b6ea8"))
	var b := Color(w.get("sky_top", "#4c2a7a")).lerp(Color("#7c3aed"), 0.4)
	_sky_mat.set_shader_parameter("tint", a.darkened(0.2))
	_sky_mat.set_shader_parameter("tint2", b)

func _build_ship() -> void:
	_ship = ship_scene(low).instantiate()
	_ship.name = "Arcadia"
	_ship.rotation.y = PI     # the model faces +Z; the warp flies toward -Z
	_rig.add_child(_ship)
	for n in _ship.find_children("*", "MeshInstance3D", true, false):
		_parts[String(n.name)] = n
		if String(n.name) != "Hull":
			n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var hull: MeshInstance3D = _parts.get("Hull")
	if hull != null and not low:
		_hull_fx = _shader_mat(SH_HULL)
		_hull_fx.set_shader_parameter("wash_a", _tint)
		_hull_fx.set_shader_parameter("wash_b", _tint2)
		_hull_fx.set_shader_parameter("energy_color", COIL_COL)
		hull.material_overlay = _hull_fx
	var i := 0
	while _parts.has("CoilRing_%d" % i):
		var ring: MeshInstance3D = _parts["CoilRing_%d" % i]
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.05, 0.09, 0.12)
		m.metallic = 0.6
		m.roughness = 0.3
		m.emission_enabled = true
		m.emission = COIL_COL
		m.emission_energy_multiplier = 0.0
		ring.material_override = m
		coils.append(ring)
		_coil_mats.append(m)
		_coil_energy.append(0.0)
		var c := _rig.to_local(ring.global_position)
		var ab := ring.get_aabb()
		var nx := ab.end.x - ab.size.y * 0.5     # nacelle centre (the ring is as tall as wide)
		for sx in [-1.0, 1.0]:
			var s := _sprite(Color("#E0FAFF"), COIL_COL, 3.4)
			s.position = Vector3(sx * nx, c.y, c.z)
			s.visible = false
			_rig.add_child(s)
			_coil_sprites.append([s, _sprite_mat(s), i])
		i += 1
	for nm in _parts:
		if not String(nm).begins_with("NavLight_"):
			continue
		var n: MeshInstance3D = _parts[nm]
		var kind := "strobe"
		var col := Color(1.0, 0.98, 0.95)
		if String(nm).contains("Port"):
			kind = "port"
			col = Color(1.0, 0.12, 0.08)
		elif String(nm).contains("Starboard"):
			kind = "star"
			col = Color(0.15, 1.0, 0.35)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = col
		n.material_override = m
		var s := _sprite(col.lerp(Color.WHITE, 0.6), col, 1.5 if kind == "strobe" else 1.6)
		s.position = _rig.to_local(n.global_position)
		_rig.add_child(s)
		_nav.append({"mat": m, "sprite": s, "sprite_mat": _sprite_mat(s), "kind": kind, "col": col, "phase": 0.17 * _nav.size()})

func _plume(sh_col: Color, core: Color, radius_top: float, radius_tip: float, forward: bool) -> Array:
	var holder := Node3D.new()
	holder.rotation.x = PI / 2 if forward else -PI / 2   # top (the nozzle) at the holder, the cone toward -Z / +Z
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius_top
	cm.bottom_radius = radius_tip
	cm.height = 1.0
	cm.radial_segments = 14 if low else 24
	cm.rings = 1
	cm.cap_top = false
	cm.cap_bottom = false
	var m := _shader_mat(SH_EXHAUST)
	m.set_shader_parameter("color", sh_col)
	m.set_shader_parameter("core_color", core)
	cm.material = m
	mi.mesh = cm
	mi.position = Vector3(0, -0.5, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(mi)
	return [holder, m]

func _build_engines() -> void:
	for nm in ["Engine_L", "Engine_R"]:
		var e: MeshInstance3D = _parts.get(nm)
		if e == null:
			continue
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_color = Color(0.6, 0.85, 1.0)
		e.material_override = m
		var p := _rig.to_local(e.global_position) + Vector3(0, 0, 1.25)   # the nozzle exit
		var pl := _plume(Color(0.3, 0.7, 1.0), Color(0.9, 0.97, 1.0), 0.74, 0.16, false)
		pl[0].position = p
		_rig.add_child(pl[0])
		var co := _plume(Color(0.65, 0.85, 1.0), Color(1, 1, 1), 0.36, 0.04, false)
		co[0].position = p
		_rig.add_child(co[0])
		var s := _sprite(Color("#E8FBFF"), Color("#38BDF8"), 3.6)
		s.position = p + Vector3(0, 0, 0.3)
		_rig.add_child(s)
		_engines.append({"mat": m, "plume": pl[0], "plume_mat": pl[1], "core": co[0], "core_mat": co[1],
			"sprite": s, "sprite_mat": _sprite_mat(s), "pos": p})
	_engine_light = OmniLight3D.new()
	_engine_light.light_color = Color("#7dd3fc")
	_engine_light.omni_range = 9.0
	_engine_light.position = Vector3(0, 0.4, 14.0)
	_rig.add_child(_engine_light)
	for nm in _parts:
		if not String(nm).begins_with("Thruster_"):
			continue
		var n: MeshInstance3D = _parts[nm]
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_color = Color(0.1, 0.08, 0.06)
		n.material_override = m
		var p := _rig.to_local(n.global_position)
		var pl := _plume(Color(0.62, 0.72, 1.0), Color(1.0, 0.97, 0.92), 0.09, 0.8, true)
		pl[0].position = p
		pl[0].visible = false
		_rig.add_child(pl[0])
		var puff := CPUParticles3D.new()
		puff.amount = 8 if low else 24
		puff.lifetime = 0.45
		puff.emitting = false
		puff.local_coords = false
		puff.direction = Vector3(0, 0, -1)
		puff.spread = 14.0
		puff.initial_velocity_min = 9.0
		puff.initial_velocity_max = 14.0
		puff.damping_min = 9.0
		puff.damping_max = 14.0
		puff.gravity = Vector3.ZERO
		puff.scale_amount_min = 0.6
		puff.scale_amount_max = 1.2
		var grow := Curve.new()
		grow.add_point(Vector2(0.0, 0.3))
		grow.add_point(Vector2(1.0, 1.6))
		puff.scale_amount_curve = grow
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.25, 1.0])
		ramp.colors = PackedColorArray([Color(1, 1, 1, 0.9), Color(0.75, 0.82, 1.0, 0.45), Color(0.5, 0.55, 0.8, 0.0)])
		puff.color_ramp = ramp
		var q := QuadMesh.new()
		q.size = Vector2(1.2, 1.2)
		var qm := _sprite_material(Color("#F4F7FF"), Color("#A5B4FC"))
		qm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		q.material = qm
		puff.mesh = q
		puff.position = p
		_rig.add_child(puff)
		_thrusters.append({"mat": m, "plume": pl[0], "plume_mat": pl[1], "puff": puff})

func _build_tunnel() -> void:
	# light-speed tunnel: open cylinder along -Z, its far end (UV.y = 0) ahead of the ship
	_tunnel = MeshInstance3D.new()
	_tunnel.name = "WarpTunnel"
	var cm := CylinderMesh.new()
	cm.top_radius = TUBE_R
	cm.bottom_radius = TUBE_R
	cm.height = TUBE_LEN
	cm.radial_segments = 32 if low else 48
	cm.rings = 12
	cm.cap_top = false
	cm.cap_bottom = false
	_tunnel_mat = _shader_mat(TUNNEL)
	_tunnel_mat.set_shader_parameter("tube_len", TUBE_LEN)
	_tunnel_mat.set_shader_parameter("aberration", 0.0 if low else 0.07)
	_tunnel_mat.set_shader_parameter("detail", 0.0 if low else 1.0)
	_tunnel_mat.set_shader_parameter("columns", 110.0 if low else 150.0)
	_tunnel_mat.set_shader_parameter("tint", _tint)
	_tunnel_mat.set_shader_parameter("tint2", _tint2)
	_tunnel_mat.set_shader_parameter("twist", 0.05)
	cm.material = _tunnel_mat
	_tunnel.mesh = cm
	_tunnel.rotation.x = -PI / 2
	_tunnel.position = Vector3(0, 0, -TUBE_LEN * 0.5 + 40.0)
	_tunnel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_tunnel)
	_end_glow = _sprite(Color("#E0F7FF"), Color("#38E0F8").lerp(_tint, 0.4), 90.0)
	_end_glow.position = Vector3(0, 0, -TUBE_LEN + 60.0)
	add_child(_end_glow)

## A world for the warp backdrop: shader-lit body plus an additive atmosphere shell. v4.2 §5b:
## the body wears the world's Blender globe map and the shared cloud map (data/globes.gd).
func _make_planet(view: Dictionary, radius: float, seed_key: String) -> Dictionary:
	var root := Node3D.new()
	add_child(root)
	var w: Dictionary = view.get("weather", {}).get("clear", {})
	var gl := Globes.look(seed_key)
	var body := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 48 if low else 80
	sm.rings = 24 if low else 40
	var pm := _shader_mat(SH_PLANET)
	var gp := Globes.path(seed_key)
	if ResourceLoader.exists(gp):
		pm.set_shader_parameter("globe", load(gp))
	pm.set_shader_parameter("clouds_tex", load(Globes.CLOUDS))
	pm.set_shader_parameter("cloud_ch", Globes.cloud_mask(int(gl["cloud"])))
	var atmo_col := Color(w.get("sky_bot", "#bae6fd")).lerp(Color(w.get("sky_mid", "#38bdf8")), 0.4)
	pm.set_shader_parameter("col_atmo", atmo_col)
	pm.set_shader_parameter("col_cloud", Color(gl["cloud_col"]) if gl.has("cloud_col") else Color(1, 1, 1).lerp(Color(w.get("sky_bot", "#ffffff")), 0.12))
	pm.set_shader_parameter("detail", 0.0 if low else 1.0)
	pm.set_shader_parameter("clouds", float(gl["clouds"]))
	pm.set_shader_parameter("glow", float(gl["glow"]))
	pm.set_shader_parameter("day_glow", float(gl["day_glow"]))
	pm.set_shader_parameter("glint", float(gl["glint"]))
	pm.set_shader_parameter("lon0", float(absi(hash(seed_key)) % 1000) / 1000.0)
	sm.material = pm
	body.mesh = sm
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(body)
	var shell := MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = radius * 1.06
	ss.height = radius * 2.12
	ss.radial_segments = sm.radial_segments
	ss.rings = sm.rings
	var am := _shader_mat(SH_ATMO)
	am.set_shader_parameter("color", atmo_col.lerp(Color("#38E0F8"), 0.15))
	am.set_shader_parameter("inner", sqrt(1.0 - 1.0 / (1.06 * 1.06)))
	ss.material = am
	shell.mesh = ss
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(shell)
	return {"node": root, "mat": pm, "atmo": am, "r": radius, "globe": gp, "locked": bool(gl["locked"])}

func _build_planets() -> void:
	if short:
		_dest = _make_planet(_p, PLANET_LOW_R, target)
		_dest["node"].position = PLANET_LOW
		_dest["mat"].set_shader_parameter("exposure", 0.45)
		_dest["mat"].set_shader_parameter("haze_k", 0.2)
		_dest["mat"].set_shader_parameter("clouds", 0.3)
		_dest["atmo"].set_shader_parameter("intensity", 0.35)
		return
	_dest = _make_planet(_p, PLANET_HERO_R, target)
	_dest["node"].visible = false
	var ov: Dictionary = Regions.planet_view(origin, origin_region) if Planets.ALL.has(origin) else {}
	if not ov.is_empty():
		_orig = _make_planet(ov, PLANET_ORIGIN_R, origin)
		_orig["mat"].set_shader_parameter("exposure", 0.75)
		_orig["atmo"].set_shader_parameter("intensity", 0.5)
		_orig["node"].position = PLANET_ORIGIN

func _build_charge_fx() -> void:
	# particles streaming into the drive
	_intake = CPUParticles3D.new()
	_intake.name = "DriveIntake"
	_intake.amount = 28 if low else (32 if short else 80)
	_intake.lifetime = 0.55
	_intake.emitting = false
	_intake.local_coords = true
	_intake.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE_SURFACE
	_intake.emission_sphere_radius = 9.0 if short else 15.0
	_intake.direction = Vector3(0, 1, 0)
	_intake.spread = 180.0
	_intake.initial_velocity_min = 0.0
	_intake.initial_velocity_max = 2.0
	_intake.radial_accel_min = -95.0
	_intake.radial_accel_max = -70.0
	_intake.gravity = Vector3.ZERO
	_intake.scale_amount_min = 0.5
	_intake.scale_amount_max = 1.2
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 0.2))
	sc.add_point(Vector2(0.3, 1.0))
	sc.add_point(Vector2(1.0, 0.0))
	_intake.scale_amount_curve = sc
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.25, 0.8, 1.0])
	ramp.colors = PackedColorArray([Color(0.4, 0.8, 1.0, 0.0), Color(0.55, 0.9, 1.0, 1.0), Color(0.95, 1.0, 1.0, 1.0), Color(1, 1, 1, 0)])
	_intake.color_ramp = ramp
	var q := QuadMesh.new()
	q.size = Vector2(0.2, 0.2)
	var qm := _sprite_material(Color("#E6FBFF"), Color("#38E0F8"))
	qm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	q.material = qm
	_intake.mesh = q
	_intake.position = Vector3(0, 0.2, 3.0)
	_rig.add_child(_intake)
	if low or short:
		return
	# warp bubble
	bubble = MeshInstance3D.new()
	bubble.name = "WarpBubble"
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 48
	sm.rings = 24
	_bubble_mat = _shader_mat(SH_BUBBLE)
	_bubble_mat.set_shader_parameter("color", COIL_COL.lerp(_tint, 0.3))
	_bubble_mat.set_shader_parameter("color2", _tint2)
	sm.material = _bubble_mat
	bubble.mesh = sm
	bubble.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bubble.position = Vector3(0, 0.2, 0.5)
	bubble.scale = Vector3(11.5, 6.5, 17.5)
	bubble.visible = false
	_rig.add_child(bubble)
	# electric arcs
	_load_anchors()
	arcs = MeshInstance3D.new()
	arcs.name = "Arcs"
	_arc_mesh = ImmediateMesh.new()
	arcs.mesh = _arc_mesh
	arcs.material_override = _shader_mat(SH_ARC)
	arcs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	arcs.extra_cull_margin = 30.0
	_rig.add_child(arcs)
	_arc_light = OmniLight3D.new()
	_arc_light.light_color = ARC_COL
	_arc_light.omni_range = 6.0
	_arc_light.light_energy = 0.0
	_rig.add_child(_arc_light)
	for i in ARC_COUNT:
		var spots := []
		for k in 2:   # hot spots where the arc touches the hull
			var sp := _sprite(Color("#F2FBFF"), ARC_COL.lerp(_tint2, 0.4), 0.8)
			sp.visible = false
			_rig.add_child(sp)
			spots.append(sp)
		_arcs.append({"a": -1, "b": -1, "pts": PackedVector3Array(), "fork": PackedVector3Array(), "glow": 0.0, "spots": spots})

func _build_jump_fx() -> void:
	for k in 2:
		var mi := MeshInstance3D.new()
		mi.name = "Shockwave" if k == 0 else "ShockEcho"
		var q := QuadMesh.new()
		q.size = Vector2(2, 2)
		var m := _shader_mat(SH_SHOCK)
		m.set_shader_parameter("color", _tint.lerp(Color.WHITE, 0.35))
		m.set_shader_parameter("color2", _tint2)
		m.set_shader_parameter("radius", 0.8)
		m.set_shader_parameter("width", 0.09 if k == 0 else 0.05)
		m.set_shader_parameter("seed", 3.0 + k * 11.0)
		q.material = m
		mi.mesh = q
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		mi.position = Vector3(0, 0.6, -4.0)
		_rig.add_child(mi)
		_shock.append([mi, m])
	_burst = _sprite(Color("#FFFFFF"), _tint.lerp(Color.WHITE, 0.3), 1.0)
	_burst.name = "JumpFlash"
	_burst.visible = false
	_burst_mat = _sprite_mat(_burst)
	_rig.add_child(_burst)
	for k in (1 if low else 2):
		var l := OmniLight3D.new()
		l.omni_range = 10.0
		l.light_energy = 0.0
		l.light_color = _tint if k == 0 else _tint2
		_rig.add_child(l)
		_wash.append(l)
	if low or short:
		return
	var strip := _trail_mesh(24)
	var spots := []
	for e in _engines:
		spots.append([e["pos"] + Vector3(0, 0, 0.6), 0.32, _tint, _tint2])
	for sx in [-1.0, 1.0]:
		spots.append([Vector3(sx * 7.05, -0.3, 10.0), 0.26, _tint2, COIL_COL])
	for s in spots:
		var mi := MeshInstance3D.new()
		mi.name = "EngineTrail"
		mi.mesh = strip
		var m := _shader_mat(SH_TRAIL)
		m.set_shader_parameter("width", s[1])
		m.set_shader_parameter("color", s[2])
		m.set_shader_parameter("color2", s[3])
		mi.material_override = m
		mi.position = s[0]
		mi.scale = Vector3(1, 1, 60.0)
		mi.extra_cull_margin = 8.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		_rig.add_child(mi)
		trails.append([mi, m])

## A ribbon strip along +Z (0..1): two vertices per step on the centre line, UV.x 0 / 1 across.
static func _trail_mesh(steps: int) -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in steps + 1:
		var z := float(i) / steps
		for x in 2:
			v.append(Vector3(0, 0, z))
			uv.append(Vector2(x, z))
		if i < steps:
			var b := i * 2
			idx.append_array([b, b + 1, b + 2, b + 1, b + 3, b + 2])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

## Arc landing points over the hull (model space, from the ship generator) moved into the rig.
func _load_anchors() -> void:
	var f := FileAccess.open(ANCHORS_PATH, FileAccess.READ)
	if f == null:
		return
	var d = JSON.parse_string(f.get_as_text())
	if not (d is Dictionary):
		return
	var xf: Transform3D = _ship.transform
	for row in d["points"]:
		_anchors.append(xf * Vector3(row[0], row[1], row[2]))
		_anchor_n.append((xf.basis * Vector3(row[3], row[4], row[5])).normalized())
	_anchor_next = d["next"]

func _fire_shock() -> void:
	shock_count += 1
	_shock_t = _t

# ------------------------------------------------------------------ animation
static func _ease_io(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x) if x < 1.0 else 1.0

static func _ease_out(x: float, p: float = 3.0) -> float:
	return 1.0 - pow(1.0 - clampf(x, 0.0, 1.0), p)

func _animate(dt: float) -> void:
	var ph := phase()
	var kc := clampf(_t / _charge, 0.0, 1.0)
	var jdur := maxf(_dur - _arrive - _charge, 0.01)
	var tj := _t - _charge
	var kj := clampf(tj / jdur, 0.0, 1.0)
	var kj0 := clampf(tj / 0.3, 0.0, 1.0)            # first 0.3 s of the jump
	var ka := clampf((_t - (_dur - _arrive)) / _arrive, 0.0, 1.0)
	var pw := 0.45 if short else 1.0                 # a short hop runs the drive gently
	_animate_tunnel(ph, kc, kj, kj0, ka, dt)
	_animate_ship(ph, kc, kj, kj0, ka, pw)
	_animate_coils(ph, kc, ka, pw)
	_animate_engines(ph, kc, ka, pw)
	_animate_charge_fx(ph, kc, kj, ka)
	_animate_jump_fx(ph, kj, ka)
	_animate_arrival(ph, ka, pw)
	_animate_nav()
	_animate_camera(ph, kc, kj, kj0, ka, dt)
	_animate_world(ph, kc, ka)
	_flash.color.a = maxf(0.0, _flash.color.a - dt * 2.6)

func _animate_tunnel(ph: String, kc: float, kj: float, kj0: float, ka: float, dt: float) -> void:
	var speed := 0.0
	var stretch := 0.0
	var inten := 0.0
	var neb := 0.0
	var spread := 1.0
	match ph:
		"charge":
			speed = lerpf(6.0, 40.0, kc * kc)
			stretch = 0.12 * smoothstep(0.6, 1.0, kc)
			inten = 0.75 * smoothstep(0.55, 0.95, kc)   # stars of the tube once the camera is inside it
		"jump":
			speed = lerpf(40.0, 900.0, smoothstep(0.0, 1.0, kj0))
			stretch = lerpf(0.12, 1.0, smoothstep(0.0, 1.0, kj0))
			inten = 1.0
			neb = smoothstep(0.0, 0.35, kj)
		"arrival":
			var slow := _ease_out(ka / 0.45)
			speed = lerpf(900.0, 8.0, slow)
			stretch = lerpf(1.0, 0.0, slow)
			inten = 1.0 - smoothstep(0.05, 0.5, ka)
			neb = 1.0 - smoothstep(0.0, 0.3, ka)
			spread = 1.0 + 3.0 * _ease_out(ka / 0.5, 2.0)    # the streaks fly outward as we drop out
	if short:   # low orbit, not light speed: faint streaks, no clouds
		speed *= 0.3
		stretch *= 0.25
		inten *= 0.55
		neb = 0.0
	_scroll += speed * dt
	_tunnel_mat.set_shader_parameter("scroll", _scroll)
	_tunnel_mat.set_shader_parameter("stretch", stretch)
	_tunnel_mat.set_shader_parameter("intensity", inten)
	_tunnel_mat.set_shader_parameter("nebula", neb)
	_tunnel_mat.set_shader_parameter("blueshift", 0.85 * stretch)
	_tunnel_mat.set_shader_parameter("rings", 0.0 if short else smoothstep(0.5, 1.0, stretch))
	_tunnel.visible = inten > 0.001
	_tunnel.scale = Vector3(spread, 1.0, spread)
	_end_glow.visible = stretch > 0.05
	_end_glow.scale = Vector3.ONE * (0.4 + 0.8 * stretch)

func _animate_ship(ph: String, kc: float, kj: float, kj0: float, ka: float, pw: float) -> void:
	var z := 0.0
	var tremor := 0.0
	var bank := sin(_t * 1.7) * 0.03
	var pitch := 0.0
	match ph:
		"charge":
			z = 0.6 * smoothstep(0.5, 1.0, kc)         # settles back as the drive winds up
			tremor = 0.012 * kc * pw
		"jump":
			z = 0.6 - 2.8 * _ease_out(kj0) + 2.2 * smoothstep(0.25, 1.0, kj)   # lunges forward
			bank += sin(_t * 2.9) * 0.025
			tremor = 0.004
		"arrival":
			z = -6.0 * _ease_out(ka / 0.85, 2.5) * (0.5 if short else 1.0)   # drifts ahead while braking
			pitch = -0.05 * retro
	_rig.position = Vector3(0, sin(_t * 3.0) * 0.06, z)
	_ship.rotation = Vector3(pitch + sin(_t * 67.0) * tremor, PI, bank + sin(_t * 61.0) * tremor)

func _animate_coils(ph: String, kc: float, ka: float, pw: float) -> void:
	var n := coils.size()
	var max_lit := n if not short else int(ceil(n * 0.5))
	for i in n:
		var e := 0.0
		if i < max_lit:
			var on_at := 0.08 + 0.7 * float(i) / maxf(1.0, n - 1.0)     # tail first
			match ph:
				"charge":
					if kc >= on_at:
						var since := (kc - on_at) * _charge
						e = 1.0 + 2.6 * exp(-since * 9.0)                  # flash as it lights, then a steady glow
				"jump":
					e = 1.15 + 0.45 * sin(_t * 17.0 - i * 1.1)              # a wave running to the nose
				"arrival":
					e = lerpf(1.2, 0.35, smoothstep(0.15, 1.0, ka))
		_coil_energy[i] = e
		_coil_mats[i].emission_energy_multiplier = e * 4.5 * pw
	for s in _coil_sprites:
		var e: float = _coil_energy[s[2]]
		s[0].visible = e > 0.05
		s[1].albedo_color = Color(COIL_COL * (0.55 * e * pw), 1.0)
		s[0].scale = Vector3.ONE * (0.7 + 0.25 * e)

func _animate_engines(ph: String, kc: float, ka: float, pw: float) -> void:
	var thr := 0.3
	match ph:
		"charge":
			thr = 0.3 + 0.7 * pow(kc, 1.5)
		"jump":
			thr = 1.0 + 0.08 * sin(_t * 47.0)
		"arrival":
			thr = lerpf(1.0, 0.18, smoothstep(0.0, 0.3, ka))
	thr *= lerpf(1.0, 0.7, float(short))
	var flick := 1.0 + 0.06 * sin(_t * 53.0)
	for e in _engines:
		e["mat"].albedo_color = Color(0.55, 0.82, 1.0) * (1.0 + thr * 3.0 * pw)
		var length := (1.5 + thr * 7.0) * pw
		e["plume"].scale = Vector3(0.85 + 0.15 * thr, length, 0.85 + 0.15 * thr)
		e["plume_mat"].set_shader_parameter("intensity", (0.35 + thr * 1.1) * flick)
		e["plume_mat"].set_shader_parameter("t", _t)
		e["core"].scale = Vector3.ONE * Vector3(1.0, length * 0.6, 1.0)
		e["core_mat"].set_shader_parameter("intensity", (0.4 + thr * 1.4) * flick)
		e["core_mat"].set_shader_parameter("t", _t + 0.37)
		e["sprite"].scale = Vector3.ONE * (0.6 + thr * 0.7) * flick
		e["sprite_mat"].albedo_color = Color(1, 1, 1) * (0.5 + thr * 0.9)
	_engine_light.light_energy = (0.6 + thr * 3.0) * pw

func _animate_charge_fx(ph: String, kc: float, kj: float, ka: float) -> void:
	_intake.emitting = ph == "charge" and kc > 0.04 and kc < 0.9
	if bubble != null:
		var form := 0.0
		var inten := 0.0
		var front := 0.0
		var sc := Vector3(11.5, 6.5, 17.5)
		match ph:
			"charge":
				form = smoothstep(0.3, 0.92, kc)
				inten = 0.15 + 0.45 * form
				sc *= lerpf(0.75, 1.0, _ease_out(form))
			"jump":
				form = 1.0
				inten = 0.18
				front = smoothstep(0.0, 0.25, kj) * 0.8
				sc *= Vector3(1.0, 1.0, 1.0 + 0.15 * smoothstep(0.0, 0.3, kj))
			"arrival":
				form = 1.0
				inten = 0.18 * (1.0 - smoothstep(0.0, 0.25, ka))
				sc *= 1.0 + 0.5 * smoothstep(0.0, 0.25, ka)
		bubble.visible = inten > 0.01 and form > 0.01
		bubble.scale = sc
		_bubble_mat.set_shader_parameter("form", form)
		_bubble_mat.set_shader_parameter("intensity", inten)
		_bubble_mat.set_shader_parameter("front", front)
		_bubble_mat.set_shader_parameter("t", _t)
	if arcs != null:
		var want := 0
		if ph == "charge":
			want = int(round(lerpf(0.0, ARC_COUNT, smoothstep(0.12, 0.85, kc))))
		elif ph == "jump" and kj < 0.35:
			want = 3
		_update_arcs(want)
	if _hull_fx != null:
		var en := 0.0
		match ph:
			"charge":
				en = 0.45 * smoothstep(0.1, 1.0, kc)
			"jump":
				en = 0.25
			"arrival":
				en = 0.25 * (1.0 - ka)
		_hull_fx.set_shader_parameter("energy", en * (0.4 if short else 1.0))

## Arcs crawl: each hops from its last landing point to a nearby one every ~0.07 s, jagged and
## bowed away from the hull, sometimes with a fork; the strips are rebuilt to face the camera.
func _update_arcs(want: int) -> void:
	if _anchors.is_empty():
		_arc_mesh.clear_surfaces()
		return
	var regen := _t >= _arc_next
	var eye := _rig.to_local(_cam.global_position)
	if regen:
		_arc_next = _t + _rng.randf_range(0.05, 0.09)
	var brightest := -1
	for i in _arcs.size():
		var a: Dictionary = _arcs[i]
		if i >= want:
			a["glow"] = 0.0
			a["a"] = -1
			for sp in a["spots"]:
				sp.visible = false
			continue
		if regen:
			var start: int = a["b"] if a["b"] >= 0 and _rng.randf() < 0.6 else _seen_anchor(eye, -1, i)
			var nxt: Array = _anchor_next[start]
			if nxt.is_empty():
				continue
			a["a"] = start
			a["b"] = _seen_anchor(eye, start, i)
			a["pts"] = _jag(_anchors[a["a"]], _anchors[a["b"]], (_anchor_n[a["a"]] + _anchor_n[a["b"]]).normalized(), 4)
			a["fork"] = PackedVector3Array()
			if _rng.randf() < 0.45:
				var pts: PackedVector3Array = a["pts"]
				var from := pts[_rng.randi_range(3, pts.size() - 4)]
				var dir := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.2, 1), _rng.randf_range(-1, 1)).normalized()
				a["fork"] = _jag(from, from + dir * _rng.randf_range(0.6, 1.4), _anchor_n[a["a"]], 3)
			a["glow"] = _rng.randf_range(0.55, 1.0)
			for k in 2:
				var sp: MeshInstance3D = a["spots"][k]
				sp.position = _anchors[a["a"] if k == 0 else a["b"]]
				sp.visible = true
				sp.scale = Vector3.ONE * _rng.randf_range(0.6, 1.3)
				_sprite_mat(sp).albedo_color = Color(1, 1, 1) * (0.7 * a["glow"])
		if brightest < 0 or a["glow"] > _arcs[brightest]["glow"]:
			brightest = i
	_draw_arcs()
	if brightest >= 0 and _arcs[brightest]["a"] >= 0:
		var pts: PackedVector3Array = _arcs[brightest]["pts"]
		_arc_light.position = pts[pts.size() / 2]
		_arc_light.light_energy = 0.9 * _arcs[brightest]["glow"] * _rng.randf_range(0.6, 1.0)
	else:
		_arc_light.light_energy = 0.0

## A landing point turned toward the camera (arcs on the far side would be hidden by the hull):
## a random anchor, or a random neighbour of `from`; a few tries, the best-facing one wins.
func _seen_anchor(eye: Vector3, from: int, zone: int = -1) -> int:
	var best := -1
	var best_k := -2.0
	for i in 9:
		var j: int
		if from >= 0:
			var nxt: Array = _anchor_next[from]
			j = int(nxt[_rng.randi() % nxt.size()])
		else:
			j = _rng.randi() % _anchors.size()
		var k := _anchor_n[j].dot((eye - _anchors[j]).normalized())
		if zone >= 0:   # spread the arcs along the ship: zone i owns one stretch of its length
			var z0 := lerpf(-11.0, 10.0, float(zone) / ARC_COUNT)
			if absf(_anchors[j].z - (z0 + 1.2)) > 2.6:
				k -= 1.0
		if k > best_k:
			best_k = k
			best = j
		if k > 0.25:
			break
	return best

func _jag(a: Vector3, b: Vector3, up: Vector3, levels: int) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	var amp := a.distance_to(b) * 0.16
	for l in levels:
		var out := PackedVector3Array()
		for i in pts.size() - 1:
			var p0 := pts[i]
			var p1 := pts[i + 1]
			out.append(p0)
			var mid := (p0 + p1) * 0.5
			var side := (p1 - p0).cross(up).normalized()
			mid += side * _rng.randf_range(-amp, amp) + up * _rng.randf_range(-0.3, 1.0) * amp * 0.8
			out.append(mid)
		out.append(pts[pts.size() - 1])
		pts = out
		amp *= 0.55
	# bow away from the hull in the middle
	var n := pts.size()
	for i in n:
		var k := sin(PI * float(i) / (n - 1))
		pts[i] += up * k * a.distance_to(b) * 0.28
	return pts

func _draw_arcs() -> void:
	_arc_mesh.clear_surfaces()
	var eye := _rig.to_local(_cam.global_position)
	var any := false
	for a in _arcs:
		if a["a"] < 0 or a["glow"] <= 0.0:
			continue
		var flick: float = a["glow"] * _rng.randf_range(0.7, 1.0)
		if not any:
			_arc_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			any = true
		_strip(a["pts"], 0.5, Color(ARC_COL.lerp(_tint2, 0.3), flick * 0.22), eye)   # soft glow
		_strip(a["pts"], 0.08, Color(ARC_COL, flick * 1.5), eye)   # white-hot core
		if not (a["fork"] as PackedVector3Array).is_empty():
			_strip(a["fork"], 0.05, Color(ARC_COL.lerp(_tint2, 0.5), flick * 1.1), eye)
	if any:
		_arc_mesh.surface_end()

func _strip(pts: PackedVector3Array, w: float, col: Color, eye: Vector3) -> void:
	for i in pts.size() - 1:
		var p0 := pts[i]
		var p1 := pts[i + 1]
		var side := (p1 - p0).cross(eye - p0).normalized() * w
		var q := [p0 - side, p0 + side, p1 + side, p1 - side]
		for k in [0, 1, 2, 0, 2, 3]:
			_arc_mesh.surface_set_color(col)
			_arc_mesh.surface_set_uv(Vector2(0.0 if k in [0, 3] else 1.0, 0.0))
			_arc_mesh.surface_add_vertex(q[k])

func _animate_jump_fx(ph: String, kj: float, ka: float) -> void:
	# shockwave: a ring racing outward around the ship, a thinner faster echo, a white-hot flash
	var st := _t - _shock_t
	var et := _t - _exit_t
	for k in _shock.size():
		var mi: MeshInstance3D = _shock[k][0]
		var m: ShaderMaterial = _shock[k][1]
		var dur := 0.9 if k == 0 else 0.55
		var s_t := st if st <= dur else et
		var at_exit := st > dur
		mi.visible = s_t >= 0.0 and s_t <= dur
		if mi.visible:
			var f := s_t / dur
			var size := lerpf(3.0, 150.0 if k == 0 else 95.0, _ease_out(f, 3.0)) * (0.6 if at_exit else 1.0)
			mi.scale = Vector3(size, size, 1.0)
			mi.position = Vector3(0, 0.6, -4.0 if not at_exit else 2.0)
			m.set_shader_parameter("intensity", pow(1.0 - f, 1.5) * (2.4 if k == 0 else 1.6) * (0.6 if short else 1.0))
	var ft := minf(st, et) if st >= 0.0 and et >= 0.0 else maxf(st, et)
	_burst.visible = ft >= 0.0 and ft < 0.45
	if _burst.visible:
		var f := ft / 0.45
		_burst.scale = Vector3.ONE * lerpf(26.0, 60.0, _ease_out(f)) * (0.6 if short else 1.0)
		_burst.position = Vector3(0, 0.6, -14.0 if ft == st else 0.0)
		_burst_mat.albedo_color = Color(1, 1, 1) * pow(1.0 - f, 2.0) * 3.0
	# tunnel light washing over the hull, engine trails
	var wash := 0.0
	if ph == "jump":
		wash = smoothstep(0.0, 0.15, kj)
	elif ph == "arrival":
		wash = 1.0 - smoothstep(0.0, 0.3, ka)
	if short:
		wash *= 0.3
	for i in _wash.size():
		var l: OmniLight3D = _wash[i]
		var ang := _t * 6.0 + i * PI
		l.position = Vector3(cos(ang) * 4.5, sin(ang) * 3.5 + 0.5, fmod(_t * 48.0 + i * 15.0, 30.0) - 15.0)
		l.light_energy = 3.0 * wash
		l.visible = wash > 0.01
	if _hull_fx != null:
		_hull_fx.set_shader_parameter("wash", wash)
		_hull_fx.set_shader_parameter("scroll", _scroll)
	for tr in trails:
		var on := 0.0
		if ph == "jump":
			on = smoothstep(0.0, 0.2, kj)
		elif ph == "arrival":
			on = 1.0 - smoothstep(0.0, 0.35, ka)
		tr[0].visible = on > 0.01
		tr[0].scale = Vector3(1, 1, lerpf(10.0, 70.0, on))
		tr[1].set_shader_parameter("intensity", on * 0.6)
		tr[1].set_shader_parameter("t", _t)
		tr[1].set_shader_parameter("wave", 0.25 * on)

func _animate_arrival(ph: String, ka: float, pw: float) -> void:
	retro = 0.0
	if ph == "arrival":
		retro = smoothstep(0.0, 0.06, ka) * (1.0 - smoothstep(0.62, 0.95, ka)) * (0.85 + 0.15 * sin(_t * 41.0))
	for th in _thrusters:
		var on := retro > 0.02
		th["plume"].visible = on
		th["puff"].emitting = retro > 0.2
		th["mat"].albedo_color = Color(1.0, 0.85, 0.7) * (0.1 + 3.0 * retro * pw)
		if on:
			var l := (1.0 + 6.5 * retro) * (0.7 if short else 1.0)
			th["plume"].scale = Vector3(1.0, l, 1.0)
			th["plume_mat"].set_shader_parameter("intensity", 3.2 * retro)
			th["plume_mat"].set_shader_parameter("t", _t)

func _animate_nav() -> void:
	for nv in _nav:
		var k := 1.0
		var t: float = _t + nv["phase"]
		if nv["kind"] == "strobe":
			var c := fmod(t, 1.1)
			k = 1.0 if (c < 0.05 or (c > 0.15 and c < 0.2)) else 0.0
		else:
			k = 0.55 + 0.45 * (0.5 + 0.5 * sin(t * 4.2))
		var col: Color = nv["col"]
		nv["mat"].albedo_color = col * (0.15 + 2.5 * k)
		nv["sprite"].visible = k > 0.05
		nv["sprite_mat"].albedo_color = Color(1, 1, 1) * (0.2 + (0.7 if nv["kind"] == "strobe" else 1.0) * k)

func _place_camera(pos: Vector3, look: Vector3, roll: float) -> void:
	_cam.look_at_from_position(pos, look, Vector3.UP)
	if roll != 0.0:
		_cam.rotate_object_local(Vector3(0, 0, 1), roll)

func _animate_camera(ph: String, kc: float, kj: float, kj0: float, ka: float, dt: float) -> void:
	# v4.4 §1: the view never turns, moves or rolls (the user: the camera is fixed while travelling);
	# the speed shows in the field of view and a light lens shake
	var fov := 58.0
	var base_shake := 0.0
	match ph:
		"charge":
			fov = lerpf(54.0, 58.0, _ease_io(kc / 0.92))
			base_shake = 0.004 + 0.02 * kc
		"jump":
			fov = lerpf(58.0, 66.0 if short else 84.0, _ease_out(kj0))
			base_shake = 0.02 if not short else 0.008
		"arrival":
			fov = lerpf(66.0 if short else 84.0, 56.0, _ease_out(ka / 0.6))
			base_shake = 0.018 * (1.0 - ka)
	_shake = maxf(base_shake, _shake - dt * 0.35)
	_place_camera(CHASE_POS, CHASE_LOOK, 0.0)
	_set_fov(fov)
	_cam.h_offset = _rng.randf_range(-1.0, 1.0) * _shake
	_cam.v_offset = _rng.randf_range(-1.0, 1.0) * _shake
	_sky.global_position = _cam.global_position

## The field of view is set for a landscape screen (vertical degrees). On an upright phone the
## landscape's horizontal view is kept instead, so the whole ship stays on screen (v4.4 review).
const LANDSCAPE_ASPECT := 16.0 / 9.0
func _set_fov(vertical_deg: float) -> void:
	var vs := get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(16, 9)
	if vs.y > vs.x:
		_cam.keep_aspect = Camera3D.KEEP_WIDTH
		_cam.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(vertical_deg) * 0.5) * LANDSCAPE_ASPECT))
	else:
		_cam.keep_aspect = Camera3D.KEEP_HEIGHT
		_cam.fov = vertical_deg

func _animate_world(ph: String, kc: float, ka: float) -> void:
	# sky and sun: the departure system, the tunnel, then the destination
	var sky_b := 1.0
	var sun_dir := SUN_CHARGE.normalized()
	var sun_e := 1.15
	var sun_col := Color(1.0, 0.96, 0.9)
	match ph:
		"charge":
			sky_b = lerpf(1.0, 0.55, smoothstep(0.6, 1.0, kc))
		"jump":
			sky_b = 0.04
			sun_e = 0.35
			sun_col = _tint
		"arrival":
			sky_b = smoothstep(0.15, 0.6, ka)
			sun_dir = SUN_ARRIVE.normalized()
			sun_e = lerpf(0.35, 1.35, smoothstep(0.0, 0.4, ka))
			sun_col = Color(_p["weather"]["clear"].get("sun_color", "#fff5e0"))
	if short:
		sky_b = maxf(sky_b, 0.7)
		sun_dir = SUN_LOW.normalized()
		sun_e = 1.2
		sun_col = Color(_p["weather"]["clear"].get("sun_color", "#fff5e0"))
	if ph == "arrival" and not short and ka < 0.05:
		_sky_tint(_p)
	_sky_mat.set_shader_parameter("brightness", sky_b)
	_aim_light(_sun, sun_dir)
	_sun.light_energy = sun_e
	_sun.light_color = sun_col
	_fill.light_energy = 0.35 if ph != "jump" else 0.1
	var sun_vis := (ph != "jump" or short)
	_sun_sprite.visible = sun_vis
	var sun_world := _cam.global_position + sun_dir * 2300.0
	_sun_sprite.global_position = sun_world
	_sprite_mat(_sun_sprite).albedo_color = Color(sun_col, 1.0) * (1.6 if ph != "arrival" else 1.6 * smoothstep(0.1, 0.5, ka))
	# planets
	if not _orig.is_empty():
		_orig["node"].visible = ph == "charge"
		_spin(_orig, SUN_ORIGIN.normalized())
	if not _dest.is_empty():
		if short:
			_spin(_dest, sun_dir)
		else:
			_dest["node"].visible = ph == "arrival"
			if ph == "arrival":
				var k := _ease_out(ka / 0.7, 3.0)
				_dest["node"].position = PLANET_HERO * lerpf(3.4, 1.0, k)
				_dest["node"].scale = Vector3.ONE * lerpf(0.5, 1.0, k)
				_dest["atmo"].set_shader_parameter("intensity", lerpf(0.5, 1.0, k))
				_spin(_dest, sun_dir)
	_update_flares(ph, ka, sun_world, sun_vis)

func _spin(pl: Dictionary, sun_dir: Vector3) -> void:
	var m: ShaderMaterial = pl["mat"]
	m.set_shader_parameter("sun_dir", sun_dir)
	if pl.get("locked", false):
		# tidally locked: the map's day side (lon 180°, u = 0.5) stays under the sun
		var s := sun_dir.normalized()
		m.set_shader_parameter("lon0", 0.5 - atan2(s.x, s.z) / TAU)
		m.set_shader_parameter("spin", 0.0)
	else:
		m.set_shader_parameter("spin", _t * 0.02)
	m.set_shader_parameter("cloud_spin", _t * 0.035)
	pl["atmo"].set_shader_parameter("sun_dir", sun_dir)

func _sun_blocked(sun_world: Vector3) -> bool:
	for pl in [_orig, _dest]:
		if pl.is_empty() or not pl["node"].visible:
			continue
		var c: Vector3 = pl["node"].global_position
		var r: float = pl["r"] * pl["node"].scale.x
		var o := _cam.global_position
		var d := (sun_world - o).normalized()
		var t := (c - o).dot(d)
		if t > 0.0 and (o + d * t).distance_to(c) < r:
			return true
	return false

func _update_flares(ph: String, ka: float, sun_world: Vector3, sun_vis: bool) -> void:
	var items := []
	var vs := get_viewport().get_visible_rect().size
	if sun_vis and not _cam.is_position_behind(sun_world) and not _sun_blocked(sun_world):
		var sp := _cam.unproject_position(sun_world)
		if Rect2(Vector2.ZERO, vs).grow(80.0).has_point(sp):
			var a := 0.55 if ph == "charge" else 0.75 * smoothstep(0.15, 0.6, ka)
			if short:
				a = 0.55
			items.append({"pos": sp, "size": 300.0, "alpha": a, "color": Color(1.0, 0.92, 0.78), "ghosts": true, "streak": 0.8})
	var st := _t - _shock_t
	if st >= 0.0 and st < 0.8:
		var p := _rig.to_global(Vector3(0, 0.6, -16.0))
		if not _cam.is_position_behind(p):
			var f := 1.0 - st / 0.8
			items.append({"pos": _cam.unproject_position(p), "size": 520.0, "alpha": f * f * (0.6 if short else 1.0),
				"color": _tint.lerp(Color.WHITE, 0.4), "ghosts": true, "streak": 1.6})
	var et := _t - _exit_t
	if et >= 0.0 and et < 0.6:
		var p := _rig.to_global(Vector3(0, 0.6, -2.0))
		if not _cam.is_position_behind(p):
			var f := 1.0 - et / 0.6
			items.append({"pos": _cam.unproject_position(p), "size": 420.0, "alpha": f * f * 0.8, "color": _tint2.lerp(Color.WHITE, 0.5), "ghosts": false, "streak": 1.2})
	if not low:
		for e in _engines:
			var p := _rig.to_global(e["pos"])
			if not _cam.is_position_behind(p):
				var thr: float = e["sprite"].scale.x
				items.append({"pos": _cam.unproject_position(p), "size": 120.0 * thr, "alpha": 0.25, "color": Color(0.6, 0.85, 1.0), "ghosts": false, "streak": 0.5})
	_flare.items = items
	_flare.queue_redraw()

## Screen-space lens flares (under the UI): a glow, a hot core, an anamorphic streak and ghost
## discs along the line to the screen centre.
class FlareLayer extends Control:
	const GHOSTS := [[0.35, 0.05, 0.12, 0], [0.62, 0.11, 0.07, 1], [0.92, 0.03, 0.16, 0], [1.25, 0.16, 0.05, 2], [1.55, 0.07, 0.09, 1], [1.9, 0.24, 0.04, 2]]
	const TINTS := [Color("#38E0F8"), Color("#FBBF24"), Color("#A78BFA")]
	var items: Array = []
	var lite := false
	var _glow: GradientTexture2D
	var _ghost: GradientTexture2D

	func _init() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var m := CanvasItemMaterial.new()
		m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = m
		_glow = _radial([[0.0, 1.0], [0.15, 0.5], [0.45, 0.12], [1.0, 0.0]])
		_ghost = _radial([[0.0, 0.15], [0.7, 0.3], [0.88, 0.75], [1.0, 0.0]])

	static func _radial(stops: Array) -> GradientTexture2D:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array(stops.map(func(s): return float(s[0])))
		g.colors = PackedColorArray(stops.map(func(s): return Color(1, 1, 1, float(s[1]))))
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		t.width = 128
		t.height = 128
		return t

	func _soft(tex: Texture2D, c: Vector2, sz: Vector2, col: Color) -> void:
		draw_texture_rect(tex, Rect2(c - sz * 0.5, sz), false, col)

	func _draw() -> void:
		var centre := get_viewport_rect().size * 0.5
		for it in items:
			var a: float = it["alpha"]
			if a <= 0.01:
				continue
			var p: Vector2 = it["pos"]
			var s: float = it["size"]
			var col: Color = it["color"]
			_soft(_glow, p, Vector2(s, s), Color(col, 0.55 * a))
			_soft(_glow, p, Vector2(s, s) * 0.22, Color(1, 1, 1, 0.9 * a))
			var st: float = it["streak"]
			if st > 0.0:
				_soft(_glow, p, Vector2(s * 3.2 * st, s * 0.05), Color(TINTS[0].lerp(col, 0.3), 0.6 * a))
			if it["ghosts"] and not lite:
				var axis: Vector2 = centre - p
				for g in GHOSTS:
					var gp: Vector2 = p + axis * float(g[0])
					var d := s * float(g[1]) * 2.0
					_soft(_ghost, gp, Vector2(d, d), Color(TINTS[int(g[3])].lerp(col, 0.35), float(g[2]) * a * 2.0))

# ------------------------------------------------------------------ UI
func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.layer = 5
	add_child(ui)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(root)
	_flash = ColorRect.new()
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.color = Color(0.78, 0.96, 1.0, 0.0)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_flash)
	_top = BoxContainer.new()
	_top.anchor_right = 1.0
	_top.offset_left = 16
	_top.offset_right = -16
	_top.offset_top = 16
	_top.add_theme_constant_override("separation", 12)
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_top)
	_route_card = _card(UIStyle.PRIMARY)
	_top.add_child(_route_card)
	_spacer = Control.new()
	_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top.add_child(_spacer)
	_info_card = _card(UIStyle.VIOLET)
	_top.add_child(_info_card)
	_fill_route(_route_card.get_child(0))
	_fill_info(_info_card.get_child(0))
	_bottom = VBoxContainer.new()
	_bottom.anchor_left = 0.5
	_bottom.anchor_right = 0.5
	_bottom.anchor_top = 1.0
	_bottom.anchor_bottom = 1.0
	_bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_bottom.offset_bottom = -20
	_bottom.add_theme_constant_override("separation", 8)
	_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_bottom)
	phase_kicker = UIStyle.kicker("", UIStyle.PRIMARY)
	_bottom.add_child(phase_kicker)
	var row := BoxContainer.new()   # a row; stacked on an upright phone (_layout)
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bottom.add_child(row)
	_bottom_row = row
	phase_label = UIStyle.plate("", UIStyle.HIGHLIGHT, 26)
	phase_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(phase_label)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(gap)
	_bottom_gap = gap
	var skip_b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 17)
	_skip_b = skip_b
	skip_b.text = "건너뛰기" if DisplayServer.is_touchscreen_available() else "건너뛰기 Enter"
	skip_b.focus_mode = Control.FOCUS_NONE
	skip_b.pressed.connect(func(): if _t - _last_press >= PRESS_GAP: _last_press = _t; skip())
	row.add_child(skip_b)
	progress_bar = SegmentBar.new()
	progress_bar.custom_minimum_size = Vector2(0, 18)
	progress_bar.bounds = [_charge / _dur, (_dur - _arrive) / _dur]
	_bottom.add_child(progress_bar)

func _card(accent: Color) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UIStyle.panel(0.86, accent))
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.add_child(v)
	return pc

func _tag(latin: String, ko: String, col: Color) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	h.add_child(UIStyle.kicker(latin, col))
	h.add_child(UIStyle.label(ko, 16, UIStyle.MUTED))
	return h

func _fill_route(v: VBoxContainer) -> void:
	if short:
		_fill_short_route(v)
		return
	v.add_child(_tag("WARP ROUTE", "아르카디아호 항로", UIStyle.PRIMARY))
	var from_p: Dictionary = Planets.ALL.get(origin, {})
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_child(PlanetIcon.make(target, 56.0))   # v4 §8
	if not from_p.is_empty() and origin != target:
		row.add_child(UIStyle.label(from_p["name"], 22, UIStyle.TEXT, "heavy"))
		row.add_child(UIStyle.label("→", 22, UIStyle.PRIMARY, "heavy"))
	row.add_child(UIStyle.label(_p["name"], 22, UIStyle.HIGHLIGHT, "heavy"))
	v.add_child(row)
	var sec := Sectors.name_of(_p["sector"])
	if not from_p.is_empty() and from_p["sector"] != _p["sector"]:
		sec = "%s → %s" % [Sectors.name_of(from_p["sector"]), sec]
	v.add_child(UIStyle.label("%s · 거리 %.1f광년" % [sec, route_ly()], 16, UIStyle.PRIMARY))
	v.add_child(UIStyle.label("착륙 지역 · %s" % Regions.name_of(target, target_region), 16, UIStyle.TEXT))
	remaining_label = UIStyle.label("", 18, UIStyle.TEXT, "display")
	v.add_child(remaining_label)

## Region to region on the same planet (v4 §7): from the pod, a short low-orbit flight.
func _fill_short_route(v: VBoxContainer) -> void:
	v.add_child(_tag("REGION FLIGHT", "지역 이동 · 탐사정", UIStyle.PRIMARY))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_child(PlanetIcon.make(target, 56.0, target_region))   # v4 §8: the region's thumbnail
	row.add_child(UIStyle.label(Regions.name_of(origin, origin_region), 22, UIStyle.TEXT, "heavy"))
	row.add_child(UIStyle.label("→", 22, UIStyle.PRIMARY, "heavy"))
	row.add_child(UIStyle.label(Regions.name_of(target, target_region), 22, UIStyle.HIGHLIGHT, "heavy"))
	v.add_child(row)
	v.add_child(UIStyle.label("%s · 저궤도 비행" % _p["name"], 16, UIStyle.PRIMARY))
	remaining_label = UIStyle.label("", 18, UIStyle.TEXT, "display")
	v.add_child(remaining_label)

## Light years between the two worlds' catalogue distances (from Sol), as the planet tab lists them.
func route_ly() -> float:
	var from_p: Dictionary = Planets.ALL.get(origin, {})
	var d := float(_p["science"]["dist_ly"])
	if from_p.is_empty() or origin == target:
		return d
	return absf(d - float(from_p["science"]["dist_ly"]))

func _fill_info(v: VBoxContainer) -> void:
	v.add_child(_tag("DESTINATION", "목적지 정보", UIStyle.VIOLET))
	v.add_child(UIStyle.plate(_p["short_name"], UIStyle.VIOLET, 24, "display"))
	var tl := UIStyle.label(_p["type_label"], 16, UIStyle.MUTED)
	tl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(tl)
	if target_region != "main" or short:
		var rd := UIStyle.label("%s — %s" % [Regions.name_of(target, target_region), Regions.get_region(target, target_region).get("desc", "")], 16, UIStyle.TEXT)
		rd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(rd)
	var hz := []
	for h in Regions.hazards_for(target, target_region):
		hz.append(h["name"])
	var gear := []
	for id in _p.get("recommended", []):
		var it: Dictionary = Items.by_id(id)
		if not it.is_empty():
			var lv := GameState.item_level(id)
			gear.append(it["name"] + ("" if lv == 0 else " (고장)" if GameState.is_broken(id) else " (Lv%d)" % lv))
	_info_extra = [_fact("중력", "%.2f G" % float(_p["gravity_g"])), _fact("대기", _p["atmosphere"]), _fact("호흡", _p["o2_status"])]
	for f in _info_extra:
		v.add_child(f)
	v.add_child(_fact("위험", " · ".join(hz) if not hz.is_empty() else "없음", UIStyle.HIGHLIGHT if not hz.is_empty() else UIStyle.TEXT))
	var gear_row := _fact("추천 장비", ", ".join(gear) if not gear.is_empty() else "없음")
	_info_extra.append(gear_row)
	v.add_child(gear_row)

func _fact(key: String, value: String, col: Color = UIStyle.TEXT) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var k := UIStyle.label(key, 16, UIStyle.MUTED)
	k.custom_minimum_size = Vector2(84, 0)
	h.add_child(k)
	var val := UIStyle.label(value, 16, col)
	val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(val)
	return h

func _layout(sz: Vector2) -> void:
	var portrait := sz.y > sz.x
	_top.vertical = portrait
	_spacer.visible = not portrait
	for c in [_route_card, _info_card]:
		c.custom_minimum_size.x = 0.0 if portrait else 430.0
	# v4.4 bug hunt: on an upright phone the stacked cards covered the ship and the bottom row pushed the
	# skip button off the screen — keep the destination's name, kind and hazards, and stack the row
	for f in _info_extra:
		(f as Control).visible = not portrait
	if _bottom_row != null:
		_bottom_row.vertical = portrait
		_bottom_gap.visible = not portrait
		_skip_b.size_flags_horizontal = Control.SIZE_SHRINK_END if portrait else Control.SIZE_FILL
	var w := minf(640.0, sz.x - 32.0)
	_bottom.offset_left = -w * 0.5
	_bottom.offset_right = w * 0.5

func _show_phase(ph: String) -> void:
	var t: Array = PHASES_SHORT[ph] if short else PHASES[ph]
	phase_kicker.text = t[0]
	var dest: String = Regions.name_of(target, target_region) if short else _p["name"]
	phase_label.text = (t[1] % dest) if ph == "arrival" else t[1]
	var col: Color = {"charge": UIStyle.HIGHLIGHT, "jump": UIStyle.PRIMARY, "arrival": UIStyle.GREEN}[ph]
	phase_label.add_theme_stylebox_override("normal", UIStyle.slant(col, col.lightened(0.2), 0, 18.0, 4.0))
	phase_kicker.add_theme_color_override("font_color", col)

func _update_ui() -> void:
	var left := maxf(0.0, _dur - _t)
	var shown := int(ceil(left * 10.0))
	if shown != _remain_shown:
		_remain_shown = shown
		remaining_label.text = "남은 시간 %.1f초" % (shown / 10.0)
	progress_bar.set_progress(clampf(_t / _dur, 0.0, 1.0))

## Slanted segments in three groups (charge / jump / arrival) that light up with progress.
class SegmentBar extends Control:
	const COUNT := 28
	var progress := 0.0
	var bounds := [0.25, 0.7]

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_progress(p: float) -> void:
		if absf(p - progress) > 0.002:
			progress = p
			queue_redraw()

	func _col(f: float) -> Color:
		if f < bounds[0]:
			return UIStyle.HIGHLIGHT
		return UIStyle.PRIMARY if f < bounds[1] else UIStyle.GREEN

	func _draw() -> void:
		var h := size.y
		var sk := h * 0.5
		var gap := 4.0
		var w := (size.x - sk - gap * (COUNT - 1)) / COUNT
		for i in COUNT:
			var x := i * (w + gap)
			var col := _col((i + 0.5) / COUNT)
			var poly := PackedVector2Array([Vector2(x + sk, 0), Vector2(x + sk + w, 0), Vector2(x + w, h), Vector2(x, h)])
			draw_colored_polygon(poly, Color(col, 0.14))
			var f := clampf(progress * COUNT - i, 0.0, 1.0)
			if f > 0.0:
				draw_colored_polygon(poly, Color(col, 0.3 + 0.65 * f))
		for b in bounds:
			var bx: float = float(b) * (size.x - sk) + sk * 0.5
			draw_line(Vector2(bx, -5), Vector2(bx, h + 5), Color(UIStyle.TEXT, 0.7), 2.0)
