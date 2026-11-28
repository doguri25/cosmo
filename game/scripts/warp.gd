extends Node3D
## Warp sequence (spec v3.2 §4.1): the Arcadia cruiser (3dassets.dev CC0) charges its drive
## (engine glow, tremor), jumps through a light-speed tunnel (warp_tunnel.gdshader: star
## streaks, speed lines, colour fringes, a flash and a shake at entry) and drops out in front
## of the destination, which grows with a glowing atmosphere rim as the ship slows down.
## UI in the HUD style: route card, destination card, phase plate and a segmented bar.
## Enter, Space or a tap skips to the arrival; another press lands at once. The planet loads
## exactly once (tree metas next_planet / next_region / spawn_at, then world.tscn).
## v4 §7: a trip to another region of the same planet is a short flight in the same scene
## (lift-off, low orbit, landing; the planet is close from the start).

const Planets = preload("res://data/planets.gd")
const Items = preload("res://data/items.gd")
const Hazards = preload("res://data/hazards.gd")
const Regions = preload("res://data/regions.gd")
const TUNNEL := preload("res://shaders/warp_tunnel.gdshader")
const RIM := preload("res://shaders/rim.gdshader")
const SKIP_ARRIVAL := 0.6      # arrival seconds left after a skip
const INPUT_GRACE := 0.15      # presses this early belong to the button that started the warp
const PRESS_GAP := 0.3         # a tap also sends a mouse click: one press per 0.3 s
const TUBE_LEN := 640.0
const TUBE_R := 28.0
const PLANET_R := 70.0
const PLANET_FAR := Vector3(0, 6, -1600)     # a point at the tunnel's end ...
const PLANET_NEAR := Vector3(34, 46, -215)    # ... then large, above the ship, as it slows
const PHASES := {
	"charge": ["PHASE 1 / 3 · CHARGE", "워프 드라이브 충전"],
	"jump": ["PHASE 2 / 3 · JUMP", "초광속 도약"],
	"arrival": ["PHASE 3 / 3 · ARRIVAL", "%s 궤도 진입"],
}
const PHASES_SHORT := {
	"charge": ["PHASE 1 / 3 · LIFT-OFF", "탐사정 이륙"],
	"jump": ["PHASE 2 / 3 · FLIGHT", "저궤도 비행"],
	"arrival": ["PHASE 3 / 3 · LANDING", "%s 착륙"],
}

var target := "aether"
var origin := ""
var target_region := "main"    # v4 §7 (tree meta warp_region)
var origin_region := "main"
var short := false             # another region of the same planet: a short flight
var change_scene := true       # tests keep the warp scene
var loads := 0                 # scene changes requested (must end at 1)
var low := false
var ui: CanvasLayer
var phase_label: Label
var phase_kicker: Label
var remaining_label: Label
var progress_bar: SegmentBar
var _p: Dictionary
var _t := 0.0
var _dur := 4.0
var _charge := 1.0
var _arrive := 1.2
var _done := false
var _phase := ""
var _last_press := -10.0
var _scroll := 0.0
var _shake := 0.0
var _remain_shown := -1
var _rng := RandomNumberGenerator.new()
var _cam: Camera3D
var _ship: Node3D
var _engine: OmniLight3D
var _engine_glow: Array = []
var _tunnel_mat: ShaderMaterial
var _end_glow: MeshInstance3D
var _planet: Node3D
var _atmo_mat: ShaderMaterial
var _flash: ColorRect
var _top: BoxContainer
var _route_card: PanelContainer
var _info_card: PanelContainer
var _spacer: Control
var _bottom: VBoxContainer

func _ready() -> void:
	target = get_tree().get_meta("warp_target", "aether")
	target_region = get_tree().get_meta("warp_region", "main")
	if not Regions.has_region(target, target_region):
		target_region = "main"
	origin = GameState.current_planet
	origin_region = GameState.current_region
	short = Travel.is_short(target)
	low = GameState.quality == "low"
	_p = Regions.planet_view(target, target_region)
	_dur = Travel.duration(short)
	_charge = minf(1.0, _dur * 0.3)
	_arrive = _dur * 0.3
	Audio.stop_all()
	Audio.warp_sequence(_dur, _charge, _dur - _arrive)   # sounds on this screen's own phase times
	_build_scene()
	_build_ui()
	get_viewport().size_changed.connect(func(): _layout(get_viewport().get_visible_rect().size))
	_layout(get_viewport().get_visible_rect().size)
	UIStyle.slide_in(_route_card, 0.05)
	UIStyle.slide_in(_info_card, 0.12, Vector2(48, 0))
	UIStyle.slide_in(_bottom, 0.2, Vector2(0, 40))
	advance(0.0)

