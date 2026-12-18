// Regenerates the mock .txt files next to this script: node gen-mocks.js
const fs = require("fs"), path = require("path");
const { renderLanding, renderTopics, renderInfo } = require("./layout-prototype.js");
const apps = require("./mock-data.js");
// A screen: the command line, the output, and the next prompt. Taller than the window means the top is in scrollback.
function screen(cmdline, lines, W, H) {
  const all = ["$ " + cmdline, ...lines, "$ "];
  if (lines.some(l => l.length > W)) throw new Error(cmdline + ": a line is wider than " + W);
  if (all.length <= H) return all.join("\n");
  const cut = all.length - H;
  const marker = "~~~~~~~~ " + W + "x" + H + " window: " + cut + " line(s) above are in scrollback; the " + H + " below are on screen ~~~~~~~~";
  return [...all.slice(0, cut), marker, ...all.slice(cut)].join("\n");
}
// How many pages a landing has at this size (1 = no paging).
function pageCount(app, W, H) { const l = renderLanding(app, W, H, true, 1); const f = l.find(x => /^Page 1\/\d+/.test(x)); return f ? +f.match(/^Page 1\/(\d+)/)[1] : 1; }
const out = {};
for (const k of ["path", "libtoolbox", "forge"]) for (const [W, H] of [[80, 24], [120, 40]]) {
  const n = pageCount(apps[k], W, H);
  for (let p = 1; p <= n; p++) {
    const cmd = p === 1 ? k : k + " help " + p;
    out[k + "-" + W + "x" + H + (n > 1 ? "-page" + p : "")] = screen(cmd, renderLanding(apps[k], W, H, true, p), W, H);
  }
}
out["path-topics-80x24"] = screen("path help topics", renderTopics(apps.path, 80, true), 80, 24);
out["path-info-80x24"] = screen("path help info", renderInfo(apps.path, 80, true), 80, 24);
out["forge-piped"] = ["$ forge | more        (same for: forge > help.txt, or an agent capturing stdout)", ...renderLanding(apps.forge, 100, 0, false)].join("\n");
const dir = __dirname;
for (const f of fs.readdirSync(dir)) if (f.endsWith(".txt")) fs.unlinkSync(path.join(dir, f));
for (const [k, v] of Object.entries(out)) fs.writeFileSync(path.join(dir, k + ".txt"), v + "\n");
console.log(Object.keys(out).join("\n"));
