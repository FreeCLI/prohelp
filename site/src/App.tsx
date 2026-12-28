import { createSignal, Show } from "solid-js";

type ShotTheme = "dark" | "light";

export default function App() {
  const [activeTab, setActiveTab] = createSignal<"welcome" | "usage">("welcome");
  const [shotTheme, setShotTheme] = createSignal<ShotTheme>("dark");
  const [copiedText, setCopiedText] = createSignal<string | null>(null);

  const imgBase = `${import.meta.env.BASE_URL}images/`;

  const copyInstallCmd = () => {
    navigator.clipboard?.writeText("dub add prohelp");
    setCopiedText("Copied!");
    setTimeout(() => setCopiedText(null), 2000);
  };

  return (
    <div class="app-container">
      {/* Header */}
      <header class="header animate-fade-in" style="animation-delay: 0.05s">
        <div class="brand-logo">
          <span class="brand-glyph code-font" aria-hidden="true">֍</span>
          <span class="brand-text code-font">PROHELP</span>
        </div>
        <nav class="nav-links">
          <a href="#gallery" class="nav-link">Screenshots</a>
          <a href="./shell-help.html" class="nav-link">Shell Wrapper</a>
          <a href="https://docs.freecli.org/prohelp/" target="_blank" class="nav-link">Docs</a>
          <a href="https://github.com/FreeCLI/prohelp" target="_blank" class="nav-link">
            GitHub
            <svg style="width: 16px; height: 16px;" fill="currentColor" viewBox="0 0 24 24">
              <path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12" />
            </svg>
          </a>
        </nav>
      </header>

      {/* Hero Section */}
      <main class="hero-grid flex-grow">
        <div class="hero-content animate-fade-in" style="animation-delay: 0.1s">
          <h1 class="hero-title">
            Progressive &amp; Minimalist <br />
            <span class="gradient-teal">Command-Line Help</span>
          </h1>
          <p class="hero-description">
            Unboxed Help Blocks, intro-first blank runs, a 5-tier white/grey priority ladder with muted Sage Green, Teal, and Slate-Teal action colors, branded output surfaces, and an opt-in interactive topic browser — powered by a single <code class="code-font">help.kdl</code> schema.
          </p>

          <div class="action-row">
            <a href="https://docs.freecli.org/prohelp/" target="_blank" class="cta-button">
              Read the Docs
            </a>
            <button onClick={copyInstallCmd} class="copy-button code-font" type="button">
              <span class="text-teal">dub add prohelp</span>
              <span class="text-gray-sm">{copiedText() || "Copy"}</span>
            </button>
          </div>
        </div>

        {/* Live Unboxed Preview */}
        <div class="simulator-container animate-fade-in" style="animation-delay: 0.15s">
          <div class="tab-row">
            <button
              type="button"
              onClick={() => setActiveTab("welcome")}
              class={`tab-button ${activeTab() === "welcome" ? "active" : ""}`}
            >
              Blank Run (Welcome)
            </button>
            <button
              type="button"
              onClick={() => setActiveTab("usage")}
              class={`tab-button ${activeTab() === "usage" ? "active" : ""}`}
            >
              Usage (<code>-h</code>)
            </button>
          </div>

          <div class="terminal-window">
            <div class="terminal-header">
              <div class="window-dots">
                <span class="dot dot-red"></span>
                <span class="dot dot-yellow"></span>
                <span class="dot dot-green"></span>
              </div>
              <span class="terminal-title code-font">
                tar — {activeTab() === "welcome" ? "bare run" : "usage topic"}
              </span>
              <div style="width: 48px;"></div>
            </div>

            <div class="ph-viewport code-font">
              <Show when={activeTab() === "welcome"}>
                <div class="ph-prompt">$ tar</div>
                <div class="ph-surface">
                  <div>
                    <span class="ph-marker">֍</span>{"  "}
                    <span class="ph-l1">GNU tar</span>{" "}
                    <span class="ph-l5">(tar) —</span>{" "}
                    <span class="ph-l2">Tape archiver utility</span>
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-l2">
                    An archiver utility used to combine multiple files into a single archive file, often referred to as a 'tarball'.
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-heading">Links:</div>
                  <div class="ph-row">
                    <span class="ph-key">Docs</span>
                    <span class="ph-link">https://www.gnu.org/software/tar/manual/</span>
                  </div>
                  <div class="ph-row">
                    <span class="ph-key">Repo</span>
                    <span class="ph-link">https://www.gnu.org/software/tar/</span>
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-l3">
                    Type <span class="ph-l5">`</span>
                    <span class="ph-cmd">tar</span> <span class="ph-flag">-h</span>
                    <span class="ph-l5">`</span> for usage details, or{" "}
                    <span class="ph-l5">`</span>
                    <span class="ph-cmd">tar help topics</span>
                    <span class="ph-l5">`</span> to browse all topics.
                  </div>
                  <div class="ph-l4">
                    Or use <span class="ph-l5">`</span>
                    <span class="ph-cmd">help tar</span> <span class="ph-l3">&lt;topic&gt;</span>
                    <span class="ph-l5">`</span> with the global{" "}
                    <span class="ph-l5">`</span>
                    <span class="ph-cmd">help</span>
                    <span class="ph-l5">`</span> command.
                  </div>
                </div>
              </Show>

              <Show when={activeTab() === "usage"}>
                <div class="ph-prompt">$ tar -h</div>
                <div class="ph-surface">
                  <div>
                    <span class="ph-marker">֍</span>{"  "}
                    <span class="ph-l1">tar</span>{" "}
                    <span class="ph-l5">—</span>{" "}
                    <span class="ph-l2">Tape archiver utility</span>
                  </div>
                  <div class="ph-l4">
                    For all help topics, type <span class="ph-l5">`</span>
                    <span class="ph-cmd">tar help topics</span>
                    <span class="ph-l5">`</span>. Usage topic is printed below.
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-heading">Usage:</div>
                  <div class="ph-row">
                    <span>
                      <span class="ph-cmd">tar</span> <span class="ph-l3">[operation] [options] [files...]</span>
                    </span>
                    <span class="ph-l4">Create, extract, or list archives</span>
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-heading">Topics:</div>
                  <div class="ph-row">
                    <span class="ph-cmd">operations</span>
                    <span class="ph-l4">Create, extract, and list archive members</span>
                  </div>
                  <div class="ph-row">
                    <span class="ph-cmd">modifiers</span>
                    <span class="ph-l4">Compression formats and file selection</span>
                  </div>
                  <div class="ph-row">
                    <span class="ph-cmd">examples</span>
                    <span class="ph-l4">Common workflows to try first</span>
                  </div>
                  <div class="ph-spacer"></div>
                  <div class="ph-l5">
                    <span class="ph-ok">✓</span> Global <span class="ph-l5">`</span>
                    <span class="ph-cmd">help</span>
                    <span class="ph-l5">`</span> app is installed:{" "}
                    <span class="ph-l5">`</span>
                    <span class="ph-cmd">help tar</span> <span class="ph-l3">&lt;topic&gt;</span>
                    <span class="ph-l5">`</span> works in this shell.
                  </div>
                </div>
              </Show>
            </div>

            <div class="terminal-status-bar">
              Branded output surface (#0A0D12) · handed cleanly back to terminal on exit · 16-color mode via PROHELP_COLOR_MODE=16
            </div>
          </div>
        </div>
      </main>

      {/* Reference Screenshot Gallery */}
      <section id="gallery" class="ref-gallery">
        <div class="ref-gallery-head">
          <div>
            <h2 class="ref-gallery-title">Reference Screenshots</h2>
            <p class="ref-gallery-sub">
              Real ANSI output rendered with Consolas across both Dark and Light terminal themes.
            </p>
          </div>
          <div class="theme-toggle" role="group" aria-label="Screenshot theme">
            <button
              type="button"
              class={`tab-button ${shotTheme() === "dark" ? "active" : ""}`}
              onClick={() => setShotTheme("dark")}
            >
              Dark
            </button>
            <button
              type="button"
              class={`tab-button ${shotTheme() === "light" ? "active" : ""}`}
              onClick={() => setShotTheme("light")}
            >
              Light
            </button>
          </div>
        </div>

        <figure class="ref-card">
          <img
            src={`${imgBase}prohelp-welcome-${shotTheme()}.png`}
            alt={`ProHelp blank-run welcome screen (${shotTheme()} theme)`}
            loading="lazy"
          />
          <figcaption>
            <strong>Blank-run welcome screen</strong> — brief intro, links, local <code>-h</code>, and global <code>help &lt;cmd&gt; &lt;topic&gt;</code> (showing both installed and not-installed states), with no usage dump.
          </figcaption>
        </figure>

        <figure class="ref-card">
          <img
            src={`${imgBase}prohelp-usage-${shotTheme()}.png`}
            alt={`ProHelp usage landing page, topics directory, and info page (${shotTheme()} theme)`}
            loading="lazy"
          />
          <figcaption>
            <strong>Usage (<code>-h</code>), topics directory, and info page</strong> — unboxed column alignment, unpainted blank line 1, inline <code>֍</code> start marker, and optional app icon.
          </figcaption>
        </figure>

        <figure class="ref-card">
          <img
            src={`${imgBase}prohelp-color-system-${shotTheme()}.png`}
            alt={`ProHelp color meaning system roles and app-reserved hues (${shotTheme()} theme)`}
            loading="lazy"
          />
          <figcaption>
            <strong>Color meaning system</strong> — 5-tier white/grey priority ladder, low-saturation Sage Green / Teal / Slate-Teal interactive tokens, and branded output surface leaving vivid hues free for apps.
          </figcaption>
        </figure>
      </section>

      {/* Feature Grid */}
      <section id="features" class="feature-section">
        <div class="feature-card span-2">
          <div class="feature-tag">Intro-First Design</div>
          <h3>Calm Blank Runs, Full Depth on Demand</h3>
          <p>
            Running a tool bare shows its identity icon, title, summary, description, standardized links, <code>&lt;cmd&gt; -h</code>, and global <code>help &lt;cmd&gt; &lt;topic&gt;</code> — never a wall of flags. Large command lists paginate cleanly at section boundaries instead of culling options.
          </p>
        </div>

        <div class="feature-card">
          <div class="feature-tag">No Box Walls</div>
          <h3>Unboxed Help Blocks</h3>
          <p>
            Flat, column-aligned text with an unpainted blank line 1, inline single-width <code>֍</code> start marker, and trailing blank line on TTYs. Clean in terminals, Unix pipes, redirects, CI logs, and AI agents with zero frame clutter.
          </p>
        </div>

        <div class="feature-card">
          <div class="feature-tag">Analogous Palette</div>
          <h3>5-Tier Neutral + Muted Actions</h3>
          <p>
            Five shades of white/grey separate titles, prose, operands, descriptions, and chrome. Sage green commands, teal flags, and slate-teal links feel related yet distinct while preserving vivid hues for apps.
          </p>
        </div>

        <div class="feature-card">
          <div class="feature-tag">Branded Surfaces &amp; Icons</div>
          <h3>Optional Output Background &amp; Icon Slot</h3>
          <p>
            Apps can set <code>background "#0A0D12"</code> to distinguish output blocks in scrollback (cleanly reset on exit with explicit <code>SGR 24</code>; disabled under <code>PROHELP_COLOR_MODE=16</code>) and declare <code>icon "assets/icon/app.svg"</code> or <code>icon from-exe="App.exe"</code> (cleanly omitted when unset).
          </p>
        </div>

        <div class="feature-card">
          <div class="feature-tag">Developer Integration</div>
          <h3>1-Line Intercept &amp; <code>help.kdl</code></h3>
          <p>
            Drop <code>prohelp.interceptHelp(args)</code> at the top of <code>main</code>. Author help in KDL 2, Markdown, AsciiDoc, or CentrMark, and gate PRs with <code>prohelp check --strict</code>.
          </p>
        </div>
      </section>

      {/* Code Integration Block */}
      <section class="code-section">
        <h3 class="code-title code-font">// 1-Line Drop-In Integration (Dlang)</h3>
        <pre class="code-block code-font">
<span class="code-keyword">import</span> prohelp.intercept;

<span class="code-keyword">int</span> <span class="text-teal">main</span>(string[] args) &#123;
    <span class="code-keyword">auto</span> h = interceptHelp(args);
    <span class="code-keyword">if</span> (h.consumed) <span class="code-keyword">return</span> h.exitCode; <span class="code-keyword">// 0 for help, 2 for usage errors</span>

    <span class="code-keyword">// Normal command logic and argument parsing continues here...</span>
    <span class="code-keyword">return</span> 0;
&#125;
        </pre>
      </section>

      {/* Footer */}
      <footer class="footer">
        <span>© {new Date().getFullYear()} FreeCLI. Built for calm, readable command lines.</span>
        <div class="footer-links">
          <a href="https://github.com/FreeCLI/prohelp/blob/main/LICENSE" class="footer-link">PCDL-1.0 License</a>
          <span>·</span>
          <a href="https://docs.freecli.org/prohelp/" class="footer-link">Documentation</a>
          <span>·</span>
          <a href="./shell-help.html" class="footer-link">Shell Wrapper</a>
        </div>
      </footer>
    </div>
  );
}
