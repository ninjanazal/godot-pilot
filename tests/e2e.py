#!/usr/bin/env python3
"""Drives a real editor over HTTP, in a temporary project with its own editor settings.

Usage: e2e.py <godot binary> [--screenshots <folder>]
Headless by default. Screenshots need a display and open an editor window for a few seconds.
"""
import base64
import http.client
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import traceback

ADDON = pathlib.Path(__file__).resolve().parent.parent
TOKEN = "e2e-token"

PROJECT = """config_version=5
[application]
config/name="Pilot E2E"
run/main_scene="res://main.tscn"
config/features=PackedStringArray("4.8")
[autoload]
Early="*res://early.gd"
GodotPilotRuntime="*res://addons/godot_pilot/runtime/pilot_runtime.gd"
[editor]
run/main_run_args="--headless"
[editor_plugins]
enabled=PackedStringArray("res://addons/godot_pilot/plugin.cfg", "res://addons/driver/plugin.cfg")
"""
SCENE = """[gd_scene format=3]
[ext_resource type="Script" path="res://main.gd" id="1"]
[sub_resource type="Animation" id="move"]
tracks/0/type = "value"
tracks/0/path = NodePath("Box:position")
tracks/0/keys = {"times": PackedFloat32Array(0), "transitions": PackedFloat32Array(1), "update": 0, "values": [Vector2(0, 0)]}
[sub_resource type="AnimationLibrary" id="lib"]
_data = {&"move": SubResource("move")}
[node name="Main" type="Node2D"]
script = ExtResource("1")
[node name="Box" type="Node2D" parent="."]
position = Vector2(10, 20)
[node name="Leaf" type="Sprite2D" parent="Box"]
[node name="Other" type="Node2D" parent="."]
position = Vector2(100, 0)
[node name="Follow" type="RemoteTransform2D" parent="Other"]
remote_path = NodePath("../../Box/Leaf")
[node name="Shape" type="CollisionShape2D" parent="."]
[node name="Player" type="AnimationPlayer" parent="."]
libraries/ = SubResource("lib")
"""
SCRIPT = """extends Node2D;
var count := 0;


func _process(_delta: float) -> void:
\tcount += 1;

\tif (count % 20 == 0):
\t\twork(count);


func work(value: int) -> void:
\tvar twice := value * 2;
\tprint("work ", twice);


func slow() -> int:
\tawait get_tree().create_timer(0.2).timeout;

\treturn 7;
"""
BREAK_LINE = 14
# Plays the user: presses the plugin's own buttons, takes screenshots, and turns the plugin off.
DRIVER = """@tool
extends EditorPlugin;


func _process(_delta: float) -> void:
\tif (not FileAccess.file_exists("res://command.txt")):
\t\treturn;

\tvar words := FileAccess.get_file_as_string("res://command.txt").split(" ");
\tvar dock := _find_dock();

\t# The dock shows the button a moment after the call arrives, so try again on the next frame.
\tvar wanted: String = {"press": words[-1], "answer": "AnswerText", "type": "AnswerText"}.get(words[0], "");

\tif (wanted != "" and dock.find_child(wanted, true, false) == null):
\t\treturn;

\tDirAccess.remove_absolute("res://command.txt");

\tmatch (words[0]):
\t\t"press":
\t\t\tdock.find_child(words[1], true, false).pressed.emit();

\t\t"answer":
\t\t\tdock.find_child("AnswerText", true, false).text_submitted.emit(words[1]);

\t\t"coverage":
\t\t\t_answer(_list_coverage(dock));

\t\t"examples":
\t\t\tvar examples: Dictionary = load("res://addons/godot_pilot/core/tool_examples.gd").ARGUMENTS;
\t\t\tvar tools: Dictionary = dock.coverage._registry.tools;
\t\t\tvar wrong := examples.keys().filter(func(key: String) -> bool: return not tools.has(key));

\t\t\tfor key: String in tools:
\t\t\t\tif (not examples.has(key) or tools[key].check_arguments(examples[key]) != ""):
\t\t\t\t\twrong.append(key);

\t\t\tvar item: TreeItem = dock.coverage.tree.get_root().get_child(1).get_child(0);
\t\t\t_answer({"wrong": wrong, "tooltip": item.get_tooltip_text(0)});

\t\t"all":
\t\t\tvar tab: Control = dock.coverage;
\t\t\tvar states := [];
\t\t\tvar note := func() -> void: states.append([tab._gate.always_allow.size(), tab._ask_all.disabled, tab._allow_all.disabled]);
\t\t\tnote.call();
\t\t\ttab._confirm_allow_all();
\t\t\tnote.call();
\t\t\ttab._confirmation.get_ok_button().pressed.emit();
\t\t\tnote.call();
\t\t\ttab._ask_all.pressed.emit();
\t\t\tnote.call();
\t\t\t_answer(states);

\t\t"untick":
\t\t\tvar scene: TreeItem = dock.coverage.tree.get_root().get_child(1);
\t\t\tvar found: TreeItem = scene.get_children().filter(
\t\t\t\tfunc(item: TreeItem) -> bool: return item.get_metadata(0) == words[1])[0];
\t\t\tvar before := found.is_checked(1);
\t\t\tscene.collapsed = true;
\t\t\tdock.live._gate.set_always_allow(words[1], true);
\t\t\t_answer([before, found.is_checked(1), scene.collapsed]);
\t\t\tdock.live._gate.set_always_allow(words[1], false);
\t\t\tscene.collapsed = false;

\t\t"type":
\t\t\tdock.find_child("AnswerText", true, false).text = words[1];

\t\t"typed":
\t\t\t_answer(dock.find_child("AnswerText", true, false).text);

\t\t"measure":
\t\t\tdock.coverage.measure();
\t\t\tvar report: RefCounted = dock.coverage.report;
\t\t\t_answer({"percent": report.percent(), "reached": report.reached, "total": report.total, "kinds": report.kinds,
\t\t\t\t"missing": report.areas.values().map(func(area: RefCounted) -> Array: return area.missing)});

\t\t"disable":
\t\t\tEditorInterface.set_plugin_enabled("res://addons/godot_pilot/plugin.cfg", false);
\t\t\tawait get_tree().create_timer(0.5).timeout;
\t\t\t_answer(_find_dock() == null and _find_button() == null);

\t\t"button":
\t\t\tvar button := _find_button();
\t\t\t_answer({"state": button.state, "text": button.text, "tooltip": button.tooltip_text, "open": dock.visible,
\t\t\t\t"last": button.get_index() == button.get_parent().get_child_count() - 1});

\t\t"forget":
\t\t\tfor client in dock.agents._activity.clients:
\t\t\t\tdock.agents._activity.clients[client]["last_msec"] -= 6 * 60 * 1000;

\t\t\tdock.agents._activity.clients_changed.emit();
\t\t\t_answer(true);

\t\t"open":
\t\t\t_find_button().pressed.emit();
\t\t\tawait get_tree().create_timer(0.4).timeout;
\t\t\t_answer({"open": dock.visible, "tab": dock.tabs.current_tab});

\t\t"window":
\t\t\tvar editor := _find_button().get_window();
\t\t\tvar middle := Rect2(dock.position, dock.size).get_center();
\t\t\tvar report := {"size": [dock.size.x, dock.size.y], "resizable": not dock.unresizable,
\t\t\t\t"off_center": middle.distance_to(Rect2(editor.position, editor.size).get_center()),
\t\t\t\t"columns": 1 if (dock.live.vertical and dock.coverage.vertical and dock.agents._box.vertical) else 2};
\t\t\teditor.grab_focus();
\t\t\tawait get_tree().create_timer(2.0).timeout;
\t\t\treport["stays"] = dock.visible;
\t\t\treport["editor_focused"] = editor.has_focus();
\t\t\tdock.size = Vector2i(600, 500);
\t\t\tawait get_tree().create_timer(0.3).timeout;
\t\t\tdock.hide();
\t\t\t_find_button().pressed.emit();
\t\t\tawait get_tree().create_timer(0.3).timeout;
\t\t\treport["kept"] = [dock.size.x, dock.size.y];
\t\t\tdock.size = Vector2i(report["size"][0], report["size"][1]);
\t\t\t_answer(report);

\t\t"close":
\t\t\tvar escape := InputEventAction.new();
\t\t\tescape.action = "ui_cancel";
\t\t\tescape.pressed = true;
\t\t\tdock.window_input.emit(escape);
\t\t\t_answer(true);

\t\t"enable":
\t\t\tEditorInterface.set_plugin_enabled("res://addons/godot_pilot/plugin.cfg", true);
\t\t\t_answer(true);

\t\t"shot":
\t\t\tdock.tabs.current_tab = words[1].to_int();
\t\t\tawait get_tree().create_timer(0.4).timeout;
\t\t\tdock.get_viewport().get_texture().get_image().save_png(words[2]);
\t\t\t_answer(true);

\t\t"look":
\t\t\tvar settings := EditorInterface.get_editor_settings();
\t\t\tsettings.set_setting("interface/theme/color_preset", "Custom");
\t\t\tsettings.set_setting("interface/theme/accent_color", Color.RED);

\t\t\t# The editor makes its new theme some frames later. Give up after a while, so that a failure is reported.
\t\t\tfor i in 40:
\t\t\t\tif (EditorInterface.get_editor_theme().get_color("accent_color", "Editor") == Color.RED):
\t\t\t\t\tbreak;

\t\t\t\tawait get_tree().create_timer(0.2).timeout;

\t\t\tawait get_tree().process_frame;
\t\t\tvar fill: StyleBoxFlat = dock.coverage._bar.get_theme_stylebox("fill");
\t\t\t_answer(fill.bg_color.to_html(false));

\t\t"filter":
\t\t\tdock.coverage.measure();
\t\t\tdock.coverage._filter.text = words[1];
\t\t\tdock.coverage._apply_filter();
\t\t\tvar shown := [];

\t\t\tfor area in dock.coverage.tree.get_root().get_children():
\t\t\t\tfor item in area.get_children():
\t\t\t\t\tif (area.visible and item.visible):
\t\t\t\t\t\tshown.append(item.get_text(0));

\t\t\t_answer(shown);

\t\t"quit":
\t\t\tget_tree().quit();


func _find_dock() -> Window:
\treturn EditorInterface.get_base_control().find_child("GodotPilot", true, false);


func _find_button() -> Button:
\treturn EditorInterface.get_base_control().find_child("GodotPilotButton", true, false);


func _list_coverage(dock: Window) -> Array:
\tvar names := [];

\tfor area in dock.coverage.tree.get_root().get_children():
\t\tfor item in area.get_children():
\t\t\tif (item.get_metadata(0) is String):
\t\t\t\tnames.append(item.get_metadata(0));

\treturn names;


func _answer(value: Variant) -> void:
\tvar file := FileAccess.open("res://answer.txt", FileAccess.WRITE);
\tfile.store_string(JSON.stringify(value));
"""

