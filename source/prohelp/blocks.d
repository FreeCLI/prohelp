module prohelp.blocks;

/**
 * Unboxed "Help blocks" layout (Rev 3) + Help colors + Bare-run Welcome Screen.
 *
 * Replaces static box frames with a flat, column-aligned layout using the
 * terminal's 16-color palette (help-colors) and section-boundary paging for
 * tall programs. Bare invocation shows a concise welcome screen by default
 * (`bare "welcome"`), full usage (`bare "help"`), or passes through to the
 * host (`bare "acts"`).
 */

import std.algorithm : canFind, endsWith, max, min, startsWith;
import std.array : appender, array, replicate, split;
import std.ascii : isDigit;
import std.conv : to;
import std.process : environment;
import std.string : indexOf, join, strip, toLower, toUpper;
import std.uni : isWhite;
import std.utf : decode, stride;

import prohelp.parser;
import prohelp.registration : probeRegistration;
import prohelp.renderer : docsRepeatsRepo, getTerminalSize, isStdoutTTY;

/// A two-column row (left = command/flag/key, right = description).
struct HelpRow {
    string left;
    string right;
    /// Optional custom styling override for `left` ("command", "flag", "plain", "label").
    string leftKind = "command";
}

/// Logical block on a page, used for greedy section-boundary paging.
private struct HelpBlock {
    string[] lines;
}

/// Whether ANSI color should be emitted on `isTTY`.
bool shouldUseColor(bool isTTY) {
    auto noColor = environment.get("NO_COLOR", "");
    if (noColor.length > 0)
        return false;
    if (environment.get("TERM", "") == "dumb")
        return false;
    auto force = environment.get("FORCE_COLOR", "");
    if (force.length > 0 && force != "0")
        return true;
    auto cliForce = environment.get("CLICOLOR_FORCE", "");
    if (cliForce.length > 0 && cliForce != "0")
        return true;
    return isTTY;
}

/// Whether Unicode glyphs (em dash, ellipsis, check/cross, globe) should be used.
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
        // Preserve leading spaces on wrapped paragraphs only for first line.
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

// ---- 16-color SGR styling roles (help-colors.adoc) ----

private enum sgrReset = "\033[0m";
private enum sgrProgName = "\033[1;36m"; // bold cyan
private enum sgrSectionLabel = "\033[1;90m"; // bold bright black (grey)
private enum sgrCommand = "\033[1;32m"; // bold green
private enum sgrFlag = "\033[36m"; // cyan
private enum sgrDim = "\033[2m"; // faint
private enum sgrOk = "\033[32m"; // green
private enum sgrErr = "\033[31m"; // red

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

/// Style prose that is faint except for backticked commands in bold green,
/// keeping the backticks in the text (help-colors rule 7).
private string styleFaintWithInlineCommands(string text, bool color) {
    if (!color || !text.length) return text;
    auto sb = appender!string();
    sb.put(sgrDim);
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
        sb.put(text[pos .. open + 1]);
        sb.put(sgrReset);
        sb.put(sgrCommand);
        sb.put(text[open + 1 .. close]);
        sb.put(sgrReset);
        sb.put(sgrDim);
        sb.put("`");
        pos = close + 1;
    }
    sb.put(sgrReset);
    return sb.data;
}

