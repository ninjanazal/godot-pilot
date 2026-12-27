@tool
extends Node;
## A small HTTP server on 127.0.0.1. It only moves requests and replies.
## The protocol object gives them meaning.

const HttpParser := preload("http_parser.gd");

const ADDRESS := "127.0.0.1";
const MAX_CONNECTIONS := 32;
const PARTIAL_TIMEOUT_MSEC := 15_000;
const IDLE_TIMEOUT_MSEC := 120_000;
const REASONS := {
	200: "OK",
	202: "Accepted",
	400: "Bad Request",
	401: "Unauthorized",
	403: "Forbidden",
	404: "Not Found",
	405: "Method Not Allowed",
	408: "Request Timeout",
	413: "Content Too Large",
	431: "Request Header Fields Too Large",
	501: "Not Implemented",
	505: "HTTP Version Not Supported",
};


## Handed to the protocol, so a waiting call can notice that its caller left.
class Context:
	extends RefCounted;
	var cancelled := false;


class Connection:
	extends RefCounted;
	var peer: StreamPeerTCP;
	var parser := HttpParser.new();
	var context: Context;
	var outgoing := PackedByteArray();
	var last_msec := Time.get_ticks_msec();
	var continue_sent := false;
	var close_after_send := false;


## Has handle(method, path, headers, body, context) -> {"status", "headers", "body"}.
var protocol: RefCounted;

var _server := TCPServer.new();
var _connections: Array[Connection] = [];


func start(port: int) -> Error:
	stop();

	return _server.listen(port, ADDRESS);


func stop() -> void:
	_server.stop();

	for connection in _connections:
		_drop(connection);

	_connections.clear();


func is_listening() -> bool:
	return _server.is_listening();


func _process(_delta: float) -> void:
	while (_server.is_listening() and _server.is_connection_available()):
		var connection := Connection.new();
		connection.peer = _server.take_connection();

		if (_connections.size() >= MAX_CONNECTIONS):
			connection.peer.disconnect_from_host();
			continue;

		connection.peer.set_no_delay(true);
		_connections.append(connection);

	for connection: Connection in _connections.duplicate():
		if (not _serve(connection)):
			_drop(connection);
			_connections.erase(connection);


## Returns false when the connection is finished.
func _serve(connection: Connection) -> bool:
	connection.peer.poll();

	if (connection.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED):
		return false;

	var available := connection.peer.get_available_bytes();

	if (available > 0):
		var received := connection.peer.get_data(available);

		if (received[0] != OK):
			return false;

		connection.last_msec = Time.get_ticks_msec();
		connection.parser.feed(received[1]);

	if (not _flush(connection)):
		return false;

	if (connection.close_after_send):
		return not connection.outgoing.is_empty();

	if (connection.context != null):
		return true;

	match (connection.parser.state):
		HttpParser.State.FAILED:
			_reply_and_close(connection, connection.parser.error_status);

		HttpParser.State.READY:
			_dispatch(connection);

		HttpParser.State.NEED_MORE:
			if (connection.parser.wants_continue and not connection.continue_sent):
				connection.continue_sent = true;
				connection.outgoing.append_array("HTTP/1.1 100 Continue\r\n\r\n".to_ascii_buffer());

			var idle := Time.get_ticks_msec() - connection.last_msec;

			if (connection.parser.is_partial() and idle > PARTIAL_TIMEOUT_MSEC):
				_reply_and_close(connection, 408);
			elif (idle > IDLE_TIMEOUT_MSEC):
				return false;

	return true;


func _dispatch(connection: Connection) -> void:
	var parser := connection.parser;
	var context := Context.new();
	connection.context = context;
	var close: bool = parser.headers.get("connection", "").to_lower() == "close";
	var reply: Dictionary = await protocol.handle(
		parser.method,
		parser.path,
		parser.headers,
		parser.body,
		context,
	);

	if (context.cancelled):
		return;

	_queue(connection, reply["status"], reply["headers"], reply["body"], close);
	connection.context = null;
	connection.continue_sent = false;
	connection.last_msec = Time.get_ticks_msec();
	parser.next();


func _reply_and_close(connection: Connection, status: int) -> void:
	_queue(connection, status, {}, "", true);


func _queue(connection: Connection, status: int, headers: Dictionary, body: String, close: bool) -> void:
	var bytes := body.to_utf8_buffer();
	var head := "HTTP/1.1 %d %s\r\n" % [status, REASONS.get(status, "Error")];
	head += "Content-Length: %d\r\n" % bytes.size();

	if (not bytes.is_empty()):
		head += "Content-Type: application/json\r\n";

	for key: String in headers:
		head += "%s: %s\r\n" % [key, headers[key]];

	head += "Connection: %s\r\n\r\n" % ("close" if (close) else "keep-alive");
	connection.outgoing.append_array(head.to_utf8_buffer());
	connection.outgoing.append_array(bytes);
	connection.close_after_send = close;
	_flush(connection);


func _flush(connection: Connection) -> bool:
	if (connection.outgoing.is_empty()):
		return true;

	var sent := connection.peer.put_partial_data(connection.outgoing);

	if (sent[0] != OK):
		return false;

	connection.outgoing = connection.outgoing.slice(sent[1]);

	return true;


func _drop(connection: Connection) -> void:
	if (connection.context != null):
		connection.context.cancelled = true;

	connection.peer.disconnect_from_host();
