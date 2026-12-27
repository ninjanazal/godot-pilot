@tool
extends ScrollContainer;
## Server state, agents seen lately, and how to connect or disconnect one.

signal restart_requested;
signal new_token_requested;

const Activity := preload("../core/activity.gd");

const RECENT_MSEC := 5 * 60 * 1000;
const HIDDEN_TOKEN := "<token>";
const CLAUDE_INSTALL := (
	"claude mcp add --transport http godot-pilot {url} "
	+ "--header \"Authorization: Bearer {token}\""
);
const CODEX_INSTALL := """[mcp_servers.godot-pilot]
url = "{url}"
http_headers = { Authorization = "Bearer {token}" }""";
const JSON_INSTALL := """{
  "mcpServers": {
    "godot-pilot": {
      "url": "{url}",
      "headers": { "Authorization": "Bearer {token}" }
    }
  }
}""";
## {url} and {token} are filled in. The token is only put in when copying.
const GUIDES := [
	{
		"name": "Claude Code",
		"install_note": "Run in a terminal, in the project folder:",
		"install": CLAUDE_INSTALL,
		"remove_note": "Run in the same folder:",
		"remove": "claude mcp remove godot-pilot",
	},
	{
		"name": "Codex",
		"install_note": "Add to ~/.codex/config.toml:",
		"install": CODEX_INSTALL,
		"remove_note": "Delete that section from the file.",
		"remove": "",
	},
	{
		"name": "Cursor and others",
		"install_note": "Add to ~/.cursor/mcp.json, or your agent's own MCP file. Key names can differ:",
		"install": JSON_INSTALL,
		"remove_note": "Delete the godot-pilot entry from the file.",
		"remove": "",
	},
];

var _activity: Activity;
var _url := "";
var _token := "";
var _box := VBoxContainer.new();
var _status := _create_label();
var _clients := _create_label();
var _guides := VBoxContainer.new();


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED;
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	add_child(_box);
	_add_heading(_box, "Server");
	_box.add_child(_status);
	var buttons := HFlowContainer.new();
	_box.add_child(buttons);
	_add_button(buttons, "Restart", restart_requested.emit);
	_add_button(buttons, "New token", new_token_requested.emit);
	_add_heading(_box, "Agents seen in the last 5 minutes");
	_box.add_child(_clients);
	_add_heading(_box, "Connect an agent");
	var warning := _create_label();
	warning.text = "Copied text contains your token. Keep it out of files you commit.";
	_box.add_child(warning);
	_box.add_child(_guides);
	_status.text = "Not running.";

	var timer := Timer.new();
	timer.wait_time = 5.0;
	timer.autostart = true;
	timer.timeout.connect(_refresh_clients);
	add_child(timer);


func setup(activity: Activity) -> void:
	_activity = activity;
	activity.clients_changed.connect(_refresh_clients);
	_refresh_clients();


func show_server(port: int, token: String, error: Error) -> void:
	_url = "http://127.0.0.1:%d/mcp" % port;
	_token = token;

	if (error == OK):
		_status.text = "Running at %s" % _url;
	else:
		_status.text = (
			"Could not use port %d (%s). Another editor may have it. Change godot_pilot/port in the Editor Settings, "
			% [port, error_string(error)] + "then press Restart.");

	for child in _guides.get_children():
		child.queue_free();

	for guide: Dictionary in GUIDES:
		_add_guide(guide);


func _add_guide(guide: Dictionary) -> void:
	var fold := FoldableContainer.new();
	fold.title = guide["name"];
	fold.folded = guide != GUIDES[0];
	var box := VBoxContainer.new();
	fold.add_child(box);
	_add_step(box, "Install", guide["install_note"], guide["install"]);
	_add_step(box, "Remove", guide["remove_note"], guide["remove"]);
	_guides.add_child(fold);


func _add_step(parent: Control, title: String, note: String, command: String) -> void:
	var label := _create_label();
	label.text = "%s. %s" % [title, note];
	parent.add_child(label);

	if (command == ""):
		return;

	var text := _create_label();
	text.text = _fill(command, HIDDEN_TOKEN);
	var code_font := EditorInterface.get_editor_theme().get_font(&"source", &"EditorFonts");
	text.add_theme_font_override(&"font", code_font);
	parent.add_child(text);
	_add_button(parent, "Copy", func() -> void: DisplayServer.clipboard_set(_fill(command, _token)));


func _fill(command: String, token: String) -> String:
	return command.replace("{url}", _url).replace("{token}", token);


func _refresh_clients() -> void:
	var lines := PackedStringArray();

	for client in _activity.clients:
		var info: Dictionary = _activity.clients[client];
		var age: int = Time.get_ticks_msec() - info["last_msec"];

		if (age < RECENT_MSEC):
			lines.append("%s: %d calls, last seen %d s ago" % [client, info["calls"], age / 1000]);

	_clients.text = "\n".join(lines) if (not lines.is_empty()) else "None.";


func _add_heading(parent: Control, text: String) -> void:
	var label := Label.new();
	label.text = text;
	label.theme_type_variation = &"HeaderSmall";
	parent.add_child(label);


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new();
	button.text = text;
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN;
	button.pressed.connect(action);
	parent.add_child(button);


static func _create_label() -> Label:
	var label := Label.new();
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART;

	return label;