failures = 0
START = time.monotonic()


def check(condition, what):
    global failures
    print(f"{time.monotonic() - START:5.1f}s {'ok    ' if condition else 'FAILED'} {what}", flush=True)
    failures += not condition


def check_equal(value, expected, what):
    check(value == expected, what if value == expected else f"{what}: got {value!r}")


def wait_for(condition, seconds, what):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = condition()
        if value:
            return value
        time.sleep(0.05)
    raise TimeoutError(what)


class Editor:
    def __init__(self, godot, folder, windowed):
        self.folder = folder
        self.project = folder / "project"
        (self.project / "addons/driver").mkdir(parents=True)
        shutil.copytree(ADDON, self.project / "addons/godot_pilot", ignore=shutil.ignore_patterns(".git"))
        self.write("project.godot", PROJECT.replace('run/main_run_args="--headless"', "") if windowed else PROJECT)
        self.write("main.tscn", SCENE)
        self.write("main.gd", SCRIPT)
        self.write("early.gd", "extends Node\n")
        self.write("addons/driver/driver.gd", DRIVER)
        self.write("addons/driver/plugin.cfg",
                   '[plugin]\nname="Driver"\ndescription=""\nauthor=""\nversion="1"\nscript="driver.gd"\n')
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            self.port = probe.getsockname()[1]
        env = dict(os.environ, GODOT_PILOT_PORT=str(self.port), GODOT_PILOT_TOKEN=TOKEN)
        for name in ("CONFIG", "DATA", "CACHE"):
            env[f"XDG_{name}_HOME"] = str(folder / name.lower())
        head = [godot] + ([] if windowed else ["--headless"])
        self.log = open(folder / "editor.log", "w+")
        self.process = subprocess.Popen(head + ["--editor", "--path", self.project, "res://main.tscn"],
                                        env=env, stdout=self.log, stderr=self.log,
                                        start_new_session=True)

    def wait_until_ready(self):
        # A window with an empty shader cache starts much slower than a headless editor.
        wait_for(self.is_open_or_broken, 60, "the server to open its port")
        # The port opens before the editor has finished loading the scene.
        wait_for(lambda: self.must("scene_tree")["edited_scene"], 20, "the scene to open")

    def is_open_or_broken(self):
        if self.process.poll() is not None or "SCRIPT ERROR" in (self.folder / "editor.log").read_text():
            raise RuntimeError("the editor or the addon failed to start")
        return self.is_open()

    def write(self, name, text):
        (self.project / name).write_text(text)

    def read(self, name):
        return (self.project / name).read_text()

    def is_open(self):
        with socket.socket() as probe:
            return probe.connect_ex(("127.0.0.1", self.port)) == 0

    def request(self, method, params=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=60)
        meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientInfo": {"name": "e2e", "version": "1"},
                "io.modelcontextprotocol/clientCapabilities": {}}
        params = dict(params or {}, _meta=meta)
        headers = {"Authorization": "Bearer " + TOKEN, "Content-Type": "application/json",
                   "Accept": "application/json, text/event-stream", "MCP-Protocol-Version": "2026-07-28",
                   "Mcp-Method": method}
        if "name" in params:
            headers["Mcp-Name"] = params["name"]
        connection.request("POST", "/mcp", json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}), headers)
        reply = json.loads(connection.getresponse().read())
        connection.close()
        return reply["result"]

    def call(self, tool, **arguments):
        result = self.request("tools/call", {"name": tool, "arguments": arguments})
        text = result["content"][0]["text"]
        try:
            text = json.loads(text)
        except ValueError:
            pass
        return not result["isError"], text

    def must(self, tool, **arguments):
        good, data = self.call(tool, **arguments)
        if not good:
            check(False, f"{tool} {arguments}: {data}")
        return data

    def command(self, text, answer=False):
        self.write("command.part", text)
        os.replace(self.project / "command.part", self.project / "command.txt")
        if answer:
            path = self.project / "answer.txt"
            wait_for(lambda: path.exists() and path.stat().st_size, 10, "an answer to " + text)
            data = json.loads(path.read_text())
            path.unlink()
            return data


