class_name HazardDirector
extends Node3D
## World hook that runs a planet's science hazards (spec §4.6): zone hazards from the layout,
## timed events with warnings, strike events with ground markers, river surges, visuals,
## and first-exposure science notes. exposure() is the pure, testable core.

const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")

## weather key a planet switches to while an event is active
## Zone types that reuse another zone's visuals.
const ZONE_LOOK := {"gravity_anomaly_lumen": "gravity_anomaly", "ground_collapse": "sinkhole", "temple_collapse": "sinkhole",
	"abyss_spores": "cave_spores", "lumen_radiation": "gravity_anomaly",
	"sea_cave_surge": "cave_flood", "sanctum_hum": "gravity_anomaly"}
## Bombs thrown by a volcano farther than this come into view this far from their target, mid-flight.
const BOMB_REACH := 110.0
## Rock shade (spec §4.6 "바위 그늘"): a scattered rock at least this big (collider radius, m)
## shades a strip this deep behind it, on the side away from the sun, from flares and heat.
const SHADE_ROCK_R := 2.0
const SHADE_REACH_MIN := 1.5   # a sliver of shade right behind the rock even at a high sun
## Burning trees (spec §4.6 "번개 맞은 거목은 불탄다"): an "ignites" strike this close to a giant
## tree sets it on fire for FIRE_SEC; within FIRE_R the fire burns the suit (heat channel).
const TREE_IGNITE_R := 4.0
const TREE_ATTRACT_R := 14.0   # lightning seeks a giant tree this close to the player
const FIRE_SEC := 8.0
const FIRE_R := 5.0
const FIRE_DPS := 6.0
const EVENT_WEATHER := {"acid_rain": "rain", "sandstorm": "dust", "spore_fog": "dust", "magnetic_storm": "spore", "lightning": "spore", "radiation_burst": "spore"}

var world: Node = null
var defs: Array = []
var zones: Array = []                 # [{type, c: Vector2, r, len, angle}]
var events := {}                      # id -> HazardEvent
var _strikes: Array = []              # pending impacts
var _wind := Vector3.ZERO
var _slow := 1.0                      # the zones' slow going (v4.8: given with the wind, _physics_process)
var _strike_timer := {}
var _zone_inside := {}
var _glitch := false
var _sink := 0.0
var _last_jumps := 0
var _still := 0.0
var _ice_body: StaticBody3D = null
var ice_breaks := 0
var _dunk := 0.0
var crevasse_markers: Array = []
var _prewarned := {}
var _pod_cover := false               # v4.6: the pod's shield extension has worn for the threat under way
const RADAR_LEAD := 5.0               # v4.6: the AI radar's early warning (s) at its range ×2 (Lv4)
var _geyser_fx := []
var _crystal_lights := []
var _heave_fx := []                   # [light, gas] per heaving zone
var _t := 0.0
var _shaded := false
var trees: Array = []                 # Vector2 xz of giant trees (alien_tree_* props)
var fires: Array = []                 # [{pos: Vector3, t, light: OmniLight3D, fx: [CPUParticles3D]}]
var _far_thunder := 4.0               # seconds to the next distant lightning while a storm is on
var disasters := {}                   # event id -> Disaster (v4 natural disasters, spec §4)
const STRIKE_WARN := 2.5              # s an impact is marked when the data gives no strike_warn

# ------------------------------------------------------------------ configuration
func configure(def_list: Array, zone_list: Array) -> void:
	defs = def_list
	zones = []
	for z in zone_list:
		var zz: Dictionary = z.duplicate()
		zz["c"] = Vector2(float(z["c"][0]), float(z["c"][1]))
		zones.append(zz)
	events.clear()
	for id in disasters:
		disasters[id].queue_free()
	disasters.clear()
	var i := 0
	for d in defs:
		if d["kind"] == "event":
			var ev := HazardEvent.new(d, hash(d["id"]) + i)
			ev.state_changed.connect(func(s): _on_state(d, s))
			events[d["id"]] = ev
			if d.has("disaster"):   # v4 natural disasters (spec §4): a module per event
				var dis := Disaster.make(d)
				if dis != null:
					add_child(dis)
					disasters[d["id"]] = dis
					if world != null:
						dis.setup(self, world)
		i += 1

func setup(w: Node) -> void:
	world = w
	var list: Array = Regions.hazards_for(w.planet_id, Regions.region_of(w))   # v4 §7: the region's hazards
	if list.is_empty():
		queue_free()
		return
	name = "HazardDirector"
	configure(list, w.layout.get("hazard_zones", []))
	_build_zone_visuals()
	var props = w.get("props")
	if props != null:
		for c in props.colliders:
			if String(c.get("model", "")).begins_with("alien_tree"):
				trees.append(Vector2(c["x"], c["z"]))

## Events that drop marked impacts near the player: scope "strikes", and meteor disasters
## whatever their scope (a Lyra entry may give a meteor shower only its strike fields).
static func is_strikes(d: Dictionary) -> bool:
	return d.get("scope", "") == "strikes" or d.get("disaster", "") == "meteor"

## The disaster module of an event (null when it has no "disaster" field).
func disaster(id: String) -> Disaster:
	return disasters.get(id)

## Whether feet stand on the thin ice: in its zone and at the lake's level (v4.8: the zone's circle also
## takes in the shore, up to 10 m above the ice).
func on_thin_ice(feet: Vector3) -> bool:
	return world != null and zone_intensity("thin_ice", feet) > 0.0 and absf(feet.y - world.hf.water_level) < 1.2

## Ground changed by a hazard at pos (TerrainSurface): thin ice is ice, ash fall coats with ash.
func surface_override(pos: Vector3) -> String:
	if _ice_body != null and on_thin_ice(pos):
		return "ice"
	for id in disasters:
		var s: String = disasters[id].surface_override(pos)
		if s != "":
			return s
	return ""

## Extra seconds of warning: archaeologists sense hazards 50% earlier; the AI radar adds 5 s at its
## range ×2 (Lv4), in proportion to its range at the other levels (v4.6).
static func warning_lead(warn_sec: float) -> float:
	var lead := warn_sec * maxf(0.0, float(GameState.role().get("detect_mult", 1.0)) - 1.0)
	lead += RADAR_LEAD * maxf(0.0, GameState.gear("exp_radar") - 1.0)
	return lead

func event(id: String) -> HazardEvent:
	return events.get(id)

