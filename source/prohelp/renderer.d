module prohelp.renderer;

import prohelp.optsyntax : displayFlags;
import prohelp.termout;
import std.string;
import std.conv;
import std.array;
import std.algorithm;
import std.regex;
import prohelp.parser;
import prohelp.console;

version(Windows) {
    import core.sys.windows.windows;
} else {
    import core.sys.posix.sys.ioctl;
    import core.sys.posix.unistd;
}

// Queries dynamic terminal width and height
public void getTerminalSize(out int width, out int height) {
    width = 80;
    height = 24;

    version(Windows) {
        HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);
        CONSOLE_SCREEN_BUFFER_INFO csbi;
        if (GetConsoleScreenBufferInfo(hOut, &csbi)) {
            width = csbi.srWindow.Right - csbi.srWindow.Left + 1;
            height = csbi.srWindow.Bottom - csbi.srWindow.Top + 1;
        }
    } else {
        winsize w;
        if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &w) == 0) {
            width = w.ws_col;
            height = w.ws_row;
        }
    }

    if (width <= 0) width = 80;
    if (height <= 0) height = 24;

    // Not a terminal (piped or redirected): honor COLUMNS and LINES when set.
    if (!isStdoutTTY()) {
        import std.process : environment;
        import std.conv : to;
        try {
            auto cols = environment.get("COLUMNS", "");
            if (cols.length) {
                int c = cols.to!int;
                if (c > 0) width = c;
            }
        } catch (Exception) {
        }
        try {
            auto lns = environment.get("LINES", "");
            if (lns.length) {
                int l = lns.to!int;
                if (l > 0) height = l;
            }
        } catch (Exception) {
        }
    }
}

// Check if stdout is an interactive TTY (true color, raw paging applicable)
public bool isStdoutTTY() {
    version(Windows) {
        HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);
        DWORD mode;
        return GetConsoleMode(hOut, &mode) != 0;
    } else {
        return isatty(STDOUT_FILENO) != 0;
    }
}

public bool isStdinTTY() {
    version(Windows) {
        HANDLE hIn = GetStdHandle(STD_INPUT_HANDLE);
        DWORD mode;
        return GetConsoleMode(hIn, &mode) != 0;
    } else {
        return isatty(STDIN_FILENO) != 0;
    }
}

// Helper to strip style tags from formatted text
public string stripStyles(string text) {
    auto colorTagRx = ctRegex!`<color=(#[0-9A-Fa-f]{6}|[a-zA-Z]+)>`;
    auto bgTagRx = ctRegex!`<bg=(#[0-9A-Fa-f]{6}|[a-zA-Z]+)>`;
    string clean = text.replaceAll(colorTagRx, "")
                       .replaceAll(bgTagRx, "")
                       .replace("<b>", "")
                       .replace("<bold>", "")
                       .replace("<d>", "")
                       .replace("<dim>", "")
                       .replace("</>", "")
                       .replace("</color>", "")
                       .replace("</b>", "")
                       .replace("</dim>", "");
    return clean;
}

// Replaces style tags with ANSI terminal sequences (or strips them if color is disabled)
public string parseColors(string text, bool enableColor = true) {
    if (!enableColor) return stripStyles(text);

    // Replace basic formatters
    text = text.replace("<b>", "\033[1m")
               .replace("<bold>", "\033[1m")
               .replace("<d>", "\033[2m")
               .replace("<dim>", "\033[2m")
               .replace("</>", "\033[0m")
               .replace("</color>", "\033[0m")
               .replace("</b>", "\033[0m")
               .replace("</dim>", "\033[0m");

    // Process Hex colors and standard colors
    auto colorTagRx = ctRegex!`<color=(#[0-9A-Fa-f]{6}|[a-zA-Z]+)>`;
    
    auto m = text.matchAll(colorTagRx);
    foreach (cap; m) {
        string tag = cap[0];
        string val = cap[1];
        string esc;

        if (val.startsWith("#")) {
            // Hex color e.g., #FF5500
            if (val.length == 7) {
                try {
                    int r = to!int(val[1..3], 16);
                    int g = to!int(val[3..5], 16);
                    int b = to!int(val[5..7], 16);
                    esc = "\033[38;2;" ~ r.to!string ~ ";" ~ g.to!string ~ ";" ~ b.to!string ~ "m";
                } catch (Exception) {
                    esc = ""; // ignore bad hex
                }
            }
        } else {
            // Named colors
            switch (val.toLower()) {
                case "red": esc = "\033[31m"; break;
                case "green": esc = "\033[32m"; break;
                case "yellow": esc = "\033[33m"; break;
                case "blue": esc = "\033[34m"; break;
                case "magenta": esc = "\033[35m"; break;
                case "cyan": esc = "\033[36m"; break;
                case "white": esc = "\033[37m"; break;
                case "dim": esc = "\033[2m"; break;
                case "bold": esc = "\033[1m"; break;
                default: esc = ""; break;
            }
        }
        text = text.replace(tag, esc);
    }

    // Process background hex colors only in >16-color modes (never emit 16-color backgrounds).
    auto bgTagRx = ctRegex!`<bg=(#[0-9A-Fa-f]{6}|[a-zA-Z]+)>`;
    auto bgMatches = text.matchAll(bgTagRx);
    foreach (cap; bgMatches) {
        string tag = cap[0];
        string val = cap[1];
        string esc = "";
        if (val.startsWith("#") && val.length == 7) {
            import prohelp.blocks : bgSgrForHex, ColorDepth, detectEnabledColorDepth, detectHelpTheme;
            auto depth = detectEnabledColorDepth();
            if (depth == ColorDepth.ansi256 || depth == ColorDepth.truecolor)
                esc = bgSgrForHex(val, depth, detectHelpTheme());
        }
        text = text.replace(tag, esc);
    }

    return text;
}

