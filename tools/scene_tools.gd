@tool
extends RefCounted;
## Scene files: reading the tree, opening and saving.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const Values := preload("values.gd");

const SCENE_TYPES: Array[String] = ["tscn", "scn"];


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Scene", "scene_tree", _tree);
	tool.description = "Read the node tree of the scene being edited, and list the open scenes.";
	tool.godot_api = "EditorInterface.get_edited_scene_root";
	tool.read_only = true;
	tool.allow("max_depth", "integer", "Levels below the root. Default 20.");

	tool = registry.add("Scene", "scene_open", _open);
	tool.description = "Open a scene file in the editor.";
	tool.godot_api = "EditorInterface.open_scene_from_path";
	tool.require("path", "string", "res:// path of a .tscn or .scn file.");

	tool = registry.add("Scene", "scene_save", _save);
	tool.description = "Save the scene being edited. The user must allow it.";
	tool.godot_api = "EditorInterface.save_scene";
	tool.risk = Tool.Risk.ASK;
	tool.allow("path", "string", "Save as this res:// path. Default: the scene's own file.");


func _tree(arguments: Dictionary) -> Dictionary:
	var root := EditorInterface.get_edited_scene_root();
	var result := {
		"open_scenes": Array(EditorInterface.get_open_scenes()),
		"unsaved_scenes": Array(EditorInterface.get_unsaved_scenes()),
		"edited_scene": null,
		"root": null,
	};

	if (root != null):
		result["edited_scene"] = root.scene_file_path;
		result["root"] = _describe(root, root, arguments.get("max_depth", 20));

	return Tool.ok(result);


func _describe(node: Node, root: Node, depth: int) -> Dictionary:
	var script: Script = node.get_script();
	var info := {
		"name": str(node.name),
		"type": node.get_class(),
		"path": str(root.get_path_to(node)),
	};

	if (script != null):
		info["script"] = script.resource_path;

	if (node != root and node.scene_file_path != ""):
		info["scene"] = node.scene_file_path;

		if (not root.is_editable_instance(node)):
			return info;

	if (node.get_child_count() == 0):
		return info;

	if (depth <= 0):
		info["child_count"] = node.get_child_count();

		return info;

	info["children"] = [];

	for child in node.get_children():
		info["children"].append(_describe(child, root, depth - 1));

	return info;


func _open(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := Values.path_problem(path, SCENE_TYPES);

	if (problem != ""):
		return Tool.fail(problem);

	if (not ResourceLoader.exists(path)):
		return Tool.fail("No scene at %s." % path);

	EditorInterface.open_scene_from_path(path);
	var root := EditorInterface.get_edited_scene_root();

	if (root == null or root.scene_file_path != path):
		return Tool.fail("The editor did not open %s. Read the editor log with logs_read." % path);

	return Tool.ok("Opened %s." % path);


func _save(arguments: Dictionary) -> Dictionary:
	var root := EditorInterface.get_edited_scene_root();

	if (root == null):
		return Tool.fail("No scene is open.");

	if (arguments.has("path")):
		var problem := Values.path_problem(arguments["path"], SCENE_TYPES);

		if (problem != ""):
			return Tool.fail(problem);

		EditorInterface.save_scene_as(arguments["path"]);

		return Tool.ok("Saved as %s." % arguments["path"]);

	if (root.scene_file_path == ""):
		return Tool.fail("This scene has no file yet. Give a path.");

	var error := EditorInterface.save_scene();

	return Tool.ok("Saved %s." % root.scene_file_path) if (error == OK) else Tool.fail(error_string(error));
