class_name SkyWeather
extends Node3D
## Environment, sun, sky colours, fog and the 4-step weather cycle per planet.
## Weather keys: clear, rain, dust, spore (labels differ per planet).
## The sky is res://shaders/sky.gdshader; per-planet extras (stars, nebula, aurora, ring)
## come from the planet's optional "sky" entry (sky_fx() fills defaults).

const MAX_BODIES := 3
const KIND := {"none": 0, "moon": 1, "giant": 2, "lattice": 3}   # lattice: Architect satellite (glowing grid)
const DEFAULT_WEIGHTS := {"clear": 0.4, "rain": 0.2, "dust": 0.2, "spore": 0.2}
const MIN_SEC := 60.0               # random weather lasts 60..150 s (spec v3 §8)
const MAX_SEC := 150.0
const SKY_SHADER := preload("res://shaders/sky.gdshader")
const ANIM_HZ := 15.0               # sky uniforms update rate (each update dirties the radiance map)
const FAR_HIGH := 1400.0            # camera far plane (m)
const FAR_LOW := 1000.0             # v1 §4.11 'low': shorter draw distance…
const FOG_LOW_MULT := 1.8           # …hidden by denser fog (shorter fog distance)

var planet: Dictionary
var env: Environment
var world_env: WorldEnvironment
var sun: DirectionalLight3D
var sky_mat: ShaderMaterial
var fx := {}
var fx_on := true                   # spec §1: sky effects (stars, nebula, aurora, ring) off at 'low'
var weather := "clear"
var time_slot := "fixed"            # spec v3.1 §3: TimeOfDay slot ("fixed" = the data sun)
var visibility_mult := 1.0          # hazards raise this (thicker fog)
var fog_quality := 1.0              # FOG_LOW_MULT at 'low'
var draw_distance := FAR_HIGH       # planet_world puts this on the player's camera
var sun_boost := 1.0                 # flares brighten the sun
var locked := false                  # an active hazard event holds the weather
var particles: CPUParticles3D
var follow: Node3D = null
var rng := RandomNumberGenerator.new()
var _next := "clear"                # forecast
var _left := MAX_SEC                # seconds until the forecast weather arrives
var _fog_base := 0.003
var _target := {}
var _top := Color.BLACK
var _mid := Color.BLACK
var _hor := Color.BLACK
var _stars := 0.0
var _anim := 0.0
var _anim_acc := 0.0

static func sky_fx(p: Dictionary) -> Dictionary:
	var d := {"stars": 0.25, "nebula": "#8b5cf6", "nebula_amt": 0.2, "aurora": "#5eead4", "aurora_amt": 0.0,
		"ring": "#e9d5ff", "ring_amt": 0.0, "sun_size": 1.0, "sun_halo": 0.6, "meteors": 0.0}
	d.merge(p.get("sky", {}), true)
	return d

## Unit direction for an azimuth (0 = -Z, 90 = +X) and elevation, in degrees.
static func dir_from(az_deg: float, el_deg: float) -> Vector3:
	var az := deg_to_rad(az_deg)
	var el := deg_to_rad(el_deg)
	return Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))

static func _d4(az: float, el: float, size_deg: float) -> Vector4:
	var d := dir_from(az, el)
	return Vector4(d.x, d.y, d.z, deg_to_rad(size_deg))

