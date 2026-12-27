@tool
extends BoxContainer;
## Pending approvals, then every call, then the details of the selected one. Side by side when there is width.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const Adaptive := preload("adaptive.gd");
const Look := preload("look.gd");

const STATUS_COLORS := {
	"running": &"accent_color", "waiting": &"warning_color", "ok": &"success_color",
	"error": &"error_color", "denied": &"error_color", "note": &"accent_color",
};
const STATUS_ICONS := {
	"running": &"Progress1", "waiting": &"StatusWarning", "ok": &"StatusSuccess",
	"error": &"StatusError", "denied": &"Close", "note": &"NodeInfo",
};
## The part of a narrow tab that approvals may cover before they scroll.
const MAX_APPROVALS_SHARE := 0.6;
const MAX_DETAIL_LENGTH := 20_000;
const MAX_ARGUMENT_LINES := 10;
const MAX_TOOLTIP_LENGTH := 600;

var _activity: Activity;
var _gate: PermissionGate;
var _approvals := VBoxContainer.new();
var _approvals_scroll := ScrollContainer.new();
var _split := SplitContainer.new();
var _calls := Tree.new();
var _details := TextEdit.new();
var _empty := Look.label("Nothing yet. What agents do in this project shows up here.", Look.MUTED);
var _items: Dictionary[Activity.Entry, TreeItem] = {};
var _cards: Dictionary[PermissionGate.Pending, Control] = {};
var _countdowns: Dictionary[PermissionGate.Pending, Label] = {};
var _time_bars: Dictionary[PermissionGate.Pending, ProgressBar] = {};


func setup(activity: Activity, gate: PermissionGate) -> void:
	_activity = activity;
	_gate = gate;
	activity.entry_added.connect(_on_entry_added);
	activity.entry_changed.connect(_on_entry_changed);
	gate.pending_changed.connect(_update_approvals);


func _init() -> void:
	_approvals.name = "Approvals";
	_approvals.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_approvals.minimum_size_changed.connect(_adapt);
	_approvals_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED;
	_approvals_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_approvals_scroll.visible = false;
	_approvals_scroll.add_child(_approvals);
	add_child(_approvals_scroll);

	var history := VBoxContainer.new();
	history.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	history.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	history.size_flags_stretch_ratio = 2.0;
	add_child(history);
	_add_toolbar(history);
	history.add_child(_empty);
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	history.add_child(_split);
	_set_up_calls();
	_set_up_details();
	resized.connect(_adapt);
	_adapt();


func _add_toolbar(parent: Control) -> void:
	var toolbar := Look.add_row(parent);
	toolbar.add_child(Look.label("Activity", Look.TITLE));
	toolbar.add_child(Look.icon_button(&"Clear", "Clear the list", _clear));


func _set_up_calls() -> void:
	_calls.columns = 2;
	_calls.hide_root = true;
	_calls.select_mode = Tree.SELECT_ROW;
	_calls.set_column_expand(1, false);
	_calls.set_column_custom_minimum_width(1, Look.scaled(76));
	_calls.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_calls.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	_calls.size_flags_stretch_ratio = 2.0;
	_calls.item_selected.connect(_show_details);
	_calls.theme_changed.connect(_refresh_calls);
	_calls.resized.connect(_show_newest, CONNECT_DEFERRED);
	_calls.create_item();
	_split.add_child(_calls);


func _set_up_details() -> void:
	_details.editable = false;
	_details.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY;
	_details.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_details.size_flags_vertical = Control.SIZE_EXPAND_FILL;
	# Empty until a call is selected, and a side dock has no height to spare.
	_details.visible = false;
	Look.follow_theme(_details, _use_code_font.bind(_details));
	_split.add_child(_details);


static func _use_code_font(edit: TextEdit) -> void:
	var font := EditorInterface.get_editor_theme().get_font(&"source", &"EditorFonts");

	# An override announces a theme change as well, which would call this again without end.
	if (edit.get_theme_font(&"font") != font):
		edit.add_theme_font_override(&"font", font);


func _refresh_calls() -> void:
	for entry in _items:
		_on_entry_changed(entry);


func _adapt() -> void:
	var wide := Adaptive.is_wide(size);
	vertical = not wide;
	_split.vertical = not wide;
	var height := minf(_approvals.get_combined_minimum_size().y, size.y * MAX_APPROVALS_SHARE);
	_approvals_scroll.custom_minimum_size.y = 0.0 if (wide) else height;


func _process(_delta: float) -> void:
	for pending in _countdowns:
		var seconds := maxi(0, ceili((pending.deadline_msec - Time.get_ticks_msec()) / 1000.0));
		_countdowns[pending].text = "%d s" % seconds;
		_time_bars[pending].value = pending.deadline_msec - Time.get_ticks_msec();


func _on_entry_added(entry: Activity.Entry) -> void:
	var item := _calls.create_item(_calls.get_root());
	item.set_metadata(0, entry);
	_items[entry] = item;
	_empty.visible = false;
	_on_entry_changed(entry);

	if (_items.size() > Activity.MAX_ENTRIES):
		var oldest: Activity.Entry = _items.keys()[0];
		_items[oldest].free();
		_items.erase(oldest);

	_show_newest();


## Follows the newest call, unless the user is reading another one.
func _show_newest() -> void:
	if (_calls.get_selected() == null and not _items.is_empty()):
		_calls.scroll_to_item(_items.values()[-1]);


