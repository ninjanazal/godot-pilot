#!/usr/bin/env python3
"""Drives a real editor over HTTP, in a temporary project with its own editor settings.

Usage: e2e.py <godot binary> [--screenshots <folder>]
Headless by default. Screenshots need a display and open an editor window for a few seconds.
"""
import contextlib
import http.client
import json
import os
import pathlib
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time

ADDON = pathlib.Path(__file__).resolve().parent.parent
TOKEN = "e2e-token"

PROJECT = """config_version=5
[application]
config/name="Pilot E2E"
run/main_scene="res://main.tscn"
config/features=PackedStringArray("4.8")
[autoload]
GodotPilotRuntime="*res://addons/godot_pilot/runtime/pilot_runtime.gd"
[editor]
run/main_run_args="--headless"
[editor_plugins]
enabled=PackedStringArray("res://addons/godot_pilot/plugin.cfg", "res://addons/driver/plugin.cfg")
"""
SCENE = """[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://main.gd" id="1"]
[node name="Main" type="Node2D"]
script = ExtResource("1")
[node name="Box" type="Node2D" parent="."]
position = Vector2(10, 20)
[node name="Leaf" type="Sprite2D" parent="Box"]
[node name="Other" type="Node2D" parent="."]
position = Vector2(100, 0)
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
"""
BREAK_LINE = 14
# Plays the user: presses the dock's own buttons, takes screenshots, and turns the plugin off.
DRIVER = """@tool
extends EditorPlugin;


func _process(_delta: float) -> void:
\tif (not FileAccess.file_exists("res://command.txt")):
\t\treturn;

\tvar words := FileAccess.get_file_as_string("res://command.txt").split(" ");
\tvar dock := _find_dock();

\t# The dock shows the button a moment after the call arrives, so try again on the next frame.
\tif (words[0] == "press" and dock.find_child(words[1], true, false) == null):
\t\treturn;

\tDirAccess.remove_absolute("res://command.txt");

\tmatch (words[0]):
\t\t"press":
\t\t\tdock.find_child(words[1], true, false).pressed.emit();

\t\t"coverage":
\t\t\t_answer(_list_coverage(dock));

\t\t"disable":
\t\t\tEditorInterface.set_plugin_enabled("res://addons/godot_pilot/plugin.cfg", false);
\t\t\tawait get_tree().create_timer(0.5).timeout;
\t\t\t_answer(_find_dock() == null);

\t\t"shot":
\t\t\tdock.make_visible();
\t\t\tdock.tabs.current_tab = words[1].to_int();
\t\t\tawait get_tree().create_timer(0.4).timeout;
\t\t\tdock.get_viewport().get_texture().get_image().save_png(words[2]);
\t\t\t_answer(true);

\t\t"quit":
\t\t\tget_tree().quit();


func _find_dock() -> Control:
\treturn EditorInterface.get_base_control().find_child("GodotPilot", true, false);


func _list_coverage(dock: Control) -> Array:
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
        self.write("project.godot", PROJECT)
        self.write("main.tscn", SCENE)
        self.write("main.gd", SCRIPT)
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
        wait_for(self.is_open_or_broken, 20, "the server to open its port")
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
    check(before == [".", "Box", "Box/Leaf", "Other"], "read the scene tree")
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
    check(paths() == [".", "Other"], "remove a branch")
    editor.must("edit_undo")
    check(paths() == [".", "Box", "Box/Leaf", "Box/Title", "Other"], "undo restores the branch in place")
    editor.command("press Allow")
    editor.must("scene_save")
    saved = editor.read("main.tscn")
    check(all(f'name="{name}"' in saved for name in ("Box", "Leaf", "Title")), "save keeps every restored node")
    check("position = Vector2(10, 20)" in saved, "undo restores the position")


def test_code(editor):
    editor.command("press Deny")
    good, _ = editor.call("code_write", path="res://main.gd", content="broken")
    check(not good and editor.read("main.gd") == SCRIPT, "a denied write changes nothing")
    editor.command("press Allow")
    editor.must("code_write", path="res://new/made.gd", content="extends Node;\n")
    check(editor.read("new/made.gd") == "extends Node;\n", "an allowed write reaches the file")
    editor.command("press Allow")
    check(editor.must("code_run", code="print(\"in editor\")\nreturn 6 * 7")["returned"] == 42, "run code")
    editor.command("press Allow")
    good, text = editor.call("code_run", code="return nope")
    check(not good and "nope" in text, "report a compile error")
    check("extends Node2D;" == editor.must("code_read", path="res://main.gd", from_line=1, to_line=1), "read code")
    check(not editor.call("code_read", path="res://../project/main.gd")[0], "refuse to leave the project")
    good, text = editor.call("code_read", path="res://Thing.cs")
    check(not good and "Only these file types" in str(text), "refuse C# files")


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
    listed = [tool["name"] for tool in editor.request("tools/list")["tools"]]
    check(listed == editor.command("coverage", answer=True), f"the Coverage tab shows all {len(listed)} tools")


def test_disable(editor):
    check(editor.command("disable", answer=True), "disabling removes the dock")
    check(not editor.is_open(), "disabling closes the port")
    # The editor saves the project settings about a second later.
    wait_for(lambda: "GodotPilotRuntime" not in editor.read("project.godot"), 5, "the autoload to go")
    check(True, "disabling removes the autoload")


def take_screenshots(editor, folder):
    folder.mkdir(parents=True, exist_ok=True)
    editor.must("scene_tree")
    editor.must("note", text="Should the box start hidden?", kind="question")
    editor.must("node_add", parent="Box", type="Label", name="Hello")
    editor.call("node_get", node="Nope")
    waiting = threading.Thread(target=lambda: editor.call(
        "code_write", path="res://hello.gd", content="extends Label;\n\n\nfunc _ready() -> void:\n\ttext = \"Hello\";\n"))
    waiting.start()
    time.sleep(0.5)
    for index, name in enumerate(("live", "coverage", "agents")):
        editor.command(f"shot {index} {folder / name}.png", answer=True)
    editor.command("press Deny")
    waiting.join()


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
            check(False, f"{type(error).__name__}: {error}")
        finally:
            # The game runs as a child of the editor and would outlive it.
            with contextlib.suppress(ProcessLookupError):
                os.killpg(editor.process.pid, signal.SIGKILL)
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
        # One editor for all: starting it takes longer than the tests.
        run(godot, [test_scene, test_code, test_game, test_coverage, test_disable], False)
    print(f"E2E_{'FAILED' if failures else 'OK'}")
    sys.exit(failures > 0)


if __name__ == "__main__":
    main()
