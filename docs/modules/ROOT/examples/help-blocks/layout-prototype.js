// Layout prototype for the help-blocks design, revision 3. Not shipped; the D renderer will implement the spec.
// renderLanding(app, width, height, isTTY, page) returns the printed lines of "<cmd>" / "<cmd> help" / "<cmd> help <page>".
// renderTopics and renderInfo render the two built-in topic pages. App data for the mocks is in mock-data.js.

// Display width: wide CJK and emoji count 2. (The real renderer measures grapheme clusters.)
function dw(s) { let n = 0; for (const c of s) { const cp = c.codePointAt(0); n += (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xFF00 && cp <= 0xFF60) ? 2 : 1; } return n; }
function wrap(text, w) { const out = []; let cur = ""; for (const wd of text.split(" ")) { if (!cur) cur = wd; else if (dw(cur) + 1 + dw(wd) <= w) cur += " " + wd; else { out.push(cur); cur = wd; } } if (cur) out.push(cur); return out.length ? out : [""]; }
function pad(s, n) { return s + " ".repeat(Math.max(0, n - dw(s))); }
function rtrim(s) { return s.replace(/\s+$/, ""); }

// The shared column formatter. Authors give fields (left = command and arguments, right = description);
// nobody pads by hand. One column width is shared by every section of a page.
//   - A left cell wider than the column puts its description on the next line, at the description column.
//   - Below 50 columns (or when the description column would be under 20) every description goes under
//     its command, indented six. Nothing is dropped, nothing is cut with an ellipsis.
function columnWidth(rows, W) { return Math.min(Math.max(12, Math.floor(W * 0.42)), Math.max(0, ...rows.map(r => dw(r.left)))); }
function rowsLines(rows, W, col) {
  const out = [];
  const descW = W - 2 - col - 2;
  for (const r of rows) {
    if (W < 50 || descW < 20) { out.push("  " + r.left); if (r.right) for (const l of wrap(r.right, W - 6)) out.push("      " + l); continue; }
    if (dw(r.left) > col) { out.push("  " + r.left); if (r.right) for (const l of wrap(r.right, descW)) out.push(" ".repeat(2 + col + 2) + l); continue; }
    const ls = wrap(r.right, descW);
    out.push(rtrim("  " + pad(r.left, col) + "  " + ls[0]));
    for (const l of ls.slice(1)) out.push(" ".repeat(2 + col + 2) + l);
  }
  return out;
}

const TOPICS_POINTER = cmd => "For all help topics, type `" + cmd + " help topics`. Usage topic is printed below.";
function detectionLine(app, tty) {
  if (!tty) return null; // about this shell, so a pipe never gets it
  return app.prohelpInstalled
    ? "✓ ProHelp is installed: `help " + app.name + "` also works in this shell."
    : "✗ ProHelp is not installed. For a global `help` command, install ProHelp from https://prohelp.freecli.org";
}

