@tool
extends RefCounted;
## Script files, and running code in the editor.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const LogBuffer := preload("../core/log_buffer.gd");
const Values := preload("values.gd");

const CODE_TYPES: Array[String] = ["gd", "gdshader", "gdshaderinc"];
const PATH_HELP := "res:// path of a .gd, .gdshader or .gdshaderinc file.";
const WRAPPER := "@tool\nextends RefCounted\n\n\nfunc run():\n%s\n%sreturn null\n";

var _editor_log: LogBuffer;


func _init(editor_log: LogBuffer) -> void:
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
	tool.description = "Write a whole script or shader file, creating it if needed. The user must allow it.";
	tool.godot_api = "FileAccess, EditorFileSystem.update_file";
	tool.risk = Tool.Risk.ASK;
	tool.require("path", "string", PATH_HELP);
	tool.require("content", "string");

	tool = registry.add("Code", "code_open", _open);
	tool.description = "Show a script in the script editor.";
	tool.godot_api = "EditorInterface.edit_script";
	tool.require("path", "string", PATH_HELP);
	tool.allow("line", "integer");

	tool = registry.add("Code", "code_run", _run);
	tool.description = (
		"Run GDScript inside the editor. The code is a function body: use return to give back a value, "
		+ "and EditorInterface to reach the editor. The user must allow it."
	);
	tool.godot_api = "GDScript.reload";
	tool.risk = Tool.Risk.ASK;
	tool.require("code", "string");

	registry.add_gap("Code", "code_write does not report GDScript errors in the file it wrote yet.");
	registry.add_gap("Code", "code_run works in the editor, not in the game, and its changes may not be undoable.");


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

	return Tool.ok("Wrote %s." % path);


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
	var code: String = arguments["code"];

	# GDScript refuses mixed indentation, so the wrapper follows the code.
	var unit := "    " if (code.contains("\n ") or code.begins_with(" ")) else "\t";
	var script := GDScript.new();
	script.source_code = WRAPPER % [code.indent(unit), unit];
	var before := _editor_log.last_id();

	if (script.reload() != OK):
		return Tool.fail("The code does not compile (line numbers are 5 too high):\n" + _new_lines(before));

	var value: Variant = await script.new().run();

	return Tool.ok({"returned": Values.to_json(value), "output": _new_lines(before)});


func _new_lines(after_id: int) -> String:
	return "\n".join(_editor_log.read(after_id).map(func(line: Dictionary) -> String: return line["text"]));


func _existing_problem(path: String) -> String:
	var problem := Values.path_problem(path, CODE_TYPES);

	if (problem == "" and not FileAccess.file_exists(path)):
		return "No file at %s." % path;

	return problem;
