@tool
extends RefCounted;
## Breakpoints and the paused game.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const DebuggerBridge := preload("../core/debugger_bridge.gd");
const Values := preload("values.gd");

const LINE_HELP := "Counted from 1. It must hold a statement.";
const STEPS := {"into": "step", "over": "next", "out": "out"};
const SETTLE_MSEC := 1000;

var _bridge: DebuggerBridge;


func _init(bridge: DebuggerBridge) -> void:
	_bridge = bridge;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Debugger", "breakpoint_set", _set_breakpoint);
	tool.description = "Set a breakpoint in a GDScript file, also while the game runs.";
	tool.godot_api = "EditorDebuggerSession.set_breakpoint";
	tool.require("path", "string");
	tool.require("line", "integer", LINE_HELP);

	tool = registry.add("Debugger", "breakpoint_clear", _clear);
	tool.description = "Clear one breakpoint, or all of them when no path is given.";
	tool.godot_api = "EditorDebuggerSession.set_breakpoint";
	tool.allow("path", "string");
	tool.allow("line", "integer", LINE_HELP);

	tool = registry.add("Debugger", "breakpoint_list", _list);
	tool.description = "List the breakpoints.";
	tool.godot_api = "ScriptEditor.get_breakpoints";
	tool.read_only = true;

	tool = registry.add("Debugger", "debug_stack", _stack);
	tool.description = "At a breakpoint, read the call stack with local and member variables.";
	tool.godot_api = "Engine.capture_script_backtraces";
	tool.read_only = true;

	tool = registry.add("Debugger", "debug_continue", _continue);
	tool.description = "Continue the paused game.";
	tool.godot_api = "EditorDebuggerSession.send_message";

	tool = registry.add("Debugger", "debug_step", _step);
	tool.description = "Step the paused game by one line.";
	tool.godot_api = "EditorDebuggerSession.send_message";
	tool.allow("kind", "string", "Default over.", ["over", "into", "out"]);

	tool = registry.add("Debugger", "debug_pause", _pause);
	tool.description = "Pause the running game at the next script line.";
	tool.godot_api = "EditorDebuggerSession.send_message";

	registry.add_gap("Debugger", "Conditions, watches and changing variables while paused have no tools yet.");


func _set_breakpoint(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := Values.path_problem(path, ["gd"]);

	if (problem != ""):
		return Tool.fail(problem);

	if (not FileAccess.file_exists(path)):
		return Tool.fail("No file at %s." % path);

	var lines := FileAccess.get_file_as_string(path).split("\n");
	var line: int = arguments["line"];

	if (line < 1 or line > lines.size()):
		return Tool.fail("%s has %d lines." % [path, lines.size()]);

	var text := lines[line - 1].strip_edges();

	if (text == "" or text.begins_with("#")):
		return Tool.fail("Line %d holds no statement, so it would never stop there." % line);

	_bridge.set_breakpoint(path, line, true);

	return Tool.ok({"breakpoint": "%s:%d" % [path, line], "code": text});


func _clear(arguments: Dictionary) -> Dictionary:
	if (arguments.has("path") != arguments.has("line")):
		return Tool.fail("Give path and line together, or neither to clear all.");

	var known := _bridge.breakpoints();
	var targets := known;

	if (arguments.has("path")):
		targets = ["%s:%d" % [arguments["path"], arguments["line"]]];

		if (targets[0] not in known):
			return Tool.fail("There is no breakpoint at %s." % targets[0]);

	for key in targets:
		var colon := key.rfind(":");
		_bridge.set_breakpoint(key.substr(0, colon), key.substr(colon + 1).to_int(), false);

	return Tool.ok({"cleared": targets});


func _list(_arguments: Dictionary) -> Dictionary:
	return Tool.ok({"breakpoints": _bridge.breakpoints()});


func _stack(_arguments: Dictionary) -> Dictionary:
	if (_paused_session() == null):
		return _not_paused();

	var frames: Variant = await _bridge.ask_game("stack");

	return Tool.ok({"frames": frames}) if (frames != null) else Tool.fail("The game did not answer.");


func _continue(_arguments: Dictionary) -> Dictionary:
	var session := _paused_session();

	if (session == null):
		return _not_paused();

	session.send_message("continue", []);

	return Tool.ok("Continued.");


func _step(arguments: Dictionary) -> Dictionary:
	var session := _paused_session();

	if (session == null):
		return _not_paused();

	var stopped := [false];
	var on_break := func(_can_debug: bool) -> void: stopped[0] = true;
	session.breaked.connect(on_break);
	session.send_message(STEPS[arguments.get("kind", "over")], []);
	await _wait_until(func() -> bool: return stopped[0]);
	session.breaked.disconnect(on_break);

	if (not stopped[0]):
		return Tool.ok("Stepped. The game has not stopped again yet.");

	return await _stack({});


func _pause(_arguments: Dictionary) -> Dictionary:
	var session := _bridge.active_session();

	if (session == null):
		return Tool.fail("The game is not running.");

	if (session.is_breaked()):
		return Tool.fail("The game is already paused.");

	session.send_message("break", []);
	await _wait_until(session.is_breaked);

	if (not session.is_breaked()):
		return Tool.fail("No script ran, so the game did not pause yet.");

	return Tool.ok("Paused.");


func _wait_until(condition: Callable) -> void:
	var deadline := Time.get_ticks_msec() + SETTLE_MSEC;

	while (Time.get_ticks_msec() < deadline and not condition.call()):
		await EditorInterface.get_base_control().get_tree().process_frame;


func _paused_session() -> EditorDebuggerSession:
	var session := _bridge.active_session();

	return session if (session != null and session.is_breaked()) else null;


func _not_paused() -> Dictionary:
	return Tool.fail("The game is not stopped at a breakpoint.");