import std.utf : stride;

/// Truncate plain text to at most `maxCols` display columns (code points), appending "..." when cut.
private string truncateDisplay(string s, int maxCols) {
    if (maxCols <= 0) return "";
    if (displayWidth(s) <= maxCols) return s;
    if (maxCols <= 3) {
        size_t i = 0;
        int cols = 0;
        while (i < s.length && cols < maxCols) {
            i += stride(s, i);
            cols++;
        }
        return s[0 .. i];
    }
    int limit = maxCols - 3;
    size_t i = 0;
    int cols = 0;
    while (i < s.length && cols < limit) {
        i += stride(s, i);
        cols++;
    }
    return s[0 .. i] ~ "...";
}

private bool isStyleTagAt(string s, size_t pos, out size_t endPos, out bool isClosing) {
    endPos = pos;
    isClosing = false;
    if (pos >= s.length || s[pos] != '<') return false;
    auto close = s.indexOf('>', pos);
    if (close < 0) return false;
    auto inner = s[pos + 1 .. close];
    if (inner == "/" || inner == "/color" || inner == "/b" || inner == "/dim") {
        endPos = close + 1;
        isClosing = true;
        return true;
    }
    if (inner == "b" || inner == "bold" || inner == "d" || inner == "dim"
        || inner.startsWith("color=") || inner.startsWith("bg="))
    {
        endPos = close + 1;
        isClosing = false;
        return true;
    }
    return false;
}

/// Split a single oversized word so each chunk is at most `maxWidth` display columns,
/// preferring `|` or `/` boundaries and preserving style tags across breaks.
private string[] splitLongWord(string word, size_t maxWidth) {
    if (maxWidth == 0) return [word];
    string[] chunks;
    string cur = "";
    size_t curCols = 0;
    size_t lastBreakByte = 0;
    string lastBreakTag = "";
    string activeTag = "";

    size_t i = 0;
    while (i < word.length) {
        size_t tagEnd;
        bool isClosing;
        if (isStyleTagAt(word, i, tagEnd, isClosing)) {
            string tag = word[i .. tagEnd];
            cur ~= tag;
            activeTag = isClosing ? "" : tag;
            i = tagEnd;
            continue;
        }

        size_t step = stride(word, i);
        string ch = word[i .. i + step];

        if (curCols >= maxWidth) {
            if (lastBreakByte > 0 && lastBreakByte < cur.length) {
                string head = cur[0 .. lastBreakByte];
                string tail = cur[lastBreakByte .. $];
                if (lastBreakTag.length) head ~= "</>";
                chunks ~= head;
                cur = (lastBreakTag.length ? lastBreakTag : "") ~ tail;
                curCols = cast(size_t) displayWidth(cur);
                lastBreakByte = 0;
                lastBreakTag = "";
                // If tail alone still meets/exceeds maxWidth, keep splitting on next iteration.
                if (curCols >= maxWidth) {
                    string full = cur;
                    if (activeTag.length) full ~= "</>";
                    chunks ~= full;
                    cur = activeTag;
                    curCols = 0;
                    lastBreakByte = 0;
                    lastBreakTag = "";
                }
            } else {
                if (activeTag.length) cur ~= "</>";
                chunks ~= cur;
                cur = activeTag;
                curCols = 0;
                lastBreakByte = 0;
                lastBreakTag = "";
            }
        }

        cur ~= ch;
        curCols++;
        if (ch == "/" || ch == "|") {
            lastBreakByte = cur.length;
            lastBreakTag = activeTag;
        }
        i += step;
    }

    if (cur.length > 0 && displayWidth(cur) > 0)
        chunks ~= cur;
    return chunks.length ? chunks : [word];
}

