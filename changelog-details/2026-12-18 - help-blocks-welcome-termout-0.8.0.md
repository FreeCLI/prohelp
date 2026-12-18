# Help Blocks, Bare-Run Welcome Screen, Help Colors, and Console-Safe Output (0.8.0)

ProHelp 0.8.0 replaces static box frames with the flat Help Blocks layout, adds a bare-run welcome screen by default, applies a 16-color design language, and writes console output via `prohelp.termout` (`WriteConsoleW` on Windows consoles, raw UTF-8 elsewhere).

## What changed

- **Unboxed Help Blocks (`prohelp.blocks`):**
  - Static help (`help`, `--help`, `-h`, `-help`, and topic pages) no longer draws box frames (`┌`/`│`/`└`).
  - Shared column formatter aligns descriptions across every section on the page; narrow terminals (`< 50` cols) stack descriptions neatly underneath.
  - Tall pages split greedily at section boundaries (`<cmd> help <n>`); piped output is never paged and includes topic path hints on section labels.
  - Built-in `<cmd> help topics` directory (`usage` first, `examples` last) and `<cmd> help info` conformance/metadata page (`✓` / `✗` on TTY, `yes:` / `no:` when piped).
- **Bare-run Welcome Screen (`bare "welcome"`):**
  - Running a ProHelp CLI with no arguments now prints a concise welcome screen (title/version/summary, description, Quick start examples, Get help pointers, and ProHelp install status) by default instead of returning `pass` or dumping the full command table.
  - Tools that want full usage on bare run set `bare "help"`. Tools that act on no input (such as shells or directory listers) set `bare "acts"`, and `interceptHelp` returns `InterceptKind.pass`.
- **Help Colors:**
  - Uses only the terminal's 16-color ANSI palette (bold cyan program name, bold green commands, cyan flags, bold bright-black section labels, faint descriptions) and respects `NO_COLOR`, `TERM=dumb`, `FORCE_COLOR`, and `CLICOLOR_FORCE`.
- **Console-Safe Output (`prohelp.termout`, CO-21..CO-26):**
  - Writes UTF-16 via `WriteConsoleW` to Windows consoles and raw UTF-8 (no BOM, LF newlines) to pipes/files without mutating the console code page.
- **Schema & CLI Improvements:**
  - Added `bare`, `copyright`, `license`, and root `usage` nodes in `help.kdl` / `help.sdl`, plus `InterceptConfig.withConformance`.
  - `Command.findSection` now resolves subcommands under `commands` / `kind "commands"` topics automatically.
  - Trailing bare `help` (e.g., `path add help`) is treated as data; `help` is only a trigger as the first non-`-lang` word.
  - `prohelp --version` / `-V` / `version` prints `prohelp <VERSION>`.
  - Static help footer replaces the noisy stderr `warnIfHelpWrapperMissing` block with a clean single-line status in `help` / welcome output.
  - `dub.json` updates `"kdl": "~>0.2.1"` (no transitive `tgc` path dependency).
