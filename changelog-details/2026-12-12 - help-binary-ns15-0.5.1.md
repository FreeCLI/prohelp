# 0.5.1: the `help` binary follows NS-15

The `help` binary (`help.exe`) now reads its options by the 2026-12-12 NS-15 rules, like `prohelp` does.

- `help -h`, `help -help` and `help --help` print the binary's own usage.
- `help ---help` and other tokens with three or more dashes are usage errors (exit 2), as is any other option, such as `help --verbose`.
- `help -- <topic...>` ends options: every token after `--` is a topic, even if it starts with a dash.

Before 0.5.1, only `-h` and `--help` printed the usage, and `---help` was looked up as a command name and exited 1.

The argument reading lives in the new library module `prohelp.helpbin` (`planHelpBin`), which uses the NS-15 classifier in `prohelp.optsyntax` and has unit tests.
