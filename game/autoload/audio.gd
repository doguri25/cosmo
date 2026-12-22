extends Node
## Sound system (autoload "Audio", spec v3.2 §3.2).
## * Buses Master / SFX / Ambience / Music / UI, made at start-up; their volumes come from the
##   saved settings (GameState.audio) and change the moment a slider moves.
## * One-shots: a pool of 16 voices, at most 4 copies of one sound; each play picks a random
##   variant file (name, name_1, name_2 …) and jitters the pitch a little. play_at() adds
##   distance attenuation and stereo pan from the camera.
## * Loops fade in and out: planet ambience, rain and wind from the weather, the suit's breathing
##   (tied to oxygen), the laser / capture / scanner beams, the rocket suit, and positional
##   sources that world systems refresh every frame (rivers, lava).
## * In caves the "_cave" files, which have the cave's reverb baked in, replace the dry ones.
## Web: exports without threads use sample playback, which has no bus effects, so reverb is baked
## into files; stereo pan uses AudioStreamPlayer2D voices placed left / right of a fixed
## AudioListener2D, because per-channel volumes are what sample playback supports. The rules
## (attenuation, pan law, voice stealing, surfaces, mixes) are in AudioRules.

const Planets = preload("res://data/planets.gd")
const PATH := "res://assets/audio/%s.ogg"
## One-shot sounds by base name (each has its base file; tests load them all).
const SFX := ["ui_click", "ui_hover", "ui_open", "ui_close", "ui_error", "jump", "land_soft", "land_hard", "splash",
	"step_sand", "step_rock", "step_snow", "step_grass", "step_metal", "step_water",
	"laser_start", "laser_stop", "scan_done", "capture_start", "capture_stop", "capture",
	"warp_charge", "warp_jump", "warp_arrive", "warp", "thunder_near", "thunder_far", "geyser", "lava_burst",
	"hit", "warn_siren", "alarm_low_o2", "core_get",
	"creature_chirp", "creature_trill", "creature_growl", "creature_screech", "creature_rumble", "creature_shimmer", "creature_gurgle",
	"step_gravel", "step_mud", "step_ash", "step_ice",   # v4 surfaces
	"eruption_roar", "quake_rumble", "ground_crack", "wave_crash", "meteor_boom"]   # v4 disasters (boulder_roll is a loop)
const BUSES := ["SFX", "Ambience", "Music", "UI"]
const STREAM_CACHE := 64            # decoded one-shots kept ready (web sample playback decodes on first use)
const RIVER_SOUND := {"lava": "lava_loop", "plasma": "plasma_loop"}   # other river kinds are water
const RANDOM_START := ["amb", "rain", "wind", "breath", "breath_hard"]  # long beds start anywhere

var muted := false
var _music_waits := false   # the intro began with the sound off: its music starts when it comes on
var duck_db := {}                   # bus -> dB under its slider volume (v4.3: the web's underwater muffle)
var cave := false                   # "_cave" variants replace dry sounds
var started := 0                    # sounds started so far (tests)
var footsteps := 0                  # footsteps asked for so far, and the surface sound of the last (tests)
var last_footstep := ""
var recent: Array[String] = []      # files started, newest last (tests, debugging)
var rng := RandomNumberGenerator.new()
var _voices: Array[AudioStreamPlayer2D] = []
var _vname: Array[String] = []
var _vend: Array[float] = []
var _variants := {}
var _streams := {}
var _stream_order: Array[String] = []
var _last := {}
var _loops := {}
var _spots := {}
var _pending: Array = []
var _music: AudioStreamPlayer
var _listener: AudioListener2D
var _clock := 0.0
var _weather := Vector2.ZERO
var _sealed := false
var _in_world := false
var _laser_on := false
var _capture_on := false
var _alarm_cd := 0.0
var _hover_cd := 0.0
var _call_cd := 0.0
var _pan_strength := 4.0

## Players exist from construction, so calls made before the tree is ready are safe.
func _init() -> void:
	rng.randomize()
	# a source half a screen width off-centre is fully panned (see AudioRules.engine_pan)
	_pan_strength = 1.0 / (0.5 * float(ProjectSettings.get_setting("audio/general/2d_panning_strength", 0.5)))
	_listener = AudioListener2D.new()
	add_child(_listener)
	_listener.make_current()   # takes effect when the autoload enters the tree
	for i in AudioRules.VOICES:
		_voices.append(_new_player())
		_vname.append("")
		_vend.append(0.0)
	_music = AudioStreamPlayer.new()
	_music.bus = "Music"
	_music.volume_db = -6.0
	add_child(_music)