// Wraps text into lines not exceeding target width
public string[] wrapText(string text, size_t maxWidth) {
    if (text.length == 0) return [""];
    if (maxWidth == 0) maxWidth = 1;

    string[] lines;
    string[] sourceLines = text.split("\n");

    foreach (sLine; sourceLines) {
        if (cast(size_t) displayWidth(sLine) <= maxWidth) {
            lines ~= sLine; // Preserves tags
            continue;
        }

        string currentLine = "";
        size_t currentRawLength = 0;

        // Read word by word to keep styles intact
        string[] words = sLine.split(" ");
        foreach (word; words) {
            size_t rawLen = cast(size_t) displayWidth(word);

            if (rawLen > maxWidth) {
                if (currentLine.length > 0) {
                    lines ~= currentLine;
                    currentLine = "";
                    currentRawLength = 0;
                }
                auto parts = splitLongWord(word, maxWidth);
                if (parts.length > 1) {
                    foreach (p; parts[0 .. $ - 1])
                        lines ~= p;
                }
                currentLine = parts[$ - 1];
                currentRawLength = cast(size_t) displayWidth(currentLine);
                continue;
            }

            if (currentRawLength + rawLen + (currentLine.length > 0 ? 1 : 0) > maxWidth) {
                if (currentLine.length > 0) {
                    lines ~= currentLine;
                    currentLine = word;
                    currentRawLength = rawLen;
                } else {
                    currentLine = word;
                    currentRawLength = rawLen;
                }
            } else {
                if (currentLine.length > 0) {
                    currentLine ~= " " ~ word;
                    currentRawLength += 1 + rawLen;
                } else {
                    currentLine = word;
                    currentRawLength = rawLen;
                }
            }
        }
        if (currentLine.length > 0) {
            lines ~= currentLine;
        }
    }
    return lines;
}

/// Wrap `[k1|k2|...]` at `|` boundaries so line 0 fits `firstAvail` and continuations fit `contAvail`.
private string[] wrapBracketedPipeList(string[] kids, int firstAvail, int contAvail) {
    string[] outLines;
    string cur = "[";
    bool hasItems = false;
    int avail = firstAvail;

    foreach (kid; kids) {
        int sepW = hasItems ? 1 : 0;
        // Reserve 1 column for either trailing '|' (continuation) or closing ']'.
        int candW = displayWidth(cur) + sepW + displayWidth(kid) + 1;
        if (hasItems && candW > avail) {
            outLines ~= cur ~ "|";
            cur = kid;
            avail = contAvail;
            hasItems = true;
        } else {
            if (hasItems)
                cur ~= "|" ~ kid;
            else {
                cur ~= kid;
                hasItems = true;
            }
        }
    }
    outLines ~= cur ~ "]";
    return outLines;
}

/// Wrap one logical line with a hanging indent: the first line uses `width`,
/// continuation lines are prefixed with `indent` spaces and wrap to `width - indent`.
public string[] wrapHanging(string text, size_t width, size_t indent) {
    if (indent + 10 > width) indent = 0;
    auto first = wrapText(text, width);
    if (first.length <= 1 || indent == 0) return first;
    // Re-wrap everything after the first line into the narrower column.
    string head = first[0];
    string rest = first[1 .. $].join(" ");
    string pad = replicate(" ", indent);
    string[] lines = [head];
    foreach (ln; wrapText(rest, width - indent))
        lines ~= pad ~ ln;
    return lines;
}

/// Leading space count of a plain line.
private size_t leadingSpaces(string s) {
    size_t n = 0;
    while (n < s.length && s[n] == ' ') n++;
    return n;
}

/// Wrap body text. Lines that start a command (the program name, `$ `, or a
/// leading indent) keep their indent and continue with a hanging indent so long
/// usage lines never run past the right edge or lose their shape.
public string[] wrapBody(string text, size_t width, string programName) {
    string[] outLines;
    foreach (src; text.split("\n")) {
        size_t lead = leadingSpaces(src);
        string trimmed = src[lead .. $];
        bool isCommand = (programName.length && (trimmed == programName
                || trimmed.startsWith(programName ~ " ")))
            || trimmed.startsWith("$ ");
        size_t hang = lead + (isCommand ? 4 : 0);
        outLines ~= wrapHanging(src, width, hang);
    }
    return outLines.length ? outLines : [""];
}

