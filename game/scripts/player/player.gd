class_name Player
extends CharacterBody3D
## First-person explorer. Keyboard/mouse and touch (TouchControls writes input_move / look).
## External systems affect the player through push(), slow_factor and external_gravity_scale.
## v4 physics (spec §1–§2, PlayerPhysics): the surface underfoot (TerrainSurface via the world's
## surface_at) sets speed and grip μ (acceleration and braking ≤ μ·g); slopes slow you uphill
## and stop you above 35° (ice 15°), where you slide; air drag follows the planet's pressure;
## liquids (the world's liquid_at) float you, let you swim (Space rises) or sink you.

signal landed_hard(speed: float)

const CAPSULE_RADIUS := 0.4
const CAPSULE_HALF_HEIGHT := 0.9      # half of total height (1.8 m), origin at capsule centre
const EYE_HEIGHT := 0.65              # camera above origin
const HEAD_DEPTH := CAPSULE_HALF_HEIGHT + EYE_HEIGHT   # m of liquid over the feet that covers the helmet's eyes
const AUTO_FLOAT := 0.8               # × SWIM_UP: the suit's own lift while the head is under
const DIVE_PITCH := deg_to_rad(20.0)  # v4.2: swimming forward looking further down than this dives
const BREATH_MARGIN := 1.5            # the suit lets a dive go deeper only with this × the time back up…
const BREATH_SPARE := 3.0             # …plus these seconds of breath left
const WORLD_LIMIT := 740.0
const LOOK_YAW_DEG := 120.0      # arrow-key turn speed (degrees per second)
const LOOK_PITCH_DEG := 75.0
const LOOK_EASE := 0.15
const FALL_SAFE_SPEED := 15.0
const G_UNITS := 22.0                 # game gravity for 1 G (snappier than 9.81 m/s²)
const JUMP_VEL := 9.0                 # same leg push everywhere: jump height ~ 1/g (spec v3 §6)
const Surfaces = preload("res://data/surfaces.gd")

var move_speed := 7.0
var gravity := 22.0
var jump_vel := 9.0
var g_rel := 1.0                      # planet gravity in G
var pressure_atm := 1.0               # air density for drag (spec v4 §2)
var surface_id := "rock"              # TerrainSurface under the boots, sensed every physics step
var liquid_kind := ""                 # sea / lake liquid at the feet ("" = none)
var liquid_depth := 0.0               # m the feet are below its surface
var ground_normal := Vector3.UP       # heightfield normal under the boots
var on_terrain := false               # standing on the heightfield (slope rules apply), not on a prop
var swimming := false
var _dive_held := false   # v4.2 review: the suit refused to dive deeper (breath)
var stroke := 0                       # v4.2: -1 diving (looking down), +1 swimming up (looking up), 0 neither
var sinking := false                  # on the bottom of a liquid lighter than the suit
var sliding := false                  # on ground too steep to stand on
var move_factor := 1.0                # speed factor applied last step (surface × slope × liquid), HUD
var steep_flips := 0                  # times the too-steep state changed (tests: no flicker)
var speed_mult := 1.0                 # the role's (v4.6: the jet boots are read each step, speed_factor())
var slow_factor := 1.0                # hazards set this each frame; reset after use
var external_gravity_scale := 1.0     # gravity anomalies
var in_cave := false
var input_move := Vector2.ZERO        # touch joystick (x right, y forward)
var touch_jump := false
var touch_jump_held := false          # touch jump button held down (rocket suit)
var mouse_sensitivity := 0.0024
var yaw := 0.0
var pitch := 0.0
var controls_enabled := true

var camera: Camera3D
var rocket: RocketSuit
var flashlight: SpotLight3D
var _push := Vector3.ZERO      # per-frame velocity offset (currents, lifts); never retained
var _impulse := Vector3.ZERO   # one-shot velocity change (geysers, blasts); retained
var _was_on_floor := true
var _look_v := Vector2.ZERO
var _jump_latch := false
var _fall_speed := 0.0
var _bob := 0.0
var _step := 0.0
var _bob_y := 0.0
var camera_sink := 0.0       # hazards lower the eye (quicksand, thin ice dunk)
var shake := 0.0             # view shake amplitude (m); quakes, infrasound, giants' steps — decays
var jump_count := 0

