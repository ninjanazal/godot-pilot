@tool
extends RefCounted;
## Counts how much of the engine the engine tools can reach. Everything comes from ClassDB in this editor,
## so the number follows the Godot version. Reachable means there is a way in, not that each one was tried.

const EngineAccess := preload("engine_access.gd");

const NOT_PROPERTIES := PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY;
## The first match wins. Everything else is AREA_REST.
const AREAS := {
	"Node2D": "2D nodes",
	"Node3D": "3D nodes",
	"Control": "UI controls",
	"Node": "Other nodes",
	"Resource": "Resources",
};
const AREA_EDITOR := "Editor";
const AREA_REST := "Servers, input, files and the rest";


class Area:
	extends RefCounted;
	var total := 0;
	var reached := 0;
	## What is out of reach, and why.
	var missing: Array[String] = [];


var total := 0;
var reached := 0;
## "methods", "properties", "signals" and "script callbacks" -> how many of them are reached.
var kinds: Dictionary[String, int] = {"methods": 0, "properties": 0, "signals": 0, "script callbacks": 0};
var areas: Dictionary[String, Area] = {};

var _methods: Dictionary[String, Array] = {};
var _properties: Dictionary[String, Array] = {};
## Classes an agent can get an object of.
var _obtainable: Dictionary[String, bool] = {};


## root is the top of the editor's node tree. Its panels have no other way in, but agents can walk to them.
func _init(root: Node) -> void:
	for type in ClassDB.get_class_list():
		_methods[type] = ClassDB.class_get_method_list(type, true);
		_properties[type] = ClassDB.class_get_property_list(type, true).filter(
			func(property: Dictionary) -> bool: return not property["usage"] & NOT_PROPERTIES);

	_find_obtainable(_types_below(root));

	for type in _methods:
		_count(type);

	for area: Area in areas.values():
		total += area.total;
		reached += area.reached;


## Rounded down, so it never promises more than was counted.
func percent() -> float:
	return floorf(1000.0 * reached / total) / 10.0;


func _types_below(root: Node) -> Array[String]:
	var types: Dictionary[String, bool] = {};
	var nodes: Array[Node] = [root];

	while (not nodes.is_empty()):
		var node: Node = nodes.pop_back();
		types[node.get_class()] = true;
		nodes.append_array(node.get_children(true));

	return types.keys();


## An object is in the tree, can be created, is a singleton, or is handed out by something already obtainable.
func _find_obtainable(waiting: Array[String]) -> void:
	for type in _methods:
		if (Engine.has_singleton(type) or ClassDB.can_instantiate(type)):
			waiting.append(type);

		for method: Dictionary in _methods[type]:
			if (method["flags"] & METHOD_FLAG_STATIC):
				waiting.append(method["return"]["class_name"]);

	while (not waiting.is_empty()):
		var type: String = waiting.pop_back();

		if (_obtainable.has(type) or not _methods.has(type) or type in EngineAccess.EXCLUDED):
			continue;

		_obtainable[type] = true;
		waiting.append(ClassDB.get_parent_class(type));

		for method: Dictionary in _methods[type]:
			if (not method["flags"] & METHOD_FLAG_VIRTUAL):
				waiting.append(method["return"]["class_name"]);

		for property: Dictionary in _properties[type]:
			waiting.append_array(Array(str(property["class_name"]).split(",", false)));


func _count(type: String) -> void:
	var area := _area(type);
	var signals := ClassDB.class_get_signal_list(type, true);
	var out_of_reach := 0;

	for method: Dictionary in _methods[type]:
		var is_static: bool = method["flags"] & METHOD_FLAG_STATIC;

		if (not _obtainable.has(type) and (not is_static or type in EngineAccess.EXCLUDED)):
			out_of_reach += 1;
		elif (_uses_pointer(method)):
			area.total += 1;
			area.missing.append("%s.%s needs a raw memory pointer" % [type, method["name"]]);
		else:
			_reach(area, "script callbacks" if (method["flags"] & METHOD_FLAG_VIRTUAL) else "methods", 1);

	if (_obtainable.has(type)):
		_reach(area, "properties", _properties[type].size());
		_reach(area, "signals", signals.size());
	else:
		out_of_reach += _properties[type].size() + signals.size();

	if (out_of_reach > 0):
		area.total += out_of_reach;
		var reason := "C# is left out on purpose" if (type in EngineAccess.EXCLUDED) else "no known way to get one";
		area.missing.append("%s (%d members): %s" % [type, out_of_reach, reason]);


func _reach(area: Area, kind: String, count: int) -> void:
	area.total += count;
	area.reached += count;
	kinds[kind] += count;


func _area(type: String) -> Area:
	var name := AREA_REST;

	if (ClassDB.class_get_api_type(type) in [ClassDB.API_EDITOR, ClassDB.API_EDITOR_EXTENSION]):
		name = AREA_EDITOR;
	else:
		for parent: String in AREAS:
			if (ClassDB.is_parent_class(type, parent)):
				name = AREAS[parent];
				break;

	return areas.get_or_add(name, Area.new());


func _uses_pointer(method: Dictionary) -> bool:
	return (method["args"] + [method["return"]]).any(
		func(value: Dictionary) -> bool: return value["hint"] == PROPERTY_HINT_INT_IS_POINTER);