## A hazard is on its way or here (warned or active): what the explorer takes shelter from.
func _threatened() -> bool:
	for id in events:
		var ev: HazardEvent = events[id]
		if ev.is_warning() or ev.is_active():
			return true
	return false

## Brings the next disaster of a kind closer (spec v4 §5: the tide chorister's song stirs the sea):
## a waiting event of that kind starts its warning within `within` seconds.
func hasten(kind: String, within: float) -> int:
	var n := 0
	for id in events:
		var ev: HazardEvent = events[id]
		if ev.def.get("disaster", "") == kind and ev.state == HazardEvent.IDLE and ev.timer > within:
			ev.timer = within
			n += 1
	return n

## The share of a channel's damage the explorer's gear lets through (GameState.resist_factor: by the
## gear's level, nothing off when it is broken). blow: a single hit (wears the suit as 2 s of cutting).
func resist(dmg: String, blow: bool = false) -> float:
	return GameState.resist_factor(dmg, blow)

func zone_intensity(type: String, pos: Vector3) -> float:
	var best := 0.0
	for z in zones:
		if z["type"] != type:
			continue
		var d := Vector2(pos.x, pos.z).distance_to(z["c"])
		var r := float(z["r"])
		if z.has("len"):  # crevasse: elongated
			var a := deg_to_rad(float(z["angle"]))
			var rel: Vector2 = Vector2(pos.x, pos.z) - z["c"]
			var along := absf(rel.dot(Vector2(cos(a), sin(a))))
			var across := absf(rel.dot(Vector2(-sin(a), cos(a))))
			if along < float(z["len"]) * 0.5 and across < 6.0:
				best = maxf(best, 1.0)
			continue
		if d < r:
			best = maxf(best, 1.0 - d / r * 0.5)
	return best

# ------------------------------------------------------------------ pure exposure
## True when pos stands in the shade of a big rock: within shade_length() of its far side, on the
## side away from the sun (to_sun = unit vector toward the sun), inside the rock's shadow strip.
## rocks = PropsScatter colliders [{x, z, r}].
static func in_rock_shade(pos: Vector3, rocks: Array, to_sun: Vector3) -> bool:
	var away := -Vector2(to_sun.x, to_sun.z)
	if away.length() < 0.05:
		return false   # sun overhead: no shade to the side
	away = away.normalized()
	var elev := rad_to_deg(asin(clampf(to_sun.normalized().y, -1.0, 1.0)))
	for c in rocks:
		var r := float(c["r"])
		if r < SHADE_ROCK_R:
			continue
		var rel := Vector2(pos.x - float(c["x"]), pos.z - float(c["z"]))
		var along := rel.dot(away)
		if along > 0.0 and along < r + shade_length(r, elev) and absf(rel.cross(away)) < r * 0.9:
			return true
	return false

## How far a rock of radius r (about 1.6 r tall) throws its shade past its far side for a sun at
## elev degrees (v3.2 §1.4): long at dawn and dusk, a sliver at a high noon sun.
static func shade_length(r: float, elev_deg: float) -> float:
	var t := tan(deg_to_rad(clampf(elev_deg, 1.0, 89.0)))
	return clampf(r * 1.6 / t, SHADE_REACH_MIN, r * 6.0)

## Sunlight hazards (flares, heat) that rock shade blocks; rain, gas and wind still reach you.
static func blocked_by_shade(d: Dictionary) -> bool:
	return d.get("flare", false) or d["dmg"] == "heat"

## A global flare / heat event is active (only then is it worth looking for rock shade).
func _sun_hazard_active() -> bool:
	for id in events:
		var ev: HazardEvent = events[id]
		if ev.is_active() and ev.def["scope"] == "global" and blocked_by_shade(ev.def):
			return true
	return false

## On the night side the planet itself stands between the player and its star (v3.1 review).
func night_side() -> bool:
	return world != null and world.get("sky") != null and TimeOfDay.is_night(world.sky.time_slot)

## Per-second effects at pos. sheltered = inside the pod shield / cave / under cover;
## shaded = in a big rock's shade (blocks only global flare / heat events).
func exposure(pos: Vector3, sheltered: bool, shaded: bool = false) -> Dictionary:
	var res := {"suit": 0.0, "o2": 0.0, "slow": 1.0, "sink": 0.0, "gravity": 1.0, "visibility": 1.0, "hud": false, "push_up": 0.0, "causes": []}
	for d in defs:
		var id: String = d["id"]
		if d["kind"] == "zone":
			var k := zone_intensity(id, pos)
			if k <= 0.0:
				continue
			if id == "thin_ice":
				if not on_thin_ice(pos):
					continue
				res["slow"] = minf(res["slow"], float(d.get("slow", 1.0)) + (0.0 if _dunk > 0.0 else 0.3))
				if _dunk <= 0.0:
					continue
			if d.has("gravity_min"):
				var g := lerpf(float(d["gravity_min"]), float(d["gravity_max"]), 0.5 + 0.5 * sin(_t * 0.7 + pos.x * 0.04 + pos.z * 0.03))
				res["gravity"] = g
			if d.has("slow"):
				res["slow"] = minf(res["slow"], float(d["slow"]))
			if d.has("sink"):
				res["sink"] = float(d["sink"])
			if d.has("visibility"):
				res["visibility"] = maxf(res["visibility"], float(d["visibility"]))
		else:
			var ev: HazardEvent = events[id]
			if not ev.is_active():
				continue
			var scope: String = d["scope"]
			if is_strikes(d) or scope == "river":
				continue
			if d.has("visibility"):
				res["visibility"] = maxf(res["visibility"], float(d["visibility"]))
			if d.get("hud_glitch", false):
				res["hud"] = true
			if scope == "global" and (sheltered or (shaded and blocked_by_shade(d)) or (d.get("source", "") == "star" and night_side())):
				continue
			if scope == "zones" and zone_intensity(id, pos) <= 0.0:
				continue
		if d.get("burst", false) or (float(d["suit"]) <= 0.0 and float(d["o2"]) <= 0.0):
			continue
		var r := resist(d["dmg"])
		res["suit"] += float(d["suit"]) * r
		res["o2"] += float(d["o2"]) * r
		res["causes"].append(d["name"])
	for id in disasters:   # v4: ash fall and the like (resistances already applied)
		var e: Dictionary = disasters[id].exposure(pos, sheltered)
		res["suit"] += float(e.get("suit", 0.0))
		res["o2"] += float(e.get("o2", 0.0))
		res["visibility"] = maxf(res["visibility"], float(e.get("visibility", 1.0)))
		res["causes"].append_array(e.get("causes", []))
	return res