func _init() -> void:
	name = "Player"
	floor_max_angle = deg_to_rad(52)
	floor_snap_length = 0.6
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = CAPSULE_RADIUS
	cap.height = CAPSULE_HALF_HEIGHT * 2.0
	col.shape = cap
	add_child(col)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.position = Vector3(0, EYE_HEIGHT, 0)
	camera.fov = 74.0
	camera.near = 0.08
	camera.far = 1400.0
	add_child(camera)
	flashlight = SpotLight3D.new()
	flashlight.name = "Flashlight"
	flashlight.spot_range = 45.0
	flashlight.spot_angle = 28.0
	flashlight.light_energy = 3.0
	flashlight.visible = false
	camera.add_child(flashlight)
	rocket = RocketSuit.new()
	rocket.name = "RocketSuit"
	rocket.position = Vector3(0, -CAPSULE_HALF_HEIGHT + 0.5, 0.3)
	add_child(rocket)
	Controls.ensure_actions()

func configure(planet: Dictionary) -> void:
	g_rel = float(planet.get("gravity_g", 1.0))
	gravity = float(planet.get("gravity_accel", gravity_for(g_rel)))
	jump_vel = float(planet.get("jump_vel", JUMP_VEL))
	pressure_atm = float(planet.get("pressure_atm", 1.0))

static func gravity_for(g: float) -> float:
	return G_UNITS * g

## Apex of a standing jump at g (game metres).
static func jump_height(g: float) -> float:
	return JUMP_VEL * JUMP_VEL / (2.0 * gravity_for(g))

## Walking cadence relative to 1 G: legs swing like pendulums, so ~ sqrt(g).
static func stride_scale(g: float) -> float:
	return sqrt(clampf(g, 0.05, 9.0))

## Per-frame velocity offset in m/s (river current, lava lift). Call every frame it applies.
func push(v: Vector3) -> void:
	_push += v

## One-shot velocity change (geyser eruption, explosion knock-back).
func add_impulse(v: Vector3) -> void:
	_impulse += v

func set_look(yaw_rad: float, pitch_rad: float) -> void:
	yaw = yaw_rad
	pitch = clampf(pitch_rad, -1.45, 1.45)
	rotation.y = yaw
	camera.rotation.x = pitch

func add_look(dx: float, dy: float) -> void:
	set_look(yaw - dx, pitch - dy)

## Arrow keys turn the view (spec v3.1 §4), easing in over LOOK_EASE seconds.
func _arrow_look(dt: float) -> void:
	var want := Vector2.ZERO
	if controls_enabled:
		want = Input.get_vector("look_left", "look_right", "look_down", "look_up")
	_look_v = _look_v.move_toward(want, dt / LOOK_EASE)
	if _look_v.length() > 0.001:
		add_look(deg_to_rad(LOOK_YAW_DEG) * _look_v.x * dt, -deg_to_rad(LOOK_PITCH_DEG) * _look_v.y * dt)

func toggle_flashlight() -> void:
	flashlight.visible = not flashlight.visible

## Footstep sound of what the boots are on (spec v3.2 §3.2, v4 §1): the world decides.
func surface() -> String:
	var w := get_parent()
	if w and w.has_method("footstep_surface"):
		return w.footstep_surface(global_position - Vector3(0, CAPSULE_HALF_HEIGHT, 0))
	return Surfaces.sound(surface_id)

## The helmet (the camera) is under a liquid the explorer floats in.
func head_under() -> bool:
	if not swimming:
		return false
	var w := get_parent()
	if w and w.has_method("liquid_at") and camera != null:
		return float(w.liquid_at(camera.global_position).get("depth", 0.0)) > 0.0
	return liquid_depth > HEAD_DEPTH