def names(node):
    return [node["path"]] + [name for child in node.get("children", []) for name in names(child)]


def test_scene(editor):
    paths = lambda: names(editor.must("scene_tree")["root"])
    before = paths()
    check(before == [".", "Box", "Box/Leaf", "Other", "Other/Follow", "Shape", "Player"], "read the scene tree")
    editor.must("node_add", parent="Box", type="Label", name="Hello")
    check("Box/Hello" in paths(), "add a node")
    editor.must("edit_undo")
    check(paths() == before, "undo the added node")
    editor.must("edit_redo")
    check("Box/Hello" in paths(), "redo it")
    editor.must("node_set", node="Box/Hello", values={"text": "Hi", "position": [3, 4], "modulate": "#ff0000"})
    got = editor.must("node_get", node="Box/Hello")["properties"]
    check(got["text"] == "Hi" and got["modulate"] == "Color(1, 0, 0, 1)", "set and read properties")
    check(not editor.call("node_set", node="Box", values={"position": "Object(Node)"})[0], "refuse an object as text")
    editor.must("node_rename", node="Box/Hello", name="Title")
    check("Box/Title" in paths(), "rename")
    editor.must("node_reparent", node="Box", parent="Other")
    moved = editor.must("node_get", node="Other/Box", names=["position"])["properties"]
    check(moved["position"] == "Vector2(-90, 20)" and "Other/Box/Leaf" in paths(), "reparent keeps the place on screen")
    editor.must("edit_undo")
    editor.must("node_remove", node="Box")
    check("Box" not in paths() and "Box/Leaf" not in paths(), "remove a branch")
    editor.must("edit_undo")
    check(paths()[:5] == [".", "Box", "Box/Leaf", "Box/Title", "Other"], "undo restores the branch in place")
    editor.command("press Allow")
    editor.must("scene_save")
    saved = editor.read("main.tscn")
    check(all(f'name="{name}"' in saved for name in ("Box", "Leaf", "Title")), "save keeps every restored node")
    check("position = Vector2(10, 20)" in saved, "undo restores the position")


