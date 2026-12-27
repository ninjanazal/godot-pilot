extends SceneTree;
## Tests that need no editor. Run from the project folder:
## godot --headless --path . -s res://addons/godot_pilot/tests/run_tests.gd

const Activity := preload("../core/activity.gd");
const PermissionGate := preload("../core/permission_gate.gd");
const CodeRunner := preload("../core/code_runner.gd");
const EngineAccess := preload("../core/engine_access.gd");
const LogBuffer := preload("../core/log_buffer.gd");
const Tool := preload("../core/tool.gd");
const ToolRegistry := preload("../core/tool_registry.gd");
const ToolRunner := preload("../core/tool_runner.gd");
const HttpParser := preload("../server/http_parser.gd");
const McpProtocol := preload("../server/mcp_protocol.gd");
const ScenePaths := preload("../tools/scene_paths.gd");
const Values := preload("../tools/values.gd");

const TOKEN := "secret";
const BAD_ORIGINS: Array[String] = [
	"null",
	"https://evil.example",
	"http://localhost.evil.example",
	"http://127.0.0.1@evil.example",
];


class Caller:
	extends RefCounted;
	var cancelled := false;


var _failures := 0;
var _checks := 0;
var _writes := 0;
var _gate: PermissionGate;
var _protocol: McpProtocol;


func _initialize() -> void:
	_run.call_deferred();


func _run() -> void:
	_test_parser();
	_test_values();
	_test_every_type();
	_test_relative_paths();
	_create_server();
	await _test_access();
	await _test_modern();
	await _test_legacy();
	await _test_gate();
	await _test_code_runner();
	print("PILOT_TESTS_%s %d checks, %d failed" % ["OK" if (_failures == 0) else "FAILED", _checks, _failures]);
	quit(0 if (_failures == 0) else 1);


func _check(condition: bool, what: String) -> void:
	_checks += 1;

	if (not condition):
		_failures += 1;
		print("FAILED: ", what);


func _parse(text: String) -> HttpParser:
	var parser := HttpParser.new();
	parser.feed(text.to_utf8_buffer());

	return parser;


func _test_parser() -> void:
	var text := "POST /mcp?x=1 HTTP/1.1\r\nHost: a\r\nContent-Length: 4\r\n\r\n{é}";
	var parser := HttpParser.new();

	for byte in text.to_utf8_buffer():
		_check(parser.state == HttpParser.State.NEED_MORE, "still reading");
		parser.feed([byte]);

	_check(parser.state == HttpParser.State.READY, "byte by byte");
	_check(parser.path == "/mcp" and parser.headers["host"] == "a", "path and headers");
	_check(parser.body.get_string_from_utf8() == "{é}", "body in bytes, not characters");

	var two := _parse("POST / HTTP/1.1\r\nContent-Length: 1\r\n\r\nAPOST /b HTTP/1.1\r\n\r\n");
	_check(two.body.get_string_from_utf8() == "A", "first of two requests");
	_check(two.next() == HttpParser.State.READY and two.path == "/b", "second of two requests");

	var bad := {
		"GARBAGE\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nno colon\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nContent-Length: abc\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nContent-Length : 1\r\n\r\n": 400,
		"POST / HTTP/2\r\n\r\n": 505,
		"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n": 501,
		"POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n": 413,
		"POST / HTTP/1.1\r\nX: " + "a".repeat(HttpParser.MAX_HEADER_BYTES): 431,
	};

	for request: String in bad:
		_check(_parse(request).error_status == bad[request], "status %d for %s" % [bad[request], request.left(60)]);


