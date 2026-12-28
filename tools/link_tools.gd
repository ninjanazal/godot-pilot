@tool
extends RefCounted;
## Signals, groups and resources of the scene being edited. Scene changes can be undone.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const NodeTools := preload("node_tools.gd");
const Values := preload("values.gd");

const RESOURCE_TYPES: Array[String] = ["tres", "res"];
const VALUES_HELP := "Property name to value. " + Values.VALUE_HELP;

var _nodes: NodeTools;
var _undo: EditorUndoRedoManager;


func _init(nodes: NodeTools, undo: EditorUndoRedoManager) -> void:
	_nodes = nodes;
	_undo = undo;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Signals and groups", "node_links", _links);
	tool.description = "Read the groups of a node, its signals, and what they are connected to.";
	tool.godot_api = "Node.get_groups, Object.get_signal_connection_list";
	tool.read_only = true;
	tool.require("node", "string", NodeTools.NODE_HELP);

	tool = registry.add("Signals and groups", "signal_connect", _connect);
	tool.description = "Connect a signal to a method of another node, saved with the scene. Can be undone.";
	tool.godot_api = "Object.connect with CONNECT_PERSIST";
	_add_connection_arguments(tool);

	tool = registry.add("Signals and groups", "signal_disconnect", _disconnect);
	tool.description = "Remove a signal connection. Can be undone.";
	tool.godot_api = "Object.disconnect";
	_add_connection_arguments(tool);

	tool = registry.add("Signals and groups", "group_add", _add_to_group);
	tool.description = "Add a node to a group, saved with the scene. Can be undone.";
	tool.godot_api = "Node.add_to_group";
	tool.require("node", "string", NodeTools.NODE_HELP);
	tool.require("group", "string", "Group name.");

	tool = registry.add("Signals and groups", "group_remove", _remove_from_group);
	tool.description = "Take a node out of a group. Can be undone.";
	tool.godot_api = "Node.remove_from_group";
	tool.require("node", "string", NodeTools.NODE_HELP);
	tool.require("group", "string", "Group name.");

	tool = registry.add("Resources", "resource_edit", _edit_resource);
	tool.description = (
		"Give a node property a new resource, such as a shape or material, or change the one it has. Can be undone."
	);
	tool.godot_api = "ClassDB.instantiate, EditorUndoRedoManager";
	tool.require("node", "string", NodeTools.NODE_HELP);
	tool.require("property", "string", "Property that holds the resource, e.g. \"shape\".");
	tool.allow("type", "string", "Class to create, e.g. \"CircleShape2D\". Without it the current one is changed.");
	tool.allow("values", "object", VALUES_HELP);

	tool = registry.add("Resources", "resource_save", _save_resource);
	tool.description = "Create a resource and save it as a new file. The user must allow it.";
	tool.godot_api = "ResourceSaver.save";
	tool.risk = Tool.Risk.ASK;
	tool.require("path", "string", "res:// path of a .tres or .res file that does not exist yet.");
	tool.require("type", "string", "Class to create, e.g. \"StandardMaterial3D\".");
	tool.allow("values", "object", VALUES_HELP);


func _add_connection_arguments(tool: Tool) -> void:
	tool.require("node", "string", "The node that sends the signal. " + NodeTools.NODE_HELP);
	tool.require("signal", "string", "Signal name, e.g. \"pressed\".");
	tool.require("to", "string", "Path of the node that receives it.");
	tool.require("method", "string", "Method of the receiving node.");


func _links(arguments: Dictionary) -> Dictionary:
	var node := _nodes.find(arguments["node"]);

	if (node == null):
		return _nodes.not_found(arguments["node"]);

	var root := EditorInterface.get_edited_scene_root();
	var signals := {};

	for event in node.get_signal_list():
		signals[event["name"]] = [];

		for connection in node.get_signal_connection_list(event["name"]):
			var receiver: Object = connection["callable"].get_object();

			# The editor listens to the nodes too. Only what is saved with the scene matters here.
			if (connection["flags"] & CONNECT_PERSIST and receiver is Node):
				signals[event["name"]].append({
					"to": str(root.get_path_to(receiver)),
					"method": str(connection["callable"].get_method()),
				});

	var groups := node.get_groups().filter(func(group: StringName) -> bool: return not str(group).begins_with("_"));

	return Tool.ok({"groups": groups.map(str), "signals": signals});


func _connect(arguments: Dictionary) -> Dictionary:
	return _change_connection(arguments, true);


func _disconnect(arguments: Dictionary) -> Dictionary:
	return _change_connection(arguments, false);


func _change_connection(arguments: Dictionary, connecting: bool) -> Dictionary:
	var sender := _nodes.find(arguments["node"]);
	var receiver := _nodes.find(arguments["to"]);

	if (sender == null or receiver == null):
		return _nodes.not_found(arguments["node"] if (sender == null) else arguments["to"]);

	var event: String = arguments["signal"];
	var method: String = arguments["method"];

	if (not sender.has_signal(event)):
		return Tool.fail("%s has no signal '%s'. See node_links." % [arguments["node"], event]);

	if (connecting and not _has_method(receiver, method)):
		return Tool.fail("%s has no method '%s'. Write it first." % [arguments["to"], method]);

	var callable := Callable(receiver, method);

	if (sender.is_connected(event, callable) == connecting):
		return Tool.fail("Already connected." if (connecting) else "There is no such connection.");

	_nodes.begin("%s %s" % ["Connect" if (connecting) else "Disconnect", event]);
	var steps := ["add_do_method", "add_undo_method"] if (connecting) else ["add_undo_method", "add_do_method"];
	_undo.call(steps[0], sender, "connect", event, callable, CONNECT_PERSIST);
	_undo.call(steps[1], sender, "disconnect", event, callable);
	_undo.commit_action();

	return Tool.ok("Connected." if (connecting) else "Disconnected.");


