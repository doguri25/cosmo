class_name PackGate
extends Control
## v4.8 P: the wait for a planet's data (PlanetPacks) on the cover of a scene change (SceneCover): what is
## coming and how much of it, and, when it cannot come, why, with "다시 시도" and a way back to where the
## explorer was. The scene behind the cover starts only once everything it needs is mounted.
## Nothing of this shows when the data is there, or in a build without parts.

const WORLD := "res://scenes/world.tscn"
const CAVE := "res://scenes/cave.tscn"
const WARP := "res://scenes/warp.tscn"
const TITLE := "res://scenes/title.tscn"
const BACK_AFTER_MS := 4000   # a wait this long offers the way back before anything failed

const REASONS := {
	"offline": "인터넷 연결이 끊겼어요.\n연결을 확인한 뒤 다시 시도해 주세요.",
	"gone": "게임이 새 버전으로 바뀌어서 이 화면으로는 데이터를 받을 수 없어요.\n새로 고침하면 저장된 곳부터 이어서 할 수 있어요.",
	"network": "서버에서 데이터를 받지 못했어요.\n잠시 뒤 다시 시도해 주세요.",
}

var id := ""                  # the planet waited for (or PlanetPacks.SHIP)
var failed := ""              # why it failed ("" while it is coming)
var retry_button: Button
var back_button: Button
var reload_button: Button
var status: Label
var head: Label
var _wait: VBoxContainer
var _bar: ProgressBar
var _wait_back: Button
var _card: PanelContainer
var _reason: Label
var _since := 0
var _told := ""

signal back                   # the explorer turns round

## What the scene at `path` still needs before it can start ("" nothing): the warp its ship, a planet or
## a cave the planet it is asked to show. Mounts what has arrived.
static func need(tree: SceneTree, path: String) -> String:
	if not PlanetPacks.split():
		return ""
	var what := ""
	match path:
		WARP: what = PlanetPacks.SHIP
		WORLD: what = String(tree.get_meta("next_planet", GameState.current_planet))
		CAVE: what = String(tree.get_meta("cave_planet", GameState.current_planet))
	return "" if what == "" or PlanetPacks.try_mount(what) else what

## Where turning round leads from the scene that is open: from the end of a warp back to the planet it
## left (its data is mounted), from the first scene of a page to the title; "" means the scene that was
## left is still there behind the cover.
static func way_back(tree: SceneTree) -> String:
	Travel.turn_back(tree)
	var scene := tree.current_scene
	var here := scene.scene_file_path if scene != null else ""
	if here == WARP:
		tree.set_meta("next_planet", GameState.current_planet)
		tree.set_meta("next_region", GameState.current_region)
		tree.set_meta("spawn_at", "")
		return WORLD
	if here in [WORLD, CAVE] and String(scene.get("planet_id")) == "":
		return TITLE   # (hold: it never began)
	return TITLE if here == "res://scenes/boot.tscn" else ""

## For a scene started by a way that did not wait: true when its data is missing, and then it is on its
## way again behind the cover, and must not build itself now.
static func hold(tree: SceneTree, path: String) -> bool:
	return need(tree, path) != "" and SceneCover.change_scene(tree, path, "착륙 준비 중…")

## "노바 테라 행성 데이터 받는 중… 4.2 / 9.8 MB"
static func text_for(what: String, bytes: Vector2) -> String:
	var name := "우주선" if what == PlanetPacks.SHIP else "%s 행성" % load("res://data/planets.gd").get_planet(what).get("name", what)
	if bytes.y <= 0.0:
		return "%s 데이터 받는 중…" % name
	return "%s 데이터 받는 중… %.1f / %.1f MB" % [name, bytes.x / 1048576.0, bytes.y / 1048576.0]

