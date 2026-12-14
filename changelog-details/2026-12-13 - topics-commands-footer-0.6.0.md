# Topics, Commands, an unboxed footer, and the program version (0.6.0)

Help is a directory of topics. A section is a labeled zone of a page (the grey label on a divider). The rendered help now uses those words the same way.

## What changed on the page

- The zone that lists child entries is labeled **Topics** instead of **Sections**. Its hint names the current path: `tool help <topic>` on the root page, `tool help navigation <topic>` one level down.
- The children of the `commands` topic are labeled **Commands**, with the hint `tool help commands <command>`. Any other topic can say the same with `kind "commands"`.
- A blank line separates the page lead (summary and description) from the first labeled zone.
- The boxed **Info** zone is removed. Its contents print under the box as grey text with no frame and no label, starting in the same column as the text inside the box:
  - `🌐 Locale: en` (the globe is left out when the console cannot show Unicode)
  - `Type tool -help/interact for interactive help.`
  - `A file named 'help' may be passed to tool by typing tool ./help`
- The missing-wrapper notice uses the same left column, right under that footer.
- Footer wrapping never splits an inline command such as `tool ./help` or `tool -help/interact`; the line breaks before it.
- When output is piped or redirected, the box width follows `COLUMNS` if it is set.
- The interactive window title shows the globe before the locale code.
- Emoji and East Asian wide characters count as two columns, so frames stay square.

## Schema

- `kind "commands"` on a topic marks its children as commands. A topic named `commands` is treated that way by default.
- `depends-on "a" "b"` on an entry names the siblings it builds on. Siblings are listed in conceptual order (least dependent first) with a stable topological sort; with no `depends-on` the declared order is kept. A cycle keeps declared order.
- `prohelp check` warns about a `start` topic (put first commands in an `examples` topic), a `depends-on` name that is not a sibling, and a cycle. Findings say *topic* instead of *section*.

## API

- `InterceptConfig.withVersion(string)` and `Command.appVersion`. The root page shows `Version: X` under the App line, and `-help/json` adds `version`. Pass the value from the project's version source at build time (`import("VERSION")`), never a literal.
- `prohelp.parser.conceptualOrder` / `applyConceptualOrder`, `Section.kind`, `Section.dependsOn`, `Section.listsCommands`.
- `prohelp.renderer.helpFooterLines` / `renderHelpFooter`. `renderSectionBox` no longer draws the Info zone; callers that print the box themselves add `renderHelpFooter`.
- `-help/json` marks a topic whose children are commands with `"kind": "commands"`.

The SDL tag is still `section`. Renaming it to `topic` is a separate, breaking decision.