func _on_entry_changed(entry: Activity.Entry) -> void:
	var item: TreeItem = _items.get(entry);

	if (item == null):
		return;

	var is_done := entry.status in ["ok", "error", "denied"];
	var tint := Look.color(STATUS_COLORS[entry.status]);
	item.set_text(0, entry.result if (entry.status == "note") else entry.title);
	item.set_icon(0, Look.icon(STATUS_ICONS[entry.status]));
	# The other icons have their own colors.
	item.set_icon_modulate(0, tint if (entry.status == "denied") else Color.WHITE);
	item.set_tooltip_text(0, _create_tooltip(entry));
	item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT);
	item.set_custom_color(1, tint if (entry.status != "ok" and entry.status != "note") else Look.muted_color());
	item.set_text(1, _format_duration(entry.duration_msec) if (entry.status == "ok") else entry.status);

	if (is_done):
		item.set_tooltip_text(1, _format_duration(entry.duration_msec));

	if (item == _calls.get_selected()):
		_show_details();


## The request behind a call, so that it can be read without selecting it.
static func _create_tooltip(entry: Activity.Entry) -> String:
	var heading := "%s  %s  %s" % [entry.time, entry.client, entry.status];

	if (entry.arguments.is_empty()):
		return heading;

	var request := describe(entry.arguments);

	if (request.length() > MAX_TOOLTIP_LENGTH):
		request = request.left(MAX_TOOLTIP_LENGTH) + "…";

	return "%s\n\n%s\n%s" % [heading, entry.title, request];


static func _format_duration(msec: int) -> String:
	return "%d ms" % msec if (msec < 1000) else "%.1f s" % (msec / 1000.0);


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
	_details.visible = true;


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


## Keeps the cards that still wait, because the user may be typing an answer in one.
func _update_approvals() -> void:
	for pending: PermissionGate.Pending in _cards.keys():
		if (pending not in _gate.pending):
			_approvals.remove_child(_cards[pending]);
			_cards[pending].queue_free();
			_cards.erase(pending);
			_countdowns.erase(pending);
			_time_bars.erase(pending);

	for pending in _gate.pending:
		if (_cards.has(pending)):
			continue;

		if (pending.question == ""):
			_add_approval(pending);
		else:
			_add_question(pending);

	_approvals_scroll.visible = not _gate.pending.is_empty();
	_adapt();


func _add_approval(pending: PermissionGate.Pending) -> void:
	var title := "Allow %s?" % pending.tool_name;
	var box := _start_card(pending, title, pending.client, Look.WARNING_CARD, &"StatusWarning");
	var buttons := HFlowContainer.new();
	box.add_child(buttons);
	buttons.add_child(Look.button("Allow", _gate.decide.bind(pending, true), Look.PRIMARY_BUTTON));
	buttons.add_child(Look.button("Deny", _gate.decide.bind(pending, false)));
	buttons.add_child(Look.button("Always allow", _always_allow.bind(pending), &"FlatButton"));

	# Below the buttons, so that a low bottom panel never hides Allow and Deny.
	if (not pending.arguments.is_empty()):
		box.add_child(_create_arguments(describe(pending.arguments)));


func _create_arguments(text: String) -> TextEdit:
	var arguments := TextEdit.new();
	arguments.text = text;
	arguments.editable = false;
	arguments.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY;
	Look.follow_theme(arguments, _use_code_font.bind(arguments));
	var lines := clampi(text.count("\n") + 2, 3, MAX_ARGUMENT_LINES);
	arguments.custom_minimum_size.y = lines * arguments.get_line_height();

	return arguments;


func _add_question(pending: PermissionGate.Pending) -> void:
	var box := _start_card(pending, pending.question, "An agent asks", Look.QUESTION_CARD, &"NodeInfo");
	var answer := LineEdit.new();
	answer.name = "AnswerText";
	answer.placeholder_text = "Your answer";
	answer.text_submitted.connect(func(text: String) -> void: _gate.answer(pending, text));
	box.add_child(answer);
	var buttons := HFlowContainer.new();
	box.add_child(buttons);
	var send := func() -> void: _gate.answer(pending, answer.text);
	buttons.add_child(Look.button("Answer", send, Look.PRIMARY_BUTTON));
	buttons.add_child(Look.button("Skip", _gate.decide.bind(pending, false)));


## The part both kinds of card share: who asks for what, and the time left. Returns the column to add to.
func _start_card(
		pending: PermissionGate.Pending, title: String, who: String, variation: StringName, icon: StringName,
) -> VBoxContainer:
	var box := Look.add_card(_approvals, variation);
	_cards[pending] = box.get_parent();
	var heading := Look.add_row(box);
	heading.add_child(Look.icon_view(icon));
	heading.add_child(Look.label(title, Look.TITLE));
	var countdown := Look.label("", Look.MUTED);
	countdown.autowrap_mode = TextServer.AUTOWRAP_OFF;
	countdown.size_flags_horizontal = Control.SIZE_SHRINK_END;
	countdown.tooltip_text = "Without an answer in this time, the call is refused.";
	countdown.mouse_filter = Control.MOUSE_FILTER_STOP;
	heading.add_child(countdown);
	_countdowns[pending] = countdown;
	box.add_child(Look.label(who, Look.MUTED));
	var time_bar := Look.bar(Look.TIME_BAR if (variation == Look.WARNING_CARD) else &"");
	time_bar.max_value = _gate.timeout_msec;
	box.add_child(time_bar);
	_time_bars[pending] = time_bar;

	return box;


func _always_allow(pending: PermissionGate.Pending) -> void:
	_gate.set_always_allow(pending.tool_name, true);
	_gate.decide(pending, true);


func _clear() -> void:
	_activity.clear();
	_items.clear();
	_calls.clear();
	_calls.create_item();
	_details.text = "";
	_details.visible = false;
	_empty.visible = true;