## HUD hint while the head is under ("" otherwise).
func head_under_hint() -> String:
	return ("점프 버튼으로 떠오르기" if InputMode.by_touch() else "Space로 떠오르기") if head_under() else ""

## How far the helmet is under the surface (m; 0 out of the liquid).
func head_depth() -> float:
	var w := get_parent()
	if swimming and w and w.has_method("liquid_at") and camera != null:
		return maxf(0.0, float(w.liquid_at(camera.global_position).get("depth", 0.0)))
	return maxf(0.0, liquid_depth - HEAD_DEPTH) if swimming else 0.0

## Seconds of breath with the head under: the tank over drowning plus the planet's own drain, at the rate
## GameState.apply_damage takes it (the role's oxygen use, the O₂ tank Mk.II — v4.4: left out before).
func breath_seconds() -> float:
	var drain := 0.0
	var w := get_parent()
	if w != null and w.get("planet") is Dictionary:
		drain = float(w.planet.get("o2_drain", 0.0))
	return GameState.oxygen / ((PlanetLiquid.drown_o2() + drain) * maxf(GameState.o2_factor(), 0.01))

## Swimming straight up (strokes or Space, m/s): Space never rises slower than this, at any gravity.
func rise_speed() -> float:
	return move_speed * speed_factor() * swim_factor()

## The walking speed factor: the role's and the jet boots' (v4.6: read each step, so boots that break
## or are upgraded change the stride at once, on the surface and in caves alike).
func speed_factor() -> float:
	return speed_mult * GameState.gear("jet_boots")

## Swimming speed (of walking): the suit's own, faster with the dive kit (v4.6).
func swim_factor() -> float:
	return Surfaces.SWIM_SPEED * GameState.gear("dive_kit", "swim")

## v4.6: the fall speed the legs take without harm — FALL_SAFE_SPEED, more with the shock legs.
static func safe_fall_speed() -> float:
	return GameState.gear("shock_legs")

## The suit damage of landing at `speed` m/s: 3 per m/s over the safe speed, less with the shock legs.
static func fall_damage(speed: float) -> float:
	return maxf(0.0, speed - safe_fall_speed()) * 3.0 * GameState.gear("shock_legs", "fall")

## A landing faster than FALL_SAFE_SPEED (landed_hard): the shock legs take it (and wear 3 % at Lv1),
## the suit takes what is left as a blow. Both worlds land through this. Returns the damage.
## v4.7 B3: the legs' cushion is read before they wear — the landing that wears them out is still cushioned.
static func hard_landing(speed: float) -> float:
	var dmg := fall_damage(speed)
	if speed > FALL_SAFE_SPEED:
		GameState.wear("shock_legs", 1.0)
	if dmg > 0.0:
		GameState.apply_damage(dmg, 0.0, "추락", true)
	return dmg

## Review (v4.2): the suit stops a dive that the breath left could not bring back up from — with a
## margin — so a dive by the on-screen rules is never an oxygen trap.
func breath_short() -> bool:
	if not head_under():
		return false
	var back := (head_depth() + 0.5) / maxf(rise_speed(), 0.5)
	return breath_seconds() < back * BREATH_MARGIN + BREATH_SPARE

## Status-panel line while swimming ("" otherwise): diving, stroking up, the suit's float with the head
## under, or how to dive from the surface (v4.2). Under water it shows the breath left.
func swim_status() -> String:
	return swim_words(stroke, head_under(), _dive_held, breath_seconds(), InputMode.by_touch()) if swimming else ""

## v4.8 U4: on a touch screen the line names the 점프 button, not the Space key.
func swim_words(going: int, under: bool, held: bool, breath_sec: float, touch: bool) -> String:
	var breath := "숨 %d초" % int(floor(breath_sec))
	var up := "점프 버튼으로 떠오르기" if touch else "Space로 떠오르기"
	if going < 0:
		return "물속 · 잠수 중 · %s · 시선을 들면 멈춤 · %s" % [breath, up]
	if under:
		if held:
			return "물속 · 숨이 모자라 더 내려갈 수 없음 · %s · %s" % [breath, up]
		if going > 0:
			return "물속 · 위로 헤엄치는 중 · %s" % breath
		return "물속 · 슈트가 떠오르는 중 · %s · %s" % [breath, up]
	return "수영 · 이동 %d%% · %s 위로 · 아래를 보며 %s 잠수" % [int(round(swim_factor() * 100.0)), "점프 버튼:" if touch else "Space", "앞으로 가면" if touch else "W"]