/// True when `docs` is only the repository address (the repo URL itself, its
/// README anchor, or a file inside the repo). Such a link is the Repo line again.
public bool docsRepeatsRepo(string docs, string repo) {
    import std.string : strip;
    string norm(string u) {
        u = u.strip.toLower;
        foreach (p; ["https://", "http://"]) if (u.startsWith(p)) u = u[p.length .. $];
        if (u.startsWith("www.")) u = u[4 .. $];
        while (u.length && u[$ - 1] == '/') u = u[0 .. $ - 1];
        if (u.endsWith(".git")) u = u[0 .. $ - 4];
        return u;
    }
    if (!docs.length) return false;
    auto d = norm(docs);
    if (repo.length) {
        auto h = norm(repo);
        if (d == h || d.startsWith(h ~ "#") || d.startsWith(h ~ "/blob/")
            || d.startsWith(h ~ "/tree/") || d.startsWith(h ~ "/wiki"))
            return true;
    }
    // A bare github.com/org/repo address (with or without a README anchor) is a repo, not docs.
    auto parts = d.split("#")[0].split("/");
    if (parts.length == 3 && (parts[0] == "github.com" || parts[0] == "gitlab.com" || parts[0] == "codeberg.org"))
        return true;
    return false;
}

/// Two-column list row: `  name   summary`, summary wrapped under its own column.
private string[] twoColumnRows(string nameStyled, string summary, int nameCol, int contentWidth) {
    string[] rows;
    int lead = 2;
    int sumCol = lead + nameCol + 2;
    int sumW = contentWidth - sumCol;
    string first = replicate(" ", lead) ~ nameStyled;
    int nameW = displayWidth(nameStyled);
    if (!summary.length || sumW < 16) {
        rows ~= first;
        if (summary.length)
            foreach (ln; wrapText(summary, contentWidth - lead - 4))
                rows ~= replicate(" ", lead + 4) ~ "<color=dim>" ~ ln ~ "</>";
        return rows;
    }
    auto sumLines = wrapText(summary, sumW);
    size_t i = 0;
    if (nameW <= nameCol) {
        rows ~= first ~ replicate(" ", sumCol - lead - nameW) ~ "<color=dim>" ~ sumLines[0] ~ "</>";
        i = 1;
    } else {
        rows ~= first;
    }
    foreach (ln; sumLines[i .. $])
        rows ~= replicate(" ", sumCol) ~ "<color=dim>" ~ ln ~ "</>";
    return rows;
}

private int nameColumnWidth(int[] widths, int contentWidth) {
    int m = 0;
    foreach (w; widths) if (w > m) m = w;
    int cap = contentWidth / 3;
    if (cap < 12) cap = 12;
    if (m > cap) m = cap;
    if (m < 8) m = 8;
    return m;
}

/// Terminal columns for styled text (style tags ignored; each code point = 1 col).
/// Box-drawing is one column; do not use `.length` (UTF-8 byte length) for layout.
public int displayWidth(string styled) {
    int n = 0;
    foreach (dchar c; stripStyles(styled))
        n += isWideCodePoint(c) ? 2 : 1;
    return n;
}

/// Emoji and East Asian wide characters take two terminal columns.
private bool isWideCodePoint(dchar c) {
    return (c >= 0x1F300 && c <= 0x1FAFF)
        || (c >= 0x1100 && c <= 0x115F)
        || (c >= 0x2E80 && c <= 0xA4CF)
        || (c >= 0xAC00 && c <= 0xD7A3)
        || (c >= 0xF900 && c <= 0xFAFF)
        || (c >= 0xFE30 && c <= 0xFE4F)
        || (c >= 0xFF00 && c <= 0xFF60)
        || (c >= 0xFFE0 && c <= 0xFFE6)
        || (c >= 0x20000 && c <= 0x3FFFD);
}

/// Full-width top/bottom edge: `┌──── title ────┐` totaling `boxWidth` columns.
private string framedEdge(string leftCorner, string rightCorner, string title, int boxWidth,
    BoxChars bx, bool enableColor)
{
    int inner = boxWidth - 2; // between corners
    int titleW = displayWidth(title);
    if (titleW > inner - 2)
        titleW = inner - 2;
    int left = (inner - titleW) / 2;
    if (left < 1) left = 1;
    int right = inner - titleW - left;
    if (right < 1) {
        right = 1;
        left = inner - titleW - right;
        if (left < 1) left = 1;
    }
    string line = leftCorner ~ replicate(bx.h, left) ~ title ~ replicate(bx.h, right) ~ rightCorner;
    return parseColors("<color=dim>" ~ line ~ "</>\n", enableColor);
}

/// Section divider: `├─ Label ────┤` totaling `contentWidth + 4` (= boxWidth) columns.
/// `label` should include surrounding spaces, e.g. `" Content "`.
private string framedDivider(string label, int contentWidth, BoxChars bx, bool enableColor) {
    // lj(1) + h(1) + label + dashes + rj(1) == contentWidth + 4
    int labelW = displayWidth(label);
    int dashes = contentWidth + 1 - labelW;
    if (dashes < 2) dashes = 2;
    string line = bx.lj ~ bx.h ~ label ~ replicate(bx.h, dashes) ~ bx.rj;
    return parseColors("<color=dim>" ~ line ~ "</>\n", enableColor);
}

