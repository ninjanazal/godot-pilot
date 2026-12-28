# godot-pilot

An editor plugin for Godot that lets AI agents work in your open project through [MCP](https://modelcontextprotocol.io).
Agents can read and change scenes, signals and resources, edit and check scripts, play the game, see it, send it input,
read its logs and monitors, and use breakpoints.
You watch it all in the editor and decide on the risky calls.

It is written in GDScript with no other dependencies, so the same files are meant for standard and .NET builds.
Tested with Godot 4.8 (.NET).

## Install

1. Put this repository in your project as `addons/godot_pilot`, with the underscore.
2. Turn on **Godot Pilot** in *Project > Project Settings > Plugins*. This also adds a first autoload that answers from
   inside the running game. It removes itself when no debugger is attached, such as in an exported game.
3. Press the robot at the top right of the editor. *Agents* has the text to copy for your agent.

To remove it, turn the plugin off, delete the folder, and remove the server from your agent as shown in *Agents*.

## The icon and its window

The icon is a robot at the top right of the editor, after the play buttons. The circle on it shows the state, and so does its tooltip:

| Circle | Meaning |
|---|---|
| Green | An agent made a request in the last 5 minutes |
| Grey | No agent seen in the last 5 minutes |
| Yellow, with a number | That many calls or questions wait for you |
| Red | The server is not running |

Press it to open the window. It opens in the middle of the editor and stays above it until you close it, also with
Escape. Move and resize it as you like: when it is wider than tall, the tabs use two columns. It keeps its place and size
until the editor restarts. A waiting call never opens it by itself, so it cannot catch what you are typing.
Colors, fonts and icons come from your editor theme, and change with it.

- **Live** shows every call with its arguments, result and duration, and the calls and questions waiting for you.
- **Coverage** starts with how much of the engine agents can reach, counted from `ClassDB` in your Godot, and lists what
  is out of reach. Below it, every tool is described with its arguments, the Godot API behind it, and known gaps. Type
  in the filter to find a tool, and hover one to see an example request.
- **Agents** shows the server, the agents seen lately, and how to connect or disconnect one.

## What needs your permission

| Runs at once | Waits for you |
|---|---|
| Reading, scene edits you can undo, play, stop, debugging | Writing files, saving scenes and resources, running code, `engine_set`, `engine_call`, `debug_evaluate`, `breakpoint_condition` |

A call without an answer is denied after 50 seconds. *Always allow* applies to one tool in this project;
tick *Ask first* in the Coverage tab to be asked again. *Ask for all* and *Allow all* there change every tool.
Always allowing `code_write`, `code_run`, `engine_set`, `engine_call`, `debug_evaluate` or `breakpoint_condition` lets an agent do anything you can do on this computer.

Playing can save open scenes first, if the editor setting *Save Before Running* is on.

## Connection

The server listens on `http://127.0.0.1:8790/mcp` while the editor is open and needs a token, which *Agents* puts in the
copied text. Keep the token out of files you commit. The port and token are in the Editor Settings under `godot_pilot`.
Two open editors need different ports. The server speaks MCP 2026-07-28, 2025-11-25 and 2025-06-18.

## Limits

- MCP does not carry your prompts or the agent's reasoning. An agent has to call `note` to show them in *Live*, and `ask_user` to ask you something there.
- The code and debugger tools are for GDScript. C# files are left alone.
- An agent can be connected without a call in the last minutes, because MCP no longer has sessions.

## Development

The code style is in [STYLE.md](STYLE.md). Run the tests from the project folder:

```sh
godot --headless --path . -s res://addons/godot_pilot/tests/run_tests.gd
python3 addons/godot_pilot/tests/e2e.py godot
python3 addons/godot_pilot/tests/e2e.py godot --screenshots some/folder
```

`e2e.py` drives a real editor in a temporary project. With `--screenshots` it opens a window for a few seconds.
