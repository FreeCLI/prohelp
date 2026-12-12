# 2026-12-12 — Readable section lists, wrapped commands, and real docs links (0.4.1)

* Sections and options print as two columns. Names line up on the left and every summary starts in the same column. A long summary wraps under its column; it is no longer cut to 28 characters with `...` and pushed to the right edge.
* Inline subsection lists (`[ensure|serve|...]`) print under the summary column on their own lines.
* Long usage lines in a section body (lines that start with the program name or `$ `) and example commands wrap inside the box with a hanging indent, so they keep their shape and never run past the right edge.
* The `Docs:` line is hidden when `docs` only repeats the repository: the repo URL itself, a `#readme` anchor, or a file inside the repo. `prohelp check` warns so the author can point `docs` at a real page, such as docs.freecli.org.
* The missing-wrapper notice is two lines: what is missing, and the one command to fix it with the docs link.
