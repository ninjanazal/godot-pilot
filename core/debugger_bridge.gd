@tool
extends EditorDebuggerPlugin;
## The editor's side of the link to the running game.

const LogBuffer := preload("log_buffer.gd");

const CHANNEL := "godot_pilot";
const REPLY_TIMEOUT_MSEC := 3000;


class Request:
	extends RefCounted;
	signal done(answer: Variant);
	var deadline_msec: int;


var game_log := LogBuffer.new();
## True once the game's side has reported in.
var game_ready := false;

## "res://file.gd:12" -> true, for scripts that are not open. The script editor keeps those of open scripts.
var _breakpoints: Dictionary[String, bool] = {};
var _requests: Dictionary[int, Request] = {};
var _next_id := 0;


func _has_capture(capture: String) -> bool:
	return capture == CHANNEL;


func _capture(message: String, data: Array, _session_id: int) -> bool:
	match (message.trim_prefix(CHANNEL + ":")):
		"ready":
			game_ready = true;

		"log":
			for line: Dictionary in data[0]:
				game_log.append(line["level"], line["text"]);

		"reply":
			_finish(data[0], data[1]);

		_:
			return false;

	return true;


func _setup_session(session_id: int) -> void:
	get_session(session_id).stopped.connect(_on_stopped);


func _on_stopped() -> void:
	game_ready = false;

	for id: int in _requests.keys():
		_finish(id, null);


## The attached game, or null.
func active_session() -> EditorDebuggerSession:
	for session: EditorDebuggerSession in get_sessions():
		if (session.is_active()):
			return session;

	return null;


## Asks the game and waits. Returns null when there is no answer.
func ask_game(question: String) -> Variant:
	var session := active_session();

	if (session == null or not game_ready):
		return null;

	_next_id += 1;
	var request := Request.new();
	request.deadline_msec = Time.get_ticks_msec() + REPLY_TIMEOUT_MSEC;
	_requests[_next_id] = request;
	session.send_message("%s:%s" % [CHANNEL, question], [_next_id]);

	return await request.done;


## Call every frame.
func tick() -> void:
	for id: int in _requests.keys():
		if (_requests.has(id) and Time.get_ticks_msec() >= _requests[id].deadline_msec):
			_finish(id, null);


func set_breakpoint(path: String, line: int, enabled: bool) -> void:
	var code := _open_code_editor(path);

	if (code != null):
		code.set_line_as_breakpoint(line - 1, enabled);
		return;

	for session: EditorDebuggerSession in get_sessions():
		session.set_breakpoint(path, line, enabled);

	if (enabled):
		_breakpoints[_breakpoint_key(path, line)] = true;
	else:
		_breakpoints.erase(_breakpoint_key(path, line));


func breakpoints() -> Array[String]:
	hand_over_breakpoints();

	var result: Array[String] = [];
	result.assign(EditorInterface.get_script_editor().get_breakpoints());
	result.append_array(_breakpoints.keys());
	result.sort();

	return result;


## Gives the breakpoints of scripts opened since then to the script editor, so the user sees them.
func hand_over_breakpoints() -> void:
	for key: String in _breakpoints.keys():
		var colon := key.rfind(":");
		var code := _open_code_editor(key.substr(0, colon));

		if (code != null):
			code.set_line_as_breakpoint(key.substr(colon + 1).to_int() - 1, true);
			_breakpoints.erase(key);


func _breakpoint_key(path: String, line: int) -> String:
	return "%s:%d" % [path, line];


func _open_code_editor(path: String) -> CodeEdit:
	for editor in EditorInterface.get_script_editor().get_open_script_editors():
		if (editor.get_meta("_edit_res_path", "") == path):
			return editor.get_base_editor() as CodeEdit;

	return null;


func _finish(id: int, answer: Variant) -> void:
	var request: Request = _requests.get(id);

	if (request != null):
		_requests.erase(id);
		request.done.emit(answer);
