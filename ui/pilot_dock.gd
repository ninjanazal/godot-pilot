@tool
extends EditorDock;
## The dock beside the Scene tab.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const LiveTab := preload("live_tab.gd");
const CoverageTab := preload("coverage_tab.gd");
const AgentsTab := preload("agents_tab.gd");

var tabs := TabContainer.new();
var live := LiveTab.new();
var coverage := CoverageTab.new();
var agents := AgentsTab.new();


func _init() -> void:
	name = "GodotPilot";
	title = "Pilot";
	layout_key = "godot_pilot";
	default_slot = DOCK_SLOT_LEFT_UR;
	live.name = "Live";
	coverage.name = "Coverage";
	agents.name = "Agents";
	add_child(tabs);

	for tab: Control in [live, coverage, agents]:
		tabs.add_child(tab);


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