func _test_values() -> void:
	var cases := [
		[[1, 2.5], TYPE_VECTOR2, Vector2(1, 2.5)],
		["Vector3(1, 2, 3)", TYPE_VECTOR3, Vector3(1, 2, 3)],
		["#ff0000", TYPE_COLOR, Color.RED],
		[3, TYPE_FLOAT, 3.0],
	];

	for case: Array in cases:
		var result := Values.from_json(case[0], {"name": "p", "type": case[1]}, null);
		_check(result["ok"] and result["data"] == case[2], "convert %s" % [case[0]]);

	for text: String in ["Object(Node)", "Resource(\"res://x.gd\")", "Vector3(1, 2, 3)", "nonsense"]:
		_check(not Values.from_json(text, {"name": "p", "type": TYPE_VECTOR2}, null)["ok"], "refuse %s" % text);

	for path: String in ["/etc/passwd", "res://../x.gd", "user://x.gd", "res://.godot/x.gd", "res://a.png"]:
		_check(Values.path_problem(path, ["gd"]) != "", "refuse path %s" % path);

	_check(Values.path_problem("res://a/b.gd", ["gd"]) == "", "accept a project path");


func _test_relative_paths() -> void:
	for case: Array in [["", "A/B", "A/B"], ["A/B", "A/C", "../C"], ["A/B", "", "../.."], ["A", "A", "."], ["A", "B/C", "../B/C"]]:
		var got := ScenePaths.relative(case[0].split("/", false), case[1].split("/", false));
		_check(got == case[2], "path from '%s' to '%s'" % [case[0], case[1]]);


## The coverage number counts on every type being possible as an argument.
func _test_every_type() -> void:
	var access := EngineAccess.new(LogBuffer.new(), get_root);
	var examples := {
		TYPE_NIL: {"type": "Vector2", "value": [1, 2]},
		TYPE_BOOL: true,
		TYPE_INT: 1,
		TYPE_FLOAT: 1.5,
		TYPE_STRING: "a",
		TYPE_STRING_NAME: "a",
		TYPE_NODE_PATH: "a/b",
		TYPE_OBJECT: "Input",
		TYPE_RID: access.encode(RenderingServer.canvas_create())["handle"],
		TYPE_CALLABLE: {"target": "Input", "method": "is_anything_pressed"},
		TYPE_SIGNAL: {"target": "Input", "signal": "joy_connection_changed"},
		TYPE_DICTIONARY: {"a": 1},
		TYPE_ARRAY: [1, "a"],
		TYPE_PACKED_BYTE_ARRAY: "AQI=",
		TYPE_PACKED_STRING_ARRAY: ["a"],
		TYPE_PACKED_VECTOR2_ARRAY: [[1, 2], [3, 4]],
		TYPE_PACKED_VECTOR3_ARRAY: [[1, 2, 3]],
		TYPE_PACKED_VECTOR4_ARRAY: [[1, 2, 3, 4]],
		TYPE_PACKED_COLOR_ARRAY: ["#ff0000"],
	};
	var sizes := {
		TYPE_VECTOR2: 2, TYPE_VECTOR2I: 2, TYPE_RECT2: 4, TYPE_RECT2I: 4, TYPE_VECTOR3: 3, TYPE_VECTOR3I: 3,
		TYPE_TRANSFORM2D: 6, TYPE_VECTOR4: 4, TYPE_VECTOR4I: 4, TYPE_PLANE: 4, TYPE_QUATERNION: 4, TYPE_AABB: 6,
		TYPE_BASIS: 9, TYPE_TRANSFORM3D: 12, TYPE_PROJECTION: 16, TYPE_COLOR: 4,
	};

	for type: int in sizes:
		examples[type] = range(1, sizes[type] + 1);

	for type in TYPE_MAX:
		var result := access.decode(examples.get(type, [1, 2]), {"name": "p", "type": type}, null);
		var wanted := TYPE_VECTOR2 if (type == TYPE_NIL) else type;
		_check(result["ok"] and typeof(result["data"]) == wanted, "pass a %s" % type_string(type));

	RenderingServer.free_rid(access.decode(examples[TYPE_RID], {"name": "p", "type": TYPE_RID}, null)["data"]);


