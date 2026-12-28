@tool
extends Window;
## The interface. It opens from the button in the editor's title bar and stays open until the user closes it.
## Not a popup, because those close as soon as another window, such as the running game, takes the focus.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const LiveTab := preload("live_tab.gd");
const CoverageTab := preload("coverage_tab.gd");
const AgentsTab := preload("agents_tab.gd");
const Look := preload("look.gd");

## Taller than wide, so that the tabs show one column.
const DEFAULT_SIZE := Vector2(480, 800);
const SMALLEST_SIZE := Vector2(320, 360);
## The part of the editor it may cover when it first opens.
const MAX_SHARE := 0.9;
const TAB_ICONS: Array[StringName] = [&"Notification", &"Object", &"Signals"];

var tabs := TabContainer.new();
var live := LiveTab.new();
var coverage := CoverageTab.new();
var agents := AgentsTab.new();

var _editor_theme: Theme;
var _was_opened := false;


func _init() -> void:
	name = "GodotPilot";
	title = "Godot Pilot";
	visible = false;
	# Keeps it above the editor.
	transient = true;
	close_requested.connect(hide);
	window_input.connect(_on_window_input);
	live.name = "Live";
	coverage.name = "Coverage";
	agents.name = "Agents";
	tabs.theme_type_variation = Look.TABS;
	var background := PanelContainer.new();
	background.theme_type_variation = Look.BACKGROUND;
	background.set_anchors_preset(Control.PRESET_FULL_RECT);
	background.add_child(tabs);
	add_child(background);

	for tab: Control in [live, coverage, agents]:
		tabs.add_child(tab);

	_follow_editor_theme();


func _notification(what: int) -> void:
	if (what == NOTIFICATION_THEME_CHANGED and is_instance_valid(tabs)):
		_follow_editor_theme();


## Setting a theme announces a theme change too, so act only when the editor made a new one.
func _follow_editor_theme() -> void:
	var editor_theme := EditorInterface.get_editor_theme();

	if (editor_theme == _editor_theme):
		return;

	_editor_theme = editor_theme;
	theme = Look.build_theme();

	for i in tabs.get_tab_count():
		tabs.set_tab_icon(i, Look.icon(TAB_ICONS[i]));


func setup(activity: Activity, gate: PermissionGate, registry: ToolRegistry) -> void:
	live.setup(activity, gate);
	coverage.setup(registry, gate);
	agents.setup(activity);
	gate.pending_changed.connect(_on_pending_changed.bind(gate));


## In the middle of the editor the first time. After that it keeps the place and size the user gave it.
func open() -> void:
	if (visible):
		grab_focus();
	elif (_was_opened):
		show();
	else:
		_was_opened = true;
		var editor_scale := EditorInterface.get_editor_scale();
		var space := Vector2(EditorInterface.get_base_control().get_window().size) * MAX_SHARE;
		min_size = SMALLEST_SIZE * editor_scale;
		popup_centered((DEFAULT_SIZE * editor_scale).min(space));


func _on_window_input(event: InputEvent) -> void:
	if (event.is_action_pressed(&"ui_cancel")):
		hide();


## Whoever opens it now wants to see what is waiting.
func _on_pending_changed(gate: PermissionGate) -> void:
	if (not gate.pending.is_empty()):
		tabs.current_tab = 0;