def test_links(editor):
    follow = lambda: editor.must("node_get", node="Other/Follow", names=["remote_path"])["properties"]["remote_path"]
    before = follow()
    renamed = editor.must("node_rename", node="Box", name="Crate")
    check_equal(renamed, {"path": "Crate", "updated_paths": 2}, "a rename updates path and track")
    check(follow() == "../../Crate/Leaf", "the path follows the new name")
    editor.must("edit_undo")
    check(follow() == before, "undo restores the path")
    editor.must("node_reparent", node="Box", parent="Other")
    check(follow() == "../Box/Leaf", "the path follows a move")
    editor.must("edit_undo")
    check(follow() == before, "undo restores the path after a move")

    link = dict(node="Box", signal="visibility_changed", to=".", method="slow")
    editor.must("signal_connect", **link)
    connected = lambda: editor.must("node_links", node="Box")["signals"]["visibility_changed"]
    check(connected() == [{"to": ".", "method": "slow"}], "connect a signal")
    check(not editor.call("signal_connect", **dict(link, method="nope"))[0], "refuse a missing method")
    editor.must("signal_disconnect", **link)
    editor.must("edit_undo")
    check(len(connected()) == 1, "undo a disconnect")
    editor.must("group_add", node="Box", group="boxes")
    check(editor.must("node_links", node="Box")["groups"] == ["boxes"], "add to a group")

    editor.must("resource_edit", node="Shape", property="shape", type="CircleShape2D", values={"radius": 5})
    editor.must("resource_edit", node="Shape", property="shape", values={"radius": 8})
    shape = lambda: editor.must("engine_get", target="node:Shape", property="shape")["value"]
    radius = lambda: editor.must("engine_get", target=shape()["handle"], property="radius")["value"]
    check(radius() == 8, "create and change a resource")
    editor.must("edit_undo")
    check(radius() == 5, "undo a resource change")
    check(not editor.call("resource_edit", node="Shape", property="shape", type="Gradient")[0] and radius() == 5,
          "refuse the wrong kind of resource")
    editor.command("press Allow")
    editor.must("resource_save", path="res://new/round.tres", type="CircleShape2D", values={"radius": 3})
    check("radius = 3.0" in editor.read("new/round.tres"), "save a resource file")
    editor.command("press Allow")
    editor.must("scene_save")
    saved = editor.read("main.tscn")
    check('method="slow"' in saved and 'groups=["boxes"]' in saved and "radius = 5.0" in saved,
          "signal, group and resource are saved with the scene")

    editor.command("answer blue")
    check(editor.must("ask_user", question="Which color?") == {"answer": "blue"}, "the user answers in the dock")