func _ready() -> void:
	_make_buses()
	Events.hazard_warning.connect(func(_id, _s, _t): play("warn_siren", -6.0))
	Events.screen_flash.connect(func(_c, s): if s >= 0.35: play("hit", -4.0))
	Events.planet_loaded.connect(func(id): ambience(id))
	GameState.died.connect(func(_c): play("alarm_low_o2"))
	GameState.audio_changed.connect(apply_settings)
	apply_settings()

func _make_buses() -> void:
	for b in BUSES:
		if AudioServer.get_bus_index(b) == -1:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, &"Master")

## Bus volumes and mute from GameState.audio (sliders 0..1; UI clicks follow the effects slider),
## each bus turned down by its duck_db.
func apply_settings() -> void:
	var a: Dictionary = GameState.audio
	muted = a.get("muted", false) == true
	AudioServer.set_bus_mute(0, muted)
	if _music_waits and not muted:
		_music_waits = false
		_music.play()
	AudioServer.set_bus_volume_db(0, AudioRules.slider_db(float(a.get("master", 1.0))))
	for pair in [["SFX", "sfx"], ["UI", "sfx"], ["Ambience", "ambience"], ["Music", "music"]]:
		var i := AudioServer.get_bus_index(pair[0])
		if i >= 0:
			AudioServer.set_bus_volume_db(i, AudioRules.slider_db(float(a.get(pair[1], 1.0))) + float(duck_db.get(pair[0], 0.0)))

## v4.3: turns a bus down by db (< 0) on top of the sound settings; 0 lifts it. A settings change
## while it is down keeps it down at the new volume, and lifting it gives the settings' volume.
func duck(bus: String, db: float) -> void:
	if db == 0.0:
		duck_db.erase(bus)
	else:
		duck_db[bus] = db
	apply_settings()

func _new_player() -> AudioStreamPlayer2D:
	var p := AudioStreamPlayer2D.new()
	p.attenuation = 0.0              # distance is handled by AudioRules
	p.max_distance = 1.0e6
	p.panning_strength = _pan_strength
	p.bus = "SFX"
	add_child(p)
	return p

## Puts a player where the 2D panner produces AudioRules.pan_gains(pan), at volume db.
func _place(p: AudioStreamPlayer2D, pan: float, db: float) -> void:
	var e := AudioRules.engine_pan(pan)
	var w := get_viewport().get_visible_rect().size.x if is_inside_tree() else 1000.0
	p.position = _listener.position + Vector2(e.x * 0.5 * w, 0.0)
	p.volume_db = clampf(db + linear_to_db(e.y), -80.0, 24.0)

## The camera's transform (the listener for play_at); identity when there is no 3D camera.
func listener_transform() -> Transform3D:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return cam.global_transform if cam else Transform3D.IDENTITY

# ------------------------------------------------------------------ one-shots
func play(name: String, db: float = 0.0, pitch_jitter: float = 0.06) -> void:
	_start(name, db, 0.0, pitch_jitter, 1.0)

## A one-shot at a world position: quieter with distance, panned toward its side, skipped when
## out of range (max_dist < 0: AudioRules.range_of(name)).
func play_at(name: String, world_pos: Vector3, db: float = 0.0, max_dist: float = -1.0) -> void:
	var lt := listener_transform()
	var md := max_dist if max_dist > 0.0 else AudioRules.range_of(name)
	var d := lt.origin.distance_to(world_pos)
	if AudioRules.audible(d, md):
		_start(name, db + AudioRules.attenuation_db(d, md), AudioRules.pan_for(lt, world_pos), 0.06, 1.0)

func _start(name: String, db: float, pan: float, jitter: float, pitch: float) -> bool:
	if muted:
		return false
	var file := _pick(name)
	var s := _stream(file) if file != "" else null
	if s == null:
		return false
	var i := AudioRules.pick_voice(voices(), name, AudioRules.MAX_SAME)
	var p := _voices[i]
	if p == null:   # quitting
		return false
	p.stop()
	p.stream = s
	p.bus = AudioRules.bus_for(name)
	p.pitch_scale = maxf(0.05, pitch * (1.0 + rng.randf_range(-jitter, jitter)))
	_place(p, pan, db)
	p.play()
	_vname[i] = name
	_vend[i] = _clock + s.get_length() / p.pitch_scale
	started += 1
	recent.append(file)
	if recent.size() > 32:
		recent.pop_front()
	return true

