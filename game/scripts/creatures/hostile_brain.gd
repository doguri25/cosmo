extends RefCounted
## v4.2 §6.3: what a hostile (territorial) creature does, as a small state machine that Creature
## ticks every frame with what it senses (see tick()). Movement, poses, sounds and damage are the
## creature's; this decides when.
##
##   wander --(the explorer enters the territory)--> alert --(still there after ALERT_SEC)--> chase
##   alert --(the explorer backs off, or is safe)--> wander
##   chase: phase ""  --(in range, cooled down)--> windup --(TELEGRAPH s)--> strike --> recover --> ""
##   chase --(low health, laser threat, explorer safe or far from the territory)--> retreat
##   retreat --(RETREAT_SEC)--> wander, then CALM_SEC of ignoring the explorer
## Every attack has a windup of at least MIN_TELEGRAPH seconds (spec: 0.6 s) before anything can
## hurt: damage only happens in the strike phase (bite, charge, dive) or from a spit launched when
## the strike begins. "no_attack" (inside a cave) keeps it posturing: it warns and follows within
## its leash but never winds up. A laser threat (hit, or a beam passing close) sends it away.
## v4.7 §H3: a temper (data/temper.gd, horrors only) scales the territory, the warning, the windup,
## the give-up health, the calm time, the leash, and (read by the creature) damage and speed. The
## constants below are the untempered values, which are also the three-star row.

const MIN_TELEGRAPH := 0.6
const CALLED_OFF_REST := 0.8   # v4.4: a windup called off (a menu, a glance) rests this long before another
const ALERT_SEC := 1.5           # the warning display before it gives chase
const TELEGRAPH := {"bite": 0.7, "charge": 0.9, "spit": 0.9, "dive": 0.8}
const STRIKE_SEC := {"bite": 0.3, "charge": 1.0, "spit": 0.2, "dive": 0.9}
const RECOVER_SEC := {"bite": 1.3, "charge": 1.6, "spit": 1.8, "dive": 1.6}
const DAMAGE := {"bite": 8.0, "charge": 12.0, "spit": 6.0, "dive": 8.0}
const RETREAT_SEC := 6.0
const CALM_SEC := 8.0            # after a retreat it leaves the explorer alone this long
const LOW_HP := 0.35             # below this share of its health it gives up and retreats
const LEASH := 2.2               # gives up when the explorer is this many territory radii from home
const SPIT_RANGE := 14.0
const CHARGE_RANGE := 13.0
const DIVE_RANGE := 11.0

var kind := "bite"
var territory := 16.0            # tempered (radius * territory_mult)
var radius := 16.0               # v4.7: the species' territory before the temper (a revive rebuilds from it)
var temper := {}                 # v4.7 §H3: the map's temper row, {} untempered
var alert_sec := ALERT_SEC
var windup_mult := 1.0
var low_hp := LOW_HP
var calm_sec := CALM_SEC
var leash := LEASH
var dmg_mult := 1.0              # read by Creature._dmg()
var speed_mult := 1.0            # read by the creature's chase speed
var reach := 2.6                 # bite reach (m, creature centre to explorer)
var state := "wander"            # wander | alert | chase | retreat
var phase := ""                  # in chase: "" | windup | strike | recover
var phase_t := 0.0
var alert_t := 0.0
var retreat_t := 0.0
var calm_t := 0.0
var cooldown := 0.0
var windups := 0                 # windups started (tests)
var last_windup := 0.0           # length of the windup that led to the latest strike
# one-frame events for the creature (cleared at the start of every tick)
var warned := false              # just entered alert: crouch, cry, glow
var windup_started := false
var strike_started := false
var retreated := false

func _init(attack: String = "bite", radius_m: float = 16.0, bite_reach: float = 2.6, t: Dictionary = {}) -> void:
	kind = attack if TELEGRAPH.has(attack) else "bite"
	radius = radius_m
	reach = bite_reach
	temper = t.duplicate()
	territory = radius_m * float(t.get("territory_mult", 1.0))
	alert_sec = float(t.get("alert_sec", ALERT_SEC))
	windup_mult = maxf(1.0, float(t.get("windup_mult", 1.0)))
	low_hp = float(t.get("low_hp", LOW_HP))
	calm_sec = float(t.get("calm_sec", CALM_SEC))
	leash = float(t.get("leash", LEASH))
	dmg_mult = float(t.get("dmg_mult", 1.0))
	speed_mult = float(t.get("speed_mult", 1.0))

