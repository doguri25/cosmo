class_name SkyWeather
extends Node3D
## Environment, sun, sky colours, fog and the 4-step weather cycle per planet.
## Weather keys: clear, rain, dust, spore (labels differ per planet).
## The sky is res://shaders/sky.gdshader; per-planet extras (stars, nebula, aurora, ring)
## come from the planet's optional "sky" entry (sky_fx() fills defaults).
## v4.2 §5b: 2–4 textured bodies per sky (Blender maps in assets/textures/sky/body_<map>.png),
## the sector's night-sky panorama (fades in at night) and weather-driven cloud layers.

const MAX_BODIES := 4
const KIND := {"none": 0, "moon": 1, "giant": 2, "lattice": 3}   # lattice: Architect satellite (glowing grid)
const SKY_TEX := "res://assets/textures/sky/"
const RING_STYLE := {"icy": 0, "dusty": 1, "debris": 2, "crystal": 3}   # rows of rings.png (4 px each)
const PANO_SPIN := TAU / 3600.0     # the fixed stars turn once an hour about the celestial pole
const DEFAULT_WEIGHTS := {"clear": 0.4, "rain": 0.2, "dust": 0.2, "spore": 0.2}
const MIN_SEC := 60.0               # random weather lasts 60..150 s (spec v3 §8)
const MAX_SEC := 150.0
const SKY_SHADER := preload("res://shaders/sky.gdshader")
const ANIM_HZ := 15.0               # sky uniforms update rate (each update dirties the radiance map)
const MOBILE_ANIM_HZ := 5.0         # v4.3: on a phone (the radiance map redrawn a third as often)
const MOBILE_APPLY_HZ := 10.0       # v4.3: a phone eases the weather's colours, fog and light at this rate
const FAR_HIGH := 1400.0            # camera far plane (m)
const FAR_LOW := 1000.0             # v1 §4.11 'low': shorter draw distance…
## v4.8 §G5: shapes stay readable in the shade: a share of the ambient light is a plain fill in the sky's
## hue, never darker than this (linear light), whatever the colour of the sky — a phone's too: it is one value
const SKY_SHARE := 0.72
const FILL_DAY := 0.11
const FILL_NIGHT := 0.032
## v4.8.1: near-black ground under a black sky swallows that much too: these get this many times the fill
const FILL_DARK := {"nyx": 2.6, "abyssia": 2.8}
const SUN_SCATTER := 0.07           # the haze toward the sun takes its colour (high only: worked out for every pixel, 6 % of a phone's frame)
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
var _pano := 0.0
var _cloud := 0.0
var _cirrus := 0.0
var _cloud_lit := Color.WHITE
var _cloud_shade := Color.GRAY
var _anim := 0.0
var _anim_acc := 0.0
var applies := 0                    # tests: eased steps and sky uniform pushes
var pushes := 0
var _mobile := false
var _apply_acc := 0.0

static func sky_fx(p: Dictionary) -> Dictionary:
	var d := {"stars": 0.25, "nebula": "#8b5cf6", "nebula_amt": 0.2, "aurora": "#5eead4", "aurora_amt": 0.0,
		"ring": "#e9d5ff", "ring_amt": 0.0, "sun_size": 1.0, "sun_halo": 0.6, "meteors": 0.0,
		"pano": String(p.get("sector", "boreas")), "pano_amt": 0.8, "pano_day": 0.0, "pano_rot": 0.0,
		"pano_tint": "#ffffff", "clouds": 0.3, "cirrus": 0.3}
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