func duration() -> float:
	return _dur

func charge_time() -> float:
	return _charge

func arrival_time() -> float:
	return _arrive

func phase() -> String:
	if _t < _charge:
		return "charge"
	if _t < _dur - _arrive:
		return "jump"
	return "arrival"

func tunnel_material() -> ShaderMaterial:
	return _tunnel_mat

func _process(dt: float) -> void:
	advance(minf(dt, 0.1))   # a loading hitch must not swallow the charge

## Moves the sequence on by dt seconds (tests drive it directly).
func advance(dt: float) -> void:
	if _done:
		return
	_t += dt
	var ph := phase()
	if ph != _phase:
		if ph == "jump" or (ph == "arrival" and _phase == "charge"):
			_flash.color.a = 0.85      # light-speed entry (or a skip straight to the arrival)
			_shake = 0.16
		_phase = ph
		_show_phase(ph)
	_animate(dt)
	_update_ui()
	if _t >= _dur:
		_finish()

## Enter / tap: first to the arrival, then straight down to the surface.
func skip() -> void:
	if _done:
		return
	if phase() != "arrival":
		var was := _phase
		_t = maxf(_t, _dur - minf(_arrive, SKIP_ARRIVAL))
		_flash.color.a = 0.85
		_shake = 0.12
		_phase = "arrival"
		_show_phase("arrival")
		Audio.warp_phase("arrive")   # the arrival sound now, not on the skipped timeline
		if was == "charge":
			_scroll += 200.0
	else:
		_finish()

func _unhandled_input(e: InputEvent) -> void:
	var press := false
	if e is InputEventKey:
		press = e.pressed and not e.echo and e.physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]
	elif e is InputEventScreenTouch:
		press = e.pressed
	elif e is InputEventMouseButton:
		press = e.pressed and e.button_index == MOUSE_BUTTON_LEFT
	if not press:
		return
	get_viewport().set_input_as_handled()
	if _t < INPUT_GRACE or _t - _last_press < PRESS_GAP:
		return
	_last_press = _t
	skip()

func _finish() -> void:
	if _done:
		return
	_done = true
	loads += 1
	var tr := get_tree()
	tr.set_meta("next_planet", target)
	tr.set_meta("next_region", target_region)
	tr.set_meta("spawn_at", "")
	if change_scene:
		tr.change_scene_to_file("res://scenes/world.tscn")

