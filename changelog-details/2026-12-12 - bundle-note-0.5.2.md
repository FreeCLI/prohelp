# 0.5.2: long names that look like bundles are allowed

NS-15 item 3 was narrowed on 2026-12-12. A long option whose letters are all declared short options, such as tar's `--xz` beside `-x` and `-z`, is allowed.

- `--xz` always means the long option.
- One-dash `-xz` is read as the GNU bundle `-x -z`, so such a long option is reached only as `--xz`.
- `prohelp check` no longer fails on this. It reports an info note: "long option 'xz' is spelled only as '--xz'; '-xz' is read as a bundle of declared short options". An info note does not fail `--strict`, so `prohelp check examples/tar.sdl --strict` passes again.

`classifyOption` in `prohelp.optsyntax` follows the same rule.
