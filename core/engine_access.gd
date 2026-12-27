@tool
extends RefCounted;
## Reads, sets and calls anything Godot exposes, by name. Runs in the editor and in the running game,
## so nothing here may name an editor-only class.

const LogBuffer := preload("log_buffer.gd");
const Tool := preload("tool.gd");
const Values := preload("../tools/values.gd");

## C# is left to the user's IDE.
const EXCLUDED: Array[String] = ["CSharpScript", "GodotSharp"];
const MAX_HANDLES := 500;
const CALL_TIMEOUT_MSEC := 30_000;
const TOO_LATE := "It did not finish within 30 seconds. It may still be waiting for something.";
const MAX_PACKED_ITEMS := 1000;
const TARGET_HELP := (
	"A singleton (\"EditorInterface\", \"Input\"), \"node:Path/To/Node\" from the scene root (in the game from /root), "
	+ "a res:// resource, a handle from an earlier result (\"@3\"), or a class name for static methods."
);
const ARGUMENT_HELP := (
	Values.VALUE_HELP + " Objects as a target. Callables as {\"target\": ..., \"method\": ...}, signals as "
	+ "{\"target\": ..., \"signal\": ...}. Where any type fits, {\"type\": \"Vector2\", \"value\": [1, 2]} picks one."
);
const PACKED_ITEMS := {
	TYPE_PACKED_BYTE_ARRAY: TYPE_INT,
	TYPE_PACKED_INT32_ARRAY: TYPE_INT,
	TYPE_PACKED_INT64_ARRAY: TYPE_INT,
	TYPE_PACKED_FLOAT32_ARRAY: TYPE_FLOAT,
	TYPE_PACKED_FLOAT64_ARRAY: TYPE_FLOAT,
	TYPE_PACKED_STRING_ARRAY: TYPE_STRING,
	TYPE_PACKED_VECTOR2_ARRAY: TYPE_VECTOR2,
	TYPE_PACKED_VECTOR3_ARRAY: TYPE_VECTOR3,
	TYPE_PACKED_COLOR_ARRAY: TYPE_COLOR,
	TYPE_PACKED_VECTOR4_ARRAY: TYPE_VECTOR4,
};

var _log: LogBuffer;
## Returns the node that "node:" paths start from, or null.
var _find_root: Callable;
## "@3" -> an object, RID, callable, signal or large array. The oldest are dropped first.
var _handles: Dictionary[String, Variant] = {};
var _last_handle := 0;


func _init(log: LogBuffer, find_root: Callable) -> void:
	_log = log;
	_find_root = find_root;


## request holds action ("get", "set" or "call"), target, member, and value or arguments.
## A call may also hold wait_for, a signal to wait for, and timeout_msec.
func run(request: Dictionary) -> Dictionary:
	var found := _find_target(request["target"]);

	if (not found["ok"]):
		return found;

	match (request["action"]):
		"get":
			return _get_member(found["data"], request["member"]);

		"set":
			return _set_member(found["data"], request["member"], request["value"]);

		"call":
			return await _call_member(found["data"], request);

	return Tool.fail("Unknown action.");


## The data is an object, or a class name when only static methods can be meant.
func _find_target(target: String) -> Dictionary:
	var result := _look_up(target);

	if (result["ok"]):
		var kind: String = result["data"] if (result["data"] is String) else result["data"].get_class();

		if (kind in EXCLUDED):
			return Tool.fail("Godot Pilot leaves C# alone.");

	return result;


func _look_up(target: String) -> Dictionary:
	if (target.begins_with("@")):
		var value: Variant = _handles.get(target);

		if (typeof(value) != TYPE_OBJECT or not is_instance_valid(value)):
			return Tool.fail("No object behind %s. It was freed, dropped, or never existed." % target);

		return Tool.ok(value);

	if (target.begins_with("node:")):
		var root: Node = _find_root.call();
		var node := root.get_node_or_null(target.trim_prefix("node:")) if (root != null) else null;

		return Tool.ok(node) if (node != null) else Tool.fail("No node at '%s'." % target);

	if (target.begins_with("res://")):
		var loaded := Values.from_json(target, {"name": "target", "type": TYPE_OBJECT}, null);

		return loaded;

	if (Engine.has_singleton(target)):
		return Tool.ok(Engine.get_singleton(target));

	if (ClassDB.class_exists(target)):
		return Tool.ok(target);

	return Tool.fail("Unknown target '%s'. %s" % [target, TARGET_HELP]);