## v4.6: the jet boots wear by the ground walked (1 % per 150 m at Lv1), the dive kit by the time the
## helmet is under (1 % per 20 s) — only while each works, and not behind a menu.
func _wear_gear(dt: float, walking: bool) -> void:
	if GameState.menu_open:
		return
	if walking and GameState.gear("jet_boots") > 1.0:
		GameState.wear("jet_boots", Vector2(velocity.x, velocity.z).length() * dt)
	if swimming and GameState.gear("dive_kit") < 1.0 and head_under():
		GameState.wear("dive_kit", dt)

## Reads the ground and liquid under the feet from the world (planet, cave or test world).
func _sense() -> void:
	var w := get_parent()
	var feet := global_position - Vector3(0, CAPSULE_HALF_HEIGHT, 0)
	surface_id = w.surface_at(feet) if w and w.has_method("surface_at") else "rock"
	liquid_kind = ""
	liquid_depth = 0.0
	if w and w.has_method("liquid_at"):
		var lq: Dictionary = w.liquid_at(feet)
		liquid_kind = lq.get("kind", "")
		liquid_depth = float(lq.get("depth", 0.0)) if liquid_kind != "" else 0.0
	on_terrain = false
	ground_normal = Vector3.UP
	var hf = w.get("hf") if w else null
	if hf != null and not in_cave and not (w.has_method("in_cave") and w.in_cave()) and hf.has_method("normal_at"):
		on_terrain = feet.y < hf.height_at(feet.x, feet.z) + TerrainSurface.PROP_GAP
		if on_terrain:
			ground_normal = hf.normal_at(feet.x, feet.z)

## The first time something happens, its science note opens and its lens quiz waits (spec v4 §2).
func first_experience(key: String, note: String) -> void:
	if GameState.seen_notes.has("first:" + key):
		return
	GameState.seen_notes["first:" + key] = true
	if note != "" and not GameState.seen_notes.has(note):
		GameState.seen_notes[note] = true
		Events.science_note.emit(note)
	GameState.queue_quiz("first:" + key)

func forward() -> Vector3:
	return -camera.global_transform.basis.z

func _unhandled_input(event: InputEvent) -> void:
	if not controls_enabled:
		return
	# mouse look: with the pointer locked (C), or while dragging with the right button
	if event is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or (event.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0):
		var d := GameState.look_by(event.relative * mouse_sensitivity, false)   # v4.8 U2: the settings
		add_look(d.x, d.y)