/// Content row: dim pipes, undimmed body. Total width `contentWidth + 4`.
private string framedRow(string inner, int contentWidth, BoxChars bx, bool enableColor) {
    int pad = contentWidth - displayWidth(inner);
    if (pad < 0) pad = 0;
    return parseColors(
        "<color=dim>" ~ bx.v ~ "</> " ~ inner ~ replicate(" ", pad)
            ~ " <color=dim>" ~ bx.v ~ "</>\n",
        enableColor);
}

// Render a Section as a zoned box (Unicode when console is UTF-8; ASCII otherwise)
public string renderSectionBox(Command cmd, Section sec, string[] path, string localeCode, bool enableColor = true) {
    prepareConsoleOutput();
    auto bx = boxChars();

    int termWidth, termHeight;
    getTerminalSize(termWidth, termHeight);

    // Clamp visual box width for premium layout
    int boxWidth = termWidth - 4;
    if (boxWidth < 50) boxWidth = 50;
    if (boxWidth > 80) boxWidth = 80;

    int contentWidth = boxWidth - 4; // between "│ " and " │"

    string title = cmd.name;
    if (path.length > 0) {
        title ~= " > " ~ path.join(" > ");
    }
    title = " " ~ title ~ " ";

    string summary = sec.summary;
    string lowerLoc = localeCode.toLower();
    if (path.length == 0) {
        if (auto pLoc = lowerLoc in cmd.locales) {
            if (pLoc.summary.length > 0) summary = pLoc.summary;
        }
    }

    auto sb = appender!string();
    sb.put(framedEdge(bx.tl, bx.tr, title, boxWidth, bx, enableColor));

    // Project metadata near the top (docs / repo / issues)
    if (path.length == 0) {
        string[] metaLines;
        if (cmd.title.length && cmd.title != cmd.name)
            metaLines ~= "App: " ~ cmd.title ~ "  (" ~ cmd.name ~ ")";
        if (cmd.appVersion.length)
            metaLines ~= "Version: " ~ cmd.appVersion;
        if (cmd.docsUrl.length && !docsRepeatsRepo(cmd.docsUrl, cmd.homepage))
            metaLines ~= "Docs: " ~ cmd.docsUrl;
        if (cmd.homepage.length) metaLines ~= "Repo: " ~ cmd.homepage;
        if (cmd.issuesUrl.length) metaLines ~= "Issues: " ~ cmd.issuesUrl;
        if (cmd.issuesAiUrl.length) metaLines ~= "Report UI: " ~ cmd.issuesAiUrl;
        if (metaLines.length) {
            foreach (ml; metaLines) {
                foreach (line; wrapText(ml, contentWidth))
                    sb.put(framedRow("<color=cyan>" ~ line ~ "</>", contentWidth, bx, enableColor));
            }
            sb.put(framedRow("", contentWidth, bx, enableColor));
        }
    }

    bool renderedRootDescription = false;
    if (summary.length > 0) {
        foreach (line; wrapText(summary, contentWidth))
            sb.put(framedRow(line, contentWidth, bx, enableColor));
    }

    if (path.length == 0) {
        string desc = cmd.description;
        if (auto pLoc = lowerLoc in cmd.locales) {
            if (pLoc.description.length > 0) desc = pLoc.description;
        }
        if (desc.length > 0) {
            if (summary.length > 0)
                sb.put(framedRow("", contentWidth, bx, enableColor));
            foreach (line; wrapText(desc, contentWidth))
                sb.put(framedRow(line, contentWidth, bx, enableColor));
            renderedRootDescription = true;
        }
    }

    bool hasLead = summary.length > 0 || renderedRootDescription;
    bool showContent = sec.content.length > 0 && !(renderedRootDescription && sec.content == cmd.description);
    bool anyZone = showContent || sec.examples.length > 0 || sec.subsections.length > 0 || sec.options.length > 0;
    // One blank row between the page's lead text and the first labeled section.
    if (hasLead && anyZone)
        sb.put(framedRow("", contentWidth, bx, enableColor));

    if (showContent) {
        sb.put(framedDivider(" Content ", contentWidth, bx, enableColor));
        foreach (line; wrapBody(sec.content, contentWidth, cmd.name))
            sb.put(framedRow(line, contentWidth, bx, enableColor));
    }

    if (sec.examples.length > 0) {
        sb.put(framedDivider(" Examples ", contentWidth, bx, enableColor));
        foreach (ex; sec.examples) {
            if (ex.title.length) {
                foreach (line; wrapText("  " ~ ex.title, contentWidth))
                    sb.put(framedRow(line, contentWidth, bx, enableColor));
            }
            if (ex.command.length) {
                auto prefix = ex.title.length ? "    " : "  ";
                foreach (line; wrapHanging(prefix ~ ex.command, contentWidth, prefix.length + 4))
                    sb.put(framedRow(line, contentWidth, bx, enableColor));
            }
        }
    }

    if (sec.subsections.length > 0) {
        // Children are topics (a directory of help), or the tool's commands.
        bool cmds = sec.listsCommands;
        string here = path.length ? path.join(" ") ~ " " : "";
        string placeholder = cmds ? "<command>" : "<topic>";
        sb.put(framedDivider(
            (cmds ? " Commands" : " Topics") ~ " (Run: '" ~ cmd.name ~ " help " ~ here ~ placeholder ~ "' to view) ",
            contentWidth, bx, enableColor));

        int[] nameWidths;
        foreach (sub; sec.subsections) nameWidths ~= displayWidth(sub.name);
        int nameCol = nameColumnWidth(nameWidths, contentWidth);

        foreach (sub; sec.subsections) {
            string nameStyled = "<color=green>" ~ sub.name ~ "</>";
            foreach (row; twoColumnRows(nameStyled, sub.summary, nameCol, contentWidth))
                sb.put(framedRow(row, contentWidth, bx, enableColor));

            if (sub.inlineExpand && sub.subsections.length > 0) {
                string[] kids;
                foreach (k; sub.subsections) kids ~= k.name;
                string indent = replicate(" ", 2 + nameCol + 2);
                int avail = contentWidth - displayWidth(indent);
                if (avail < 16) { indent = "    "; avail = contentWidth - 4; }
                foreach (part; wrapBracketedPipeList(kids, avail, avail))
                    sb.put(framedRow(indent ~ "<color=dim>" ~ part ~ "</>", contentWidth, bx, enableColor));
            }
        }
    }

    if (sec.options.length > 0) {
        string[] dominanceTiers = ["high", "medium", "low"];
        string[] tierHeaders = ["HIGH PRIORITY", "MEDIUM PRIORITY", "LOW PRIORITY/ADVANCED"];
        string[] tierColors = ["cyan", "dim", "dim"];

        foreach (tIdx, tier; dominanceTiers) {
            auto tierOpts = sec.options.filter!(o => o.dominance == tier).array;
            if (tierOpts.length == 0) continue;

            sb.put(framedDivider(
                " Option Group: " ~ tierHeaders[tIdx] ~ " ",
                contentWidth, bx, enableColor));

            int[] flagWidths;
            foreach (opt; tierOpts) flagWidths ~= displayWidth(displayFlags(opt.flags));
            int flagW = nameColumnWidth(flagWidths, contentWidth);
            foreach (opt; tierOpts) {
                string flagsStyled = "<color=" ~ tierColors[tIdx] ~ ">" ~ displayFlags(opt.flags) ~ "</>";
                foreach (row; twoColumnRows(flagsStyled, opt.description, flagW, contentWidth))
                    sb.put(framedRow(row, contentWidth, bx, enableColor));
            }
        }
    }

    sb.put(framedEdge(bx.bl, bx.br, "", boxWidth, bx, enableColor));

    return sb.data;
}

