@tool
extends RefCounted;
## Looking at the running game and playing it.

const DebuggerBridge := preload("../core/debugger_bridge.gd");
const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");

const BUTTONS: Array[String] = ["left", "right", "middle", "wheel_up", "wheel_down"];
const MAX_HOLD_MSEC := 10_000;
const EXTRA_MSEC := 5000;

var _bridge: DebuggerBridge;


func _init(bridge: DebuggerBridge) -> void:
	_bridge = bridge;


func register(registry: ToolRegistry) -> void:
	var tool: Tool;

	tool = registry.add("Game", "game_tree", _tree);
	tool.description = "Read the live node tree of the running game.";
	tool.godot_api = "SceneTree.root, Node.get_children";
	tool.read_only = true;
	tool.allow("node", "string", "Path below /root to start from. Default: everything.");
	tool.allow("depth", "integer", "Levels of children to show. Default 4.");

	tool = registry.add("Game", "game_screenshot", _screenshot);
	tool.description = "See what the running game shows. Returns an image.";
	tool.godot_api = "Viewport.get_texture, Image.save_png_to_buffer";
	tool.read_only = true;
	tool.allow("max_width", "integer", "Wider images are scaled down. Default 1280.");

	tool = registry.add("Game", "game_input", _input);
	tool.description = "Press an input action, a key or a mouse button in the running game, or move the mouse.";
	tool.godot_api = "Input.parse_input_event";
	tool.allow("action", "string", "Input action, e.g. \"ui_accept\". Give one of action, key, or x and y.");
	tool.allow("key", "string", "Key name, e.g. \"Space\" or \"Ctrl+S\".");
	tool.allow("x", "number", "Mouse position in the game window, in pixels.");
	tool.allow("y", "number", "Mouse position in the game window, in pixels.");
	tool.allow("button", "string", "Mouse button to press at x and y. Without it the mouse only moves.", BUTTONS);
	tool.allow("hold_msec", "integer", "Time until release, at most 10000. Default 100.");


func _tree(arguments: Dictionary) -> Dictionary:
	return await _bridge.request_game("tree", {
		"node": arguments.get("node", "."),
		"depth": clampi(arguments.get("depth", 4), 0, 50),
	});


func _screenshot(arguments: Dictionary) -> Dictionary:
	var width: int = clampi(arguments.get("max_width", 1280), 16, 4096);
	var answer := await _bridge.request_game("screenshot", {"max_width": width}, EXTRA_MSEC);

	return Tool.ok_image(answer["data"]) if (answer["ok"]) else answer;


func _input(arguments: Dictionary) -> Dictionary:
	var kinds := int(arguments.has("action")) + int(arguments.has("key")) + int(arguments.has("x"));

	if (kinds != 1 or arguments.has("x") != arguments.has("y") or (arguments.has("button") and not arguments.has("x"))):
		return Tool.fail("Give exactly one of: action, key, or x together with y. A button needs x and y.");

	var request := arguments.duplicate();
	request["hold_msec"] = clampi(arguments.get("hold_msec", 100), 0, MAX_HOLD_MSEC);

	return await _bridge.request_game("input", request, request["hold_msec"] + EXTRA_MSEC);
