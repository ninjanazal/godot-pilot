@tool
extends RefCounted;
## Keeps NodePath properties and animation tracks right when a node is renamed or moved.

const STORED := PROPERTY_USAGE_STORAGE;

var _root: Node;
var _moved: Node;
var _new_place: PackedStringArray;


## new_place is where the moved node ends up: the names from the scene root down to it.
func _init(root: Node, moved: Node, new_place: PackedStringArray) -> void:
	_root = root;
	_moved = moved;
	_new_place = new_place;


## Adds the changes to the action that is being built. Returns how many there are.
func add_to(undo: EditorUndoRedoManager) -> int:
	var count := 0;

	for node: Node in [_root] + _root.find_children("*", "", true, false):
		if (node == _root or node.owner == _root):
			count += _add_properties(undo, node);

			if (node is AnimationMixer):
				count += _add_tracks(undo, node);

	return count;


func _add_properties(undo: EditorUndoRedoManager, node: Node) -> int:
	var count := 0;

	for property in node.get_property_list():
		if (property["type"] != TYPE_NODE_PATH or not property["usage"] & STORED):
			continue;

		var old: NodePath = node.get(property["name"]);
		var new := _update(node, old);

		if (new != old):
			undo.add_do_property(node, property["name"], new);
			undo.add_undo_property(node, property["name"], old);
			count += 1;

	return count;


func _add_tracks(undo: EditorUndoRedoManager, mixer: AnimationMixer) -> int:
	var base := mixer.get_node_or_null(mixer.root_node);
	var count := 0;

	if (base == null):
		return 0;

	for name in mixer.get_animation_list():
		var animation := mixer.get_animation(name);

		for track in animation.get_track_count():
			var old := animation.track_get_path(track);
			var new := _update(base, old);

			if (new != old):
				undo.add_do_method(animation, "track_set_path", track, new);
				undo.add_undo_method(animation, "track_set_path", track, old);
				count += 1;

	return count;


func _update(from: Node, path: NodePath) -> NodePath:
	if (path.is_empty() or path.is_absolute()):
		return path;

	var target := from.get_node_or_null(NodePath(path.get_concatenated_names()));

	if (target == null or (target != _root and not _root.is_ancestor_of(target))):
		return path;

	if (not _is_moved(target) and not _is_moved(from)):
		return path;

	var names := relative(_place(from), _place(target));

	if (str(path).begins_with("%")):
		# A unique name does not care where the node is, only what it is called.
		if (not target.unique_name_in_owner):
			return path;

		names = "%" + _place(target)[-1];

	var subnames := path.get_concatenated_subnames();

	return NodePath(names + (":" + subnames if (subnames != "") else ""));


func _is_moved(node: Node) -> bool:
	return node == _moved or _moved.is_ancestor_of(node);


## Where the node will be after the change.
func _place(node: Node) -> PackedStringArray:
	if (_is_moved(node)):
		return _new_place + names_between(_moved, node);

	return names_between(_root, node);


static func names_between(top: Node, node: Node) -> PackedStringArray:
	return PackedStringArray() if (node == top) else str(top.get_path_to(node)).split("/");


static func relative(from: PackedStringArray, to: PackedStringArray) -> String:
	var shared := 0;

	while (shared < mini(from.size(), to.size()) and from[shared] == to[shared]):
		shared += 1;

	var parts := PackedStringArray();
	parts.resize(from.size() - shared);
	parts.fill("..");
	parts.append_array(to.slice(shared));

	return "/".join(parts) if (not parts.is_empty()) else ".";
