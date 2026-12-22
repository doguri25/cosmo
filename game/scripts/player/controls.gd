class_name Controls
extends RefCounted
## Registers input actions at runtime so project.godot stays readable.

## Spec v3.1 §4: WASD moves, the arrow keys look, the cursor stays free for clicking.
const BINDINGS := {
	"move_forward": [KEY_W], "move_back": [KEY_S], "move_left": [KEY_A], "move_right": [KEY_D],
	"look_left": [KEY_LEFT], "look_right": [KEY_RIGHT], "look_up": [KEY_UP], "look_down": [KEY_DOWN],
	"jump": [KEY_SPACE], "sprint": [KEY_SHIFT], "interact": [KEY_E],
	"tool_1": [KEY_1], "tool_2": [KEY_2], "tool_3": [KEY_3],
	"flashlight": [KEY_F], "map": [KEY_M], "terminal": [KEY_TAB, KEY_T],
	"refill": [KEY_R], "pause": [KEY_ESCAPE], "mouse_lock": [KEY_C], "help": [KEY_H],
	"hud_mode": [KEY_U], "hud_info": [KEY_I],   # v4.5 §2: HUD mode (full → minimal → hidden), status details
	"settings": [KEY_O],   # v4.8 U2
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
		var q := InputEventKey.new()
		q.physical_keycode = KEY_Q   # hold Q to use the tool from the keyboard
		InputMap.action_add_event("use_tool", q)