def test_code(editor):
    editor.command("press Deny")
    good, _ = editor.call("code_write", path="res://main.gd", content="broken")
    check(not good and editor.read("main.gd") == SCRIPT, "a denied write changes nothing")
    editor.command("press Allow")
    editor.must("code_write", path="res://new/made.gd", content="extends Node;\n")
    check(editor.read("new/made.gd") == "extends Node;\n", "an allowed write reaches the file")
    editor.command("press Allow")
    text = editor.must("code_write", path="res://new/bad.gd", content="extends Node\n\n\nfunc a():\n\treturn nope\n")
    check("nope" in text and "bad.gd:5" in text, "a write reports script errors")
    found = editor.must("code_check")
    check(list(found["errors"]) == ["res://new/bad.gd"] and found["checked"] == 4, "check every script")
    editor.command("press Allow")
    check("errors" not in editor.must("code_write", path="res://new/bad.gd", content="extends Node\n"), "a fixed script is clean")
    editor.command("press Allow")
    check(editor.must("code_run", code="print(\"in editor\")\nreturn 6 * 7")["returned"] == 42, "run code")
    editor.command("press Allow")
    good, text = editor.call("code_run", code="return nope")
    check(not good and "nope" in text, "report a compile error")
    check("extends Node2D;" == editor.must("code_read", path="res://main.gd", from_line=1, to_line=1), "read code")
    check(not editor.call("code_read", path="res://../project/main.gd")[0], "refuse to leave the project")
    good, text = editor.call("code_read", path="res://Thing.cs")
    check(not good and "Only these file types" in str(text), "refuse C# files")


def test_engine(editor):
    def allowed(tool, **arguments):
        editor.command("press Allow")
        return editor.must(tool, **arguments)["value"]

    check("Input.parse_input_event" in editor.must("engine_search", query="parse_input_event")["names"], "search the engine")
    methods = editor.must("engine_describe", **{"class": "Node"})["methods"]
    base = allowed("engine_call", target="EditorInterface", method="get_base_control")
    docks = allowed("engine_call", target=base["handle"], method="find_children", arguments=["*", "SceneTreeDock", True, False])
    check(docks and docks[0]["class"] == "SceneTreeDock", "walk to a panel of the editor")
    check(any(line.startswith("add_child(node: Node, ") for line in methods), "describe a class")
    editor.command("press Deny")
    check(not editor.call("engine_call", target="node:Box", method="hide")[0], "engine calls wait for the user")
    check(editor.must("engine_get", target="node:Box", property="visible")["value"], "a denied call changes nothing")
    made = allowed("engine_call", target="ClassDB", method="instantiate", arguments=["RectangleShape2D"])
    allowed("engine_set", target=made["handle"], property="size", value=[6, 8])
    rect = allowed("engine_call", target=made["handle"], method="get_rect")
    check(rect == "Rect2(-3, -4, 6, 8)", "create an object, set it and call it")
    file = allowed("engine_call", target="FileAccess", method="open", arguments=["res://main.gd", 1])
    check(allowed("engine_call", target=file["handle"], method="get_line") == "extends Node2D;", "call a static method")
    editor.command("press Allow")
    good, text = editor.call("engine_call", target="node:Box", method="set_position", arguments=["nonsense"])
    check(not good and "Vector2" in text, "explain a wrong argument")


def test_game_engine(editor):
    """Runs while the game plays."""
    def call(target, method, *arguments):
        editor.command("press Allow")
        return editor.must("engine_call", where="game", target=target, method=method, arguments=list(arguments))["value"]

    children = call("node:Main", "get_children")
    check([child["name"] for child in children][:1] == ["Box"], "read the live nodes of the game")
    call("node:Main/Box", "connect", "visibility_changed", {"target": "node:Main/Other", "method": "hide"})
    call("node:Main/Box", "hide")
    check(not editor.must("engine_get", where="game", target="node:Main/Other", property="visible")["value"],
          "connect a signal in the game")
    press = call("ClassDB", "instantiate", "InputEventAction")
    for name, value in (("action", "ui_accept"), ("pressed", True)):
        editor.command("press Allow")
        editor.must("engine_set", where="game", target=press["handle"], property=name, value=value)
    call("Input", "parse_input_event", press["handle"])
    call("Input", "flush_buffered_events")
    check(call("Input", "is_action_pressed", "ui_accept"), "send input to the game")
    item = call("node:Main/Box", "get_canvas_item")
    call("RenderingServer", "canvas_item_set_visible", {"type": "RID", "value": item["handle"]}["value"], True)
    check(item["type"] == "RID", "pass a RID back to a server")