/// Colorize a command specification (`extend sync [--mode=...] <dir>`):
/// leading command words are bold green, flags (`--x`, `-x`) are cyan,
/// and placeholders/arguments stay normal.
string colorizeCommandSpec(string spec, bool color) {
    if (!color || !spec.length) return spec;
    auto sb = appender!string();
    bool inLeadingCmd = true;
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
            // Keep `--` standalone or `---` normal, flags cyan.
            if (tok == "--" || tok == "-")
                sb.put(tok);
            else {
                // Split `--flag=<arg>` or `--flag[=...]` so only the flag part is cyan?
                // Rule 7: "No color inside a token. A command, a flag, or an argument is colored whole."
                sb.put(sgrFlag ~ tok ~ sgrReset);
            }
            continue;
        }
        if (tok.startsWith("<") || tok.startsWith("[") || tok.startsWith("(") || tok == "..." || tok == "\u2026" || tok == "|") {
            inLeadingCmd = false;
            // If bracketed option like `[--json]` or `[--mode=...]`, color whole token if it starts with `[--` or `[-`?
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

private string styleLeftCell(const HelpRow row, bool color) {
    if (!color) return row.left;
    if (row.leftKind == "flag")
        return sgrFlag ~ row.left ~ sgrReset;
    if (row.leftKind == "plain")
        return row.left;
    if (row.leftKind == "label")
        return sgrSectionLabel ~ row.left ~ sgrReset;
    return colorizeCommandSpec(row.left, color);
}

// ---- Shared column formatter (layout-prototype.js) ----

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
        if (textW < 50 || descW < 20) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                foreach (ln; wrapPlain(r.right, max(12, textW - 6)))
                    outLines ~= "      " ~ styleDim(ln, color);
            }
            continue;
        }
        if (leftW > col) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                string pad = replicate(" ", 2 + col + 2);
                foreach (ln; wrapPlain(r.right, descW))
                    outLines ~= pad ~ styleDim(ln, color);
            }
            continue;
        }
        if (!r.right.length) {
            outLines ~= "  " ~ styledLeft;
            continue;
        }
        auto ls = wrapPlain(r.right, descW);
        outLines ~= "  " ~ styledLeft ~ replicate(" ", col - leftW) ~ "  " ~ styleDim(ls[0], color);
        if (ls.length > 1) {
            string pad = replicate(" ", 2 + col + 2);
            foreach (ln; ls[1 .. $])
                outLines ~= pad ~ styleDim(ln, color);
        }
    }
    return outLines;
}

// ---- Helpers for extracting metadata, usage, commands, examples ----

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

private string[] detectionLines(string invokedAs, int textW, bool isTTY, bool unicode, bool color) {
    if (!isTTY) return [];
    if (environment.get("PROHELP_QUIET", "") == "1") return [];
    bool installed = probeRegistration().looksConfigured;
    string mark = installed ? (unicode ? "\u2713" : "yes:") : (unicode ? "\u2717" : "no:");
    string text = installed
        ? mark ~ " ProHelp is installed: `help " ~ invokedAs ~ "` also works in this shell."
        : mark ~ " ProHelp is not installed. For a global `help` command, install ProHelp from https://prohelp.freecli.org";
    auto wrapped = wrapPlain(text, textW);
    foreach (idx, ref ln; wrapped)
        ln = styleStatusLine(ln, idx == 0, installed, unicode, color);
    return wrapped;
}