## Pool state: [{busy, name, started}] (busy = still sounding).
func voices() -> Array:
	var out := []
	for i in _voices.size():
		out.append({"busy": _clock < _vend[i], "name": _vname[i], "started": _vend[i]})
	return out

## A file for a sound: the cave version in caves when there is one, a random variant otherwise.
func _pick(name: String) -> String:
	var list := variants(name + "_cave") if cave else PackedStringArray()
	if list.is_empty():
		list = variants(name)
	var f := AudioRules.pick_variant(list, rng, _last.get(name, ""))
	_last[name] = f
	return f

func variants(name: String) -> PackedStringArray:
	if not _variants.has(name):
		_variants[name] = AudioRules.variant_names(name, func(n): return ResourceLoader.exists(PATH % n))
	return _variants[name]

func _stream(file: String) -> AudioStream:
	if _streams.has(file):
		_stream_order.erase(file)
		_stream_order.append(file)
		return _streams[file]
	if file == "" or not ResourceLoader.exists(PATH % file):
		return null
	var s: AudioStream = load(PATH % file)
	_streams[file] = s
	_stream_order.append(file)
	if _stream_order.size() > STREAM_CACHE:
		_streams.erase(_stream_order.pop_front())   # a voice still playing it keeps its own reference
	return s

# ------------------------------------------------------------------ game sounds
func footstep(surface: String, db: float = 0.0) -> void:
	last_footstep = surface if AudioRules.SURFACES.has(surface) else "rock"
	footsteps += 1
	play("step_" + last_footstep, -13.0 + db, 0.08)

## Touch-down after a jump or fall; strength 0..1 (AudioRules.land_strength).
func land(strength: float, surface: String = "rock") -> void:
	if surface == "water" and strength > 0.3:
		play("splash", -10.0 + strength * 6.0)
	if strength >= 0.5:
		play("land_hard", -8.0 + (strength - 0.5) * 6.0, 0.05)
	else:
		play("land_soft", -14.0 + strength * 8.0, 0.08)
	footstep(surface, -2.0)

## Laser beam: a start burst, the beam loop while held (with a sizzle while it hits), a stop burst.
func laser(on: bool, hitting: bool = false) -> void:
	if on and not _laser_on:
		play("laser_start", -7.0, 0.03)
	elif not on and _laser_on:
		play("laser_stop", -8.0, 0.03)
	_laser_on = on
	_set_loop("laser", "laser_loop", 1.0 if on else 0.0, 6.0 if on else 16.0, -9.0)
	_set_loop("sizzle", "laser_sizzle_loop", 1.0 if on and hitting else 0.0, 8.0, -13.0)

## Capture beam held on a creature: start whoosh, stasis hum, stop whoosh (success: play("capture")).
func capture_beam(on: bool) -> void:
	if on and not _capture_on:
		play("capture_start", -9.0, 0.03)
	elif not on and _capture_on:
		play("capture_stop", -11.0, 0.03)
	_capture_on = on
	_set_loop("capture", "capture_loop", 1.0 if on else 0.0, 4.0 if on else 10.0, -13.0)

func scanning(on: bool) -> void:
	_set_loop("scan", "scan_loop", 1.0 if on else 0.0, 12.0, -15.0)

func rocket(on: bool) -> void:
	_set_loop("rocket", "rocket_loop", 1.0 if on else 0.0, 8.0, -11.0)

## Lightning at a world position: the flash is instant, the thunder arrives d / 343 m/s later.
func thunder_at(pos: Vector3) -> void:
	var lt := listener_transform()
	var d := lt.origin.distance_to(pos)
	_pending.append({"t": AudioRules.thunder_delay(d), "name": AudioRules.thunder_variant(d),
		"db": AudioRules.thunder_db(d) - 1.0, "pan": AudioRules.pan_for(lt, pos)})

## A loud far-carrying sound (sonic boom, eruption, quake) at a world position: like thunder,
## it reaches you d / 343 m/s after the light (spec v4 §4: "빛 먼저, 소리 나중"), quieter and
## panned by distance; max_dist: beyond this it is not heard at all.
func boom_at(name: String, pos: Vector3, db: float = 0.0, max_dist: float = 3000.0) -> void:
	var lt := listener_transform()
	var d := lt.origin.distance_to(pos)
	if d >= max_dist:
		return
	_pending.append({"t": AudioRules.thunder_delay(d), "name": name,
		"db": db + AudioRules.thunder_db(d), "pan": AudioRules.pan_for(lt, pos)})

