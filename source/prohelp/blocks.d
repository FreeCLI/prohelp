module prohelp.blocks;

/**
 * Minimalist unboxed "Help blocks" layout + Constrained Color Meaning System
 * + Intro-first Bare-run Welcome Screen.
 *
 * Palette discipline (Neutral Structure + Cyan Actions):
 *   - Structure uses neutral ink: bold title/section headings, normal prose
 *     and arguments/values, faint secondary descriptions/metadata keys.
 *   - Interactive/executable tokens use ONE chromatic family (cyan):
 *     bold cyan commands/verbs, cyan flags, underlined cyan links.
 *   - Single-glyph status marks (`✓`/`✗`) ONLY use green/red.
 *   - Yellow, blue, magenta, and green/red prose remain free for apps.
 *
 * Bare invocation (`bare "welcome"`, the default) prints a concise tool
 * introduction, links, and help invocation instructions — never a usage dump.
 * It always mentions `help <command> <topic>`, and when the global `help` app
 * is not available in this shell it adds one extra colorized install line
 * underneath (TTY only).
 */

import std.algorithm : canFind, endsWith, max, min, startsWith;
import std.array : appender, array, replicate, split;
import std.ascii : isDigit;
import std.conv : to;
import std.process : environment;
import std.string : indexOf, join, replace, strip, toLower, toUpper;
import std.uni : isWhite;
import std.utf : decode, stride;

import prohelp.parser;
import prohelp.registration : InstallHint, globalHelpInstallHint, hasGlobalHelpApp, probeRegistration, prohelpOnPath;
import prohelp.renderer : docsRepeatsRepo, getTerminalSize, isStdoutTTY;

/// A two-column row (left = command/flag/key, right = description/value/link).
struct HelpRow {
    string left;
    string right;
    /// Styling override for `left` ("command", "flag", "plain", "dim", "label").
    string leftKind = "command";
    /// Styling override for `right` ("dim", "plain", "link").
    string rightKind = "dim";
}

/// Logical block on a page, used for greedy section-boundary paging.
private struct HelpBlock {
    string[] lines;
}

/// Whether ANSI color should be emitted on `isTTY`.
/// Precedence: NO_COLOR (off) > FORCE_COLOR / CLICOLOR_FORCE (on) > TERM=dumb (off) > isTTY.
bool shouldUseColor(bool isTTY) {
    auto noColor = environment.get("NO_COLOR", "");
    if (noColor.length > 0)
        return false;
    auto force = environment.get("FORCE_COLOR", "");
    if (force.length > 0 && force != "0")
        return true;
    auto cliForce = environment.get("CLICOLOR_FORCE", "");
    if (cliForce.length > 0 && cliForce != "0")
        return true;
    if (environment.get("TERM", "") == "dumb")
        return false;
    return isTTY;
}

/// Whether Unicode glyphs (em dash, ellipsis, check/cross) should be used.
bool useUnicodeForHelp(bool isTTY) {
    if (envFlagTrue("PROHELP_ASCII"))
        return false;
    if (envFlagTrue("PROHELP_UNICODE"))
        return true;
    return isTTY;
}

private bool envFlagTrue(string name) {
    auto v = environment.get(name, "");
    if (!v.length) return false;
    return v == "1" || v == "true" || v == "TRUE" || v == "yes" || v == "YES";
}

private bool showTtyPrompts(bool isTTY) {
    return isTTY || envFlagTrue("PROHELP_FORCE_TTY");
}

/// Display width of a plain (un-styled) UTF-8 string in terminal columns.
int displayWidthPlain(string s) {
    int n = 0;
    size_t i = 0;
    while (i < s.length) {
        dchar c = decode(s, i);
        n += codePointWidth(c);
    }
    return n;
}

private int codePointWidth(dchar c) {
    if (c == 0x200D) return 0; // ZWJ
    if (c >= 0xFE00 && c <= 0xFE0F) return 0; // variation selectors
    if (c >= 0x0300 && c <= 0x036F) return 0; // combining diacritics
    if (c >= 0x1AB0 && c <= 0x1AFF) return 0;
    if (c >= 0x1DC0 && c <= 0x1DFF) return 0;
    if (c >= 0x20D0 && c <= 0x20FF) return 0;
    if (c >= 0xFE20 && c <= 0xFE2F) return 0;
    if ((c >= 0x1F300 && c <= 0x1FAFF)
        || (c >= 0x1100 && c <= 0x115F)
        || (c >= 0x2E80 && c <= 0xA4CF)
        || (c >= 0xAC00 && c <= 0xD7A3)
        || (c >= 0xF900 && c <= 0xFAFF)
        || (c >= 0xFE30 && c <= 0xFE4F)
        || (c >= 0xFF00 && c <= 0xFF60)
        || (c >= 0xFFE0 && c <= 0xFFE6)
        || (c >= 0x20000 && c <= 0x3FFFD))
        return 2;
    return 1;
}

/// Protect spaces inside `` `...` `` spans that fit within `maxCols` using
/// non-breaking space (`\u00A0`) so `wrapPlain` never splits a backticked
/// command across lines (which would drop ANSI styling on both halves).
private string protectBackticks(string text, int maxCols) {
    auto sb = appender!string();
    size_t pos = 0;
    while (pos < text.length) {
        auto open = text.indexOf('`', pos);
        if (open < 0) {
            sb.put(text[pos .. $]);
            break;
        }
        auto close = text.indexOf('`', open + 1);
        if (close < 0) {
            sb.put(text[pos .. $]);
            break;
        }
        sb.put(text[pos .. open]);
        auto span = text[open .. close + 1];
        if (displayWidthPlain(span) <= maxCols)
            sb.put(span.replace(" ", "\u00A0"));
        else
            sb.put(span);
        pos = close + 1;
    }
    return sb.data;
}

private string restoreSpaces(string s) {
    return s.replace("\u00A0", " ");
}

/// Wrap plain text into lines of at most `maxCols` display columns.
string[] wrapPlain(string text, int maxCols) {
    if (maxCols < 1) maxCols = 1;
    if (!text.length) return [""];
    string[] outLines;
    foreach (src; text.split("\n")) {
        auto s = src.stripRightPlain();
        if (!s.length) {
            outLines ~= "";
            continue;
        }
        if (displayWidthPlain(s) <= maxCols) {
            outLines ~= s;
            continue;
        }
        string cur = "";
        int curW = 0;
        foreach (word; s.split(" ")) {
            if (!word.length) {
                if (!cur.length) {
                    cur = " ";
                    curW = 1;
                }
                continue;
            }
            int wW = displayWidthPlain(word);
            if (wW > maxCols) {
                if (cur.length) {
                    outLines ~= cur.stripRightPlain();
                    cur = "";
                    curW = 0;
                }
                foreach (chunk; splitPlainWord(word, maxCols)) {
                    int cw = displayWidthPlain(chunk);
                    if (cw >= maxCols)
                        outLines ~= chunk;
                    else {
                        cur = chunk;
                        curW = cw;
                    }
                }
                continue;
            }
            if (!cur.length) {
                cur = word;
                curW = wW;
            } else if (curW + 1 + wW <= maxCols) {
                cur ~= " " ~ word;
                curW += 1 + wW;
            } else {
                outLines ~= cur.stripRightPlain();
                cur = word;
                curW = wW;
            }
        }
        if (cur.length)
            outLines ~= cur.stripRightPlain();
    }
    return outLines.length ? outLines : [""];
}

private string[] wrapKeepingCommands(string text, int maxCols) {
    auto wrapped = wrapPlain(protectBackticks(text, maxCols), maxCols);
    foreach (ref ln; wrapped)
        ln = restoreSpaces(ln);
    return wrapped;
}

private string[] splitPlainWord(string word, int maxCols) {
    string[] parts;
    string cur = "";
    int curW = 0;
    size_t i = 0;
    while (i < word.length) {
        size_t next = i;
        dchar c = decode(word, next);
        int cw = codePointWidth(c);
        if (curW > 0 && curW + cw > maxCols) {
            parts ~= cur;
            cur = "";
            curW = 0;
        }
        cur ~= word[i .. next];
        curW += cw;
        i = next;
    }
    if (cur.length)
        parts ~= cur;
    return parts.length ? parts : [word];
}