# ------------------------------------------------------------------ 3D
func _build_scene() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.004, 0.016)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.42, 0.55)
	env.glow_enabled = not low
	env.glow_intensity = 0.9
	env.glow_bloom = 0.08
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-24, 58, 0)
	sun.light_energy = 1.3
	add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 64.0
	_cam.far = 4000.0
	add_child(_cam)
	_cam.look_at_from_position(Vector3(0, 6.0, 26.0), Vector3(0, 2.0, -12.0))   # chase view (the hull is 21 m long)
	_ship = load("res://assets/thirdparty/cruiser_core.glb").instantiate()
	_ship.rotation.y = PI
	add_child(_ship)
	_engine = OmniLight3D.new()
	_engine.light_color = Color("#7dd3fc")
	_engine.omni_range = 7.0
	_engine.position = Vector3(0, 1.6, 15.5)
	add_child(_engine)
	var glow_mat := ToolFX.sprite_material(Color("#BAF3FF"), Color("#38E0F8"))
	for x in [-1.3, 1.3]:
		var g := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(1.9, 1.9)
		q.material = glow_mat
		g.mesh = q
		g.position = Vector3(x, 1.5, 10.9)
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(g)
		_engine_glow.append(g)
	# light-speed tunnel: open cylinder along -Z, its far end (UV.y = 0) ahead of the ship
	var tube := MeshInstance3D.new()
	tube.name = "WarpTunnel"
	var cm := CylinderMesh.new()
	cm.top_radius = TUBE_R
	cm.bottom_radius = TUBE_R
	cm.height = TUBE_LEN
	cm.radial_segments = 32 if low else 48
	cm.rings = 12
	cm.cap_top = false
	cm.cap_bottom = false
	_tunnel_mat = ShaderMaterial.new()
	_tunnel_mat.shader = TUNNEL
	_tunnel_mat.set_shader_parameter("tube_len", TUBE_LEN)
	_tunnel_mat.set_shader_parameter("aberration", 0.0 if low else 0.07)
	_tunnel_mat.set_shader_parameter("detail", 0.0 if low else 1.0)
	_tunnel_mat.set_shader_parameter("columns", 110.0 if low else 150.0)
	var sky_col := Color(_p["weather"]["clear"]["sky_bot"])
	_tunnel_mat.set_shader_parameter("tint", Color("#7DD3FC").lerp(sky_col, 0.35))
	cm.material = _tunnel_mat
	tube.mesh = cm
	tube.rotation.x = -PI / 2
	tube.position = Vector3(0, 0, -TUBE_LEN * 0.5 + 40.0)
	tube.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tube)
	_end_glow = MeshInstance3D.new()
	var eq := QuadMesh.new()
	eq.size = Vector2(90, 90)
	eq.material = ToolFX.sprite_material(Color("#E0F7FF"), Color("#38E0F8").lerp(sky_col, 0.4))
	_end_glow.mesh = eq
	_end_glow.position = Vector3(0, 0, -TUBE_LEN + 60.0)
	add_child(_end_glow)
	# destination planet with an atmosphere shell (fresnel rim)
	_planet = Node3D.new()
	_planet.position = PLANET_FAR
	add_child(_planet)
	var body := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = PLANET_R
	sm.height = PLANET_R * 2.0
	sm.radial_segments = 48 if low else 72
	sm.rings = 24 if low else 36
	var pm := StandardMaterial3D.new()
	var g: Dictionary = _p["ground"]
	pm.albedo_color = Color(g["mid"]).lerp(Color(g["high"]), 0.25)
	pm.albedo_texture = Water.noise_tex()
	pm.uv1_scale = Vector3(3, 2, 1)
	pm.emission_enabled = true
	pm.emission = Color(_p["liquid"]["emissive"]).lerp(sky_col, 0.3) * 0.35
	pm.roughness = 0.9
	sm.material = pm
	body.mesh = sm
	_planet.add_child(body)
	var shell := MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = PLANET_R * 1.07
	ss.height = PLANET_R * 2.14
	ss.radial_segments = sm.radial_segments
	ss.rings = sm.rings
	_atmo_mat = ShaderMaterial.new()
	_atmo_mat.shader = RIM
	_atmo_mat.set_shader_parameter("rim_color", sky_col.lerp(Color("#38E0F8"), 0.25))
	_atmo_mat.set_shader_parameter("rim_power", 2.2)
	_atmo_mat.set_shader_parameter("rim_strength", 0.0)
	_atmo_mat.set_shader_parameter("fade_near", 1.0e5)
	_atmo_mat.set_shader_parameter("fade_far", 2.0e5)
	ss.material = _atmo_mat
	shell.mesh = ss
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_planet.add_child(shell)

