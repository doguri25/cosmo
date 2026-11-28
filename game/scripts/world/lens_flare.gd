extends Control
## Lens flare (spec v2 §3): when the sun is on screen and not behind terrain, draws an
## additive glow at the sun and ghost discs along the sun -> screen-centre axis.

## [position along the axis (0 = sun, 1 = centre, 2 = mirrored), radius px, alpha, tint]
const GHOSTS := [
	[0.42, 18.0, 0.10, 0],
	[0.68, 40.0, 0.07, 1],
	[0.95, 10.0, 0.16, 0],
	[1.22, 62.0, 0.05, 2],
	[1.5, 24.0, 0.09, 1],
	[1.85, 90.0, 0.04, 2],
]
const TINTS := [Color("#38E0F8"), Color("#FBBF24"), Color("#F43F5E")]

var world: Node = null
var _alpha := 0.0
var _sun_px := Vector2.ZERO
var _sun_col := Color.WHITE
var _occluded := false
var _ray_timer := 0.0
var _glow: GradientTexture2D
var _ghost: GradientTexture2D
var _scale := 1.0

## Size of the sun glow for a sky: a small, distant sun (sky "sun_size" < 1, e.g. Glacies-VII)
## gets a smaller glow; big suns keep the normal one (their discs already read as big).
static func glow_scale(fx: Dictionary) -> float:
	return clampf(float(fx.get("sun_size", 1.0)), 0.5, 1.0)

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = m

func _process(dt: float) -> void:
	var target := 0.0
	if world and world.player and world.get("sky") and world.sky.sun:
		var cam: Camera3D = world.player.camera
		var sun: DirectionalLight3D = world.sky.sun
		var to_sun := sun.global_transform.basis.z.normalized()
		var far := cam.global_position + to_sun * 2000.0
		if cam.is_current() and not cam.is_position_behind(far):
			_sun_px = cam.unproject_position(far)
			var vs := get_viewport_rect().size
			if Rect2(Vector2.ZERO, vs).grow(60.0).has_point(_sun_px):
				_ray_timer -= dt
				if _ray_timer <= 0.0:
					_ray_timer = 0.12
					_occluded = _blocked(cam, to_sun)
				if not _occluded:
					var centre_k := 1.0 - clampf(_sun_px.distance_to(vs * 0.5) / (vs.length() * 0.6), 0.0, 1.0)
					var sun_k := clampf((sun.light_energy - 0.55) / 1.0, 0.0, 1.0)
					target = (0.35 + 0.65 * centre_k) * sun_k
		_sun_col = sun.light_color
		_scale = glow_scale(world.sky.fx)
	_alpha = move_toward(_alpha, target, dt * 2.5)
	queue_redraw()

func _blocked(cam: Camera3D, to_sun: Vector3) -> bool:
	var space := cam.get_world_3d().direct_space_state
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, cam.global_position + to_sun * 700.0)
	if world.player is CollisionObject3D:
		q.exclude = [world.player.get_rid()]
	return not space.intersect_ray(q).is_empty()

func _radial(stops: Array) -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(stops.map(func(st): return float(st[0])))
	g.colors = PackedColorArray(stops.map(func(st): return Color(1, 1, 1, float(st[1]))))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 128
	t.height = 128
	return t

func _soft(tex: Texture2D, centre: Vector2, size: Vector2, col: Color) -> void:
	draw_texture_rect(tex, Rect2(centre - size * 0.5, size), false, col)

func _draw() -> void:
	if _alpha <= 0.01:
		return
	if _glow == null:
		_glow = _radial([[0.0, 1.0], [0.18, 0.45], [0.5, 0.12], [1.0, 0.0]])
		_ghost = _radial([[0.0, 0.18], [0.7, 0.3], [0.86, 0.7], [1.0, 0.0]])
	var a := _alpha
	var sc := _sun_col.lerp(Color.WHITE, 0.4)
	_soft(_glow, _sun_px, Vector2(380, 380) * _scale, Color(sc, 0.5 * a))
	_soft(_glow, _sun_px, Vector2(90, 90) * _scale, Color(1, 1, 1, 0.8 * a))
	# anamorphic streak in the primary accent
	_soft(_glow, _sun_px, Vector2(760, 14), Color(TINTS[0], 0.35 * a))
	var centre := get_viewport_rect().size * 0.5
	var axis := centre - _sun_px
	for g in GHOSTS:
		var p: Vector2 = _sun_px + axis * float(g[0])
		var col: Color = TINTS[int(g[3])].lerp(sc, 0.35)
		var d := float(g[1]) * 2.0
		_soft(_ghost, p, Vector2(d, d), Color(col, float(g[2]) * a * 2.2))
