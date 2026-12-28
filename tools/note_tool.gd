@tool
extends RefCounted;
## Lets an agent show text in the Live tab. MCP does not carry its questions or reasoning by itself.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");

var _activity: Activity;
var _gate: PermissionGate;


func _init(activity: Activity, gate: PermissionGate) -> void:
	_activity = activity;
	_gate = gate;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Live view", "note", _note);
	tool.description = "Show the user a text in the Godot Pilot window: what you are about to do and why. Use ask_user for questions.";
	tool.godot_api = "None";
	tool.require("text", "string", "What the user should see.");

	tool = registry.add("Live view", "ask_user", _ask);
	tool.description = "Ask the user a question in the Godot Pilot window and wait up to 50 seconds for the answer.";
	tool.godot_api = "None";
	tool.read_only = true;
	tool.require("question", "string", "Short, and clear without other context.");

	registry.add_limit("Live view", "MCP does not send your prompts or the agent's reasoning, only what it passes to note.");


func _note(arguments: Dictionary) -> Dictionary:
	var entry := _activity.begin("", "Note", {});
	_activity.finish(entry, "note", arguments["text"]);

	return Tool.ok("Shown.");


func _ask(arguments: Dictionary, context: RefCounted) -> Dictionary:
	var entry := await _gate.ask_question(arguments["question"], context);

	if (entry == null):
		return Tool.fail("The user did not answer in the Godot Pilot window. Ask in your own chat if it matters.");

	return Tool.ok({"answer": entry.answer});
