extends Node
## v4.8 U: a landed world as the menus and the HUD see it, without the planet itself.

class StubPlayer extends Node3D:
	var yaw := 0.0
	var pitch := 0.0
	var flashlight := 0
	var rocket_active := false
	var controls_enabled := true
	var input_move := Vector2.ZERO
	var touch_jump := false
	var touch_jump_held := false
	var turned := Vector2.ZERO
	func toggle_flashlight() -> void:
		flashlight += 1
	func rocket_ready() -> bool:
		return false
	func swim_status() -> String:
		return ""
	func set_look(y: float, p: float) -> void:
		yaw = y
		pitch = p
	func add_look(dx: float, dy: float) -> void:
		turned += Vector2(dx, dy)

const RESCUE_SP := 30

class StubTools extends RefCounted:
	var holding := false

var player := StubPlayer.new()
var tools := StubTools.new()
var tool := "scanner"
var ui_open := false
var hud = null
var planet := {}
var waypoint = null
var quest := "시장 구역 정비소에서 헬리오와 이야기하기"
var hazards := ""
var goal := {}
var pod_near := false

func _init() -> void:
	add_child(player)

func near_pod() -> bool:
	return pod_near
func in_cave() -> bool:
	return false
func can_rescue() -> bool:
	return true
func telemetry_text() -> String:
	return "중력 9.8 m/s² · 23 °C"
func biome_label() -> String:
	return "시장 구역 · 오후"
func surface_text() -> String:
	return "포장길 · 이동 100%"
func active_hazard_text() -> String:
	return hazards
func quest_text() -> String:
	return quest
func quest_goal() -> Dictionary:
	return goal
func current_tool() -> String:
	return tool
func compass_markers() -> Array:
	return []
func radar_markers(_r: float) -> Array:
	return []
func open_picture_card(_concept: String) -> void:
	pass
func request_warp(_p: String, _r: String = "main") -> void:
	pass