## Shader arrays/vectors for the planet's celestial bodies (spec v3 §5, v4.2 §5b).
## bodies: [{kind moon|giant|lattice, az, el, size (angular radius, deg), color, bands, ring, tilt, atmo,
##   map (body_<map>.png), spin (deg/s), glow (map alpha lights up), bump (map alpha is height),
##   ring_style icy|dusty|debris|crystal, ring_in / ring_out (planet radii), tint (body colour over the map)}]
##   (lattice without a map: "bands" = grid cells around the disc)
## sun2: {az, el, size, color} · black_hole: {az, el, size, disk_tilt} · galaxy: 0..1
## pulsar: {az, el, period (s per beam turn), color} — a small star with two sweeping beams
static func body_params(sky: Dictionary) -> Dictionary:
	var dirs := []
	var cols := []
	var extra := []
	var maps := []
	var rings := []
	var bodies: Array = sky.get("bodies", [])
	for i in MAX_BODIES:
		if i < bodies.size():
			var b: Dictionary = bodies[i]
			var c := Color(b.get("color", "#cccccc"))
			dirs.append(_d4(float(b["az"]), float(b["el"]), float(b["size"])))
			cols.append(Vector4(c.r, c.g, c.b, KIND.get(b.get("kind", "moon"), 1)))
			extra.append(Vector4(float(b.get("ring", 0.0)), deg_to_rad(float(b.get("tilt", 15.0))), float(b.get("atmo", 0.15)), float(b.get("bands", 8.0))))
			maps.append(Vector4(1.0 if b.has("map") else 0.0, deg_to_rad(float(b.get("spin", 0.0))), float(b.get("glow", 0.0)), float(b.get("bump", 0.0))))
			var style := int(RING_STYLE.get(b.get("ring_style", ""), -1))
			rings.append(Vector4((style * 4.0 + 2.0) / 16.0 if style >= 0 else -1.0, float(b.get("ring_in", 1.35)), float(b.get("ring_out", 2.4)), float(b.get("tint", 0.0))))
		else:
			dirs.append(Vector4(0, 1, 0, 0))
			cols.append(Vector4.ZERO)
			extra.append(Vector4.ZERO)
			maps.append(Vector4.ZERO)
			rings.append(Vector4(-1.0, 1.35, 2.4, 0.0))
	var out := {"body_dir": dirs, "body_color": cols, "body_extra": extra, "body_map": maps, "body_ring": rings,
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

## Texture paths of the bodies' maps (body_tex0..3; "" = untextured).
static func body_textures(sky: Dictionary) -> Array:
	var out := []
	var bodies: Array = sky.get("bodies", [])
	for i in MAX_BODIES:
		var m: String = String(bodies[i].get("map", "")) if i < bodies.size() else ""
		out.append(SKY_TEX + "body_%s.png" % m if m != "" else "")
	return out

## The panorama texture of a sky (the sector's by default; "_low" at low quality).
static func pano_path(fx_d: Dictionary, quality: String) -> String:
	return SKY_TEX + "pano_%s%s.png" % [fx_d["pano"], "_low" if quality == "low" else ""]

## World → panorama frame: the panorama's equator (its Milky Way) lies across the sky as the
## procedural galaxy band does (perpendicular to galaxy_axis), turned by pano_rot degrees.
static func pano_basis(sky: Dictionary, fx_d: Dictionary) -> Basis:
	var y := dir_from(float(sky.get("galaxy_az", 60.0)), float(sky.get("galaxy_el", 35.0)))
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	x = x.rotated(y, deg_to_rad(float(fx_d["pano_rot"])))
	return Basis(x, y, x.cross(y))

## How strongly the panorama shows: full at night, faint (pano_day) in daylight, in between at
## dawn and dusk; dim suns (twilight worlds) let it through; rain clouds and fog hide it.
func pano_amount(w: Dictionary) -> float:
	var night := 1.0 if TimeOfDay.is_night(time_slot) else clampf((1.25 - float(w["sun"])) / 0.9, 0.0, 1.0)
	var a := lerpf(float(fx["pano_day"]), float(fx["pano_amt"]), night)
	a *= 1.0 - float(w["rain"]) * 0.85
	a *= 1.0 - clampf(float(w["fog_density"]) * 50.0, 0.0, 0.7)
	return maxf(a, 0.0)

## Cumulus cover and cirrus for a weather: the planet's own cover on clear days, overcast in
## rain, thin and dusty in a dust storm.
func cloud_amount(key: String, w: Dictionary) -> Vector2:
	var cov := float(fx["clouds"])
	var cir := float(fx["cirrus"])
	var rain := float(w["rain"])
	if rain > 0.0:
		cov = maxf(cov + 0.5, 0.72 + rain * 0.3)
		cir = maxf(cir, 0.5)
	elif key == "dust":
		cov *= 0.45
		cir = maxf(cir, 0.45)
	elif key == "spore":
		cov = minf(cov + 0.12, 0.85)
	return Vector2(clampf(cov, 0.0, 0.97), clampf(cir, 0.0, 0.95))

## Lit and shaded cloud colours from the sun (or moon) and the sky of a graded weather entry.
static func cloud_colors(w: Dictionary, night: bool) -> Array:
	var sunc := Color(w["sun_color"])
	var k := clampf(float(w["sun"]) * 0.9, 0.12, 1.25)
	var lit := sunc.lerp(Color.WHITE, 0.45).lerp(Color(w["sky_bot"]), 0.34) * k
	var shade := Color(w.get("sky_mid", w["sky_top"])).lerp(Color(w["fog"]), 0.5).lerp(Color(0.5, 0.52, 0.58), 0.45) * (0.4 + 0.3 * k)
	if float(w["rain"]) > 0.0:
		lit = lit.lerp(Color(w["fog"]).lightened(0.35) * k, 0.6)
	if night:
		lit = Color(w.get("sky_mid", w["sky_bot"])).lerp(sunc, 0.3) * 0.95   # moonlit tops, a little lighter than the sky
		shade = Color(w["sky_top"]).lerp(Color(w["fog"]), 0.4) * 0.85
	lit.a = 1.0
	shade.a = 1.0
	return [lit, shade]

## Stars show when the sun is dim and fade under rain clouds and thick fog.
func star_amount(w: Dictionary) -> float:
	if not fx_on:
		return 0.0
	var s := float(fx["stars"]) + (1.2 - float(w["sun"])) * 0.5
	s *= 1.0 - float(w["rain"])
	s *= 1.0 - clampf(float(w["fog_density"]) * 60.0, 0.0, 0.8)
	return clampf(s, 0.0, 1.0)

func setup(p: Dictionary, quality: String) -> void:
	_mobile = RenderBudget.is_mobile()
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
	if not fx_on:
		var maps: Array = bp["body_map"]
		for i in maps.size():
			maps[i].w = 0.0   # no bump samples at low quality
	for k in bp:
		sky_mat.set_shader_parameter(k, bp[k])
	var texs := body_textures(p.get("sky", {}))
	for i in texs.size():
		if texs[i] != "" and ResourceLoader.exists(texs[i]):
			sky_mat.set_shader_parameter("body_tex%d" % i, load(texs[i]))
	sky_mat.set_shader_parameter("ring_tex", load(SKY_TEX + "rings.png"))
	var pp := pano_path(fx, quality)
	if ResourceLoader.exists(pp):
		sky_mat.set_shader_parameter("pano", load(pp))
	sky_mat.set_shader_parameter("pano_basis", pano_basis(p.get("sky", {}), fx))
	sky_mat.set_shader_parameter("pano_tint", Color(fx["pano_tint"]))
	sky_mat.set_shader_parameter("pano_pole", dir_from(float(p.get("sky", {}).get("sun_az", 215.0)) + 180.0, 50.0))
	sky_mat.set_shader_parameter("pano_spin", PANO_SPIN)
	sky_mat.set_shader_parameter("cloud_tex", load(SKY_TEX + ("clouds_low.png" if quality == "low" else "clouds.png")))
	sky_mat.set_shader_parameter("cloud_detail", 1.0 if fx_on else 0.0)
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_sky_affect = 0.35
	env.fog_sun_scatter = SUN_SCATTER if quality == "high" else 0.0
	env.ambient_light_sky_contribution = SKY_SHARE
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
	sky_mat.set_shader_parameter("star_dir", star_dir(planet, slot))
	set_weather(weather, true)

## Toward the system's star for lighting the bodies: the sun by day (zero: the light itself);
## at night the sun is below the horizon, off to the side of the bodies (about 110° from their
## mean direction), so they show gibbous phases with their terminators against the night sky.
static func star_dir(p: Dictionary, slot: String) -> Vector3:
	if not TimeOfDay.is_night(slot):
		return Vector3.ZERO
	var mean := Vector3.ZERO
	for b in p.get("sky", {}).get("bodies", []):
		mean += dir_from(float(b["az"]), float(b["el"]))
	var h := Vector3(mean.x, 0.0, mean.z)
	if h.length() < 0.01:
		var noon := TimeOfDay.sun_dir(p, "noon")
		return dir_from(noon.x + 180.0, -14.0)
	h = h.normalized()
	return (h.cross(Vector3.UP) - h * 0.35 + Vector3.DOWN * 0.22).normalized()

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
	applies += 1
	var w := _target
	_top = _top.lerp(Color(w["sky_top"]), t)
	_mid = _mid.lerp(Color(w.get("sky_mid", w["sky_top"])), t)
	_hor = _hor.lerp(Color(w["sky_bot"]), t)
	_stars = lerpf(_stars, star_amount(w), t)
	_pano = lerpf(_pano, pano_amount(w), t)
	var cl := cloud_amount(weather, w)
	_cloud = lerpf(_cloud, cl.x, t)
	_cirrus = lerpf(_cirrus, cl.y, t)
	var cc := cloud_colors(w, TimeOfDay.is_night(time_slot))
	_cloud_lit = _cloud_lit.lerp(cc[0], t)
	_cloud_shade = _cloud_shade.lerp(cc[1], t)
	sun.light_color = sun.light_color.lerp(Color(w["sun_color"]), t)
	var boost := 1.0 if TimeOfDay.is_night(time_slot) else sun_boost   # a flare does not brighten the moonlight
	sun.light_energy = lerpf(sun.light_energy, float(w["sun"]) * boost, t)
	env.ambient_light_energy = lerpf(env.ambient_light_energy, float(w["ambient"]), t)
	if is_equal_approx(env.ambient_light_sky_contribution, SKY_SHARE):   # (Nova Terra's city sets its own film light)
		env.ambient_light_color = shade_fill(_mid, _hor, env.ambient_light_energy, fill_least(planet["id"], TimeOfDay.is_night(time_slot)))
	env.fog_light_color = env.fog_light_color.lerp(Color(w["fog"]), t)
	env.fog_density = lerpf(env.fog_density, _fog_base * visibility_mult * fog_quality, t)

static func fill_least(id: String, night: bool) -> float:
	return (FILL_NIGHT if night else FILL_DAY) * float(FILL_DARK.get(id, 1.0))

## The fill's colour: the middle of the sky, less saturated, and at least `least` (linear luminance) after
## the ambient energy and the fill's share: dark red Pyro and black Nyx get the most of it.
static func shade_fill(mid: Color, hor: Color, energy: float, least: float) -> Color:
	var c := mid.lerp(hor, 0.5).srgb_to_linear()
	var grey := c.get_luminance()
	c = c.lerp(Color(grey, grey, grey), 0.35)
	var share := maxf(energy * (1.0 - SKY_SHARE), 0.01)
	var k := maxf(grey, least / share) / maxf(grey, 1e-4)
	c = Color(c.r * k, c.g * k, c.b * k).linear_to_srgb()
	c.a = 1.0
	return c

func _push_sky() -> void:
	pushes += 1
	sky_mat.set_shader_parameter("top_color", _top)
	sky_mat.set_shader_parameter("mid_color", _mid)
	sky_mat.set_shader_parameter("horizon_color", _hor)
	sky_mat.set_shader_parameter("ground_color", _top.darkened(0.5))
	sky_mat.set_shader_parameter("stars", _stars)
	sky_mat.set_shader_parameter("pano_amt", _pano)
	sky_mat.set_shader_parameter("cloud_cover", _cloud)
	sky_mat.set_shader_parameter("cirrus", _cirrus)
	sky_mat.set_shader_parameter("cloud_lit", _cloud_lit)
	sky_mat.set_shader_parameter("cloud_shade", _cloud_shade)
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
	if _mobile:   # (the same easing, in fewer, larger steps)
		_apply_acc += dt
		if _apply_acc >= 1.0 / MOBILE_APPLY_HZ - 0.001:
			_apply(clampf(_apply_acc * 0.6, 0.0, 1.0))
			_apply_acc = 0.0
	else:
		_apply(clampf(dt * 0.6, 0.0, 1.0))
	_anim += dt
	_anim_acc += dt
	if _anim_acc >= 1.0 / (MOBILE_ANIM_HZ if _mobile else ANIM_HZ):
		_anim_acc = 0.0
		_push_sky()
	if follow and particles.emitting:
		particles.global_position = follow.global_position + Vector3(0, 14, 0)