/// Plain footer lines under the box (no frame, no label). Grey text that
/// starts in the same column as the text inside the box.
public string[] helpFooterLines(Command cmd, string localeCode, bool unicode) {
    string[] lines;
    foreach (ln; footerLinesProtected(cmd, localeCode, unicode))
        lines ~= ln.replace(footerGlue, " ");
    return lines;
}

/// Joins the words of an inline command so wrapping treats it as one unit.
private enum footerGlue = "\u00A0";

private string unbreakable(string commandText) {
    return commandText.replace(" ", footerGlue);
}

private string[] footerLinesProtected(Command cmd, string localeCode, bool unicode) {
    string globe = unicode ? "\U0001F310 " : "";
    return [
        globe ~ "Locale: " ~ localeCode,
        "Type " ~ unbreakable(cmd.name ~ " -help/interact") ~ " for interactive help.",
        "A file named 'help' may be passed to " ~ cmd.name ~ " by typing "
            ~ unbreakable(cmd.name ~ " ./help"),
    ];
}

/// Wrap footer lines to `width` columns. An inline command is never split
/// across lines: the line breaks before it instead.
public string[] wrapFooterLines(Command cmd, string localeCode, bool unicode, size_t width) {
    string[] outLines;
    foreach (ml; footerLinesProtected(cmd, localeCode, unicode))
        foreach (line; wrapText(ml, width))
            outLines ~= line.replace(footerGlue, " ");
    return outLines;
}