def test_playing(editor):
    """Runs while the game plays."""
    tree = editor.must("game_tree", node="Main", depth=1)
    check([child["path"] for child in tree["children"]][:2] == ["Main/Box", "Main/Other"], "read the live node tree")
    good, text = editor.call("game_screenshot")
    check(not good and "without a window" in text, "say why there is no screenshot")
    editor.command("press Allow")
    seen = editor.must("code_run", where="game", code="""var seen = []
var tree = Engine.get_main_loop()
for i in 40:
\tawait tree.process_frame
\tif Input.is_key_pressed(KEY_SPACE): seen.append(i)
return [tree.current_scene.name, seen.size()]""")["returned"]
    check(seen == ["Main", 0], "run code in the game")
    editor.command("press Allow")
    waiting = {}
    thread = threading.Thread(target=lambda: waiting.update(editor.must("code_run", where="game", code="""
for i in 300:
\tawait Engine.get_main_loop().process_frame
\tif Input.is_action_pressed("ui_accept"): return true
return false""")))
    thread.start()
    time.sleep(0.3)
    editor.must("game_input", key="Space", hold_msec=200)
    thread.join()
    check(waiting["returned"] is True, "press a key in the game")
    check(not editor.call("game_input", action="nope")[0], "refuse an unknown action")
    editor.must("game_input", x=10, y=20, button="left")
    editor.command("press Allow")
    check(editor.must("engine_call", where="game", target="node:Main", method="slow")["value"] == 7, "wait for a slow method")
    editor.command("press Allow")
    result = editor.must("engine_call", where="game", target="node:Main/Box", method="set_visible", arguments=[True],
                         wait_for={"target": "node:Main/Box", "signal": "visibility_changed"}, timeout=2)
    check(result["signal"] == [], "wait for a signal")
    measured = editor.must("monitors_read", seconds=0.6)
    check(measured["readings"] >= 2 and measured["values"]["time_fps"]["max"] >= 0, "measure over time")


def test_conditions(editor):
    """Runs while the game plays."""
    editor.command("press Allow")
    editor.must("breakpoint_condition", path="res://main.gd", line=BREAK_LINE, condition="value % 100 == 0")
    check(len(editor.must("breakpoint_list")["conditions"]) == 1, "list a condition")
    wait_for(lambda: editor.must("run_status")["at_breakpoint"], 15, "the condition to come true")
    locals_ = editor.must("debug_stack")["frames"][0]["locals"]
    check(int(locals_["value"]) % 100 == 0, "stop only when the condition is true")
    editor.command("press Allow")
    values = editor.must("debug_evaluate", expressions=["value * 2 == twice", "count + 1", "nope"])
    check(values["value * 2 == twice"] == "true" and values["count + 1"] == str(int(locals_["value"]) + 1)
          and values["nope"].startswith("Error"), "evaluate at a breakpoint")
    editor.command("press Allow")
    editor.must("engine_set", where="game", target="node:Main", property="count", value=5000)
    check(editor.must("debug_stack")["frames"][0]["members"]["count"] == "5000", "change a member while paused")
    editor.must("breakpoint_clear")
    editor.must("debug_continue")
    wait_for(lambda: not editor.must("run_status")["at_breakpoint"], 5, "the game to continue")