func _physics_process(dt: float) -> void:
	var mv := Vector2.ZERO
	var jump := false
	var sprint := false
	if controls_enabled:
		mv = Input.get_vector("move_left", "move_right", "move_back", "move_forward")
		if input_move.length() > 0.05:
			mv = input_move
		jump = Input.is_action_pressed("jump") or touch_jump or touch_jump_held
		sprint = Input.is_action_pressed("sprint")
	_arrow_look(dt)
	_sense()
	var basis_y := Basis(Vector3.UP, yaw)
	var dir := (basis_y * Vector3(mv.x, 0, -mv.y))
	if dir.length() > 1.0:
		dir = dir.normalized()
	var dir2 := Vector2(dir.x, dir.z)
	var g := gravity * external_gravity_scale
	var surf := Surfaces.get_surface(surface_id)
	var on_floor := is_on_floor()
	var dens := PlayerPhysics.liquid_density(liquid_kind)
	var sub := PlayerPhysics.submersion(liquid_depth)
	var deep := liquid_depth > PlayerPhysics.SWIM_DEPTH and dens > 0.0
	swimming = deep and PlayerPhysics.floats(liquid_kind)
	sinking = deep and not swimming
	var spd := move_speed * speed_factor() * slow_factor * (1.6 if sprint else 1.0)
	var vh := Vector2(velocity.x, velocity.z)
	var was_steep := sliding
	sliding = false
	var can_jump := on_floor and not swimming
	if swimming:
		move_factor = swim_factor()
		vh = PlayerPhysics.approach(vh, dir2 * spd * move_factor, PlayerPhysics.SWIM_ACCEL, dt)
	elif on_floor:
		var a_max := PlayerPhysics.traction(float(surf["mu"]), g)
		move_factor = float(surf["speed"]) * (PlayerPhysics.SEABED_SPEED / float(surf["speed"]) if sinking else 1.0)
		var deg := PlayerPhysics.slope_deg(ground_normal) if on_terrain else 0.0
		# under a liquid the slope rule is off: a sunken explorer can always scramble back up the
		# seabed (a methane sea burns; it must never also trap)
		sliding = on_terrain and sub < 0.5 and PlayerPhysics.too_steep(deg, surface_id, was_steep)
		if sliding:
			# no footing: the uphill part of the stick is lost, the slope pulls you down
			var down := PlayerPhysics.downhill(ground_normal)
			var target := PlayerPhysics.steep_target(dir2 * spd * move_factor, ground_normal)
			var along := vh.dot(down)
			var across := PlayerPhysics.approach(vh - down * along, target - down * target.dot(down), a_max, dt)
			along += PlayerPhysics.slide_accel(deg, float(surf["mu"]), g) * dt
			along = minf(maxf(along, target.dot(down)), PlayerPhysics.MAX_SLIDE_SPEED)
			vh = across + down * along
			can_jump = false   # no footing to jump from
			if surface_id == "ice":
				first_experience("ice_slide", "friction_ice")
			else:
				first_experience("steep_slope", "incline")
		else:
			if on_terrain:
				move_factor *= PlayerPhysics.slope_factor(dir2, ground_normal)
			vh = PlayerPhysics.approach(vh, dir2 * spd * move_factor, a_max, dt)
			if surface_id == "ice" and vh.length() > 3.0:
				first_experience("ice_slide", "friction_ice")
	else:
		# in the air: the old floaty air control (low gravity drifts more)
		vh = vh.lerp(dir2 * spd, clampf(PlayerPhysics.AIR_RESPONSE * stride_scale(g_rel) * dt, 0, 1))
	if was_steep != sliding:
		steep_flips += 1
	velocity.x = vh.x
	velocity.z = vh.y
	stroke = 0
	if sub > 0.0 and dens > 0.0:
		var vy0 := velocity.y
		# buoyancy and liquid damping instead of free fall and air drag
		velocity.y += (PlayerPhysics.buoyancy(liquid_kind, liquid_depth, g) - g) * dt
		velocity.y *= 1.0 - clampf(PlayerPhysics.LIQUID_DAMP * sub * dt, 0.0, 1.0)
		_dive_held = false
		if swimming and jump:
			velocity.y += PlayerPhysics.SWIM_UP * g * dt
			# never slower than stroking up, at any gravity (low-gravity buoyancy alone is slow)
			velocity.y = maxf(velocity.y, move_toward(vy0, rise_speed(), (PlayerPhysics.SWIM_ACCEL + g) * dt))
		elif swimming and mv.y > 0.3 and pitch < -DIVE_PITCH and breath_short():
			_dive_held = true   # not enough breath to go deeper and back: the suit's float takes over
			velocity.y += PlayerPhysics.SWIM_UP * AUTO_FLOAT * g * dt
		elif swimming and mv.y > 0.3 and absf(pitch) > DIVE_PITCH:
			# v4.2 §6.4: swimming forward while looking down dives (looking up, rises) along the view;
			# the suit's float bladder waits while the explorer strokes
			velocity.y = move_toward(velocity.y, sin(pitch) * spd * swim_factor(), (PlayerPhysics.SWIM_ACCEL + g) * dt)
			stroke = -1 if pitch < 0.0 else 1
		elif swimming and head_under():
			# the suit's float bladder: with the helmet under it lifts on its own (Space is faster)
			velocity.y += PlayerPhysics.SWIM_UP * AUTO_FLOAT * g * dt
		if swimming:
			first_experience("swim", "buoyancy")
		elif sinking:
			first_experience("sink", "buoyancy")
	else:
		velocity.y -= g * dt
		if not on_floor:
			velocity += PlayerPhysics.drag(velocity, pressure_atm, g) * dt
			if -velocity.y > PlayerPhysics.terminal_speed(pressure_atm, g) * 0.8:
				first_experience("terminal", "terminal_velocity")
	var lift := rocket.step(dt, jump and sub < 0.5, on_floor)
	if lift > 0.0:
		_jump_latch = true   # landing with jump still held after thrusting does not jump again
		velocity.y = minf(velocity.y + lift * dt, RocketSuit.MAX_RISE)
		shake = maxf(shake, 0.03)   # plan W3: a slight rumble while the suit fires
	if not jump:
		_jump_latch = false
	if jump and can_jump and not _jump_latch:
		velocity.y = jump_vel * GameState.gear("jet_boots", "jump")
		jump_count += 1
		Audio.play("jump", -10.0)
	velocity += _impulse
	_impulse = Vector3.ZERO
	velocity.y = maxf(velocity.y, -60.0)
	var base_vel := velocity
	velocity += _push
	_fall_speed = maxf(0.0, -velocity.y)   # speed at touchdown: braking with the rocket counts
	move_and_slide()
	# the push only lasts this frame: restore the un-pushed velocity, but keep what
	# collisions did to the vertical speed (landing / hitting a ceiling)
	var slid_y := velocity.y
	velocity = base_vel
	if is_on_floor() or is_on_ceiling():
		velocity.y = slid_y
	_push = Vector3.ZERO
	slow_factor = 1.0
	on_floor = is_on_floor()
	if on_floor and not _was_on_floor and _fall_speed > 3.0:
		Audio.land(AudioRules.land_strength(_fall_speed), surface())   # spec v3.2 §3.2: louder the faster you fall
	if on_floor and not _was_on_floor and _fall_speed > FALL_SAFE_SPEED:
		landed_hard.emit(_fall_speed)
	if on_floor:
		_fall_speed = 0.0
	_was_on_floor = on_floor
	_wear_gear(dt, on_floor and mv.length() > 0.05)
	if absf(global_position.x) > WORLD_LIMIT or absf(global_position.z) > WORLD_LIMIT:
		global_position.x = clampf(global_position.x, -WORLD_LIMIT, WORLD_LIMIT)
		global_position.z = clampf(global_position.z, -WORLD_LIMIT, WORLD_LIMIT)
	# head bob
	var hv := Vector2(velocity.x, velocity.z).length()
	if on_floor and hv > 0.5:
		var cadence := stride_scale(g_rel * external_gravity_scale)
		_bob += dt * hv * 1.6 * cadence
		_bob_y = sin(_bob) * 0.04 / maxf(cadence, 0.5)
		_step += dt * hv * cadence
		if _step > 3.2:
			_step = 0.0
			Audio.footstep(surface(), clampf((hv - 7.0) / 4.0, 0.0, 1.0) * 3.0)   # sprinting lands harder
	else:
		_bob_y = move_toward(_bob_y, 0.0, dt * 0.2)
	camera.position.y = EYE_HEIGHT + _bob_y - camera_sink
	if shake > 0.001:
		camera.h_offset = randf_range(-shake, shake)
		camera.v_offset = randf_range(-shake, shake)
		shake = move_toward(shake, 0.0, dt * 0.6)
	elif camera.h_offset != 0.0 or camera.v_offset != 0.0:
		camera.h_offset = 0.0
		camera.v_offset = 0.0
	touch_jump = false
