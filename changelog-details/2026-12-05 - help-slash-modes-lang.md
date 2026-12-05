# 2026-12-05 — Help modes, -lang, and compatibility

* `-help/interact` and `help/interact` open topic windows. `-help/interactive` and `help/interactive` are the same view, with no deprecation warning. `-help/i` and `help/i` are the short forms and are listed only on the compatibility topic.
* `-help/text` prints boxed text. Plain `-help`, `help`, `-h`, and `--help` do that too. `?` still works and is not taught.
* `-help/json` is reserved and returns an error until JSON help exists.
* `-help/pane` opens the single-pane viewer. The name `pane` is confirmed.
* `-lang de` sets the help language (no `=`). Resolution is `-lang`, then the OS locale, then English. Codes accept `de`, `en-US`, `en_us`, and `enus`.
* A mode key that looks like a language (`-help/de`) is an unknown mode and points at `-lang`. Mode names are not language codes.
* Unknown modes are a usage error with a did-you-mean suggestion. There is no prefix match (`-help/inter` is not `-help/interact`).
* `viewport`, `tui`, `txt`, and `static` are rejected. `interactive` is kept.
* `?:i`, `?:text`, `?:i,pane`, and `?:de` still work for this release. Each use prints one stderr line naming the replacement. Glued `?i` keys are rejected.
* `/` splits switch paths (`-video/codec`) and topic paths (`commit/options`) in `prohelp.switchpath`.
* Intensity is the switch's value (`-clean 2`, `-clean high`, `-verbose 0`). `prohelp.level` parses that value. Repeated `!` and `--2` / `--high` are not levels.
* Every rendered help tree includes a `compatibility` topic (CH-28). A schema can add notes with a section of the same name.
* Cross-tool help capture calls `tool -help/text`.
