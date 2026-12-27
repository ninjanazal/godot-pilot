@tool
extends VBoxContainer;
## What agents can do here, which Godot API each tool uses, and what is still missing.

const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const PermissionGate := preload("../core/permission_gate.gd");

var tree := Tree.new();

var _registry: ToolRegistry;
var _gate: PermissionGate;
var _details := Label.new();


func _init() -> void:
	tree.columns = 2;
	tree.hide_root = true;
	tree.column_titles_visible = true;
	tree.set_column_title(0, "Tool");
	tree.set_column_title(1, "Always allow");
	tree.set_column_title_alignment(0, HORIZONTAL_ALIGNMENT_LEFT);
	tree.set_column_expand(1, false);
	tree.set_column_custom_minimum_width(1, 110);
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	tree.item_selected.connect(_show_details);
	tree.item_edited.connect(_on_edited);
	add_child(tree);
	_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART;
	_details.custom_minimum_size.y = 110;
	_details.text = "Tools with a checkbox wait for you in the Live tab, unless you tick it.";
	add_child(_details);


func setup(registry: ToolRegistry, gate: PermissionGate) -> void:
	_registry = registry;
	_gate = gate;
	gate.always_allow_changed.connect(_rebuild);
	_rebuild();


func _rebuild() -> void:
	tree.clear();
	var root := tree.create_item();
	var areas: Dictionary[String, TreeItem] = {};

	for tool: Tool in _registry.tools.values():
		if (not areas.has(tool.area)):
			areas[tool.area] = tree.create_item(root);
			areas[tool.area].set_text(0, tool.area);

		var item := tree.create_item(areas[tool.area]);
		item.set_metadata(0, tool.name);
		item.set_text(0, tool.name);

		if (tool.risk == Tool.Risk.ASK):
			item.set_cell_mode(1, TreeItem.CELL_MODE_CHECK);
			item.set_editable(1, true);
			item.set_checked(1, _gate.always_allow.get(tool.name, false));

	for gap in _registry.gaps:
		var item := tree.create_item(areas[gap["area"]]);
		item.set_text(0, "Missing: " + gap["text"]);
		item.set_tooltip_text(0, gap["text"]);
		item.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART);
		item.set_custom_color(0, EditorInterface.get_editor_theme().get_color(&"warning_color", &"Editor"));


func _show_details() -> void:
	var item := tree.get_selected();

	if (not item.get_metadata(0) is String):
		_details.text = item.get_text(0);

		return;

	var tool: Tool = _registry.tools[item.get_metadata(0)];
	var names := ", ".join(tool.properties.keys());

	_details.text = "%s\nUses: %s\nArguments: %s" % [
		tool.description,
		tool.godot_api,
		names if (names != "") else "none",
	];


func _on_edited() -> void:
	var item := tree.get_edited();

	# The tree cannot be rebuilt while it is handling the click.
	_gate.set_always_allow.call_deferred(item.get_metadata(0), item.is_checked(1));
