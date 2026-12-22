extends Node
## v4.2 §6.4: the underwater screen. While the explorer's head (the camera) is under the sea, a lake
## or a river's edge, the world shows it: fog and a tint in the liquid's colour that thicken with
## depth, wavering light shafts and a caustic shimmer from the surface (an overlay shader, no screen
## texture), drifting motes around the camera (CPU particles), and muffled sound (a low-pass filter
## on the SFX and Ambience buses; the web build's sample playback has no bus effects, so there the
## two buses are only turned down). Everything returns to the sky's own values when the head comes
## up. A world hook (planet_world.gd HOOKS): setup(world); the world gives player, sky and liquid_at.

const SHADER := preload("res://shaders/underwater.gdshader")
const FOG := {"water": 0.05, "blackwater": 0.11, "methane": 0.055, "acid": 0.09}   # fog density per liquid
const KIND_COLOR := {"water": Color("#0e586e"), "blackwater": Color("#1c140c"), "methane": Color("#1e40af"), "acid": Color("#4d7c0f")}
const BUSES := ["SFX", "Ambience"]
const CUTOFF_HZ := 650.0
const WEB_DUCK_DB := -7.0
const MOTES_HIGH := 140
const MOTES_LOW := 50
const FX_NAME := "UnderwaterLowPass"
const LAYER := 6                    # under the HUD (10), over the scene

var world: Node = null
var active := false
var kind := ""
var liquid_color := Color.BLACK
var depth := 0.0                    # m the camera is under the surface
var _layer: CanvasLayer
var _rect: ColorRect
var _mat: ShaderMaterial
var _motes: CPUParticles3D
var _mote_mat: StandardMaterial3D
var _saved := {}
var web := OS.has_feature("web")   # the web build: no bus effects (tests set it)
var checks := 0                      # tests: head-in-liquid lookups
const MOBILE_CHECK_HZ := 10.0        # v4.3: a phone looks for liquid at the head this often while above it
var _mobile := RenderBudget.is_mobile()
var _check_acc := 0.0

func setup(w: Node) -> void:
	world = w
	name = "Underwater"
	process_priority = 100   # after SkyWeather has eased its fog for this frame
	if not w.has_method("liquid_at"):
		queue_free()
		return
	_layer = CanvasLayer.new()
	_layer.name = "UnderwaterLayer"
	_layer.layer = LAYER
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_rect.material = _mat
	_layer.add_child(_rect)
	_layer.visible = false
	add_child(_layer)
	_build_motes()
	_ensure_filters()

func _exit_tree() -> void:
	if active:
		_set_active(false, {})

func _build_motes() -> void:
	var cam := _camera()
	if cam == null:
		return
	_motes = CPUParticles3D.new()
	_motes.name = "UnderwaterMotes"
	_motes.amount = MOTES_LOW if GameState.quality == "low" else MOTES_HIGH
	_motes.lifetime = 7.0
	_motes.preprocess = 7.0
	_motes.local_coords = false
	_motes.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_motes.emission_box_extents = Vector3(7, 4, 7)
	_motes.direction = Vector3(0, 1, 0)
	_motes.spread = 180.0
	_motes.initial_velocity_min = 0.02
	_motes.initial_velocity_max = 0.12
	_motes.gravity = Vector3(0, -0.03, 0)
	_motes.scale_amount_min = 0.5
	_motes.scale_amount_max = 1.4
	var q := QuadMesh.new()
	q.size = Vector2(0.035, 0.035)   # specks of a few centimetres
	_mote_mat = StandardMaterial3D.new()
	_mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mote_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mote_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_mote_mat.albedo_texture = Creature._glow_texture()   # soft round specks
	_mote_mat.albedo_color = Color(0.7, 0.9, 1.0, 0.55)
	q.material = _mote_mat
	_motes.mesh = q
	_motes.emitting = false
	_motes.visible = false
	_motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cam.add_child(_motes)

func _camera() -> Camera3D:
	var p = world.get("player") if world != null else null
	return p.camera if p != null and p.get("camera") is Camera3D else null

func _env() -> Environment:
	var sky = world.get("sky") if world != null else null
	return sky.env if sky != null and sky.get("env") is Environment else null

## The low-pass filters on the effect buses (added once, off until the head goes under).
func _ensure_filters() -> void:
	for b in BUSES:
		var i := AudioServer.get_bus_index(b)
		if i < 0 or _filter_index(i) >= 0:
			continue
		var fx := AudioEffectLowPassFilter.new()
		fx.resource_name = FX_NAME
		fx.cutoff_hz = CUTOFF_HZ
		fx.resonance = 0.6
		AudioServer.add_bus_effect(i, fx)
		AudioServer.set_bus_effect_enabled(i, _filter_index(i), false)

static func _filter_index(bus: int) -> int:
	for e in AudioServer.get_bus_effect_count(bus):
		var fx := AudioServer.get_bus_effect(bus, e)
		if fx is AudioEffectLowPassFilter and fx.resource_name == FX_NAME:
			return e
	return -1