func _create_server() -> void:
	var registry := ToolRegistry.new();
	var echo := registry.add("Test", "echo", _echo);
	echo.require("text", "string");
	echo.allow("count", "integer");

	var write := registry.add("Test", "write", _write);
	write.risk = Tool.Risk.ASK;

	var activity := Activity.new();
	_gate = PermissionGate.new();
	_protocol = McpProtocol.new(registry, ToolRunner.new(registry, _gate, activity), activity);
	_protocol.token = TOKEN;


func _echo(arguments: Dictionary) -> Dictionary:
	return Tool.ok(arguments["text"]);


func _write(_arguments: Dictionary) -> Dictionary:
	_writes += 1;

	return Tool.ok("written");


func _send(message: Variant, headers := {}, context: RefCounted = null) -> Dictionary:
	var all := {"host": "127.0.0.1:8790", "authorization": "Bearer " + TOKEN};
	all.merge(headers, true);
	var body := JSON.stringify(message).to_utf8_buffer();
	var reply: Dictionary = await _protocol.handle("POST", "/mcp", all, body, context);
	reply["json"] = McpProtocol.whole_numbers(JSON.parse_string(reply["body"])) if (reply["body"] != "") else {};

	return reply;


func _modern(method: String, params := {}, headers := {}) -> Dictionary:
	params["_meta"] = {
		"io.modelcontextprotocol/protocolVersion": "2026-07-28",
		"io.modelcontextprotocol/clientCapabilities": {},
	};
	var all := {"mcp-protocol-version": "2026-07-28", "mcp-method": method};

	if (params.has("name")):
		all["mcp-name"] = params["name"];

	all.merge(headers, true);

	return await _send({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}, all);


func _call(name: String, arguments := {}, context: RefCounted = null) -> Dictionary:
	var params := {"name": name, "arguments": arguments};

	return await _send({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params}, {}, context);


func _test_access() -> void:
	var ping := {"jsonrpc": "2.0", "id": 1, "method": "ping"};
	_check((await _send(ping))["status"] == 200, "accept a good request");
	_check((await _send(ping, {"origin": "http://localhost:3000"}))["status"] == 200, "accept a local origin");

	for origin: String in BAD_ORIGINS:
		_check((await _send(ping, {"origin": origin}))["status"] == 403, "refuse origin " + origin);

	_check((await _send(ping, {"host": "evil.example:8790"}))["status"] == 403, "refuse a rebound host");
	_check((await _send(ping, {"authorization": "Bearer wrong"}))["status"] == 401, "refuse a wrong token");
	_check((await _send(ping, {"authorization": ""}))["status"] == 401, "refuse no token");
	var get_reply: Dictionary = await _protocol.handle("GET", "/mcp", {"host": "localhost"}, [], null);
	_check(get_reply["status"] == 405, "refuse GET");
	_check((await _send([ping]))["status"] == 400, "refuse a batch");


func _test_modern() -> void:
	var discover: Dictionary = (await _modern("server/discover"))["json"]["result"];
	_check(discover["resultType"] == "complete" and "2026-07-28" in discover["supportedVersions"], "discover");
	var list: Dictionary = (await _modern("tools/list"))["json"]["result"];
	_check(list["tools"].size() == 2 and list.has("ttlMs") and list.has("cacheScope"), "modern list");
	var echo := await _modern("tools/call", {"name": "echo", "arguments": {"text": "hi"}});
	_check(echo["json"]["result"]["content"][0]["text"] == "hi", "modern call");
	_check(echo["json"]["id"] is int, "the id stays an integer");
	var mismatch := await _modern("tools/call", {"name": "echo"}, {"mcp-name": "write"});
	_check(mismatch["status"] == 400 and mismatch["json"]["error"]["code"] == -32020, "header mismatch");
	var encoded := {"mcp-name": "=?base64?%s?=" % Marshalls.utf8_to_base64("echo")};
	_check((await _modern("tools/call", {"name": "echo"}, encoded))["status"] == 200, "encoded header");
	_check((await _modern("nope"))["status"] == 404, "unknown method");
	var future := {"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {
		"_meta": {"io.modelcontextprotocol/protocolVersion": "2099-01-01"}}};
	var refused := await _send(future, {"mcp-protocol-version": "2099-01-01", "mcp-method": "tools/list"});
	_check(refused["status"] == 400 and refused["json"]["error"]["code"] == -32022, "unsupported version");


