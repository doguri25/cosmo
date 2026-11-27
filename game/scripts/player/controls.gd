class_name Controls
extends RefCounted
## Registers input actions at runtime so project.godot stays readable.

const BINDINGS := {
	"move_forward": [KEY_W, KEY_UP], "move_back": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT], "move_right": [KEY_D, KEY_RIGHT],
	"jump": [KEY_SPACE], "sprint": [KEY_SHIFT], "interact": [KEY_E],
	"tool_1": [KEY_1], "tool_2": [KEY_2], "tool_3": [KEY_3],
	"flashlight": [KEY_F], "map": [KEY_M], "terminal": [KEY_TAB],
	"refill": [KEY_R], "pause": [KEY_ESCAPE],
}

static func ensure_actions() -> void:
	for action in BINDINGS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for key in BINDINGS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
	if not InputMap.has_action("use_tool"):
		InputMap.add_action("use_tool")
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		InputMap.action_add_event("use_tool", mb)