/// Footer text for the static view, wrapped to the box's text width.
public string renderHelpFooter(Command cmd, string localeCode, bool enableColor = true) {
    int termWidth, termHeight;
    getTerminalSize(termWidth, termHeight);
    int boxWidth = termWidth - 4;
    if (boxWidth < 50) boxWidth = 50;
    if (boxWidth > 80) boxWidth = 80;
    int contentWidth = boxWidth - 4;

    auto sb = appender!string();
    foreach (line; wrapFooterLines(cmd, localeCode, useUnicodeBoxes(), contentWidth))
        sb.put(parseColors("  <color=dim>" ~ line ~ "</>\n", enableColor));
    return sb.data;
}

unittest {
    // Footer wrapping keeps each inline command on one line, at the 80-column
    // text width (72) and at the narrowest box (46), and at widths in between.
    auto cmd = new Command();
    cmd.name = "libtoolbox";
    foreach (width; [72, 46, 40, 34, 30, 60, 55, 50]) {
        auto lines = wrapFooterLines(cmd, "en", true, width);
        string joined = lines.join("\n");
        assert(lines.canFind!(l => l.canFind("libtoolbox ./help")), joined);
        assert(lines.canFind!(l => l.canFind("libtoolbox -help/interact")), joined);
        foreach (l; lines) {
            assert(displayWidth(l) <= width, joined);
            assert(!l.endsWith(" libtoolbox") && l != "libtoolbox", joined);
            assert(!l.startsWith("./help") && !l.startsWith("-help/interact"), joined);
        }
    }
    // At 72 columns the escape sentence breaks before the command.
    auto at72 = wrapFooterLines(cmd, "en", true, 72);
    assert(at72.canFind("libtoolbox ./help"), at72.join("\n"));
}

unittest {
    auto cmd = new Command();
    cmd.name = "rundock";
    cmd.title = "Rundock";
    cmd.summary = "A dock for developers to run, manage, and monitor local instances of software.";
    cmd.description = "Rundock keeps one list of everything you run on this machine for review.";

    auto startSec = new Section();
    startSec.name = "examples";
    startSec.summary = "Commands to try first";

    auto cmdsSec = new Section();
    cmdsSec.name = "commands";
    cmdsSec.summary = "What each command does";
    cmdsSec.inlineExpand = true;
    foreach (name; ["ensure", "serve", "folder", "app", "run", "restart",
                    "subscribers", "push", "cards", "engine", "mcp", "version"]) {
        auto sub = new Section();
        sub.name = name;
        sub.summary = name ~ " summary";
        cmdsSec.subsections ~= sub;
    }
    cmd.sections = [startSec, cmdsSec];

    auto rootSec = new Section();
    rootSec.name = cmd.name;
    rootSec.summary = cmd.summary;
    rootSec.content = cmd.description;
    rootSec.subsections = cmd.sections;

    string box = renderSectionBox(cmd, rootSec, [], "en", false);

    // No duplicate Content section on root when rootSec.content == cmd.description.
    assert(!box.canFind(" Content "));
    assert(box.count(cmd.description) == 1);

    // Every rendered line has exact box width (no horizontal overflow on inline subsections).
    auto lines = box.split("\n");
    int expectedW = -1;
    foreach (ln; lines) {
        if (!ln.length) continue;
        int w = displayWidth(ln);
        if (expectedW < 0)
            expectedW = w;
        else
            assert(w == expectedW, "Line width mismatch: " ~ ln);
    }
    assert(expectedW >= 50 && expectedW <= 80);
    assert(box.canFind("[ensure|serve|"));
    assert(box.canFind("version]"));
    assert(!box.canFind("'?'"));

    // Children of the root are topics; the boxed Info zone and the key-value escape line are gone.
    assert(box.canFind(" Topics (Run: 'rundock help <topic>' to view) "), box);
    assert(!box.canFind(" Sections "), box);
    assert(!box.canFind(" Info "), box);
    assert(!box.canFind("Escape:"), box);
    assert(!box.canFind("Locale:"), box);

    // A blank row separates the description from the first labeled section.
    ptrdiff_t descRow = -1, topicsRow = -1;
    foreach (i, ln; lines) {
        if (ln.canFind("for review.")) descRow = cast(ptrdiff_t) i;
        if (ln.canFind(" Topics ")) topicsRow = cast(ptrdiff_t) i;
    }
    assert(descRow >= 0 && topicsRow == descRow + 2, box);
    assert(stripStyles(lines[descRow + 1]).strip("│ ").length == 0, box);

    // The commands topic labels its children Commands, with a path-aware hint.
    string cbox = renderSectionBox(cmd, cmdsSec, ["commands"], "en", false);
    assert(cbox.canFind(" Commands (Run: 'rundock help commands <command>' to view) "), cbox);
    assert(!cbox.canFind(" Topics "), cbox);

    // The host's version shows near the top of the root page.
    cmd.appVersion = "1.2.3";
    assert(renderSectionBox(cmd, rootSec, [], "en", false).canFind("Version: 1.2.3"));

    // Footer: unboxed, natural prose, named for the consuming program.
    auto foot = helpFooterLines(cmd, "en", true);
    assert(foot[0] == "\U0001F310 Locale: en");
    assert(foot.canFind("A file named 'help' may be passed to rundock by typing rundock ./help"));
    assert(helpFooterLines(cmd, "de", false)[0] == "Locale: de");
    auto rendered = renderHelpFooter(cmd, "en", false);
    assert(!rendered.canFind("│") && !rendered.canFind("Info"), rendered);
    foreach (ln; rendered.split("\n"))
        if (ln.length) assert(ln.startsWith("  ") && !ln.startsWith("   "), rendered);
}

