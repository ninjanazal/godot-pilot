@tool
extends RefCounted;
## Nodes of the scene being edited. Every change goes through the editor's undo history.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const ScenePaths := preload("scene_paths.gd");
const Values := preload("values.gd");

const SCENE_TYPES: Array[String] = ["tscn", "scn"];
const NODE_HELP := "Path from the scene root, e.g. \"Player/Sprite\". \".\" is the root.";

var _undo: EditorUndoRedoManager;


func _init(undo: EditorUndoRedoManager) -> void:
	_undo = undo;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Nodes", "node_get", _get_properties);
	tool.description = "Read the properties of a node. By default only those that differ from the class default.";
	tool.godot_api = "Object.get_property_list";
	tool.read_only = true;
	tool.require("node", "string", NODE_HELP);
	tool.allow("names", "array", "Only these properties.");
	tool.allow("all", "boolean", "Include properties at their default value.");

	tool = registry.add("Nodes", "node_set", _set_properties);
	tool.description = "Set properties of a node. Can be undone.";
	tool.godot_api = "EditorUndoRedoManager.add_do_property";
	tool.require("node", "string", NODE_HELP);
	tool.require("values", "object", "Property name to value. " + Values.VALUE_HELP);

	tool = registry.add("Nodes", "node_add", _add);
	tool.description = "Add a node, or an instance of a scene. Can be undone.";
	tool.godot_api = "EditorUndoRedoManager, Node.add_child";
	tool.require("parent", "string", NODE_HELP);
	tool.allow("type", "string", "Node class, e.g. \"Sprite2D\". Give this or scene.");
	tool.allow("scene", "string", "res:// path of a scene to instance.");
	tool.allow("name", "string", "Default: the class or scene name.");

	tool = registry.add("Nodes", "node_remove", _remove);
	tool.description = "Remove a node and its children. Can be undone.";
	tool.godot_api = "EditorUndoRedoManager, Node.remove_child";
	tool.require("node", "string", NODE_HELP);

	tool = registry.add("Nodes", "node_rename", _rename);
	tool.description = "Rename a node, and update the paths and animations that point to it. Can be undone.";
	tool.godot_api = "EditorUndoRedoManager, Node.name";
	tool.require("node", "string", NODE_HELP);
	tool.require("name", "string", "New name, without a path.");

	tool = registry.add("Nodes", "node_reparent", _reparent);
	tool.description = (
		"Move a node to another parent, keeping its global transform, and update the paths and animations "
		+ "that point to it. Can be undone."
	);
	tool.godot_api = "EditorUndoRedoManager, Node.reparent";
	tool.require("node", "string", NODE_HELP);
	tool.require("parent", "string", NODE_HELP);
	tool.allow("index", "integer", "Position among the new siblings. Default: last.");

	tool = registry.add("Nodes", "edit_undo", undo_last);
	tool.description = "Undo the last change to the scene being edited, whoever made it.";
	tool.godot_api = "UndoRedo.undo";

	tool = registry.add("Nodes", "edit_redo", _redo_last);
	tool.description = "Redo the last undone change.";
	tool.godot_api = "UndoRedo.redo";

	registry.add_limit("Nodes", "Paths written in scripts, such as $Player, are not changed when a node is renamed.");
	registry.add_limit("Nodes", "After edit_undo, redo with edit_redo: the editor's own Redo does not know about it.");


func _get_properties(arguments: Dictionary) -> Dictionary:
	var node := find(arguments["node"]);

	if (node == null):
		return not_found(arguments["node"]);

	var wanted: Array = arguments.get("names", []);
	var values := {};

	for property in node.get_property_list():
		var name: String = property["name"];

		if (not wanted.is_empty()):
			if (name in wanted):
				values[name] = Values.to_json(node.get(name));
		elif (property["usage"] & PROPERTY_USAGE_EDITOR):
			var value: Variant = node.get(name);

			var usual: Variant = ClassDB.class_get_property_default_value(node.get_class(), name);

			if (arguments.get("all", false) or value != usual):
				values[name] = Values.to_json(value);

	return Tool.ok({"type": node.get_class(), "properties": values});