## A creature's call (rate-limited across all creatures). Big animals sound deeper.
func creature_call(species: Dictionary, pos: Vector3) -> void:
	if _call_cd > 0.0:
		return
	var name := AudioRules.voice_for(species)
	var lt := listener_transform()
	var d := lt.origin.distance_to(pos)
	var md := AudioRules.range_of(name)
	if not AudioRules.audible(d, md):
		return
	var pitch := clampf(1.0 / sqrt(float(species.get("scale", 1.0))), 0.6, 1.3)
	if _start(name, -4.0 + AudioRules.attenuation_db(d, md), AudioRules.pan_for(lt, pos), 0.08, pitch):
		_call_cd = 1.5

## The warp jump: engine charge now, the jump and the arrival when the warp screen's phases
## start (jump_at / arrive_at, seconds; defaults guess them from the total).
func warp_sequence(total: float, jump_at: float = -1.0, arrive_at: float = -1.0) -> void:
	var jump := jump_at if jump_at >= 0.0 else minf(1.0, total * 0.3)
	var arrive := arrive_at if arrive_at >= 0.0 else maxf(total - 1.2, jump + 0.4)
	play("warp_charge", -3.0, 0.0)
	_pending.append({"t": jump, "name": "warp_jump", "db": -3.0, "pan": 0.0})
	_pending.append({"t": arrive, "name": "warp_arrive", "db": -3.0, "pan": 0.0})

## Plays one warp phase ("charge", "jump", "arrive") now and drops the rest of the sequence
## (skipping the warp screen goes straight to the arrival).
func warp_phase(phase: String) -> void:
	_pending = _pending.filter(func(e): return not String(e["name"]).begins_with("warp"))
	play("warp_" + phase, -3.0, 0.0)

func ui_hover() -> void:
	if _hover_cd > 0.0:
		return
	_hover_cd = 0.05
	play("ui_hover", -24.0, 0.03)

func set_weather(planet: Dictionary, key: String) -> void:
	_weather = AudioRules.weather_mix(planet, key)

func weather_now() -> Vector2:
	return _weather

## A looping source at a world position (river, lava), kept alive by calling this every frame;
## it fades out shortly after the calls stop. radius: half width of an extended source.
func spot(key: String, name: String, pos: Vector3, db: float = 0.0, max_dist: float = 90.0, radius: float = 0.0) -> void:
	_spots[key] = {"name": name, "pos": pos, "db": db, "max": max_dist, "r": radius, "seen": _clock}

func river_sound(kind: String) -> String:
	return RIVER_SOUND.get(kind, "river_loop")

func pending() -> Array:
	return _pending.duplicate(true)

# ------------------------------------------------------------------ beds
func ambience(planet_id: String, in_cave: bool = false) -> void:
	_music.stop()
	_music_waits = false
	for k in ["laser", "sizzle", "capture", "scan", "rocket"]:   # a new scene: no beam left humming
		if _loops.has(k):
			_loops[k]["target"] = 0.0
	_laser_on = false
	_capture_on = false
	cave = in_cave
	_in_world = true
	_sealed = not bool(Planets.get_planet(planet_id).get("breathable", true))
	var name := "amb_" + planet_id
	if in_cave and not variants(name + "_cave").is_empty():
		name += "_cave"
	_set_loop("amb", name if not variants(name).is_empty() else "", 1.0, 0.5, -9.0)

func music_intro() -> void:
	stop_all()
	_music.stream = _stream("music_intro")
	_music_waits = muted and _music.stream != null
	if not muted and _music.stream:
		_music.play()

func stop_all() -> void:
	_music.stop()
	_music_waits = false
	for key in _loops:
		var l: Dictionary = _loops[key]
		(l["p"] as AudioStreamPlayer2D).stop()
		l["cur"] = 0.0
		l["target"] = 0.0
	_pending.clear()
	_spots.clear()
	_in_world = false
	_laser_on = false
	_capture_on = false
	cave = false