private string stripRightPlain(string s) {
    size_t end = s.length;
    while (end > 0 && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r'))
        end--;
    return s[0 .. end];
}

/// Truncate plain text to at most `maxCols` display columns with `...` or `…`.
string truncatePlain(string s, int maxCols, string ell) {
    if (maxCols <= 0) return "";
    if (displayWidthPlain(s) <= maxCols) return s;
    int ellW = displayWidthPlain(ell);
    if (maxCols <= ellW) {
        string outS = "";
        int w = 0;
        size_t i = 0;
        while (i < s.length) {
            size_t next = i;
            dchar c = decode(s, next);
            int cw = codePointWidth(c);
            if (w + cw > maxCols) break;
            outS ~= s[i .. next];
            w += cw;
            i = next;
        }
        return outS;
    }
    int limit = maxCols - ellW;
    string outS = "";
    int w = 0;
    size_t i = 0;
    size_t lastSpace = 0;
    while (i < s.length) {
        size_t next = i;
        dchar c = decode(s, next);
        int cw = codePointWidth(c);
        if (w + cw > limit) break;
        outS ~= s[i .. next];
        w += cw;
        if (c == ' ') lastSpace = outS.length;
        i = next;
    }
    if (lastSpace > limit / 2)
        outS = outS[0 .. lastSpace].stripRightPlain();
    else
        outS = outS.stripRightPlain();
    return outS ~ ell;
}

// ---- Constrained Color Meaning System (Neutral Structure + Cyan Actions) ----

private enum sgrReset        = "\033[0m";
private enum sgrTitle        = "\033[1m";    // Title / app name: bold neutral (pure contrast, no cmd collision)
private enum sgrSectionLabel = "\033[1m";    // Section heading: bold neutral + trailing colon
private enum sgrCommand      = "\033[1;36m"; // Command / verb / inline cmd: bold cyan
private enum sgrFlag         = "\033[36m";   // Flag (--opt, -h): cyan (lighter weight, same hue)
private enum sgrLink         = "\033[4;36m"; // Link / URL: underline cyan
private enum sgrDim          = "\033[2m";    // Secondary / description / footer / key / version: faint
private enum sgrOk           = "\033[32m";   // Status mark glyph ONLY (`✓`)
private enum sgrErr          = "\033[31m";   // Status mark glyph ONLY (`✗`)

private string styleWrap(string sgr, string text, bool color) {
    if (!color || !text.length) return text;
    return sgr ~ text ~ sgrReset;
}

private string styleLabel(string text, bool color) {
    return styleWrap(sgrSectionLabel, text, color);
}

private string styleDim(string text, bool color) {
    return styleWrap(sgrDim, text, color);
}

private string styleLink(string text, bool color) {
    return styleWrap(sgrLink, text, color);
}

/// Signature 1-line start marker emitted as line 1 on TTY output so ProHelp
/// screens stand out in long scrollback in traditional shells.
string renderStartMarker(bool unicode, bool color) {
    if (unicode) {
        if (!color)
            return "\u25AB\u25AA\u25B8 \u2501\u2501\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2504";
        return sgrDim ~ "\u25AB" ~ sgrReset
            ~ sgrFlag ~ "\u25AA" ~ sgrReset
            ~ sgrCommand ~ "\u25B8" ~ sgrReset
            ~ " "
            ~ sgrFlag ~ "\u2501\u2501" ~ sgrReset
            ~ sgrDim ~ "\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2500\u2504" ~ sgrReset;
    }
    if (!color)
        return ".:> ==----------";
    return sgrDim ~ "." ~ sgrReset
        ~ sgrFlag ~ ":" ~ sgrReset
        ~ sgrCommand ~ ">" ~ sgrReset
        ~ " "
        ~ sgrFlag ~ "==" ~ sgrReset
        ~ sgrDim ~ "----------" ~ sgrReset;
}

/// Style prose with backticked commands in bold cyan (`sgrCommand`), keeping
/// the backticks in the text. Set `faintBase = true` for secondary/footer lines
/// and `false` for primary guidance/body prose.
private string styleInlineCommands(string text, bool color, bool faintBase) {
    if (!color || !text.length) return text;
    auto sb = appender!string();
    bool faintOpen = false;
    void openFaint() {
        if (faintBase && !faintOpen) {
            sb.put(sgrDim);
            faintOpen = true;
        }
    }
    void closeFaint() {
        if (faintOpen) {
            sb.put(sgrReset);
            faintOpen = false;
        }
    }
    size_t pos = 0;
    while (pos < text.length) {
        auto open = text.indexOf('`', pos);
        if (open < 0) {
            openFaint();
            sb.put(text[pos .. $]);
            break;
        }
        auto close = text.indexOf('`', open + 1);
        if (close < 0) {
            openFaint();
            sb.put(text[pos .. $]);
            break;
        }
        openFaint();
        sb.put(text[pos .. open + 1]);
        closeFaint();
        sb.put(sgrCommand);
        sb.put(text[open + 1 .. close]);
        sb.put(sgrReset);
        openFaint();
        sb.put("`");
        pos = close + 1;
    }
    closeFaint();
    return sb.data;
}

private string styleFaintWithInlineCommands(string text, bool color) {
    return styleInlineCommands(text, color, true);
}

/// Colorize a command specification (`extend sync [--mode=...] <dir>`):
/// leading command words are bold cyan, flags (`--x`, `-x`) are cyan,
/// and placeholders/arguments stay normal neutral ink.
private string colorizeCommandSpecImpl(string spec, bool color, bool startInLeadingCmd) {
    if (!color || !spec.length) return spec;
    auto sb = appender!string();
    bool inLeadingCmd = startInLeadingCmd;
    size_t i = 0;
    while (i < spec.length) {
        if (spec[i] == ' ') {
            sb.put(' ');
            i++;
            continue;
        }
        size_t start = i;
        while (i < spec.length && spec[i] != ' ')
            i++;
        string tok = spec[start .. i];
        if (tok.startsWith("-")) {
            inLeadingCmd = false;
            if (tok == "--" || tok == "-")
                sb.put(tok);
            else
                sb.put(sgrFlag ~ tok ~ sgrReset);
            continue;
        }
        if (tok.startsWith("<") || tok.startsWith("[") || tok.startsWith("(") || tok == "..." || tok == "\u2026" || tok == "|") {
            inLeadingCmd = false;
            if ((tok.startsWith("[--") || tok.startsWith("[-")) && !tok.canFind('|'))
                sb.put(sgrFlag ~ tok ~ sgrReset);
            else
                sb.put(tok);
            continue;
        }
        if (inLeadingCmd) {
            if (tok.canFind('|') || tok.canFind('<')) {
                inLeadingCmd = false;
                sb.put(tok);
            } else {
                sb.put(sgrCommand ~ tok ~ sgrReset);
            }
        } else {
            sb.put(tok);
        }
    }
    return sb.data;
}

string colorizeCommandSpec(string spec, bool color) {
    return colorizeCommandSpecImpl(spec, color, true);
}

private string colorizeCommandArgsOnly(string spec, bool color) {
    return colorizeCommandSpecImpl(spec, color, false);
}

private string styleLeftCell(const HelpRow row, bool color) {
    if (!color) return row.left;
    if (row.leftKind == "flag")
        return sgrFlag ~ row.left ~ sgrReset;
    if (row.leftKind == "plain")
        return row.left;
    if (row.leftKind == "dim")
        return sgrDim ~ row.left ~ sgrReset;
    if (row.leftKind == "label")
        return sgrSectionLabel ~ row.left ~ sgrReset;
    return colorizeCommandSpec(row.left, color);
}

private string styleRightCell(const HelpRow row, string text, bool color) {
    if (!color || !text.length) return text;
    if (row.rightKind == "link")
        return styleLink(text, color);
    if (row.rightKind == "plain")
        return styleInlineCommands(text, color, false);
    return styleInlineCommands(text, color, true);
}

// ---- Shared column formatter ----

int computeColumnWidth(const HelpRow[] rows, int textW) {
    int maxLeft = 0;
    foreach (r; rows) {
        int w = displayWidthPlain(r.left);
        if (w > maxLeft) maxLeft = w;
    }
    int cap = max(12, (textW * 42) / 100);
    return min(cap, maxLeft);
}

string[] formatRows(const HelpRow[] rows, int textW, int col, bool color) {
    string[] outLines;
    int descW = textW - 2 - col - 2;
    foreach (r; rows) {
        string styledLeft = styleLeftCell(r, color);
        int leftW = displayWidthPlain(r.left);
        bool isLink = (r.rightKind == "link");
        if (textW < 50 || descW < 20) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                if (isLink) {
                    // Keep URLs intact on their own indented line for copy/click safety.
                    outLines ~= "      " ~ styleLink(r.right, color);
                } else {
                    foreach (ln; wrapKeepingCommands(r.right, max(12, textW - 6)))
                        outLines ~= "      " ~ styleRightCell(r, ln, color);
                }
            }
            continue;
        }
        if (isLink && displayWidthPlain(r.right) > descW) {
            outLines ~= "  " ~ styledLeft;
            outLines ~= "      " ~ styleLink(r.right, color);
            continue;
        }
        if (leftW > col) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                string pad = replicate(" ", 2 + col + 2);
                foreach (ln; wrapKeepingCommands(r.right, descW))
                    outLines ~= pad ~ styleRightCell(r, ln, color);
            }
            continue;
        }
        if (!r.right.length) {
            outLines ~= "  " ~ styledLeft;
            continue;
        }
        auto ls = wrapKeepingCommands(r.right, descW);
        outLines ~= "  " ~ styledLeft ~ replicate(" ", col - leftW) ~ "  " ~ styleRightCell(r, ls[0], color);
        if (ls.length > 1) {
            string pad = replicate(" ", 2 + col + 2);
            foreach (ln; ls[1 .. $])
                outLines ~= pad ~ styleRightCell(r, ln, color);
        }
    }
    return outLines;
}