def test_game(editor):
    editor.must("breakpoint_set", path="res://main.gd", line=BREAK_LINE)
    status = editor.must("run_play")
    check(status["playing"] and status["answers"], "play")
    wait_for(lambda: editor.must("run_status")["at_breakpoint"], 5, "the breakpoint")
    check(True, "hit a breakpoint set before playing")
    top = editor.must("debug_stack")["frames"][0]
    check(top["function"] == "work" and top["line"] == BREAK_LINE and top["locals"] == {"value": "20", "twice": "40"},
          "read the stack and variables")
    editor.must("debug_step", kind="out")
    check_equal(editor.must("breakpoint_list")["breakpoints"], [f"res://main.gd:{BREAK_LINE}"], "list breakpoints")
    editor.must("breakpoint_clear")
    check(editor.must("breakpoint_list")["breakpoints"] == [], "clear breakpoints")
    if editor.must("run_status")["at_breakpoint"]:
        editor.must("debug_continue")
    wait_for(lambda: not editor.must("run_status")["at_breakpoint"], 5, "the game to continue")
    lines = wait_for(lambda: [line for line in editor.must("logs_read")["lines"] if line["text"].startswith("work")],
                     5, "a log line")
    check(lines[0]["text"] == "work 40", "read the game log")
    check(editor.must("monitors_read")["object_count"] > 0, "read a monitor")
    test_game_engine(editor)
    test_playing(editor)
    test_conditions(editor)
    editor.must("code_open", path="res://main.gd")
    editor.must("breakpoint_set", path="res://main.gd", line=BREAK_LINE)
    wait_for(lambda: editor.must("run_status")["at_breakpoint"], 10, "the second breakpoint")
    check_equal(editor.must("breakpoint_list")["breakpoints"], [f"res://main.gd:{BREAK_LINE}"], "breakpoint in an open script")
    editor.must("breakpoint_clear")
    editor.must("debug_continue")
    editor.must("run_stop")
    wait_for(lambda: not editor.must("run_status")["playing"], 5, "the game to stop")
    check(not editor.call("monitors_read")[0], "monitors need a running game")


def test_coverage(editor):
    editor.command("measure", answer=True)
    listed = [tool["name"] for tool in editor.request("tools/list")["tools"]]
    check(listed == editor.command("coverage", answer=True), f"the Coverage tab shows all {len(listed)} tools")
    examples = editor.command("examples", answer=True)
    check_equal(examples["wrong"], [], "every tool has an example request that fits its arguments")
    check_equal(editor.command("untick scene_save", answer=True), [True, False, True],
                "always allow unticks Ask first and leaves the list folded as it was")
    risky = sum(tool["annotations"]["destructiveHint"] for tool in editor.request("tools/list")["tools"])
    check_equal(editor.command("all", answer=True),
                [[0, True, False], [0, True, False], [risky, False, True], [0, True, False]],
                "allow all after confirming, and ask for all again")
    check('"name": "scene_tree"' in examples["tooltip"], "hovering a tool shows its example")


def test_measure(editor):
    report = editor.command("measure", answer=True)
    print("       ", {key: report[key] for key in ("percent", "reached", "total", "kinds")})
    if report["percent"] < 99:
        print(json.dumps(report, indent=1))
    check(report["percent"] >= 99, "at least 99% of the engine is reachable")
    tools = editor.request("tools/list")["tools"]
    bare = [f"{tool['name']}.{name}" for tool in tools for name, rule in tool["inputSchema"]["properties"].items()
            if not rule.get("description")] + [tool["name"] for tool in tools if not tool["description"]]
    check_equal(bare, [], "every tool and argument is described")


def test_button(editor):
    editor.must("scene_tree")
    got = editor.command("button", answer=True)
    check(got["last"], "the button is at the end of the title bar, after the play buttons")
    check(got["state"] == "connected" and "e2e" in got["tooltip"], "green after a call, and it names the agent")
    editor.command("forget", answer=True)
    check_equal(editor.command("button", answer=True)["state"], "idle", "grey when no agent was seen lately")
    saving = threading.Thread(target=lambda: editor.call("scene_save"))
    saving.start()
    got = wait_for(lambda: (now := editor.command("button", answer=True))["state"] == "waiting" and now, 5, "the waiting state")
    check(got["text"] == "1" and not got["open"], "a waiting call shows on the button and opens nothing by itself")
    got = editor.command("open", answer=True)
    check(got["open"] and got["tab"] == 0, "the button opens the window on Live")
    editor.command("press Deny")
    saving.join()
    got = editor.command("button", answer=True)
    check(got["state"] == "connected" and got["text"] == "", "back to green after the answer")
    editor.command("close", answer=True)
    check(not editor.command("button", answer=True)["open"], "Escape closes the window")


def test_disable(editor):
    check(editor.command("disable", answer=True), "disabling removes the button and the window")
    check(not editor.is_open(), "disabling closes the port")
    # The editor saves the project settings about a second later.
    wait_for(lambda: "GodotPilotRuntime" not in editor.read("project.godot"), 5, "the autoload to go")
    check(True, "disabling removes the autoload")
    editor.command("enable", answer=True)
    wait_for(lambda: "GodotPilotRuntime" in editor.read("project.godot"), 5, "the autoload to return")
    text = editor.read("project.godot")
    check(text.index("GodotPilotRuntime") < text.index("Early="), "enabling puts the autoload first")