// Landing page = the usage topic: identity, topics pointer, usage, every command section, footer.
// Nothing is culled. When the page is taller than the window, it is split into pages at section
// boundaries only, and the footer says "Page 1/n. Type `<cmd> help 2` to see the next page."
// A pipe, a redirect, and "<cmd> help all" are never paged.
function renderLanding(app, W, H, tty, page = 1) {
  const dash = tty ? "—" : "-";
  const textW = Math.min(W, 100);
  const head = [...wrap(app.name + " " + app.version + " " + dash + " " + app.summary, textW), ...wrap(TOPICS_POINTER(app.name), textW), ""];
  const sections = app.blocks.filter(b => b.kind === "usage" || b.kind === "commands");
  const col = columnWidth(sections.flatMap(b => b.rows), textW); // one column for usage and every command section
  const label = b => tty || b.kind === "usage" ? b.heading + ":" : b.heading + " (" + app.name + " help " + b.path + "):";
  const secLines = sections.map(b => [label(b), ...rowsLines(b.rows, textW, col), ""]);
  const det = detectionLine(app, tty);
  const full = [...head, ...secLines.flat(), ...(det ? wrap(det, textW) : [])];
  if (!tty) return [...full, ...wrap("Topics: " + app.name + " help topics    Everything: " + app.name + " help all    JSON: " + app.name + " help/json", textW)];
  const budget = H - 2; // the command line above, the next prompt below
  if (full.length <= budget) return full;
  // Paging fallback: greedy, whole sections only. Page 1 always opens with the head and the usage section.
  const footerFor = (n, total) => [...wrap(n < total ? "Page " + n + "/" + total + ". Type `" + app.name + " help " + (n + 1) + "` to see the next page." : "Page " + n + "/" + total + " (last). Type `" + app.name + " help 1` for the first page.", textW), ...(det ? wrap(det, textW) : [])];
  const contHead = (n, total) => [app.name + " " + app.version + " " + dash + " help, page " + n + "/" + total, ""];
  const footLen = footerFor(1, 9).length;
  const room = budget - 1 - footLen; // body, one blank line, footer
  const pages = []; let cur = [...head, ...secLines[0]];
  for (const sec of secLines.slice(1)) {
    if (cur.length + sec.length - 1 > room && (pages.length === 0 || cur.length > 2)) { pages.push(cur); cur = ["", "", ...sec]; }
    else cur.push(...sec);
  }
  pages.push(cur);
  pages.forEach((p, i) => { if (i > 0) p.splice(0, 2, ...contHead(i + 1, pages.length)); });
  const n = Math.min(Math.max(1, page), pages.length);
  const body = pages[n - 1];
  while (body.length && body[body.length - 1] === "") body.pop();
  return [...body, "", ...footerFor(n, pages.length)];
}

// "<cmd> help topics": the in-depth documents (man-page depth), examples last, then the interactive browser line.
function renderTopics(app, W, tty) {
  const textW = Math.min(W, 100);
  const rows = app.topics.map(([l, r]) => ({ left: l, right: r }));
  const out = [app.name + " " + app.version + " " + (tty ? "—" : "-") + " help topics", "", "Topics:", ...rowsLines(rows, textW, columnWidth(rows, textW)), ""];
  out.push(...wrap("Open one: " + app.name + " help <topic>    Everything: " + app.name + " help all", textW));
  if (tty) out.push(...wrap("Interactive browser (takes over the terminal): " + app.name + " help/interact", textW));
  return out;
}

// "<cmd> help info": compliance, help-system detection, and the metadata that left the landing page.
function renderInfo(app, W, tty) {
  const textW = Math.min(W, 100);
  const ok = tty ? "✓" : "yes:", no = tty ? "✗" : "no:";
  const mark = line => { const ls = wrap(line, textW - 4); return ["  " + ls[0], ...ls.slice(1).map(l => "    " + l)]; }; // hanging indent under the text, not the mark
  const out = [app.name + " " + app.version + " " + (tty ? "—" : "-") + " info", ""];
  out.push("Conformance:");
  out.push(...mark(app.conforms ? ok + " This app complies with the FreeCLI specification at https://freecli.org" : no + " This app has not been checked against the FreeCLI specification"));
  out.push(...mark(ok + " This app uses the ProHelp system available at https://prohelp.freecli.org"));
  out.push(...mark((app.prohelpInstalled ? ok + " ProHelp is installed: `help " + app.name + "` also works in this shell." : no + " ProHelp is not installed. For a global `help` command, install ProHelp from https://prohelp.freecli.org")));
  out.push("");
  const rows = app.info.map(([l, r]) => ({ left: l, right: r }));
  out.push("About:", ...rowsLines(rows, textW, columnWidth(rows, textW)));
  return out;
}

if (typeof module !== "undefined") module.exports = { renderLanding, renderTopics, renderInfo, dw, rowsLines, columnWidth };