// ---- Helpers for extracting metadata, usage, commands ----

private string localizedSummary(const Command cmd, string localeCode) {
    auto low = localeCode.toLower();
    if (auto p = low in cmd.locales)
        if (p.summary.length) return p.summary;
    return cmd.summary;
}

private string localizedDescription(const Command cmd, string localeCode) {
    auto low = localeCode.toLower();
    if (auto p = low in cmd.locales)
        if (p.description.length) return p.description;
    return cmd.description;
}

private string dashChar(bool unicode) {
    return unicode ? "\u2014" : "-";
}

private string ellChar(bool unicode) {
    return unicode ? "\u2026" : "...";
}

private string[] buildMissingHelpLines(InstallHint hint, int textW, bool unicode, bool color) {
    string mark = unicode ? "\u2717" : "no:";
    string hang = unicode ? "  " : "    ";
    int wrapW = max(16, textW - cast(int) hang.length);
    string tail = hint.isUrl
        ? "Try installing from " ~ hint.target ~ " to use the global help system."
        : "Try installing with `" ~ hint.target ~ "` to use the global help system.";
    string full = mark ~ " `help` app is not installed. " ~ tail;
    auto wrapped = wrapKeepingCommands(full, wrapW);
    foreach (idx, ref ln; wrapped) {
        ln = styleStatusLine(ln, idx == 0, false, unicode, color, false);
        if (idx > 0)
            ln = hang ~ ln;
    }
    return wrapped;
}

private string[] detectionLines(string invokedAs, int textW, bool effTTY, bool unicode, bool color) {
    if (!effTTY) return [];
    if (environment.get("PROHELP_QUIET", "") == "1") return [];
    auto probe = probeRegistration();
    bool installed = probe.looksConfigured;
    if (!installed)
        return buildMissingHelpLines(globalHelpInstallHint(probe.onPath), textW, unicode, color);
    string mark = unicode ? "\u2713" : "yes:";
    string text = mark ~ " Global `help` app is installed: `help " ~ invokedAs ~ " <topic>` works in this shell.";
    string hang = unicode ? "  " : "    ";
    int wrapW = max(16, textW - cast(int) hang.length);
    auto wrapped = wrapKeepingCommands(text, wrapW);
    foreach (idx, ref ln; wrapped) {
        ln = styleStatusLine(ln, idx == 0, true, unicode, color, true);
        if (idx > 0)
            ln = hang ~ ln;
    }
    return wrapped;
}

private string styleStatusLine(string ln, bool firstLine, bool ok, bool unicode, bool color, bool faintBody = true) {
    if (!color) return ln;
    string mark = ok ? (unicode ? "\u2713" : "yes:") : (unicode ? "\u2717" : "no:");
    string markSgr = ok ? sgrOk : sgrErr;
    string rest = ln;
    string prefix = "";
    if (firstLine && ln.startsWith(mark)) {
        prefix = markSgr ~ mark ~ sgrReset;
        rest = ln[mark.length .. $];
    }
    auto sb = appender!string();
    sb.put(prefix);
    size_t pos = 0;
    bool faintOpen = false;
    void openFaint() {
        if (faintBody && !faintOpen) { sb.put(sgrDim); faintOpen = true; }
    }
    void closeFaint() {
        if (faintOpen) { sb.put(sgrReset); faintOpen = false; }
    }
    while (pos < rest.length) {
        auto tick = rest.indexOf('`', pos);
        auto http = rest.indexOf("https://", pos);
        if (http >= 0 && (tick < 0 || http < tick)) {
            if (http > pos) {
                openFaint();
                sb.put(rest[pos .. http]);
            }
            closeFaint();
            size_t endUrl = http;
            while (endUrl < rest.length && rest[endUrl] != ' ' && rest[endUrl] != '`')
                endUrl++;
            // Exclude trailing sentence punctuation from the underlined URL span.
            while (endUrl > http) {
                char lastCh = rest[endUrl - 1];
                if (lastCh == '.' || lastCh == ',' || lastCh == ';' || lastCh == ':' || lastCh == ')' || lastCh == ']')
                    endUrl--;
                else
                    break;
            }
            sb.put(sgrLink ~ rest[http .. endUrl] ~ sgrReset);
            pos = endUrl;
            continue;
        }
        if (tick >= 0) {
            auto close = rest.indexOf('`', tick + 1);
            if (close > tick) {
                if (tick + 1 > pos) {
                    openFaint();
                    sb.put(rest[pos .. tick + 1]);
                }
                closeFaint();
                sb.put(sgrCommand ~ rest[tick + 1 .. close] ~ sgrReset);
                openFaint();
                sb.put("`");
                pos = close + 1;
                continue;
            }
        }
        openFaint();
        sb.put(rest[pos .. $]);
        break;
    }
    closeFaint();
    return sb.data;
}

private HelpRow[] extractUsageRows(const Command cmd, string invokedAs) {
    HelpRow[] rows;
    if (cmd.usageLines.length) {
        foreach (u; cmd.usageLines) {
            string left = rewriteCmdPrefix(u.syntax, cmd.name, invokedAs);
            rows ~= HelpRow(left, u.summary, "command");
        }
        return rows;
    }
    foreach (secName; ["usage", "start"]) {
        foreach (s; cmd.sections) {
            if (s.name != secName || !s.content.length) continue;
            foreach (rawLine; s.content.split("\n")) {
                auto ln = rawLine.strip();
                if (!ln.length) {
                    if (rows.length) return rows;
                    continue;
                }
                if (rows.length >= 4) break;
                bool looksCmd = ln.startsWith(cmd.name ~ " ") || ln.startsWith(invokedAs ~ " ")
                    || ln == cmd.name || ln == invokedAs || ln.canFind("<") || ln.canFind("[");
                if (!looksCmd && rows.length > 0)
                    break;
                if (!looksCmd && rows.length == 0)
                    continue;
                string left = ln;
                string right = "";
                auto gap = ln.indexOf("  ");
                if (gap > 0) {
                    left = ln[0 .. gap].strip();
                    right = ln[gap .. $].strip();
                }
                left = rewriteCmdPrefix(left, cmd.name, invokedAs);
                rows ~= HelpRow(left, right, "command");
            }
            if (rows.length) return rows;
        }
    }
    rows ~= HelpRow(invokedAs ~ " <command> [args...]", "", "command");
    return rows;
}

