# GDScript style

GDScript here reads like C#, and has room to breathe.

- End every statement with `;`, including `extends`, `const`, `var`, `signal`, `return` and `pass`.
  Lines that open a block (`:`), annotations such as `@tool`, and the body of a one-line lambda have none.
- Put every condition in parentheses: `if (ready):`, `elif (count > 3):`, `while (running):`, `match (state):`,
  and `a if (ready) else b`. `for` stays as it is, because GDScript does not allow parentheses there.
- One statement per line. The body of an `if` never sits on the same line as the `if`.
- Leave a blank line before and after every block, and before a `return` that follows other statements.
- Leave two blank lines between functions.
- Give a function one job. Split it when it needs comments to separate its parts.
- Keep lines under 110 characters. Break long calls and dictionaries with one item per line and a trailing comma.
- Type everything: variables, parameters and return values.
- Use full words for names: `snake_case` for functions and variables, `PascalCase` for classes and preloaded scripts,
  `UPPER_CASE` for constants, and a leading `_` for anything private.
- Comment why, not what.

```gdscript
func find_player(name: String) -> Player:
	var players := get_players();

	for player in players:
		if (player.name == name):
			return player;

	return null;
```
