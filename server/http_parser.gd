@tool
extends RefCounted;
## Reads HTTP/1.1 requests from a byte stream that can arrive in any split.

enum State { NEED_MORE, READY, FAILED };

const MAX_HEADER_BYTES := 16 * 1024;
const MAX_BODY_BYTES := 8 * 1024 * 1024;

var state := State.NEED_MORE;
var error_status := 0;
var method := "";
var path := "";
## Names are lower case.
var headers: Dictionary[String, String] = {};
var body := PackedByteArray();
var wants_continue := false;

var _buffer := PackedByteArray();
var _body_length := -1;


func feed(bytes: PackedByteArray) -> State:
	_buffer.append_array(bytes);

	return _advance();


## Drops the request just handled and starts on what is left in the buffer.
func next() -> State:
	state = State.NEED_MORE;
	method = "";
	path = "";
	headers = {};
	body = PackedByteArray();
	wants_continue = false;
	_body_length = -1;

	return _advance();


## True when part of a request has arrived.
func is_partial() -> bool:
	return state == State.NEED_MORE and (_body_length >= 0 or not _buffer.is_empty());


func _advance() -> State:
	if (state != State.NEED_MORE):
		return state;

	if (_body_length < 0):
		var end := _find_header_end();

		if (end < 0):
			return _fail(431) if (_buffer.size() > MAX_HEADER_BYTES) else state;

		if (end > MAX_HEADER_BYTES):
			return _fail(431);

		var status := _parse_head(_buffer.slice(0, end).get_string_from_utf8());

		if (status != 0):
			return _fail(status);

		_buffer = _buffer.slice(end + 4);

	if (_buffer.size() >= _body_length):
		body = _buffer.slice(0, _body_length);
		_buffer = _buffer.slice(_body_length);
		state = State.READY;

	return state;


func _find_header_end() -> int:
	var from := _buffer.find(13);

	while (from >= 0 and from + 3 < _buffer.size()):
		if (_buffer[from + 1] == 10 and _buffer[from + 2] == 13 and _buffer[from + 3] == 10):
			return from;

		from = _buffer.find(13, from + 1);

	return -1;


func _parse_head(head: String) -> int:
	var lines := head.split("\r\n");
	var request := lines[0].split(" ");

	if (request.size() != 3 or request[0] == "" or not request[1].begins_with("/")):
		return 400;

	if (request[2] not in ["HTTP/1.1", "HTTP/1.0"]):
		return 505;

	method = request[0];
	path = request[1].get_slice("?", 0);

	for i in range(1, lines.size()):
		var colon := lines[i].find(":");

		if (colon < 1 or lines[i].substr(0, colon) != lines[i].substr(0, colon).strip_edges()):
			return 400;

		var key := lines[i].substr(0, colon).to_lower();

		# A repeated header is ambiguous for every header this server reads.
		if (headers.has(key) and key in ["content-length", "host", "origin", "authorization"]):
			return 400;

		headers[key] = lines[i].substr(colon + 1).strip_edges();

	if (headers.has("transfer-encoding")):
		return 501;

	var length: String = headers.get("content-length", "0");

	if (length.is_empty() or length.length() > 12):
		return 400;

	for character in length:
		if (character < "0" or character > "9"):
			return 400;

	_body_length = length.to_int();

	if (_body_length > MAX_BODY_BYTES):
		return 413;

	wants_continue = headers.get("expect", "").to_lower() == "100-continue";

	return 0;


func _fail(status: int) -> State:
	error_status = status;
	state = State.FAILED;

	return state;
