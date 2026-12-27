@tool
extends RefCounted;
## Lets an agent show text in the Live tab. MCP does not carry its questions or reasoning by itself.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const Activity := preload("../core/activity.gd");

var _activity: Activity;


func _init(activity: Activity) -> void:
	_activity = activity;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Live view", "note", _note);
	tool.description = "Show the user a text in the dock: what you are about to do and why, or a question.";
	tool.godot_api = "None";
	tool.require("text", "string");
	tool.allow("kind", "string", "Default reasoning.", ["reasoning", "question"]);

	registry.add_gap("Live view", "MCP does not send your prompts or the agent's reasoning, only what it passes to note.");
	registry.add_gap("Live view", "Questions cannot be answered in the dock. Answer in the agent's own chat.");


func _note(arguments: Dictionary) -> Dictionary:
	var title := "Question" if (arguments.get("kind") == "question") else "Note";
	var entry := _activity.begin("", title, {});
	_activity.finish(entry, "note", arguments["text"]);

	return Tool.ok("Shown.");