func _test_legacy() -> void:
	var hello := {"jsonrpc": "2.0", "id": "a", "method": "initialize", "params": {
		"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "Old", "version": "1"}}};
	var reply := await _send(hello);
	_check(reply["json"]["result"]["protocolVersion"] == "2025-06-18", "keep a supported version");
	_check(reply["json"]["id"] == "a" and reply["headers"].has("Mcp-Session-Id"), "initialize reply");
	hello["params"]["protocolVersion"] = "2024-11-05";
	reply = await _send(hello);
	_check(reply["json"]["result"]["protocolVersion"] == "2025-11-25", "offer the latest old version");

	reply = await _send({"jsonrpc": "2.0", "method": "notifications/initialized"});
	_check(reply["status"] == 202, "notification");

	var version := {"mcp-protocol-version": "2025-11-25"};
	var list := await _send({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}, version);
	_check(list["json"]["result"]["tools"].size() == 2, "legacy list");
	_check((await _call("echo", {}))["json"]["result"]["isError"], "missing argument");
	_check((await _call("echo", {"text": "a", "count": "1"}))["json"]["result"]["isError"], "wrong type");
	_check((await _call("echo", {"text": "a", "other": 1}))["json"]["result"]["isError"], "unknown argument");
	_check((await _call("nope"))["json"]["error"]["code"] == -32602, "unknown tool");


func _test_gate() -> void:
	_decide_next(true);
	_check(not (await _call("write"))["json"]["result"]["isError"] and _writes == 1, "allow");
	_decide_next(false);
	_check((await _call("write"))["json"]["result"]["isError"] and _writes == 1, "deny");

	_gate.timeout_msec = 30;
	process_frame.connect(_gate.tick);
	_check((await _call("write"))["json"]["result"]["isError"] and _writes == 1, "timeout denies");
	_gate.timeout_msec = 60_000;
	var caller := Caller.new();
	create_timer(0.05).timeout.connect(func() -> void: caller.cancelled = true);
	_check((await _call("write", {}, caller))["json"]["result"]["isError"] and _writes == 1, "hang-up denies");
	caller.cancelled = false;
	create_timer(0.05).timeout.connect(func() -> void: caller.cancelled = true);
	_check(await _gate.ask_question("Which color?", caller) == null, "a question ends when its agent hangs up");
	process_frame.disconnect(_gate.tick);

	_gate.pending_changed.connect(
		func() -> void: _gate.answer.call_deferred(_gate.pending[0], "blue"), CONNECT_ONE_SHOT);
	_check((await _gate.ask_question("Which color?", null)).answer == "blue", "the user answers a question");
	_decide_next(false);
	_check(await _gate.ask_question("Which color?", null) == null, "the user skips a question");

	_gate.set_always_allow("write", true);
	_check(not (await _call("write"))["json"]["result"]["isError"] and _writes == 2, "always allow");
	_gate.set_always_allow("write", false);
	_check(_gate.pending.is_empty(), "nothing left waiting");


func _test_code_runner() -> void:
	var log := LogBuffer.new();
	var good := await CodeRunner.run("await Engine.get_main_loop().process_frame\nreturn 7", log);
	_check(good["ok"] and good["data"]["returned"] == 7, "code may wait");
	_check(not (await CodeRunner.run("await Engine.get_main_loop().on_request_permissions_result", log, 50))["ok"], "code that waits forever is given up");


func _decide_next(allowed: bool) -> void:
	_gate.pending_changed.connect(
		func() -> void: _gate.decide.call_deferred(_gate.pending[0], allowed), CONNECT_ONE_SHOT);