func _set_properties(arguments: Dictionary) -> Dictionary:
	var node := find(arguments["node"]);

	if (node == null):
		return not_found(arguments["node"]);

	var problem := ownership_problem(node);

	if (problem != ""):
		return Tool.fail(problem);

	var values: Dictionary = arguments["values"];

	if (values.has("name")):
		return Tool.fail("Use node_rename to change the name.");

	var result := Values.convert_all(node, values);

	if (not result["ok"]):
		return result;

	var converted: Dictionary = result["data"];
	begin("Set %s of %s" % [", ".join(values.keys()), node.name]);

	for name: String in converted:
		_undo.add_do_property(node, name, converted[name]);
		_undo.add_undo_property(node, name, node.get(name));

	_undo.commit_action();
	var now := {};

	for name: String in converted:
		now[name] = Values.to_json(node.get(name));

	return Tool.ok({"properties": now});


## Returns an empty string when changes to the node are saved with this scene.
func ownership_problem(node: Node) -> String:
	var root := EditorInterface.get_edited_scene_root();

	if (node == root or node.owner == root or root.is_editable_instance(node.owner)):
		return "";

	return "This node belongs to a scene instance. Open that scene instead.";


func _add(arguments: Dictionary) -> Dictionary:
	var parent := find(arguments["parent"]);

	if (parent == null):
		return not_found(arguments["parent"]);

	var problem := _structure_problem(parent, true);

	if (problem != ""):
		return Tool.fail(problem);

	if (arguments.has("type") == arguments.has("scene")):
		return Tool.fail("Give either type or scene.");

	var created := {};

	if (arguments.has("type")):
		created = _create(arguments["type"]);
	else:
		created = _instance(arguments["scene"]);

	if (not created["ok"]):
		return created;

	var root := EditorInterface.get_edited_scene_root();
	var node: Node = created["data"];
	var wanted: String = arguments.get("name", "").validate_node_name();

	if (wanted != ""):
		node.name = wanted;

	begin("Add %s" % node.name);
	_undo.add_do_method(parent, "add_child", node, true);
	_undo.add_do_property(node, "owner", root);
	_undo.add_do_reference(node);
	_undo.add_undo_method(parent, "remove_child", node);
	_undo.commit_action();

	return Tool.ok({"path": str(root.get_path_to(node))});


func _create(type: String) -> Dictionary:
	if (not ClassDB.is_parent_class(type, "Node") or not ClassDB.can_instantiate(type)):
		return Tool.fail("'%s' is not a node class that can be created." % type);

	var node: Node = ClassDB.instantiate(type);
	node.name = type;

	return Tool.ok(node);


func _instance(path: String) -> Dictionary:
	var problem := Values.path_problem(path, SCENE_TYPES);

	if (problem != ""):
		return Tool.fail(problem);

	if (path == EditorInterface.get_edited_scene_root().scene_file_path):
		return Tool.fail("A scene cannot contain itself.");

	var scene: PackedScene = load(path) if (ResourceLoader.exists(path)) else null;

	if (scene == null):
		return Tool.fail("No scene at %s." % path);

	return Tool.ok(scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE));


func _remove(arguments: Dictionary) -> Dictionary:
	var node := find(arguments["node"]);

	if (node == null):
		return not_found(arguments["node"]);

	var problem := _structure_problem(node, false);

	if (problem != ""):
		return Tool.fail(problem);

	var parent := node.get_parent();
	begin("Remove %s" % node.name);
	_undo.add_do_method(parent, "remove_child", node);
	_undo.add_undo_method(parent, "add_child", node);
	_undo.add_undo_method(parent, "move_child", node, node.get_index());
	_restore_owners(node, false);
	_undo.add_undo_reference(node);
	_undo.commit_action();

	return Tool.ok("Removed %s." % arguments["node"]);


func _rename(arguments: Dictionary) -> Dictionary:
	var node := find(arguments["node"]);

	if (node == null):
		return not_found(arguments["node"]);

	var problem := "" if (node == EditorInterface.get_edited_scene_root()) else _structure_problem(node, false);

	if (problem != ""):
		return Tool.fail(problem);

	var name: String = arguments["name"].validate_node_name().strip_edges();

	if (name == ""):
		return Tool.fail("The name is empty.");

	if (node.get_parent().has_node(name) and node.get_parent().get_node(name) != node):
		return Tool.fail("A sibling is already called '%s'." % name);

	begin("Rename %s to %s" % [node.name, name]);
	_undo.add_do_property(node, "name", name);
	_undo.add_undo_property(node, "name", node.name);
	var root := EditorInterface.get_edited_scene_root();
	var place := ScenePaths.names_between(root, node);

	if (node != root):
		place[-1] = name;

	var updated := ScenePaths.new(root, node, place).add_to(_undo);
	_undo.commit_action();

	return Tool.ok({"path": str(root.get_path_to(node)), "updated_paths": updated});