## The editor does not run most scripts, so their methods have to be read from the script itself.
func _has_method(node: Node, method: String) -> bool:
	if (node.has_method(method)):
		return true;

	var script: Script = node.get_script();

	return script != null and script.get_script_method_list().any(
		func(info: Dictionary) -> bool: return info["name"] == method);


func _add_to_group(arguments: Dictionary) -> Dictionary:
	return _change_group(arguments, true);


func _remove_from_group(arguments: Dictionary) -> Dictionary:
	return _change_group(arguments, false);


func _change_group(arguments: Dictionary, adding: bool) -> Dictionary:
	var node := _nodes.find(arguments["node"]);

	if (node == null):
		return _nodes.not_found(arguments["node"]);

	var group: String = arguments["group"].strip_edges();

	if (group == "" or node.is_in_group(group) == adding):
		return Tool.fail("The group name is empty, or the node is already as you want it.");

	_nodes.begin("%s group %s" % ["Add to" if (adding) else "Remove from", group]);
	var steps := ["add_do_method", "add_undo_method"] if (adding) else ["add_undo_method", "add_do_method"];
	_undo.call(steps[0], node, "add_to_group", group, true);
	_undo.call(steps[1], node, "remove_from_group", group);
	_undo.commit_action();

	return Tool.ok({"groups": node.get_groups().map(str)});


func _edit_resource(arguments: Dictionary) -> Dictionary:
	var node := _nodes.find(arguments["node"]);

	if (node == null):
		return _nodes.not_found(arguments["node"]);

	var problem := _nodes.ownership_problem(node);
	var property: String = arguments["property"];

	if (problem != ""):
		return Tool.fail(problem);

	if (not property in node):
		return Tool.fail("%s has no property '%s'." % [node.get_class(), property]);

	if (arguments.has("type")):
		return _assign_new(node, property, arguments);

	return _change_current(node, property, arguments.get("values", {}));


func _assign_new(node: Node, property: String, arguments: Dictionary) -> Dictionary:
	var made := _create(arguments["type"], arguments.get("values", {}));

	if (not made["ok"]):
		return made;

	var before: Variant = node.get(property);
	_nodes.begin("Set %s of %s" % [property, node.name]);
	_undo.add_do_property(node, property, made["data"]);
	_undo.add_undo_property(node, property, before);
	_undo.commit_action();

	if (node.get(property) != made["data"]):
		_nodes.undo_last({});

		return Tool.fail("'%s' does not take a %s." % [property, arguments["type"]]);

	return Tool.ok({"type": arguments["type"]});


func _change_current(node: Node, property: String, values: Dictionary) -> Dictionary:
	var resource := node.get(property) as Resource;

	if (resource == null):
		return Tool.fail("'%s' holds no resource. Give a type to create one." % property);

	# Resources inside the scene have "::" in their path. The others are files that more scenes may use.
	if (resource.resource_path != "" and not resource.resource_path.contains("::")):
		return Tool.fail("%s is a file, maybe shared. Create a new one with type instead." % resource.resource_path);

	var converted := Values.convert_all(resource, values);

	if (not converted["ok"]):
		return converted;

	_nodes.begin("Change %s of %s" % [property, node.name]);

	for name: String in converted["data"]:
		_undo.add_do_property(resource, name, converted["data"][name]);
		_undo.add_undo_property(resource, name, resource.get(name));

	_undo.commit_action();

	return Tool.ok({"type": resource.get_class(), "changed": values.keys()});


func _create(type: String, values: Dictionary) -> Dictionary:
	if (not ClassDB.is_parent_class(type, "Resource") or not ClassDB.can_instantiate(type)):
		return Tool.fail("'%s' is not a resource class that can be created." % type);

	var resource: Resource = ClassDB.instantiate(type);

	if (values.is_empty()):
		return Tool.ok(resource);

	var converted := Values.convert_all(resource, values);

	if (not converted["ok"]):
		return converted;

	for name: String in converted["data"]:
		resource.set(name, converted["data"][name]);

	return Tool.ok(resource);


func _save_resource(arguments: Dictionary) -> Dictionary:
	var path: String = arguments["path"];
	var problem := Values.path_problem(path, RESOURCE_TYPES);

	if (problem != ""):
		return Tool.fail(problem);

	if (FileAccess.file_exists(path)):
		return Tool.fail("%s already exists." % path);

	var made := _create(arguments["type"], arguments.get("values", {}));

	if (not made["ok"]):
		return made;

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()));
	var error := ResourceSaver.save(made["data"], path);

	if (error != OK):
		return Tool.fail("Could not save %s: %s." % [path, error_string(error)]);

	EditorInterface.get_resource_filesystem().update_file(path);

	return Tool.ok("Saved %s." % path);