func strike_damage(d: Dictionary, impact: Vector3, player_pos: Vector3) -> float:
	if Vector2(impact.x - player_pos.x, impact.z - player_pos.z).length() > float(d["strike_radius"]):
		return 0.0
	return float(d["suit"]) * resist(d["dmg"], true)

## The first time a hazard is met its own lens quiz waits in the academy, even when its
## science note was already read for another hazard (spec v3.1 §6.7).
static func first_meet(hazard_id: String, note_id: String) -> void:
	if hazard_id == "" or GameState.seen_notes.has("met:" + hazard_id):
		return
	GameState.seen_notes["met:" + hazard_id] = true
	GameState.queue_quiz("hazard:" + hazard_id)

func note_once(note_id: String, hazard_id: String = "") -> void:
	first_meet(hazard_id, note_id)
	if GameState.seen_notes.has(note_id):
		return
	GameState.seen_notes[note_id] = true
	Events.science_note.emit(note_id)

# ------------------------------------------------------------------ runtime
func _on_state(d: Dictionary, s: int) -> void:
	if world == null:
		return
	var id: String = d["id"]
	var near: bool = d["scope"] != "zones" or (world.player != null and _near_zone(id, world.player.global_position, 60.0))
	var dis: Disaster = disasters.get(id)
	if dis != null:
		dis.on_state(s)   # first: a quake sets the warning to its P–S gap
	match s:
		HazardEvent.WARNING:
			var text: String = dis.warn_text(d["warn_text"]) if dis != null else d["warn_text"]
			# after an early warning the banner still moves on to a disaster's own warning (the
			# quake's P–S countdown, the tsunami's height to reach): it must not stay hidden (v4.1)
			if near and (not _prewarned.get(id, false) or text != d["warn_text"]):
				Events.hazard_warning.emit(id, events[id].timer if dis != null else float(d["warn_sec"]), text)
				Events.say(text)
				note_once(d["note_id"], d["id"])
		HazardEvent.ACTIVE:
			if near:
				Events.hazard_started.emit(id)
			if _weather_of(d) != "" and world.sky:
				world.sky.set_weather(_weather_of(d))
				world.sky.locked = true
			if d.get("flare", false) and world.sky:
				world.sky.sun_boost = 2.2
				Events.screen_flash.emit(Color(1.0, 0.7, 0.3) if d["dmg"] == "radiation" and id != "radiation_burst" and id != "pulsar_burst" else Color(0.8, 0.5, 1.0), 0.5)
			if is_strikes(d):
				_strike_timer[id] = 0.5
			if d.has("impulse_up") and world.player and zone_intensity(id, world.player.global_position) > 0.0:
				world.player.add_impulse(Vector3(0, float(d["impulse_up"]), 0))
		HazardEvent.COOLDOWN:
			_prewarned[id] = false
			if world.sky:
				_restore_weather(id)

## When an event ends, keep whatever weather another still-active event needs.
## Sky weather an event holds while active ("weather" field; older ids via EVENT_WEATHER).
func _weather_of(d: Dictionary) -> String:
	return d.get("weather", EVENT_WEATHER.get(d["id"], ""))

## Wind vector (m/s) blowing on the player this frame (terminator winds).
func wind_now() -> Vector3:
	return _wind

## View shake (m) an event causes at pos: "shake" while active, "warn_shake" rising through the
## warning (the geyser's ground tremor). Zone-scoped events only shake near their zones.
func shake_of(d: Dictionary, pos: Vector3) -> float:
	var ev: HazardEvent = events[d["id"]]
	var amp := 0.0
	if ev.is_active():
		amp = float(d.get("shake", 0.0)) * ev.intensity()
	elif ev.is_warning():
		var left := clampf(ev.timer / maxf(1.0, float(d["warn_sec"])), 0.0, 1.0)
		amp = float(d.get("warn_shake", 0.0)) * (0.4 + 0.6 * (1.0 - left))
	if amp > 0.0 and d["scope"] == "zones" and not _near_zone(d["id"], pos, 25.0):
		return 0.0
	return amp

func _restore_weather(ended: String) -> void:
	var sky = world.sky
	var still_flare := false
	var still_weather := ""
	for id in events:
		if id == ended or not events[id].is_active():
			continue
		if events[id].def.get("flare", false):
			still_flare = true
		if _weather_of(events[id].def) != "":
			still_weather = _weather_of(events[id].def)
	if events[ended].def.get("flare", false) and not still_flare:
		sky.sun_boost = 1.0
	if _weather_of(events[ended].def) == "":
		return
	if still_weather != "":
		sky.set_weather(still_weather)
	else:
		sky.resume_after_hazard()

func _near_zone(id: String, pos: Vector3, margin: float) -> bool:
	for z in zones:
		if z["type"] == id and Vector2(pos.x, pos.z).distance_to(z["c"]) < float(z["r"]) + margin:
			return true
	return false

