class_name PlayerPhysics
extends RefCounted
## Movement physics of the explorer (spec v4 §2), pure functions that Player calls and tests
## check directly. Game units: 1 G = Player.G_UNITS (22 m/s²), speeds in m/s.
##  * Friction: the boots can only push (accelerate or brake) as hard as μ·g — on ice (μ 0.08)
##    you speed up and stop slowly; on a low-gravity world you also stop slowly.
##  * Slopes: uphill speed × (1 - 0.9 sin θ), downhill up to +15 %. Steeper than 35° (ice: 15°)
##    you cannot climb and slide down by g (sin θ - μk cos θ), μk = 0.75 μ. A 2° hysteresis keeps
##    the state from flickering on a slope edge; on gentler ground friction brakes any slide.
##  * Air drag: quadratic, a = g (v / v_t)², with the terminal speed v_t = V_TERMINAL √(g_rel / ρ),
##    ρ the air density relative to 1 atm (= pressure_atm at similar temperatures).
##  * Buoyancy: a liquid of density ρ_l lifts g ρ_l / ρ_suit × (submerged share of FLOAT_SPAN);
##    the suit averages 0.95, so you float in water (head out), float higher in blackwater and
##    acid, ride on lava (still deadly) and sink to the bottom of a methane sea.

const CLIMB_MAX_DEG := 35.0
const ICE_CLIMB_MAX_DEG := 15.0
const HYSTERESIS_DEG := 2.0
const KINETIC := 0.75          # sliding friction share of the grip μ
const MIN_SLIDE := 0.06        # × g: the least pull of a slope that is too steep to stand on
const MAX_SLIDE_SPEED := 16.0
const UPHILL := 0.9            # speed × (1 - UPHILL sin θ) uphill
const DOWNHILL_MAX := 0.15     # up to +15 % downhill
const RESPONSE := 12.0         # how quickly speed follows the stick when grip allows (1/s)
const AIR_RESPONSE := 3.0      # air control (× stride scale), as before v4
const V_TERMINAL := 40.0       # m/s at 1 G under 1 atm
const MIN_DENSITY := 0.01
const SUIT_DENSITY := 0.95
const FLOAT_SPAN := 1.5        # m of the body (feet to neck) buoyancy acts on; the helmet stays out
const LIQUID_DENSITY := {"water": 1.0, "methane": 0.42, "blackwater": 1.1, "acid": 1.3, "lava": 3.1, "plasma": 0.0}
const SWIM_ACCEL := 5.0        # m/s² of strokes
const SWIM_UP := 0.6           # × g with Space held in a liquid you float in
const SEABED_SPEED := 0.4      # walking on the bottom of a liquid you sink in
const LIQUID_DAMP := 6.0       # 1/s vertical damping when fully submerged (no endless bobbing)
const SWIM_DEPTH := 0.9        # m of liquid at the feet from which you swim (or sink) instead of wading

## Largest horizontal acceleration or braking the boots can give (m/s²).
static func traction(mu: float, g: float) -> float:
	return maxf(mu, 0.0) * maxf(g, 0.0)

## Velocity v moved toward target: as quickly as RESPONSE allows, but never by more than
## a_max·dt in one step (friction-limited).
static func approach(v: Vector2, target: Vector2, a_max: float, dt: float, response: float = RESPONSE) -> Vector2:
	var dv := (target - v) * clampf(response * dt, 0.0, 1.0)
	var lim := a_max * dt
	if dv.length() > lim:
		dv = dv.normalized() * lim
	return v + dv

static func slope_deg(n: Vector3) -> float:
	return rad_to_deg(acos(clampf(n.normalized().y, -1.0, 1.0)))

## Horizontal unit vector pointing downhill (zero on flat ground).
static func downhill(n: Vector3) -> Vector2:
	var d := Vector2(n.x, n.z)
	return d.normalized() if d.length() > 1e-5 else Vector2.ZERO

static func climb_limit(surface: String) -> float:
	return ICE_CLIMB_MAX_DEG if surface == "ice" else CLIMB_MAX_DEG

## Too steep to stand on? was_steep: the answer last step (2° hysteresis).
static func too_steep(deg: float, surface: String, was_steep: bool = false) -> bool:
	var lim := climb_limit(surface)
	return deg > lim - HYSTERESIS_DEG if was_steep else deg > lim + 0.01

## Speed factor for moving along dir (unit, horizontal) on ground with normal n: the slope met
## along the path, not the steepest one (walking across a slope is level).
static func slope_factor(dir: Vector2, n: Vector3) -> float:
	if dir.length() < 1e-4:
		return 1.0
	var down := downhill(n)
	var tan_full := tan(deg_to_rad(slope_deg(n)))
	var along := dir.normalized().dot(down)     # > 0 downhill
	var s := sin(atan(tan_full * absf(along)))
	if along < 0.0:
		return 1.0 - UPHILL * s
	return 1.0 + minf(DOWNHILL_MAX, DOWNHILL_MAX * s / sin(deg_to_rad(30.0)))

## The stick's target with its uphill part removed (on ground too steep to climb).
static func steep_target(target: Vector2, n: Vector3) -> Vector2:
	var down := downhill(n)
	var a := target.dot(down)
	return target - down * a if a < 0.0 else target

## Downhill acceleration (m/s²) on a slope too steep to stand on.
static func slide_accel(deg: float, mu: float, g: float) -> float:
	var th := deg_to_rad(deg)
	return g * maxf(sin(th) - KINETIC * mu * cos(th), MIN_SLIDE)

static func air_density(pressure_atm: float) -> float:
	return maxf(pressure_atm, MIN_DENSITY)

## Terminal falling speed (m/s) for gravity g (game units) and surface pressure (atm).
static func terminal_speed(pressure_atm: float, g: float) -> float:
	return V_TERMINAL * sqrt(maxf(g, 0.001) / Player.G_UNITS / air_density(pressure_atm))

## Drag acceleration on a body moving at v.
static func drag(v: Vector3, pressure_atm: float, g: float) -> Vector3:
	var s := v.length()
	if s < 1e-4:
		return Vector3.ZERO
	var vt := terminal_speed(pressure_atm, g)
	return -v / s * g * (s / vt) * (s / vt)

static func liquid_density(kind: String) -> float:
	return float(LIQUID_DENSITY.get(kind, 0.0))

## Share (0..1) of FLOAT_SPAN below the surface when the feet are `depth` under it.
static func submersion(depth: float) -> float:
	return clampf(depth / FLOAT_SPAN, 0.0, 1.0)

## Upward acceleration from the liquid (gravity not included).
static func buoyancy(kind: String, depth: float, g: float) -> float:
	return g * liquid_density(kind) / SUIT_DENSITY * submersion(depth)

static func floats(kind: String) -> bool:
	return liquid_density(kind) >= SUIT_DENSITY

## How deep the feet hang when floating at rest; INF when you sink.
static func float_depth(kind: String) -> float:
	if not floats(kind):
		return INF
	return FLOAT_SPAN * SUIT_DENSITY / liquid_density(kind)
