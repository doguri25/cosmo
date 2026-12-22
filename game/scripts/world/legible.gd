class_name Legible
extends RefCounted
## v4.9: words in the world (ModelLib.label3d) show only from where they can be read. A phone draws its 3D
## at a part of the screen's resolution: a sign 40 m away had three pixels a letter and was a smear over
## the picture. A label ends where one of its letters would be lower than MIN_PX of the 3D's own pixels,
## or at the distance it was given, whichever is nearer. The distance is the renderer's visibility range:
## worked out when a label enters the world and when RenderBudget changes the 3D scale, nothing per frame.

const MIN_PX := 11.0         # of a letter's height (Hangul below this is a smear)
const FOV := 74.0            # degrees, the player's camera from top to bottom
const GROUP := &"world_text"

## m from which letters `em` m high are MIN_PX high in a 3D picture `height_px` pixels high.
static func reach(em: float, height_px: float) -> float:
	return em * height_px / (2.0 * tan(deg_to_rad(FOV) * 0.5)) / MIN_PX

## From now on this label keeps within its reach (what its maker sets after this counts: it waits a frame).
static func watch(l: Label3D) -> void:
	l.add_to_group(GROUP)
	l.ready.connect(func(): fit.call_deferred(l), CONNECT_ONE_SHOT)

## For a label that grows with the distance: it stays readable by itself.
static func leave(l: Label3D) -> void:
	l.remove_from_group(GROUP)

static func fit(l: Label3D) -> void:
	if not is_instance_valid(l) or not l.is_inside_tree() or not l.is_in_group(GROUP):
		return
	if not l.has_meta("told"):
		l.set_meta("told", l.visibility_range_end)   # (0: no end)
	var told: float = l.get_meta("told")
	var vp := l.get_viewport()
	var high: int = (vp as Window).size.y if vp is Window else (vp as SubViewport).size.y
	var far := reach(l.font_size * l.pixel_size, high * vp.scaling_3d_scale)
	l.visibility_range_end = minf(told, far) if told > 0.0 else far

static func fit_all(tree: SceneTree) -> void:
	for l in tree.get_nodes_in_group(GROUP):
		fit(l)
