@tool
extends RefCounted;
## MCP over JSON-RPC. Speaks 2026-07-28 (no handshake) and the older versions that open with initialize.

const ToolRegistry := preload("../core/tool_registry.gd");
const ToolRunner := preload("../core/tool_runner.gd");
const Activity := preload("../core/activity.gd");

const PATH := "/mcp";
const MODERN := "2026-07-28";
const LEGACY: Array[String] = ["2025-11-25", "2025-06-18"];
const META_VERSION := "io.modelcontextprotocol/protocolVersion";
const META_CLIENT := "io.modelcontextprotocol/clientInfo";
const META_SERVER := "io.modelcontextprotocol/serverInfo";
const LOCAL_HOSTS: Array[String] = ["127.0.0.1", "localhost", "[::1]"];
const MAX_SESSIONS := 100;
const TTL_MSEC := 300_000;
const INSTRUCTIONS := (
	"Controls the Godot editor that has this project open. Scene edits go through the editor's undo history. "
	+"Writing files, saving scenes and running code wait for the user to allow them in the Godot Pilot window. "
	+"That window does not show your messages: call note to show your reasoning, and ask_user to ask something."
);

var token := "";
var server_info := {"name": "godot-pilot", "version": "0"};

var _registry: ToolRegistry;
var _runner: ToolRunner;
var _activity: Activity;
## Session id -> client name, for older clients that give their name only once.
var _sessions: Dictionary[String, String] = {};


func _init(registry: ToolRegistry, runner: ToolRunner, activity: Activity) -> void:
	_registry = registry;
	_runner = runner;
	_activity = activity;


func handle(
	method: String, path: String, headers: Dictionary, body: PackedByteArray, context: RefCounted
) -> Dictionary:
	if (not _is_local(headers)):
		return _http(403);

	if (path != PATH):
		return _http(404);

	if (method != "POST"):
		return _http(405, "", {"Allow": "POST"});

	if (token.is_empty() or headers.get("authorization", "") != "Bearer " + token):
		return _http(401, "", {"WWW-Authenticate": "Bearer"});

	var json := JSON.new();

	if (json.parse(body.get_string_from_utf8()) != OK):
		return _error(400, null, -32700, "Parse error");

	var message: Variant = whole_numbers(json.data);

	if (message is not Dictionary or message.get("jsonrpc") != "2.0" or message.get("method") is not String):
		return _error(400, null, -32600, "Expected one JSON-RPC 2.0 request");

	var params: Variant = message.get("params", {});

	if (params is not Dictionary):
		return _error(400, message.get("id"), -32602, "params must be an object");

	if (not message.has("id")):
		return _http(202);

	var id: Variant = message["id"];

	if (id is not String and id is not int):
		return _error(400, null, -32600, "id must be a string or an integer");

	return await _handle_request(id, message["method"], params, headers, context);


func _handle_request(
	id: Variant, method: String, params: Dictionary, headers: Dictionary, context: RefCounted
) -> Dictionary:
	var meta: Dictionary = params["_meta"] if (params.get("_meta") is Dictionary) else {};
	var header_version: String = headers.get("mcp-protocol-version", "");
	var modern: bool = meta.has(META_VERSION) or header_version == MODERN;

	if (modern):
		var problem := _check_modern(id, method, params, meta, headers);

		if (not problem.is_empty()):
			return problem;
	elif (header_version != "" and header_version not in LEGACY and method != "initialize"):
		return _unsupported(id, header_version);

	var client := _client_name(params, meta, headers);
	_activity.seen(client, method == "tools/call");

	match (method):
		"server/discover" when (modern):
			return _result(id, {
				"supportedVersions": [MODERN] + LEGACY,
				"capabilities": {"tools": {}},
				"instructions": INSTRUCTIONS,
				"ttlMs": TTL_MSEC,
				"cacheScope": "private",
			}, true);

		"initialize" when (not modern):
			return _initialize(id, params, client);

		"ping" when (not modern):
			return _result(id, {}, false);

		"tools/list":
			var list := {"tools": _registry.to_mcp()};

			if (modern):
				list["ttlMs"] = TTL_MSEC;
				list["cacheScope"] = "private";

			return _result(id, list, modern);

		"tools/call":
			return await _call_tool(id, params, client, modern, context);

	return _error(404 if (modern) else 200, id, -32601, "Method not found: " + method);


func _call_tool(
	id: Variant, params: Dictionary, client: String, modern: bool, context: RefCounted
) -> Dictionary:
	var tool: ToolRegistry.Tool = _registry.tools.get(str(params.get("name")));

	if (tool == null):
		return _error(200, id, -32602, "Unknown tool: %s" % params.get("name"));

	var arguments: Variant = params.get("arguments", {});

	if (arguments is not Dictionary):
		return _error(200, id, -32602, "arguments must be an object");

	var outcome: Dictionary = await _runner.run(tool , arguments, client, context);

	var content := [ {"type": "text", "text": outcome["text"]}];

	if (outcome.has("image")):
		var data := Marshalls.raw_to_base64(outcome["image"]);
		content.append({"type": "image", "data": data, "mimeType": "image/png"});

	return _result(id, {
		"content": content,
		"isError": outcome["is_error"],
	}, modern);