## Shader arrays/vectors for the planet's celestial bodies (spec v3 §5).
## bodies: [{kind moon|giant|lattice, az, el, size (angular radius, deg), color, bands, ring, tilt, atmo}]
##   (lattice: "bands" = grid cells around the disc)
## sun2: {az, el, size, color} · black_hole: {az, el, size, disk_tilt} · galaxy: 0..1
## pulsar: {az, el, period (s per beam turn), color} — a small star with two sweeping beams
static func body_params(sky: Dictionary) -> Dictionary:
	var dirs := []
	var cols := []
	var extra := []
	var bodies: Array = sky.get("bodies", [])
	for i in MAX_BODIES:
		if i < bodies.size():
			var b: Dictionary = bodies[i]
			var c := Color(b.get("color", "#cccccc"))
			dirs.append(_d4(float(b["az"]), float(b["el"]), float(b["size"])))
			cols.append(Vector4(c.r, c.g, c.b, KIND.get(b.get("kind", "moon"), 1)))
			extra.append(Vector4(float(b.get("ring", 0.0)), deg_to_rad(float(b.get("tilt", 15.0))), float(b.get("atmo", 0.15)), float(b.get("bands", 8.0))))
		else:
			dirs.append(Vector4(0, 1, 0, 0))
			cols.append(Vector4.ZERO)
			extra.append(Vector4.ZERO)
	var out := {"body_dir": dirs, "body_color": cols, "body_extra": extra,
		"sun2": Vector4(0, 1, 0, 0), "sun2_color": Color(1, 0.7, 0.4), "black_hole": Vector4(0, 1, 0, 0),
		"bh_disk_normal": Vector3.UP, "galaxy": float(sky.get("galaxy", 0.0)),
		"pulsar": Vector4(0, 1, 0, 0), "pulsar_color": Color(0.75, 0.9, 1.0),
		"galaxy_axis": dir_from(float(sky.get("galaxy_az", 60.0)), float(sky.get("galaxy_el", 35.0)))}
	if sky.has("sun2"):
		var s: Dictionary = sky["sun2"]
		out["sun2"] = _d4(float(s["az"]), float(s["el"]), float(s.get("size", 1.0)))
		out["sun2_color"] = Color(s.get("color", "#ffb36b"))
	if sky.has("pulsar"):
		var ps: Dictionary = sky["pulsar"]
		var pd := dir_from(float(ps["az"]), float(ps["el"]))
		out["pulsar"] = Vector4(pd.x, pd.y, pd.z, maxf(float(ps.get("period", 18.0)), 1.0))
		out["pulsar_color"] = Color(ps.get("color", "#bae6fd"))
	if sky.has("black_hole"):
		var h: Dictionary = sky["black_hole"]
		out["black_hole"] = _d4(float(h["az"]), float(h["el"]), float(h.get("size", 3.0)))
		var bd := dir_from(float(h["az"]), float(h["el"]))
		var right := bd.cross(Vector3.UP).normalized()
		var tilt := deg_to_rad(float(h.get("disk_tilt", 12.0)))
		out["bh_disk_normal"] = (Vector3.UP * cos(tilt) + right * sin(tilt)).normalized()
	return out

## Stars show when the sun is dim and fade under rain clouds and thick fog.
func star_amount(w: Dictionary) -> float:
	if not fx_on:
		return 0.0
	var s := float(fx["stars"]) + (1.2 - float(w["sun"])) * 0.5
	s *= 1.0 - float(w["rain"])
	s *= 1.0 - clampf(float(w["fog_density"]) * 60.0, 0.0, 0.8)
	return clampf(s, 0.0, 1.0)

