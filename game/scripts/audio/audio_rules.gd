class_name AudioRules
extends RefCounted
## Pure rules behind the sound system (spec v3.2 §3.2): which variant file to play, distance
## attenuation and stereo pan, voice stealing, the footstep surface under the explorer, the
## breathing and weather mixes, thunder's flight time and the creature voices.
## The autoload Audio applies them; tests call them directly.

const VOICES := 16             # one-shot voice pool
const MAX_SAME := 4            # copies of one sound at once
const REF_DIST := 3.0          # full volume inside this radius (m)
const DEFAULT_RANGE := 60.0    # one-shots further than this are not played
const SPEED_OF_SOUND := 343.0  # m/s; light arrives at once, so thunder lags the flash by d / c
const THUNDER_NEAR := 1200.0   # beyond this only the low rumble reaches you
const SURFACES := ["sand", "rock", "snow", "grass", "metal", "water"]

## Ground of a planet's open plains (what most of its surface sounds like underfoot).
const PLANET_GROUND := {"novaterra": "grass", "aether": "grass", "verdant": "grass", "solaris": "sand", "pyro": "rock",
	"glacies": "snow", "architect": "rock", "mnemosyne": "sand", "abyssia": "grass", "terminus": "grass", "lumen": "rock"}
## Cave floors: ice cave, sandstone temples; everything else is rock.
const CAVE_GROUND := {"glacies": "snow", "solaris": "sand", "mnemosyne": "sand"}
const STEEP := 0.55            # slope (rise / run, about 29°) above which the ground is bare rock
## Creature voice by model archetype (aggressive animals growl, giants rumble, drakes screech).
const VOICE_BY_ARCHETYPE := {"beetle": "chirp", "worm": "chirp", "mantis": "growl", "sentinel": "growl", "manta": "trill",
	"jelly": "shimmer", "void_jelly": "shimmer", "flower": "shimmer", "mushroom": "shimmer", "cactus": "shimmer",
	"eye_flower": "shimmer", "flesh_tree": "shimmer", "ooze": "gurgle", "leviathan": "rumble", "drake": "screech",
	"lantern_crab": "chirp", "sail_siphon": "shimmer", "spire_kelp": "shimmer", "reef_lancer": "growl", "crater_urchin": "chirp",
	"shard_kite": "trill", "glass_bloom": "shimmer", "stilt_hunter": "growl", "dusk_lamp": "shimmer", "ground_maw": "gurgle",
	"veil_walker": "trill", "sanctum_hound": "growl"}
## How far a sound carries (m) when play_at() is not told.
const RANGE := {"creature_rumble": 450.0, "creature_": 70.0, "geyser": 140.0, "lava_burst": 90.0, "hit": 60.0}
## Loops that are part of the environment go to the Ambience bus.
const AMBIENCE := ["rain_loop", "wind_loop", "river_loop", "lava_loop", "plasma_loop", "market_murmur"]
## Wind strength of the four weather keys (spec v3 §8: clear / rain / dust = windy / spore = storm or fog).
const WIND := {"clear": 0.25, "rain": 0.55, "dust": 0.9, "spore": 0.6}

## name, name_1, name_2 … while exists(name_k) is true. Empty when the base file is missing.
static func variant_names(name: String, exists: Callable) -> PackedStringArray:
	var out := PackedStringArray()
	if not exists.call(name):
		return out
	out.append(name)
	var i := 1
	while exists.call("%s_%d" % [name, i]):
		out.append("%s_%d" % [name, i])
		i += 1
	return out

## A random variant, never the one played last time (when there is a choice).
static func pick_variant(list: PackedStringArray, rng: RandomNumberGenerator, last: String) -> String:
	if list.is_empty():
		return ""
	if list.size() == 1:
		return list[0]
	var i := rng.randi_range(0, list.size() - 1)
	if list[i] == last:
		i = (i + 1 + rng.randi_range(0, list.size() - 2)) % list.size()
	return list[i]

## Inverse-distance law (-6 dB per doubling beyond REF_DIST), rolling off to silence at max_dist.
static func attenuation_db(dist: float, max_dist: float, ref: float = REF_DIST) -> float:
	if dist >= max_dist:
		return -80.0
	var db := -20.0 * log(maxf(dist, ref) / ref) / log(10.0)
	var fade := 1.0 - smoothstep(max_dist * 0.6, max_dist, dist)
	return maxf(db + linear_to_db(maxf(fade, 0.0001)), -80.0)

static func audible(dist: float, max_dist: float) -> bool:
	return dist < max_dist

static func range_of(name: String) -> float:
	for k in RANGE:
		if name.begins_with(k):
			return RANGE[k]
	return DEFAULT_RANGE

## Stereo position of a sound for a listener (-1 left .. 1 right): the sine of its bearing,
## narrowed toward the centre within 2 m (a sound at your feet is not hard left).
static func pan_for(listener: Transform3D, pos: Vector3) -> float:
	var to := pos - listener.origin
	var d := to.length()
	if d < 0.001:
		return 0.0
	var p := clampf(to.dot(listener.basis.x.normalized()) / d, -1.0, 1.0)
	return p * clampf(d / 2.0, 0.0, 1.0)

## Constant-power pan law, normalised so the centre is unity on both channels (l² + r² = 2).
static func pan_gains(pan: float) -> Vector2:
	var th := (clampf(pan, -1.0, 1.0) + 1.0) * PI / 4.0
	return Vector2(cos(th), sin(th)) * sqrt(2.0)

