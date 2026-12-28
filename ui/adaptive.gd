@tool
extends RefCounted;
## Decides how a tab uses its space, so it fits a window of any shape.

const WIDE_FROM := 480.0;


## True when parts belong side by side. It goes by size, because the window can have any shape.
static func is_wide(size: Vector2) -> bool:
	return size.x >= WIDE_FROM * EditorInterface.get_editor_scale() and size.x > size.y;