private string rewriteCmdPrefix(string spec, string cmdName, string invokedAs) {
    if (!cmdName.length || !invokedAs.length || cmdName == invokedAs)
        return spec;
    if (spec == cmdName)
        return invokedAs;
    if (spec.startsWith(cmdName ~ " "))
        return invokedAs ~ spec[cmdName.length .. $];
    return spec;
}

/// Remove optional `[--flag ...]` segments on the landing page command list so
/// commands stay scannable on 80x24 terminals (flags live on `<cmd> help <subcmd>`).
private string stripOptionalFlags(string sig) {
    auto sb = appender!string();
    size_t i = 0;
    while (i < sig.length) {
        if (sig[i] == '[') {
            auto close = sig.indexOf(']', i + 1);
            if (close > i) {
                auto inner = sig[i + 1 .. close].strip();
                if (inner.startsWith("-")) {
                    i = close + 1;
                    while (i < sig.length && sig[i] == ' ') i++;
                    continue;
                }
            }
        }
        sb.put(sig[i]);
        i++;
    }
    return sb.data.strip();
}

private string commandSignature(const Command cmd, const Section sub, string prefix, bool unicode, bool compact = false) {
    string base = prefix.length ? (prefix ~ " " ~ sub.name) : sub.name;
    string ell = ellChar(unicode);
    if (sub.subsections.length > 0 && sub.content.length == 0)
        return base ~ " " ~ ell;
    if (sub.content.length) {
        foreach (raw; sub.content.split("\n")) {
            auto ln = raw.strip();
            if (!ln.length) continue;
            string stripped = ln;
            if (cmd.name.length && stripped.startsWith(cmd.name ~ " "))
                stripped = stripped[cmd.name.length + 1 .. $].strip();
            if (stripped == base || stripped.startsWith(base ~ " "))
                return compact ? stripOptionalFlags(stripped) : stripped;
            if (stripped == sub.name || stripped.startsWith(sub.name ~ " ")) {
                auto full = prefix.length ? (prefix ~ " " ~ stripped) : stripped;
                return compact ? stripOptionalFlags(full) : full;
            }
            break;
        }
    }
    return base;
}

private string titleCaseWord(string s) {
    if (!s.length) return s;
    auto c = s[0];
    if (c >= 'a' && c <= 'z')
        return cast(char)(c - 'a' + 'A') ~ s[1 .. $];
    return s;
}

private string commandSectionHeading(const Section sec) {
    if (sec.name == "commands")
        return "Commands";
    if (sec.summary.length)
        return sec.summary;
    return titleCaseWord(sec.name);
}

private struct CommandSectionBlock {
    string heading;
    string topicPath;
    HelpRow[] rows;
    string bodyFallback;
}

private CommandSectionBlock[] collectCommandBlocks(const Command cmd, bool unicode) {
    CommandSectionBlock[] blocks;
    foreach (sec; cmd.sections) {
        if (!sec.listsCommands) continue;
        CommandSectionBlock b;
        b.heading = commandSectionHeading(sec);
        b.topicPath = sec.name;
        foreach (sub; sec.subsections) {
            if (sub.subsections.length > 0) {
                bool anyLeaf = false;
                foreach (grand; sub.subsections) {
                    anyLeaf = true;
                    string sig = commandSignature(cmd, grand, sub.name, unicode, true);
                    if (grand.subsections.length > 0 && !sig.endsWith("\u2026") && !sig.endsWith("..."))
                        sig ~= " " ~ ellChar(unicode);
                    b.rows ~= HelpRow(sig, grand.summary, "command");
                }
                if (!anyLeaf)
                    b.rows ~= HelpRow(commandSignature(cmd, sub, "", unicode, true), sub.summary, "command");
            } else {
                b.rows ~= HelpRow(commandSignature(cmd, sub, "", unicode, true), sub.summary, "command");
            }
        }
        if (b.rows.length == 0 && sec.content.length)
            b.bodyFallback = sec.content;
        if (b.rows.length > 0 || b.bodyFallback.length > 0)
            blocks ~= b;
    }
    if (blocks.length > 0)
        return blocks;

    HelpRow[] topicRows;
    foreach (sec; cmd.sections) {
        if (sec.name == "usage" || sec.name == "start" || sec.name == "compatibility"
                || sec.name == "info" || sec.name == "examples")
            continue;
        if (sec.inlineExpand && sec.subsections.length > 0) {
            CommandSectionBlock b;
            b.heading = sec.summary.length ? sec.summary : titleCaseWord(sec.name);
            b.topicPath = sec.name;
            foreach (sub; sec.subsections)
                b.rows ~= HelpRow(sec.name ~ " " ~ sub.name, sub.summary, "command");
            blocks ~= b;
        } else {
            topicRows ~= HelpRow(sec.name, sec.summary, "command");
        }
    }
    if (topicRows.length > 0) {
        CommandSectionBlock tb;
        tb.heading = "Topics";
        tb.topicPath = "topics";
        tb.rows = topicRows;
        blocks ~= tb;
    }
    return blocks;
}

private bool isBuiltinOrReservedTopicName(string name) {
    return name == "usage" || name == "compatibility"
        || name == "info" || name == "examples" || name == "environment"
        || name == "exit-codes";
}

private void styleIdentityLines(ref string[] lines, string titlePart, string metaSuffix, bool color) {
    if (!color || !titlePart.length || lines.length == 0)
        return;
    if (lines[0].startsWith(titlePart)) {
        lines[0] = sgrTitle ~ titlePart ~ sgrReset ~ lines[0][titlePart.length .. $];
    }
    if (!metaSuffix.length)
        return;
    string needle = metaSuffix.strip();
    foreach (ref ln; lines[0 .. min(lines.length, 2)]) {
        auto idx = ln.indexOf(needle);
        if (idx >= 0) {
            ln = ln[0 .. idx] ~ sgrDim ~ needle ~ sgrReset ~ ln[idx + needle.length .. $];
            break;
        }
    }
}

// ---- Public Screen Renderers ----

