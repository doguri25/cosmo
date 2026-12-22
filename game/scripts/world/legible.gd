class_name Legible
extends RefCounted
## v4.9: words in the world (ModelLib.label3d) can be read wherever they show.
## Far away: a phone draws its 3D at a part of the screen's resolution, so a sign 40 m away had three pixels
## a letter and was a smear over the picture. A label ends where one of its letters would be lower than
## MIN_PX of the 3D's own pixels, or at the distance it was given, whichever is nearer. On a small picture (a
## phone held sideways) that would be too near for some: from READ_FROM at least, or as far as its maker says
## (`read_from`: what hangs high, what warns), its letters are made large enough. `fit` works both out when a
## label enters the world and when RenderBudget changes the 3D scale.
## Close by: from 3 m a name was wider than a phone held upright ("...na, mis..."). Nearer than where it
## would fill NEAR_WIDE of the screen's width, or its letters NEAR_HIGH of the height, a label keeps its size
## on the screen (`follow`, every frame, for the few labels that are close).

const MIN_PX := 11.0         # of a letter's height (Hangul below this is a smear)
const READ_FROM := 14.0      # m: every label can be read from here (or from its own end, if that is nearer)
const SMALLEST := 240.0      # pixels: in a lower picture nothing is made larger
const FOV := 74.0            # degrees, the player's camera from top to bottom
const GROUP := &"world_text"
const NEAR_WIDE := 0.62      # of the screen's width: the HUD's corners stay beside it
const NEAR_HIGH := 0.034     # of the screen's height, a letter
const NEAR_MIN_D := 0.5      # m: no smaller than here
const UPRIGHT := 0.65        # words in lines: how wide a line is on an upright screen, of what was asked for
const LOOK := 15             # frames between two looks for the labels that are close
const AHEAD := 6.0           # m: closer than this to where it starts to shrink, a label is followed

var _close: Array[Label3D] = []
var _in := 0

## m from which letters `em` m high are MIN_PX high in a 3D picture `height_px` pixels high.
static func reach(em: float, height_px: float) -> float:
	return em * height_px / (2.0 * tan(deg_to_rad(FOV) * 0.5)) / MIN_PX

## How large a label of `size` m with letters `em` m high is drawn from `d` m, of its own size. `half`: the
## tangent of half the camera's view from top to bottom; `wide`: the screen's width over its height.
static func near_scale(size: Vector2, em: float, d: float, half: float, wide: float) -> float:
	return minf(1.0, maxf(d, NEAR_MIN_D) / _full_from(size, em, half, wide))

## m from which a label has its own size.
static func _full_from(size: Vector2, em: float, half: float, wide: float) -> float:
	return maxf(maxf(size.x / (NEAR_WIDE * wide), em / NEAR_HIGH) / (2.0 * half), 0.01)

static func _em(l: Label3D) -> float:
	return l.font_size * l.pixel_size

static func _wide(vp: Viewport) -> float:
	var r := vp.get_visible_rect().size
	return r.x / maxf(r.y, 1.0)

## near_scale of label `l` for the player's camera (a label that sizes itself: Creature._size_name).
static func near(l: Label3D, d: float) -> float:
	if not l.is_inside_tree():
		return 1.0
	return near_scale(size_of(l), _em(l), d, tan(deg_to_rad(FOV) * 0.5), _wide(l.get_viewport()))

## m, how large the words of a label are at their own size (worked out once for each text).
static func size_of(l: Label3D) -> Vector2:
	var line := l.width if l.autowrap_mode != TextServer.AUTOWRAP_OFF else -1.0
	var had: Array = l.get_meta("size", ["", 0.0, Vector2.ZERO])
	if had[0] != l.text or had[1] != line:
		had = [l.text, line, l.font.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_CENTER, line, l.font_size)]
		l.set_meta("size", had)
	return had[2] * l.pixel_size

## This label must be readable from `m` metres on any screen.
static func read_from(l: Label3D, m: float) -> void:
	l.set_meta("from", m)

## From now on this label keeps within its reach (what its maker sets after this counts: it waits a frame).
static func watch(l: Label3D) -> void:
	l.add_to_group(GROUP)
	var id := l.get_instance_id()   # (it may be gone again by then)
	l.ready.connect(func(): _fit_id.call_deferred(id), CONNECT_ONE_SHOT)

static func _fit_id(id: int) -> void:
	var l := instance_from_id(id) as Label3D
	if l != null:
		fit(l)

## For a label that grows with the distance: it stays readable by itself.
static func leave(l: Label3D) -> void:
	l.remove_from_group(GROUP)

static func fit(l: Label3D) -> void:
	if not is_instance_valid(l) or not l.is_inside_tree() or not l.is_in_group(GROUP):
		return
	if not l.has_meta("told"):
		l.set_meta("told", l.visibility_range_end)   # (0: no end)
		l.set_meta("line", l.width)
		l.set_meta("made", l.pixel_size)
	var told: float = l.get_meta("told")
	var vp := l.get_viewport()
	var high: int = (vp as Window).size.y if vp is Window else (vp as SubViewport).size.y
	var px := high * vp.scaling_3d_scale
	l.pixel_size = l.get_meta("made")
	if px >= SMALLEST:
		var from: float = l.get_meta("from", READ_FROM)
		if told > 0.0:
			from = minf(from, told)
		l.pixel_size *= maxf(1.0, from * 1.001 / reach(_em(l), px))
	var far := reach(_em(l), px)
	l.visibility_range_end = minf(told, far) if told > 0.0 else far
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		l.width = float(l.get_meta("line")) * (UPRIGHT if _wide(vp) < 1.0 else 1.0)

static func fit_all(tree: SceneTree) -> void:
	for l in tree.get_nodes_in_group(GROUP):
		fit(l)

## Every frame: the labels close to the camera keep their size on the screen.
func follow(cam: Camera3D) -> void:
	if cam == null or not cam.is_inside_tree():
		return
	var eye := cam.global_position
	var half := tan(deg_to_rad(cam.fov) * 0.5)
	var wide := _wide(cam.get_viewport())
	_in -= 1
	if _in < 0:
		_in = LOOK
		_close.clear()
		for l: Label3D in cam.get_tree().get_nodes_in_group(GROUP):
			if eye.distance_to(l.global_position) < _full_from(size_of(l), _em(l), half, wide) + AHEAD:
				_close.append(l)
			elif l.scale.x < 1.0:
				l.scale = Vector3.ONE
	for l in _close:
		if is_instance_valid(l) and l.is_inside_tree():
			var k := near_scale(size_of(l), _em(l), eye.distance_to(l.global_position), half, wide)
			if absf(l.scale.x - k) > 0.002:
				l.scale = Vector3.ONE * k
