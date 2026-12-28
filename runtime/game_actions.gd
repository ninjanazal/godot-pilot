extends RefCounted;
## What agents can do in the running game without knowing the engine by heart.

const Tool := preload("../core/tool.gd");

const BUTTONS := {
	"left": MOUSE_BUTTON_LEFT,
	"right": MOUSE_BUTTON_RIGHT,
	"middle": MOUSE_BUTTON_MIDDLE,
	"wheel_up": MOUSE_BUTTON_WHEEL_UP,
	"wheel_down": MOUSE_BUTTON_WHEEL_DOWN,
};

var _tree: SceneTree;


func _init(tree: SceneTree) -> void:
	_tree = tree;


func describe_tree(request: Dictionary) -> Dictionary:
	var node := _tree.root.get_node_or_null(request["node"]);

	if (node == null):
		return Tool.fail("No node at '%s'. Paths start below /root." % request["node"]);

	return Tool.ok(_describe(node, request["depth"]));


func _describe(node: Node, depth: int) -> Dictionary:
	var info := {"path": str(_tree.root.get_path_to(node)), "type": node.get_class()};

	if (node.get_script() != null):
		info["script"] = node.get_script().resource_path;

	if (node is CanvasItem or node is Node3D):
		info["visible"] = node.is_visible_in_tree();

	if (node.get_child_count() == 0):
		return info;

	if (depth <= 0):
		info["hidden_children"] = node.get_child_count();
	else:
		info["children"] = node.get_children().map(_describe.bind(depth - 1));

	return info;


func screenshot(request: Dictionary) -> Dictionary:
	if (DisplayServer.get_name() == "headless"):
		return Tool.fail("The game runs without a window, so there is nothing to see.");

	await RenderingServer.frame_post_draw;
	var image := _tree.root.get_texture().get_image();
	var width: int = request["max_width"];

	if (image.get_width() > width):
		image.resize(width, maxi(1, roundi(image.get_height() * float(width) / image.get_width())));

	return Tool.ok(image.save_png_to_buffer());


## Presses, holds and releases.
func send_input(request: Dictionary) -> Dictionary:
	var made := _create_event(request);

	if (not made["ok"]):
		return made;

	var event: InputEvent = made["data"];
	Input.parse_input_event(event);

	if (event is not InputEventMouseMotion):
		await _tree.create_timer(request["hold_msec"] / 1000.0, true, false, true).timeout;
		var release := event.duplicate();
		release.pressed = false;
		Input.parse_input_event(release);

	# The game sees the event in its next frame.
	await _tree.process_frame;

	return Tool.ok("Sent: %s" % event.as_text());


func _create_event(request: Dictionary) -> Dictionary:
	if (request.has("action")):
		if (not InputMap.has_action(request["action"])):
			return Tool.fail("No input action '%s' in this project." % request["action"]);

		var action := InputEventAction.new();
		action.action = request["action"];
		action.pressed = true;

		return Tool.ok(action);

	if (request.has("key")):
		var code := OS.find_keycode_from_string(request["key"]);

		if (code == KEY_NONE):
			return Tool.fail("Unknown key '%s'. Use names such as Space, A, Escape or Ctrl+S." % request["key"]);

		var key := InputEventKey.new();
		key.keycode = code & KEY_CODE_MASK;
		key.physical_keycode = key.keycode;
		key.ctrl_pressed = code & KEY_MASK_CTRL;
		key.shift_pressed = code & KEY_MASK_SHIFT;
		key.alt_pressed = code & KEY_MASK_ALT;
		key.pressed = true;

		return Tool.ok(key);

	return Tool.ok(_create_mouse_event(request));


func _create_mouse_event(request: Dictionary) -> InputEventMouse:
	var event: InputEventMouse;

	if (request.has("button")):
		event = InputEventMouseButton.new();
		event.button_index = BUTTONS[request["button"]];
		event.pressed = true;
	else:
		event = InputEventMouseMotion.new();

	event.position = Vector2(request["x"], request["y"]);
	event.global_position = event.position;

	return event;
