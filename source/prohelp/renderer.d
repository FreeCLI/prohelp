module prohelp.renderer;

import std.stdio;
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

/// Terminal columns for styled text (style tags ignored; each code point = 1 col).
/// Box-drawing is one column; do not use `.length` (UTF-8 byte length) for layout.
public int displayWidth(string styled) {
    int n = 0;
    foreach (dchar c; stripStyles(styled))
        n++;
    return n;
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
        if (cmd.docsUrl.length) metaLines ~= "Docs: " ~ cmd.docsUrl;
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

    if (sec.content.length > 0 && !(renderedRootDescription && sec.content == cmd.description)) {
        sb.put(framedDivider(" Content ", contentWidth, bx, enableColor));
        foreach (line; wrapText(sec.content, contentWidth))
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
                foreach (line; wrapText(prefix ~ ex.command, contentWidth))
                    sb.put(framedRow(line, contentWidth, bx, enableColor));
            }
        }
    }

    if (sec.subsections.length > 0) {
        sb.put(framedDivider(
            " Sections (Run: '" ~ cmd.name ~ " help <section>' to view) ",
            contentWidth, bx, enableColor));

        foreach (sub; sec.subsections) {
            string head = "  <color=green>" ~ sub.name ~ "</>";

            if (sub.inlineExpand && sub.subsections.length > 0) {
                string[] kids;
                foreach (k; sub.subsections) kids ~= k.name;
                string singleLine = head ~ " <color=dim>[" ~ kids.join("|") ~ "]</>";
                if (displayWidth(singleLine) <= contentWidth) {
                    int pad = contentWidth - displayWidth(singleLine);
                    if (pad > 32 && sub.summary.length) {
                        string sum = truncateDisplay(sub.summary, 28);
                        singleLine ~= replicate(" ", pad - displayWidth(sum) - 2) ~ "<color=dim>" ~ sum ~ "</>";
                    }
                    sb.put(framedRow(singleLine, contentWidth, bx, enableColor));
                } else {
                    string firstPrefix = head ~ " ";
                    int firstAvail = contentWidth - displayWidth(firstPrefix);
                    string contIndent = "    ";
                    int contAvail = contentWidth - displayWidth(contIndent);
                    if (firstAvail < 10) firstAvail = 10;
                    if (contAvail < 10) contAvail = 10;

                    auto wrappedParts = wrapBracketedPipeList(kids, firstAvail, contAvail);
                    foreach (idx, part; wrappedParts) {
                        string row = (idx == 0 ? firstPrefix : contIndent) ~ "<color=dim>" ~ part ~ "</>";
                        sb.put(framedRow(row, contentWidth, bx, enableColor));
                    }
                }
            } else {
                string line = head;
                int pad = contentWidth - displayWidth(line);
                if (pad > 32 && sub.summary.length) {
                    string sum = truncateDisplay(sub.summary, 28);
                    line ~= replicate(" ", pad - displayWidth(sum) - 2) ~ "<color=dim>" ~ sum ~ "</>";
                }
                sb.put(framedRow(line, contentWidth, bx, enableColor));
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

            foreach (opt; tierOpts) {
                string flagCol = tierColors[tIdx];
                string flagsStr = opt.flags.join(", ");
                string line = "  <color=" ~ flagCol ~ ">" ~ flagsStr ~ "</>";
                int pad = contentWidth - displayWidth(line);
                if (pad > 25) {
                    string desc = truncateDisplay(opt.description, 30);
                    line ~= replicate(" ", pad - displayWidth(desc) - 2) ~ "<color=dim>" ~ desc ~ "</>";
                }
                sb.put(framedRow(line, contentWidth, bx, enableColor));
            }
        }
    }

    sb.put(framedDivider(" Info ", contentWidth, bx, enableColor));
    sb.put(framedRow(
        "  Locale: " ~ localeCode ~ "   |   (-help/interact for interactive help)",
        contentWidth, bx, enableColor));
    sb.put(framedRow(
        "  Escape: Filename 'help' can be passed as './help'",
        contentWidth, bx, enableColor));
    sb.put(framedEdge(bx.bl, bx.br, "", boxWidth, bx, enableColor));

    return sb.data;
}

unittest {
    auto cmd = new Command();
    cmd.name = "rundock";
    cmd.title = "Rundock";
    cmd.summary = "A dock for developers to run, manage, and monitor local instances of software.";
    cmd.description = "Rundock keeps one list of everything you run on this machine for review.";

    auto startSec = new Section();
    startSec.name = "start";
    startSec.summary = "The commands to try first";

    auto cmdsSec = new Section();
    cmdsSec.name = "commands";
    cmdsSec.summary = "Subcommands";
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
}