private string styleStatusLine(string ln, bool firstLine, bool ok, bool unicode, bool color) {
    if (!color) return ln;
    string mark = ok ? (unicode ? "\u2713" : "yes:") : (unicode ? "\u2717" : "no:");
    string markSgr = ok ? sgrOk : sgrErr;
    string rest = ln;
    string prefix = "";
    if (firstLine && ln.startsWith(mark)) {
        prefix = markSgr ~ mark ~ sgrReset;
        rest = ln[mark.length .. $];
    }
    // Style backticks as commands; URLs (`https://...`) stay normal.
    auto sb = appender!string();
    sb.put(prefix);
    size_t pos = 0;
    bool faintOpen = false;
    void openFaint() {
        if (!faintOpen) { sb.put(sgrDim); faintOpen = true; }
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
            while (endUrl < rest.length && rest[endUrl] != ' ')
                endUrl++;
            sb.put(rest[http .. endUrl]);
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

private bool isSelfHelpExample(string cmdLine, string cmdName, string invokedAs) {
    auto t = cmdLine.strip().toLower();
    if (!t.length) return true;
    foreach (n; [cmdName.toLower(), invokedAs.toLower()]) {
        if (!n.length) continue;
        if (t == n || t == n ~ " ?" || t == n ~ " help" || t == n ~ " -help"
                || t == n ~ " --help" || t == n ~ " -h" || t == n ~ " help/interact"
                || t == n ~ " -help/interact" || t == n ~ " --help/interact")
            return true;
    }
    return false;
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
                    if (rows.length) return rows; // stop at first blank line after usage block
                    continue;
                }
                if (rows.length >= 4) break;
                // Only treat lines as usage rows if they look like command invocations
                bool looksCmd = ln.startsWith(cmd.name ~ " ") || ln.startsWith(invokedAs ~ " ")
                    || ln == cmd.name || ln == invokedAs || ln.canFind("<") || ln.canFind("[");
                if (!looksCmd && rows.length > 0)
                    break;
                if (!looksCmd && rows.length == 0)
                    continue;
                // Split on 2+ spaces if author aligned a description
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

private string commandSignature(const Command cmd, const Section sub, string prefix, bool unicode) {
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
                return stripped;
            if (stripped == sub.name || stripped.startsWith(sub.name ~ " ")) {
                if (prefix.length)
                    return prefix ~ " " ~ stripped;
                return stripped;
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
                    string sig = commandSignature(cmd, grand, sub.name, unicode);
                    if (grand.subsections.length > 0 && !sig.endsWith("\u2026") && !sig.endsWith("..."))
                        sig ~= " " ~ ellChar(unicode);
                    b.rows ~= HelpRow(sig, grand.summary, "command");
                }
                if (!anyLeaf)
                    b.rows ~= HelpRow(commandSignature(cmd, sub, "", unicode), sub.summary, "command");
            } else {
                b.rows ~= HelpRow(commandSignature(cmd, sub, "", unicode), sub.summary, "command");
            }
        }
        if (b.rows.length == 0 && sec.content.length)
            b.bodyFallback = sec.content;
        if (b.rows.length > 0 || b.bodyFallback.length > 0)
            blocks ~= b;
    }
    if (blocks.length > 0)
        return blocks;

    // Fallback for schemas that do not yet have `topic "commands"` / `kind "commands"`:
    // show inline groups with subsections, plus a `Topics` block of non-builtin topics.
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

private Example[] collectStarterExamples(const Command cmd, string invokedAs, size_t maxCount = 4) {
    Example[] outEx;
    void scanSection(const Section s) {
        foreach (ex; s.examples) {
            if (outEx.length >= maxCount) return;
            if (!ex.command.length || isSelfHelpExample(ex.command, cmd.name, invokedAs))
                continue;
            outEx ~= new Example();
            outEx[$ - 1].title = ex.title;
            outEx[$ - 1].command = rewriteCmdPrefix(ex.command, cmd.name, invokedAs);
        }
    }
    foreach (preferred; ["examples", "start", "usage"]) {
        foreach (s; cmd.sections)
            if (s.name == preferred) scanSection(s);
    }
    if (outEx.length < maxCount) {
        foreach (s; cmd.sections) {
            if (s.name == "examples" || s.name == "start" || s.name == "usage") continue;
            scanSection(s);
            foreach (sub; s.subsections)
                scanSection(sub);
        }
    }
    return outEx;
}

private bool isBuiltinOrReservedTopicName(string name) {
    return name == "usage" || name == "start" || name == "compatibility"
        || name == "info" || name == "examples" || name == "environment"
        || name == "exit-codes";
}

// ---- Public Screen Renderers ----