func _reparent(arguments: Dictionary) -> Dictionary:
	var node := find(arguments["node"]);
	var parent := find(arguments["parent"]);

	if (node == null or parent == null):
		return not_found(arguments["node"] if (node == null) else arguments["parent"]);

	var problem := _structure_problem(node, false);

	if (problem == ""):
		problem = _structure_problem(parent, true);

	if (problem != ""):
		return Tool.fail(problem);

	if (parent == node or node.is_ancestor_of(parent)):
		return Tool.fail("A node cannot move into itself.");

	var old_parent := node.get_parent();

	if (parent != old_parent and parent.has_node(str(node.name))):
		return Tool.fail("The new parent already has a child called '%s'." % node.name);

	var last := parent.get_child_count() - (1 if (parent == old_parent) else 0);
	var index: int = clampi(arguments.get("index", last), 0, last);
	begin("Move %s" % node.name);

	if (parent != old_parent):
		_undo.add_do_method(node, "reparent", parent);
		_undo.add_undo_method(node, "reparent", old_parent);
		_restore_owners(node, true);

	_undo.add_do_method(parent, "move_child", node, index);
	_undo.add_undo_method(old_parent, "move_child", node, node.get_index());

	if (node is Node2D or node is Node3D):
		_undo.add_undo_property(node, "transform", node.transform);

	var root := EditorInterface.get_edited_scene_root();
	var place := ScenePaths.names_between(root, parent) + PackedStringArray([str(node.name)]);
	var updated := ScenePaths.new(root, node, place).add_to(_undo);
	_undo.commit_action();

	return Tool.ok({"path": str(root.get_path_to(node)), "updated_paths": updated});


func undo_last(_arguments: Dictionary) -> Dictionary:
	var history := _history();

	if (history == null or not history.has_undo()):
		return Tool.fail("There is nothing to undo.");

	var action := history.get_current_action_name();
	history.undo();

	return Tool.ok("Undid: %s." % action);


func _redo_last(_arguments: Dictionary) -> Dictionary:
	var history := _history();

	if (history == null or not history.has_redo()):
		return Tool.fail("There is nothing to redo.");

	history.redo();

	return Tool.ok("Redid: %s." % history.get_current_action_name());


func _history() -> UndoRedo:
	var root := EditorInterface.get_edited_scene_root();

	return _undo.get_history_undo_redo(_undo.get_object_history_id(root)) if (root != null) else null;


func begin(title: String) -> void:
	_undo.create_action("Pilot: " + title, UndoRedo.MERGE_DISABLE, EditorInterface.get_edited_scene_root());


func find(path: String) -> Node:
	var root := EditorInterface.get_edited_scene_root();

	if (root == null or path == "" or path.begins_with("/") or path.contains("..")):
		return null;

	return root.get_node_or_null(path);


func not_found(path: String) -> Dictionary:
	if (EditorInterface.get_edited_scene_root() == null):
		return Tool.fail("No scene is open. Use scene_open first.");

	return Tool.fail("No node at '%s'. Read the paths with scene_tree." % path);


## Only nodes stored in the edited scene can be moved, and only they can get children.
func _structure_problem(node: Node, as_parent: bool) -> String:
	var root := EditorInterface.get_edited_scene_root();

	if (node == root):
		return "" if (as_parent) else "The scene root cannot be moved or removed.";

	if (node.owner != root):
		return "'%s' belongs to a scene instance. Open that scene instead." % node.name;

	return "";


## Leaving the tree clears the owner, and a node without an owner is not saved.
func _restore_owners(node: Node, also_do: bool) -> void:
	var root := EditorInterface.get_edited_scene_root();

	for item: Node in [node] + node.find_children("*", "", true, false):
		if (item.owner == root):
			if (also_do):
				_undo.add_do_property(item, "owner", root);

			_undo.add_undo_property(item, "owner", root);