func _init() -> void:
	name = "PackGate"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_wait = VBoxContainer.new()
	_wait.add_theme_constant_override("separation", 18)
	center.add_child(_wait)
	status = UIStyle.para("", 20, Color.WHITE)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wait.add_child(status)
	_bar = UIStyle.bar(UIStyle.PRIMARY, 8.0)
	_wait.add_child(_bar)
	_wait_back = _button("돌아가기", UIStyle.MUTED)
	_wait_back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_wait_back.pressed.connect(func(): back.emit())
	_wait_back.modulate.a = 0.0     # (its place is kept: nothing jumps when it comes)
	_wait_back.disabled = true
	_wait.add_child(_wait_back)
	_card = PanelContainer.new()
	_card.add_theme_stylebox_override("panel", UIStyle.panel(0.96, UIStyle.ACCENT))
	_card.visible = false
	center.add_child(_card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_card.add_child(box)
	var kicker := UIStyle.kicker("SIGNAL LOST", UIStyle.ACCENT)
	kicker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(kicker)
	head = UIStyle.para("행성 데이터를 받지 못했어요", 26)
	head.add_theme_font_override("font", UIStyle.font("heavy"))
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(head)
	_reason = UIStyle.para("", 18)
	_reason.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_reason)
	var row := HFlowContainer.new()
	row.alignment = FlowContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("h_separation", 12)
	row.add_theme_constant_override("v_separation", 12)
	box.add_child(row)
	reload_button = _button("새로 고침", UIStyle.GREEN)
	reload_button.pressed.connect(_reload)
	row.add_child(reload_button)
	retry_button = _button("다시 시도", UIStyle.PRIMARY)
	retry_button.pressed.connect(retry)
	row.add_child(retry_button)
	back_button = _button("돌아가기", UIStyle.MUTED)
	back_button.pressed.connect(func(): back.emit())
	row.add_child(back_button)

static func _button(text: String, col: Color) -> Button:
	var b := UIStyle.style_button(Button.new(), col, 20)
	b.text = text
	b.custom_minimum_size = Vector2(150, 56)
	return b

func _ready() -> void:
	UIStyle.fit_tree(self)   # finger-sized on a phone
	resized.connect(_fit)
	_fit()

## As wide as its longest line on a computer, inside the screen's edges on a phone held upright.
func _fit() -> void:
	var w := clampf(size.x - 96.0, 200.0, 540.0)
	for l in [status, head, _reason]:
		l.custom_minimum_size.x = w

## Fetches `what` and shows how it goes.
func open(what: String) -> void:
	id = what
	retry()

func retry() -> void:
	failed = ""
	_since = Time.get_ticks_msec()
	PlanetPacks.request(id)
	_refresh()

func _reload() -> void:
	Travel.turn_back(get_tree())   # (a warp under way starts over from where it left)
	GameState.save_game()
	JavaScriptBridge.eval("window.location.reload()")

func _process(_dt: float) -> void:
	_refresh()

func _refresh() -> void:
	if failed == "":
		failed = PlanetPacks.failure(id)
		if failed != "":
			_show_failure()
	_card.visible = failed != ""
	_wait.visible = failed == ""
	var state := "%s %s" % [id, failed if failed != "" else "waits"]
	if state != _told:
		_told = state
		PlanetPacks.tell_gate(state)
	if failed != "":
		return
	var got := PlanetPacks.progress(id)
	status.text = text_for(id, got)
	_bar.value = 100.0 * got.x / got.y if got.y > 0.0 else 0.0
	if _wait_back.disabled and Time.get_ticks_msec() - _since > BACK_AFTER_MS:
		_wait_back.disabled = false
		_wait_back.modulate.a = 1.0

func _show_failure() -> void:
	_reason.text = REASONS.get(failed, REASONS["network"])
	reload_button.visible = failed == "gone"
	(reload_button if failed == "gone" else retry_button).grab_focus.call_deferred()

## No key reaches the scene behind the cover (Enter on the title would start another game).
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey or event is InputEventJoypadButton:
		if event.is_action_pressed("ui_cancel") and (failed != "" or not _wait_back.disabled):
			back.emit()
		get_viewport().set_input_as_handled()
