# 0.5.0: GNU-based option syntax (NS-15, 2026-12-12)

The FreeCLI standard changed its option syntax on 2026-12-12. It now starts from the GNU conventions most people already know and breaks from them only where the cost lasts. prohelp follows it.

## What changed

- `--long` and `--long=value` are first-class long options. Nothing warns about them.
- `-long` still works when `long` is a declared long name.
- `-xvz` is a bundle only when every letter is a declared short option and no long option is named `xvz`. `-x,v,z` and `-x-v-z` are always bundles.
- A bare `--` ends options: everything after it is an operand. A lone `-` is the stdin/stdout operand.
- Three or more dashes (`---x`) are a usage error (exit 2).
- Long names are never abbreviated (`--verb` is not `--verbose`), and short options take no attached value (`-ofile`; write `-o file` or `--out=file`).

## Library

- New module `prohelp.optsyntax`: `OptionSchema`, `classifyOption`, `checkDeclaredFlag`, `bundleCollisions`, `displayFlag(s)`. Tools can use it to read their own arguments by the same rules.
- `prohelp.switchpath`: `--name` and `--a/b` parse as switch paths (`doubleDash` is set). New kinds `endOfOptions` (`--`) and `badDash` (`---x`). `legacyDash` is no longer produced.
- Help interception: `--help/json` works like `-help/json`; `-lang=de` and `--lang=de` set the language; `---help` is a usage error; tokens after `--` are not read as help requests.
- Help output lists long options with two dashes (`--verbose`); one-letter options keep one dash.

## prohelp check

`prohelp check` now fails (error) when:

- a declared option uses three or more dashes, is not lower-case kebab-case, writes a one-letter option with two dashes, or starts with a letter and a hyphen (`-d-lang`, which collides with the `-x-v-z` group form);
- a long option name reads as a bundle of the tool's own declared short options (for example `--xv` beside `-x` and `-v`);
- an example uses `---x`, or the removed bare `?` / `?i` help triggers (CH-27).
