# Console-safe output: UTF-16 to a console, UTF-8 everywhere else (unreleased)

Implements FreeCLI CLI Output CO-21 to CO-26.

Windows consoles start on a legacy OEM code page (437 here). Prohelp prints UTF-8 text (box drawing, the em dash, the globe), so a console on 437 showed mojibake. Earlier versions fixed that by calling `SetConsoleOutputCP(65001)` and `SetConsoleCP`, which changes the code page of a console that the parent shell shares and that a killed process cannot restore.

## What changed

- New module `prohelp.termout`. Every write is decided per handle:
  - a Windows console handle (`GetConsoleMode` succeeds): the UTF-8 text is converted to UTF-16 and written with `WriteConsoleW`, in chunks that never split a character; invalid UTF-8 becomes U+FFFD;
  - any other handle (file, pipe, NUL): raw UTF-8 bytes, no BOM, and `\n` stays `\n` (the old text-mode write turned it into CRLF);
  - other operating systems: UTF-8.
- The console code page and input code page are no longer touched. Virtual-terminal (ANSI) processing is still switched on for a console handle, and the previous console mode is restored when the process exits normally.
- The renderer, check, dispatch, intercept, nudge, pager, registration, scaffold, tuiinput, windowtui, wrapper, orientation, document and parser modules (and `app.d`, `help_main.d`) now import `prohelp.termout` in place of the output names from `std.stdio`. Nothing else in those files changed.
- `prepareConsoleOutput` no longer switches the code page, and Unicode boxes are the default on every console. `PROHELP_ASCII=1` still forces ASCII.

## For tools that consume prohelp

Use the same writer for your own non-help output so one tool prints one way:

```d
import std.stdio : File, stdin, readln; // input and files only
import prohelp.termout;                  // write, writeln, writef, writefln, stdout, stderr
```

`termPut(File, text)` writes one string to any `File`. `stdoutIsConsole()` and `stderrIsConsole()` report which path a handle takes. `toWide` converts UTF-8 to UTF-16.

## Checks

- Unit tests in `termout.d`: UTF-16 conversion (surrogate pairs, an invalid byte, text longer than one chunk) and a redirected write that must be byte-identical UTF-8 with no BOM and no CR.
- `scripts/verify-console-encoding.ps1`: in a fresh hidden console on code page 437, for Windows PowerShell 5.1 and pwsh, runs the tool, reads the screen buffer back, and checks the box characters are intact and the code page is still 437; then checks `cmd.exe` and `Start-Process` redirection produce UTF-8 with no BOM. It also prints what the host's own `>` did, which prohelp cannot control.
