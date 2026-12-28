@tool
extends RefCounted;
## Holds risky calls until the user decides. No answer in time, or a caller that hung up, counts as Deny.

signal pending_changed;
signal always_allow_changed;

const TIMEOUT_MSEC := 50_000;


class Pending:
	extends RefCounted;
	signal resolved(allowed: bool);
	var tool_name: String;
	var arguments: Dictionary;
	var client: String;
	var context: RefCounted;
	var deadline_msec: int;
	var reason := "";
	## Set when the agent wants an answer in words instead of permission.
	var question := "";
	var answer := "";


var pending: Array[Pending] = [];
var always_allow: Dictionary[String, bool] = {};
var timeout_msec := TIMEOUT_MSEC;


## Returns an empty string when allowed, otherwise why it was refused.
## context.cancelled turns true when the caller disconnects.
func ask(tool_name: String, arguments: Dictionary, client: String, context: RefCounted) -> String:
	if (always_allow.get(tool_name, false)):
		return "";

	var entry := Pending.new();
	entry.tool_name = tool_name;
	entry.arguments = arguments;
	entry.client = client;
	entry.context = context;

	return "" if (await _wait_for_user(entry)) else entry.reason;


## Returns the answered entry, or null when the user did not answer.
func ask_question(question: String, context: RefCounted) -> Pending:
	var entry := Pending.new();
	entry.question = question;
	entry.context = context;

	return entry if (await _wait_for_user(entry)) else null;


func _wait_for_user(entry: Pending) -> bool:
	entry.deadline_msec = Time.get_ticks_msec() + timeout_msec;
	pending.append(entry);
	pending_changed.emit();

	return await entry.resolved;


func answer(entry: Pending, text: String) -> void:
	entry.answer = text;
	decide(entry, true);


func decide(entry: Pending, allowed: bool, reason := "The user denied this call.") -> void:
	if (entry not in pending):
		return;

	pending.erase(entry);
	entry.reason = reason;
	pending_changed.emit();
	entry.resolved.emit(allowed);


func set_always_allow(tool_name: String, enabled: bool) -> void:
	set_all_always_allow([tool_name], enabled);


## Announces the change once, however many tools there are.
func set_all_always_allow(tool_names: Array[String], enabled: bool) -> void:
	for tool_name in tool_names:
		if (enabled):
			always_allow[tool_name] = true;
		else:
			always_allow.erase(tool_name);

	always_allow_changed.emit();


## Call every frame.
func tick() -> void:
	for entry: Pending in pending.duplicate():
		if (entry.context != null and entry.context.get("cancelled")):
			decide(entry, false, "The caller disconnected.");
		elif (Time.get_ticks_msec() >= entry.deadline_msec):
			decide(entry, false, "Nobody answered in the Godot Pilot window in time, so the call was denied.");


func deny_all(reason: String) -> void:
	for entry: Pending in pending.duplicate():
		decide(entry, false, reason);
