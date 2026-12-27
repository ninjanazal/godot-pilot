extends Node;
## Autoload that answers the editor from inside the running game.
## Without a debugger attached it removes itself.

const LogBuffer := preload("../core/log_buffer.gd");

const CHANNEL := "godot_pilot";
const MAX_VALUE_LENGTH := 500;

var _log: LogBuffer;


func _ready() -> void:
	if (not EngineDebugger.is_active()):
		queue_free();

		return;

	process_mode = Node.PROCESS_MODE_ALWAYS;
	_log = LogBuffer.new();
	OS.add_logger(_log);
	EngineDebugger.register_message_capture(CHANNEL, _on_message);
	EngineDebugger.send_message(CHANNEL + ":ready", []);


func _exit_tree() -> void:
	if (_log == null):
		return;

	_send_log();
	EngineDebugger.unregister_message_capture(CHANNEL);
	OS.remove_logger(_log);


func _process(_delta: float) -> void:
	_send_log();


func _send_log() -> void:
	var lines := _log.take();

	if (not lines.is_empty()):
		EngineDebugger.send_message(CHANNEL + ":log", [lines]);


## Also runs while the game is stopped at a breakpoint, because the engine keeps reading messages there.
func _on_message(message: String, data: Array) -> bool:
	var answer: Variant;

	match (message):
		"monitors":
			answer = _monitors();

		"stack":
			answer = _stack();

		_:
			return false;

	_send_log();
	EngineDebugger.send_message(CHANNEL + ":reply", [data[0], answer]);

	return true;


func _monitors() -> Dictionary:
	var values := {};

	for monitor in ClassDB.class_get_enum_constants("Performance", "Monitor"):
		if (monitor != "MONITOR_MAX"):
			var id := ClassDB.class_get_integer_constant("Performance", monitor);
			values[monitor.to_lower()] = Performance.get_monitor(id);

	for custom in Performance.get_custom_monitor_names():
		values[str(custom)] = Performance.get_custom_monitor(custom);

	return values;


func _stack() -> Array:
	var frames := [];
	var own_path: String = get_script().resource_path;

	for backtrace in Engine.capture_script_backtraces(true):
		for i in backtrace.get_frame_count():
			if (backtrace.get_frame_file(i) == own_path):
				continue;

			var locals := {};

			for j in backtrace.get_local_variable_count(i):
				locals[backtrace.get_local_variable_name(i, j)] = _text(backtrace.get_local_variable_value(i, j));

			var members := {};

			for j in backtrace.get_member_variable_count(i):
				members[backtrace.get_member_variable_name(i, j)] = _text(backtrace.get_member_variable_value(i, j));

			frames.append({
				"function": backtrace.get_frame_function(i),
				"file": backtrace.get_frame_file(i),
				"line": backtrace.get_frame_line(i),
				"locals": locals,
				"members": members,
			});

	return frames;


func _text(value: Variant) -> String:
	return str(value).left(MAX_VALUE_LENGTH);
