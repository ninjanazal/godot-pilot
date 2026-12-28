@tool
extends RefCounted;
## Script files, and running code in the editor.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const CodeRunner := preload("../core/code_runner.gd");
const DebuggerBridge := preload("../core/debugger_bridge.gd");
const LogBuffer := preload("../core/log_buffer.gd");
const Values := preload("values.gd");

const CODE_TYPES: Array[String] = ["gd", "gdshader", "gdshaderinc"];
const PATH_HELP := "res:// path of a .gd, .gdshader or .gdshaderinc file.";
const PLACES: Array[String] = ["editor", "game"];
const GAME_TIMEOUT_MSEC := 30_000;

var _bridge: DebuggerBridge;
var _editor_log: LogBuffer;


func _init(bridge: DebuggerBridge, editor_log: LogBuffer) -> void:
	_bridge = bridge;
	_editor_log = editor_log;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Code", "code_read", _read);
	tool.description = "Read a script or shader file.";
	tool.godot_api = "FileAccess";
	tool.read_only = true;
	tool.require("path", "string", PATH_HELP);
	tool.allow("from_line", "integer", "First line, counted from 1.");
	tool.allow("to_line", "integer", "Last line.");

	tool = registry.add("Code", "code_write", _write);
	tool.description = (
		"Write a whole script or shader file, creating it if needed, and report GDScript errors. "
		+ "The user must allow it."
	);
	tool.godot_api = "FileAccess, EditorFileSystem.update_file";
	tool.risk = Tool.Risk.ASK;
	tool.require("path", "string", PATH_HELP);
	tool.require("content", "string", "The whole new text of the file.");

	tool = registry.add("Code", "code_check", _check);
	tool.description = "Find GDScript errors, with file and line, in one script or in the whole project.";
	tool.godot_api = "ResourceLoader.load";
	tool.read_only = true;
	tool.allow("path", "string", "res:// path of a .gd file. Default: every script outside addons.");

	tool = registry.add("Code", "code_open", _open);
	tool.description = "Show a script in the script editor.";
	tool.godot_api = "EditorInterface.edit_script";
	tool.require("path", "string", PATH_HELP);
	tool.allow("line", "integer", "Line to jump to, counted from 1.");

	tool = registry.add("Code", "code_run", _run);
	tool.description = (
		"Run GDScript inside the editor or the running game. The code is a function body: use return to give back a value, "
		+ "and EditorInterface to reach the editor. It has 30 seconds. The user must allow it."
	);
	tool.godot_api = "GDScript.reload";
	tool.risk = Tool.Risk.ASK;
	tool.require("code", "string", "Function body, e.g. \"return 6 * 7\".");
	tool.allow("where", "string", "Default editor.", PLACES);

	registry.add_limit("Code", "Undo only covers what code_run does through the editor's undo history.");


func _read(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := _existing_problem(path);

	if (problem != ""):
		return Tool.fail(problem);

	var lines := FileAccess.get_file_as_string(path).split("\n");
	var from: int = maxi(arguments.get("from_line", 1), 1);
	var to: int = mini(arguments.get("to_line", lines.size()), lines.size());

	return Tool.ok("\n".join(lines.slice(from - 1, maxi(to, from - 1))));


func _write(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := Values.path_problem(path, CODE_TYPES);

	if (problem != ""):
		return Tool.fail(problem);

	var editor := EditorInterface.get_script_editor();

	if (path in Array(editor.get_unsaved_files())):
		return Tool.fail("%s has unsaved changes in the script editor. Ask the user to save it first." % path);

	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()));

	if (error != OK):
		return Tool.fail("Could not create the folder: %s." % error_string(error));

	var file := FileAccess.open(path, FileAccess.WRITE);

	if (file == null):
		return Tool.fail("Could not write %s: %s." % [path, error_string(FileAccess.get_open_error())]);

	file.store_string(arguments["content"]);
	file.close();
	EditorInterface.get_resource_filesystem().update_file(path);
	editor.reload_open_files();

	var errors := _errors_in(path) if (path.get_extension() == "gd") else "";

	return Tool.ok("Wrote %s.%s" % [path, "" if (errors == "") else " It has errors:\n" + errors]);


func _open(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := _existing_problem(path);

	if (problem != ""):
		return Tool.fail(problem);

	var resource := load(path);

	if (resource is Script):
		EditorInterface.edit_script(resource, arguments.get("line", -1));
		EditorInterface.set_main_screen_editor("Script");
	elif (resource != null):
		EditorInterface.edit_resource(resource);
	else:
		return Tool.fail("Could not load %s." % path);

	return Tool.ok("Opened %s." % path);


func _run(arguments: Dictionary) -> Dictionary:
	if (arguments.get("where", "editor") == "game"):
		return await _bridge.request_game("code", {"code": arguments["code"]}, GAME_TIMEOUT_MSEC);

	return await CodeRunner.run(arguments["code"], _editor_log);


func _check(arguments: Dictionary) -> Dictionary:
	var paths: Array[String] = [];

	if (arguments.has("path")):
		var problem := _existing_problem(arguments["path"], ["gd"]);

		if (problem != ""):
			return Tool.fail(problem);

		paths.append(arguments["path"]);
	else:
		_collect_scripts(EditorInterface.get_resource_filesystem().get_filesystem(), paths);

	var errors := {};

	for path in paths:
		var found := _errors_in(path);

		if (found != ""):
			errors[path] = found;

	return Tool.ok({"checked": paths.size(), "errors": errors});


func _collect_scripts(folder: EditorFileSystemDirectory, paths: Array[String]) -> void:
	# Other people's code. A single file there can still be checked by its path.
	if (folder.get_path() == "res://addons/"):
		return;

	for i in folder.get_file_count():
		if (folder.get_file_path(i).get_extension() == "gd"):
			paths.append(folder.get_file_path(i));

	for i in folder.get_subdir_count():
		_collect_scripts(folder.get_subdir(i), paths);


## Loads a fresh copy, so the one in use stays as it is, and returns what Godot says about it.
func _errors_in(path: String) -> String:
	var before := _editor_log.last_id();
	var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as GDScript;

	if (script != null and script.can_instantiate()):
		return "";

	var errors := _editor_log.read(before).filter(func(line: Dictionary) -> bool: return line["level"] == "error");

	return "\n".join(errors.map(func(line: Dictionary) -> String: return line["text"]));


func _existing_problem(path: String, types := CODE_TYPES) -> String:
	var problem := Values.path_problem(path, types);

	if (problem == "" and not FileAccess.file_exists(path)):
		return "No file at %s." % path;

	return problem;