/// Bare-run Welcome Screen (`bare "welcome"`, the default).
/// Intro-only: brief description, links, and help invocation instructions.
/// Never dumps usage details or command tables.
string renderWelcome(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);

    string sum = localizedSummary(cmd, localeCode);
    string desc = localizedDescription(cmd, localeCode);

    auto lines = appender!(string[])();

    if (effTTY)
        lines.put(renderStartMarker(unicode, color));

    // Header: bold neutral title + faint (cmd version) + normal summary.
    string titlePart = cmdDisplay;
    string metaSuffix = "";
    if (cmd.title.length && cmd.title.toLower() != cmdDisplay.toLower()) {
        titlePart = cmd.title;
        metaSuffix = " (" ~ cmdDisplay ~ (cmd.appVersion.length ? "\u00A0" ~ cmd.appVersion : "") ~ ")";
    } else if (cmd.appVersion.length) {
        metaSuffix = " " ~ cmd.appVersion;
    }
    string metaPlain = restoreSpaces(metaSuffix);
    string headPlain = titlePart ~ metaSuffix ~ (sum.length ? " " ~ dash ~ " " ~ sum : "");
    auto headWrapped = wrapPlain(headPlain, textW);
    foreach (ref ln; headWrapped)
        ln = restoreSpaces(ln);
    styleIdentityLines(headWrapped, titlePart, metaPlain, color);
    lines.put(headWrapped);

    // Brief description paragraph (normal prose weight, capped at 6 lines on TTY).
    if (desc.length && desc != sum) {
        lines.put("");
        auto dLines = wrapKeepingCommands(desc, textW);
        bool capped = effTTY && dLines.length > 6;
        if (capped)
            dLines = dLines[0 .. 6];
        foreach (ln; dLines)
            lines.put(styleInlineCommands(ln, color, false));
        if (capped) {
            string more = ellChar(unicode) ~ " (see `" ~ cmdDisplay ~ " help info` for full description)";
            foreach (ln; wrapKeepingCommands(more, textW))
                lines.put(styleFaintWithInlineCommands(ln, color));
        }
    }

    // Relevant links section (standardized labels, dim keys, underlined cyan URLs).
    HelpRow[] linkRows;
    if (cmd.docsUrl.length && !docsRepeatsRepo(cmd.docsUrl, cmd.homepage))
        linkRows ~= HelpRow("Docs", cmd.docsUrl, "dim", "link");
    if (cmd.homepage.length)
        linkRows ~= HelpRow("Repo", cmd.homepage, "dim", "link");
    if (cmd.issuesUrl.length)
        linkRows ~= HelpRow("Issues", cmd.issuesUrl, "dim", "link");
    if (cmd.issuesAiUrl.length)
        linkRows ~= HelpRow("Report", cmd.issuesAiUrl, "dim", "link");

    if (linkRows.length) {
        lines.put("");
        lines.put(styleLabel("Links:", color));
        int col = computeColumnWidth(linkRows, textW);
        lines.put(formatRows(linkRows, textW, col, color));
    }

    // Help invocation instructions: ALWAYS include local `-h` and global `help <cmd> <topic>`.
    lines.put("");
    string localHint = "Type `" ~ cmdDisplay ~ " -h` for usage details, or `" ~ cmdDisplay ~ " help topics` to browse all topics.";
    foreach (ln; wrapKeepingCommands(localHint, textW))
        lines.put(styleInlineCommands(ln, color, false));

    string globalHint = "Or use `help " ~ cmdDisplay ~ " <topic>` (or `help " ~ cmdDisplay ~ "`) with the global `help` command.";
    foreach (ln; wrapKeepingCommands(globalHint, textW))
        lines.put(styleFaintWithInlineCommands(ln, color));

    // Extra line when the global `help` app is not installed (TTY only).
    if (effTTY && environment.get("PROHELP_QUIET", "") != "1") {
        auto probe = probeRegistration();
        if (!probe.looksConfigured)
            lines.put(buildMissingHelpLines(globalHelpInstallHint(probe.onPath), textW, unicode, color));
    }

    return lines.data.join("\n") ~ "\n";
}

/// Landing page (`<cmd> help`, `<cmd> --help`, `<cmd> -h`, `<cmd> help <n>`).
string renderLanding(const Command cmd, string invokedAs, string localeCode,
        int width, int height, bool isTTY, bool color, int page = 1, bool emitStartMarker = true) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string sum = localizedSummary(cmd, localeCode);

    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string plainId = sum.length
        ? (cmdDisplay ~ verPart ~ " " ~ dash ~ " " ~ sum)
        : (cmdDisplay ~ verPart);
    string[] head = wrapPlain(plainId, textW);
    if (effTTY && head.length > 2) {
        int maxTwo = max(displayWidthPlain(cmdDisplay) + 8, textW * 2 - 4);
        head = wrapPlain(truncatePlain(plainId, maxTwo, ellChar(unicode)), textW);
    }
    styleIdentityLines(head, cmdDisplay, verPart, color);
    if (effTTY && emitStartMarker)
        head = [renderStartMarker(unicode, color)] ~ head;

    string ptrPlain = "For all help topics, type `" ~ cmdDisplay ~ " help topics`. Usage topic is printed below.";
    foreach (ln; wrapKeepingCommands(ptrPlain, textW))
        head ~= styleFaintWithInlineCommands(ln, color);
    head ~= "";

    auto usageRows = extractUsageRows(cmd, cmdDisplay);
    auto cmdBlocks = collectCommandBlocks(cmd, unicode);

    HelpRow[] allRows = usageRows;
    foreach (b; cmdBlocks)
        allRows ~= b.rows;
    int col = computeColumnWidth(allRows, textW);

    HelpBlock[] secBlocks;
    {
        HelpBlock ub;
        ub.lines ~= styleLabel("Usage:", color);
        ub.lines ~= formatRows(usageRows, textW, col, color);
        ub.lines ~= "";
        secBlocks ~= ub;
    }
    foreach (b; cmdBlocks) {
        HelpBlock hb;
        string lbl = (effTTY || b.topicPath == "topics")
            ? (b.heading ~ ":")
            : (b.heading ~ " (" ~ cmdDisplay ~ " help " ~ b.topicPath ~ "):");
        hb.lines ~= styleLabel(lbl, color);
        if (b.rows.length)
            hb.lines ~= formatRows(b.rows, textW, col, color);
        else if (b.bodyFallback.length)
            hb.lines ~= wrapKeepingCommands(b.bodyFallback, textW);
        hb.lines ~= "";
        secBlocks ~= hb;
    }

    auto det = detectionLines(cmdDisplay, textW, effTTY, unicode, color);

    string[] full;
    full ~= head;
    foreach (b; secBlocks)
        full ~= b.lines;

    if (!effTTY) {
        while (full.length && full[$ - 1] == "")
            full.length -= 1;
        full ~= "";
        string pipeFoot = "Topics: " ~ cmdDisplay ~ " help topics    Everything: " ~ cmdDisplay
            ~ " help all    JSON: " ~ cmdDisplay ~ " help/json";
        full ~= wrapPlain(pipeFoot, textW);
        return full.join("\n") ~ "\n";
    }

    int bodyPlusDet = cast(int) full.length;
    if (det.length == 0 && bodyPlusDet > 0 && full[$ - 1] == "")
        bodyPlusDet--;
    int totalFull = bodyPlusDet + cast(int) det.length;
    int budget = max(10, height - 2);
    if (totalFull <= budget) {
        if (det.length) {
            full ~= det;
        } else {
            while (full.length && full[$ - 1] == "")
                full.length -= 1;
        }
        return full.join("\n") ~ "\n";
    }

    string[] pageFooter(int n, int total) {
        string hint = n < total
            ? "Page " ~ n.to!string ~ "/" ~ total.to!string ~ ". Type `" ~ cmdDisplay ~ " help " ~ (n + 1).to!string ~ "` to see the next page."
            : "Page " ~ n.to!string ~ "/" ~ total.to!string ~ " (last). Type `" ~ cmdDisplay ~ " help 1` for the first page.";
        string[] f;
        foreach (ln; wrapKeepingCommands(hint, textW))
            f ~= styleFaintWithInlineCommands(ln, color);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ secBlocks[0].lines;
    int minContLen = (effTTY && emitStartMarker) ? 3 : 2;
    foreach (b; secBlocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > minContLen)) {
            pages ~= cur;
            cur = ((effTTY && emitStartMarker) ? ["", "", ""] : ["", ""]) ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref p; pages) {
        if (idx > 0) {
            string[] ch = [cmdDisplay ~ verPart
                ~ " " ~ dash ~ " help, page " ~ (idx + 1).to!string ~ "/" ~ total.to!string];
            styleIdentityLines(ch, cmdDisplay, verPart, color);
            if (effTTY && emitStartMarker) {
                p[0] = renderStartMarker(unicode, color);
                p[1] = ch[0];
                p[2] = "";
            } else {
                p[0] = ch[0];
                p[1] = "";
            }
        }
    }

    int n = min(max(1, page), total);
    string[] bodyLines = pages[n - 1].dup;
    while (bodyLines.length && bodyLines[$ - 1] == "")
        bodyLines.length -= 1;
    bodyLines ~= "";
    bodyLines ~= pageFooter(n, total);
    return bodyLines.join("\n") ~ "\n";
}