func _process(dt: float) -> void:
	if world == null or world.player == null:
		return
	_t += dt
	for id in events:
		var ev: HazardEvent = events[id]
		ev.tick(dt)
		# early warning (archaeologist / AI radar)
		if ev.state == HazardEvent.IDLE and not _prewarned.get(id, false):
			var lead := warning_lead(float(ev.def["warn_sec"]))
			if lead > 0.0 and ev.timer <= lead:
				var d: Dictionary = ev.def
				if d["scope"] != "zones" or (world.player != null and _near_zone(id, world.player.global_position, 60.0)):
					_prewarned[id] = true
					Events.hazard_warning.emit(id, ev.timer + float(d["warn_sec"]), "조기 경보 · " + d["warn_text"])
					note_once(d["note_id"], d["id"])
	var pl: Player = world.player
	var pos := pl.global_position
	var feet := pos - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0)
	var sheltered: bool = world.player_shelter_at(pos) or world.in_cave()
	# v4.6: taking shelter in the pod's extended shield while a hazard threatens wears it (4 % at Lv1):
	# once a threat (stepping in and out at its edge is one shelter), and only in the ring the extension
	# adds (inside the pod's own 8 m the extension is not used)
	# v4.7: the radius is read before the wear and held for the threat (world.pod_cover_r): the shelter
	# that wears the extension out still covers the explorer until the threat is over
	var threat := _threatened()
	var holds: bool = "pod_cover_r" in world
	if not threat:
		_pod_cover = false
		if holds:
			world.pod_cover_r = 0.0
	elif not _pod_cover and sheltered and world.has_method("in_pod_ring") and world.in_pod_ring(pos):
		if holds:
			world.pod_cover_r = GameState.gear("pod_shield")
		GameState.wear("pod_shield", 1.0)
		_pod_cover = true
	# river surges
	if world.has_meta("river"):
		var river: River = world.get_meta("river")
		for d in defs:
			if d["kind"] == "event" and d["scope"] == "river":
				river.surge = move_toward(river.surge, events[d["id"]].intensity(), dt * 0.35)
	# strikes
	for d in defs:
		if d["kind"] == "event" and is_strikes(d) and events[d["id"]].is_active():
			_strike_timer[d["id"]] = _strike_timer.get(d["id"], 0.0) - dt
			if _strike_timer[d["id"]] <= 0.0:
				_strike_timer[d["id"]] = float(d["strike_every"]) * randf_range(0.7, 1.3)
				_spawn_strike(d, pos, pl)
	for s in _strikes.duplicate():
		s["t"] -= dt
		var ring: Node3D = s["marker"]
		ring.scale = Vector3.ONE * (1.0 + 0.15 * sin(_t * 18.0))
		if s.has("bomb"):
			var warn := float(s["def"].get("strike_warn", STRIKE_WARN))
			var te := clampf(warn - s["t"], 0.0, warn)
			if s.has("line"):   # a meteor: straight in on its slanted path
				(s["bomb"] as Node3D).position = (s["from"] as Vector3).lerp(s["pos"], te / warn)
			elif s.has("from"):
				(s["bomb"] as Node3D).position = bomb_arc(s["from"], s["pos"], float(s["g"]), warn, te)
			else:
				(s["bomb"] as Node3D).position.y = s["pos"].y + float(s["h0"]) * (1.0 - (te / warn) * (te / warn))
		if s["t"] <= 0.0:
			_impact(s, pos, sheltered)
			_strikes.erase(s)
	# v4 natural disasters: phases, effects and their own damage (lava, waves, rockfall)
	for id in disasters:
		disasters[id].tick(dt, pl, sheltered)
	# exposure
	_shaded = not sheltered and _sun_hazard_active() and world.has_method("rock_shade_at") and world.rock_shade_at(pos)
	var res := exposure(feet, sheltered, _shaded)
	if res["suit"] > 0.0 or res["o2"] > 0.0:
		GameState.apply_damage(res["suit"] * dt, res["o2"] * dt, ", ".join(res["causes"]))
	_slow = res["slow"]
	pl.external_gravity_scale = res["gravity"]
	# winds push the player outside shelter; quakes and infrasound shake the view
	_wind = Vector3.ZERO
	var shake := 0.0
	for d in defs:
		if d["kind"] != "event":
			continue
		shake = maxf(shake, shake_of(d, pos))
		if not events[d["id"]].is_active():
			continue
		if d.has("wind") and not sheltered:
			var wd: Array = d.get("wind_dir", [1.0, 0.0, 0.0])
			_wind += Vector3(float(wd[0]), float(wd[1]), float(wd[2])).normalized() * float(d["wind"]) * events[d["id"]].intensity()
	for id in disasters:
		shake = maxf(shake, disasters[id].shake())
	pl.shake = maxf(pl.shake, shake)
	_update_sink(pl, res, dt)
	_update_thin_ice(pl, dt)
	if world.sky:
		world.sky.visibility_mult = res["visibility"]
	if res["hud"] != _glitch:
		_glitch = res["hud"]
		Events.hud_glitch.emit(_glitch)
	# zone entry notes
	for d in defs:
		if d["kind"] != "zone" and d.get("scope", "") != "zones":
			continue
		var inside := zone_intensity(d["id"], feet) > 0.0
		if d["id"] == "thin_ice":   # (a hop over the ice is not leaving it)
			inside = inside and (on_thin_ice(feet) or bool(_zone_inside.get("thin_ice", false)) and not pl.is_on_floor())
		if inside and not _zone_inside.get(d["id"], false):
			Events.notify("주의 · " + d["warn_text"])
			note_once(d["note_id"], d["id"])
		_zone_inside[d["id"]] = inside
	_update_fires(pl, dt)
	_update_fx(dt)
	_update_sounds(pos, dt)
	var scanning: bool = world.has_method("current_tool") and world.current_tool() == "scanner"
	for mk in crevasse_markers:
		mk.visible = scanning
	world.hazard_status = status_text()

## The winds, currents and slow going of the hazards reach the explorer once a physics step, like the
## river's: Player uses up a push and its slow factor in one step, so what a drawn frame gave came more
## often than that on a fast screen (a 144 Hz wind blew 2.4 times as hard) and less often on a slow one.
func _physics_process(_dt: float) -> void:
	if world == null or world.player == null:
		return
	var pl: Player = world.player
	var push := _wind
	var slow := _slow
	for id in disasters:
		push += disasters[id].push_now
		slow = minf(slow, disasters[id].slow_now)
	if push != Vector3.ZERO:
		pl.push(push)
	pl.slow_factor = minf(pl.slow_factor, slow)

## The hazard panel. Countdowns come first (the quake's P–S gap: the most urgent line is always on
## top), then each event — an early warning (archaeologist, AI radar) stays listed as such beside
## the countdown instead of replacing it (v4.1) — zones, and the disasters' own lines.
func status_text() -> String:
	var urgent := []
	var lines := []
	for id in disasters:
		urgent.append_array(disasters[id].countdown_lines())
	for id in events:
		var ev: HazardEvent = events[id]
		var d := ev.def
		if d["scope"] == "zones" and not _near_zone(id, world.player.global_position, 60.0):
			continue
		var early: bool = _prewarned.get(id, false)
		if ev.is_warning():
			lines.append("▲ %s %s %d초" % ["조기 경보" if early else "경보", d["name"], int(ceil(ev.timer))])
		elif early and ev.state == HazardEvent.IDLE:
			lines.append("▲ 조기 경보 %s %d초" % [d["name"], int(ceil(ev.timer + float(d["warn_sec"])))])
		elif ev.is_active():
			lines.append("● 진행 %s" % d["name"])
			if _shaded and d["scope"] == "global" and blocked_by_shade(d):
				lines.append("■ 바위 그늘 — %s 차폐 중" % d["name"])
	for id in _zone_inside:
		if _zone_inside[id]:
			lines.append("■ 구역 %s" % Hazards.by_id(id)["name"])
	for id in disasters:   # v4: precursors, height to reach, lava distance
		lines.append_array(disasters[id].status_lines())
	return "\n".join(urgent + lines)

