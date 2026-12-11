# 2026-12-11 — Box wrapping, root content dedup, minimalist notice, and FreeCLI removal of ? / ?: (0.4.0)

* Inline-expanded subsection lists (`[cmd1|cmd2|...]`) wrap cleanly at `|` boundaries inside the box width instead of overflowing past the right border; `wrapText` measures code-point display width and breaks oversized unspaced tokens at `|` or `/` boundaries.
* Root help no longer duplicates `command.description` under a second `── Content ──` divider.
* Colon triggers (`?:i`, `?:de`, `?:de,i`, `?:json`, `?:pane`), glued `?i` keys, and bare `?` / `--?` are removed per the FreeCLI standard. Colon triggers now return a usage error (exit `2`) naming the `-help/...` replacement; the `Info` footer teaches `./help` without `'?'`.
* The missing-wrapper notice is condensed to three lines, omits AI-isms and maintainer-bug prose, and prints after the help box so it does not interrupt the help body.
* Updated remaining `prohelp ?` examples in `shell-help.html` and `intercept-api.adoc` to `prohelp help` and `0.4.0` behavior.
