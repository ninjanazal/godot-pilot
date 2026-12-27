@tool
extends VBoxContainer;
## Pending approvals on top, then every call, then the details of the selected one.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");

const STATUS_COLORS := {
	"running": &"accent_color", "waiting": &"warning_color", "ok": &"success_color",
	"error": &"error_color", "denied": &"error_color", "note": &"accent_color",
};
const MAX_DETAIL_LENGTH := 20_000;

var _activity: Activity;
var _gate: PermissionGate;
var _approvals := VBoxContainer.new();
var _calls := Tree.new();
var _details := TextEdit.new();
var _items: Dictionary[Activity.Entry, TreeItem] = {};
var _countdowns: Dictionary[PermissionGate.Pending, Label] = {};


func setup(activity: Activity, gate: PermissionGate) -> void:
	_activity = activity;
	_gate = gate;
	activity.entry_added.connect(_on_entry_added);
	activity.entry_changed.connect(_on_entry_changed);
	gate.pending_changed.connect(_rebuild_approvals);


func _init() -> void:
	_approvals.name = "Approvals";
	add_child(_approvals);

	var split := VSplitContainer.new();
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	add_child(split);
	_calls.columns = 3;
	_calls.hide_root = true;
	_calls.column_titles_visible = true;

	for i in 3:
		_calls.set_column_title(i, ["Call", "Status", "ms"][i]);
		_calls.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT);
		_calls.set_column_expand(i, i == 0);

	_calls.set_column_custom_minimum_width(1, 70);
	_calls.set_column_custom_minimum_width(2, 55);
	_calls.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	_calls.size_flags_stretch_ratio = 2.0;
	_calls.item_selected.connect(_show_details);
	_calls.create_item();
	split.add_child(_calls);

	_details.editable = false;
	_details.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY;
	_details.placeholder_text = "Select a call to see its arguments and result.";
	_details.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	split.add_child(_details);

	var clear := Button.new();
	clear.text = "Clear";
	clear.pressed.connect(_clear);
	add_child(clear);


func _process(_delta: float) -> void:
	for pending in _countdowns:
		var seconds := maxi(0, ceili((pending.deadline_msec - Time.get_ticks_msec()) / 1000.0));
		_countdowns[pending].text = "Denied in %d s without an answer." % seconds;


func _on_entry_added(entry: Activity.Entry) -> void:
	var item := _calls.create_item(_calls.get_root());
	item.set_metadata(0, entry);
	item.set_tooltip_text(0, "%s  %s" % [entry.time, entry.client]);
	_items[entry] = item;
	_on_entry_changed(entry);

	if (_items.size() > Activity.MAX_ENTRIES):
		var oldest: Activity.Entry = _items.keys()[0];
		_items[oldest].free();
		_items.erase(oldest);

	_calls.scroll_to_item(item);


func _on_entry_changed(entry: Activity.Entry) -> void:
	var item: TreeItem = _items.get(entry);

	if (item == null):
		return;

	item.set_text(0, entry.title + ": " + entry.result if (entry.status == "note") else entry.title);
	item.set_text(1, entry.status);
	item.set_custom_color(1, get_theme_color(STATUS_COLORS[entry.status], &"Editor"));

	if (entry.duration_msec >= 0 and entry.status != "note"):
		item.set_text(2, str(entry.duration_msec));

	if (item == _calls.get_selected()):
		_show_details();


func _show_details() -> void:
	var item := _calls.get_selected();

	if (item == null):
		return;

	var entry: Activity.Entry = item.get_metadata(0);
	var parts := PackedStringArray();

	if (entry.client != ""):
		parts.append("%s  %s" % [entry.time, entry.client]);

	if (not entry.arguments.is_empty()):
		parts.append("Arguments\n" + describe(entry.arguments));

	if (entry.result != ""):
		parts.append(entry.result if (entry.status == "note") else "Result\n" + entry.result);

	_details.text = "\n\n".join(parts).left(MAX_DETAIL_LENGTH);


## Long text, such as code, is shown with real line breaks so it can be read before allowing it.
static func describe(arguments: Dictionary) -> String:
	var lines := PackedStringArray();

	for key: String in arguments:
		var value: Variant = arguments[key];

		if (value is String and value.contains("\n")):
			lines.append("%s:\n%s" % [key, value]);
		else:
			lines.append("%s: %s" % [key, value if (value is String) else JSON.stringify(value)]);

	return "\n".join(lines);


func _rebuild_approvals() -> void:
	_countdowns.clear();

	for child in _approvals.get_children():
		_approvals.remove_child(child);
		child.queue_free();

	for pending in _gate.pending:
		_approvals.add_child(_create_card(pending));


func _create_card(pending: PermissionGate.Pending) -> Control:
	var card := PanelContainer.new();
	var box := VBoxContainer.new();
	card.add_child(box);
	var heading := Label.new();
	heading.text = "%s asks to run %s" % [pending.client, pending.tool_name];
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART;
	box.add_child(heading);
	var arguments := TextEdit.new();
	arguments.text = describe(pending.arguments);
	arguments.editable = false;
	arguments.custom_minimum_size.y = 120;
	box.add_child(arguments);
	var countdown := Label.new();
	box.add_child(countdown);
	_countdowns[pending] = countdown;
	var buttons := HFlowContainer.new();
	box.add_child(buttons);
	_add_button(buttons, "Allow", _gate.decide.bind(pending, true));
	_add_button(buttons, "Deny", _gate.decide.bind(pending, false));
	_add_button(buttons, "Always allow", _always_allow.bind(pending));

	return card;


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new();
	button.name = text.to_pascal_case();
	button.text = text;
	button.pressed.connect(action);
	parent.add_child(button);


func _always_allow(pending: PermissionGate.Pending) -> void:
	_gate.set_always_allow(pending.tool_name, true);
	_gate.decide(pending, true);


func _clear() -> void:
	_activity.clear();
	_items.clear();
	_calls.clear();
	_calls.create_item();
	_details.text = "";