## Stops every voice, loop and the music and drops the decoded streams (tests; quitting).
## The players are replaced (loops are made again on demand): a stopped 2D player keeps its
## last playback until it plays again.
func silence(renew: bool = true) -> void:
	stop_all()
	for i in _voices.size():
		_voices[i].stop()
		_voices[i].free()
		_voices[i] = _new_player() if renew else null
		_vend[i] = 0.0
	for key in _loops:
		(_loops[key]["p"] as AudioStreamPlayer2D).stop()
		(_loops[key]["p"] as Node).free()
	_loops.clear()
	_music.stop()
	_music.stream = null
	_streams.clear()
	_stream_order.clear()

func _exit_tree() -> void:
	silence(false)

func loop_target(key: String) -> float:
	return float(_loops[key]["target"]) if _loops.has(key) else 0.0

func loop_name(key: String) -> String:
	return String(_loops[key]["name"]) if _loops.has(key) else ""

func _loop(key: String) -> Dictionary:
	if not _loops.has(key):
		_loops[key] = {"p": _new_player(), "name": "", "db": 0.0, "cur": 0.0, "target": 0.0, "rate": 4.0, "pan": 0.0}
	return _loops[key]

## Sets a loop's stream and target loudness (linear 0..1); _process fades it there at `rate`/s.
func _set_loop(key: String, name: String, gain: float, rate: float, db: float, pan: float = 0.0) -> void:
	var l := _loop(key)
	if name != l["name"]:
		var p: AudioStreamPlayer2D = l["p"]
		p.stop()
		l["name"] = name
		l["cur"] = 0.0
		var s := _stream(name)
		if s is AudioStreamOggVorbis:
			s.loop = true
		p.stream = s
		p.bus = AudioRules.bus_for(name)
	l["target"] = clampf(gain, 0.0, 1.0)
	l["rate"] = rate
	l["db"] = db
	l["pan"] = pan

func _process(dt: float) -> void:
	_clock += dt
	_alarm_cd -= dt
	_hover_cd -= dt
	_call_cd -= dt
	var alive := _in_world and not GameState.dead
	if alive and GameState.oxygen < 25.0 and GameState.oxygen > 0.0 and _alarm_cd <= 0.0:
		_alarm_cd = 3.0
		play("alarm_low_o2", -8.0)
	var br := AudioRules.breath_mix(GameState.oxygen, _sealed) if alive else Vector2.ZERO
	_set_loop("breath", "breath_loop", br.x, 0.8, -21.0)
	_set_loop("breath_hard", "breath_hard_loop", br.y, 0.8, -12.0)
	var wx := _weather if _in_world and not cave else Vector2.ZERO
	_set_loop("rain", "rain_loop", wx.x, 0.3, -6.0)
	_set_loop("wind", "wind_loop", wx.y, 0.3, -9.0)
	_update_spots()
	for e in _pending.duplicate():
		e["t"] -= dt
		if e["t"] <= 0.0:
			_pending.erase(e)
			_start(e["name"], e["db"], e["pan"], 0.02, 1.0)
	_update_loops(dt)

func _update_spots() -> void:
	var lt := listener_transform()
	for key in _spots.keys():
		var s: Dictionary = _spots[key]
		var k: String = "spot:" + key
		if _clock - float(s["seen"]) > 0.5:
			_set_loop(k, s["name"], 0.0, 2.0, s["db"])
			if _loops[k]["cur"] <= 0.0:
				_spots.erase(key)
			continue
		var d := maxf(0.0, lt.origin.distance_to(s["pos"]) - float(s["r"]))
		var g := db_to_linear(AudioRules.attenuation_db(d, s["max"], 6.0)) if d < float(s["max"]) else 0.0
		var pan := AudioRules.pan_for(lt, s["pos"]) * clampf(d / maxf(float(s["r"]), 1.0), 0.0, 1.0)
		_set_loop(k, s["name"], g, 1.5, s["db"], pan)

func _update_loops(dt: float) -> void:
	for key in _loops:
		var l: Dictionary = _loops[key]
		var p: AudioStreamPlayer2D = l["p"]
		l["cur"] = move_toward(l["cur"], l["target"], l["rate"] * dt)
		if l["cur"] <= 0.0005 or p.stream == null:
			if p.playing:
				p.stop()
			continue
		_place(p, l["pan"], l["db"] + linear_to_db(l["cur"]))
		if not p.playing:
			p.play(rng.randf() * p.stream.get_length() if key in RANDOM_START else 0.0)