func setup(p: Dictionary, quality: String) -> void:
	planet = p
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	rng.randomize()
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	fx = sky_fx(p)
	fx_on = quality != "low"
	fog_quality = 1.0 if fx_on else FOG_LOW_MULT
	draw_distance = FAR_HIGH if fx_on else FAR_LOW
	if not fx_on:
		for k in ["nebula_amt", "aurora_amt", "ring_amt", "stars", "meteors"]:
			fx[k] = 0.0
	sky_mat.set_shader_parameter("nebula_color", Color(fx["nebula"]))
	sky_mat.set_shader_parameter("nebula", float(fx["nebula_amt"]))
	sky_mat.set_shader_parameter("aurora_color", Color(fx["aurora"]))
	sky_mat.set_shader_parameter("aurora", float(fx["aurora_amt"]))
	sky_mat.set_shader_parameter("ring_color", Color(fx["ring"]))
	sky_mat.set_shader_parameter("ring", float(fx["ring_amt"]))
	sky_mat.set_shader_parameter("sun_size", float(fx["sun_size"]))
	sky_mat.set_shader_parameter("sun_halo", float(fx["sun_halo"]))   # a distant sun: smaller, fainter glow
	sky_mat.set_shader_parameter("meteors", float(fx["meteors"]))     # v4 Meteora: streaks from the broken ring
	var bp := body_params(p.get("sky", {}))
	if not fx_on:
		bp["galaxy"] = 0.0
		bp["pulsar"] = Vector4(0, 1, 0, 0)   # beams are an effect like the galaxy band
	for k in bp:
		sky_mat.set_shader_parameter(k, bp[k])
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_sky_affect = 0.35
	env.glow_enabled = quality == "high"
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	sun = DirectionalLight3D.new()
	# sun_az / sun_elev from the planet's sky (default az 215, elevation 36: in view, lens flare)
	var sk: Dictionary = p.get("sky", {})
	sun.rotation_degrees = Vector3(-float(sk.get("sun_elev", 36.0)), 180.0 - float(sk.get("sun_az", 215.0)), 0)
	sun.shadow_enabled = quality == "high"
	sun.directional_shadow_max_distance = 120.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	add_child(sun)
	particles = CPUParticles3D.new()
	particles.amount = 900 if quality == "high" else 400
	particles.lifetime = 1.6
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	particles.emission_box_extents = Vector3(28, 2, 28)
	particles.direction = Vector3(0, -1, 0)
	particles.spread = 6.0
	particles.gravity = Vector3(0, -24.0 * _g(), 0)
	particles.initial_velocity_min = 10.0
	particles.initial_velocity_max = 14.0
	var drop := QuadMesh.new()
	drop.size = Vector2(0.03, 0.6)
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	dm.albedo_color = Color(0.8, 0.9, 1.0, 0.45)
	drop.material = dm
	particles.mesh = drop
	particles.emitting = false
	add_child(particles)
	set_weather("clear", true)

## Moves the sun (or the moon at night) and regrades the sky for a TimeOfDay slot.
func set_time(slot: String) -> void:
	time_slot = slot
	var d := TimeOfDay.sun_dir(planet, slot)
	sun.rotation_degrees = Vector3(-d.y, 180.0 - d.x, 0)
	sky_mat.set_shader_parameter("sun_disc", 0.0 if TimeOfDay.is_night(slot) else 1.0)
	var s2: Vector4 = body_params(planet.get("sky", {}))["sun2"]
	if TimeOfDay.is_night(slot):
		s2.w = 0.0   # the companion star has set too
	sky_mat.set_shader_parameter("sun2", s2)
	set_weather(weather, true)

func time_name() -> String:
	return TimeOfDay.name_of(time_slot)

func set_weather(key: String, instant: bool = false) -> void:
	weather = key
	Audio.set_weather(planet, key)   # rain and wind loops follow the weather (spec v3.2 §3.2)
	var w: Dictionary = TimeOfDay.grade(planet["weather"].get(key, planet["weather"]["clear"]), time_slot)
	_target = w
	_fog_base = float(w["fog_density"])
	if instant:
		_apply(1.0)
		_push_sky()
	var rain := float(w["rain"])
	particles.emitting = rain > 0.0 or key == "dust"
	var dm: StandardMaterial3D = (particles.mesh as QuadMesh).material
	if key == "dust":
		dm.albedo_color = Color(planet["weather"]["dust"]["fog"]).lightened(0.3)
		dm.albedo_color.a = 0.35
		(particles.mesh as QuadMesh).size = Vector2(0.12, 0.12)
		particles.gravity = Vector3(9, -2.0 * _g(), 4)
	else:
		dm.albedo_color = Color(0.8, 0.9, 1.0, 0.45) if planet["liquid"]["kind"] != "methane" else Color(0.9, 0.95, 1.0, 0.7)
		(particles.mesh as QuadMesh).size = Vector2(0.03, 0.6)
		particles.gravity = Vector3(0, -24.0 * _g(), 0)   # rain falls faster on heavy worlds
	dm.albedo_color.a *= clampf(maxf(rain, 0.6 if key == "dust" else 0.0), 0.2, 1.0) / 0.7