/// `<cmd> help topics`: directory of in-depth documents (`usage` first, `examples` last).
string renderTopics(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);

    HelpRow[] rows;
    rows ~= HelpRow("usage", "The landing page: usage and every command (same as `" ~ cmdDisplay ~ " help`)", "command");

    foreach (sec; cmd.sections) {
        if (isBuiltinOrReservedTopicName(sec.name)) continue;
        if (sec.name == "commands" && !sec.content.length && !sec.examples.length)
            continue;
        rows ~= HelpRow(sec.name, sec.summary, "command");
    }

    foreach (builtin; ["environment", "exit-codes"]) {
        foreach (sec; cmd.sections)
            if (sec.name == builtin)
                rows ~= HelpRow(sec.name, sec.summary, "command");
    }

    foreach (sec; cmd.sections) {
        if (sec.name == "compatibility")
            rows ~= HelpRow("compatibility", sec.summary, "command");
    }

    rows ~= HelpRow("info", "Conformance, version, license, links, and status", "command");

    foreach (sec; cmd.sections) {
        if (sec.name == "examples")
            rows ~= HelpRow("examples", sec.summary, "command");
    }

    int col = computeColumnWidth(rows, textW);

    auto lines = appender!(string[])();
    if (effTTY)
        lines.put(renderStartMarker(unicode, color));
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] headArr = [cmdDisplay ~ verPart ~ " " ~ dash ~ " help topics"];
    styleIdentityLines(headArr, cmdDisplay, verPart, color);
    lines.put(headArr[0]);
    lines.put("");
    lines.put(styleLabel("Topics:", color));
    lines.put(formatRows(rows, textW, col, color));
    lines.put("");

    string openHint = "Open: `" ~ cmdDisplay ~ " help <topic>`    All: `" ~ cmdDisplay ~ " help all`    JSON: `" ~ cmdDisplay ~ " help/json`";
    foreach (ln; wrapKeepingCommands(openHint, textW))
        lines.put(styleFaintWithInlineCommands(ln, color));
    if (effTTY) {
        string tuiHint = "Interactive (takes over the terminal): `" ~ cmdDisplay ~ " help/interact`";
        foreach (ln; wrapKeepingCommands(tuiHint, textW))
            lines.put(styleFaintWithInlineCommands(ln, color));
    }
    return lines.data.join("\n") ~ "\n";
}

/// `<cmd> help info`: conformance, ProHelp status, and project metadata.
string renderInfo(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, bool conformsSet, bool conforms, bool emitStartMarker = true) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string okMark = unicode ? "\u2713" : "yes:";
    string noMark = unicode ? "\u2717" : "no:";

    string[] formatMarkBlock(string text, bool isOk, bool faintBody = true) {
        string[] outL;
        auto wrapped = wrapKeepingCommands(text, max(16, textW - 4));
        foreach (i, ln; wrapped) {
            string styled = styleStatusLine(ln, i == 0, isOk, unicode, color, faintBody);
            outL ~= (i == 0 ? "  " : "    ") ~ styled;
        }
        return outL;
    }

    auto lines = appender!(string[])();
    if (effTTY && emitStartMarker)
        lines.put(renderStartMarker(unicode, color));
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] headArr = [cmdDisplay ~ verPart ~ " " ~ dash ~ " info"];
    styleIdentityLines(headArr, cmdDisplay, verPart, color);
    lines.put(headArr[0]);
    lines.put("");
    lines.put(styleLabel("Conformance:", color));

    bool freecliOk = conformsSet && conforms;
    lines.put(formatMarkBlock(
        freecliOk
            ? okMark ~ " This app complies with the FreeCLI specification at https://freecli.org."
            : noMark ~ " This app has not been checked against the FreeCLI specification.",
        freecliOk));
    lines.put(formatMarkBlock(
        okMark ~ " This app uses the ProHelp system at https://prohelp.freecli.org.",
        true));

    auto probe = probeRegistration();
    bool installed = probe.looksConfigured;
    if (installed) {
        lines.put(formatMarkBlock(
            okMark ~ " Global `help` app is installed: `help " ~ cmdDisplay ~ " <topic>` works in this shell.",
            true));
    } else {
        auto hint = globalHelpInstallHint(probe.onPath);
        string tail = hint.isUrl
            ? "Try installing from " ~ hint.target ~ " to use the global help system."
            : "Try installing with `" ~ hint.target ~ "` to use the global help system.";
        lines.put(formatMarkBlock(noMark ~ " `help` app is not installed. " ~ tail, false, false));
    }

    lines.put("");

    // Dim keys, full-contrast values (URLs underlined cyan). No globe emoji to keep blue free for apps.
    HelpRow[] aboutRows;
    if (cmd.title.length && cmd.title.toLower() != cmdDisplay.toLower())
        aboutRows ~= HelpRow("Title", cmd.title, "dim", "plain");
    if (cmd.appVersion.length)
        aboutRows ~= HelpRow("Version", cmd.appVersion, "dim", "plain");
    if (cmd.copyright.length)
        aboutRows ~= HelpRow("Copyright", cmd.copyright, "dim", "plain");
    if (cmd.license.length)
        aboutRows ~= HelpRow("License", cmd.license, "dim", "plain");
    if (cmd.docsUrl.length && !docsRepeatsRepo(cmd.docsUrl, cmd.homepage))
        aboutRows ~= HelpRow("Docs", cmd.docsUrl, "dim", "link");
    if (cmd.homepage.length)
        aboutRows ~= HelpRow("Repo", cmd.homepage, "dim", "link");
    if (cmd.issuesUrl.length)
        aboutRows ~= HelpRow("Issues", cmd.issuesUrl, "dim", "link");
    if (cmd.issuesAiUrl.length)
        aboutRows ~= HelpRow("Report", cmd.issuesAiUrl, "dim", "link");
    string desc = localizedDescription(cmd, localeCode);
    if (desc.length)
        aboutRows ~= HelpRow("Description", desc, "dim", "plain");
    aboutRows ~= HelpRow("Locale", localeCode.length ? localeCode : "en", "dim", "plain");

    int col = computeColumnWidth(aboutRows, textW);
    lines.put(styleLabel("About:", color));
    lines.put(formatRows(aboutRows, textW, col, color));

    return lines.data.join("\n") ~ "\n";
}

