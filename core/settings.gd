@tool
extends RefCounted;
## Port and token live in the user's own editor settings; "always allow" choices live per project in .godot.
## The environment variables are for automated tests and win over the settings.

const PORT := "godot_pilot/port";
const TOKEN := "godot_pilot/token";
const DEFAULT_PORT := 8790;
const METADATA_SECTION := "godot_pilot";
const METADATA_KEY := "always_allow";


static func prepare() -> void:
	var settings := EditorInterface.get_editor_settings();

	if (not settings.has_setting(PORT)):
		settings.set_setting(PORT, DEFAULT_PORT);

	settings.set_initial_value(PORT, DEFAULT_PORT, false);
	settings.add_property_info({
		"name": PORT,
		"type": TYPE_INT,
		"hint": PROPERTY_HINT_RANGE,
		"hint_string": "1024,65535",
	});

	if (not settings.has_setting(TOKEN) or settings.get_setting(TOKEN) == ""):
		new_token();


static func port() -> int:
	var override := OS.get_environment("GODOT_PILOT_PORT");

	if (override != ""):
		return override.to_int();

	return EditorInterface.get_editor_settings().get_setting(PORT);


static func token() -> String:
	var override := OS.get_environment("GODOT_PILOT_TOKEN");

	if (override != ""):
		return override;

	return EditorInterface.get_editor_settings().get_setting(TOKEN);


static func new_token() -> void:
	var value := Crypto.new().generate_random_bytes(24).hex_encode();
	EditorInterface.get_editor_settings().set_setting(TOKEN, value);


## Imports, exports and other headless runs must not open a port, unless a test asks for one.
static func should_serve() -> bool:
	return DisplayServer.get_name() != "headless" or OS.get_environment("GODOT_PILOT_PORT") != "";


static func load_always_allow() -> Dictionary[String, bool]:
	var result: Dictionary[String, bool] = {};

	var settings := EditorInterface.get_editor_settings();

	for name: String in settings.get_project_metadata(METADATA_SECTION, METADATA_KEY, []):
		result[name] = true;

	return result;


static func save_always_allow(names: Array) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(METADATA_SECTION, METADATA_KEY, names);
