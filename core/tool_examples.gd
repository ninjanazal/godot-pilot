@tool
extends RefCounted;
## One realistic request for every tool, shown when hovering it in the Coverage tab.

## Tool name -> arguments. The end to end test checks each against the rules of its tool.
const ARGUMENTS := {
	"scene_tree": {"max_depth": 3},
	"scene_open": {"path": "res://levels/level_1.tscn"},
	"scene_save": {},
	"node_get": {"node": "Player/Sprite", "names": ["position", "modulate"]},
	"node_set": {"node": "Player", "values": {"position": [120, 40], "visible": true}},
	"node_add": {"parent": "Player", "type": "Sprite2D", "name": "Shadow"},
	"node_remove": {"node": "Player/Shadow"},
	"node_rename": {"node": "Player/Sprite", "name": "Body"},
	"node_reparent": {"node": "Player/Camera", "parent": ".", "index": 0},
	"edit_undo": {},
	"edit_redo": {},
	"node_links": {"node": "Menu/StartButton"},
	"signal_connect": {"node": "Menu/StartButton", "signal": "pressed", "to": ".", "method": "_on_start"},
	"signal_disconnect": {
		"node": "Menu/StartButton",
		"signal": "pressed",
		"to": ".",
		"method": "_on_start",
	},
	"group_add": {"node": "Enemy", "group": "enemies"},
	"group_remove": {"node": "Enemy", "group": "enemies"},
	"resource_edit": {
		"node": "Player/Shape",
		"property": "shape",
		"type": "CircleShape2D",
		"values": {"radius": 16},
	},
	"resource_save": {
		"path": "res://materials/red.tres",
		"type": "StandardMaterial3D",
		"values": {"albedo_color": "#ff0000"},
	},
	"code_read": {"path": "res://player.gd", "from_line": 1, "to_line": 40},
	"code_write": {"path": "res://hello.gd", "content": "extends Node\n\nfunc _ready():\n\tprint(\"Hello\")\n"},
	"code_check": {"path": "res://player.gd"},
	"code_open": {"path": "res://player.gd", "line": 12},
	"code_run": {"code": "return Engine.get_frames_per_second()", "where": "game"},
	"run_play": {"target": "custom", "scene": "res://levels/level_1.tscn"},
	"run_stop": {},
	"run_status": {},
	"game_tree": {"node": "Main/Player", "depth": 2},
	"game_screenshot": {"max_width": 800},
	"game_input": {"action": "ui_accept", "hold_msec": 200},
	"logs_read": {"source": "game", "level": "error", "limit": 20},
	"monitors_read": {"seconds": 5},
	"breakpoint_set": {"path": "res://player.gd", "line": 14},
	"breakpoint_condition": {"path": "res://player.gd", "line": 14, "condition": "health < 10"},
	"breakpoint_clear": {"path": "res://player.gd", "line": 14},
	"breakpoint_list": {},
	"debug_stack": {},
	"debug_evaluate": {"expressions": ["velocity.length()", "items.size()"], "frame": 0},
	"debug_continue": {},
	"debug_step": {"kind": "into"},
	"debug_pause": {},
	"engine_search": {"query": "screenshot", "limit": 10},
	"engine_describe": {"class": "AnimationPlayer"},
	"engine_get": {"target": "Engine", "property": "max_fps"},
	"engine_set": {"target": "Engine", "property": "max_fps", "value": 60, "where": "game"},
	"engine_call": {"target": "Input", "method": "is_key_pressed", "arguments": [32], "where": "game"},
	"note": {"text": "I will add the menu first, then connect its buttons."},
	"ask_user": {"question": "Should the player start with full health?"},
};


## The request as an agent sends it.
static func describe(tool_name: String) -> String:
	var request := {"name": tool_name, "arguments": ARGUMENTS.get(tool_name, {})};

	return "Example request\n" + JSON.stringify(request, "  ", false);
