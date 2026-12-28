<a id="readme-top"></a>
<div align="center">
<a href="https://github.com/FreeCLI/prohelp/graphs/contributors"><img src="https://img.shields.io/github/contributors/FreeCLI/prohelp.svg?style=for-the-badge" alt="Contributors"></a>
<a href="https://github.com/FreeCLI/prohelp/network/members"><img src="https://img.shields.io/github/forks/FreeCLI/prohelp.svg?style=for-the-badge" alt="Forks"></a>
<a href="https://github.com/FreeCLI/prohelp/stargazers"><img src="https://img.shields.io/github/stars/FreeCLI/prohelp.svg?style=for-the-badge" alt="Stars"></a>
<a href="https://github.com/FreeCLI/prohelp/issues"><img src="https://img.shields.io/github/issues/FreeCLI/prohelp.svg?style=for-the-badge" alt="Issues"></a>
<a href="https://github.com/FreeCLI/prohelp/blob/main/LICENSE"><img src="https://img.shields.io/github/license/FreeCLI/prohelp.svg?style=for-the-badge" alt="License"></a>
<br />
<h3 align="center">Prohelp: Progressive CLI Help</h3>
<p align="center">
Progressive & Professional Help CLI Interceptor and Library.<br />
<a href="https://freecli.github.io/prohelp/">Explore the docs</a><br />
<br />
<a href="https://github.com/FreeCLI/prohelp/issues">Report Bug</a>
&middot;
<a href="https://github.com/FreeCLI/prohelp/issues">Request Feature</a>
</p>
</div>


## About The Project

The standard command-line help interface (`--help` or `help`) is broken. It dumps massive walls of unreadable text — and shell `help` refuses to cover PATH binaries.

**Prohelp** is a progressive help specification and reference library: a *professional-grade*, minimalist unboxed terminal documentation system with an intro-first bare-run screen, a 5-tier white/grey priority ladder with low-saturation Sage Green / Teal / Slate-Teal action colors, an optional app-controlled output background surface (plus a separate user-palette `PROHELP_COLOR_MODE=16` mode), locale-aware rendering, and an optional full-screen TUI. It also installs a shell **`help` function** (bash/zsh/fish/nu/pwsh — not cmd) that keeps builtin help for builtins and routes PATH topics through prohelp/man/info.

Docs for the wrapper: https://freecli.github.io/prohelp/shell-help.html

Prohelp is **not** a full command-line application framework. It solves progressive *help* only. For building CLI tools, use a framework and wire Prohelp in.

<p align="right">(<a href="#readme-top">back to top</a>)</p>
## Installation

### Prerequisites

