@tool
extends EditorPlugin;

const Activity := preload("core/activity.gd");
const DebuggerBridge := preload("core/debugger_bridge.gd");
const LogBuffer := preload("core/log_buffer.gd");
const PermissionGate := preload("core/permission_gate.gd");
const Settings := preload("core/settings.gd");
const ToolRegistry := preload("core/tool_registry.gd");
const ToolRunner := preload("core/tool_runner.gd");
const HttpServer := preload("server/http_server.gd");
const McpProtocol := preload("server/mcp_protocol.gd");
const CodeTools := preload("tools/code_tools.gd");
const DebugTools := preload("tools/debug_tools.gd");
const EngineTools := preload("tools/engine_tools.gd");
const GameTools := preload("tools/game_tools.gd");
const LinkTools := preload("tools/link_tools.gd");
const NodeTools := preload("tools/node_tools.gd");
const NoteTool := preload("tools/note_tool.gd");
const RunTools := preload("tools/run_tools.gd");
const SceneTools := preload("tools/scene_tools.gd");
const PilotButton := preload("ui/pilot_button.gd");
const PilotWindow := preload("ui/pilot_window.gd");

const AUTOLOAD := "GodotPilotRuntime";

var _bridge: DebuggerBridge;
var _button: PilotButton;
var _editor_log: LogBuffer;
var _gate: PermissionGate;
var _protocol: McpProtocol;
var _server: HttpServer;
var _tool_sets: Array[RefCounted] = [];
var _window: PilotWindow;


func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, "runtime/pilot_runtime.gd");
	_move_autoload_first();


## Autoloads start in this order, and only what comes later can be logged.
func _move_autoload_first() -> void:
	var first := ProjectSettings.get_order("autoload/" + AUTOLOAD);

	for property in ProjectSettings.get_property_list():
		if (property["name"].begins_with("autoload/")):
			first = mini(first, ProjectSettings.get_order(property["name"]));

	ProjectSettings.set_order("autoload/" + AUTOLOAD, first - 1);
	ProjectSettings.save();


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD);


func _enter_tree() -> void:
	_editor_log = LogBuffer.new();
	OS.add_logger(_editor_log);
	_bridge = DebuggerBridge.new();
	add_debugger_plugin(_bridge);
	EditorInterface.get_script_editor().editor_script_changed.connect(_on_script_changed);

	var activity := Activity.new();
	var registry := ToolRegistry.new();
	_gate = PermissionGate.new();
	var nodes := NodeTools.new(get_undo_redo());
	_tool_sets = [
		SceneTools.new(),
		nodes,
		LinkTools.new(nodes, get_undo_redo()),
		RunTools.new(_bridge, _editor_log),
		GameTools.new(_bridge),
		CodeTools.new(_bridge, _editor_log),
		DebugTools.new(_bridge),
		EngineTools.new(_bridge, _editor_log),
		NoteTool.new(activity, _gate),
	];

	for tool_set in _tool_sets:
		tool_set.register(registry);

	_gate.always_allow = Settings.load_always_allow();
	_gate.always_allow_changed.connect(
		func() -> void: Settings.save_always_allow(_gate.always_allow.keys()));

	_protocol = McpProtocol.new(registry, ToolRunner.new(registry, _gate, activity), activity);
	_protocol.server_info["version"] = get_plugin_version();
	_server = HttpServer.new();
	_server.protocol = _protocol;
	add_child(_server);

	_window = PilotWindow.new();
	_window.setup(activity, _gate, registry);
	_window.agents.restart_requested.connect(_start_server);
	_window.agents.new_token_requested.connect(_replace_token);
	_add_button(activity);

	if (Settings.should_serve()):
		Settings.prepare();
		_start_server();


func _add_button(activity: Activity) -> void:
	_button = PilotButton.new();
	_button.setup(activity, _gate);
	_button.pressed.connect(_window.open);
	_button.add_child(_window);
	add_control_to_container(CONTAINER_TOOLBAR, _button);


func _exit_tree() -> void:
	_gate.deny_all("Godot Pilot was turned off.");
	_server.stop();
	_server.queue_free();
	remove_control_from_container(CONTAINER_TOOLBAR, _button);
	_button.queue_free();
	remove_debugger_plugin(_bridge);
	EditorInterface.get_script_editor().editor_script_changed.disconnect(_on_script_changed);
	OS.remove_logger(_editor_log);
	_tool_sets.clear();


## The editor hands these to the game when it starts, so even the first lines can stop.
func _get_breakpoints() -> PackedStringArray:
	return _bridge.breakpoints() if (_bridge != null) else PackedStringArray();


func _process(_delta: float) -> void:
	_gate.tick();
	_bridge.tick();


func _on_script_changed(_script: Script) -> void:
	_bridge.hand_over_breakpoints();


func _start_server() -> void:
	var port := Settings.port();
	_protocol.token = Settings.token();
	var error := _server.start(port);
	_window.agents.show_server(port, _protocol.token, error);
	_button.show_server(error);


func _replace_token() -> void:
	Settings.new_token();
	_start_server();