def test_typing(editor):
    asking = threading.Thread(target=lambda: editor.call("ask_user", question="Which color?"))
    asking.start()
    editor.command("type half")
    wait_for(lambda: not (editor.project / "command.txt").exists(), 10, "the answer to be typed")
    saving = threading.Thread(target=lambda: editor.call("scene_save"))
    saving.start()
    editor.command("press Deny")
    saving.join()
    check_equal(editor.command("typed", answer=True), "half", "a half-typed answer survives other requests")
    editor.command("press Skip")
    asking.join()


def test_look(editor):
    check_equal(editor.command("look", answer=True), "ff0000", "the window follows a new editor theme")
    check_equal(editor.command("filter signal_disconnect", answer=True), ["signal_disconnect"], "filter the tools")


def take_screenshots(editor, folder):
    folder.mkdir(parents=True, exist_ok=True)
    editor.must("scene_tree")
    step = {"handle": "EditorInterface"}
    path = str(folder / "engine_call.png")
    for method, arguments in (("get_base_control", []), ("get_viewport", []), ("get_texture", []), ("get_image", []),
                              ("save_png", [path])):
        editor.command("press Allow")
        step = editor.must("engine_call", target=step["handle"], method=method, arguments=arguments)["value"]
    check(step == 0 and pathlib.Path(path).stat().st_size > 10_000, "take a screenshot with engine_call")
    editor.must("note", text="I will hide the box first, because the label covers it.")
    editor.must("node_add", parent="Box", type="Label", name="Hello")
    editor.call("node_get", node="Nope")
    editor.must("run_play")
    result = editor.request("tools/call", {"name": "game_screenshot", "arguments": {"max_width": 400}})
    png = base64.b64decode(result["content"][1]["data"])
    (folder / "game.png").write_bytes(png)
    check(png.startswith(b"\x89PNG") and int.from_bytes(png[16:20], "big") == 400, "see the game")
    editor.must("run_stop")
    asking = threading.Thread(target=lambda: editor.call("ask_user", question="Should the box start hidden?"))
    asking.start()
    waiting = threading.Thread(target=lambda: editor.call(
        "code_write", path="res://hello.gd", content="extends Label;\n\n\nfunc _ready() -> void:\n\ttext = \"Hello\";\n"))
    waiting.start()
    time.sleep(0.5)
    editor.command("open", answer=True)
    got = editor.command("window", answer=True)
    print("       ", got)
    check(got["resizable"] and got["columns"] == 1 and got["size"][1] > got["size"][0], "the window is tall, resizable, and has one column")
    check(got["off_center"] < 40, "it opens in the middle of the editor")
    check(got["stays"], "it stays open when the editor takes the focus")
    check_equal(got["kept"], [600, 500], "it keeps its size when closed and opened")
    for index, name in enumerate(("live", "coverage", "agents")):
        editor.command(f"shot {index} {folder / name}.png", answer=True)
    editor.command("press Deny")
    waiting.join()
    editor.command("press Skip")
    asking.join()


def run(godot, tests, windowed):
    """Runs the tests one after another in their own editor."""
    with tempfile.TemporaryDirectory(prefix="pilot-e2e-", ignore_cleanup_errors=True) as folder:
        editor = Editor(godot, pathlib.Path(folder), windowed)
        before = failures
        try:
            editor.wait_until_ready()
            for test in tests:
                test(editor)
            editor.command("quit")
            editor.process.wait(15)
        except Exception as error:
            line = traceback.extract_tb(error.__traceback__)[-1].lineno
            check(False, f"{type(error).__name__}: {error} (line {line})")
        finally:
            # The game outlives the editor and has its own process group, but its command names this folder too.
            subprocess.run(["pkill", "-KILL", "-f", folder])
            editor.process.wait()
        editor.log.seek(0)
        log = editor.log.read()
        # The "at:" line names where an error was raised. Deeper frames can be ours for errors we only pass on.
        ours = re.findall(r"^\s*at: .*res://addons/godot_pilot.*$", log, re.MULTILINE)
        check(not ours, "no editor error comes from the addon")
        if failures > before:
            distinct = [line for line in dict.fromkeys(log.splitlines()) if "% ]" not in line and "DONE" not in line]
            print("--- editor log, without repeated lines ---\n" + "\n".join(distinct)[:5000])


def main():
    godot = sys.argv[1]
    if "--screenshots" in sys.argv:
        folder = pathlib.Path(sys.argv[sys.argv.index("--screenshots") + 1]).resolve()
        run(godot, [lambda editor: take_screenshots(editor, folder)], True)
    else:
        # Two editors side by side. More would mostly wait for each other while starting.
        groups = ([test_scene, test_code, test_engine, test_links], [test_game, test_coverage, test_measure, test_button, test_typing, test_look, test_disable])
        threads = [threading.Thread(target=run, args=(godot, tests, False)) for tests in groups]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
    print(f"E2E_{'FAILED' if failures else 'OK'}")
    sys.exit(failures > 0)


if __name__ == "__main__":
    main()