* [D Compiler (DMD or LDC)](https://dlang.org/)
* [DUB (D Package Manager)](https://dub.pm/)

### Build

```powershell
dub build -c executable
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>
## Screenshots

<p><strong>Blank-run welcome screen</strong> — brief intro, links, <code>&lt;cmd&gt; -h</code>, and global <code>help &lt;cmd&gt; &lt;topic&gt;</code> (plus install line when <code>help</code> is not installed), with no usage dump:</p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/modules/ROOT/images/prohelp-welcome-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/modules/ROOT/images/prohelp-welcome-light.png">
  <img alt="ProHelp blank-run welcome screen showing help installed and not-installed states" src="docs/modules/ROOT/images/prohelp-welcome-dark.png">
</picture>

<p><strong>Usage (<code>-h</code>), topics directory, and info page</strong> — minimalist unboxed columns with blank line 1, inline <code>֍</code> start marker, and optional app icon (<code>icon</code> / <code>icon from-exe</code>):</p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/modules/ROOT/images/prohelp-usage-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/modules/ROOT/images/prohelp-usage-light.png">
  <img alt="ProHelp usage landing page, topic directory, and conformance info page" src="docs/modules/ROOT/images/prohelp-usage-dark.png">
</picture>

<p><strong>Color Meaning System</strong> — 5-tier white/grey ladder, low-saturation Sage Green / Teal / Slate-Teal interactive tokens, and branded output surface:</p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/modules/ROOT/images/prohelp-color-system-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/modules/ROOT/images/prohelp-color-system-light.png">
  <img alt="ProHelp Color Meaning System roles and app-reserved hues" src="docs/modules/ROOT/images/prohelp-color-system-dark.png">
</picture>

## Usage

### Interactive terminal tour

```powershell
pwsh -File scripts/tour.ps1
```

### CLI usage

```powershell
prohelp
prohelp -help
prohelp -help/interact
```

### Preview mode (schema interpreter)

```powershell
prohelp examples/tar.kdl -help
prohelp examples/tar.kdl -help operations
prohelp -f myapp/help.kdl -lang de -help/interact
```

### Author a schema

```powershell
prohelp init --name myapp          # writes help.kdl immediately
prohelp fill                       # questionnaire (or init --fill)
prohelp check                      # report empty / weak fields
prohelp check --strict             # fail for CI
prohelp migrate help.sdl          # convert a deprecated SDL schema to help.kdl
prohelp help.kdl -help
```

Downstream repos opt into the ship gate:

```yaml
jobs:
  prohelp:
    uses: FreeCLI/prohelp/.github/workflows/check-schema.yml@main
    with:
      strict: true   # schema-path defaults to help.kdl, then help.sdl
```

### Shell `help` wrapper (recommended)

```shell
prohelp wrapper install          # bash/zsh/fish/nu/pwsh — not cmd
prohelp wrapper status
# reload shell, then:
help tar
```

### Drop-in intercept (library)

```d
import prohelp.intercept;

void main(string[] args) {
    if (prohelp.intercept(args)) return;
    // Your CLI framework or hand-rolled parser continues here...
}
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>
## Key Features

* **Minimalist Unboxed Layout**: Flat, column-aligned Help Blocks with an unpainted blank line 1, inline single-width `֍` (`U+058D`) start marker, and trailing blank line on TTYs — no box walls or frames, clean in terminals, pipes, redirects, and log files.
* **Intro-First Blank Run**: Bare invocation shows the optional app icon (`icon "assets/icon/app.svg"`, `icon from-exe="App.exe"`, or `icon-glyph` — omitted cleanly when unset), title, summary, description, links, `<cmd> -h`, and `help <cmd> <topic>` (plus a calm `ⓘ` install notice when global `help` is missing) without dumping usage details.
* **Muted Palette & Branded Output Surfaces**: 5-tier white/grey neutral priority ladder + low-saturation Sage Green, Teal, and Slate-Teal action tokens with an optional `background "#RRGGBB"` output surface (handed back cleanly on exit). Explicit `SGR 24` underline reset prevents terminal resize bleed. Set `PROHELP_COLOR_MODE=16` to use the separate user-palette 16-color mode.
* **PowerShell Native Help Interop**: `prohelp wrapper install --shell=pwsh` installs `wrapper.pwsh.ps1` (dot-source-safe `.ps1` extension), routes `help pwsh` / `help powershell` to a scrollable terminal window when a GUI is available (`--inline` prints in place), and delegates cmdlets, aliases, and `about_*` topics directly to `Microsoft.PowerShell.Core\Get-Help`.
* **Opt-in topic windows**: `-help/interact` opens a stack of topic windows. `-help/pane` opens the single-pane viewer.
* **1-Line Integration API**: Drop into standard application `main` entries with a single line of code.
* **Hierarchical Globbing (`*`)**: Subtree glob extraction for targeted documentation chunks.
* **Multilingual Localization**: OS locale, then English. `-lang de` selects a language.
* **Sliding-scale Line Budgets**: Enforces strict screen boundaries during development.
* **Authoring loop**: `prohelp init` writes a shaped `help.kdl` (KDL 2; `help.sdl` still loads and `prohelp migrate` converts it); `prohelp fill` is the questionnaire; `prohelp check --strict` is the CI ship gate (reusable workflow included).

See [Changelog](CHANGELOG.md).

## License

Prohelp is licensed under the [Prohelp Copyleft and Disclosure License (PCDL) Version 1.0](LICENSE).

<p align="right">(<a href="#readme-top">back to top</a>)</p>
## Contact

FreeCLI — openshell@devcentr.org

* Project: https://github.com/FreeCLI/prohelp
* Site: https://freecli.org

<p align="right">(<a href="#readme-top">back to top</a>)</p>
