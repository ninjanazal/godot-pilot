@tool
extends Button;
## A robot at the top right of the editor, after the play buttons. Its circle shows whether an agent is connected.

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const Look := preload("look.gd");

## White is replaced by the theme color. An imported image would not follow the editor scale.
const ROBOT := """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" fill="#fff">
<circle cx="8" cy="1.75" r="1.5"/><path d="M7.25 2.5h1.5V5h-1.5z"/>
<path d="M0 7.5h1.5v4H0zM14.5 7.5H16v4h-1.5z"/>
<path fill-rule="evenodd" d="M4.5 4h7a2 2 0 0 1 2 2v6.5a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z
M5.75 6.5a1.35 1.35 0 1 0 0 2.7 1.35 1.35 0 0 0 0-2.7z
M10.25 6.5a1.35 1.35 0 1 0 0 2.7 1.35 1.35 0 0 0 0-2.7z M5 11v1.4h6V11z"/></svg>""";
const REFRESH_SECONDS := 5.0;
const CIRCLE_RADIUS := 4.0;
const COLORS := {
	"stopped": &"error_color", "waiting": &"warning_color", "connected": &"success_color",
};

## stopped, waiting, connected or idle
var state := "stopped";

var _activity: Activity;
var _gate: PermissionGate;
var _is_serving := false;


func _init() -> void:
	name = "GodotPilotButton";
	theme_type_variation = &"FlatButton";
	focus_mode = Control.FOCUS_NONE;
	Look.follow_theme(self, _draw_robot);

	# An agent counts as gone after a while without a call, which nothing announces.
	var timer := Timer.new();
	timer.wait_time = REFRESH_SECONDS;
	timer.autostart = true;
	timer.timeout.connect(_refresh);
	add_child(timer);


func _draw_robot() -> void:
	var image := Image.new();
	var color := "#" + Look.text_color().to_html(false);
	image.load_svg_from_string(ROBOT.replace("#fff", color), EditorInterface.get_editor_scale());
	icon = ImageTexture.create_from_image(image);


func setup(activity: Activity, gate: PermissionGate) -> void:
	_activity = activity;
	_gate = gate;
	activity.clients_changed.connect(_refresh);
	gate.pending_changed.connect(_on_pending_changed);
	_refresh();


func show_server(error: Error) -> void:
	_is_serving = error == OK;
	_refresh();


## The editor may be behind another window, and a call waits less than a minute.
func _on_pending_changed() -> void:
	_refresh();

	if (not _gate.pending.is_empty()):
		get_window().request_attention();


func _refresh() -> void:
	var waiting := _gate.pending.size();
	var agents := _activity.recent_clients();
	text = str(waiting) if (waiting > 0) else "";

	if (not _is_serving):
		_show("stopped", "The server is not running. See the Agents tab.");
	elif (waiting > 0):
		_show("waiting", "%d waiting for your answer" % waiting);
	elif (not agents.is_empty()):
		_show("connected", "Connected: " + ", ".join(agents));
	else:
		_show("idle", "No agent seen in the last 5 minutes");


## The tooltip says it in words, for whoever cannot tell the colors apart.
func _show(new_state: String, description: String) -> void:
	state = new_state;
	tooltip_text = "Godot Pilot\n" + description;
	accessibility_name = "Godot Pilot: " + description;
	queue_redraw();


func _draw() -> void:
	var radius := float(Look.scaled(CIRCLE_RADIUS));
	var center := size - Vector2(radius, radius) * 1.5;
	var color := Look.color(COLORS[state]) if (COLORS.has(state)) else Look.muted_color();
	# The ring keeps the circle apart from the icon behind it.
	draw_circle(center, radius * 1.4, Look.color(&"base_color"), true, -1.0, true);
	draw_circle(center, radius, color, true, -1.0, true);