func _get_member(target: Variant, member: String) -> Dictionary:
	var property := _find_property(target, member);

	if (property.is_empty()):
		return _unknown(target, "property", member);

	return Tool.ok({"value": encode(target.get(member))});


func _set_member(target: Variant, member: String, value: Variant) -> Dictionary:
	var property := _find_property(target, member);

	if (property.is_empty()):
		return _unknown(target, "property", member);

	if (property["usage"] & PROPERTY_USAGE_READ_ONLY):
		return Tool.fail("'%s' is read-only." % member);

	var decoded := decode(value, property, target.get(member));

	if (not decoded["ok"]):
		return decoded;

	var before := _log.last_id();
	target.set(member, decoded["data"]);

	return _finish(target.get(member), before);


func _call_member(target: Variant, request: Dictionary) -> Dictionary:
	var member: String = request["member"];
	var arguments: Array = request["arguments"];
	var method := _find_method(target, member);

	if (method.is_empty()):
		return _unknown(target, "static method" if (target is String) else "method", member);

	var expected: Array = method["args"];
	var needed: int = expected.size() - method["default_args"].size();
	var open_ended: bool = method["flags"] & METHOD_FLAG_VARARG;

	if (arguments.size() < needed or (arguments.size() > expected.size() and not open_ended)):
		return Tool.fail("Wrong number of arguments. Expected: %s" % describe_method(method));

	var decoded := [];

	for i in arguments.size():
		var rule: Dictionary = expected[i] if (i < expected.size()) else {"name": str(i), "type": TYPE_NIL};
		var result := decode(arguments[i], rule, null);

		if (not result["ok"]):
			return result;

		decoded.append(result["data"]);

	var event := decode(request["wait_for"], {"name": "wait_for", "type": TYPE_SIGNAL}, null) \
		if (request.has("wait_for")) else Tool.ok(Signal());

	if (not event["ok"]):
		return event;

	var received := [];
	var listener := func(...values: Array) -> void: received.append(values);

	if (request.has("wait_for") and event["data"].connect(listener) != OK):
		return Tool.fail("There is no such signal to wait for.");

	var before := _log.last_id();
	var returned := [];

	if (target is String):
		returned = [Callable(ClassDB, "class_call_static").callv([target, member] + decoded)];
	elif (method["return"]["type"] == TYPE_SIGNAL):
		# Awaiting this would wait for the signal instead of returning it.
		returned = [target.callv(member, decoded)];
	else:
		# A script function may be waiting for something itself.
		returned = await call_in_time(func() -> Variant: return await target.callv(member, decoded));

	var answer := _finish(returned[0], before) if (not returned.is_empty()) else Tool.fail(TOO_LATE);

	if (request.has("wait_for")):
		if (answer["ok"]):
			await _wait_until_filled(received, request["timeout_msec"]);

		if (is_instance_valid(event["data"].get_object()) and event["data"].is_connected(listener)):
			event["data"].disconnect(listener);

		if (answer["ok"]):
			var came := not received.is_empty();
			answer["data"]["signal"] = encode(received[0]) if (came) else "It did not come in time.";

	return answer;


## Returns the result in an array, which is empty when it took too long.
static func call_in_time(action: Callable, timeout_msec := CALL_TIMEOUT_MSEC) -> Array:
	var returned := [];
	var start := func() -> void: returned.append(await action.call());
	start.call();
	await _wait_until_filled(returned, timeout_msec);

	return returned;


static func _wait_until_filled(list: Array, timeout_msec: int) -> void:
	var deadline := Time.get_ticks_msec() + timeout_msec;

	while (list.is_empty() and Time.get_ticks_msec() < deadline):
		await Engine.get_main_loop().process_frame;