## How to get pan_gains(pan) out of an AudioStreamPlayer2D (attenuation 0, panning strength set
## so a source half a screen width off-centre is fully panned), whose own law is linear:
## l = v(1 - q)/2, r = v(1 + q)/2. Returns Vector2(q, v): x offset in half screen widths and the
## volume multiplier. Measured in Godot 4.7: q = 0.5 gives l 0.25 / r 0.75 of an AudioStreamPlayer.
static func engine_pan(pan: float) -> Vector2:
	var th := (clampf(pan, -1.0, 1.0) + 1.0) * PI / 4.0
	var s := sin(th)
	var c := cos(th)
	return Vector2((s - c) / (s + c), sqrt(2.0) * (s + c))

## Voice for a new sound. voices: [{busy, name, started}]. A sound already playing max_same times
## replaces its own oldest copy; otherwise a free voice; otherwise the oldest voice is stolen.
static func pick_voice(voices: Array, name: String, max_same: int) -> int:
	var free := -1
	var same := []
	var oldest := 0
	for i in voices.size():
		var v: Dictionary = voices[i]
		if not v["busy"]:
			if free < 0:
				free = i
			continue
		if v["name"] == name:
			same.append(i)
		if float(v["started"]) < float(voices[oldest]["started"]) or not voices[oldest]["busy"]:
			oldest = i
	if same.size() >= max_same:
		var o: int = same[0]
		for i in same:
			if float(voices[i]["started"]) < float(voices[o]["started"]):
				o = i
		return o
	return free if free >= 0 else oldest

## Footstep surface: metal deck > shallow liquid > cave floor > cold worlds > biome > slope > the
## planet's plains. biome: HeightField.BIOME_*, slope: rise / run.
static func surface(planet_id: String, biome: int, slope: float, wet: bool, metal: bool, cave: bool = false) -> String:
	if metal:
		return "metal"
	if wet:
		return "water"
	if cave:
		return CAVE_GROUND.get(planet_id, "rock")
	if planet_id == "glacies" or biome == HeightField.BIOME_NIGHT:
		return "snow"
	if biome == HeightField.BIOME_DAY or biome == HeightField.BIOME_BEACH:
		return "sand"
	if biome == HeightField.BIOME_LANDING and planet_id == "novaterra":
		return "metal"   # the hub's landing pad
	if biome in [HeightField.BIOME_ROCK, HeightField.BIOME_HIGH, HeightField.BIOME_CRATER, HeightField.BIOME_CAVE] or slope > STEEP:
		return "rock"
	return PLANET_GROUND.get(planet_id, "rock")

## 0 (a step down) .. 1 (a fall fast enough to hurt).
static func land_strength(fall_speed: float) -> float:
	return clampf((fall_speed - 3.0) / (Player.FALL_SAFE_SPEED - 3.0), 0.0, 1.0)

## Breathing loops (linear gains): calm breathing inside a sealed helmet, laboured panting as
## oxygen runs low (anywhere), nothing once it is gone.
static func breath_mix(oxygen: float, sealed: bool) -> Vector2:
	if oxygen <= 0.0:
		return Vector2.ZERO
	var labour := clampf((40.0 - oxygen) / 20.0, 0.0, 1.0)
	return Vector2((1.0 if sealed else 0.0) * (1.0 - labour), labour)

## Rain and wind loudness (0..1) for a planet's weather key. Rain follows the weather's own
## "rain" amount; wind follows the key, and thin air carries it less (pressure in atm).
static func weather_mix(planet: Dictionary, key: String) -> Vector2:
	var w: Dictionary = planet.get("weather", {}).get(key, {})
	var rain := clampf(float(w.get("rain", 0.0)), 0.0, 1.0)
	var wind: float = WIND.get(key, 0.3)
	if key == "rain" and rain <= 0.0:
		wind = 0.85   # a "rain" slot without rain is a hot wind (Solaris)
	wind *= clampf(sqrt(float(planet.get("pressure_atm", 1.0))), 0.55, 1.3)
	return Vector2(rain, clampf(wind, 0.0, 1.0))

static func thunder_delay(dist: float) -> float:
	return maxf(dist, 0.0) / SPEED_OF_SOUND

static func thunder_variant(dist: float) -> String:
	return "thunder_near" if dist < THUNDER_NEAR else "thunder_far"

## Thunder is long and low, so it fades more slowly with distance than a point sound.
static func thunder_db(dist: float) -> float:
	return -12.0 * log(maxf(dist, 150.0) / 150.0) / log(10.0)

static func voice_for(species: Dictionary) -> String:
	var a: String = species.get("archetype", "")
	if a == "leviathan" or species.has("tremor"):
		return "creature_rumble"
	if a == "drake":
		return "creature_screech"
	if species.get("aggressive", false):
		return "creature_growl"
	return "creature_" + VOICE_BY_ARCHETYPE.get(a, "chirp")

## Slider (0..1) to bus volume: a squared (perceptual) curve, so half way is -12 dB.
static func slider_db(v: float) -> float:
	if v <= 0.001:
		return -80.0
	return maxf(40.0 * log(minf(v, 1.0)) / log(10.0), -80.0)

static func bus_for(name: String) -> String:
	if name.begins_with("ui_"):
		return "UI"
	if name.begins_with("music_"):
		return "Music"
	if name.begins_with("amb_") or name in AMBIENCE:
		return "Ambience"
	return "SFX"