/// Render a single topic or subcommand page (`<cmd> help <topic>`, `<cmd> <subcmd> --help`).
string renderTopicPage(const Command cmd, const Section sec, string[] path,
        string invokedAs, string localeCode, int width, int height,
        bool isTTY, bool color, int page = 1, bool emitStartMarker = true) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string pathLabel = path.length ? path.join(" ") : sec.name;

    string[] head;
    if (effTTY && emitStartMarker)
        head ~= renderStartMarker(unicode, color);
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] titleArr = [cmdDisplay ~ verPart ~ " " ~ dash ~ " " ~ pathLabel];
    styleIdentityLines(titleArr, cmdDisplay, verPart, color);
    head ~= titleArr[0];
    if (sec.summary.length) {
        foreach (ln; wrapKeepingCommands(sec.summary, textW))
            head ~= styleInlineCommands(ln, color, false);
    }
    head ~= "";

    HelpBlock[] blocks;
    if (sec.content.length) {
        HelpBlock b;
        foreach (rawLine; sec.content.split("\n")) {
            auto trimmed = rawLine.stripRightPlain();
            if (!trimmed.length) {
                b.lines ~= "";
                continue;
            }
            string lineText = rewriteCmdPrefix(trimmed, cmd.name, cmdDisplay);
            size_t lead = 0;
            while (lead < lineText.length && lineText[lead] == ' ') lead++;
            string leadPad = lineText[0 .. lead];
            string bodyPart = lineText[lead .. $];
            // Only treat single-line command invocations (not multi-sentence prose) as command specs.
            bool startsWithCmd = bodyPart.startsWith("$ ")
                || bodyPart.startsWith(cmd.name ~ " ")
                || bodyPart.startsWith(cmdDisplay ~ " ");
            bool looksLikeProse = bodyPart.canFind(". ") || bodyPart.endsWith(".") || bodyPart.length > 120;
            bool isCmdLine = startsWithCmd && (bodyPart.startsWith("$ ") || !looksLikeProse);
            int avail = max(12, textW - cast(int) lead);
            if (isCmdLine) {
                int contAvail = max(12, avail - 4);
                auto wrapped = wrapKeepingCommands(bodyPart, displayWidthPlain(bodyPart) > avail ? contAvail : avail);
                foreach (i, wl; wrapped) {
                    if (i == 0)
                        b.lines ~= leadPad ~ colorizeCommandSpec(wl, color);
                    else
                        b.lines ~= leadPad ~ "    " ~ colorizeCommandArgsOnly(wl, color);
                }
            } else {
                auto wrapped = wrapKeepingCommands(bodyPart, avail);
                foreach (wl; wrapped)
                    b.lines ~= leadPad ~ styleInlineCommands(wl, color, false);
            }
        }
        b.lines ~= "";
        blocks ~= b;
    }

    HelpRow[] subRows;
    foreach (sub; sec.subsections)
        subRows ~= HelpRow(commandSignature(cmd, sub, "", unicode), sub.summary, "command");

    HelpRow[] optRows;
    foreach (tier; ["high", "medium", "low"]) {
        foreach (opt; sec.options) {
            if (opt.dominance != tier) continue;
            optRows ~= HelpRow(opt.flags.join(", "), opt.description, "flag");
        }
    }

    HelpRow[] exRows;
    foreach (ex; sec.examples) {
        string c = rewriteCmdPrefix(ex.command, cmd.name, cmdDisplay);
        exRows ~= HelpRow(c, ex.title, "command");
    }

    HelpRow[] allRows = subRows ~ optRows ~ exRows;
    int col = computeColumnWidth(allRows, textW);

    if (subRows.length) {
        HelpBlock b;
        b.lines ~= styleLabel(sec.listsCommands ? "Commands:" : "Topics:", color);
        b.lines ~= formatRows(subRows, textW, col, color);
        b.lines ~= "";
        blocks ~= b;
    }
    if (optRows.length) {
        HelpBlock b;
        b.lines ~= styleLabel("Options:", color);
        b.lines ~= formatRows(optRows, textW, col, color);
        b.lines ~= "";
        blocks ~= b;
    }
    if (exRows.length) {
        HelpBlock b;
        b.lines ~= styleLabel("Examples:", color);
        b.lines ~= formatRows(exRows, textW, col, color);
        b.lines ~= "";
        blocks ~= b;
    }

    if (blocks.length == 0) {
        string[] outL = head;
        while (outL.length && outL[$ - 1] == "") outL.length -= 1;
        return outL.join("\n") ~ "\n";
    }

    auto det = detectionLines(cmdDisplay, textW, effTTY, unicode, color);

    string[] full = head.dup;
    foreach (b; blocks)
        full ~= b.lines;

    if (!effTTY) {
        while (full.length && full[$ - 1] == "")
            full.length -= 1;
        return full.join("\n") ~ "\n";
    }

    int bodyLen = cast(int) full.length;
    if (det.length == 0 && bodyLen > 0 && full[$ - 1] == "")
        bodyLen--;
    int budget = max(10, height - 2);
    if (bodyLen + cast(int) det.length <= budget) {
        if (det.length)
            full ~= det;
        else
            while (full.length && full[$ - 1] == "")
                full.length -= 1;
        return full.join("\n") ~ "\n";
    }

    string topicCmd = cmdDisplay ~ " help " ~ pathLabel;
    string[] pageFooter(int n, int total) {
        string hint = n < total
            ? "Page " ~ n.to!string ~ "/" ~ total.to!string ~ ". Type `" ~ topicCmd ~ " " ~ (n + 1).to!string ~ "` to see the next page."
            : "Page " ~ n.to!string ~ "/" ~ total.to!string ~ " (last). Type `" ~ topicCmd ~ " 1` for the first page.";
        string[] f;
        foreach (ln; wrapKeepingCommands(hint, textW))
            f ~= styleFaintWithInlineCommands(ln, color);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ blocks[0].lines;
    int minContLen = (effTTY && emitStartMarker) ? 3 : 2;
    foreach (b; blocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > minContLen)) {
            pages ~= cur;
            cur = ((effTTY && emitStartMarker) ? ["", "", ""] : ["", ""]) ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref p; pages) {
        if (idx > 0) {
            string[] ch = [cmdDisplay ~ verPart
                ~ " " ~ dash ~ " " ~ pathLabel ~ ", page " ~ (idx + 1).to!string ~ "/" ~ total.to!string];
            styleIdentityLines(ch, cmdDisplay, verPart, color);
            if (effTTY && emitStartMarker) {
                p[0] = renderStartMarker(unicode, color);
                p[1] = ch[0];
                p[2] = "";
            } else {
                p[0] = ch[0];
                p[1] = "";
            }
        }
    }

    int n = min(max(1, page), total);
    string[] bodyLines = pages[n - 1].dup;
    while (bodyLines.length && bodyLines[$ - 1] == "")
        bodyLines.length -= 1;
    bodyLines ~= "";
    bodyLines ~= pageFooter(n, total);
    return bodyLines.join("\n") ~ "\n";
}

/// Unpaged full dump (`<cmd> help all` / `<cmd> help *`).
string renderAll(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, bool conformsSet, bool conforms) {
    auto sb = appender!string();
    if (showTtyPrompts(isTTY))
        sb.put(renderStartMarker(useUnicodeForHelp(true), color) ~ "\n");
    sb.put(renderLanding(cmd, invokedAs, localeCode, width, 100_000, false, color, 1, false));

    const(Section)[] ordered;
    const(Section)[] examplesSecs;
    foreach (sec; cmd.sections) {
        if (sec.name == "usage") continue;
        if (sec.name == "examples") { examplesSecs ~= sec; continue; }
        ordered ~= sec;
    }
    void emitTopic(const Section s, string[] path) {
        sb.put("\n");
        sb.put(renderTopicPage(cmd, s, path, invokedAs, localeCode, width, 100_000, false, color, 1, false));
        foreach (sub; s.subsections)
            emitTopic(sub, path ~ sub.name);
    }
    foreach (s; ordered)
        emitTopic(s, [s.name]);
    sb.put("\n");
    sb.put(renderInfo(cmd, invokedAs, localeCode, width, false, color, conformsSet, conforms, false));
    foreach (exSec; examplesSecs)
        emitTopic(exSec, [exSec.name]);
    return sb.data;
}

unittest {
    assert(displayWidthPlain("abc") == 3);
    assert(displayWidthPlain("\u2713 ok") == 4);
    assert(displayWidthPlain("\U0001F310 en") == 5);
}

unittest {
    // FORCE_COLOR overrides TERM=dumb; NO_COLOR overrides FORCE_COLOR.
    environment["TERM"] = "dumb";
    environment["FORCE_COLOR"] = "1";
    environment.remove("NO_COLOR");
    assert(shouldUseColor(false));
    environment["NO_COLOR"] = "1";
    assert(!shouldUseColor(true));
    environment.remove("NO_COLOR");
    environment.remove("FORCE_COLOR");
    assert(!shouldUseColor(true));
    environment.remove("TERM");
}

unittest {
    // Backtick-protected wrap never splits a command across lines at width 50.
    auto wrapped = wrapKeepingCommands("Type `prohelp -h` for usage, or `prohelp help topics` to browse.", 50);
    foreach (ln; wrapped) {
        size_t ticks = 0;
        foreach (char c; ln) if (c == '`') ticks++;
        assert(ticks % 2 == 0, "split backtick span in line: " ~ ln);
    }
}

