# godot-pilot

An editor plugin for Godot that lets AI agents work in your open project through [MCP](https://modelcontextprotocol.io).
Agents can read and change scenes, edit scripts, play the game, read its logs and monitors, and use breakpoints.
You watch it all in a dock and decide on the risky calls.

It is written in GDScript with no other dependencies, so the same files are meant for standard and .NET builds.
Tested with Godot 4.8 (.NET).

## Install

1. Put this repository in your project as `addons/godot_pilot`, with the underscore.
2. Turn on **Godot Pilot** in *Project > Project Settings > Plugins*. This also adds an autoload that answers from
   inside the running game. It removes itself when no debugger is attached, such as in an exported game.
3. Open the **Pilot** dock beside the Scene tab. *Agents* has the text to copy for your agent.

To remove it, turn the plugin off, delete the folder, and remove the server from your agent as shown in *Agents*.

## The dock

- **Live** shows every call with its arguments, result and duration, and the calls waiting for you.
- **Coverage** lists every tool, the Godot API behind it, and what is still missing.
- **Agents** shows the server, the agents seen lately, and how to connect or disconnect one.

## What needs your permission

| Runs at once | Waits for you |
|---|---|
| Reading, scene edits you can undo, play, stop, debugging | Writing files, saving scenes, running code |

A call without an answer is denied after 50 seconds. *Always allow* applies to one tool in this project.
Always allowing `code_write` or `code_run` lets an agent do anything you can do on this computer.

Playing can save open scenes first, if the editor setting *Save Before Running* is on.

## Connection

The server listens on `http://127.0.0.1:8790/mcp` while the editor is open and needs a token, which *Agents* puts in the
copied text. Keep the token out of files you commit. The port and token are in the Editor Settings under `godot_pilot`.
Two open editors need different ports. The server speaks MCP 2026-07-28, 2025-11-25 and 2025-06-18.

## Limits

- MCP does not carry your prompts or the agent's reasoning. An agent has to call `note` to show them in *Live*.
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
