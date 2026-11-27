class_name HazardEvent
extends RefCounted
## Timed hazard cycle: IDLE -> WARNING (warn_sec) -> ACTIVE (active_sec) -> COOLDOWN -> IDLE.
## Every event telegraphs for at least warn_sec (>= 5 s) before it hurts.

signal state_changed(new_state: int)

enum { IDLE, WARNING, ACTIVE, COOLDOWN }

var def: Dictionary
var state := IDLE
var timer := 0.0
var cycles := 0
var _rng := RandomNumberGenerator.new()

func _init(d: Dictionary, rng_seed: int) -> void:
	def = d
	_rng.seed = rng_seed
	timer = float(d["period_sec"]) * _rng.randf_range(0.35, 0.8)

func tick(dt: float) -> void:
	timer -= dt
	var guard := 0
	while timer <= 0.0 and guard < 8:
		guard += 1
		match state:
			IDLE: _set_state(WARNING, float(def["warn_sec"]))
			WARNING: _set_state(ACTIVE, float(def["active_sec"]))
			ACTIVE: _set_state(COOLDOWN, maxf(5.0, float(def["period_sec"]) * 0.2))
			COOLDOWN:
				cycles += 1
				_set_state(IDLE, float(def["period_sec"]) * _rng.randf_range(0.6, 1.0))

func _set_state(s: int, t: float) -> void:
	state = s
	timer += t
	state_changed.emit(s)

func force_warning() -> void:
	state = WARNING
	timer = float(def["warn_sec"])
	state_changed.emit(state)

func force_active() -> void:
	state = ACTIVE
	timer = float(def["active_sec"])
	state_changed.emit(state)

func is_active() -> bool:
	return state == ACTIVE

func is_warning() -> bool:
	return state == WARNING

## 0..1 ramp used by river surges: rises during the last part of the warning, 1 while active.
func intensity() -> float:
	match state:
		WARNING: return clampf(1.0 - timer / maxf(1.0, float(def["warn_sec"])), 0.0, 1.0) * 0.4
		ACTIVE: return 1.0
		COOLDOWN: return clampf(timer / 5.0, 0.0, 1.0) * 0.6
	return 0.0
