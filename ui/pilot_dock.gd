@tool
extends EditorDock;
## The dock. It starts beside the Scene tab and can be moved anywhere.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const LiveTab := preload("live_tab.gd");
const CoverageTab := preload("coverage_tab.gd");
const AgentsTab := preload("agents_tab.gd");
const Look := preload("look.gd");

const MINIMUM_HEIGHT := 240.0;
const TAB_ICONS: Array[StringName] = [&"Notification", &"Object", &"Signals"];

var tabs := TabContainer.new();
var live := LiveTab.new();
var coverage := CoverageTab.new();
var agents := AgentsTab.new();

var _editor_theme: Theme;


func _init() -> void:
	name = "GodotPilot";
	title = "Pilot";
	layout_key = "godot_pilot";
	default_slot = DOCK_SLOT_LEFT_UR;
	available_layouts = DOCK_LAYOUT_ALL | DOCK_LAYOUT_MAIN_SCREEN;
	live.name = "Live";
	coverage.name = "Coverage";
	agents.name = "Agents";
	# The bottom panel opens only as high as its content asks for.
	tabs.custom_minimum_size.y = MINIMUM_HEIGHT * EditorInterface.get_editor_scale();
	tabs.theme_type_variation = Look.TABS;
	add_child(tabs);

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


## A waiting agent must be noticed even when another dock tab is in front.
func _on_pending_changed(gate: PermissionGate) -> void:
	title = "Pilot (%d)" % gate.pending.size() if (not gate.pending.is_empty()) else "Pilot";

	if (not gate.pending.is_empty()):
		tabs.current_tab = 0;
		make_visible();
