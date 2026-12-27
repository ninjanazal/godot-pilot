@tool
extends Logger;
## Keeps recent output of this process. Godot can call it from any thread, so nothing here may log.

const MAX_LINES := 2000;
const LEVELS := {
	ERROR_TYPE_ERROR: "error",
	ERROR_TYPE_WARNING: "warning",
	ERROR_TYPE_SCRIPT: "error",
	ERROR_TYPE_SHADER: "error",
};

var _mutex := Mutex.new();
var _lines: Array[Dictionary] = [];
var _last_id := 0;


func _log_message(message: String, error: bool) -> void:
	var text := message.strip_edges(false, true);

	if (text != ""):
		append("error" if (error) else "info", text);


func _log_error(
	function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
	error_type: int, backtraces: Array[ScriptBacktrace]
) -> void:
	var text := "%s\n   at: %s (%s:%d)" % [rationale if (rationale != "") else code, function, file, line];

	for backtrace in backtraces:
		if (backtrace.get_frame_count() > 0):
			text += "\n" + backtrace.format(3, 3);

	append(LEVELS.get(error_type, "error"), text);


func append(level: String, text: String) -> void:
	_mutex.lock();
	_last_id += 1;
	_lines.append({"id": _last_id, "level": level, "text": text});

	if (_lines.size() > MAX_LINES):
		_lines.pop_front();

	_mutex.unlock();


func last_id() -> int:
	_mutex.lock();
	var id := _last_id;
	_mutex.unlock();

	return id;


## Lines newer than after_id, oldest first.
func read(after_id := 0) -> Array[Dictionary]:
	_mutex.lock();
	var lines := _lines.filter(func(line: Dictionary) -> bool: return line["id"] > after_id);
	_mutex.unlock();

	return lines;


func text_after(id: int) -> String:
	return "\n".join(read(id).map(func(line: Dictionary) -> String: return line["text"]));


## Returns the lines and forgets them.
func take() -> Array[Dictionary]:
	_mutex.lock();
	var lines := _lines;
	_lines = [];
	_mutex.unlock();

	return lines;
