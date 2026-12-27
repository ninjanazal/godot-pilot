@tool
extends RefCounted;
## Runs one tool call: checks the arguments, asks the user when needed, and records it.

const Tool := preload("tool.gd");
const ToolRegistry := preload("tool_registry.gd");
const PermissionGate := preload("permission_gate.gd");
const Activity := preload("activity.gd");

var registry: ToolRegistry;
var gate: PermissionGate;
var activity: Activity;


func _init(p_registry: ToolRegistry, p_gate: PermissionGate, p_activity: Activity) -> void:
	registry = p_registry;
	gate = p_gate;
	activity = p_activity;


## Returns {"text": String, "is_error": bool}.
func run(tool: Tool, arguments: Dictionary, client: String, context: RefCounted) -> Dictionary:
	var entry := activity.begin(client, tool.name, arguments);
	var problem := tool.check_arguments(arguments);

	if (problem != ""):
		return _finish(entry, "error", problem);

	if (tool.risk == Tool.Risk.ASK):
		activity.set_status(entry, "waiting");
		var refusal: String = await gate.ask(tool.name, arguments, client, context);

		if (refusal != ""):
			return _finish(entry, "denied", refusal);

		activity.set_status(entry, "running");

	var result: Variant = await tool.handler.call(arguments);

	if (result is not Dictionary):
		return _finish(entry, "error", "The tool failed inside Godot Pilot. Read the editor log with logs_read.");

	if (not result["ok"]):
		return _finish(entry, "error", result["error"]);

	var data: Variant = result["data"];

	return _finish(entry, "ok", data if (data is String) else JSON.stringify(data, "  ", false));


func _finish(entry: Activity.Entry, status: String, text: String) -> Dictionary:
	activity.finish(entry, status, text);

	return {"text": text, "is_error": status != "ok"};
