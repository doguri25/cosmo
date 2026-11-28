class_name TimeOfDay
extends RefCounted
## Time of day (spec v3.1 §3): six slots from dawn to night, picked per planet per run.
## The planet's sky "sun_az"/"sun_elev" is the noon sun; the sun rises 75° to the east of it
## and sets 75° to the west (a noon sun in the north half of the sky runs the other way round,
## as in a southern hemisphere, so sunrise is always in the east). Planets with "times": ["fixed"] keep the data sun (tidal lock, endless dusk).

const SLOTS := ["dawn", "morning", "noon", "afternoon", "dusk", "night"]
const DAY := ["morning", "noon", "afternoon"]
const NAMES := {"dawn": "새벽", "morning": "오전", "noon": "한낮", "afternoon": "오후", "dusk": "노을", "night": "밤", "fixed": ""}
const POS := {"dawn": 0.06, "morning": 0.28, "noon": 0.5, "afternoon": 0.7, "dusk": 0.93}   # fraction of the daylight span
const TEMP := {"dawn": -8.0, "morning": -2.0, "noon": 2.0, "afternoon": 3.0, "dusk": 0.0, "night": -6.0, "fixed": 0.0}   # coldest around sunrise, warmest early afternoon
const ARC := 150.0                 # degrees of azimuth the sun travels from sunrise to sunset
const MIN_NOON_ELEV := 28.0
const MOON_ELEV := 42.0
const MOON_COLOR := "#9db4ff"
const MOON_ENERGY := 0.34
const NIGHT_AMBIENT_MIN := 0.36    # the ground stays readable without the flashlight

static func allowed(planet: Dictionary) -> Array:
	return planet.get("times", SLOTS)

static func is_night(slot: String) -> bool:
	return slot == "night"

static func name_of(slot: String) -> String:
	return NAMES.get(slot, "")

## Picks a slot; the first landing on a planet is in daylight so the new world can be seen.
static func pick(planet: Dictionary, rng: RandomNumberGenerator, first_landing: bool) -> String:
	var a := allowed(planet)
	if a.has("fixed"):
		return "fixed"
	var pool := a.filter(func(s): return DAY.has(s)) if first_landing else a
	if pool.is_empty():
		pool = a
	return pool[rng.randi() % pool.size()]

## +1 when the arc runs clockwise (noon sun in the south half), -1 when it is in the north half.
static func _arc_dir(noon_az: float) -> float:
	return -1.0 if cos(deg_to_rad(noon_az)) > 0.0 else 1.0

static func _noon(planet: Dictionary) -> Vector2:
	var sk: Dictionary = planet.get("sky", {})
	return Vector2(float(sk.get("sun_az", 215.0)), float(sk.get("sun_elev", 36.0)))

## Azimuth and elevation (degrees) of the directional light: the sun, or the moon at night.
static func sun_dir(planet: Dictionary, slot: String) -> Vector2:
	var n := _noon(planet)
	if slot == "night":
		return Vector2(fposmod(n.x + 180.0, 360.0), MOON_ELEV)
	if not POS.has(slot):
		return n
	var t: float = POS[slot]
	return Vector2(fposmod(n.x + _arc_dir(n.x) * (t - 0.5) * ARC, 360.0), maxf(n.y, MIN_NOON_ELEV) * sin(PI * t))

## Where the sun comes up (the observatory's open slot points here).
static func sunrise_az(planet: Dictionary) -> float:
	var n := _noon(planet)
	return n.x if allowed(planet).has("fixed") else fposmod(n.x - _arc_dir(n.x) * ARC * 0.5, 360.0)

static func _mix(c: String, to: String, k: float) -> String:
	return "#" + Color(c).lerp(Color(to), k).to_html(false)

## A copy of a weather entry with the sky, light and temperature of the slot applied.
static func grade(w: Dictionary, slot: String) -> Dictionary:
	var g := w.duplicate()
	var mid: String = w.get("sky_mid", w["sky_top"])
	match slot:
		"dawn":
			g["sky_top"] = "#" + Color(w["sky_top"]).darkened(0.25).to_html(false)
			g["sky_mid"] = _mix(mid, "#f59e8b", 0.25)
			g["sky_bot"] = _mix(w["sky_bot"], "#ff9a7a", 0.45)
			g["sun"] = float(w["sun"]) * 0.7
			g["sun_color"] = _mix(w["sun_color"], "#ffb27a", 0.5)
			g["ambient"] = float(w["ambient"]) * 0.8
		"dusk":
			g["sky_top"] = "#" + Color(w["sky_top"]).darkened(0.3).to_html(false)
			g["sky_mid"] = _mix(mid, "#c2410c", 0.25)
			g["sky_bot"] = _mix(w["sky_bot"], "#ff7a45", 0.5)
			g["sun"] = float(w["sun"]) * 0.65
			g["sun_color"] = _mix(w["sun_color"], "#ff9a5a", 0.55)
			g["ambient"] = float(w["ambient"]) * 0.75
		"night":
			g["sky_top"] = _mix(w["sky_top"], "#050816", 0.8)
			g["sky_mid"] = _mix(mid, "#0b1530", 0.8)
			g["sky_bot"] = _mix(w["sky_bot"], "#13203f", 0.75)
			g["fog"] = "#" + Color(w["fog"]).darkened(0.6).to_html(false)
			g["sun"] = MOON_ENERGY * (1.0 - float(w["rain"]) * 0.5)
			g["sun_color"] = MOON_COLOR
			g["ambient"] = maxf(float(w["ambient"]) * 0.5, NIGHT_AMBIENT_MIN)
	g["temp"] = float(w["temp"]) + float(TEMP.get(slot, 0.0))
	return g
