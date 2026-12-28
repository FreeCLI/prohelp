#!/usr/bin/env node
/**
 * Renders real ProHelp ANSI terminal outputs to crisp Dark & Light PNGs
 * using headless Chrome/Edge (zero visible windows, Consolas typography).
 *
 * Usage:
 *   node scripts/render-screenshots.mjs --before-dir <dir> --out-dir <dir> [--exe ./prohelp.exe]
 */

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..");

function parseArgs(argv) {
  const args = {
    exe: path.join(repoRoot, process.platform === "win32" ? "prohelp.exe" : "prohelp"),
    beforeDir: "",
    outDir: path.join(repoRoot, "docs", "modules", "ROOT", "images"),
    siteImagesDir: path.join(repoRoot, "site", "public", "images"),
    includeComparison: false,
    cols: "88",
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--exe" && argv[i + 1]) args.exe = path.resolve(argv[++i]);
    else if (a === "--before-dir" && argv[i + 1]) args.beforeDir = path.resolve(argv[++i]);
    else if (a === "--out-dir" && argv[i + 1]) args.outDir = path.resolve(argv[++i]);
    else if (a === "--site-images-dir" && argv[i + 1]) args.siteImagesDir = path.resolve(argv[++i]);
    else if (a === "--include-comparison") args.includeComparison = true;
    else if (a === "--cols" && argv[i + 1]) args.cols = argv[++i];
  }
  return args;
}

