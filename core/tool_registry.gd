@tool
extends RefCounted;
## Every tool and every known gap or limit, in the order they were added.

const Tool := preload("tool.gd");

var tools: Dictionary[String, Tool] = {};
var gaps: Array[Dictionary] = [];


## Returns the new tool, so the caller can describe it.
func add(area: String, name: String, handler: Callable) -> Tool:
	var tool := Tool.new();
	tool.area = area;
	tool.name = name;
	tool.handler = handler;
	tools[name] = tool;

	return tool;


func add_gap(area: String, text: String) -> void:
	gaps.append({"area": area, "text": text, "fixed": false});


## Something Godot or MCP does not allow, so no tool can add it.
func add_limit(area: String, text: String) -> void:
	gaps.append({"area": area, "text": text, "fixed": true});


func to_mcp() -> Array:
	return tools.values().map(func(tool: Tool) -> Dictionary: return tool.to_mcp());