func _update_sink(pl: Player, res: Dictionary, dt: float) -> void:
	if res["sink"] > 0.0 and pl.is_on_floor():
		var moving := Vector2(pl.velocity.x, pl.velocity.z).length() > 2.0
		_sink = minf(1.3, _sink + dt * float(res["sink"]) * (0.35 if moving else 0.7))
	else:
		_sink = maxf(0.0, _sink - dt * 2.0)
	if pl.jump_count != _last_jumps:
		_sink = maxf(0.0, _sink - 0.6)
	_last_jumps = pl.jump_count
	pl.camera_sink = _sink
	if _sink > 1.0:
		GameState.apply_damage(5.0 * dt, 2.0 * dt, "유사")

func _update_thin_ice(pl: Player, dt: float) -> void:
	## Standing still on thin ice cracks it: the player is dunked into the liquid below for a
	## moment (burst of cold damage, camera dips) and climbs back out — never trapped under it.
	if _ice_body == null:
		return
	if _dunk > 0.0:
		_dunk -= dt
		pl.camera_sink = maxf(pl.camera_sink, 1.1 * clampf(_dunk / 1.5, 0.0, 1.0))
		return
	var on_ice := pl.is_on_floor() and on_thin_ice(pl.global_position - Vector3(0, Player.CAPSULE_HALF_HEIGHT, 0))
	var still := Vector2(pl.velocity.x, pl.velocity.z).length() < 1.2
	_still = _still + dt if on_ice and still else maxf(0.0, _still - dt * 2.0)
	var d: Dictionary = Hazards.by_id("thin_ice")
	if _still > 1.0 and int(_still * 4) % 2 == 0:
		Events.target_info.emit("얼음 균열", "멈추지 마세요!", _still / float(d["break_after"]))
	if _still >= float(d["break_after"]):
		_still = 0.0
		_dunk = 1.5
		ice_breaks += 1
		GameState.apply_damage(15.0 * resist("cold", true), 0.0, "얇은 얼음", true)
		Events.screen_flash.emit(Color(0.7, 0.9, 1.0), 0.5)
		Events.notify("얼음이 깨져 메탄에 빠졌습니다! 계속 움직이세요")

