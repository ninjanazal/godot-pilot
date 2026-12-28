@tool
extends RefCounted;
## Playing the game, its logs and its monitors.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const DebuggerBridge := preload("../core/debugger_bridge.gd");
const LogBuffer := preload("../core/log_buffer.gd");
const Values := preload("values.gd");

const LEVELS: Array[String] = ["info", "warning", "error"];
const SAMPLE_SECONDS := 0.25;
const START_TIMEOUT_MSEC := 20_000;

var _bridge: DebuggerBridge;
var _editor_log: LogBuffer;


func _init(bridge: DebuggerBridge, editor_log: LogBuffer) -> void:
	_bridge = bridge;
	_editor_log = editor_log;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Run", "run_play", _play);
	tool.description = "Play the project and wait until the game answers.";
	tool.godot_api = "EditorInterface.play_main_scene";
	tool.allow("target", "string", "Default main.", ["main", "current", "custom"]);
	tool.allow("scene", "string", "res:// path, for target custom.");

	tool = registry.add("Run", "run_stop", _stop);
	tool.description = "Stop the running game.";
	tool.godot_api = "EditorInterface.stop_playing_scene";

	tool = registry.add("Run", "run_status", _status);
	tool.description = "Tell whether the game runs, answers, or is stopped at a breakpoint.";
	tool.godot_api = "EditorInterface.is_playing_scene";
	tool.read_only = true;

	tool = registry.add("Logs", "logs_read", _logs);
	tool.description = "Read recent output with errors and warnings.";
	tool.godot_api = "Logger, OS.add_logger";
	tool.read_only = true;
	tool.allow("source", "string", "Default game. Keeps the last run too.", ["game", "editor"]);
	tool.allow("level", "string", "Lowest level to show. Default info.", LEVELS);
	tool.allow("after_id", "integer", "Only lines after this id, to follow the log.");
	tool.allow("limit", "integer", "Newest lines to return. Default 100.");

	tool = registry.add("Monitors", "monitors_read", _monitors);
	tool.description = "Read FPS, memory, draw calls, physics and custom monitors of the running game.";
	tool.godot_api = "Performance.get_monitor";
	tool.read_only = true;
	tool.allow("seconds", "number", "Measure for this long, at most 30, and return the least, average and most.");

	registry.add_limit("Run", "Playing can save open scenes first, when the setting Save Before Running is on.");
	registry.add_limit("Logs", "What the engine prints before any script runs is only in the Output panel.");
	registry.add_limit("Monitors", "Godot shows the time per function only in its own Profiler panel.");


func _play(arguments: Dictionary) -> Dictionary:
	if (EditorInterface.is_playing_scene()):
		return Tool.fail("The game is already running. Use run_stop first.");

	var problem := "";

	match (arguments.get("target", "main")):
		"main":
			problem = _play_main();

		"current":
			problem = _play_current();

		"custom":
			problem = _play_custom(arguments.get("scene", ""));

	if (problem != ""):
		return Tool.fail(problem);

	return await _wait_for_game();


## The _play functions return an empty string when the game was started.
func _play_main() -> String:
	if (ProjectSettings.get_setting("application/run/main_scene", "") == ""):
		return "The project has no main scene.";

	EditorInterface.play_main_scene();

	return "";


func _play_current() -> String:
	var root := EditorInterface.get_edited_scene_root();

	if (root == null or root.scene_file_path == ""):
		return "The current scene has no file yet, so it cannot be played.";

	EditorInterface.play_current_scene();

	return "";


func _play_custom(path: String) -> String:
	var problem := Values.path_problem(path, ["tscn", "scn"]);

	if (problem != ""):
		return problem;

	if (not ResourceLoader.exists(path)):
		return "No scene at %s." % path;

	EditorInterface.play_custom_scene(path);

	return "";


func _wait_for_game() -> Dictionary:
	var deadline := Time.get_ticks_msec() + START_TIMEOUT_MSEC;
	var tree := EditorInterface.get_base_control().get_tree();

	while (not _bridge.game_ready and Time.get_ticks_msec() < deadline):
		await tree.process_frame;

		if (not EditorInterface.is_playing_scene()):
			return Tool.fail("The game did not start or closed at once. Read the logs with logs_read.");

	return _status({});


func _stop(_arguments: Dictionary) -> Dictionary:
	if (not EditorInterface.is_playing_scene()):
		return Tool.fail("The game is not running.");

	EditorInterface.stop_playing_scene();

	return Tool.ok("Stopped.");


func _status(_arguments: Dictionary) -> Dictionary:
	return Tool.ok({
		"playing": EditorInterface.is_playing_scene(),
		"scene": EditorInterface.get_playing_scene(),
		"answers": _bridge.game_ready,
		"at_breakpoint": _bridge.paused_session() != null,
	});


func _logs(arguments: Dictionary) -> Dictionary:
	var from_editor: bool = arguments.get("source", "game") == "editor";
	var log: LogBuffer = _editor_log if (from_editor) else _bridge.game_log;
	var levels := LEVELS.slice(LEVELS.find(arguments.get("level", "info")));
	var limit: int = clampi(arguments.get("limit", 100), 1, 1000);
	var lines: Array[Dictionary] = [];

	for line in log.read(arguments.get("after_id", 0)):
		if (line["level"] in levels):
			lines.append(line);

	return Tool.ok({
		"lines": lines.slice(-limit),
		"last_id": log.last_id(),
	});


func _monitors(arguments: Dictionary) -> Dictionary:
	var values: Variant = await _bridge.ask_game("monitors");

	if (values == null):
		return Tool.fail("The game is not running or did not answer.");

	if (not arguments.has("seconds")):
		return Tool.ok(values);

	var readings: Array[Dictionary] = [values];
	var deadline := Time.get_ticks_msec() + int(clampf(arguments["seconds"], 0.0, 30.0) * 1000);

	while (Time.get_ticks_msec() < deadline):
		await EditorInterface.get_base_control().get_tree().create_timer(SAMPLE_SECONDS).timeout;
		values = await _bridge.ask_game("monitors");

		if (values == null):
			break;

		readings.append(values);

	return Tool.ok({"readings": readings.size(), "values": _summarize(readings)});


func _summarize(readings: Array[Dictionary]) -> Dictionary:
	var result := {};

	for name: String in readings[0]:
		var numbers := readings.map(func(reading: Dictionary) -> Variant: return reading.get(name));

		# Custom monitors may return anything, or come and go.
		if (numbers.all(func(number: Variant) -> bool: return number is float or number is int)):
			var sum: float = numbers.reduce(func(total: float, number: float) -> float: return total + number, 0.0);
			result[name] = {"min": numbers.min(), "average": sum / numbers.size(), "max": numbers.max()};

	return result;