func _animate(dt: float) -> void:
	var ph := phase()
	var kc := clampf(_t / _charge, 0.0, 1.0)
	var kj := clampf((_t - _charge) / 0.3, 0.0, 1.0)            # first 0.3 s of the jump
	var ka := clampf((_t - (_dur - _arrive)) / _arrive, 0.0, 1.0)
	var speed := 0.0
	var stretch := 0.0
	var inten := 0.0
	var fov := 64.0
	var engine := 1.0
	var base_shake := 0.0
	match ph:
		"charge":
			speed = lerpf(6.0, 40.0, kc * kc)
			stretch = 0.12 * smoothstep(0.6, 1.0, kc)
			inten = 0.75
			fov = lerpf(64.0, 58.0, kc)
			engine = lerpf(0.5, 2.6, kc)
			base_shake = 0.008 + 0.03 * kc
		"jump":
			speed = lerpf(40.0, 900.0, smoothstep(0.0, 1.0, kj))
			stretch = lerpf(0.12, 1.0, smoothstep(0.0, 1.0, kj))
			inten = 1.0
			fov = lerpf(58.0, 90.0, 1.0 - pow(1.0 - kj, 3.0))
			engine = 2.6 + sin(_t * 47.0) * 0.4
			base_shake = 0.03
		"arrival":
			var slow := 1.0 - pow(1.0 - clampf(ka / 0.6, 0.0, 1.0), 3.0)
			speed = lerpf(900.0, 8.0, slow)
			stretch = lerpf(1.0, 0.0, slow)
			inten = lerpf(1.0, 0.35, smoothstep(0.0, 0.8, ka))
			fov = lerpf(90.0, 62.0, slow)
			engine = lerpf(2.6, 0.9, ka)
			base_shake = 0.02 * (1.0 - ka)
	if short:   # low orbit, not light speed: faint streaks, a small push of the view
		speed *= 0.3
		stretch *= 0.25
		inten *= 0.55
		fov = lerpf(64.0, fov, 0.4)
	_scroll += speed * dt
	_tunnel_mat.set_shader_parameter("scroll", _scroll)
	_tunnel_mat.set_shader_parameter("stretch", stretch)
	_tunnel_mat.set_shader_parameter("intensity", inten)
	_end_glow.visible = stretch > 0.05
	_end_glow.scale = Vector3.ONE * (0.4 + 0.8 * stretch)
	_cam.fov = fov
	_engine.light_energy = engine
	for gl in _engine_glow:
		gl.scale = Vector3.ONE * (0.45 + engine * 0.26) * (1.0 + 0.08 * sin(_t * 53.0 + gl.position.x))
	# planet: a point at the tunnel's end, then it grows as the ship slows (ease-out); a short
	# flight stays in low orbit, the planet close all the way
	var near := 1.0 if short else 1.0 - pow(1.0 - ka, 3.0)
	_planet.position = PLANET_FAR.lerp(PLANET_NEAR, near)
	_planet.rotation.y += dt * 0.12
	_atmo_mat.set_shader_parameter("rim_strength", lerpf(0.6, 2.4, near))
	# ship tremor and camera shake
	_ship.position.y = sin(_t * 3.0) * 0.06
	_ship.rotation.z = sin(_t * 1.7) * 0.04 + (sin(_t * 61.0) * 0.012 * kc if ph == "charge" else 0.0)
	_shake = maxf(base_shake, _shake - dt * 0.35)
	_cam.h_offset = _rng.randf_range(-1.0, 1.0) * _shake
	_cam.v_offset = _rng.randf_range(-1.0, 1.0) * _shake
	_flash.color.a = maxf(0.0, _flash.color.a - dt * 2.6)

# ------------------------------------------------------------------ UI
func _build_ui() -> void:
	ui = CanvasLayer.new()
	ui.layer = 5
	add_child(ui)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(root)
	_flash = ColorRect.new()
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.color = Color(0.78, 0.96, 1.0, 0.0)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_flash)
	_top = BoxContainer.new()
	_top.anchor_right = 1.0
	_top.offset_left = 16
	_top.offset_right = -16
	_top.offset_top = 16
	_top.add_theme_constant_override("separation", 12)
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_top)
	_route_card = _card(UIStyle.PRIMARY)
	_top.add_child(_route_card)
	_spacer = Control.new()
	_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top.add_child(_spacer)
	_info_card = _card(UIStyle.VIOLET)
	_top.add_child(_info_card)
	_fill_route(_route_card.get_child(0))
	_fill_info(_info_card.get_child(0))
	_bottom = VBoxContainer.new()
	_bottom.anchor_left = 0.5
	_bottom.anchor_right = 0.5
	_bottom.anchor_top = 1.0
	_bottom.anchor_bottom = 1.0
	_bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_bottom.offset_bottom = -20
	_bottom.add_theme_constant_override("separation", 8)
	_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_bottom)
	phase_kicker = UIStyle.kicker("", UIStyle.PRIMARY)
	_bottom.add_child(phase_kicker)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bottom.add_child(row)
	phase_label = UIStyle.plate("", UIStyle.HIGHLIGHT, 26)
	phase_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(phase_label)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(gap)
	var skip_b := UIStyle.style_button(Button.new(), UIStyle.PRIMARY, 17)
	skip_b.text = "건너뛰기" if DisplayServer.is_touchscreen_available() else "건너뛰기 Enter"
	skip_b.focus_mode = Control.FOCUS_NONE
	skip_b.pressed.connect(func(): if _t - _last_press >= PRESS_GAP: _last_press = _t; skip())
	row.add_child(skip_b)
	progress_bar = SegmentBar.new()
	progress_bar.custom_minimum_size = Vector2(0, 18)
	progress_bar.bounds = [_charge / _dur, (_dur - _arrive) / _dur]
	_bottom.add_child(progress_bar)

