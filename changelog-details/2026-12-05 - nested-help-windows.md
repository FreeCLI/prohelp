# Nested topic windows (2026-12-05)

* `?:i` opens a stack of topic windows. Esc or Backspace closes the top window and returns to the one beneath it.
* The single-pane viewport remains the fallback. `?:i,pane` forces it. The suffix `pane` is a provisional name.
* Topic bodies keep a document model (headings, paragraphs, lists, code blocks, and links) beside the existing plain-text conversion. Text mode is unchanged.
* A link target may be a topic path (`git/commit/options` or `git commit options`) or another tool (`git:commit/options`). A tool that is not installed is shown as missing and cannot be opened.
* The terminal reader stays the hand-rolled one shared with the single-pane viewport. arsd.terminal is not added: it would own raw mode a second time and would not replace the Windows console setup already in this library.
* The host window-messaging client is not in this library. shell-framework owns that schema. A later client would live in a sibling folder, `prohelp-windows`, as a thin stub.