# ------------------------------------------------------------------ visuals
func _build_zone_visuals() -> void:
	var hf = world.hf   # HeightField or CaveHeight
	var style: Dictionary = PropsScatter.STYLE.get(world.planet_id, PropsScatter.STYLE["aether"])
	for z in zones:
		var c: Vector2 = z["c"]
		var y: float = hf.height_at(c.x, c.y)
		match ZONE_LOOK.get(z["type"], z["type"]):
			"fumarole":
				var f := ModelLib.instance_tinted("res://assets/models/props/fumarole.glb", Color("#3a302a"), Color("#facc15"))
				f.position = Vector3(c.x, y - 0.2, c.y)
				f.scale = Vector3.ONE * 1.6
				add_child(f)
				add_child(_steam(Vector3(c.x, y + 1.5, c.y), Color(0.95, 0.9, 0.55, 0.35), 8.0, true))
			"acid_pool":
				var disc := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = float(z["r"]) * 0.7
				cm.bottom_radius = float(z["r"]) * 0.7
				cm.height = 0.2
				cm.material = Water.material(Color("#b5c42a"), Color("#6b7a10"), "acid", 0.6, 0.85)
				disc.mesh = cm
				disc.position = Vector3(c.x, y + 0.15, c.y)
				add_child(disc)
				add_child(_steam(Vector3(c.x, y + 0.6, c.y), Color(0.85, 0.95, 0.5, 0.25), float(z["r"]) * 0.6, true))
			"geyser":
				var g := ModelLib.instance_tinted("res://assets/models/props/geyser_vent.glb", Color("#dbeafe"), Color("#7dd3fc"))
				g.position = Vector3(c.x, y - 0.3, c.y)
				g.scale = Vector3.ONE * 1.5
				add_child(g)
				var col := _steam(Vector3(c.x, y + 1.0, c.y), Color(0.9, 0.97, 1.0, 0.6), 1.5, false)
				col.initial_velocity_min = 22.0
				col.initial_velocity_max = 30.0
				col.lifetime = 1.6
				col.amount = 220
				col.emitting = false
				add_child(col)
				_geyser_fx.append(col)
				var tag := ModelLib.label3d("간헐천", 34, Color("#bfe9ff"))
				tag.position = Vector3(c.x, y + 6.0, c.y)
				tag.visibility_range_end = 60.0
				Legible.read_from(tag, 30.0)
				add_child(tag)
			"crystal_discharge":
				var l := OmniLight3D.new()
				l.light_color = Color(style["glow"])
				l.omni_range = float(z["r"]) * 0.9
				l.light_energy = 0.0
				l.position = Vector3(c.x, y + 8.0, c.y)
				add_child(l)
				_crystal_lights.append(l)
			"ground_heave":
				# what the warning says to leave: the ground glows brighter until it bursts (_update_fx)
				var hl := OmniLight3D.new()
				hl.light_color = Color(style["glow"])
				hl.omni_range = float(z["r"]) * 1.1
				hl.light_energy = 0.0
				hl.position = Vector3(c.x, y + 7.0, c.y)
				add_child(hl)
				var gas := _steam(Vector3(c.x, y + 0.4, c.y), Color(style["glow"], 0.55), float(z["r"]) * 0.7, false)
				add_child(gas)
				_heave_fx.append([hl, gas])
			"thin_ice":
				var ice := MeshInstance3D.new()
				var im := CylinderMesh.new()
				im.top_radius = float(z["r"])
				im.bottom_radius = float(z["r"])
				im.height = 0.4
				var m := StandardMaterial3D.new()
				m.albedo_color = Color(0.9, 0.95, 1.0, 0.86)   # v4.8.1: milky with bubbles (without them it would sink)
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				m.roughness = 0.3
				im.material = m
				ice.mesh = im
				var ice_y: float = hf.water_level + 0.15
				ice.position = Vector3(c.x, ice_y, c.y)
				add_child(ice)
				_ice_body = StaticBody3D.new()
				var cs := CollisionShape3D.new()
				var sh := CylinderShape3D.new()
				sh.radius = float(z["r"])
				sh.height = 0.4
				cs.shape = sh
				_ice_body.add_child(cs)
				_ice_body.position = ice.position
				add_child(_ice_body)
			"crevasse":
				# scanner overlay: a marker that only shows while the scanner is selected
				var mk := ModelLib.label3d("▼ 크레바스 (깊이 10m)", 40, Color("#fb7185"))
				mk.position = Vector3(c.x, y + 4.0, c.y)
				mk.visibility_range_end = 120.0
				Legible.read_from(mk, 60.0)   # (its false bridges are up to 24 m away)
				mk.visible = false
				add_child(mk)
				crevasse_markers.append(mk)
				# snow bridges that look solid but have no collision
				var a := deg_to_rad(float(z["angle"]))
				for k in [-0.18, 0.22]:
					var sb := MeshInstance3D.new()
					var bm := BoxMesh.new()
					bm.size = Vector3(float(z["len"]) * 0.18, 0.3, 9.0)
					var sm := StandardMaterial3D.new()
					sm.albedo_color = Color(0.92, 0.95, 1.0)
					bm.material = sm
					sb.mesh = bm
					var p: Vector2 = c + Vector2(cos(a), sin(a)) * float(z["len"]) * k
					sb.position = Vector3(p.x, hf.height_at(p.x + 8, p.y + 8) - 0.2, p.y)
					sb.rotation.y = -a
					add_child(sb)
			"co2_pool":
				var mist := _steam(Vector3(c.x, y + 0.4, c.y), Color(0.75, 0.85, 0.7, 0.22), float(z["r"]) * 0.8, true)
				mist.gravity = Vector3(0, -0.2, 0)
				mist.initial_velocity_min = 0.1
				mist.initial_velocity_max = 0.4
				mist.lifetime = 5.0
				mist.amount = 90
				add_child(mist)
				var tag := ModelLib.label3d("CO₂ 고임", 30, Color("#d9f99d"))
				tag.position = Vector3(c.x, y + 3.0, c.y)
				tag.visibility_range_end = 25.0
				Legible.read_from(tag, 25.0)
				add_child(tag)
			"cave_flood":
				var pool := MeshInstance3D.new()
				var pm := PlaneMesh.new()
				pm.size = Vector2(16, 16)
				pm.material = Water.material(Color("#1aa3b8"), Color("#0e7490"), "water", 0.35)
				pool.mesh = pm
				pool.position = Vector3(c.x, y + 0.2, c.y)
				pool.set_meta("base_y", y + 0.2)
				pool.add_to_group("flood_plane")
				add_child(pool)
			"cave_heat":
				var hl := OmniLight3D.new()
				hl.light_color = Color("#ff5a14")
				hl.omni_range = 12.0
				hl.light_energy = 2.0
				hl.position = Vector3(c.x, y + 1.0, c.y)
				add_child(hl)
				var crack := MeshInstance3D.new()
				var cm2 := CylinderMesh.new()
				cm2.top_radius = 5.0
				cm2.bottom_radius = 5.0
				cm2.height = 0.1
				cm2.material = LavaLook.sea_material(GameState.quality == "low")   # v4.1 lava look
				crack.mesh = cm2
				crack.position = Vector3(c.x, y + 0.05, c.y)
				add_child(crack)
			"sinkhole":
				var disc := MeshInstance3D.new()
				var dm := CylinderMesh.new()
				dm.top_radius = 5.0
				dm.bottom_radius = 5.0
				dm.height = 0.1
				var sm := StandardMaterial3D.new()
				sm.albedo_color = Color("#6b4a2a")
				dm.material = sm
				disc.mesh = dm
				disc.position = Vector3(c.x, y + 0.06, c.y)
				add_child(disc)
			"cave_spores":
				add_child(_steam(Vector3(c.x, y + 2.0, c.y), Color(0.65, 0.95, 0.45, 0.35), float(z["r"]) * 0.8, true))
			"cave_gas":
				# a sulphur-yellow haze hugging the tube floor (H2S is heavier than air)
				var haze := _steam(Vector3(c.x, y + 0.6, c.y), Color(0.9, 0.85, 0.35, 0.3), float(z["r"]) * 0.7, true)
				haze.gravity = Vector3(0, -0.1, 0)
				haze.initial_velocity_min = 0.1
				haze.initial_velocity_max = 0.5
				haze.lifetime = 4.0
				add_child(haze)
				var gtag := ModelLib.label3d("H₂S 가스", 30, Color("#fde68a"))
				gtag.position = Vector3(c.x, y + 3.0, c.y)
				gtag.visibility_range_end = 25.0
				Legible.read_from(gtag, 25.0)
				add_child(gtag)
			"gravity_anomaly":
				var motes := _steam(Vector3(c.x, y + 1.0, c.y), Color(0.75, 0.55, 1.0, 0.7), float(z["r"]) * 0.7, true)
				motes.gravity = Vector3(0, 1.5, 0)
				motes.initial_velocity_min = 0.5
				motes.initial_velocity_max = 2.0
				motes.lifetime = 6.0
				add_child(motes)
				for k in 6:
					var rock := ModelLib.instance_tinted("res://assets/models/props/rock_a.glb", Color(style["rock"]), Color(style["glow"]))
					var ang := k * TAU / 6.0
					rock.position = Vector3(c.x + cos(ang) * float(z["r"]) * 0.4, y + 6.0 + k, c.y + sin(ang) * float(z["r"]) * 0.4)
					rock.set_meta("bob", k * 0.7)
					rock.add_to_group("float_rock")
					add_child(rock)

