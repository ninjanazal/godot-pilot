@tool
extends RefCounted;
## The rest of the engine: everything in ClassDB, in the editor and in the running game.

const DebuggerBridge := preload("../core/debugger_bridge.gd");
const EngineAccess := preload("../core/engine_access.gd");
const LogBuffer := preload("../core/log_buffer.gd");
const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");

const PLACES: Array[String] = ["editor", "game"];
const ANSWER_MSEC := 3000;
const PLACE_HELP := "Default editor. Handles belong to the place that returned them.";

var _access: EngineAccess;
var _bridge: DebuggerBridge;


func _init(bridge: DebuggerBridge, editor_log: LogBuffer) -> void:
	_bridge = bridge;
	_access = EngineAccess.new(editor_log, EditorInterface.get_edited_scene_root);


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Engine", "engine_search", _search);
	tool.description = "Find classes, methods, properties and signals of the engine by name.";
	tool.godot_api = "ClassDB";
	tool.read_only = true;
	tool.require("query", "string", "Part of a name, e.g. \"screenshot\" or \"Input.parse\".");
	tool.allow("limit", "integer", "Most results to return. Default 50.");

	tool = registry.add("Engine", "engine_describe", _describe);
	tool.description = "List what a class has: methods with their arguments, properties, signals and constants.";
	tool.godot_api = "ClassDB";
	tool.read_only = true;
	tool.require("class", "string", "Class name, e.g. \"AnimationPlayer\".");
	tool.allow("inherited", "boolean", "Include what comes from parent classes.");

	tool = registry.add("Engine", "engine_get", _get_property);
	tool.description = "Read any property of any object, in the editor or in the running game.";
	tool.godot_api = "Object.get";
	tool.read_only = true;
	tool.require("target", "string", EngineAccess.TARGET_HELP);
	tool.require("property", "string", "Property name.");
	tool.allow("where", "string", PLACE_HELP, PLACES);

	tool = registry.add("Engine", "engine_set", _set_property);
	tool.description = (
		"Set any property of any object. Cannot be undone, so prefer node_set for the edited scene. "
		+ "The user must allow it."
	);
	tool.godot_api = "Object.set";
	tool.risk = Tool.Risk.ASK;
	tool.require("target", "string", EngineAccess.TARGET_HELP);
	tool.require("property", "string", "Property name.");
	tool.require("value", "any", EngineAccess.ARGUMENT_HELP);
	tool.allow("where", "string", PLACE_HELP, PLACES);

	tool = registry.add("Engine", "engine_call", _call_method);
	tool.description = (
		"Call any method of any object, in the editor or in the running game: send input, connect signals, take "
		+ "screenshots, use the servers. Create objects with ClassDB.instantiate. The user must allow it."
	);
	tool.godot_api = "Object.callv, ClassDB.class_call_static";
	tool.risk = Tool.Risk.ASK;
	tool.require("target", "string", EngineAccess.TARGET_HELP);
	tool.require("method", "string", "Method name.");
	tool.allow("arguments", "array", "In order. " + EngineAccess.ARGUMENT_HELP);
	tool.properties["arguments"].erase("items");
	tool.allow("where", "string", PLACE_HELP, PLACES);

	tool.allow("wait_for", "object", "Signal to wait for after the call: {\"target\": ..., \"signal\": ...}.");
	tool.allow("timeout", "number", "Seconds to wait for it, at most 40. Default 10.");

	registry.add_limit("Engine", "Scripts cannot pass raw memory pointers. Only GDExtension can use those methods.");


func _search(arguments: Dictionary) -> Dictionary:
	var query: String = arguments["query"].to_lower();
	var limit: int = clampi(arguments.get("limit", 50), 1, 500);
	var found: Array[String] = [];
	var types := ClassDB.get_class_list();
	types.sort();

	for type in types:
		if (type.to_lower().contains(query)):
			found.append(type);

		for member: Dictionary in _members(type, true):
			var name := "%s.%s" % [type, member["name"]];

			# The class alone is already listed, so its members only count for their own name.
			if (member["name"].to_lower().contains(query) or (query.contains(".") and name.to_lower().contains(query))):
				found.append(name);

	return Tool.ok({"found": found.size(), "names": found.slice(0, limit)});


func _members(type: String, own_only: bool) -> Array:
	var properties := ClassDB.class_get_property_list(type, own_only).filter(_is_property);

	return ClassDB.class_get_method_list(type, own_only) + properties + ClassDB.class_get_signal_list(type, own_only);


func _is_property(property: Dictionary) -> bool:
	return not property["usage"] & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY);


func _describe(arguments: Dictionary) -> Dictionary:
	var type: String = arguments["class"];

	if (not ClassDB.class_exists(type)):
		return Tool.fail("No class '%s'. Find it with engine_search." % type);

	var own_only: bool = not arguments.get("inherited", false);
	var constants := {};

	for name in ClassDB.class_get_integer_constant_list(type, own_only):
		constants[name] = ClassDB.class_get_integer_constant(type, name);

	return Tool.ok({
		"class": type,
		"inherits": ClassDB.get_parent_class(type),
		"singleton": Engine.has_singleton(type),
		"can_create": ClassDB.can_instantiate(type),
		"methods": ClassDB.class_get_method_list(type, own_only).map(_describe_method),
		"properties": ClassDB.class_get_property_list(type, own_only).filter(_is_property).map(_describe_property),
		"signals": ClassDB.class_get_signal_list(type, own_only).map(_describe_signal),
		"constants": constants,
	});


func _describe_method(method: Dictionary) -> String:
	var prefix := "";

	if (method["flags"] & METHOD_FLAG_STATIC):
		prefix = "static ";
	elif (method["flags"] & METHOD_FLAG_VIRTUAL):
		prefix = "virtual ";

	return prefix + EngineAccess.describe_method(method);


func _describe_property(property: Dictionary) -> String:
	return "%s: %s" % [property["name"], EngineAccess.describe_type(property)];


func _describe_signal(event: Dictionary) -> String:
	return EngineAccess.describe_method(event).get_slice(" -> ", 0);


func _get_property(arguments: Dictionary) -> Dictionary:
	return await _send(arguments, {"action": "get", "member": arguments["property"]});


func _set_property(arguments: Dictionary) -> Dictionary:
	return await _send(arguments, {
		"action": "set",
		"member": arguments["property"],
		"value": arguments["value"],
	});


func _call_method(arguments: Dictionary) -> Dictionary:
	var request := {
		"action": "call",
		"member": arguments["method"],
		"arguments": arguments.get("arguments", []),
		"timeout_msec": int(clampf(arguments.get("timeout", 10.0), 0.0, 40.0) * 1000),
	};

	if (arguments.has("wait_for")):
		request["wait_for"] = arguments["wait_for"];

	return await _send(arguments, request);


func _send(arguments: Dictionary, request: Dictionary) -> Dictionary:
	request["target"] = arguments["target"];

	if (arguments.get("where", "editor") == "editor"):
		return await _access.run(request);

	return await _bridge.request_game("engine", request, request.get("timeout_msec", 0) + ANSWER_MSEC);
