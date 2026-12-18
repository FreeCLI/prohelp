# Changelog

All notable changes to the Prohelp progressive command-line help project are documented here.

This project maintains a structured release history with links to detailed release notes in the `changelog-details/` directory.

---

## 2026-12-18

0.8.0. [Unboxed Help Blocks, Bare-Run Welcome Screen, Help Colors, and Console-Safe Output](changelog-details/2026-12-18%20-%20help-blocks-welcome-termout-0.8.0.md): replaces boxed static help with the flat column-aligned Help Blocks layout, 16-color SGR roles, section-boundary paging (`help <n>`), built-in `help topics` and `help info` pages, and a concise bare-run welcome screen (`bare "welcome"` default, `bare "help"`, `bare "acts"`). Integrates [`prohelp.termout`](changelog-details/2026-12-13%20-%20console-safe-output.md) (`WriteConsoleW` on Windows consoles, raw UTF-8 elsewhere, no console code-page changes), adds `prohelp --version`, updates `dub.json` to `kdl ~>0.2.1`, and adds `.github/workflows/publish-dub.yml`.

## 2026-12-14

0.7.0. [KDL help schemas](changelog-details/2026-12-14%20-%20kdl-help-0.7.0.md): prohelp reads `help.kdl` (KDL 2, through the `kdl` package from dlang-supplemental/kdl-d), and a topic is a `topic` node. `help.kdl` is preferred wherever prohelp looks for a schema; `help.sdl` still loads with `section` and is deprecated. New `prohelp migrate` converts SDL to KDL and proves the result loads as the same help before writing. `prohelp init` writes KDL; `prohelp fill` edits KDL or SDL and now keeps `kind` and `depends-on`. `check`, `fill`, and `init` print one deprecation line on stderr for an SDL file; programs showing help never do. `-help/json` lists children under `topics`, with `sections` kept as a deprecated copy. The reusable `check-schema.yml` picks `help.kdl`, then `help.sdl`, when `schema-path` is empty. Prohelp's own help and the `tar` and `incomplete` examples are now KDL.

## 2026-12-13

0.6.0 (unreleased). [Topics, Commands, an unboxed footer, and the program version](changelog-details/2026-12-13%20-%20topics-commands-footer-0.6.0.md): the list of child entries is labeled *Topics*, and the children of the `commands` topic (or a topic with `kind "commands"`) are labeled *Commands*, with a path-aware `help <topic> <command>` hint. `depends-on` puts siblings in conceptual order. A blank line follows the page lead. The boxed *Info* zone is gone: the locale (with a globe), the interactive-help hint, and a plain sentence about passing a file named `help` print as grey text under the box, beside the wrapper notice. `InterceptConfig.withVersion` shows the consuming program's version on the root page and in `-help/json`. `prohelp check` warns about a `start` topic and `depends-on` problems. Emoji and wide characters count as two columns. The `prohelp` command shows its own version from a new root `VERSION` file, and the release workflow fails when the tag does not match it.

## 2026-12-12

0.5.2. [Long names that look like bundles are allowed](changelog-details/2026-12-12%20-%20bundle-note-0.5.2.md): a long option such as tar's `--xz` beside `-x` and `-z` is allowed. `--xz` is the long option and one-dash `-xz` is the bundle `-x -z`. `prohelp check` reports this as an info note instead of an error, so `--strict` passes.

0.5.1. [The `help` binary follows NS-15](changelog-details/2026-12-12%20-%20help-binary-ns15-0.5.1.md): `help -h`, `help -help` and `help --help` print its usage; `---help` and other invalid options exit 2; after a bare `--` every token is a topic. New module `prohelp.helpbin`.

0.5.0. [GNU-based option syntax](changelog-details/2026-12-12%20-%20option-syntax-0.5.0.md): follows the 2026-12-12 NS-15 rules. `--long` and `--long=value` are first-class (no warnings), `-long` works for declared long names, bundles need declared short letters, bare `--` ends options, and `---x` is a usage error. `prohelp check` fails on nonconforming option names, long names that read as a bundle of declared shorts, and examples that use `---x` or bare `?`. Help lists long options as `--name`. New module `prohelp.optsyntax`.

0.4.1. [Readable section lists, wrapped commands, and real docs links](changelog-details/2026-12-12%20-%20sections-wrap-docs-0.4.1.md): section and option lists use two columns, with the summary wrapped in its own column instead of cut off with `...`; long usage lines and examples wrap inside the box with a hanging indent; a `docs` field that only repeats the repository address is hidden, and `prohelp check` warns about it; the missing-wrapper notice is two lines.

## 2026-12-11

0.4.0. [Box wrapping, root content dedup, minimalist notice, and FreeCLI alignment](changelog-details/2026-12-11%20-%20layout-notice-freecli-0.4.0.md): inline subsection lists wrap inside the frame without overflowing; root help no longer repeats `description` under a second `Content` section; colon triggers (`?:i`, `?:de`), glued `?i` keys, and bare `?` / `--?` are removed (colon triggers exit `2` with `-help/...` hints); the missing-wrapper notice is condensed to three lines at the end of output.

## 2026-12-06

0.3.2. The program text now matches: the shell-help docs link, the issues and homepage URLs, the authoring nudge, the generated CI example, the wrapper snippets and the orientation hint point at FreeCLI (`freecli.github.io/prohelp`, `github.com/FreeCLI/prohelp`), and the built-in compatibility topic names Plus Shell (`plush`) instead of open-shell. No behavior change; CentrMark `@mention[openshell]` test fixtures are unchanged on purpose.

## 2026-12-05

Renamed for FreeCLI: OpenShellOrg is now FreeCLI (freecli.org) and open-shell is now Plus Shell (`plush`); links point to github.com/FreeCLI and docs.freecli.org.