func _initialize(id: Variant, params: Dictionary, client: String) -> Dictionary:
	var asked: Variant = params.get("protocolVersion");
	var session := Crypto.new().generate_random_bytes(16).hex_encode();

	if (_sessions.size() >= MAX_SESSIONS):
		_sessions.erase(_sessions.keys()[0]);

	_sessions[session] = client;
	var reply := _result(id, {
		"protocolVersion": asked if (asked in LEGACY) else LEGACY[0],
		"capabilities": {"tools": {}},
		"serverInfo": server_info,
		"instructions": INSTRUCTIONS,
	}, false);
	reply["headers"]["Mcp-Session-Id"] = session;

	return reply;


func _check_modern(
	id: Variant, method: String, params: Dictionary, meta: Dictionary, headers: Dictionary
) -> Dictionary:
	var version: Variant = meta.get(META_VERSION, "");
	var header_version: String = headers.get("mcp-protocol-version", "");

	if (header_version != version):
		return _mismatch(id, "MCP-Protocol-Version", header_version, version);

	if (version != MODERN):
		return _unsupported(id, version);

	if (headers.get("mcp-method", "") != method):
		return _mismatch(id, "Mcp-Method", headers.get("mcp-method", ""), method);

	if (method == "tools/call"):
		var header_name := _decode_header(headers.get("mcp-name", ""));

		if (header_name != str(params.get("name"))):
			return _mismatch(id, "Mcp-Name", header_name, params.get("name"));

	return {};


func _decode_header(value: String) -> String:
	if (value.begins_with("=?base64?") and value.ends_with("?=")):
		return Marshalls.base64_to_utf8(value.trim_prefix("=?base64?").trim_suffix("?="));

	return value;


## The Host and Origin checks stop web pages from reaching the server through DNS rebinding.
func _is_local(headers: Dictionary) -> bool:
	if (_without_port(headers.get("host", "")) not in LOCAL_HOSTS):
		return false;

	if (not headers.has("origin")):
		return true;

	var origin: String = headers["origin"].to_lower();

	for scheme: String in ["http://", "https://"]:
		if (origin.begins_with(scheme)):
			return _without_port(origin.trim_prefix(scheme)) in LOCAL_HOSTS;

	return false;


func _without_port(host: String) -> String:
	var colon := host.rfind(":");

	if (colon > host.rfind("]") and host.substr(colon + 1).is_valid_int()):
		return host.substr(0, colon).to_lower();

	return host.to_lower();


func _client_name(params: Dictionary, meta: Dictionary, headers: Dictionary) -> String:
	var info: Variant = meta.get(META_CLIENT, params.get("clientInfo"));

	if (info is Dictionary and info.get("name") is String):
		return ("%s %s" % [info["name"], info.get("version", "")]).strip_edges().left(80);

	var session: String = headers.get("mcp-session-id", "");

	if (_sessions.has(session)):
		return _sessions[session];

	return headers.get("user-agent", "unknown agent").left(80);


## JSON has one number type and Godot reads it as float. Ids and integer arguments need int.
static func whole_numbers(value: Variant) -> Variant:
	if (value is float and value == floorf(value) and absf(value) < 9.0e15):
		return int(value);

	if (value is Array):
		return value.map(whole_numbers);

	if (value is Dictionary):
		var result := {};

		for key: Variant in value:
			result[key] = whole_numbers(value[key]);

		return result;

	return value;


func _result(id: Variant, result: Dictionary, modern: bool) -> Dictionary:
	if (modern):
		result["resultType"] = "complete";
		result["_meta"] = {META_SERVER: server_info};

	return _http(200, JSON.stringify({"jsonrpc": "2.0", "id": id, "result": result}));


func _error(status: int, id: Variant, code: int, message: String, data: Variant = null) -> Dictionary:
	var error := {"code": code, "message": message};

	if (data != null):
		error["data"] = data;

	return _http(status, JSON.stringify({"jsonrpc": "2.0", "id": id, "error": error}));


func _unsupported(id: Variant, requested: Variant) -> Dictionary:
	var data := {"supported": [MODERN] + LEGACY, "requested": requested};

	return _error(400, id, -32022, "Unsupported protocol version", data);


func _mismatch(id: Variant, header: String, found: Variant, expected: Variant) -> Dictionary:
	var text := "Header mismatch: %s header value '%s' does not match body value '%s'";

	return _error(400, id, -32020, text % [header, found, expected]);


func _http(status: int, body := "", headers := {}) -> Dictionary:
	return {"status": status, "body": body, "headers": headers};