/// Bare-run Welcome Screen (`bare "welcome"`, the default).
string renderWelcome(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color) {
    bool unicode = useUnicodeForHelp(isTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);

    string sum = localizedSummary(cmd, localeCode);
    string desc = localizedDescription(cmd, localeCode);

    auto lines = appender!(string[])();

    // Welcome identity line
    string titlePart = cmdDisplay;
    string metaSuffix = "";
    if (cmd.title.length && cmd.title.toLower() != cmdDisplay.toLower()) {
        titlePart = cmd.title;
        metaSuffix = " (" ~ cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "") ~ ")";
    } else if (cmd.appVersion.length) {
        metaSuffix = " " ~ cmd.appVersion;
    }
    string headPlain = "Welcome to " ~ titlePart ~ metaSuffix ~ (sum.length ? " " ~ dash ~ " " ~ sum : "");
    auto headWrapped = wrapPlain(headPlain, textW);
    if (color && headWrapped.length > 0) {
        auto idx = headWrapped[0].indexOf(titlePart);
        if (idx >= 0) {
            headWrapped[0] = headWrapped[0][0 .. idx]
                ~ sgrProgName ~ titlePart ~ sgrReset
                ~ headWrapped[0][idx + titlePart.length .. $];
        }
    }
    lines.put(headWrapped);

    if (desc.length && desc != sum) {
        lines.put("");
        lines.put(wrapPlain(desc, textW));
    }

    auto examples = collectStarterExamples(cmd, cmdDisplay, 4);
    HelpRow[] quickRows;
    foreach (ex; examples)
        quickRows ~= HelpRow(ex.command, ex.title, "command");

    HelpRow[] helpRows = [
        HelpRow(cmdDisplay ~ " help", "Usage and commands", "command"),
        HelpRow(cmdDisplay ~ " help topics", "Browse all help topics", "command"),
    ];
    if (isTTY)
        helpRows ~= HelpRow(cmdDisplay ~ " help/interact", "Interactive help browser", "command");
    else
        helpRows ~= HelpRow(cmdDisplay ~ " help/json", "Machine-readable JSON help", "command");
    helpRows ~= HelpRow(cmdDisplay ~ " --help", "Same as `" ~ cmdDisplay ~ " help` (`-h` also works)", "command");

    HelpRow[] allRows = quickRows ~ helpRows;
    int col = computeColumnWidth(allRows, textW);

    if (quickRows.length) {
        lines.put("");
        lines.put(styleLabel("Quick start:", color));
        lines.put(formatRows(quickRows, textW, col, color));
    }

    lines.put("");
    lines.put(styleLabel("Get help:", color));
    lines.put(formatRows(helpRows, textW, col, color));

    auto det = detectionLines(cmdDisplay, textW, isTTY, unicode, color);
    if (det.length) {
        lines.put("");
        lines.put(det);
    }

    return lines.data.join("\n") ~ "\n";
}