func _steam(pos: Vector3, col: Color, spread: float, on: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.position = pos
	p.amount = 60
	p.lifetime = 3.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = spread
	p.direction = Vector3.UP
	p.spread = 15.0
	p.gravity = Vector3(0, 2.0, 0)
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 3.0
	p.scale_amount_min = 1.5
	p.scale_amount_max = 3.5
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_color = col
	q.material = m
	p.mesh = q
	p.emitting = on
	p.visibility_range_end = 220.0
	return p

## Closest giant tree within r of p (xz), or null.
func nearest_tree(p: Vector2, r: float):
	var best = null
	var best_d := r
	for t in trees:
		var dd: float = p.distance_to(t)
		if dd < best_d:
			best_d = dd
			best = t
	return best

## Sets the giant tree at xz burning for FIRE_SEC: firelight, flames and smoke (no particles on
## low quality). A tree that is already burning does not start a second fire.
func ignite(xz: Vector2) -> void:
	for f in fires:
		if Vector2(f["pos"].x, f["pos"].z).distance_to(xz) < 0.5:
			return
	var base := Vector3(xz.x, world.hf.height_at(xz.x, xz.y), xz.y)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.55, 0.2)
	light.omni_range = 16.0
	light.light_energy = 3.0
	light.position = base + Vector3(0, 4.0, 0)
	add_child(light)
	var fx := []
	if GameState.quality != "low":
		var flames := _steam(base + Vector3(0, 3.0, 0), Color(1.0, 0.5, 0.12, 0.8), 1.8, true)
		flames.gravity = Vector3(0, 4.0, 0)
		flames.lifetime = 0.9
		flames.amount = 80
		flames.scale_amount_min = 0.8
		flames.scale_amount_max = 2.0
		(flames.mesh.material as StandardMaterial3D).emission_enabled = true
		(flames.mesh.material as StandardMaterial3D).emission = Color(1.0, 0.45, 0.1)
		add_child(flames)
		var smoke := _steam(base + Vector3(0, 7.0, 0), Color(0.25, 0.22, 0.2, 0.45), 2.2, true)
		smoke.lifetime = 4.0
		smoke.amount = 50
		smoke.scale_amount_min = 2.5
		smoke.scale_amount_max = 5.0
		add_child(smoke)
		fx = [flames, smoke]
	fires.append({"pos": base, "t": FIRE_SEC, "light": light, "fx": fx})
	if world.player and base.distance_to(world.player.global_position) < 60.0:
		Events.notify("번개 맞은 거목에 불이 붙었습니다 — 떨어지세요!")

## Suit damage per second from burning trees at pos (heat channel, before resist gear).
func fire_dps(pos: Vector3) -> float:
	for f in fires:
		if Vector2(f["pos"].x - pos.x, f["pos"].z - pos.z).length() < FIRE_R:
			return FIRE_DPS
	return 0.0

func _update_fires(pl: Player, dt: float) -> void:
	for f in fires.duplicate():
		f["t"] -= dt
		var light: OmniLight3D = f["light"]
		light.light_energy = (2.4 + 1.4 * sin(_t * 23.0 + f["pos"].x) * cos(_t * 9.0)) * clampf(f["t"] / 1.5, 0.0, 1.0)
		if f["t"] <= 0.0:
			light.queue_free()
			for p in f["fx"]:
				p.queue_free()
			fires.erase(f)
	var dps := fire_dps(pl.global_position)
	if dps > 0.0:
		GameState.apply_damage(dps * resist("heat") * dt, 0.0, "불타는 거목")

func _update_fx(dt: float = 0.0) -> void:
	var heave: HazardEvent = events.get("ground_heave")
	if heave:
		for fx in _heave_fx:
			fx[0].light_energy = heave.intensity() * 5.0
			fx[1].emitting = heave.is_warning() or heave.is_active()
	var geyser = events.get("geyser")
	if geyser:
		for g in _geyser_fx:
			if geyser.is_active() and not g.emitting:
				Audio.play_at("geyser", g.global_position, -2.0)
			g.emitting = geyser.is_active()
	for id in events:   # the tide of every sea cave (v4.8: Thalassia's surge too), its pools rise
		if ZONE_LOOK.get(id, id) == "cave_flood":
			for fp in get_tree().get_nodes_in_group("flood_plane"):
				fp.position.y = fp.get_meta("base_y") + events[id].intensity() * 1.6
	var crystal = events.get("crystal_discharge")
	if crystal:
		for l in _crystal_lights:
			l.light_energy = (2.0 + randf() * 6.0) if crystal.is_active() else (0.6 + 0.6 * sin(_t * 12.0) if crystal.is_warning() else 0.0)
	for r in get_tree().get_nodes_in_group("float_rock"):
		r.position.y += sin(_t * 0.8 + r.get_meta("bob")) * 0.6 * dt   # (v4.8.1: was a step per drawn frame)
		r.rotation.y += 0.24 * dt

## Spec v3.2 §3.2: distant lightning flickers during a storm and its thunder rolls in seconds
## later (sound is 343 m/s, light is instant); lava cracks in caves bubble where you stand.
func _update_sounds(pos: Vector3, dt: float) -> void:
	var storm = events.get("lightning")
	if storm and storm.is_active():
		_far_thunder -= dt
		if _far_thunder <= 0.0:
			_far_thunder = randf_range(5.0, 12.0)
			var a := randf() * TAU
			var far := pos + Vector3(cos(a), 0.0, sin(a)) * randf_range(1500.0, 5000.0)
			Events.sky_flash.emit(Color(0.85, 0.9, 1.0), 0.12)   # not screen_flash: that one means "you were hit"
			Audio.thunder_at(far)
	var best := 1e9
	var lava := Vector3.ZERO
	for z in zones:
		if ZONE_LOOK.get(z["type"], z["type"]) == "cave_heat":
			var c: Vector2 = z["c"]
			var p := Vector3(c.x, world.hf.height_at(c.x, c.y), c.y)
			if p.distance_to(pos) < best:
				best = p.distance_to(pos)
				lava = p
	if best < 60.0:
		Audio.spot("lava_zone", "lava_loop", lava, -2.0, 60.0, 5.0)

## Height a projectile falls from to land after t seconds at gravity g (game units).
static func drop_height(g: float, t: float) -> float:
	return 0.5 * g * t * t

## Position, te seconds after launch, of a bomb thrown from `from` that lands on `to` after
## `flight` seconds: a ballistic arc under gravity g. Its launch speed carries drop_height(g, flight),
## the height a dropped body falls in that time, so heavy worlds throw faster, flatter arcs.
static func bomb_arc(from: Vector3, to: Vector3, g: float, flight: float, te: float) -> Vector3:
	var f := maxf(flight, 0.001)
	var tt := clampf(te, 0.0, f)
	var vy := (to.y - from.y + drop_height(g, f)) / f
	var p := from.lerp(to, tt / f)
	p.y = from.y + vy * tt - 0.5 * g * tt * tt
	return p