0.3.1. A level value is only `0` through `9`, `low`, `med`, or `high`, and a tool can declare a narrower set. `medium` is an operand. Usage errors from help (unknown mode, two modes, a bad `-lang`, an unknown topic) are a result the process can exit 2 on. `-help/json` prints JSON. A content-ref is read beside the schema or the executable, not from the working directory. The compatibility topic names the shells that swallow a spelling.

Help modes are `-help/interact` and `help/interact`. `-help/interactive` is the same view. `-lang de` sets the language. `-help/pane` opens the single-pane viewer. Colon forms such as `?:i` print one deprecation line and still work for this release.

## 2026-11-15

The README contents list now sits under the header inside the expander.

## Release History

* **2026-12-06** — 0.3.2 — Runtime docs and issues URLs, authoring snippets and the compatibility topic point at FreeCLI and Plus Shell (`plush`). No behavior change.
* **2026-12-05** — Renamed for FreeCLI: OpenShellOrg → FreeCLI (freecli.org); open-shell → Plus Shell (`plush`); GitHub and docs hub links updated to github.com/FreeCLI and docs.freecli.org.

* **2026-12-05** — 0.3.1 — [Usage errors, level values, and content-ref](changelog-details/2026-12-05%20-%20spec-alignment-0.3.1.md): level values stay inside the declared set. `interceptHelp` reports exit code 2 for a usage error. `-help/json` prints JSON. Content refs resolve beside the schema or the executable.

* **2026-12-05** — 0.3.0 — [Help modes, -lang, and compatibility](changelog-details/2026-12-05%20-%20help-slash-modes-lang.md): `-help/interact`, `help/interact`, and the alias `-help/interactive` open topic windows. `-lang` selects the language. `-help/pane` opens the single-pane viewer. Every tool gains a `compatibility` topic. Colon forms warn for one release.

* **2026-12-05** — [Nested topic windows](changelog-details/2026-12-05%20-%20nested-help-windows.md): interactive help opens a document-model window stack with topic paths and cross-tool links. `-help/pane` keeps the single-pane viewer.

* **2026-10-26** — 0.2.4: dub.json `license` now `LicenseRef-PCDL` (Prohelp Copyleft and Disclosure License, see LICENSE) instead of `Proprietary`.

* **2026-09-10** — [Crawlability + no-JS fallback](changelog-details/2026-09-10%20-%20crawlability-no-js.md): site public/robots.txt + sitemap.xml (home + shell-help.html); index.html keeps #root with h1 and purpose paragraph for no-JS readers.

* **2026-08-18** — [Init, fill, and check](changelog-details/2026-08-18%20-%20init-fill-check.md): `prohelp init` writes a shaped schema; `prohelp fill` is the questionnaire; `prohelp check [--strict]` reports completeness. Reusable workflow `.github/workflows/check-schema.yml` for downstream CI. Parser now keeps `example` tags and the preview renderer shows them.

* **2026-08-07** — Static box: frame glyphs always dim; section dividers share one width formula with content rows (display-column math, not UTF-8 byte length).
* **2026-08-06** — Build: avoid dub stringImportPaths: ["."] (dub 1.41 expands . as Invalid variable: null); embed help.sdl via embed/ + docs/.
* **2026-08-06** — Windows: set console UTF-8 + VT before printing; ASCII box/punctuation fallback when OutputCP is not UTF-8 (`PROHELP_ASCII` / `PROHELP_UNICODE`). Fixes CP437 mojibake (`Γöî` / `ΓÇö`) in PowerShell/conhost. <!-- mojibake-guard: allow -->
* **2026-08-06** — Nushell: use `%APPDATA%\nushell` (Windows) / `XDG_CONFIG_HOME` when set; detect via `NU_VERSION` / `NU_LIB_DIRS` even when `$SHELL` is still bash/zsh. Safer `source` guard in `config.nu`. PowerShell profile prefers Windows Documents paths.
* **2026-08-06** — Windows: link `user32` for clipboard APIs (`OpenClipboard` et al.) so consumer apps link cleanly under DMD/LLD.
* **2026-08-01** — Whole-document schemas: author prohelp as `help.md` / `help.adoc` / `help.cmk` with frontmatter; headings → sections. Warn on missing metadata and nudge feature requests (search links) when a command has no prohelp docs.
* **2026-08-01** — `content-ref` CentrMark (`.cmk`) support with terminal plain-text rendering; format inferred from `.cmk` / `.md` / `.adoc` / `.sdl` when omitted.
* **2026-08-01** — Shell `help` wrapper (`prohelp wrapper install`), registration warnings, standard command metadata (`title`/`homepage`/`docs`/`issues`/`issues-ai`), `content-ref` for AsciiDoc/Markdown bodies, and https://openshellorg.github.io/prohelp/shell-help.html.
* **2026-07-25** — CI on push/PR (library + `prohelp` + `help`); release assets include both binaries for Linux/Windows/macOS.
* **2026-07-25** — Moved to OpenShellOrg (`openshellorg/prohelp`). Added orientation record schema, global `help` dispatcher binary, and crosslinks to `about` / `info` / `man`. Origin: Dev-Centr.
* **2026-05-27** — Relicense under GPL-3.0-or-later (replacing unstated/MIT references).
* **2026-05-27** — [Initial Release of Prohelp v0.1.0](changelog-details/2026-05-27%20-%20v0.1.0-release.md)
  * Complete core Dlang progressive library and CLI parser.
  * Unicode box-drawing visual zoning in static Text Mode.
  * Interactive TUI browser (Default Mode) with Shift-selection and Ctrl+C clipboard.
  * Comma-separated hybrid config suffixes and wildcard globbing.
