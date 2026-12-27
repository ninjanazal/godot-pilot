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
	entry.deadline_msec = Time.get_ticks_msec() + timeout_msec;
	pending.append(entry);
	pending_changed.emit();
	var allowed: bool = await entry.resolved;

	return "" if (allowed) else entry.reason;


func decide(entry: Pending, allowed: bool, reason := "The user denied this call.") -> void:
	if (entry not in pending):
		return;

	pending.erase(entry);
	entry.reason = reason;
	pending_changed.emit();
	entry.resolved.emit(allowed);


func set_always_allow(tool_name: String, enabled: bool) -> void:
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
			decide(entry, false, "Nobody answered in the dock in time, so the call was denied.");


func deny_all(reason: String) -> void:
	for entry: Pending in pending.duplicate():
		decide(entry, false, reason);