## True while the effect buses are muffled (tests).
static func lowpass_on() -> bool:
	for b in BUSES:
		var i := AudioServer.get_bus_index(b)
		if i >= 0:
			var e := _filter_index(i)
			if e >= 0 and AudioServer.is_bus_effect_enabled(i, e):
				return true
	return false

## The colour of the liquid the head is in: the planet's own sea, else the kind's colour (river edges).
func color_for(lq_kind: String) -> Color:
	var p = world.get("planet") if world != null else null
	if p is Dictionary and p.has("liquid") and p["liquid"].get("kind", "") == lq_kind:
		return Color(p["liquid"]["color"])
	return KIND_COLOR.get(lq_kind, KIND_COLOR["water"])

func _process(dt: float) -> void:
	_check_acc += dt
	if active or not _mobile or _check_acc >= 1.0 / MOBILE_CHECK_HZ - 0.001:   # (under water: every frame)
		_check_acc = 0.0
		update(dt)

## One frame: is the head under? (Also driven by the tests.)
func update(_dt: float) -> void:
	checks += 1
	var cam := _camera()
	if cam == null:
		return
	var lq: Dictionary = world.liquid_at(cam.global_position)
	var k: String = lq.get("kind", "")
	var d := float(lq.get("depth", 0.0))
	var under := k != "" and d > 0.0 and FOG.has(k)
	var pl = world.get("player")
	if not under and pl != null and pl.get("swimming") and FOG.has(pl.get("liquid_kind")) and not GameState.seen_notes.has("dive_hint"):
		GameState.seen_notes["dive_hint"] = true   # how to see the swimmers: dive (no lesson on lava: it burns)
		Events.notify("잠수: 아래를 보며 앞으로 헤엄치면 물속으로 들어가요 · 위를 보며 헤엄치거나 %s 올라와요 · 숨이 모자라면 슈트가 더 내려가지 않아요" % ("점프 버튼으로" if InputMode.by_touch() else "Space로"))
	if under != active or (under and k != kind):
		_set_active(under, lq)
	if active:
		depth = d
		_apply(cam)

func _set_active(on: bool, lq: Dictionary) -> void:
	var env := _env()
	if on and not active:
		if env != null:
			_saved = {"fog_light_color": env.fog_light_color, "fog_density": env.fog_density, "fog_sky_affect": env.fog_sky_affect,
				"fog_light_energy": env.fog_light_energy, "fog_sun_scatter": env.fog_sun_scatter}
		_set_lowpass(true)
		var pl = world.get("player")
		if pl != null and pl.has_method("first_experience"):
			pl.first_experience("dive", "light_in_water")   # the first time the head goes under: why the water is blue
	elif not on and active:
		if env != null and not _saved.is_empty():
			for key in _saved:
				env.set(key, _saved[key])
		_set_lowpass(false)
	active = on
	kind = lq.get("kind", "") if on else ""
	liquid_color = color_for(kind) if on else Color.BLACK
	_layer.visible = on
	if _motes:
		_motes.emitting = on
		_motes.visible = on
		_mote_mat.albedo_color = Color(liquid_color.lightened(0.6), 0.5)

func _apply(cam: Camera3D) -> void:
	var dk := clampf(depth / 12.0, 0.0, 1.0)
	var col := liquid_color.darkened(0.15 + 0.45 * dk)
	var env := _env()
	if env != null:
		env.fog_light_color = col
		env.fog_light_energy = 1.0
		env.fog_density = float(FOG[kind]) * (1.0 + dk * 0.8) * (1.25 if GameState.quality == "low" else 1.0)
		env.fog_sky_affect = 1.0
		env.fog_sun_scatter = 0.0
	var fwd := -cam.global_transform.basis.z
	var dim := 0.35 if kind == "blackwater" else 1.0
	var sky = world.get("sky")
	if sky != null and sky.get("time_slot") is String and TimeOfDay.is_night(sky.time_slot):
		dim *= 0.35
	_mat.set_shader_parameter("tint", Color(col, 1.0))
	_mat.set_shader_parameter("depth", dk)
	_mat.set_shader_parameter("shafts", 0.75 * dim)
	_mat.set_shader_parameter("look_up", fwd.y)
	_mat.set_shader_parameter("sway", atan2(fwd.x, -fwd.z))
	_mat.set_shader_parameter("strength", 0.24 + (0.15 if kind == "blackwater" else 0.0))

## The fog colour in effect now (tests).
func fog_color() -> Color:
	var env := _env()
	return env.fog_light_color if env != null else Color.BLACK

func _set_lowpass(on: bool) -> void:
	_ensure_filters()
	for b in BUSES:
		var i := AudioServer.get_bus_index(b)
		if i < 0:
			continue
		var e := _filter_index(i)
		if e >= 0:
			AudioServer.set_bus_effect_enabled(i, e, on)
		if web:   # sample playback ignores bus effects: turn the buses down instead, on top of the
			Audio.duck(b, WEB_DUCK_DB if on else 0.0)   # sound settings (v4.3: a change under water stays)