func _finish(value: Variant, log_id: int) -> Dictionary:
	var answer := {"value": encode(value)};
	var output := _log.text_after(log_id);

	if (output != ""):
		answer["output"] = output;

	return Tool.ok(answer);


func _find_property(target: Variant, member: String) -> Dictionary:
	if (target is Object):
		for property: Dictionary in target.get_property_list():
			if (property["name"] == member):
				return property;

	return {};


func _find_method(target: Variant, member: String) -> Dictionary:
	var methods: Array = ClassDB.class_get_method_list(target) if (target is String) else target.get_method_list();

	for method: Dictionary in methods:
		if (method["name"] == member and (target is Object or method["flags"] & METHOD_FLAG_STATIC)):
			return method;

	return {};


func _unknown(target: Variant, kind: String, member: String) -> Dictionary:
	var type: String = target if (target is String) else target.get_class();

	return Tool.fail("%s has no %s '%s'. Look it up with engine_describe." % [type, kind, member]);


## Turns a JSON value into what a method argument or property needs. Returns Tool.ok(value) or Tool.fail().
func decode(value: Variant, rule: Dictionary, current: Variant) -> Dictionary:
	var type: int = rule["type"];

	if (value is String and _handles.has(value) and type in [TYPE_NIL, typeof(_handles[value])]):
		return _look_up(value) if (_handles[value] is Object) else Tool.ok(_handles[value]);

	match (type):
		TYPE_NIL:
			return _decode_any(value, rule["name"]);

		TYPE_OBJECT:
			return _decode_object(value, rule["name"]);

		TYPE_CALLABLE, TYPE_SIGNAL:
			return _decode_member(value, type, rule["name"]);

		TYPE_RID:
			return Tool.ok(RID()) if (value == null) else _needs(rule["name"], "the handle of a RID, or null");

		TYPE_ARRAY:
			return _decode_array(value, rule, current);

		TYPE_DICTIONARY:
			return _decode_any(value, rule["name"]) if (value is Dictionary) else _needs(rule["name"], "an object");

	if (PACKED_ITEMS.has(type)):
		return _decode_packed(value, type, rule["name"]);

	return Values.from_json(value, rule, current);


func _decode_any(value: Variant, name: String) -> Dictionary:
	if (value is Array):
		return _decode_items(value, TYPE_NIL, name);

	if (value is not Dictionary):
		return Tool.ok(value);

	if (value.size() == 2 and value.has("type") and value.has("value")):
		var type := _type_named(str(value["type"]));

		if (type == TYPE_NIL):
			return _needs(name, "a known type, not '%s'" % value["type"]);

		return decode(value["value"], {"name": name, "type": type}, null);

	var result := {};

	for key: Variant in value:
		var item := _decode_any(value[key], name);

		if (not item["ok"]):
			return item;

		result[key] = item["data"];

	return Tool.ok(result);


func _decode_object(value: Variant, name: String) -> Dictionary:
	if (value == null):
		return Tool.ok(null);

	var found := _find_target(value) if (value is String) else {"ok": false};

	return found if (found["ok"] and found["data"] is Object) else _needs(name, "an object. " + TARGET_HELP);


func _decode_member(value: Variant, type: int, name: String) -> Dictionary:
	var key := "method" if (type == TYPE_CALLABLE) else "signal";

	if (value is not Dictionary or not value.has("target") or value.get(key) is not String):
		return _needs(name, "{\"target\": ..., \"%s\": ...}" % key);

	var found := _decode_object(value["target"], name);

	if (not found["ok"] or found["data"] == null):
		return _needs(name, "an existing target");

	if (type == TYPE_CALLABLE):
		return Tool.ok(Callable(found["data"], value[key]));

	return Tool.ok(Signal(found["data"], value[key]));


func _decode_array(value: Variant, rule: Dictionary, current: Variant) -> Dictionary:
	if (value is not Array):
		return _needs(rule["name"], "an array");

	var is_typed: bool = rule.get("hint", PROPERTY_HINT_NONE) == PROPERTY_HINT_ARRAY_TYPE;
	var item_type := _type_named(rule["hint_string"]) if (is_typed) else TYPE_NIL;
	var items := _decode_items(value, item_type, rule["name"]);

	if (not items["ok"] or current is not Array):
		return items;

	# A copy of the current value keeps its element type.
	var array: Array = current.duplicate();
	array.assign(items["data"]);

	return Tool.ok(array);


