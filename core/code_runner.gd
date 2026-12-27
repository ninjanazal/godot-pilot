@tool
extends RefCounted;
## Compiles and runs a piece of GDScript, in the editor or in the game.

const EngineAccess := preload("engine_access.gd");
const LogBuffer := preload("log_buffer.gd");
const Tool := preload("tool.gd");
const Values := preload("../tools/values.gd");

const WRAPPER := "@tool\nextends RefCounted\n\n\nfunc run():\n%s\n%sreturn null\n";


static func run(code: String, log: LogBuffer, timeout_msec := EngineAccess.CALL_TIMEOUT_MSEC) -> Dictionary:
	# GDScript refuses mixed indentation, so the wrapper follows the code.
	var unit := "    " if (code.contains("\n ") or code.begins_with(" ")) else "\t";
	var script := GDScript.new();
	script.source_code = WRAPPER % [code.indent(unit), unit];
	var before := log.last_id();

	if (script.reload() != OK):
		return Tool.fail("The code does not compile (line numbers are 5 too high):\n" + log.text_after(before));

	var instance: RefCounted = script.new();
	var returned := await EngineAccess.call_in_time(instance.run, timeout_msec);

	if (returned.is_empty()):
		return Tool.fail(EngineAccess.TOO_LATE);

	return Tool.ok({"returned": Values.to_json(returned[0]), "output": log.text_after(before)});