unittest {
    auto cmd = new Command();
    cmd.name = "dubx";
    cmd.title = "dubx";
    cmd.appVersion = "0.6.0";
    cmd.summary = "Thin meta-CLI for D package workflows";
    cmd.description = "Routes verbs to redub, dub, and dub-publish.";
    cmd.homepage = "https://github.com/dlang-supplemental/dubx";
    cmd.issuesUrl = "https://github.com/dlang-supplemental/dubx/issues";
    cmd.license = "BSL-1.0";

    auto usage = new Section();
    usage.name = "usage";
    usage.summary = "How to invoke";
    usage.content = "dubx <verb> [args...]";
    auto ex = new Example();
    ex.title = "Grouped search";
    ex.command = "dubx search yaml";
    usage.examples ~= ex;

    auto cmds = new Section();
    cmds.name = "commands";
    cmds.summary = "Commands";
    auto c1 = new Section();
    c1.name = "build";
    c1.summary = "Build with redub or dub";
    c1.content = "dubx build [args...] [--release]";
    cmds.subsections ~= c1;

    auto srch = new Section();
    srch.name = "search";
    srch.summary = "Grouped registry search";
    srch.content = "dubx search <query> asks code.dlang.org.";

    cmd.sections = [usage, cmds, srch];

    // Welcome screen when global `help` IS installed.
    environment["PROHELP_SIMULATE_HELP_APP"] = "1";
    scope (exit) environment.remove("PROHELP_SIMULATE_HELP_APP");
    auto wInstalled = renderWelcome(cmd, "dubx", "en", 100, true, false);
    assert(!wInstalled.canFind("\u250C") && !wInstalled.canFind("\u2502"), wInstalled);
    assert(!wInstalled.canFind("Welcome to"), wInstalled);
    assert(wInstalled.canFind("dubx 0.6.0"), wInstalled);
    assert(wInstalled.canFind("Routes verbs to redub"), wInstalled);
    assert(wInstalled.canFind("Links:"), wInstalled);
    assert(wInstalled.canFind("Repo"), wInstalled);
    assert(!wInstalled.canFind("Quick start:"), wInstalled);
    assert(!wInstalled.canFind("dubx search yaml"), wInstalled);
    assert(wInstalled.canFind("Type `dubx -h` for usage details"), wInstalled);
    assert(wInstalled.canFind("help dubx <topic>"), wInstalled);
    assert(!wInstalled.canFind("app is not installed"), wInstalled);

    // Welcome screen when global `help` is NOT installed (TTY).
    environment["PROHELP_SIMULATE_HELP_APP"] = "0";
    auto wMissing = renderWelcome(cmd, "dubx", "en", 100, true, false);
    assert(wMissing.canFind("Type `dubx -h` for usage details"), wMissing);
    assert(wMissing.canFind("help dubx <topic>"), wMissing);
    assert(wMissing.canFind("`help` app is not installed."), wMissing);
    assert(wMissing.canFind("global") && wMissing.canFind("help system."), wMissing);

    // Missing-help continuation lines never overflow textW.
    auto wNarrow = renderWelcome(cmd, "dubx", "en", 50, true, false);
    foreach (ln; wNarrow.split("\n"))
        if (ln.canFind("global help"))
            assert(displayWidthPlain(ln) <= 50, "line overflowed 50 cols: " ~ ln);

    // Non-TTY welcome keeps `help dubx <topic>` and omits the TTY install nag.
    auto wPipe = renderWelcome(cmd, "dubx", "en", 100, false, false);
    assert(wPipe.canFind("help dubx <topic>"), wPipe);
    assert(!wPipe.canFind("app is not installed"), wPipe);

    // Color mode: bold neutral title, cyan commands/links, single-glyph red mark (no bold green).
    auto wColor = renderWelcome(cmd, "dubx", "en", 100, true, true);
    assert(wColor.canFind("\033[1mdubx\033[0m"), wColor);
    assert(wColor.canFind("\033[1;36m"), wColor);
    assert(wColor.canFind("\033[4;36m"), wColor);
    assert(wColor.canFind("\033[31m\u2717\033[0m"), wColor);
    assert(!wColor.canFind("\033[1;32m"), wColor);

    // Landing page: compact command signature omits optional [--release] flag.
    environment["PROHELP_SIMULATE_HELP_APP"] = "1";
    auto l = renderLanding(cmd, "dubx", "en", 100, 40, false, false, 1);
    assert(!l.canFind("\u250C") && !l.canFind("\u2502"), l);
    assert(l.canFind("For all help topics, type `dubx help topics`"), l);
    assert(l.canFind("Usage:"), l);
    assert(l.canFind("Commands (dubx help commands):"), l);
    assert(l.canFind("build [args...]"), l);
    assert(!l.canFind("[--release]"), l);

    // Paging fallback when height is tight.
    foreach (i; 0 .. 12) {
        auto extra = new Section();
        extra.name = "cmd" ~ i.to!string;
        extra.summary = "Extra command " ~ i.to!string;
        cmds.subsections ~= extra;
    }
    auto p1 = renderLanding(cmd, "dubx", "en", 80, 14, true, false, 1);
    assert(p1.canFind("Page 1/"), p1);
    auto p2 = renderLanding(cmd, "dubx", "en", 80, 14, true, false, 2);
    assert(p2.canFind("help, page 2/"), p2);

    // Topics & Info pages (no blue globe emoji; consistent Repo label; trailing periods).
    auto tp = renderTopics(cmd, "dubx", "en", 80, false, false);
    assert(tp.canFind("usage") && tp.canFind("search") && tp.canFind("info") && tp.canFind("help/json"), tp);
    auto inf = renderInfo(cmd, "dubx", "en", 80, true, false, true, true);
    assert(inf.canFind("This app complies with the FreeCLI specification at https://freecli.org."), inf);
    assert(!inf.canFind("\U0001F310"), inf);
    assert(inf.canFind("Repo"), inf);
    assert(inf.canFind("BSL-1.0"), inf);
    // Case-insensitive Title dedupe.
    cmd.title = "Dubx";
    auto inf2 = renderInfo(cmd, "dubx", "en", 80, false, false, true, true);
    assert(!inf2.canFind("Title"), inf2);

    // URL-mode missing-help line has no backticks around the URL.
    auto urlLines = buildMissingHelpLines(InstallHint("https://prohelp.freecli.org", true), 88, true, true);
    auto joined = urlLines.join(" ");
    assert(!joined.canFind("`https://"), joined);
    assert(joined.canFind("\033[4;36mhttps://prohelp.freecli.org\033[0m"), joined);

    // Start marker: Consolas-safe Unicode, Neutral+Cyan SGR only, ASCII fallback, TTY-only.
    environment.remove("PROHELP_FORCE_TTY");
    environment.remove("PROHELP_ASCII");
    environment.remove("PROHELP_UNICODE");
    auto markerPlain = renderStartMarker(true, false);
    assert(displayWidthPlain(markerPlain) == 16, markerPlain);
    assert(markerPlain.canFind("\u25AB\u25AA\u25B8"), markerPlain);
    assert(!markerPlain.canFind("\033["), markerPlain);

    auto markerColor = renderStartMarker(true, true);
    assert(markerColor.canFind("\033[2m") && markerColor.canFind("\033[36m") && markerColor.canFind("\033[1;36m"), markerColor);
    assert(!markerColor.canFind("\033[31m") && !markerColor.canFind("\033[32m")
        && !markerColor.canFind("\033[33m") && !markerColor.canFind("\033[34m")
        && !markerColor.canFind("\033[35m"), markerColor);

    assert(renderStartMarker(false, false) == ".:> ==----------");

    assert(wInstalled.split("\n")[0] == markerPlain, wInstalled);
    assert(wPipe.split("\n")[0] != markerPlain, wPipe);
    assert(l.split("\n")[0] != ".:> ==----------", l);
    assert(p1.split("\n")[0] == markerPlain, p1);
    assert(p2.split("\n")[0] == markerPlain, p2);
    auto tpTty = renderTopics(cmd, "dubx", "en", 80, true, false);
    assert(tpTty.split("\n")[0] == markerPlain, tpTty);
    assert(tp.split("\n")[0] != ".:> ==----------", tp);
    assert(inf.split("\n")[0] == markerPlain, inf);
    assert(inf2.split("\n")[0] != ".:> ==----------", inf2);
    auto pgTty = renderTopicPage(cmd, srch, ["search"], "dubx", "en", 80, 40, true, false, 1);
    assert(pgTty.split("\n")[0] == markerPlain, pgTty);
    auto pgPipe = renderTopicPage(cmd, srch, ["search"], "dubx", "en", 80, 40, false, false, 1);
    assert(pgPipe.split("\n")[0] != ".:> ==----------", pgPipe);

    auto allTty = renderAll(cmd, "dubx", "en", 80, true, false, true, true);
    auto allLines = allTty.split("\n");
    assert(allLines[0] == markerPlain, allTty);
    size_t markerCount = 0;
    foreach (ln; allLines)
        if (ln == markerPlain) markerCount++;
    assert(markerCount == 1, "expected exactly 1 start marker in renderAll");
}
