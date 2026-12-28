@tool
extends RefCounted;
## One tool an agent can call. The MCP tool list and the Coverage tab are both built from these.

enum Risk {
	FREE, ## Runs at once: reads, undoable scene edits, play and stop.
	ASK, ## Waits for Allow or Deny in the window.
};

const TYPE_CHECKS := {
	"string": [TYPE_STRING],
	"integer": [TYPE_INT],
	"number": [TYPE_INT, TYPE_FLOAT],
	"boolean": [TYPE_BOOL],
	"array": [TYPE_ARRAY],
	"object": [TYPE_DICTIONARY],
};

var name: String;
var area: String;
var description: String;
var godot_api: String;
var risk: Risk = Risk.FREE;
var read_only := false;
var properties: Dictionary = {};
var required: Array = [];
## Takes the arguments, and the caller's context if it has a second parameter.
## Returns ok() or fail(). It may await.
var handler: Callable;


static func ok(data: Variant) -> Dictionary:
	return {"ok": true, "data": data};


## A PNG the agent gets to see.
static func ok_image(png: PackedByteArray) -> Dictionary:
	return {"ok": true, "data": "Image, %d KB." % (png.size() / 1024), "image": png};


static func fail(message: String) -> Dictionary:
	return {"ok": false, "error": message};


func require(argument: String, type: String, help := "") -> void:
	allow(argument, type, help);
	required.append(argument);


## Adds an optional argument.
func allow(argument: String, type: String, help := "", choices: Array[String] = []) -> void:
	# "any" takes every JSON value, which a schema says by leaving the type out.
	var rule := {"type": type} if (type != "any") else {};

	if (help != ""):
		rule["description"] = help;

	if (not choices.is_empty()):
		rule["enum"] = choices;

	if (type == "array"):
		rule["items"] = {"type": "string"};

	properties[argument] = rule;


func input_schema() -> Dictionary:
	var schema := {"type": "object", "properties": properties, "additionalProperties": false};

	if (not required.is_empty()):
		schema["required"] = required;

	return schema;


func to_mcp() -> Dictionary:
	return {
		"name": name,
		"description": description,
		"inputSchema": input_schema(),
		"annotations": {"readOnlyHint": read_only, "destructiveHint": risk == Risk.ASK},
	};


## Returns an empty string when the arguments fit the schema.
func check_arguments(arguments: Dictionary) -> String:
	for key: String in required:
		if (not arguments.has(key)):
			return "Missing argument '%s'." % key;

	for key: Variant in arguments:
		if (not properties.has(key)):
			return "Unknown argument '%s'. Expected: %s." % [key, ", ".join(properties.keys())];

		var rule: Dictionary = properties[key];

		if (rule.has("type") and typeof(arguments[key]) not in TYPE_CHECKS[rule["type"]]):
			return "Argument '%s' must be of type %s." % [key, rule["type"]];

		if (rule.has("enum") and arguments[key] not in rule["enum"]):
			return "Argument '%s' must be one of: %s." % [key, ", ".join(rule["enum"])];

	return "";
