@tool
extends RefCounted;
## What agents did, for the Live tab, and which agents were seen.

signal entry_added(entry: Entry);
signal entry_changed(entry: Entry);
signal clients_changed;

const MAX_ENTRIES := 300;
## MCP has no sessions, so an agent counts as connected for this long after its last request.
const RECENT_MSEC := 5 * 60 * 1000;


class Entry:
	extends RefCounted;
	var time: String;
	var client: String;
	var title: String;
	var arguments: Dictionary;

	## running, waiting, ok, error, denied or note
	var status: String;
	var result := "";
	var started_msec: int;
	var duration_msec := -1;


var entries: Array[Entry] = [];
## Client name -> {"calls": int, "last_msec": int}
var clients: Dictionary[String, Dictionary] = {};


func begin(client: String, title: String, arguments: Dictionary) -> Entry:
	var entry := Entry.new();
	entry.time = Time.get_time_string_from_system();
	entry.client = client;
	entry.title = title;
	entry.arguments = arguments;
	entry.status = "running";
	entry.started_msec = Time.get_ticks_msec();
	entries.append(entry);

	if (entries.size() > MAX_ENTRIES):
		entries.pop_front();

	entry_added.emit(entry);

	return entry;


func set_status(entry: Entry, status: String) -> void:
	entry.status = status;
	entry_changed.emit(entry);


func finish(entry: Entry, status: String, result: String) -> void:
	entry.duration_msec = Time.get_ticks_msec() - entry.started_msec;
	entry.result = result;
	set_status(entry, status);


func seen(client: String, is_call: bool) -> void:
	var info: Dictionary = clients.get_or_add(client, {"calls": 0, "last_msec": 0});
	info["last_msec"] = Time.get_ticks_msec();

	if (is_call):
		info["calls"] += 1;

	clients_changed.emit();


func recent_clients() -> Array[String]:
	return clients.keys().filter(
		func(client: String) -> bool:
			return Time.get_ticks_msec() - clients[client]["last_msec"] < RECENT_MSEC);


func clear() -> void:
	entries.clear();
