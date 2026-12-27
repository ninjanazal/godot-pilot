extends Node;
## Autoload that answers the editor from inside the running game.
## Without a debugger attached it removes itself.

const EngineAccess := preload("../core/engine_access.gd");
const CodeRunner := preload("../core/code_runner.gd");
const GameActions := preload("game_actions.gd");
const Tool := preload("../core/tool.gd");
const LogBuffer := preload("../core/log_buffer.gd");

const CHANNEL := "godot_pilot";
const MAX_VALUE_LENGTH := 500;

var _access: EngineAccess;
var _actions: GameActions;
var _log: LogBuffer;


## Listens from the start, to catch what other autoloads print while they are created.
func _init() -> void:
	if (EngineDebugger.is_active()):
		_log = LogBuffer.new();
		OS.add_logger(_log);


func _ready() -> void:
	if (_log == null):
		queue_free();

		return;

	process_mode = Node.PROCESS_MODE_ALWAYS;
	_actions = GameActions.new(get_tree());
	_access = EngineAccess.new(_log, get_tree().get_root);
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
	_reply(message, data[0], data[1]);

	return true;


func _reply(message: String, id: int, request: Dictionary) -> void:
	var answer: Variant = await _answer(message, request);
	_send_log();
	EngineDebugger.send_message(CHANNEL + ":reply", [id, answer]);


func _answer(message: String, request: Dictionary) -> Variant:
	match (message):
		"monitors":
			return _monitors();

		"stack":
			return _stack();

		"evaluate":
			return _evaluate_all(request["expressions"], request["frame"]);

		"condition":
			return _check_condition(request["conditions"]);

		"engine":
			return await _access.run(request);

		"code":
			return await CodeRunner.run(request["code"], _log);

		"tree":
			return _actions.describe_tree(request);

		"screenshot":
			return await _actions.screenshot(request);

		"input":
			return await _actions.send_input(request);

	return Tool.fail("The game's side of Godot Pilot does not know '%s'." % message);


func _monitors() -> Dictionary:
	var values := {};

	for monitor in ClassDB.class_get_enum_constants("Performance", "Monitor"):
		if (monitor != "MONITOR_MAX"):
			var id := ClassDB.class_get_integer_constant("Performance", monitor);
			values[monitor.to_lower()] = Performance.get_monitor(id);

	for custom in Performance.get_custom_monitor_names():
		values[str(custom)] = Performance.get_custom_monitor(custom);

	return values;


## One dictionary for each frame of the game's own code, the innermost first. The values are the real ones.
func _frames() -> Array[Dictionary]:
	var frames: Array[Dictionary] = [];
	var own_folder: String = get_script().resource_path.get_base_dir().get_base_dir();

	for backtrace in Engine.capture_script_backtraces(true):
		for i in backtrace.get_frame_count():
			if (backtrace.get_frame_file(i).begins_with(own_folder)):
				continue;

			var locals := {};

			for j in backtrace.get_local_variable_count(i):
				locals[backtrace.get_local_variable_name(i, j)] = backtrace.get_local_variable_value(i, j);

			var members := {};

			for j in backtrace.get_member_variable_count(i):
				members[backtrace.get_member_variable_name(i, j)] = backtrace.get_member_variable_value(i, j);

			frames.append({
				"function": backtrace.get_frame_function(i),
				"file": backtrace.get_frame_file(i),
				"line": backtrace.get_frame_line(i),
				"locals": locals,
				"members": members,
			});

	return frames;


func _stack() -> Array[Dictionary]:
	var frames := _frames();

	for frame in frames:
		for scope: String in ["locals", "members"]:
			for name: String in frame[scope]:
				frame[scope][name] = _text(frame[scope][name]);

	return frames;


func _evaluate_all(expressions: Array, index: int) -> Dictionary:
	var frames := _frames();

	if (index < 0 or index >= frames.size()):
		return Tool.fail("There is no frame %d. See debug_stack." % index);

	var values := {};

	for expression: String in expressions:
		var result := _evaluate(expression, frames[index]);
		values[expression] = _text(result["data"]) if (result["ok"]) else "Error: " + result["error"];

	return Tool.ok(values);


func _evaluate(text: String, frame: Dictionary) -> Dictionary:
	# Locals win over members of the same name, as they do in the code.
	var scope: Dictionary = frame["members"].merged(frame["locals"], true);
	var expression := Expression.new();

	if (expression.parse(text, PackedStringArray(scope.keys())) != OK):
		return Tool.fail(expression.get_error_text());

	var value: Variant = expression.execute(scope.values(), null, false);

	return Tool.fail(expression.get_error_text()) if (expression.has_execute_failed()) else Tool.ok(value);


## True when the game should stay stopped.
func _check_condition(conditions: Dictionary) -> Dictionary:
	var frames := _frames();

	if (frames.is_empty()):
		return Tool.ok(true);

	var key := "%s:%d" % [frames[0]["file"], frames[0]["line"]];

	if (not conditions.has(key)):
		return Tool.ok(true);

	var result := _evaluate(conditions[key], frames[0]);

	return Tool.ok(bool(result["data"])) if (result["ok"]) else result;


func _text(value: Variant) -> String:
	return str(value).left(MAX_VALUE_LENGTH);
