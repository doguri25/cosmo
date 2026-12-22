class_name SceneCover
extends CanvasLayer
## v4.5 §1: an opaque screen in the loading screen's colour over a scene change — the warp, the cave in
## and out, the title into the game. It sits on the tree's root, so it lives through
## change_scene_to_file: a press shows it within a frame or two (a short fade), the old scene goes and
## the new one builds and compiles its shaders behind it, then the new scene lifts it (the warp, the
## cave) or puts its own loading screen, of the same colour, in its place (a planet). The stall a scene
## change makes is never a frozen picture of the old scene or a jerk in the new one's animation.
## v4.8 P: it is also the one gate before a scene that needs add-on packs: the change waits, covered, until
## they are mounted (PackGate shows what is coming; it can fail, and the explorer can turn round).

const LAYER := 60                        # over the HUD, the menus, a dialogue and the loading screen (50)
const COLOR := Color(0.02, 0.04, 0.08)   # the loading screen's background
const FADE_IN_MS := 150
const FADE_OUT_MS := 350

var _bg: ColorRect
var _label: Label
var _from := 0.0
var _to := 0.0
var _t0 := 0
var _ms := 0
var _opaque_frame := -1     # the process frame it was first fully opaque in
var _pending := ""          # the scene to change to once a frame has been drawn covered
var is_covered := false     # a frame has been drawn with it opaque (what is under it is hidden)
var changed := false        # it has changed the scene
var change: Callable        # how it changes the scene (tests watch it)
var _gate: PackGate = null  # v4.8 P: up while the scene to come waits for its data
var _was_paused := false
var _mouse := Input.MOUSE_MODE_VISIBLE
var _title_comes := false   # changed to the title, which knows nothing of the cover: it goes by itself

signal covered

static func of(tree: SceneTree) -> SceneCover:
	if tree == null:
		return null
	return tree.root.get_node_or_null("SceneCover") as SceneCover

## Covers the screen (fading in) with `text` on it; the cover that is up already, if there is one.
static func raise(tree: SceneTree, text: String = "") -> SceneCover:
	var c := of(tree)
	if c == null:
		c = SceneCover.new()
		tree.root.add_child(c)
	c._show(text)
	return c

## Covers the screen, then changes to the scene at `path` once a frame has been drawn covered (the
## old scene's last picture is the cover, not a frozen frame). false when a change is pending already.
static func change_scene(tree: SceneTree, path: String, text: String = "") -> bool:
	var c := of(tree)
	if c != null and c._pending != "":
		return false
	c = raise(tree, text)
	c._pending = path
	c.changed = false
	return true

## The scene that came is ready: the cover fades out and goes.
static func lift(tree: SceneTree, ms: int = FADE_OUT_MS) -> void:
	var c := of(tree)
	if c != null:
		c._fade(0.0, ms)

## Takes the cover away at once (a loading screen of the same colour is in its place).
static func drop(tree: SceneTree) -> void:
	var c := of(tree)
	if c != null:
		c._pending = ""
		c._close_gate()
		c._go()

## Opaque now, or fading in.
static func is_up(tree: SceneTree) -> bool:
	var c := of(tree)
	return c != null and c._to >= 1.0

func _init() -> void:
	name = "SceneCover"
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS   # (a dialogue may have stopped the world)
	_bg = ColorRect.new()
	_bg.color = COLOR
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_STOP   # no tap reaches the scene under it
	_bg.modulate.a = 0.0
	add_child(_bg)
	_label = UIStyle.label("", 18, Color.WHITE)
	_label.set_anchors_preset(Control.PRESET_CENTER)
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.grow_vertical = Control.GROW_DIRECTION_BOTH
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bg.add_child(_label)

func _show(text: String) -> void:
	_label.text = text
	_fade(1.0, FADE_IN_MS)

func _fade(to: float, ms: int) -> void:
	if _to == to:
		return
	_from = _bg.modulate.a
	_to = to
	_t0 = Time.get_ticks_msec()
	_ms = ms
	_opaque_frame = -1
	is_covered = false
	_bg.mouse_filter = Control.MOUSE_FILTER_STOP if to >= 1.0 else Control.MOUSE_FILTER_IGNORE

func _go() -> void:
	name = "SceneCoverGone"   # (another may be raised before this one is freed)
	queue_free()

## Opacity now (0..1).
func alpha() -> float:
	return _bg.modulate.a

func _process(_dt: float) -> void:
	# wall-clock fades: a long frame (the stall this hides) does not stretch them
	var k := 1.0 if _ms <= 0 else clampf(float(Time.get_ticks_msec() - _t0) / _ms, 0.0, 1.0)
	_bg.modulate.a = lerpf(_from, _to, k)
	if k < 1.0:
		return
	if _to <= 0.0:
		_go()
		return
	if not is_covered:
		if _opaque_frame < 0:
			_opaque_frame = Engine.get_process_frames()   # drawn opaque at the end of this frame
			return
		if Engine.get_process_frames() <= _opaque_frame:
			return
		is_covered = true
		covered.emit()
	var tree := get_tree()
	if _title_comes and tree.current_scene != null and tree.current_scene.scene_file_path == PackGate.TITLE:
		_title_comes = false
		lift(tree)
		return
	if _pending != "":
		var need := PackGate.need(tree, _pending)
		if need != "":
			if _gate == null:
				_open_gate(need)
			return
		_close_gate()
		var path := _pending
		_pending = ""
		changed = true
		_title_comes = path == PackGate.TITLE
		if path == PackGate.WORLD:   # an arrival: the page fetches ahead from here
			Travel.arrived(tree)
			PlanetPacks.arrive(String(tree.get_meta("next_planet", GameState.current_planet)))
		if change.is_valid():
			change.call(path)
		else:
			tree.change_scene_to_file(path)

# ------------------------------------------------------------------ v4.8 P: waiting for a planet's data
## The scene that was left holds still behind the cover: a wait for the network is no time for its
## creatures, its air or its story to go on, and turning round finds it as it was.
func _open_gate(need: String) -> void:
	_was_paused = get_tree().paused
	_mouse = Input.mouse_mode
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE   # (its buttons)
	get_viewport().gui_release_focus()            # (Enter would press the button that led here)
	_label.visible = false
	_gate = PackGate.new()
	_gate.back.connect(_turn_round)
	_bg.add_child(_gate)
	_gate.open(need)

func _close_gate() -> void:
	if _gate == null:
		return
	_gate.queue_free()
	_gate = null
	PlanetPacks.tell_gate("")
	_label.visible = true
	get_tree().paused = _was_paused

## The explorer gives up the wait: to where PackGate says, or back into the scene behind the cover.
func _turn_round() -> void:
	_close_gate()
	_pending = PackGate.way_back(get_tree())
	if _pending == "":
		Input.mouse_mode = _mouse
		# On leaving, the scene raised the menu shield (ui_open: PlanetWorld.request_warp, enter_cave,
		# CaveWorld.exit_cave). It goes on now, and the mouse look asks for the pointer again by itself.
		var scene := get_tree().current_scene
		if scene != null and scene.get("ui_open") == true:
			scene.set("ui_open", false)
		lift(get_tree())
