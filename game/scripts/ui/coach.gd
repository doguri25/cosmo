class_name Coach
extends PanelContainer
## v4.8 U3: the guide of the very first landing of a new game — look around, walk, scan; one line at a
## time, and the next comes when the player has done it. `건너뛰기` ends it. Once finished or skipped it
## never comes back (GameState.coach_done, in settings.json). The HUD places it where its banner goes
## (clear of the middle of the view) and holds the banners, the lens line and the quiz back meanwhile.

signal finished

const STEPS := [
	{"id": "look", "glyph": "eye", "title": "둘러보기", "need": 0.7,   # rad turned
		"touch": "화면 오른쪽을 손가락으로 밀어 보세요.", "keys": "화살표 키를 누르거나, 마우스 오른쪽 버튼을 누른 채 움직여 보세요."},
	{"id": "walk", "glyph": "walk", "title": "걷기", "need": 3.0,       # m walked
		"touch": "화면 왼쪽을 누른 채 위로 밀어 보세요.", "keys": "W A S D 키로 걸어 보세요."},
	{"id": "scan", "glyph": "scan", "title": "스캔하기", "need": 0.8,   # s with the scanner on
		"touch": "사용 버튼을 꾹 누르면 가운데 있는 것을 스캔해요.", "keys": "Q 키를 꾹 누르면 가운데 있는 것을 스캔해요."},
]
const PICK_SCANNER := {"touch": "먼저 스캐너를 골라요. 아래의 스캐너 버튼을 눌러 보세요.", "keys": "먼저 스캐너를 골라요. 1 키를 눌러 보세요."}
const END := {"radar": "레이더의 노란 표시를 따라가 보세요.",   # (no radar with 화면 정보 at 최소 or 숨김: the map)
	"touch": "메뉴에서 지도를 열면 갈 곳이 보여요.", "keys": "M 키로 지도를 열면 갈 곳이 보여요."}
const PRAISE_SEC := 0.9
const END_SEC := 4.0
const STEP_JUMP := 2.0   # m in one frame: carried (a respawn), not walked

var step := -1                 # index in STEPS; STEPS.size(): the closing line
var on_touch := false
var _scanner := true           # the tool in hand
var skip_button: Button
var title_label: Label
var text_label: Label
var _icon: TextureRect
var _done := 0.0               # of this step's `need`
var _wait := 0.0               # s left of the praise or the closing line
var _last_look := Vector2.INF
var _last_pos := Vector3.INF
var _found := 0

func _init() -> void:
	name = "Coach"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # the finger goes through to the game; only the button takes it
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_icon = UIGlyph.make("eye", 34, UIStyle.HIGHLIGHT)
	row.add_child(_icon)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(v)
	title_label = UIStyle.label("", 18, UIStyle.HIGHLIGHT, "heavy")
	v.add_child(title_label)
	text_label = UIStyle.label("", 17, UIStyle.TEXT)
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(text_label)
	skip_button = UIStyle.style_button(Button.new(), UIStyle.MUTED, 16)
	skip_button.text = "건너뛰기"
	skip_button.focus_mode = Control.FOCUS_NONE
	skip_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	skip_button.pressed.connect(skip)
	row.add_child(skip_button)

func active() -> bool:
	return step >= 0

func start(touch: bool) -> void:
	on_touch = touch
	_found = GameState.discovered.size()
	_show_step(0)
	visible = true
	UIStyle.slide_in(self, 0.0, Vector2.ZERO)

func _show_step(i: int) -> void:
	step = i
	_done = 0.0
	_wait = 0.0
	if i >= STEPS.size():
		_icon.texture = UIGlyph.tex("check", 34)
		title_label.text = "준비 끝!"
		text_label.text = _line()
		skip_button.visible = false
		_wait = END_SEC
		GameState.finish_coach()   # done: a reload in the closing line does not bring it back
		return
	var s: Dictionary = STEPS[i]
	_icon.texture = UIGlyph.tex(s["glyph"], 34)
	title_label.text = "%d/%d  %s" % [i + 1, STEPS.size(), s["title"]]
	text_label.text = _line()

## What it says now: for a finger or for keys; the scan step asks for the scanner while another tool is in hand.
func _line() -> String:
	var how := "touch" if on_touch else "keys"
	if step >= STEPS.size():
		return END["radar" if GameState.parse_hud_mode(GameState.hud_mode) == "full" else how]
	if STEPS[step]["id"] == "scan" and not _scanner:
		return PICK_SCANNER[how]
	return STEPS[step][how]

func _say() -> void:
	if active() and (_wait <= 0.0 or step >= STEPS.size()):   # (not over the praise)
		text_label.text = _line()

## A finger plays (the touch controls came up on a touch laptop): its words from here on.
func set_touch(on: bool) -> void:
	on_touch = on
	_say()

## What the player did since the last frame (the HUD calls it while the game is on, not behind a menu).
func watch(world: Node, dt: float) -> void:
	if not active():
		return
	_scanner = world == null or not world.has_method("current_tool") or world.current_tool() == "scanner"
	on_touch = on_touch or InputMode.by_touch()
	_say()
	if _wait > 0.0:
		_wait -= dt
		if _wait <= 0.0:
			if step >= STEPS.size():
				_end()
			else:
				_show_step(step + 1)
		return
	var pl = world.get("player") if world != null else null
	if pl == null:
		return
	match STEPS[step]["id"]:
		"look":
			var now := Vector2(pl.yaw, pl.pitch)
			if _last_look != Vector2.INF:
				_done += absf(wrapf(now.x - _last_look.x, -PI, PI)) + absf(now.y - _last_look.y)
			_last_look = now
		"walk":
			var p: Vector3 = pl.global_position
			var d := Vector2(p.x - _last_pos.x, p.z - _last_pos.z).length() if _last_pos != Vector3.INF else 0.0
			_last_pos = p
			_done += d if d < STEP_JUMP else 0.0
		"scan":
			var tl = world.get("tools")
			if tl != null and tl.get("holding") == true and _scanner:
				_done += dt
			if GameState.discovered.size() > _found:
				_done = STEPS[step]["need"]
	if _done >= float(STEPS[step]["need"]):
		_wait = PRAISE_SEC
		_icon.texture = UIGlyph.tex("check", 34)
		text_label.text = "잘했어요!"
		Audio.play("ui_click", -10.0)

func skip() -> void:
	GameState.finish_coach()
	_end()

func _end() -> void:
	step = -1
	visible = false
	finished.emit()