unittest {
    // Emoji and wide characters take two columns.
    assert(displayWidth("\U0001F310 en") == 5);
    assert(displayWidth("ab") == 2);
}

unittest {
    // Long section summaries wrap in their own column; nothing is cut with "...".
    auto cmd = new Command();
    cmd.name = "tool";
    auto rootSec = new Section();
    rootSec.name = "tool";
    auto a = new Section(); a.name = "examples"; a.summary = "The commands to try first";
    auto b = new Section(); b.name = "compatibility";
    b.summary = "Shells where a spelling does not reach the program, and what to type instead";
    rootSec.subsections = [a, b];
    cmd.sections = rootSec.subsections;
    string box = renderSectionBox(cmd, rootSec, [], "en", false);
    assert(!box.canFind("..."), box);
    assert(box.canFind("what to type instead"), box);
    // Summaries start in the same column.
    auto lines = box.split("\n");
    ptrdiff_t colA = -1, colB = -1;
    foreach (ln; lines) {
        auto plain = stripStyles(ln);
        if (plain.canFind("The commands")) colA = plain.indexOf("The commands");
        if (plain.canFind("Shells where")) colB = plain.indexOf("Shells where");
    }
    assert(colA > 0 && colA == colB, box);
}

unittest {
    // A long usage line wraps with a hanging indent inside the box.
    auto cmd = new Command();
    cmd.name = "rundock";
    auto sec = new Section();
    sec.name = "ensure";
    sec.content = "rundock ensure [--project P] [--variant V] [--name N] [--branch B | --worktree PATH] [--create-branch] [--port auto|N] [--icon PATH] --as harness:chatId [-json] [-- <command>]";
    string box = renderSectionBox(cmd, sec, ["ensure"], "en", false);
    auto lines = box.split("\n");
    int w = -1; int cont = 0;
    foreach (ln; lines) {
        if (!ln.length) continue;
        if (w < 0) w = displayWidth(ln); else assert(displayWidth(ln) == w, ln);
        auto plain = stripStyles(ln);
        if (plain.canFind("     --as harness")) cont++;
    }
    assert(cont >= 1, box);
}

unittest {
    assert(docsRepeatsRepo("https://github.com/FreeCLI/plush/blob/main/docs/LANG.adoc", "https://github.com/FreeCLI/plush"));
    assert(docsRepeatsRepo("https://github.com/dlang-supplemental/dubx#readme", "https://github.com/dlang-supplemental/dubx"));
    assert(docsRepeatsRepo("https://github.com/dlang-supplemental/dubx", ""));
    assert(!docsRepeatsRepo("https://docs.freecli.org/plush/", "https://github.com/FreeCLI/plush"));
    assert(!docsRepeatsRepo("https://freecli.github.io/prohelp/shell-help.html", "https://github.com/FreeCLI/prohelp"));
}

unittest {
    import std.process : environment;

    auto savedMode = environment.get("PROHELP_COLOR_MODE", "");
    auto savedTheme = environment.get("PROHELP_THEME", "");
    scope (exit) {
        if (savedMode.length) environment["PROHELP_COLOR_MODE"] = savedMode; else environment.remove("PROHELP_COLOR_MODE");
        if (savedTheme.length) environment["PROHELP_THEME"] = savedTheme; else environment.remove("PROHELP_THEME");
    }

    environment["PROHELP_THEME"] = "dark";
    environment["PROHELP_COLOR_MODE"] = "truecolor";
    assert(parseColors("<bg=#0D1119>hi</>", true) == "\033[48;2;13;17;25mhi\033[0m");
    assert(parseColors("<bg=red>hi</>", true) == "hi\033[0m");

    environment["PROHELP_COLOR_MODE"] = "256";
    auto s256 = parseColors("<bg=#0D1119>hi</>", true);
    assert(s256.startsWith("\033[48;5;") && s256.canFind("mhi\033[0m"), s256);

    environment["PROHELP_COLOR_MODE"] = "16";
    assert(parseColors("<bg=#0D1119>hi</>", true) == "hi\033[0m");
    assert(stripStyles("<bg=#0D1119>hi</>") == "hi");
}