## Weighted pick of the next weather, never the current one. Planet data may set "weather_weights".
func pick_next(r: RandomNumberGenerator, current: String) -> String:
	var w: Dictionary = planet.get("weather_weights", DEFAULT_WEIGHTS)
	var keys := []
	var total := 0.0
	for k in planet["weather"].keys():
		if k != current and float(w.get(k, 0.0)) > 0.0:
			keys.append(k)
			total += float(w[k])
	if keys.is_empty():
		return current if current != "" else "clear"
	var x := r.randf() * total
	for k in keys:
		x -= float(w[k])
		if x <= 0.0:
			return k
	return keys[-1]

func roll_duration(r: RandomNumberGenerator) -> float:
	return r.randf_range(MIN_SEC, MAX_SEC)

## Starts the weather for a landing: clear the first time (see the new world), random after.
func begin(first_landing: bool) -> void:
	set_weather("clear" if first_landing else pick_next(rng, ""), true)
	_next = pick_next(rng, weather)
	_left = roll_duration(rng)

## A hazard that held the weather has ended: the forecast weather follows (spec v3.1 §6.1).
func resume_after_hazard() -> void:
	locked = false
	if _next != weather:
		set_weather(_next)
		Events.notify("기상 변화: " + label())
	_next = pick_next(rng, weather)
	_left = roll_duration(rng)

func forecast() -> Dictionary:
	return {"key": _next, "label": planet["weather"][_next]["label"], "seconds": _left}

func _g() -> float:
	return float(planet.get("gravity_g", 1.0))

func label() -> String:
	return planet["weather"][weather]["label"]

func temperature() -> float:
	return float(planet["weather"][weather]["temp"]) + float(TimeOfDay.TEMP.get(time_slot, 0.0))

func _apply(t: float) -> void:
	var w := _target
	_top = _top.lerp(Color(w["sky_top"]), t)
	_mid = _mid.lerp(Color(w.get("sky_mid", w["sky_top"])), t)
	_hor = _hor.lerp(Color(w["sky_bot"]), t)
	_stars = lerpf(_stars, star_amount(w), t)
	sun.light_color = sun.light_color.lerp(Color(w["sun_color"]), t)
	var boost := 1.0 if TimeOfDay.is_night(time_slot) else sun_boost   # a flare does not brighten the moonlight
	sun.light_energy = lerpf(sun.light_energy, float(w["sun"]) * boost, t)
	env.ambient_light_energy = lerpf(env.ambient_light_energy, float(w["ambient"]), t)
	env.fog_light_color = env.fog_light_color.lerp(Color(w["fog"]), t)
	env.fog_density = lerpf(env.fog_density, _fog_base * visibility_mult * fog_quality, t)

func _push_sky() -> void:
	sky_mat.set_shader_parameter("top_color", _top)
	sky_mat.set_shader_parameter("mid_color", _mid)
	sky_mat.set_shader_parameter("horizon_color", _hor)
	sky_mat.set_shader_parameter("ground_color", _top.darkened(0.5))
	sky_mat.set_shader_parameter("stars", _stars)
	sky_mat.set_shader_parameter("anim_time", _anim)

func _process(dt: float) -> void:
	if not locked:
		_left -= dt
	if _left <= 0.0 and not locked:
		var changed := _next != weather
		if changed:
			set_weather(_next)
		_next = pick_next(rng, weather)
		_left = roll_duration(rng)
		if changed:
			Events.notify("기상 변화: " + label())
	_apply(clampf(dt * 0.6, 0.0, 1.0))
	_anim += dt
	_anim_acc += dt
	if _anim_acc >= 1.0 / ANIM_HZ:
		_anim_acc = 0.0
		_push_sky()
	if follow and particles.emitting:
		particles.global_position = follow.global_position + Vector3(0, 14, 0)