## The windup before a strike (s): the attack's telegraph, lengthened by the temper, never below
## MIN_TELEGRAPH.
func windup_len() -> float:
	return maxf(TELEGRAPH[kind] * windup_mult, MIN_TELEGRAPH)

## sense: {d_player, d_home (explorer to the territory centre), can_reach (the explorer is in the
## creature's medium), safe (pod / cave mouth: it retreats), no_attack (in a cave: it only postures),
## hp_frac, threat (laser)}.
func tick(dt: float, sense: Dictionary) -> void:
	warned = false
	windup_started = false
	strike_started = false
	retreated = false
	calm_t = maxf(0.0, calm_t - dt)
	cooldown = maxf(0.0, cooldown - dt)
	var d_player: float = sense.get("d_player", 1e9)
	var d_home: float = sense.get("d_home", 1e9)
	var reachable: bool = sense.get("can_reach", true)
	var safe: bool = sense.get("safe", false)
	if sense.get("threat", false) and state != "retreat":
		_retreat()
		return
	match state:
		"wander":
			if calm_t <= 0.0 and reachable and not safe and (d_home < territory or d_player < territory * 0.6):
				state = "alert"
				alert_t = 0.0
				warned = true
		"alert":
			alert_t += dt
			if safe or not reachable or (d_home > territory * 1.3 and d_player > territory):
				state = "wander"
				calm_t = 2.0
			elif alert_t >= alert_sec:
				state = "chase"
				phase = ""
		"chase":
			if float(sense.get("hp_frac", 1.0)) < low_hp or safe or d_home > territory * leash or (not reachable and phase != "strike"):
				_retreat()
			else:
				_attack(dt, d_player, sense.get("no_attack", false))
		"retreat":
			retreat_t -= dt
			if retreat_t <= 0.0:
				state = "wander"
				calm_t = calm_sec

## Laser hit or a warning shot.
func threaten() -> void:
	if state != "retreat":
		_retreat()

func _retreat() -> void:
	state = "retreat"
	phase = ""
	phase_t = 0.0
	retreat_t = RETREAT_SEC
	retreated = true

func in_range(d: float) -> bool:
	match kind:
		"spit":
			return d < SPIT_RANGE
		"charge":
			return d < CHARGE_RANGE
		"dive":
			return d < DIVE_RANGE
	return d < reach

func _attack(dt: float, d_player: float, no_attack: bool) -> void:
	match phase:
		"":
			if cooldown <= 0.0 and not no_attack and in_range(d_player):
				phase = "windup"
				phase_t = 0.0
				windups += 1
				windup_started = true
		"windup":
			if no_attack:
				phase = ""
				cooldown = maxf(cooldown, CALLED_OFF_REST)   # a wavering glance must not restart it every frame
				return
			phase_t += dt
			if phase_t >= windup_len():
				last_windup = phase_t
				phase = "strike"
				phase_t = 0.0
				strike_started = true
		"strike":
			phase_t += dt
			if phase_t >= STRIKE_SEC[kind]:
				end_strike()
		"recover":
			phase_t += dt
			if phase_t >= RECOVER_SEC[kind]:
				phase = ""
				cooldown = 0.4

## The strike is over early (the charge hit, the dive reached the ground).
func end_strike() -> void:
	if phase == "strike":
		phase = "recover"
		phase_t = 0.0

func telegraph() -> float:
	return clampf(phase_t / windup_len(), 0.0, 1.0) if phase == "windup" else 0.0

## 0 calm, 1 warning or chasing, 2 winding up or striking.
func threat_level() -> int:
	if state == "chase" and (phase == "windup" or phase == "strike"):
		return 2
	return 1 if state == "alert" or state == "chase" else 0
