@tool
extends BoxContainer;
## How much of the engine agents can reach, what every tool does, and what is still missing.

const EngineCoverage := preload("../core/engine_coverage.gd");
const Tool := preload("../core/tool.gd");
const ToolExamples := preload("../core/tool_examples.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const Adaptive := preload("adaptive.gd");
const Look := preload("look.gd");

const EXPLANATION := (
	"Agents have a way to reach %s of the %s methods, properties, signals and script callbacks in this Godot. "
	+ "Not each one was tested."
);
const ALLOW_ALL_WARNING := (
	"Agents will write files and run code without asking you. "
	+ "That lets them do anything you can do on this computer."
);

var tree := Tree.new();
## Counted when the tab is first shown, because it takes a moment.
var report: EngineCoverage;

var _registry: ToolRegistry;
var _gate: PermissionGate;
var _percent := Look.label("", Look.FIGURE);
var _bar := Look.bar();
var _explanation := Look.label("", Look.MUTED);
var _filter := LineEdit.new();
var _ask_all := Look.button("Ask for all", _set_all.bind(false));
var _allow_all := Look.button("Allow all", _confirm_allow_all);
var _confirmation := ConfirmationDialog.new();


func _init() -> void:
	var summary := VBoxContainer.new();
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	add_child(summary);
	var card := Look.add_card(summary);
	card.add_child(_percent);
	card.add_child(Look.label("of the engine is within reach", Look.TITLE));
	card.add_child(_bar);
	card.add_child(_explanation);

	var list := VBoxContainer.new();
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	list.size_flags_stretch_ratio = 3.0;
	add_child(list);
	_filter.placeholder_text = "Filter tools";
	_filter.clear_button_enabled = true;
	_filter.text_changed.connect(func(_text: String) -> void: _apply_filter());
	Look.follow_theme(_filter, func() -> void: _filter.right_icon = Look.icon(&"Search"));
	list.add_child(_filter);
	_add_all_buttons(list);
	_set_up_tree();
	list.add_child(tree);
	visibility_changed.connect(_on_visibility_changed);
	resized.connect(_adapt);
	_adapt();


func _add_all_buttons(parent: Control) -> void:
	var buttons := HFlowContainer.new();
	parent.add_child(buttons);
	_ask_all.tooltip_text = "Tick Ask first for every tool that has the box.";
	_allow_all.tooltip_text = "Untick Ask first for every tool.";
	buttons.add_child(_ask_all);
	buttons.add_child(_allow_all);
	_confirmation.title = "Allow all tools?";
	_confirmation.dialog_text = ALLOW_ALL_WARNING;
	_confirmation.dialog_autowrap = true;
	_confirmation.ok_button_text = "Allow all";
	_confirmation.confirmed.connect(_set_all.bind(true));
	add_child(_confirmation);


func _confirm_allow_all() -> void:
	_confirmation.popup_centered(Vector2i(Look.scaled(420), 0));


func _set_all(allowed: bool) -> void:
	_gate.set_all_always_allow(_list_risky_tools(), allowed);


func _list_risky_tools() -> Array[String]:
	var names: Array[String] = [];

	for tool: Tool in _registry.tools.values():
		if (tool.risk == Tool.Risk.ASK):
			names.append(tool.name);

	return names;


## A button that would change nothing is off, which also shows the current state.
func _refresh_all_buttons() -> void:
	var is_allowed := func(name: String) -> bool: return _gate.always_allow.get(name, false);
	var names := _list_risky_tools();
	_ask_all.disabled = not names.any(is_allowed);
	_allow_all.disabled = names.all(is_allowed);


func _set_up_tree() -> void:
	tree.columns = 2;
	tree.hide_root = true;
	tree.column_titles_visible = true;
	tree.set_column_title(0, "What agents can do");
	tree.set_column_title(1, "Ask first");
	tree.set_column_title_tooltip_text(1, "Ticked tools wait for you in Live. Tools without a box run at once.");
	tree.set_column_title_alignment(0, HORIZONTAL_ALIGNMENT_LEFT);
	tree.set_column_expand(1, false);
	tree.set_column_custom_minimum_width(1, Look.scaled(76));
	tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	tree.item_edited.connect(_on_edited);
	tree.theme_changed.connect(_rebuild);


func _adapt() -> void:
	vertical = not Adaptive.is_wide(size);


func setup(registry: ToolRegistry, gate: PermissionGate) -> void:
	_registry = registry;
	_gate = gate;
	gate.always_allow_changed.connect(_refresh_permissions);


func measure() -> void:
	if (report != null):
		return;

	report = EngineCoverage.new(get_tree().root);
	_percent.text = "%.1f%%" % report.percent();
	_bar.value = report.percent();
	_explanation.text = EXPLANATION % [report.reached, report.total];
	_rebuild();


func _on_visibility_changed() -> void:
	if (is_visible_in_tree()):
		measure();


func _rebuild() -> void:
	if (report == null):
		return;

	tree.clear();
	var root := tree.create_item();
	var areas: Dictionary[String, TreeItem] = {};
	_add_engine(root);

	for tool: Tool in _registry.tools.values():
		if (not areas.has(tool.area)):
			areas[tool.area] = _add_heading(root, tool.area);

		_add_tool(areas[tool.area], tool);

	for gap in _registry.gaps:
		if (gap["fixed"]):
			_add_muted(areas[gap["area"]], "Limit: " + gap["text"]);
		else:
			_add_warning(areas[gap["area"]], "Missing: " + gap["text"]);

	_refresh_permissions();
	_apply_filter();


## Changes only the ticks, so that open sections stay open.
func _refresh_permissions() -> void:
	if (tree.get_root() == null):
		return;

	_refresh_all_buttons();

	for area in tree.get_root().get_children():
		for item in area.get_children():
			if (item.get_cell_mode(1) == TreeItem.CELL_MODE_CHECK):
				item.set_checked(1, not _gate.always_allow.get(item.get_metadata(0), false));


## Shows the tools whose name or description has the text, and only the areas that still have one.
func _apply_filter() -> void:
	if (tree.get_root() == null):
		return;

	var wanted := _filter.text.strip_edges().to_lower();

	for area in tree.get_root().get_children():
		var found := wanted == "";

		for item in area.get_children():
			var is_tool := item.get_metadata(0) is String;
			var text := item.get_text(0) + " " + item.get_first_child().get_text(0) if (is_tool) else "";
			item.visible = wanted == "" or text.to_lower().contains(wanted);
			found = found or item.visible;

		area.visible = found;


func _add_tool(parent: TreeItem, tool: Tool) -> void:
	var item := _add_text(parent, tool.name);
	item.set_metadata(0, tool.name);

	if (tool.risk == Tool.Risk.ASK):
		item.set_cell_mode(1, TreeItem.CELL_MODE_CHECK);
		item.set_editable(1, true);
		item.set_tooltip_text(1, "Ticked: waits for you in Live.\nNot ticked: always allowed in this project.");

	var example := ToolExamples.describe(tool.name);
	item.set_tooltip_text(0, example);
	_add_muted(item, tool.description).set_tooltip_text(0, example);
	var details := _add_muted(item, "Details");
	details.collapsed = true;

	for argument: String in tool.properties:
		var note := "" if (argument in tool.required) else " (optional)";
		_add_muted(details, "%s%s: %s" % [argument, note, tool.properties[argument].get("description", "")]);

	_add_muted(details, "Uses: " + tool.godot_api);


func _add_engine(root: TreeItem) -> void:
	var engine := _add_heading(root, "Engine by area");
	engine.collapsed = true;

	for kind in report.kinds:
		_add_text(engine, "%d %s reached" % [report.kinds[kind], kind]);

	for name in report.areas:
		var area := report.areas[name];
		var item := _add_text(engine, "%s: %d of %d" % [name, area.reached, area.total]);
		item.collapsed = true;

		for missing in area.missing:
			_add_warning(item, missing);


func _add_text(parent: TreeItem, text: String) -> TreeItem:
	var item := tree.create_item(parent);
	item.set_text(0, text);
	item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART);

	return item;


func _add_heading(parent: TreeItem, text: String) -> TreeItem:
	var item := _add_text(parent, text);
	item.set_custom_font(0, EditorInterface.get_editor_theme().get_font(&"bold", &"EditorFonts"));

	return item;


func _add_muted(parent: TreeItem, text: String) -> TreeItem:
	var item := _add_text(parent, text);
	item.set_custom_color(0, Look.muted_color());

	return item;


func _add_warning(parent: TreeItem, text: String) -> void:
	var item := _add_text(parent, text);
	item.set_custom_color(0, Look.color(&"warning_color"));


func _on_edited() -> void:
	var item := tree.get_edited();
	_gate.set_always_allow(item.get_metadata(0), not item.is_checked(1));