func _decode_packed(value: Variant, type: int, name: String) -> Dictionary:
	if (type == TYPE_PACKED_BYTE_ARRAY and value is String):
		return Tool.ok(Marshalls.base64_to_raw(value));

	if (value is not Array):
		return _needs(name, "an array, or base64 text for bytes");

	var items := _decode_items(value, PACKED_ITEMS[type], name);

	return Tool.ok(type_convert(items["data"], type)) if (items["ok"]) else items;


func _decode_items(values: Array, type: int, name: String) -> Dictionary:
	var result := [];

	for value: Variant in values:
		var item := decode(value, {"name": name, "type": type}, null);

		if (not item["ok"]):
			return item;

		result.append(item["data"]);

	return Tool.ok(result);


func _needs(name: String, what: String) -> Dictionary:
	return Tool.fail("'%s' needs %s." % [name, what]);


static func _type_named(name: String) -> int:
	for type in TYPE_MAX:
		if (type_string(type) == name):
			return type;

	return TYPE_OBJECT if (ClassDB.class_exists(name)) else TYPE_NIL;


## Like Values.to_json, but what JSON cannot hold becomes a handle for later calls.
func encode(value: Variant) -> Variant:
	match (typeof(value)):
		TYPE_ARRAY:
			return value.map(encode);

		TYPE_DICTIONARY:
			var result := {};

			for key: Variant in value:
				result[str(key)] = encode(value[key]);

			return result;

		TYPE_OBJECT:
			return _encode_object(value) if (is_instance_valid(value)) else null;

		TYPE_RID, TYPE_CALLABLE, TYPE_SIGNAL:
			return {"handle": _keep(value), "type": type_string(typeof(value))};

	if (PACKED_ITEMS.has(typeof(value)) and value.size() > MAX_PACKED_ITEMS):
		return {"handle": _keep(value), "type": type_string(typeof(value)), "size": value.size()};

	return Values.to_json(value);


func _encode_object(value: Object) -> Dictionary:
	var result := {"handle": _keep(value), "class": value.get_class()};

	if (value is Node):
		result["name"] = str(value.name);
	elif (value is Resource and value.resource_path != ""):
		result["path"] = value.resource_path;

	return result;


func _keep(value: Variant) -> String:
	for handle in _handles:
		if (is_same(_handles[handle], value)):
			return handle;

	_last_handle += 1;
	var added := "@%d" % _last_handle;
	_handles[added] = value;

	if (_handles.size() > MAX_HANDLES):
		_handles.erase(_handles.keys()[0]);

	return added;


## For example "add_child(node: Node, force_readable_name: bool = false) -> void".
static func describe_method(method: Dictionary) -> String:
	var arguments: Array = method["args"];
	var defaults: Array = method["default_args"];
	var parts := PackedStringArray();

	for i in arguments.size():
		var text := "%s: %s" % [arguments[i]["name"], describe_type(arguments[i])];
		var default_index := i - (arguments.size() - defaults.size());

		if (default_index >= 0):
			text += " = %s" % var_to_str(Values.to_json(defaults[default_index]));

		parts.append(text);

	if (method["flags"] & METHOD_FLAG_VARARG):
		parts.append("...");

	return "%s(%s) -> %s" % [method["name"], ", ".join(parts), describe_type(method["return"], "void")];


static func describe_type(value: Dictionary, nothing := "Variant") -> String:
	if (value["class_name"] != &""):
		return value["class_name"];

	if (value["type"] == TYPE_NIL):
		return "Variant" if (value["usage"] & PROPERTY_USAGE_NIL_IS_VARIANT) else nothing;

	if (value["type"] == TYPE_ARRAY and value["hint"] == PROPERTY_HINT_ARRAY_TYPE):
		return "Array[%s]" % value["hint_string"];

	return type_string(value["type"]);