func _card(accent: Color) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UIStyle.panel(0.86, accent))
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.add_child(v)
	return pc

func _tag(latin: String, ko: String, col: Color) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	h.add_child(UIStyle.kicker(latin, col))
	h.add_child(UIStyle.label(ko, 16, UIStyle.MUTED))
	return h

func _fill_route(v: VBoxContainer) -> void:
	if short:
		_fill_short_route(v)
		return
	v.add_child(_tag("WARP ROUTE", "아르카디아호 항로", UIStyle.PRIMARY))
	var from_p: Dictionary = Planets.ALL.get(origin, {})
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_child(PlanetIcon.make(target, 56.0))   # v4 §8
	if not from_p.is_empty() and origin != target:
		row.add_child(UIStyle.label(from_p["name"], 22, UIStyle.TEXT, "heavy"))
		row.add_child(UIStyle.label("→", 22, UIStyle.PRIMARY, "heavy"))
	row.add_child(UIStyle.label(_p["name"], 22, UIStyle.HIGHLIGHT, "heavy"))
	v.add_child(row)
	var sec := Sectors.name_of(_p["sector"])
	if not from_p.is_empty() and from_p["sector"] != _p["sector"]:
		sec = "%s → %s" % [Sectors.name_of(from_p["sector"]), sec]
	v.add_child(UIStyle.label("%s · 거리 %.1f광년" % [sec, route_ly()], 16, UIStyle.PRIMARY))
	v.add_child(UIStyle.label("착륙 지역 · %s" % Regions.name_of(target, target_region), 16, UIStyle.TEXT))
	remaining_label = UIStyle.label("", 18, UIStyle.TEXT, "display")
	v.add_child(remaining_label)

## Region to region on the same planet (v4 §7): from the pod, a short low-orbit flight.
func _fill_short_route(v: VBoxContainer) -> void:
	v.add_child(_tag("REGION FLIGHT", "지역 이동 · 탐사정", UIStyle.PRIMARY))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 10)
	row.add_child(PlanetIcon.make(target, 56.0, target_region))   # v4 §8: the region's thumbnail
	row.add_child(UIStyle.label(Regions.name_of(origin, origin_region), 22, UIStyle.TEXT, "heavy"))
	row.add_child(UIStyle.label("→", 22, UIStyle.PRIMARY, "heavy"))
	row.add_child(UIStyle.label(Regions.name_of(target, target_region), 22, UIStyle.HIGHLIGHT, "heavy"))
	v.add_child(row)
	v.add_child(UIStyle.label("%s · 저궤도 비행" % _p["name"], 16, UIStyle.PRIMARY))
	remaining_label = UIStyle.label("", 18, UIStyle.TEXT, "display")
	v.add_child(remaining_label)

## Light years between the two worlds' catalogue distances (from Sol), as the planet tab lists them.
func route_ly() -> float:
	var from_p: Dictionary = Planets.ALL.get(origin, {})
	var d := float(_p["science"]["dist_ly"])
	if from_p.is_empty() or origin == target:
		return d
	return absf(d - float(from_p["science"]["dist_ly"]))

