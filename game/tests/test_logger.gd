extends Logger
## Captures engine/script errors during a test so the runner can fail it.

var errors: Array[String] = []
var _mutex := Mutex.new()

func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	_mutex.lock()
	errors.append("%s (%s:%d %s)" % [rationale if rationale != "" else code, file, line, function])
	_mutex.unlock()

func _log_message(message: String, error: bool) -> void:
	pass

func take() -> Array[String]:
	_mutex.lock()
	var out := errors.duplicate()
	errors.clear()
	_mutex.unlock()
	return out