## Launch point of a volcanic bomb aimed at `target`: the volcano's caldera when it is within
## BOMB_REACH, else a point on the line toward it, high in the air (the bomb is already mid-flight).
func bomb_launch(target: Vector3) -> Vector3:
	var t2 := Vector2(target.x, target.z)
	var vent := t2 + Vector2(BOMB_REACH * 4.0, 0.0)
	for c in world.layout.get("craters", []):
		if float(c["depth"]) < 0.0:
			vent = Layout.v2(c["c"])
			break
	var dir := vent - t2
	var dist := dir.length()
	if dist < 1.0:
		return target + Vector3(0, 30.0, 0)
	var p := t2 + dir / dist * minf(dist, BOMB_REACH)
	var ground: float = world.hf.height_at(p.x, p.y)
	if dist <= BOMB_REACH:
		return Vector3(p.x, ground + 8.0, p.y)
	return Vector3(p.x, maxf(ground, target.y) + 40.0, p.y)

func _spawn_strike(d: Dictionary, ppos: Vector3, pl: Player) -> void:
	var fwd := Vector3(pl.velocity.x, 0, pl.velocity.z) * 1.2
	var a := randf() * TAU
	var r := randf_range(2.0, 14.0)
	var x := ppos.x + fwd.x + cos(a) * r
	var z := ppos.z + fwd.z + sin(a) * r
	if d.get("ignites", false) and randf() < 0.5:
		# lightning favours tall things: a giant tree near the player draws the bolt
		var tr = nearest_tree(Vector2(ppos.x, ppos.z), TREE_ATTRACT_R)
		if tr != null:
			x = tr.x + randf_range(-1.5, 1.5)
			z = tr.y + randf_range(-1.5, 1.5)
	var dis: Disaster = disasters.get(d["id"])
	if dis != null:   # meteors keep clear of the pod and the cave mouth
		var q := dis.place_strike(Vector2(x, z))
		x = q.x
		z = q.y
	var y: float = world.hf.height_at(x, z)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = float(d["strike_radius"]) * 0.85
	tm.outer_radius = float(d["strike_radius"])
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.25, 0.2) if d["id"] != "lightning" else Color(1.0, 1.0, 0.6)
	tm.material = m
	ring.mesh = tm
	ring.position = Vector3(x, y + 0.25, z)
	add_child(ring)
	var s := {"def": d, "pos": Vector3(x, y, z), "t": float(d.get("strike_warn", STRIKE_WARN)), "marker": ring}
	if d["id"] != "lightning":
		# a visible rock/bomb falling under this planet's gravity, landing when the warning ends
		var bomb := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = maxf(0.4, float(d["strike_radius"]) * 0.22)
		sm.height = sm.radius * 2.0
		var bm := StandardMaterial3D.new()
		var hot: bool = d.get("arc", false)   # thrown by a volcano (Pyro's, Meteora's): dark rock, glowing
		bm.albedo_color = Color(0.25, 0.12, 0.08) if hot else Color(0.7, 0.75, 0.8)
		bm.emission_enabled = true
		bm.emission = Color(1.0, 0.45, 0.15) if hot else Color(0.6, 0.8, 1.0)
		bm.emission_energy_multiplier = 1.5
		sm.material = bm
		bomb.mesh = sm
		add_child(bomb)
		s["bomb"] = bomb
		s["h0"] = minf(drop_height(pl.gravity * pl.external_gravity_scale, float(d.get("strike_warn", STRIKE_WARN))), 160.0)
		bomb.position = Vector3(x, y + s["h0"], z)
		if d.get("arc", false):
			s["from"] = bomb_launch(s["pos"])
			s["g"] = pl.gravity * pl.external_gravity_scale
			bomb.position = s["from"]
	if dis != null:
		dis.dress_strike(s)   # a meteor's fireball on its slanted entry path
	_strikes.append(s)

func _impact(s: Dictionary, ppos: Vector3, sheltered: bool) -> void:
	var d: Dictionary = s["def"]
	var at: Vector3 = s["pos"]
	s["marker"].queue_free()
	if s.has("bomb"):
		s["bomb"].queue_free()
	var flash := OmniLight3D.new()
	flash.light_color = Color(1.0, 0.6, 0.3) if d.get("arc", false) else Color(0.85, 0.9, 1.0)
	flash.omni_range = 18.0
	flash.light_energy = 6.0
	flash.position = at + Vector3(0, 2, 0)
	add_child(flash)
	var bolt := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.25 if d["id"] == "lightning" else 0.8
	cm.bottom_radius = cm.top_radius
	cm.height = 40.0 if d["id"] == "lightning" else 2.0
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = flash.light_color
	cm.material = m
	bolt.mesh = cm
	bolt.position = at + Vector3(0, cm.height * 0.5, 0)
	add_child(bolt)
	if d["id"] == "lightning":
		Audio.thunder_at(at)   # the flash is instant; the thunder follows at the speed of sound
	elif d.get("arc", false):
		Audio.play_at("lava_burst", at)
	else:
		Audio.play_at("hit", at, -2.0)
	var tw := create_tween()
	tw.tween_property(flash, "light_energy", 0.0, 0.5)
	tw.parallel().tween_property(bolt, "scale", Vector3(0.1, 1.0, 0.1), 0.4)
	tw.tween_callback(func(): flash.queue_free(); bolt.queue_free())
	if d.get("ignites", false):
		var tr = nearest_tree(Vector2(at.x, at.z), TREE_IGNITE_R)
		if tr != null:
			ignite(tr)
	var dis: Disaster = disasters.get(d["id"])
	if dis != null:
		dis.on_impact(s, ppos, sheltered)   # crater, shockwave, debris, delayed boom
	if sheltered and d["planet"] != "cave":   # a cave shelters from the sky, not from its own roof
		return
	var dmg := strike_damage(d, at, ppos)
	if dmg > 0.0:
		GameState.apply_damage(dmg, 0.0, d["name"], true)
		Events.screen_flash.emit(Color(1, 0.3, 0.2), 0.6)
		world.player.push(Vector3(ppos.x - at.x, 3.0, ppos.z - at.z).normalized() * 12.0)