func _fill_info(v: VBoxContainer) -> void:
	v.add_child(_tag("DESTINATION", "목적지 정보", UIStyle.VIOLET))
	v.add_child(UIStyle.plate(_p["short_name"], UIStyle.VIOLET, 24, "display"))
	var tl := UIStyle.label(_p["type_label"], 16, UIStyle.MUTED)
	tl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(tl)
	if target_region != "main" or short:
		var rd := UIStyle.label("%s — %s" % [Regions.name_of(target, target_region), Regions.get_region(target, target_region).get("desc", "")], 16, UIStyle.TEXT)
		rd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(rd)
	var hz := []
	for h in Regions.hazards_for(target, target_region):
		hz.append(h["name"])
	var gear := []
	for id in _p.get("recommended", []):
		var it: Dictionary = Items.by_id(id)
		if not it.is_empty():
			gear.append(it["name"] + (" (보유)" if GameState.has_item(id) else ""))
	v.add_child(_fact("중력", "%.2f G" % float(_p["gravity_g"])))
	v.add_child(_fact("대기", _p["atmosphere"]))
	v.add_child(_fact("호흡", _p["o2_status"]))
	v.add_child(_fact("위험", " · ".join(hz) if not hz.is_empty() else "없음", UIStyle.HIGHLIGHT if not hz.is_empty() else UIStyle.TEXT))
	v.add_child(_fact("추천 장비", ", ".join(gear) if not gear.is_empty() else "없음"))

func _fact(key: String, value: String, col: Color = UIStyle.TEXT) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var k := UIStyle.label(key, 16, UIStyle.MUTED)
	k.custom_minimum_size = Vector2(84, 0)
	h.add_child(k)
	var val := UIStyle.label(value, 16, col)
	val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(val)
	return h

func _layout(sz: Vector2) -> void:
	var portrait := sz.y > sz.x
	_top.vertical = portrait
	_spacer.visible = not portrait
	for c in [_route_card, _info_card]:
		c.custom_minimum_size.x = 0.0 if portrait else 430.0
	var w := minf(640.0, sz.x - 32.0)
	_bottom.offset_left = -w * 0.5
	_bottom.offset_right = w * 0.5

func _show_phase(ph: String) -> void:
	var t: Array = PHASES_SHORT[ph] if short else PHASES[ph]
	phase_kicker.text = t[0]
	var dest: String = Regions.name_of(target, target_region) if short else _p["name"]
	phase_label.text = (t[1] % dest) if ph == "arrival" else t[1]
	var col: Color = {"charge": UIStyle.HIGHLIGHT, "jump": UIStyle.PRIMARY, "arrival": UIStyle.GREEN}[ph]
	phase_label.add_theme_stylebox_override("normal", UIStyle.slant(col, col.lightened(0.2), 0, 18.0, 4.0))
	phase_kicker.add_theme_color_override("font_color", col)

func _update_ui() -> void:
	var left := maxf(0.0, _dur - _t)
	var shown := int(ceil(left * 10.0))
	if shown != _remain_shown:
		_remain_shown = shown
		remaining_label.text = "남은 시간 %.1f초" % (shown / 10.0)
	progress_bar.set_progress(clampf(_t / _dur, 0.0, 1.0))

## Slanted segments in three groups (charge / jump / arrival) that light up with progress.
class SegmentBar extends Control:
	const COUNT := 28
	var progress := 0.0
	var bounds := [0.25, 0.7]

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_progress(p: float) -> void:
		if absf(p - progress) > 0.002:
			progress = p
			queue_redraw()

	func _col(f: float) -> Color:
		if f < bounds[0]:
			return UIStyle.HIGHLIGHT
		return UIStyle.PRIMARY if f < bounds[1] else UIStyle.GREEN

	func _draw() -> void:
		var h := size.y
		var sk := h * 0.5
		var gap := 4.0
		var w := (size.x - sk - gap * (COUNT - 1)) / COUNT
		for i in COUNT:
			var x := i * (w + gap)
			var col := _col((i + 0.5) / COUNT)
			var poly := PackedVector2Array([Vector2(x + sk, 0), Vector2(x + sk + w, 0), Vector2(x + w, h), Vector2(x, h)])
			draw_colored_polygon(poly, Color(col, 0.14))
			var f := clampf(progress * COUNT - i, 0.0, 1.0)
			if f > 0.0:
				draw_colored_polygon(poly, Color(col, 0.3 + 0.65 * f))
		for b in bounds:
			var bx: float = float(b) * (size.x - sk) + sk * 0.5
			draw_line(Vector2(bx, -5), Vector2(bx, h + 5), Color(UIStyle.TEXT, 0.7), 2.0)