/// Landing page (`<cmd> help`, `<cmd> --help`, `<cmd> -h`, `<cmd> help <n>`).
string renderLanding(const Command cmd, string invokedAs, string localeCode,
        int width, int height, bool isTTY, bool color, int page = 1) {
    bool unicode = useUnicodeForHelp(isTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string sum = localizedSummary(cmd, localeCode);

    // Header
    string[] head;
    foreach (ln; wrapPlain(
            (sum.length ? (cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "") ~ " " ~ dash ~ " " ~ sum)
                        : (cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : ""))),
            textW))
        head ~= ln;
    // Cap identity to 2 lines with ellipsis on TTY
    if (isTTY && head.length > 2) {
        string plainId = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "") ~ " " ~ dash ~ " " ~ sum;
        int maxTwo = max(displayWidthPlain(cmdDisplay) + 8, textW * 2 - 4);
        head = wrapPlain(truncatePlain(plainId, maxTwo, ellChar(unicode)), textW);
    }
    if (color && head.length > 0 && head[0].startsWith(cmdDisplay))
        head[0] = sgrProgName ~ cmdDisplay ~ sgrReset ~ head[0][cmdDisplay.length .. $];

    string ptrPlain = "For all help topics, type `" ~ cmdDisplay ~ " help topics`. Usage topic is printed below.";
    foreach (ln; wrapPlain(ptrPlain, textW))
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
        string lbl = (isTTY || b.topicPath == "topics")
            ? (b.heading ~ ":")
            : (b.heading ~ " (" ~ cmdDisplay ~ " help " ~ b.topicPath ~ "):");
        hb.lines ~= styleLabel(lbl, color);
        if (b.rows.length)
            hb.lines ~= formatRows(b.rows, textW, col, color);
        else if (b.bodyFallback.length)
            hb.lines ~= wrapPlain(b.bodyFallback, textW);
        hb.lines ~= "";
        secBlocks ~= hb;
    }

    auto det = detectionLines(cmdDisplay, textW, isTTY, unicode, color);

    string[] full;
    full ~= head;
    foreach (b; secBlocks)
        full ~= b.lines;

    if (!isTTY) {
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

    // Greedy section-boundary paging
    string[] pageFooter(int n, int total) {
        string hint = n < total
            ? "Page " ~ n.to!string ~ "/" ~ total.to!string ~ ". Type `" ~ cmdDisplay ~ " help " ~ (n + 1).to!string ~ "` to see the next page."
            : "Page " ~ n.to!string ~ "/" ~ total.to!string ~ " (last). Type `" ~ cmdDisplay ~ " help 1` for the first page.";
        string[] f;
        foreach (ln; wrapPlain(hint, textW))
            f ~= styleFaintWithInlineCommands(ln, color);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ secBlocks[0].lines;
    foreach (b; secBlocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > 2)) {
            pages ~= cur;
            cur = ["", ""] ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref p; pages) {
        if (idx > 0) {
            string ch = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "")
                ~ " " ~ dash ~ " help, page " ~ (idx + 1).to!string ~ "/" ~ total.to!string;
            if (color && ch.startsWith(cmdDisplay))
                ch = sgrProgName ~ cmdDisplay ~ sgrReset ~ ch[cmdDisplay.length .. $];
            p[0] = ch;
            p[1] = "";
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
    bool unicode = useUnicodeForHelp(isTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);

    HelpRow[] rows;
    rows ~= HelpRow("usage", "The landing page: usage and every command (same as " ~ cmdDisplay ~ " help)", "command");

    foreach (sec; cmd.sections) {
        if (isBuiltinOrReservedTopicName(sec.name)) continue;
        // Skip bare `commands` container if it has no body prose beyond its children.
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

    rows ~= HelpRow("info", "Conformance, ProHelp status, version, license, repository, issues", "command");

    foreach (sec; cmd.sections) {
        if (sec.name == "examples")
            rows ~= HelpRow("examples", sec.summary, "command");
    }

    int col = computeColumnWidth(rows, textW);

    auto lines = appender!(string[])();
    string head = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "") ~ " " ~ dash ~ " help topics";
    if (color && head.startsWith(cmdDisplay))
        head = sgrProgName ~ cmdDisplay ~ sgrReset ~ head[cmdDisplay.length .. $];
    lines.put(head);
    lines.put("");
    lines.put(styleLabel("Topics:", color));
    lines.put(formatRows(rows, textW, col, color));
    lines.put("");

    string openHint = "Open one: " ~ cmdDisplay ~ " help <topic>    Everything: " ~ cmdDisplay ~ " help all";
    lines.put(wrapPlain(openHint, textW));
    if (isTTY) {
        string tuiHint = "Interactive browser (takes over the terminal): " ~ cmdDisplay ~ " help/interact";
        lines.put(wrapPlain(tuiHint, textW));
    }
    return lines.data.join("\n") ~ "\n";
}

/// `<cmd> help info`: conformance, ProHelp status, and project metadata.
string renderInfo(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, bool conformsSet, bool conforms) {
    bool unicode = useUnicodeForHelp(isTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string okMark = unicode ? "\u2713" : "yes:";
    string noMark = unicode ? "\u2717" : "no:";

    string[] formatMarkBlock(string text, bool isOk) {
        string[] outL;
        auto wrapped = wrapPlain(text, max(16, textW - 4));
        foreach (i, ln; wrapped) {
            string styled = styleStatusLine(ln, i == 0, isOk, unicode, color);
            outL ~= (i == 0 ? "  " : "    ") ~ styled;
        }
        return outL;
    }

    auto lines = appender!(string[])();
    string head = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "") ~ " " ~ dash ~ " info";
    if (color && head.startsWith(cmdDisplay))
        head = sgrProgName ~ cmdDisplay ~ sgrReset ~ head[cmdDisplay.length .. $];
    lines.put(head);
    lines.put("");
    lines.put(styleLabel("Conformance:", color));

    bool freecliOk = conformsSet && conforms;
    lines.put(formatMarkBlock(
        freecliOk
            ? okMark ~ " This app complies with the FreeCLI specification at https://freecli.org"
            : noMark ~ " This app has not been checked against the FreeCLI specification",
        freecliOk));
    lines.put(formatMarkBlock(
        okMark ~ " This app uses the ProHelp system available at https://prohelp.freecli.org",
        true));

    bool installed = probeRegistration().looksConfigured;
    lines.put(formatMarkBlock(
        installed
            ? okMark ~ " ProHelp is installed: `help " ~ cmdDisplay ~ "` also works in this shell."
            : noMark ~ " ProHelp is not installed. For a global `help` command, install ProHelp from https://prohelp.freecli.org",
        installed));

    lines.put("");

    HelpRow[] aboutRows;
    if (cmd.title.length && cmd.title != cmdDisplay)
        aboutRows ~= HelpRow("Title", cmd.title, "plain");
    if (cmd.appVersion.length)
        aboutRows ~= HelpRow("Version", cmd.appVersion, "plain");
    if (cmd.copyright.length)
        aboutRows ~= HelpRow("Copyright", cmd.copyright, "plain");
    if (cmd.license.length)
        aboutRows ~= HelpRow("License", cmd.license, "plain");
    if (cmd.docsUrl.length && !docsRepeatsRepo(cmd.docsUrl, cmd.homepage))
        aboutRows ~= HelpRow("Docs", cmd.docsUrl, "plain");
    if (cmd.homepage.length)
        aboutRows ~= HelpRow("Repository", cmd.homepage, "plain");
    if (cmd.issuesUrl.length)
        aboutRows ~= HelpRow("Issues", cmd.issuesUrl, "plain");
    if (cmd.issuesAiUrl.length)
        aboutRows ~= HelpRow("Report UI", cmd.issuesAiUrl, "plain");
    string desc = localizedDescription(cmd, localeCode);
    if (desc.length)
        aboutRows ~= HelpRow("Description", desc, "plain");
    string locVal = (unicode && isTTY ? "\U0001F310 " : "") ~ (localeCode.length ? localeCode : "en");
    aboutRows ~= HelpRow("Locale", locVal, "plain");

    int col = computeColumnWidth(aboutRows, textW);
    lines.put(styleLabel("About:", color));
    lines.put(formatRows(aboutRows, textW, col, color));

    return lines.data.join("\n") ~ "\n";
}

/// Render a single topic or subcommand page (`<cmd> help <topic>`, `<cmd> <subcmd> --help`).
string renderTopicPage(const Command cmd, const Section sec, string[] path,
        string invokedAs, string localeCode, int width, int height,
        bool isTTY, bool color, int page = 1) {
    bool unicode = useUnicodeForHelp(isTTY);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string pathLabel = path.length ? path.join(" ") : sec.name;

    string[] head;
    string titleLine = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "")
        ~ " " ~ dash ~ " " ~ pathLabel;
    if (color && titleLine.startsWith(cmdDisplay))
        titleLine = sgrProgName ~ cmdDisplay ~ sgrReset ~ titleLine[cmdDisplay.length .. $];
    head ~= titleLine;
    if (sec.summary.length)
        head ~= wrapPlain(sec.summary, textW);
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
            bool isCmdLine = trimmed.startsWith(cmd.name ~ " ") || trimmed.startsWith(cmdDisplay ~ " ")
                || trimmed.startsWith("$ ");
            string lineText = rewriteCmdPrefix(trimmed, cmd.name, cmdDisplay);
            size_t lead = 0;
            while (lead < lineText.length && lineText[lead] == ' ') lead++;
            string leadPad = lineText[0 .. lead];
            string bodyPart = lineText[lead .. $];
            int avail = max(12, textW - cast(int) lead);
            auto wrapped = wrapPlain(bodyPart, avail);
            foreach (i, wl; wrapped) {
                if (i == 0 && isCmdLine)
                    b.lines ~= leadPad ~ colorizeCommandSpec(wl, color);
                else
                    b.lines ~= leadPad ~ (i > 0 && isCmdLine ? "    " : "") ~ wl;
            }
        }
        b.lines ~= "";
        blocks ~= b;
    }

    // Pre-compute shared column width across subsections, options, examples on this page.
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

    auto det = detectionLines(cmdDisplay, textW, isTTY, unicode, color);

    string[] full = head.dup;
    foreach (b; blocks)
        full ~= b.lines;

    if (!isTTY) {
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
        foreach (ln; wrapPlain(hint, textW))
            f ~= styleFaintWithInlineCommands(ln, color);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ blocks[0].lines;
    foreach (b; blocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > 2)) {
            pages ~= cur;
            cur = ["", ""] ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref p; pages) {
        if (idx > 0) {
            string ch = cmdDisplay ~ (cmd.appVersion.length ? " " ~ cmd.appVersion : "")
                ~ " " ~ dash ~ " " ~ pathLabel ~ ", page " ~ (idx + 1).to!string ~ "/" ~ total.to!string;
            if (color && ch.startsWith(cmdDisplay))
                ch = sgrProgName ~ cmdDisplay ~ sgrReset ~ ch[cmdDisplay.length .. $];
            p[0] = ch;
            p[1] = "";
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
    sb.put(renderLanding(cmd, invokedAs, localeCode, width, 100_000, false, color, 1));

    const(Section)[] ordered;
    const(Section)[] examplesSecs;
    foreach (sec; cmd.sections) {
        if (sec.name == "usage") continue;
        if (sec.name == "examples") { examplesSecs ~= sec; continue; }
        ordered ~= sec;
    }
    void emitTopic(const Section s, string[] path) {
        sb.put("\n");
        sb.put(renderTopicPage(cmd, s, path, invokedAs, localeCode, width, 100_000, false, color, 1));
        foreach (sub; s.subsections)
            emitTopic(sub, path ~ sub.name);
    }
    foreach (s; ordered)
        emitTopic(s, [s.name]);
    sb.put("\n");
    sb.put(renderInfo(cmd, invokedAs, localeCode, width, false, color, conformsSet, conforms));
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
    c1.content = "dubx build [args...]";
    cmds.subsections ~= c1;

    auto srch = new Section();
    srch.name = "search";
    srch.summary = "Grouped registry search";
    srch.content = "dubx search <query> asks code.dlang.org.";

    cmd.sections = [usage, cmds, srch];

    // Welcome screen: no boxes, shows Quick start and Get help.
    auto w = renderWelcome(cmd, "dubx", "en", 100, false, false);
    assert(!w.canFind("\u250C") && !w.canFind("\u2502"), w);
    assert(w.canFind("Welcome to dubx 0.6.0"), w);
    assert(w.canFind("Quick start:"), w);
    assert(w.canFind("dubx search yaml"), w);
    assert(w.canFind("Get help:"), w);
    assert(w.canFind("dubx help topics"), w);

    // Landing page: no boxes, shows Usage + Commands + Topics pointer.
    auto l = renderLanding(cmd, "dubx", "en", 100, 40, false, false, 1);
    assert(!l.canFind("\u250C") && !l.canFind("\u2502"), l);
    assert(l.canFind("For all help topics, type `dubx help topics`"), l);
    assert(l.canFind("Usage:"), l);
    assert(l.canFind("Commands (dubx help commands):"), l);
    assert(l.canFind("build [args...]"), l);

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

    // Topics & Info pages.
    auto tp = renderTopics(cmd, "dubx", "en", 80, false, false);
    assert(tp.canFind("usage") && tp.canFind("search") && tp.canFind("info"), tp);
    auto inf = renderInfo(cmd, "dubx", "en", 80, false, false, true, true);
    assert(inf.canFind("yes: This app complies with the FreeCLI specification"), inf);
    assert(inf.canFind("BSL-1.0"), inf);
}