function findBrowser() {
  const candidates =
    process.platform === "win32"
      ? [
          "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
          "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
          "C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe",
        ]
      : [
          "/usr/bin/google-chrome",
          "/usr/bin/chromium",
          "/usr/bin/chromium-browser",
          "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        ];
  for (const c of candidates) {
    if (fs.existsSync(c)) return c;
  }
  throw new Error("No headless Chromium/Chrome/Edge executable found.");
}

function runCapture(exe, cmdArgs, extraEnv = {}) {
  const env = {
    ...process.env,
    TERM: "xterm-256color",
    COLORTERM: "truecolor",
    FORCE_COLOR: "1",
    PROHELP_FORCE_TTY: "1",
    PROHELP_UNICODE: "1",
    COLUMNS: "88",
    LINES: "48",
    ...extraEnv,
  };
  delete env.NO_COLOR;
  delete env.PROHELP_QUIET;
  const r = spawnSync(exe, cmdArgs, {
    cwd: repoRoot,
    env,
    encoding: "utf8",
    windowsHide: true,
    timeout: 15000,
  });
  return (r.stdout || "").replace(/\r\n/g, "\n").replace(/\n+$/, "");
}

function readOptional(filePath) {
  if (!filePath || !fs.existsSync(filePath)) return null;
  return fs.readFileSync(filePath, "utf8").replace(/\r\n/g, "\n").replace(/\n+$/, "");
}

function escapeHtml(s) {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function ansiToHtml(text) {
  const renderLine = (line) => {
    const bgMatch = /^\x1b\[48;2;(\d+);(\d+);(\d+)m/.exec(line);
    const hasEl = line.includes("\x1b[K");
    const lineBg = bgMatch && hasEl ? `rgb(${bgMatch[1]},${bgMatch[2]},${bgMatch[3]})` : null;
    const cleaned = line.replace(/\x1b\[K/g, "");
    const re = /\x1b\[([0-9;]*)m/g;
    let state = { bold: false, dim: false, underline: false, fg: null, rgb: null, bg: null };
    let out = "";
    let last = 0;

    const spanOpen = () => {
      const cls = [];
      const styles = [];
      if (state.bold) cls.push("a-b");
      if (state.dim) cls.push("a-d");
      if (state.underline) cls.push("a-u");
      if (state.fg) cls.push(`a-${state.fg}`);
      if (state.rgb) styles.push(`color:${state.rgb}`);
      if (state.bg && !lineBg) styles.push(`background:${state.bg}`);
      return cls.length || styles.length
        ? `<span${cls.length ? ` class="${cls.join(" ")}"` : ""}${styles.length ? ` style="${styles.join(";")}"` : ""}>`
        : "";
    };

    const emitChunk = (chunk) => {
      if (!chunk) return;
      const open = spanOpen();
      out += open ? `${open}${escapeHtml(chunk)}</span>` : escapeHtml(chunk);
    };

    let m;
    while ((m = re.exec(cleaned)) !== null) {
      emitChunk(cleaned.slice(last, m.index));
      const codes = m[1] ? m[1].split(";").map((n) => parseInt(n, 10)) : [0];
      for (let i = 0; i < codes.length; i++) {
        const c = codes[i];
        if (c === 0 || Number.isNaN(c)) state = { bold: false, dim: false, underline: false, fg: null, rgb: null, bg: null };
        else if (c === 1) state.bold = true;
        else if (c === 2) state.dim = true;
        else if (c === 4) state.underline = true;
        else if (c === 22) { state.bold = false; state.dim = false; }
        else if (c === 24) state.underline = false;
        else if (c === 38 && codes[i + 1] === 2 && i + 4 < codes.length) {
          state.fg = null;
          state.rgb = `rgb(${codes[i + 2]},${codes[i + 3]},${codes[i + 4]})`;
          i += 4;
        }
        else if (c === 48 && codes[i + 1] === 2 && i + 4 < codes.length) {
          state.bg = `rgb(${codes[i + 2]},${codes[i + 3]},${codes[i + 4]})`;
          i += 4;
        }
        else if (c === 39) { state.fg = null; state.rgb = null; }
        else if (c === 49) { state.bg = null; }
        else if (c >= 30 && c <= 37) { state.rgb = null; state.fg = `c${c}`; }
        else if (c >= 90 && c <= 97) { state.rgb = null; state.fg = `c${c}`; }
      }
      last = re.lastIndex;
    }
    emitChunk(cleaned.slice(last));
    if (lineBg) {
      return `<span class="tty-bg" style="background:${lineBg}">${out || " "}</span>`;
    }
    return out + "\n";
  };
  return text.split("\n").map(renderLine).join("").replace(/\n$/, "");
}

const THEMES = {
  dark: {
    pageBg: "#0b0e14",
    termBg: "#11161f",
    chromeBg: "#171d28",
    border: "#252e3e",
    fg: "#e6edf3",
    dim: "#8291a5",
    label: "#9aa8bc",
    subtext: "#8b9bb0",
    dot1: "#ff5f57",
    dot2: "#febc2e",
    dot3: "#28c840",
    c30: "#485160",
    c31: "#f47067",
    c32: "#57ab5a",
    c33: "#c69026",
    c34: "#539bf5",
    c35: "#b083f0",
    c36: "#39c5cf",
    c37: "#cdd9e5",
    c90: "#768390",
    c91: "#ff938a",
    c92: "#6bc46d",
    c93: "#daaa3f",
    c94: "#6cb6ff",
    c95: "#dcbdfb",
    c96: "#56d4dd",
    c97: "#ffffff",
  },
  light: {
    pageBg: "#f2f4f8",
    termBg: "#ffffff",
    chromeBg: "#e9edf3",
    border: "#cfd7e2",
    fg: "#1f2328",
    dim: "#5e6a78",
    label: "#3d4652",
    subtext: "#4f5b69",
    dot1: "#ff5f57",
    dot2: "#febc2e",
    dot3: "#28c840",
    c30: "#24292f",
    c31: "#cf222e",
    c32: "#1a7f37",
    c33: "#9a6700",
    c34: "#0969da",
    c35: "#8250df",
    c36: "#0b7285",
    c37: "#57606a",
    c90: "#656d76",
    c91: "#a40e26",
    c92: "#116329",
    c93: "#7d4e00",
    c94: "#0550ae",
    c95: "#6639ba",
    c96: "#0c8599",
    c97: "#1f2328",
  },
};

function baseCss(t) {
  return `
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      background: ${t.pageBg};
      color: ${t.fg};
      font-family: "Segoe UI", system-ui, -apple-system, sans-serif;
      -webkit-font-smoothing: antialiased;
    }
    .canvas {
      padding: 28px 32px;
      display: inline-block;
      min-width: 100%;
    }
    .doc-head {
      margin-bottom: 18px;
      display: flex;
      justify-content: space-between;
      align-items: baseline;
      gap: 24px;
    }
    .doc-head h1 {
      font-size: 18px;
      font-weight: 600;
      letter-spacing: -0.01em;
      color: ${t.fg};
    }
    .doc-head .meta {
      font-size: 12px;
      color: ${t.subtext};
    }
    .grid-2 {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: 18px;
      align-items: start;
    }
    .stack {
      display: flex;
      flex-direction: column;
      gap: 18px;
    }
    .term {
      background: ${t.termBg};
      border: 1px solid ${t.border};
      border-radius: 10px;
      overflow: hidden;
      box-shadow: 0 8px 24px rgba(0, 0, 0, ${t === THEMES.dark ? "0.35" : "0.08"});
    }
    .term-bar {
      background: ${t.chromeBg};
      border-bottom: 1px solid ${t.border};
      padding: 8px 14px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      font-size: 12px;
      color: ${t.label};
    }
    .term-bar .dots { display: inline-flex; gap: 6px; margin-right: 10px; }
    .dot { width: 9px; height: 9px; border-radius: 50%; display: inline-block; }
    .term-bar .left { display: flex; align-items: center; font-weight: 600; }
    .term-bar .cmd {
      font-family: Consolas, "Cascadia Mono", ui-monospace, monospace;
      font-size: 11.5px;
      color: ${t.subtext};
    }
    pre.tty {
      font-family: Consolas, "Cascadia Mono", ui-monospace, monospace;
      font-size: 13px;
      line-height: 1.48;
      padding: 16px 20px;
      white-space: pre;
      color: ${t.fg};
      overflow: hidden;
    }
    .prompt { color: ${t.subtext}; }
    .tty-bg { display: block; margin: 0 -20px; padding: 0 20px; min-height: 1.48em; }
    .a-b { font-weight: 700; }
    .a-d { color: ${t.dim}; opacity: ${t === THEMES.dark ? "0.92" : "0.95"}; }
    .a-u { text-decoration: underline; text-underline-offset: 2px; }
    .a-c30 { color: ${t.c30}; } .a-c31 { color: ${t.c31}; } .a-c32 { color: ${t.c32}; }
    .a-c33 { color: ${t.c33}; } .a-c34 { color: ${t.c34}; } .a-c35 { color: ${t.c35}; }
    .a-c36 { color: ${t.c36}; } .a-c37 { color: ${t.c37}; }
    .a-c90 { color: ${t.c90}; } .a-c91 { color: ${t.c91}; } .a-c92 { color: ${t.c92}; }
    .a-c93 { color: ${t.c93}; } .a-c94 { color: ${t.c94}; } .a-c95 { color: ${t.c95}; }
    .a-c96 { color: ${t.c96}; } .a-c97 { color: ${t.c97}; }
    .badge {
      display: inline-block;
      font-size: 10.5px;
      font-weight: 600;
      padding: 2px 7px;
      border-radius: 999px;
      border: 1px solid ${t.border};
      color: ${t.label};
      margin-left: 8px;
      text-transform: uppercase;
      letter-spacing: 0.04em;
    }
    .badge-new { color: ${t.c36}; border-color: ${t.c36}; }
    .swatches {
      width: 100%;
      border-collapse: collapse;
      font-size: 13px;
    }
    .swatches th {
      text-align: left;
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: 0.05em;
      color: ${t.subtext};
      padding: 10px 14px;
      border-bottom: 1px solid ${t.border};
      background: ${t.chromeBg};
    }
    .swatches td {
      padding: 11px 14px;
      border-bottom: 1px solid ${t.border};
      vertical-align: middle;
    }
    .swatches tr:last-child td { border-bottom: none; }
    .mono { font-family: Consolas, "Cascadia Mono", ui-monospace, monospace; }
    .free-strip {
      display: flex;
      gap: 12px;
      flex-wrap: wrap;
      padding: 16px 18px;
    }
    .hue-pill {
      display: inline-flex;
      align-items: center;
      gap: 8px;
      padding: 6px 12px;
      border-radius: 8px;
      border: 1px solid ${t.border};
      font-size: 12.5px;
      font-family: Consolas, monospace;
      color: ${t.fg};
      white-space: nowrap;
    }
    .hue-dot { width: 11px; height: 11px; border-radius: 50%; }
  `;
}

function termCard(title, cmd, ansiBody, theme, badge = "", isNew = false) {
  const bHtml = badge ? `<span class="badge ${isNew ? "badge-new" : ""}">${escapeHtml(badge)}</span>` : "";
  return `
    <section class="term">
      <div class="term-bar">
        <div class="left">
          <span class="dots">
            <span class="dot" style="background:${theme.dot1}"></span>
            <span class="dot" style="background:${theme.dot2}"></span>
            <span class="dot" style="background:${theme.dot3}"></span>
          </span>
          <span>${escapeHtml(title)}</span>${bHtml}
        </div>
        <span class="cmd">${escapeHtml(cmd)}</span>
      </div>
      <pre class="tty"><span class="prompt">$ ${escapeHtml(cmd)}</span>
${ansiToHtml(ansiBody)}</pre>
    </section>
  `;
}

function wrapPage(title, subtitle, bodyHtml, theme) {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<style>${baseCss(theme)}</style>
</head>
<body>
  <div class="canvas" id="root">
    <div class="doc-head">
      <h1>${escapeHtml(title)}</h1>
      <div class="meta">${escapeHtml(subtitle)}</div>
    </div>
    ${bodyHtml}
  </div>
</body>
</html>`;
}

function renderPng(browser, html, outPng, width, height) {
  const tmpHtml = path.join(os.tmpdir(), `prohelp-shot-${Date.now()}-${Math.random().toString(16).slice(2)}.html`);
  fs.writeFileSync(tmpHtml, html, "utf8");
  try {
    const fileUrl = "file:///" + tmpHtml.replace(/\\/g, "/");
    const r = spawnSync(
      browser,
      [
        "--headless=new",
        "--disable-gpu",
        "--hide-scrollbars",
        "--no-sandbox",
        `--window-size=${width},${height}`,
        `--screenshot=${outPng}`,
        fileUrl,
      ],
      { windowsHide: true, timeout: 30000 }
    );
    if (r.status !== 0 || !fs.existsSync(outPng)) {
      throw new Error(`Screenshot failed for ${outPng}: ${r.stderr?.toString() || r.status}`);
    }
    console.log(`Rendered ${path.basename(outPng)} (${fs.statSync(outPng).size} bytes)`);
  } finally {
    try { fs.unlinkSync(tmpHtml); } catch {}
  }
}

function buildColorSystemBody(theme, mode) {
  const isLight = mode === "light";
  const p = isLight
    ? {
        title: "\x1b[1;38;2;17;22;29m",
        label: "\x1b[1;38;2;36;43;52m",
        prose: "\x1b[38;2;45;53;63m",
        operand: "\x1b[38;2;70;80;93m",
        secondary: "\x1b[38;2;95;107;122m",
        muted: "\x1b[38;2;115;127;142m",
        cmd: "\x1b[1;38;2;45;117;82m",
        flag: "\x1b[38;2;38;108;115m",
        link: "\x1b[4;38;2;46;98;126m",
        ok: "\x1b[38;2;52;118;72m",
        err: "\x1b[38;2;158;66;64m",
      }
    : {
        title: "\x1b[1;38;2;242;245;248m",
        label: "\x1b[1;38;2;214;221;229m",
        prose: "\x1b[38;2;207;214;222m",
        operand: "\x1b[38;2;174;184;197m",
        secondary: "\x1b[38;2;140;151;167m",
        muted: "\x1b[38;2;109;121;138m",
        cmd: "\x1b[1;38;2;130;191;158m",
        flag: "\x1b[38;2;112;174;178m",
        link: "\x1b[4;38;2;118;166;189m",
        ok: "\x1b[38;2;126;184;142m",
        err: "\x1b[38;2;196;126;124m",
      };
  const r = "\x1b[0m";
  const sep = `  ${p.muted}·${r}  `;
  const rows = [
    ["L1 · Title / App name", isLight ? "#11161D" : "#F2F5F8", "Peak Bold", `${p.flag}֍${r}  ${p.title}ProHelp${r} ${p.muted}0.8.0${r}`, "Eternity sign (֍) + optional app icon + peak title"],
    ["L2 · Section heading", isLight ? "#242B34" : "#D6DDE5", "Primary Bold", `${p.label}Commands:${r}${sep}${p.label}Links:${r}${sep}${p.label}Usage:${r}`, "Own line + colon; structural divider"],
    ["L2 · Prose & values", isLight ? "#2D353F" : "#CFD6DE", "Primary Ink", `${p.prose}Schema-driven progressive help for CLI apps.${r}`, "Intro copy, tagline, and About values"],
    ["L3 · Operands & cues", isLight ? "#46505D" : "#AEB8C5", "Cool Silver", `${p.operand}<command>${r}${sep}${p.operand}[path]${r}${sep}${p.operand}NAME${r}`, "Substituted args & primary help cues"],
    ["L4 · Secondary prose", isLight ? "#5F6B7A" : "#8C97A7", "Mid Slate Grey", `${p.secondary}Create a starter help.kdl schema${r}`, "Row descriptions & conformance text"],
    ["L5 · Quiet chrome", isLight ? "#737F8E" : "#6D798A", "Quiet Grey", `${p.muted}Version · (0.8.0) · — · \` · Page 1/2${r}`, "Metadata keys, version, dashes & backticks"],
    ["Command / verb", isLight ? "#2D7552" : "#82BF9E", "Muted Sage Bold", `${p.cmd}prohelp help${r}${sep}${p.cmd}help tar extract${r}`, "Primary interactive action (analogous green)"],
    ["Flag / option", isLight ? "#266C73" : "#70AEB2", "Muted Teal", `${p.flag}--strict${r}${sep}${p.flag}--name${r}${sep}${p.flag}-h${r}`, "Related modifier (green-blue neighbor)"],
    ["Link / URL", isLight ? "#2E627E" : "#76A6BD", "Slate-Teal Underline", `${p.link}https://prohelp.freecli.org${r}`, "External target (cool teal-blue neighbor)"],
    ["Start marker", isLight ? "#266C73" : "#70AEB2", "Single Glyph", `${p.flag}֍${r}  ${p.muted}(ASCII: ::)${r}`, "Always first before optional icon/name (blank line 1)"],
    ["Output surface (bg)", isLight ? "#F8FAFC" : "#0A0D12", "Imposed Surface", `${p.muted}background "#RRGGBB"${r}`, "Handed back after output; off in user-16 mode"],
    ["Composed syntax", "3-class", "Sage + Silver + Teal", `${p.cmd}prohelp init${r} ${p.operand}[path]${r} ${p.flag}--name${r} ${p.operand}NAME${r}`, "Command, operand, and flag read as a family"],
    ["Status & info glyphs", isLight ? "#347648 / #9E4240 / #5F6B7A" : "#7EB88E / #C47E7C / #8C97A7", "Moss / Terracotta / L4", `${p.ok}✓${r} ${p.muted}ok${r}  ${p.err}✗${r} ${p.operand}unverified${r}  ${p.secondary}ⓘ${r} ${p.operand}notice${r}`, "✓/✗ in help info; calm ⓘ for missing-help notice"],
  ];
  const trs = rows
    .map(
      ([role, sgr, look, sample, note]) => `
      <tr>
        <td style="font-weight:600;white-space:nowrap">${escapeHtml(role)}</td>
        <td class="mono" style="color:${theme.subtext};white-space:nowrap;font-size:12px">${escapeHtml(sgr)}</td>
        <td style="color:${theme.label};white-space:nowrap">${escapeHtml(look)}</td>
        <td class="mono" style="white-space:nowrap">${ansiToHtml(sample)}</td>
        <td style="color:${theme.dim};font-size:12px">${escapeHtml(note)}</td>
      </tr>`
    )
    .join("");

  const freeHues = [
    ["Yellow / Amber", theme.c33, "warnings"],
    ["Orange", isLight ? "#b85d19" : "#d98c4a", "cautions"],
    ["Red prose", theme.c31, "errors / diffs"],
    ["Purple / Magenta", theme.c35, "types / regex"],
    ["Vivid Blue", theme.c34, "info / paths"],
    ["Vivid Green prose", theme.c32, "pass / ok"],
  ];
  const pills = freeHues
    .map(
      ([name, hex, use]) =>
        `<div class="hue-pill"><span class="hue-dot" style="background:${hex}"></span><strong>${escapeHtml(name)}</strong><span style="color:${theme.dim}">${escapeHtml(use)}</span></div>`
    )
    .join("");

  return `
    <div class="stack">
      <section class="term">
        <div class="term-bar">
          <div class="left">ProHelp Color Roles — 5-Tier Neutral Ladder + Low-Saturation Green / Teal / Slate-Teal</div>
          <span class="cmd">TrueColor adaptive · ANSI-16 fallback (PROHELP_COLOR_MODE=16) · NO_COLOR safe</span>
        </div>
        <table class="swatches">
          <thead>
            <tr><th>Role</th><th>Token</th><th>Look</th><th>Sample</th><th>Meaning</th></tr>
          </thead>
          <tbody>${trs}</tbody>
        </table>
      </section>
      <section class="term">
        <div class="term-bar">
          <div class="left">Hues Left Free for Individual Apps</div>
          <span class="cmd">Low-saturation sage/teal/slate-teal stays quiet so app domain hues pop</span>
        </div>
        <div class="free-strip" style="flex-wrap:nowrap;justify-content:space-between">${pills}</div>
      </section>
    </div>
  `;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  fs.mkdirSync(args.outDir, { recursive: true });
  const browser = findBrowser();

  const colsEnv = { COLUMNS: args.cols };
  const beforeBare = readOptional(path.join(args.beforeDir, "prohelp-bare.ansi"));
  const beforeHelp = readOptional(path.join(args.beforeDir, "prohelp-help.ansi"));
  const legacyBoxed = readOptional(path.join(args.beforeDir, "legacy-boxed.ansi"));

  for (const mode of ["dark", "light"]) {
    const t = THEMES[mode];
    const modeLabel = mode === "dark" ? "Dark Theme (Windows Terminal)" : "Light Theme (One Half Light)";
    const envMode = { ...colsEnv, PROHELP_THEME: mode };

    const afterWelcomeInstalled = runCapture(args.exe, [], { ...envMode, PROHELP_SIMULATE_HELP_APP: "1" });
    const afterWelcomeMissing = runCapture(args.exe, [], { ...envMode, PROHELP_SIMULATE_HELP_APP: "0" });
    const afterTarInstalled = runCapture(args.exe, ["examples/tar.kdl"], { ...envMode, PROHELP_SIMULATE_HELP_APP: "1" });
    const afterTarMissing = runCapture(args.exe, ["examples/tar.kdl"], { ...envMode, PROHELP_SIMULATE_HELP_APP: "0" });
    const afterHelp = runCapture(args.exe, ["-h"], { ...envMode, PROHELP_SIMULATE_HELP_APP: "1" });
    const afterTopics = runCapture(args.exe, ["help", "topics"], { ...envMode, PROHELP_SIMULATE_HELP_APP: "1" });
    const afterInfo = runCapture(args.exe, ["help", "info"], { ...envMode, PROHELP_SIMULATE_HELP_APP: "1" });

    // 1. Welcome screen (both `help` installed & NOT installed states)
    const welcomeHtml = wrapPage(
      "ProHelp — Redesigned Blank-Run Welcome Screen",
      `5-tier neutral ladder · Muted Sage Green / Teal / Slate-Teal · ${modeLabel}`,
      `<div class="grid-2">
        ${termCard("prohelp (help installed)", "prohelp", afterWelcomeInstalled, t, "New", true)}
        ${termCard("prohelp (help NOT installed)", "prohelp", afterWelcomeMissing, t, "New", true)}
        ${termCard("tar preview (help installed)", "prohelp examples/tar.kdl", afterTarInstalled, t, "New", true)}
        ${termCard("tar preview (help NOT installed)", "prohelp examples/tar.kdl", afterTarMissing, t, "New", true)}
      </div>`,
      t
    );
    renderPng(browser, welcomeHtml, path.join(args.outDir, `prohelp-welcome-${mode}.png`), 1540, 885);

    // 2. Usage (-h), topics, and info pages
    const usageHtml = wrapPage(
      "ProHelp — Usage, Topics, and Info",
      `Minimalist unboxed layout · Low-sat Sage / Teal / Slate-Teal · ${modeLabel}`,
      `<div class="stack">
        ${termCard("Usage landing page", "prohelp -h", afterHelp, t, "New", true)}
        <div class="grid-2">
          ${termCard("Topic directory", "prohelp help topics", afterTopics, t)}
          ${termCard("Conformance & metadata", "prohelp help info", afterInfo, t)}
        </div>
      </div>`,
      t
    );
    renderPng(browser, usageHtml, path.join(args.outDir, `prohelp-usage-${mode}.png`), 1540, 990);

    // 3. Color meaning system legend
    const colorHtml = wrapPage(
      "ProHelp — Color Meaning System",
      `5-tier white/grey ladder + low-sat Green / Teal / Slate-Teal · ${modeLabel}`,
      buildColorSystemBody(t, mode),
      t
    );
    renderPng(browser, colorHtml, path.join(args.outDir, `prohelp-color-system-${mode}.png`), 1480, 880);

    // 4. Optional before vs after comparison (only when --include-comparison is passed)
    if (args.includeComparison && beforeBare && beforeHelp) {
      const legacyExcerpt = legacyBoxed
        ? legacyBoxed.split("\n").slice(0, 15).join("\n") + "\n\x1b[2m  ... (truncated legacy box excerpt)\x1b[0m"
        : null;
      const topRow = legacyExcerpt
        ? `<div class="stack">
             <div class="grid-2">
               ${termCard("Legacy Boxed Help", "rundock --help", legacyExcerpt, t, "Legacy")}
               ${termCard("Previous 0.8.0 Bare Run", "prohelp", beforeBare, t, "Before 0.8.0")}
             </div>
             <div class="grid-2">
               ${termCard("Redesigned Bare Run (help installed)", "prohelp", afterWelcomeInstalled, t, "After", true)}
               ${termCard("Redesigned Bare Run (help NOT installed)", "prohelp", afterWelcomeMissing, t, "After", true)}
             </div>
             <div class="grid-2">
               ${termCard("Previous 0.8.0 Usage (-h)", "prohelp -h", beforeHelp, t, "Before 0.8.0")}
               ${termCard("Redesigned Usage (-h)", "prohelp -h", afterHelp, t, "After", true)}
             </div>
           </div>`
        : `<div class="grid-2">
             ${termCard("Previous 0.8.0 Bare Run", "prohelp", beforeBare, t, "Before 0.8.0")}
             ${termCard("Redesigned Bare Run (help NOT installed)", "prohelp", afterWelcomeMissing, t, "After", true)}
             ${termCard("Previous 0.8.0 Usage (-h)", "prohelp -h", beforeHelp, t, "Before 0.8.0")}
             ${termCard("Redesigned Usage (-h)", "prohelp -h", afterHelp, t, "After", true)}
           </div>`;
      const cmpHtml = wrapPage(
        "ProHelp Visual Evolution — Legacy vs 0.8.0 vs Redesigned",
        `Side-by-side comparison · ${modeLabel}`,
        topRow,
        t
      );
      renderPng(browser, cmpHtml, path.join(args.outDir, `prohelp-comparison-${mode}.png`), 1600, legacyExcerpt ? 1560 : 1140);
    }
  }

  // Copy the 6 clean product reference PNGs into the product site public/images folder.
  if (args.siteImagesDir) {
    fs.mkdirSync(args.siteImagesDir, { recursive: true });
    for (const base of ["prohelp-welcome", "prohelp-usage", "prohelp-color-system"]) {
      for (const mode of ["dark", "light"]) {
        const name = `${base}-${mode}.png`;
        const src = path.join(args.outDir, name);
        if (fs.existsSync(src)) {
          fs.copyFileSync(src, path.join(args.siteImagesDir, name));
          console.log(`Synced ${name} -> site/public/images/`);
        }
      }
    }
  }
}

main();
