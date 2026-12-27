@tool
extends ScrollContainer;
## Server state, agents seen lately, and how to connect or disconnect one.

signal restart_requested;
signal new_token_requested;

const Activity := preload("../core/activity.gd");
const Adaptive := preload("adaptive.gd");
const Look := preload("look.gd");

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
var _box := BoxContainer.new();
var _status_icon := Look.icon_view(&"StatusWarning");
var _status := Look.label("Not running", Look.TITLE);
var _address := Look.label("", Look.MUTED);
var _clients := VBoxContainer.new();
var _guides := VBoxContainer.new();


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED;
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	add_child(_box);
	_add_server_card(_add_column());
	var connecting := _add_column();
	connecting.add_child(Look.label("Connect an agent", Look.TITLE));
	connecting.add_child(Look.label(
		"Copied text contains your token. Keep it out of files you commit.", Look.MUTED));
	connecting.add_child(_guides);

	var timer := Timer.new();
	timer.wait_time = 5.0;
	timer.autostart = true;
	timer.timeout.connect(_refresh_clients);
	add_child(timer);
	resized.connect(_adapt);
	_adapt();


func _add_server_card(state: Control) -> void:
	var server := Look.add_card(state);
	var heading := Look.add_row(server);
	heading.add_child(_status_icon);
	heading.add_child(_status);
	server.add_child(_address);
	var buttons := HFlowContainer.new();
	server.add_child(buttons);
	buttons.add_child(Look.button("Restart", restart_requested.emit));
	buttons.add_child(Look.button("New token", new_token_requested.emit));
	var agents := Look.add_card(state);
	agents.add_child(Look.label("Agents seen in the last 5 minutes", Look.TITLE));
	agents.add_child(_clients);


func _add_column() -> VBoxContainer:
	var column := VBoxContainer.new();
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL;
	_box.add_child(column);

	return column;


func _adapt() -> void:
	_box.vertical = not Adaptive.is_wide(size);


func setup(activity: Activity) -> void:
	_activity = activity;
	activity.clients_changed.connect(_refresh_clients);
	_refresh_clients();


func show_server(port: int, token: String, error: Error) -> void:
	_url = "http://127.0.0.1:%d/mcp" % port;
	_token = token;

	if (error == OK):
		Look.set_icon(_status_icon, &"StatusSuccess");
		_status.text = "Server running";
		_address.text = _url;
	else:
		Look.set_icon(_status_icon, &"StatusError");
		_status.text = "Server not running";
		_address.text = (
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
	parent.add_child(Look.label(title, Look.TITLE));
	parent.add_child(Look.label(note, Look.MUTED));

	if (command == ""):
		return;

	var row := Look.add_row(Look.add_card(parent, Look.CODE_CARD));
	row.add_child(Look.label(_fill(command, HIDDEN_TOKEN), Look.CODE));
	var copy := func() -> void: DisplayServer.clipboard_set(_fill(command, _token));
	row.add_child(Look.icon_button(&"ActionCopy", "Copy, with your token filled in", copy));


func _fill(command: String, token: String) -> String:
	return command.replace("{url}", _url).replace("{token}", token);


func _refresh_clients() -> void:
	for child in _clients.get_children():
		_clients.remove_child(child);
		child.queue_free();

	for client in _activity.clients:
		var info: Dictionary = _activity.clients[client];
		var age: int = Time.get_ticks_msec() - info["last_msec"];

		if (age < RECENT_MSEC):
			_add_client(client, info["calls"], age / 1000);

	if (_clients.get_child_count() == 0):
		_clients.add_child(Look.label("None yet. Connect one with the steps in this tab.", Look.MUTED));


func _add_client(client: String, calls: int, seconds: int) -> void:
	_clients.add_child(Look.label(client));
	_clients.add_child(Look.label("%d calls, last seen %d s ago" % [calls, seconds], Look.MUTED));
