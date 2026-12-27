@tool
extends RefCounted;
## Decides how a tab uses its space, so it fits a side dock, the bottom panel, the main screen or a window.

const WIDE_FROM := 480.0;


## True when parts belong side by side. It goes by size, because a floating window can have any shape.
static func is_wide(size: Vector2) -> bool:
	return size.x >= WIDE_FROM * EditorInterface.get_editor_scale() and size.x > size.y;
