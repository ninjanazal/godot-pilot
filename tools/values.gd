@tool
extends RefCounted;
## Converts between Godot values and JSON, and checks project paths.

const Tool := preload("../core/tool.gd");

const NO_COLOR := Color(-1, -1, -1);
const VALUE_HELP := (
	"Numbers, strings and booleans as JSON. Vectors, colors and similar as an array of numbers "
	+ "or as Godot text, e.g. [1, 2, 3] or \"Vector3(1, 2, 3)\". Resources as a res:// path, or null to clear."
);


static func to_json(value: Variant) -> Variant:
	match (typeof(value)):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value;

		TYPE_FLOAT:
			return value if (is_finite(value)) else str(value);

		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(value);

		TYPE_ARRAY:
			return value.map(to_json);

		TYPE_DICTIONARY:
			var result := {};

			for key: Variant in value:
				result[str(key)] = to_json(value[key]);

			return result;

		TYPE_OBJECT:
			if (value is Resource and value.resource_path != ""):
				return value.resource_path;

			return "<%s>" % value.get_class() if (is_instance_valid(value)) else null;

	return var_to_str(value);


## Converts a JSON value for a property described by get_property_list().
## Returns Tool.ok(value) or Tool.fail().
static func from_json(value: Variant, property: Dictionary, current: Variant) -> Dictionary:
	var type: int = property["type"];
	var wrong := Tool.fail("'%s' needs a %s. %s" % [property["name"], type_string(type), VALUE_HELP]);

	match (type):
		TYPE_NIL:
			return Tool.ok(value);

		TYPE_BOOL:
			return Tool.ok(value) if (value is bool) else wrong;

		TYPE_INT:
			return Tool.ok(value) if (value is int) else wrong;

		TYPE_FLOAT:
			return Tool.ok(float(value)) if (value is int or value is float) else wrong;

		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			return Tool.ok(type_convert(value, type)) if (value is String) else wrong;

		TYPE_DICTIONARY:
			return Tool.ok(value) if (value is Dictionary) else wrong;

		TYPE_ARRAY:
			if (value is not Array):
				return wrong;

			var array: Array = current.duplicate() if (current is Array) else [];
			array.assign(value);

			return Tool.ok(array);

		TYPE_PACKED_STRING_ARRAY:
			return Tool.ok(PackedStringArray(value)) if (value is Array) else wrong;

		TYPE_OBJECT:
			return _resource(value, property);

	var parsed: Variant = _parse_text(value, type);

	return Tool.ok(parsed) if (typeof(parsed) == type) else wrong;


## Converts a set of values for the properties of one object.
static func convert_all(object: Object, values: Dictionary) -> Dictionary:
	if (values.is_empty()):
		return Tool.fail("values is empty.");

	var known := {};

	for property in object.get_property_list():
		known[property["name"]] = property;

	var converted := {};

	for name: String in values:
		if (not known.has(name)):
			return Tool.fail("%s has no property '%s'." % [object.get_class(), name]);

		var result := from_json(values[name], known[name], object.get(name));

		if (not result["ok"]):
			return result;

		converted[name] = result["data"];

	return Tool.ok(converted);


## Reads vectors, colors and other values made of numbers. Returns null when it cannot.
static func _parse_text(value: Variant, type: int) -> Variant:
	var text := "";

	if (value is Array):
		text = "%s(%s)" % [type_string(type), ", ".join(value.map(str))];
	elif (value is String):
		text = value;

	if (type == TYPE_COLOR and (text.is_valid_html_color() or Color.from_string(text, NO_COLOR) != NO_COLOR)):
		return Color.from_string(text, NO_COLOR);

	# str_to_var can also create objects that run code, so only plain numbers in brackets get through.
	var pattern := RegEx.create_from_string("^[A-Za-z0-9]+\\([-+0-9.eE,\\s]*\\)$");

	return str_to_var(text) if (pattern.search(text) != null) else null;


static func _resource(value: Variant, property: Dictionary) -> Dictionary:
	if (value == null):
		return Tool.ok(null);

	if (value is not String):
		return Tool.fail("'%s' needs a res:// path or null." % property["name"]);

	var problem := path_problem(value);

	if (problem != ""):
		return Tool.fail(problem);

	if (not ResourceLoader.exists(value)):
		return Tool.fail("No resource at %s." % value);

	var resource := load(value);

	if (resource == null):
		return Tool.fail("Could not load %s." % value);

	return Tool.ok(resource);


## Returns an empty string for a path inside the project.
static func path_problem(path: String, extensions: Array[String] = []) -> String:
	if (not path.begins_with("res://") or path != path.simplify_path() or path.contains("..")):
		return "Use a plain res:// path, not '%s'." % path;

	if (path.begins_with("res://.godot")):
		return "The .godot folder is off limits.";

	if (not extensions.is_empty() and path.get_extension().to_lower() not in extensions):
		return "Only these file types work here: %s." % ", ".join(extensions);

	return "";
