module prohelp.blocks;

/**
 * Minimalist unboxed "Help blocks" layout + Constrained Color Meaning System
 * + Intro-first Bare-run Welcome Screen.
 *
 * Palette discipline (5-Tier Neutral Priority Ladder + Low-Saturation Analogous Actions):
 *   - Structure uses five white/grey priority tiers (L1 Peak Title, L2 Soft
 *     White Headings & Prose, L3 Cool Silver Operands & Primary Cues, L4 Mid
 *     Slate Row Descriptions & Secondary Hints, L5 Quiet Grey Metadata Keys,
 *     Version Suffixes, Backticks & Footer Chrome).
 *   - Related interactive classes use low-saturation analogous hues:
 *     muted sage green commands -> muted teal flags -> muted slate-teal links.
 *   - Single-glyph status marks (`✓`/`✗`) ONLY use muted moss green / terracotta rose.
 *   - Yellow/amber, orange, vivid blue, purple/magenta, and green/red prose remain free for apps.
 *   - Emits 24-bit TrueColor Dark/Light palettes (detected via PROHELP_THEME / COLORFGBG)
 *     with a clean 16-color ANSI fallback (PROHELP_COLOR_MODE=16).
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

import prohelp.compatibility;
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

// ---- Color Meaning System (5-Tier Neutral Ladder + Low-Sat Green / Teal / Slate-Teal) ----

private enum sgrReset = "\033[0m";

enum ColorDepth {
    none,
    ansi16,
    ansi256,
    truecolor
}

enum HelpTheme {
    dark,
    light
}

struct HelpPalette {
    bool enabled;
    string bg;           // Optional imposed output surface background (empty in ANSI-16 user-palette mode)
    string title;        // L1 Peak neutral bold: app title / command header
    string sectionLabel; // L2 Primary neutral bold: section headings (`Links:`, `Usage:`)
    string prose;        // L2 Primary neutral: body prose, tagline summary, `About:` values
    string operand;      // L3 Cool silver: `<arg>`, `[path]`, `NAME`, primary cues, missing-help body
    string secondary;    // L4 Mid slate grey: row descriptions, secondary hints, conformance prose
    string muted;        // L5 Quiet grey: metadata keys, version suffixes, dashes, backticks, footer chrome
    string command;      // Muted sage green bold: commands, verbs, inline commands
    string flag;         // Muted teal: `--opt`, `-h`, `[--flag]`
    string link;         // Muted slate-teal underline: URLs
    string statusOk;     // Muted moss green: single-glyph `✓` only
    string statusErr;    // Muted terracotta rose: single-glyph `✗` only
}

/// Detect dark vs light terminal theme for TrueColor contrast tuning.
HelpTheme detectHelpTheme() {
    auto explicit = environment.get("PROHELP_THEME", "").strip().toLower();
    if (explicit == "light")
        return HelpTheme.light;
    if (explicit == "dark")
        return HelpTheme.dark;
    auto fgbg = environment.get("COLORFGBG", "").strip();
    if (fgbg.length) {
        auto parts = fgbg.split(";");
        foreach_reverse (part; parts) {
            auto s = part.strip();
            if (!s.length) continue;
            try {
                int bg = s.to!int;
                if (bg == 7 || (bg >= 9 && bg <= 15))
                    return HelpTheme.light;
                if ((bg >= 0 && bg <= 6) || bg == 8)
                    return HelpTheme.dark;
            } catch (Exception) {
            }
            break;
        }
    }
    return HelpTheme.dark;
}

ColorDepth detectEnabledColorDepth() {
    auto mode = environment.get("PROHELP_COLOR_MODE", "").strip().toLower();
    if (!mode.length)
        mode = environment.get("PLUSH_COLOR_MODE", "").strip().toLower();
    if (mode == "16" || mode == "ansi" || mode == "ansi16" || mode == "user16")
        return ColorDepth.ansi16;
    if (mode == "256" || mode == "ansi256" || mode == "8bit")
        return ColorDepth.ansi256;
    if (mode == "truecolor" || mode == "24bit" || mode == "24" || mode == "rgb" || mode == "themed")
        return ColorDepth.truecolor;

    auto ct = environment.get("COLORTERM", "").toLower();
    if (ct.canFind("truecolor") || ct.canFind("24bit"))
        return ColorDepth.truecolor;

    auto term = environment.get("TERM", "").toLower();
    if (term.length) {
        foreach (tok; ["direct", "truecolor", "kitty", "alacritty", "ghostty", "wezterm"]) {
            if (term.canFind(tok))
                return ColorDepth.truecolor;
        }
        if (term.canFind("256color") || term.canFind("256"))
            return ColorDepth.ansi256;
        foreach (tok; ["16color", "vt100", "vt220", "linux", "ansi", "xterm", "screen", "tmux", "rxvt"]) {
            if (term == tok || term.startsWith(tok ~ "-"))
                return ColorDepth.ansi16;
        }
    }

    foreach (v; [
        "WT_SESSION", "KITTY_WINDOW_ID", "WEZTERM_EXECUTABLE",
        "GHOSTTY_RESOURCES_DIR", "ALACRITTY_SOCKET", "KONSOLE_VERSION", "VTE_VERSION"
    ]) {
        if (environment.get(v, "").length > 0)
            return ColorDepth.truecolor;
    }

    auto tp = environment.get("TERM_PROGRAM", "");
    foreach (known; ["vscode", "WezTerm", "iTerm.app", "ghostty", "Alacritty", "Hyper", "rio", "Tabby", "WarpTerminal", "mintty"]) {
        if (tp == known)
            return ColorDepth.truecolor;
    }

    version (Windows) {
        return ColorDepth.truecolor;
    } else {
        return ColorDepth.ansi16;
    }
}

ColorDepth detectColorDepth(bool isTTY) {
    if (!shouldUseColor(isTTY))
        return ColorDepth.none;
    return detectEnabledColorDepth();
}

/// Parse a `#RRGGBB` hex color into RGB bytes.
bool parseHexRgb(string hex, out ubyte r, out ubyte g, out ubyte b) @safe pure {
    if (hex.length != 7 || hex[0] != '#')
        return false;
    try {
        int ri = to!int(hex[1 .. 3], 16);
        int gi = to!int(hex[3 .. 5], 16);
        int bi = to!int(hex[5 .. 7], 16);
        if (ri < 0 || ri > 255 || gi < 0 || gi > 255 || bi < 0 || bi > 255)
            return false;
        r = cast(ubyte) ri;
        g = cast(ubyte) gi;
        b = cast(ubyte) bi;
        return true;
    } catch (Exception) {
        return false;
    }
}

private ubyte clampByte(int v, int lo, int hi) @safe pure nothrow {
    if (v < lo) return cast(ubyte) lo;
    if (v > hi) return cast(ubyte) hi;
    return cast(ubyte) v;
}

/// Adapt dark tool surface hexes to subtle pastel tints on light themes (and vice versa).
void adaptBgRgbForTheme(ref ubyte r, ref ubyte g, ref ubyte b, HelpTheme theme) @safe pure nothrow {
    int luma = (299 * r + 587 * g + 114 * b) / 1000;
    if (theme == HelpTheme.light && luma < 128) {
        int avg = (cast(int) r + cast(int) g + cast(int) b) / 3;
        int dr = cast(int) r - avg;
        int dg = cast(int) g - avg;
        int db = cast(int) b - avg;
        r = clampByte(246 + dr, 232, 253);
        g = clampByte(246 + dg, 232, 253);
        b = clampByte(246 + db, 232, 253);
    } else if (theme == HelpTheme.dark && luma >= 128) {
        int avg = (cast(int) r + cast(int) g + cast(int) b) / 3;
        int dr = cast(int) r - avg;
        int dg = cast(int) g - avg;
        int db = cast(int) b - avg;
        r = clampByte(16 + dr, 8, 28);
        g = clampByte(16 + dg, 8, 28);
        b = clampByte(16 + db, 8, 28);
    }
}

/// Quantize RGB strictly to xterm extended 256-color indices (16..255).
/// Never returns base ANSI 16 indices (0..15).
ubyte rgbToAnsi256Extended(ubyte r, ubyte g, ubyte b) @safe pure nothrow {
    static immutable int[6] cubeLevels = [0, 95, 135, 175, 215, 255];

    int nearestCubeIdx(int v) {
        int best = 0;
        int bestDist = int.max;
        foreach (i, lvl; cubeLevels) {
            int d = v - lvl;
            int dist = d * d;
            if (dist < bestDist) {
                bestDist = dist;
                best = cast(int) i;
            }
        }
        return best;
    }

    int ri = nearestCubeIdx(r);
    int gi = nearestCubeIdx(g);
    int bi = nearestCubeIdx(b);
    int cr = cubeLevels[ri];
    int cg = cubeLevels[gi];
    int cb = cubeLevels[bi];
    int cubeDist = (r - cr) * (r - cr) + (g - cg) * (g - cg) + (b - cb) * (b - cb);
    ubyte cubeIdx = cast(ubyte)(16 + 36 * ri + 6 * gi + bi);

    int avg = (cast(int) r + cast(int) g + cast(int) b) / 3;
    int grayStep = (avg - 8 + 5) / 10;
    if (grayStep < 0) grayStep = 0;
    if (grayStep > 23) grayStep = 23;
    int gv = 8 + grayStep * 10;
    int grayDist = (r - gv) * (r - gv) + (g - gv) * (g - gv) + (b - gv) * (b - gv);
    ubyte grayIdx = cast(ubyte)(232 + grayStep);

    ubyte chosen = (grayDist <= cubeDist) ? grayIdx : cubeIdx;
    // Avoid pure-black cube index 16 when input is visibly tinted/non-black.
    if (chosen == 16 && (cast(int) r + cast(int) g + cast(int) b) > 12)
        chosen = (cast(int) r + cast(int) g + cast(int) b) >= 42 ? 233 : 232;
    return chosen < 16 ? 16 : chosen;
}

/// True when `hex` matches one of the 16 classic ANSI base colors (never used for surfaces).
bool isBase16HexColor(string hex) @safe pure nothrow {
    if (hex.length != 7 || hex[0] != '#')
        return false;
    static immutable string[16] base16 = [
        "#000000", "#800000", "#008000", "#808000",
        "#000080", "#800080", "#008080", "#C0C0C0",
        "#808080", "#FF0000", "#00FF00", "#FFFF00",
        "#0000FF", "#FF00FF", "#00FFFF", "#FFFFFF"
    ];
    char[7] up;
    up[0] = '#';
    foreach (i; 1 .. 7) {
        char c = hex[i];
        up[i] = (c >= 'a' && c <= 'f') ? cast(char)(c - 'a' + 'A') : c;
    }
    foreach (b; base16)
        if (up[] == b)
            return true;
    return false;
}

/// Build an SGR background escape for `#RRGGBB` when color depth is >16 colors.
/// Returns `""` for `none`, `ansi16`, invalid hex, or classic base-16 hex colors.
string bgSgrForHex(string hex, ColorDepth depth, HelpTheme theme = HelpTheme.dark) @safe pure {
    if (depth != ColorDepth.ansi256 && depth != ColorDepth.truecolor)
        return "";
    if (isBase16HexColor(hex))
        return "";
    ubyte r, g, b;
    if (!parseHexRgb(hex, r, g, b))
        return "";
    adaptBgRgbForTheme(r, g, b, theme);
    if (depth == ColorDepth.ansi256)
        return "\033[48;5;" ~ rgbToAnsi256Extended(r, g, b).to!string ~ "m";
    return "\033[48;2;" ~ r.to!string ~ ";" ~ g.to!string ~ ";" ~ b.to!string ~ "m";
}

/// Build an SGR foreground escape for RGB tuned to `depth` (`truecolor` or `ansi256`).
string fgSgrForRgb(ubyte r, ubyte g, ubyte b, ColorDepth depth, bool bold = false, bool underline = false) @safe pure {
    if (depth == ColorDepth.none)
        return "";
    string prefix = "\033[";
    if (bold) prefix ~= "1;";
    if (underline) prefix ~= "4;";
    if (depth == ColorDepth.ansi256)
        return prefix ~ "38;5;" ~ rgbToAnsi256Extended(r, g, b).to!string ~ "m";
    return prefix ~ "38;2;" ~ r.to!string ~ ";" ~ g.to!string ~ ";" ~ b.to!string ~ "m";
}

private HelpPalette ansi16Palette() {
    HelpPalette p;
    p.enabled      = true;
    p.bg           = ""; // Strictly respect the user's terminal background and 16-color palette
    p.title        = "\033[1m";
    p.sectionLabel = "\033[1m";
    p.prose        = "";
    p.operand      = "";
    p.secondary    = "\033[2m";
    p.muted        = "\033[2m";
    p.command      = "\033[1;32m";
    p.flag         = "\033[36m";
    p.link         = "\033[4;36m";
    p.statusOk     = "\033[32m";
    p.statusErr    = "\033[31m";
    return p;
}

private HelpPalette ansi256DarkPalette(string customBgHex = "") {
    HelpPalette p;
    enum depth = ColorDepth.ansi256;
    auto customBg  = customBgHex.length ? bgSgrForHex(customBgHex, depth, HelpTheme.dark) : "";
    p.enabled      = true;
    p.bg           = customBg.length ? customBg : bgSgrForHex("#0A0D12", depth, HelpTheme.dark);
    p.title        = fgSgrForRgb(242, 245, 248, depth, true);
    p.sectionLabel = fgSgrForRgb(214, 221, 229, depth, true);
    p.prose        = fgSgrForRgb(207, 214, 222, depth);
    p.operand      = fgSgrForRgb(174, 184, 197, depth);
    p.secondary    = fgSgrForRgb(140, 151, 167, depth);
    p.muted        = fgSgrForRgb(109, 121, 138, depth);
    p.command      = fgSgrForRgb(130, 191, 158, depth, true);
    p.flag         = fgSgrForRgb(112, 174, 178, depth);
    p.link         = fgSgrForRgb(118, 166, 189, depth, false, true);
    p.statusOk     = fgSgrForRgb(126, 184, 142, depth);
    p.statusErr    = fgSgrForRgb(196, 126, 124, depth);
    return p;
}

private HelpPalette ansi256LightPalette(string customBgHex = "") {
    HelpPalette p;
    enum depth = ColorDepth.ansi256;
    auto customBg  = customBgHex.length ? bgSgrForHex(customBgHex, depth, HelpTheme.light) : "";
    p.enabled      = true;
    p.bg           = customBg.length ? customBg : bgSgrForHex("#F8FAFC", depth, HelpTheme.light);
    p.title        = fgSgrForRgb(17, 22, 29, depth, true);
    p.sectionLabel = fgSgrForRgb(36, 43, 52, depth, true);
    p.prose        = fgSgrForRgb(45, 53, 63, depth);
    p.operand      = fgSgrForRgb(70, 80, 93, depth);
    p.secondary    = fgSgrForRgb(95, 107, 122, depth);
    p.muted        = fgSgrForRgb(115, 127, 142, depth);
    p.command      = fgSgrForRgb(45, 117, 82, depth, true);
    p.flag         = fgSgrForRgb(38, 108, 115, depth);
    p.link         = fgSgrForRgb(46, 98, 126, depth, false, true);
    p.statusOk     = fgSgrForRgb(52, 118, 72, depth);
    p.statusErr    = fgSgrForRgb(158, 66, 64, depth);
    return p;
}

private HelpPalette trueColorDarkPalette(string customBgHex = "") {
    HelpPalette p;
    auto customBg  = customBgHex.length ? bgSgrForHex(customBgHex, ColorDepth.truecolor, HelpTheme.dark) : "";
    p.enabled      = true;
    p.bg           = customBg.length ? customBg : "\033[48;2;10;13;18m"; // #0A0D12 quiet near-black surface
    p.title        = "\033[1;38;2;242;245;248m"; // #F2F5F8 L1 Peak White Bold
    p.sectionLabel = "\033[1;38;2;214;221;229m"; // #D6DDE5 L2 Soft White Bold
    p.prose        = "\033[38;2;207;214;222m";   // #CFD6DE L2 Soft White
    p.operand      = "\033[38;2;174;184;197m";   // #AEB8C5 L3 Cool Silver
    p.secondary    = "\033[38;2;140;151;167m";   // #8C97A7 L4 Mid Slate Grey
    p.muted        = "\033[38;2;109;121;138m";   // #6D798A L5 Quiet Deep Grey
    p.command      = "\033[1;38;2;130;191;158m"; // #82BF9E Muted Sage Green Bold
    p.flag         = "\033[38;2;112;174;178m";   // #70AEB2 Muted Teal
    p.link         = "\033[4;38;2;118;166;189m"; // #76A6BD Muted Slate-Teal Underline
    p.statusOk     = "\033[38;2;126;184;142m";   // #7EB88E Muted Moss Green (✓ only)
    p.statusErr    = "\033[38;2;196;126;124m";   // #C47E7C Muted Terracotta Rose (✗ only)
    return p;
}

private HelpPalette trueColorLightPalette(string customBgHex = "") {
    HelpPalette p;
    auto customBg  = customBgHex.length ? bgSgrForHex(customBgHex, ColorDepth.truecolor, HelpTheme.light) : "";
    p.enabled      = true;
    p.bg           = customBg.length ? customBg : "\033[48;2;248;250;252m"; // #F8FAFC quiet crisp surface
    p.title        = "\033[1;38;2;17;22;29m";    // #11161D L1 Peak Ink Bold
    p.sectionLabel = "\033[1;38;2;36;43;52m";    // #242B34 L2 Primary Ink Bold
    p.prose        = "\033[38;2;45;53;63m";      // #2D353F L2 Primary Ink
    p.operand      = "\033[38;2;70;80;93m";      // #46505D L3 Charcoal Silver
    p.secondary    = "\033[38;2;95;107;122m";    // #5F6B7A L4 Mid Slate Grey
    p.muted        = "\033[38;2;115;127;142m";   // #737F8E L5 Quiet Grey
    p.command      = "\033[1;38;2;45;117;82m";   // #2D7552 Muted Forest Sage Bold
    p.flag         = "\033[38;2;38;108;115m";    // #266C73 Muted Deep Teal
    p.link         = "\033[4;38;2;46;98;126m";   // #2E627E Muted Steel-Teal Underline
    p.statusOk     = "\033[38;2;52;118;72m";     // #347648 Muted Moss Green (✓ only)
    p.statusErr    = "\033[38;2;158;66;64m";     // #9E4240 Muted Terracotta Rose (✗ only)
    return p;
}

HelpPalette resolvePalette(bool color, string customBgHex = "") {
    if (!color)
        return HelpPalette.init;
    auto depth = detectEnabledColorDepth();
    if (depth == ColorDepth.ansi16)
        return ansi16Palette();
    auto theme = detectHelpTheme();
    if (depth == ColorDepth.ansi256)
        return theme == HelpTheme.light
            ? ansi256LightPalette(customBgHex)
            : ansi256DarkPalette(customBgHex);
    return theme == HelpTheme.light
        ? trueColorLightPalette(customBgHex)
        : trueColorDarkPalette(customBgHex);
}

/// Paint arbitrary stdout lines with an aesthetic background surface (only when >16-color mode is active).
string[] paintSurfaceLines(string[] lines, string bgHex, bool isTTY = isStdoutTTY()) {
    auto depth = detectColorDepth(isTTY);
    if (depth != ColorDepth.ansi256 && depth != ColorDepth.truecolor)
        return lines;
    auto bgSgr = bgSgrForHex(bgHex, depth, detectHelpTheme());
    if (!bgSgr.length)
        return lines;
    string[] painted;
    painted.length = lines.length;
    foreach (i, ln; lines)
        painted[i] = bgSgr ~ ln.replace(sgrReset, sgrReset ~ bgSgr) ~ "\033[24m\033[K" ~ sgrReset;
    return painted;
}

/// Paint arbitrary stdout text with an aesthetic background surface (only when >16-color mode is active).
string paintSurfaceText(string text, string bgHex, bool isTTY = isStdoutTTY()) {
    if (!text.length)
        return text;
    auto depth = detectColorDepth(isTTY);
    if (depth != ColorDepth.ansi256 && depth != ColorDepth.truecolor)
        return text;
    auto bgSgr = bgSgrForHex(bgHex, depth, detectHelpTheme());
    if (!bgSgr.length)
        return text;
    bool trailingNl = text.endsWith("\n");
    auto parts = text.split("\n");
    if (trailingNl && parts.length > 0 && parts[$ - 1].length == 0)
        parts.length -= 1;
    auto sb = appender!string();
    foreach (i, ln; parts) {
        sb.put(bgSgr);
        sb.put(ln.replace(sgrReset, sgrReset ~ bgSgr));
        sb.put("\033[24m\033[K");
        sb.put(sgrReset);
        if (i + 1 < parts.length || trailingNl)
            sb.put("\n");
    }
    return sb.data;
}

private string joinPaintedLines(string[] lines, const HelpPalette p) {
    if (!p.enabled || !p.bg.length)
        return lines.join("\n") ~ "\n";
    auto sb = appender!string();
    foreach (ln; lines) {
        sb.put(p.bg);
        sb.put(ln.replace(sgrReset, sgrReset ~ p.bg));
        sb.put("\033[24m\033[K");
        sb.put(sgrReset);
        sb.put("\n");
    }
    return sb.data;
}

private string formatScreenOutput(string[] lines, bool ttyFraming, const HelpPalette p) {
    return ttyFraming
        ? ("\n" ~ joinPaintedLines(lines, p) ~ "\n")
        : joinPaintedLines(lines, p);
}

/// Optional single-width app identity icon placed after `֍` and before the app
/// name on TTY outputs. Returns empty string when no `icon-glyph` is set
/// (no placeholder diamond).
string appIconToken(const Command cmd, bool effTTY, bool unicode) {
    if (!effTTY || !cmd.iconGlyph.length)
        return "";
    return cmd.iconGlyph;
}

/// Right-facing Armenian eternity sign (`֍` U+058D, Consolas-native, 1 column
/// wide; ASCII fallback `::`) placed first before optional icon and app name.
string startMarkerToken(bool showMark, bool unicode) {
    if (!showMark)
        return "";
    return unicode ? "\u058D" : "::";
}

private string styleWrap(string sgr, string text, bool color) {
    if (!color || !sgr.length || !text.length) return text;
    return sgr ~ text ~ sgrReset;
}

private string styleLabel(string text, const HelpPalette p) {
    return styleWrap(p.sectionLabel, text, p.enabled);
}

private string styleLink(string text, const HelpPalette p) {
    if (!p.enabled || !p.link.length || !text.length) return text;
    return p.link ~ text ~ "\033[24m" ~ sgrReset;
}

/// Signature start marker (`֍` U+058D, ASCII fallback `::`) rendered inline as
/// the first character before optional icon and app name on TTY outputs.
string renderStartMarker(bool unicode, bool color, string customBgHex = "") {
    auto p = resolvePalette(color, customBgHex);
    string tok = startMarkerToken(true, unicode);
    return p.enabled ? styleWrap(p.flag, tok, true) : tok;
}

/// Style prose with `baseSgr`, backtick delimiters in L5 muted grey, and the
/// inside of `` `...` `` tokenized by `colorizeCommandSpecImpl` (sage green
/// commands, teal flags, L3 cool silver operands/placeholders).
private string styleInlineCommands(string text, const HelpPalette p, string baseSgr) {
    if (!p.enabled || !text.length) return text;
    auto sb = appender!string();
    bool baseOpen = false;
    void openBase() {
        if (baseSgr.length && !baseOpen) {
            sb.put(baseSgr);
            baseOpen = true;
        }
    }
    void closeBase() {
        if (baseOpen) {
            sb.put(sgrReset);
            baseOpen = false;
        }
    }
    size_t pos = 0;
    while (pos < text.length) {
        auto open = text.indexOf('`', pos);
        if (open < 0) {
            openBase();
            sb.put(text[pos .. $]);
            break;
        }
        auto close = text.indexOf('`', open + 1);
        if (close < 0) {
            openBase();
            sb.put(text[pos .. $]);
            break;
        }
        if (open > pos) {
            openBase();
            sb.put(text[pos .. open]);
        }
        closeBase();
        sb.put(styleWrap(p.muted, "`", true));
        sb.put(colorizeCommandSpecImpl(text[open + 1 .. close], p, true));
        sb.put(styleWrap(p.muted, "`", true));
        pos = close + 1;
    }
    closeBase();
    return sb.data;
}

/// Colorize a command specification (`extend sync [--mode=...] <dir>`):
/// leading command words are muted sage green bold, flags (`--x`, `-x`) are
/// muted teal, and placeholders/arguments use L3 cool silver.
private string colorizeCommandSpecImpl(string spec, const HelpPalette p, bool startInLeadingCmd) {
    if (!p.enabled || !spec.length) return spec;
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
                sb.put(styleWrap(p.operand, tok, true));
            else
                sb.put(styleWrap(p.flag, tok, true));
            continue;
        }
        if (tok.startsWith("<") || tok.startsWith("[") || tok.startsWith("(") || tok == "..." || tok == "\u2026" || tok == "|") {
            inLeadingCmd = false;
            if ((tok.startsWith("[--") || tok.startsWith("[-")) && !tok.canFind('|'))
                sb.put(styleWrap(p.flag, tok, true));
            else
                sb.put(styleWrap(p.operand, tok, true));
            continue;
        }
        if (inLeadingCmd) {
            if (tok.canFind('|') || tok.canFind('<')) {
                inLeadingCmd = false;
                sb.put(styleWrap(p.operand, tok, true));
            } else {
                sb.put(styleWrap(p.command, tok, true));
            }
        } else {
            sb.put(styleWrap(p.operand, tok, true));
        }
    }
    return sb.data;
}

string colorizeCommandSpec(string spec, bool color) {
    return colorizeCommandSpecImpl(spec, resolvePalette(color), true);
}

private string colorizeCommandArgsOnly(string spec, const HelpPalette p) {
    return colorizeCommandSpecImpl(spec, p, false);
}

private string styleLeftCell(const HelpRow row, const HelpPalette p) {
    if (!p.enabled) return row.left;
    if (row.leftKind == "flag")
        return styleWrap(p.flag, row.left, true);
    if (row.leftKind == "plain")
        return styleWrap(p.prose, row.left, true);
    if (row.leftKind == "dim")
        return styleWrap(p.muted, row.left, true);
    if (row.leftKind == "label")
        return styleWrap(p.sectionLabel, row.left, true);
    return colorizeCommandSpecImpl(row.left, p, true);
}

private string styleRightCell(const HelpRow row, string text, const HelpPalette p) {
    if (!p.enabled || !text.length) return text;
    if (row.rightKind == "link")
        return styleLink(text, p);
    if (row.rightKind == "plain")
        return styleInlineCommands(text, p, p.prose);
    return styleInlineCommands(text, p, p.secondary);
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

string[] formatRows(const HelpRow[] rows, int textW, int col, const HelpPalette p) {
    string[] outLines;
    int descW = textW - 2 - col - 2;
    foreach (r; rows) {
        string styledLeft = styleLeftCell(r, p);
        int leftW = displayWidthPlain(r.left);
        bool isLink = (r.rightKind == "link");
        if (textW < 50 || descW < 20) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                if (isLink) {
                    // Keep URLs intact on their own indented line for copy/click safety.
                    outLines ~= "      " ~ styleLink(r.right, p);
                } else {
                    foreach (ln; wrapKeepingCommands(r.right, max(12, textW - 6)))
                        outLines ~= "      " ~ styleRightCell(r, ln, p);
                }
            }
            continue;
        }
        if (isLink && displayWidthPlain(r.right) > descW) {
            outLines ~= "  " ~ styledLeft;
            outLines ~= "      " ~ styleLink(r.right, p);
            continue;
        }
        if (leftW > col) {
            outLines ~= "  " ~ styledLeft;
            if (r.right.length) {
                string pad = replicate(" ", 2 + col + 2);
                foreach (ln; wrapKeepingCommands(r.right, descW))
                    outLines ~= pad ~ styleRightCell(r, ln, p);
            }
            continue;
        }
        if (!r.right.length) {
            outLines ~= "  " ~ styledLeft;
            continue;
        }
        auto ls = wrapKeepingCommands(r.right, descW);
        outLines ~= "  " ~ styledLeft ~ replicate(" ", col - leftW) ~ "  " ~ styleRightCell(r, ls[0], p);
        if (ls.length > 1) {
            string pad = replicate(" ", 2 + col + 2);
            foreach (ln; ls[1 .. $])
                outLines ~= pad ~ styleRightCell(r, ln, p);
        }
    }
    return outLines;
}

string[] formatRows(const HelpRow[] rows, int textW, int col, bool color) {
    return formatRows(rows, textW, col, resolvePalette(color));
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

private enum StatusMarkKind { ok, err, info }

private string[] buildMissingHelpLines(InstallHint hint, int textW, bool unicode, const HelpPalette p) {
    string mark = unicode ? "\u24D8" : "info:";
    int wrapW = max(16, textW);
    string full;
    if (!hint.isUrl && hint.target == "prohelp wrapper install") {
        full = mark ~ " Shell `help` wrapper is not enabled yet. Run `" ~ hint.target
            ~ "` to activate `help <cmd>` in this shell.";
    } else {
        string tail = hint.isUrl
            ? "Try installing from " ~ hint.target ~ " to use the global help system."
            : "Try installing with `" ~ hint.target ~ "` to use the global help system.";
        full = mark ~ " `help` app is not installed. " ~ tail;
    }
    auto wrapped = wrapKeepingCommands(full, wrapW);
    foreach (idx, ref ln; wrapped)
        ln = styleStatusLine(ln, idx == 0, StatusMarkKind.info, unicode, p, p.operand);
    return wrapped;
}

private string[] buildMissingHelpLines(InstallHint hint, int textW, bool unicode, bool color) {
    return buildMissingHelpLines(hint, textW, unicode, resolvePalette(color));
}

private string[] detectionLines(string invokedAs, int textW, bool effTTY, bool unicode, const HelpPalette p) {
    if (!effTTY) return [];
    if (environment.get("PROHELP_QUIET", "") == "1") return [];
    auto probe = probeRegistration();
    bool installed = probe.looksConfigured;
    if (!installed)
        return buildMissingHelpLines(globalHelpInstallHint(probe.onPath), textW, unicode, p);
    string mark = unicode ? "\u2713" : "yes:";
    string text = mark ~ " Global `help` app is installed: `help " ~ invokedAs ~ " <topic>` works in this shell.";
    int wrapW = max(16, textW);
    auto wrapped = wrapKeepingCommands(text, wrapW);
    foreach (idx, ref ln; wrapped)
        ln = styleStatusLine(ln, idx == 0, StatusMarkKind.ok, unicode, p, p.muted);
    return wrapped;
}

private string styleStatusLine(string ln, bool firstLine, StatusMarkKind kind, bool unicode, const HelpPalette p, string bodySgr) {
    if (!p.enabled) return ln;
    string mark;
    string markSgr;
    final switch (kind) {
        case StatusMarkKind.ok:
            mark = unicode ? "\u2713" : "yes:";
            markSgr = p.statusOk;
            break;
        case StatusMarkKind.err:
            mark = unicode ? "\u2717" : "no:";
            markSgr = p.statusErr;
            break;
        case StatusMarkKind.info:
            mark = unicode ? "\u24D8" : "info:";
            markSgr = p.secondary;
            break;
    }
    string rest = ln;
    string prefix = "";
    if (firstLine && ln.startsWith(mark)) {
        prefix = styleWrap(markSgr, mark, true);
        rest = ln[mark.length .. $];
    }
    auto sb = appender!string();
    sb.put(prefix);
    size_t pos = 0;
    bool bodyOpen = false;
    void openBody() {
        if (bodySgr.length && !bodyOpen) { sb.put(bodySgr); bodyOpen = true; }
    }
    void closeBody() {
        if (bodyOpen) { sb.put(sgrReset); bodyOpen = false; }
    }
    while (pos < rest.length) {
        auto tick = rest.indexOf('`', pos);
        auto http = rest.indexOf("https://", pos);
        if (http >= 0 && (tick < 0 || http < tick)) {
            if (http > pos) {
                openBody();
                sb.put(rest[pos .. http]);
            }
            closeBody();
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
            sb.put(styleLink(rest[http .. endUrl], p));
            pos = endUrl;
            continue;
        }
        if (tick >= 0) {
            auto close = rest.indexOf('`', tick + 1);
            if (close > tick) {
                if (tick > pos) {
                    openBody();
                    sb.put(rest[pos .. tick]);
                }
                closeBody();
                sb.put(styleWrap(p.muted, "`", true));
                sb.put(colorizeCommandSpecImpl(rest[tick + 1 .. close], p, true));
                sb.put(styleWrap(p.muted, "`", true));
                pos = close + 1;
                continue;
            }
        }
        openBody();
        sb.put(rest[pos .. $]);
        break;
    }
    closeBody();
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

private void styleIdentityLines(ref string[] lines, string titlePart, string metaSuffix, string dash, const HelpPalette p, string startTok = "", string iconTok = "") {
    if (!p.enabled || !titlePart.length || lines.length == 0)
        return;
    string metaNeedle = metaSuffix.strip();
    string sepMid = dash.length ? (" " ~ dash ~ " ") : "";
    string sepLead = dash.length ? (dash ~ " ") : "";

    string styleTail(string s, bool allowLeadDash) {
        if (!s.length) return "";
        if (sepMid.length) {
            auto dIdx = s.indexOf(sepMid);
            if (dIdx >= 0)
                return styleWrap(p.prose, s[0 .. dIdx], true)
                    ~ styleWrap(p.muted, sepMid, true)
                    ~ styleWrap(p.prose, s[dIdx + sepMid.length .. $], true);
        }
        if (allowLeadDash && sepLead.length && s.startsWith(sepLead))
            return styleWrap(p.muted, sepLead, true)
                ~ styleWrap(p.prose, s[sepLead.length .. $], true);
        return styleWrap(p.prose, s, true);
    }

    bool metaDone = !metaNeedle.length;
    string startPrefix = startTok.length ? (startTok ~ "  ") : "";
    string iconPrefix = iconTok.length ? (iconTok ~ "  ") : "";
    string work0 = lines[0];
    string styledPrefix = "";
    if (startPrefix.length && work0.startsWith(startPrefix)) {
        styledPrefix ~= styleWrap(p.flag, startTok, true) ~ "  ";
        work0 = work0[startPrefix.length .. $];
    }
    if (iconPrefix.length && work0.startsWith(iconPrefix ~ titlePart)) {
        styledPrefix ~= styleWrap(p.command, iconTok, true) ~ "  ";
        work0 = work0[iconPrefix.length .. $];
    }
    if (work0.startsWith(titlePart)) {
        string rest = work0[titlePart.length .. $];
        auto sb = appender!string();
        sb.put(styledPrefix);
        sb.put(styleWrap(p.title, titlePart, true));
        if (!metaDone) {
            auto idx = rest.indexOf(metaNeedle);
            if (idx >= 0) {
                sb.put(styleWrap(p.prose, rest[0 .. idx], true));
                sb.put(styleWrap(p.muted, metaNeedle, true));
                sb.put(styleTail(rest[idx + metaNeedle.length .. $], false));
                metaDone = true;
            } else {
                sb.put(styleTail(rest, false));
            }
        } else {
            sb.put(styleTail(rest, false));
        }
        lines[0] = sb.data;
    }

    foreach (i; 1 .. lines.length) {
        string ln = lines[i];
        if (!metaDone && i == 1) {
            auto idx = ln.indexOf(metaNeedle);
            if (idx >= 0) {
                lines[i] = styleWrap(p.prose, ln[0 .. idx], true)
                    ~ styleWrap(p.muted, metaNeedle, true)
                    ~ styleTail(ln[idx + metaNeedle.length .. $], false);
                metaDone = true;
                continue;
            }
        }
        lines[i] = styleTail(ln, i == 1);
    }
}

// ---- Public Screen Renderers ----

/// Bare-run Welcome Screen (`bare "welcome"`, the default).
/// Intro-only: brief description, links, and help invocation instructions.
/// Never dumps usage details or command tables.
string renderWelcome(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, const EnvCompatReport* envOverride = null) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    auto p = resolvePalette(color, cmd.backgroundColor);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string startTok = startMarkerToken(effTTY, unicode);
    string iconTok = appIconToken(cmd, effTTY, unicode);
    string idPrefix = (startTok.length ? startTok ~ "  " : "") ~ (iconTok.length ? iconTok ~ "  " : "");

    string sum = localizedSummary(cmd, localeCode);
    string desc = localizedDescription(cmd, localeCode);

    auto lines = appender!(string[])();

    // Header: inline `֍` + optional icon + L1 peak bold title + L5 muted (cmd version) & dash + L2 soft white summary.
    string titlePart = cmdDisplay;
    string metaSuffix = "";
    if (cmd.title.length && cmd.title.toLower() != cmdDisplay.toLower()) {
        titlePart = cmd.title;
        metaSuffix = " (" ~ cmdDisplay ~ (cmd.appVersion.length ? "\u00A0" ~ cmd.appVersion : "") ~ ")";
    } else if (cmd.appVersion.length) {
        metaSuffix = " " ~ cmd.appVersion;
    }
    string metaPlain = restoreSpaces(metaSuffix);
    string headPlain = idPrefix ~ titlePart ~ metaSuffix ~ (sum.length ? " " ~ dash ~ " " ~ sum : "");
    auto headWrapped = wrapPlain(headPlain, textW);
    foreach (ref ln; headWrapped)
        ln = restoreSpaces(ln);
    styleIdentityLines(headWrapped, titlePart, metaPlain, dash, p, startTok, iconTok);
    lines.put(headWrapped);

    // Brief description paragraph (L2 soft white prose, capped at 6 lines on TTY).
    if (desc.length && desc != sum) {
        lines.put("");
        auto dLines = wrapKeepingCommands(desc, textW);
        bool capped = effTTY && dLines.length > 6;
        if (capped)
            dLines = dLines[0 .. 6];
        foreach (ln; dLines)
            lines.put(styleInlineCommands(ln, p, p.prose));
        if (capped) {
            string more = ellChar(unicode) ~ " (see `" ~ cmdDisplay ~ " help info` for full description)";
            foreach (ln; wrapKeepingCommands(more, textW))
                lines.put(styleInlineCommands(ln, p, p.muted));
        }
    }

    // Relevant links section (standardized L5 labels, muted slate-teal underlined URLs).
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
        lines.put(styleLabel("Links:", p));
        int col = computeColumnWidth(linkRows, textW);
        lines.put(formatRows(linkRows, textW, col, p));
    }

    // Help invocation instructions: ALWAYS include local `-h` (L3) and global `help <cmd> <topic>` (L4).
    lines.put("");
    string localHint = "Type `" ~ cmdDisplay ~ " -h` for usage details, or `" ~ cmdDisplay ~ " help topics` to browse all topics.";
    foreach (ln; wrapKeepingCommands(localHint, textW))
        lines.put(styleInlineCommands(ln, p, p.operand));

    string globalHint = "Or use `help " ~ cmdDisplay ~ " <topic>` (or `help " ~ cmdDisplay ~ "`) with the global `help` command.";
    foreach (ln; wrapKeepingCommands(globalHint, textW))
        lines.put(styleInlineCommands(ln, p, p.secondary));

    // Extra line when the global `help` app is not installed (TTY only, L3 body).
    if (effTTY && environment.get("PROHELP_QUIET", "") != "1") {
        auto probe = probeRegistration();
        if (!probe.looksConfigured)
            lines.put(buildMissingHelpLines(globalHelpInstallHint(probe.onPath), textW, unicode, p));

        // Surface individual environment incompatibilities ONLY when detected.
        auto envReport = envOverride !is null
            ? *envOverride
            : evaluateEnvironmentCompatibility(cmd.specs, detectCurrentShellEnv());
        if (envReport.status == EnvCompatStatus.incompatible) {
            string infoMark = unicode ? "\u24D8" : "info:";
            foreach (f; envReport.findings) {
                if (f.severity != EnvCompatStatus.incompatible)
                    continue;
                string line = infoMark ~ " Environment incompatibility (" ~ f.specRef ~ "): "
                    ~ f.message ~ " See `" ~ cmdDisplay ~ " help compatibility`.";
                auto wrapped = wrapKeepingCommands(line, max(16, textW));
                foreach (idx, ref ln; wrapped)
                    ln = styleStatusLine(ln, idx == 0, StatusMarkKind.info, unicode, p, p.operand);
                lines.put(wrapped);
            }
        }
    }

    return formatScreenOutput(lines.data, effTTY, p);
}

/// Landing page (`<cmd> help`, `<cmd> --help`, `<cmd> -h`, `<cmd> help <n>`).
string renderLanding(const Command cmd, string invokedAs, string localeCode,
        int width, int height, bool isTTY, bool color, int page = 1,
        bool emitStartMarker = true, bool forceHeaderMark = false) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY || forceHeaderMark);
    auto p = resolvePalette(color, cmd.backgroundColor);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string sum = localizedSummary(cmd, localeCode);
    bool showMark = (effTTY || forceHeaderMark) && emitStartMarker;
    string startTok = startMarkerToken(showMark, unicode);
    string iconTok = appIconToken(cmd, effTTY, unicode);
    string idPrefix = (startTok.length ? startTok ~ "  " : "") ~ (iconTok.length ? iconTok ~ "  " : "");

    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string plainId = idPrefix ~ (sum.length
        ? (cmdDisplay ~ verPart ~ " " ~ dash ~ " " ~ sum)
        : (cmdDisplay ~ verPart));
    string[] head = wrapPlain(plainId, textW);
    if (effTTY && head.length > 2) {
        int maxTwo = max(displayWidthPlain(cmdDisplay) + 8, textW * 2 - 4);
        head = wrapPlain(truncatePlain(plainId, maxTwo, ellChar(unicode)), textW);
    }
    styleIdentityLines(head, cmdDisplay, verPart, dash, p, startTok, iconTok);

    string ptrPlain = "For all help topics, type `" ~ cmdDisplay ~ " help topics`. Usage topic is printed below.";
    foreach (ln; wrapKeepingCommands(ptrPlain, textW))
        head ~= styleInlineCommands(ln, p, p.secondary);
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
        ub.lines ~= styleLabel("Usage:", p);
        ub.lines ~= formatRows(usageRows, textW, col, p);
        ub.lines ~= "";
        secBlocks ~= ub;
    }
    foreach (b; cmdBlocks) {
        HelpBlock hb;
        string lbl = (effTTY || b.topicPath == "topics")
            ? (b.heading ~ ":")
            : (b.heading ~ " (" ~ cmdDisplay ~ " help " ~ b.topicPath ~ "):");
        hb.lines ~= styleLabel(lbl, p);
        if (b.rows.length)
            hb.lines ~= formatRows(b.rows, textW, col, p);
        else if (b.bodyFallback.length)
            hb.lines ~= wrapKeepingCommands(b.bodyFallback, textW);
        hb.lines ~= "";
        secBlocks ~= hb;
    }

    auto det = detectionLines(cmdDisplay, textW, effTTY, unicode, p);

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
        return joinPaintedLines(full, p);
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
        return formatScreenOutput(full, effTTY && emitStartMarker, p);
    }

    string[] pageFooter(int n, int total) {
        string hint = n < total
            ? "Page " ~ n.to!string ~ "/" ~ total.to!string ~ ". Type `" ~ cmdDisplay ~ " help " ~ (n + 1).to!string ~ "` to see the next page."
            : "Page " ~ n.to!string ~ "/" ~ total.to!string ~ " (last). Type `" ~ cmdDisplay ~ " help 1` for the first page.";
        string[] f;
        foreach (ln; wrapKeepingCommands(hint, textW))
            f ~= styleInlineCommands(ln, p, p.muted);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ secBlocks[0].lines;
    int minContLen = 2;
    foreach (b; secBlocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > minContLen)) {
            pages ~= cur;
            cur = ["", ""] ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref pg; pages) {
        if (idx > 0) {
            string[] ch = [idPrefix ~ cmdDisplay ~ verPart
                ~ " " ~ dash ~ " help, page " ~ (idx + 1).to!string ~ "/" ~ total.to!string];
            styleIdentityLines(ch, cmdDisplay, verPart, dash, p, startTok, iconTok);
            pg[0] = ch[0];
            pg[1] = "";
        }
    }

    int n = min(max(1, page), total);
    string[] bodyLines = pages[n - 1].dup;
    while (bodyLines.length && bodyLines[$ - 1] == "")
        bodyLines.length -= 1;
    bodyLines ~= "";
    bodyLines ~= pageFooter(n, total);
    return formatScreenOutput(bodyLines, effTTY && emitStartMarker, p);
}

/// `<cmd> help topics`: directory of in-depth documents (`usage` first, `examples` last).
string renderTopics(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    auto p = resolvePalette(color, cmd.backgroundColor);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string startTok = startMarkerToken(effTTY, unicode);
    string iconTok = appIconToken(cmd, effTTY, unicode);
    string idPrefix = (startTok.length ? startTok ~ "  " : "") ~ (iconTok.length ? iconTok ~ "  " : "");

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
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] headArr = [idPrefix ~ cmdDisplay ~ verPart ~ " " ~ dash ~ " help topics"];
    styleIdentityLines(headArr, cmdDisplay, verPart, dash, p, startTok, iconTok);
    lines.put(headArr[0]);
    lines.put("");
    lines.put(styleLabel("Topics:", p));
    lines.put(formatRows(rows, textW, col, p));
    lines.put("");

    string openHint = "Open: `" ~ cmdDisplay ~ " help <topic>`    All: `" ~ cmdDisplay ~ " help all`    JSON: `" ~ cmdDisplay ~ " help/json`";
    foreach (ln; wrapKeepingCommands(openHint, textW))
        lines.put(styleInlineCommands(ln, p, p.secondary));
    if (effTTY) {
        string tuiHint = "Interactive (takes over the terminal): `" ~ cmdDisplay ~ " help/interact`";
        foreach (ln; wrapKeepingCommands(tuiHint, textW))
            lines.put(styleInlineCommands(ln, p, p.muted));
    }
    return formatScreenOutput(lines.data, effTTY, p);
}

/// `<cmd> help info`: conformance, ProHelp status, and project metadata.
string renderInfo(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, bool conformsSet, bool conforms,
        bool emitStartMarker = true, const EnvCompatReport* envOverride = null) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    auto p = resolvePalette(color, cmd.backgroundColor);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string startTok = startMarkerToken(effTTY && emitStartMarker, unicode);
    string iconTok = appIconToken(cmd, effTTY, unicode);
    string idPrefix = (startTok.length ? startTok ~ "  " : "") ~ (iconTok.length ? iconTok ~ "  " : "");
    string okMark = unicode ? "\u2713" : "yes:";
    string noMark = unicode ? "\u2717" : "no:";

    string[] formatMarkBlock(string text, bool isOk, string bodySgr) {
        string[] outL;
        auto wrapped = wrapKeepingCommands(text, max(16, textW - 2));
        foreach (i, ln; wrapped) {
            string styled = styleStatusLine(ln, i == 0, isOk ? StatusMarkKind.ok : StatusMarkKind.err, unicode, p, bodySgr);
            outL ~= "  " ~ styled;
        }
        return outL;
    }

    auto lines = appender!(string[])();
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] headArr = [idPrefix ~ cmdDisplay ~ verPart ~ " " ~ dash ~ " info"];
    styleIdentityLines(headArr, cmdDisplay, verPart, dash, p, startTok, iconTok);
    lines.put(headArr[0]);
    lines.put("");
    lines.put(styleLabel("Conformance:", p));

    bool freecliOk = (conformsSet && conforms) || cmd.specs.length > 0;
    if (cmd.specs.length > 0) {
        foreach (sc; cmd.specs) {
            auto info = lookupSpecMatrix(sc.name, sc.version_);
            string label = okMark ~ " " ~ info.title
                ~ (sc.version_.length ? (" " ~ sc.version_) : "")
                ~ ((sc.profile.length && sc.profile != "universal") ? (" (profile: " ~ sc.profile ~ ")") : "");
            if (info.shortCode.length)
                label ~= " [" ~ info.shortCode ~ "]";
            lines.put(formatMarkBlock(label, true, p.secondary));
            if (info.derivedShells.length) {
                HelpRow[] sRows;
                foreach (sr; info.derivedShells)
                    sRows ~= HelpRow("  " ~ sr.target, sr.status ~ " - " ~ sr.notes, "dim", "dim");
                int sCol = computeColumnWidth(sRows, max(20, textW - 2));
                foreach (ln; formatRows(sRows, max(20, textW - 2), sCol, p))
                    lines.put("  " ~ ln);
            }
        }
    } else {
        lines.put(formatMarkBlock(
            freecliOk
                ? okMark ~ " This app complies with the FreeCLI specification at https://freecli.org."
                : noMark ~ " This app has not been checked against the FreeCLI specification.",
            freecliOk, p.secondary));
    }
    lines.put(formatMarkBlock(
        okMark ~ " This app uses the ProHelp system at https://prohelp.freecli.org.",
        true, p.secondary));

    auto probe = probeRegistration();
    bool installed = probe.looksConfigured;
    if (installed) {
        lines.put(formatMarkBlock(
            okMark ~ " Global `help` app is installed: `help " ~ cmdDisplay ~ " <topic>` works in this shell.",
            true, p.muted));
    } else {
        auto hint = globalHelpInstallHint(probe.onPath);
        if (!hint.isUrl && hint.target == "prohelp wrapper install") {
            lines.put(formatMarkBlock(
                noMark ~ " Shell `help` wrapper is not enabled yet. Run `" ~ hint.target ~ "` to activate `help <cmd>` in this shell.",
                false, p.operand));
        } else {
            string tail = hint.isUrl
                ? "Try installing from " ~ hint.target ~ " to use the global help system."
                : "Try installing with `" ~ hint.target ~ "` to use the global help system.";
            lines.put(formatMarkBlock(noMark ~ " `help` app is not installed. " ~ tail, false, p.operand));
        }
    }

    auto envReport = envOverride !is null
        ? *envOverride
        : evaluateEnvironmentCompatibility(cmd.specs, detectCurrentShellEnv());
    lines.put("");
    lines.put(styleLabel("Current Environment:", p));
    HelpRow[] envRows;
    envRows ~= HelpRow("Shell", envReport.env.shell, "dim", "plain");
    envRows ~= HelpRow("Terminal", envReport.env.terminal, "dim", "plain");
    int envCol = computeColumnWidth(envRows, textW);
    lines.put(formatRows(envRows, textW, envCol, p));
    string infoMark = unicode ? "\u24D8" : "info:";
    if (envReport.status == EnvCompatStatus.fullySupported) {
        lines.put(formatMarkBlock(okMark ~ " Fully supported in this environment.", true, p.secondary));
    } else if (envReport.status == EnvCompatStatus.supportedWithCaveats) {
        lines.put(formatMarkBlock(infoMark ~ " Supported with caveats in this environment.", true, p.secondary));
    } else {
        lines.put(formatMarkBlock(noMark ~ " Incompatibility detected in this environment.", false, p.operand));
    }
    foreach (f; envReport.findings) {
        string fm = f.severity == EnvCompatStatus.incompatible ? noMark : infoMark;
        string fl = fm ~ " " ~ f.specRef ~ ": " ~ f.message;
        if (f.remediation.length)
            fl ~= " " ~ f.remediation;
        auto wrapped = wrapKeepingCommands(fl, max(16, textW - 2));
        StatusMarkKind mk = f.severity == EnvCompatStatus.incompatible ? StatusMarkKind.err : StatusMarkKind.info;
        foreach (i, ln; wrapped)
            lines.put("  " ~ styleStatusLine(ln, i == 0, mk, unicode, p, p.muted));
    }

    lines.put("");

    // L5 muted keys, L2 soft white values (muted slate-teal underlined URLs).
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
    lines.put(styleLabel("About:", p));
    lines.put(formatRows(aboutRows, textW, col, p));

    return formatScreenOutput(lines.data, effTTY && emitStartMarker, p);
}

/// Render a single topic or subcommand page (`<cmd> help <topic>`, `<cmd> <subcmd> --help`).
string renderTopicPage(const Command cmd, const Section sec, string[] path,
        string invokedAs, string localeCode, int width, int height,
        bool isTTY, bool color, int page = 1, bool emitStartMarker = true) {
    bool effTTY = showTtyPrompts(isTTY);
    bool unicode = useUnicodeForHelp(effTTY);
    auto p = resolvePalette(color, cmd.backgroundColor);
    int textW = min(max(width, 20), 100);
    string cmdDisplay = invokedAs.length ? invokedAs : cmd.name;
    string dash = dashChar(unicode);
    string pathLabel = path.length ? path.join(" ") : sec.name;
    string startTok = startMarkerToken(effTTY && emitStartMarker, unicode);
    string iconTok = appIconToken(cmd, effTTY, unicode);
    string idPrefix = (startTok.length ? startTok ~ "  " : "") ~ (iconTok.length ? iconTok ~ "  " : "");

    string[] head;
    string verPart = cmd.appVersion.length ? (" " ~ cmd.appVersion) : "";
    string[] titleArr = [idPrefix ~ cmdDisplay ~ verPart ~ " " ~ dash ~ " " ~ pathLabel];
    styleIdentityLines(titleArr, cmdDisplay, verPart, dash, p, startTok, iconTok);
    head ~= titleArr[0];
    if (sec.summary.length) {
        foreach (ln; wrapKeepingCommands(sec.summary, textW))
            head ~= styleInlineCommands(ln, p, p.prose);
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
                        b.lines ~= leadPad ~ colorizeCommandSpecImpl(wl, p, true);
                    else
                        b.lines ~= leadPad ~ "    " ~ colorizeCommandArgsOnly(wl, p);
                }
            } else {
                auto wrapped = wrapKeepingCommands(bodyPart, avail);
                foreach (wl; wrapped)
                    b.lines ~= leadPad ~ styleInlineCommands(wl, p, p.prose);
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
        b.lines ~= styleLabel(sec.listsCommands ? "Commands:" : "Topics:", p);
        b.lines ~= formatRows(subRows, textW, col, p);
        b.lines ~= "";
        blocks ~= b;
    }
    if (optRows.length) {
        HelpBlock b;
        b.lines ~= styleLabel("Options:", p);
        b.lines ~= formatRows(optRows, textW, col, p);
        b.lines ~= "";
        blocks ~= b;
    }
    if (exRows.length) {
        HelpBlock b;
        b.lines ~= styleLabel("Examples:", p);
        b.lines ~= formatRows(exRows, textW, col, p);
        b.lines ~= "";
        blocks ~= b;
    }

    if (blocks.length == 0) {
        string[] outL = head;
        while (outL.length && outL[$ - 1] == "") outL.length -= 1;
        return joinPaintedLines(outL, p);
    }

    auto det = detectionLines(cmdDisplay, textW, effTTY, unicode, p);

    string[] full = head.dup;
    foreach (b; blocks)
        full ~= b.lines;

    if (!effTTY) {
        while (full.length && full[$ - 1] == "")
            full.length -= 1;
        return joinPaintedLines(full, p);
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
        return formatScreenOutput(full, effTTY && emitStartMarker, p);
    }

    string topicCmd = cmdDisplay ~ " help " ~ pathLabel;
    string[] pageFooter(int n, int total) {
        string hint = n < total
            ? "Page " ~ n.to!string ~ "/" ~ total.to!string ~ ". Type `" ~ topicCmd ~ " " ~ (n + 1).to!string ~ "` to see the next page."
            : "Page " ~ n.to!string ~ "/" ~ total.to!string ~ " (last). Type `" ~ topicCmd ~ " 1` for the first page.";
        string[] f;
        foreach (ln; wrapKeepingCommands(hint, textW))
            f ~= styleInlineCommands(ln, p, p.muted);
        f ~= det;
        return f;
    }

    int footLen = cast(int) pageFooter(1, 9).length;
    int room = max(6, budget - 1 - footLen);

    string[][] pages;
    string[] cur = head ~ blocks[0].lines;
    int minContLen = 2;
    foreach (b; blocks[1 .. $]) {
        if (cast(int) cur.length + cast(int) b.lines.length - 1 > room && (pages.length == 0 || cur.length > minContLen)) {
            pages ~= cur;
            cur = ["", ""] ~ b.lines;
        } else {
            cur ~= b.lines;
        }
    }
    pages ~= cur;

    int total = cast(int) pages.length;
    foreach (idx, ref pg; pages) {
        if (idx > 0) {
            string[] ch = [idPrefix ~ cmdDisplay ~ verPart
                ~ " " ~ dash ~ " " ~ pathLabel ~ ", page " ~ (idx + 1).to!string ~ "/" ~ total.to!string];
            styleIdentityLines(ch, cmdDisplay, verPart, dash, p, startTok, iconTok);
            pg[0] = ch[0];
            pg[1] = "";
        }
    }

    int n = min(max(1, page), total);
    string[] bodyLines = pages[n - 1].dup;
    while (bodyLines.length && bodyLines[$ - 1] == "")
        bodyLines.length -= 1;
    bodyLines ~= "";
    bodyLines ~= pageFooter(n, total);
    return formatScreenOutput(bodyLines, effTTY && emitStartMarker, p);
}

/// Unpaged full dump (`<cmd> help all` / `<cmd> help *`).
string renderAll(const Command cmd, string invokedAs, string localeCode,
        int width, bool isTTY, bool color, bool conformsSet, bool conforms) {
    auto p = resolvePalette(color, cmd.backgroundColor);
    bool effTTY = showTtyPrompts(isTTY);
    string blankSep = (p.enabled && p.bg.length) ? (p.bg ~ "\033[K" ~ sgrReset ~ "\n") : "\n";
    auto sb = appender!string();
    if (effTTY)
        sb.put("\n");
    sb.put(renderLanding(cmd, invokedAs, localeCode, width, 100_000, false, color, 1, effTTY, effTTY));

    const(Section)[] ordered;
    const(Section)[] examplesSecs;
    foreach (sec; cmd.sections) {
        if (sec.name == "usage") continue;
        if (sec.name == "examples") { examplesSecs ~= sec; continue; }
        ordered ~= sec;
    }
    void emitTopic(const Section s, string[] path) {
        sb.put(blankSep);
        sb.put(renderTopicPage(cmd, s, path, invokedAs, localeCode, width, 100_000, false, color, 1, false));
        foreach (sub; s.subsections)
            emitTopic(sub, path ~ sub.name);
    }
    foreach (s; ordered)
        emitTopic(s, [s.name]);
    sb.put(blankSep);
    sb.put(renderInfo(cmd, invokedAs, localeCode, width, false, color, conformsSet, conforms, false));
    foreach (exSec; examplesSecs)
        emitTopic(exSec, [exSec.name]);
    if (effTTY)
        sb.put("\n");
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

    // Welcome screen when global `help` is NOT installed / wrapper not enabled (TTY).
    environment["PROHELP_SIMULATE_HELP_APP"] = "0";
    auto wMissing = renderWelcome(cmd, "dubx", "en", 100, true, false);
    assert(wMissing.canFind("Type `dubx -h` for usage details"), wMissing);
    assert(wMissing.canFind("help dubx <topic>"), wMissing);
    assert(wMissing.canFind("`help` app is not installed.") || wMissing.canFind("wrapper is not enabled yet"), wMissing);
    assert(wMissing.replace("\n", " ").canFind("global help system.") || wMissing.replace("\n", " ").canFind("activate `help <cmd>`"), wMissing);

    // Explicitly verify both missing-wrapper and missing-prohelp notice variants.
    auto wrapNotice = buildMissingHelpLines(InstallHint("prohelp wrapper install", false), 100, true, false).join(" ");
    assert(wrapNotice.canFind("Shell `help` wrapper is not enabled yet."), wrapNotice);
    assert(wrapNotice.canFind("`prohelp wrapper install`"), wrapNotice);
    auto appNotice = buildMissingHelpLines(InstallHint("https://prohelp.freecli.org", true), 100, true, false).join(" ");
    assert(appNotice.canFind("`help` app is not installed."), appNotice);

    // Missing-help continuation lines never overflow textW and have no hanging indent.
    auto wNarrow = renderWelcome(cmd, "dubx", "en", 50, true, false);
    foreach (ln; wNarrow.split("\n"))
        if (ln.canFind("global help") || ln.canFind("activate `help")) {
            assert(displayWidthPlain(ln) <= 50, "line overflowed 50 cols: " ~ ln);
            assert(!ln.startsWith("  "), "unexpected hanging indent: " ~ ln);
        }

    // Non-TTY welcome keeps `help dubx <topic>` and omits the TTY install nag.
    auto wPipe = renderWelcome(cmd, "dubx", "en", 100, false, false);
    assert(wPipe.canFind("help dubx <topic>"), wPipe);
    assert(!wPipe.canFind("app is not installed"), wPipe);

    // Color mode: 16-color ANSI fallback (green command, teal/cyan flag+link, red error glyph).
    environment["PROHELP_COLOR_MODE"] = "16";
    scope (exit) {
        environment.remove("PROHELP_COLOR_MODE");
        environment.remove("PROHELP_THEME");
        environment.remove("COLORFGBG");
    }
    auto wColor = renderWelcome(cmd, "dubx", "en", 100, true, true);
    assert(wColor.canFind("\033[1mdubx\033[0m"), wColor);
    assert(wColor.canFind("\033[1;32m"), wColor);
    assert(wColor.canFind("\033[36m"), wColor);
    assert(wColor.canFind("\033[4;36m"), wColor);
    assert(wColor.canFind("\033[2m\u24D8\033[0m"), wColor);

    // Theme detection: explicit PROHELP_THEME and COLORFGBG.
    environment["PROHELP_THEME"] = "light";
    assert(detectHelpTheme() == HelpTheme.light);
    environment["PROHELP_THEME"] = "dark";
    assert(detectHelpTheme() == HelpTheme.dark);
    environment.remove("PROHELP_THEME");
    environment["COLORFGBG"] = "0;15";
    assert(detectHelpTheme() == HelpTheme.light);
    environment["COLORFGBG"] = "15;0";
    assert(detectHelpTheme() == HelpTheme.dark);
    environment.remove("COLORFGBG");

    // TrueColor Dark palette: 5-tier neutral ladder + low-sat Sage Green / Teal / Slate-Teal.
    environment["PROHELP_COLOR_MODE"] = "truecolor";
    environment["PROHELP_THEME"] = "dark";
    auto wDark = renderWelcome(cmd, "dubx", "en", 100, true, true);
    assert(wDark.canFind("\033[48;2;10;13;18m"), wDark);     // Default dark output surface #0A0D12
    assert(wDark.canFind("\033[24m\033[K\033[0m"), wDark);     // Explicit underline-off + clean BCE handback
    assert(wDark.canFind("\033[1;38;2;242;245;248m"), wDark); // L1 title
    assert(wDark.canFind("\033[38;2;207;214;222m"), wDark);   // L2 prose
    assert(wDark.canFind("\033[38;2;174;184;197m"), wDark);   // L3 operand/cue
    assert(wDark.canFind("\033[38;2;140;151;167m"), wDark);   // L4 secondary
    assert(wDark.canFind("\033[38;2;109;121;138m"), wDark);   // L5 muted
    assert(wDark.canFind("\033[1;38;2;130;191;158m"), wDark); // Sage green cmd
    assert(wDark.canFind("\033[38;2;112;174;178m"), wDark);   // Muted teal flag
    assert(wDark.canFind("\033[4;38;2;118;166;189m"), wDark); // Slate-teal link
    assert(wDark.canFind("\033[1;38;2;130;191;158mdubx\033[0m"), wDark);
    assert(wDark.canFind("\033[38;2;112;174;178m-h\033[0m"), wDark);
    assert(wDark.canFind("\033[38;2;174;184;197m<topic>\033[0m"), wDark);
    assert(wDark.canFind("\033[38;2;140;151;167m\u24D8\033[0m"), wDark);

    // Conformance inside `help info` keeps muted terracotta `✗` when unchecked.
    auto infUncheckedDark = renderInfo(cmd, "dubx", "en", 80, true, true, false, false);
    assert(infUncheckedDark.canFind("\033[38;2;196;126;124m\u2717\033[0m"), infUncheckedDark);

    // Branded custom output surface & explicit custom icon glyph (2 spaces after `֍` and icon).
    cmd.backgroundColor = "#0B120F";
    cmd.iconGlyph = "\u25C9";
    auto wBrand = renderWelcome(cmd, "dubx", "en", 100, true, true);
    assert(wBrand.canFind("\033[48;2;11;18;15m"), wBrand);
    assert(wBrand.canFind("\033[38;2;112;174;178m\u058D\033[0m\033[48;2;11;18;15m  \033[1;38;2;130;191;158m\u25C9\033[0m\033[48;2;11;18;15m  "), wBrand);
    cmd.backgroundColor = "";
    cmd.iconGlyph = "";

    // TrueColor Light palette: crisp dark-on-light contrast + light surface #F8FAFC.
    environment["PROHELP_THEME"] = "light";
    auto wLight = renderWelcome(cmd, "dubx", "en", 100, true, true);
    assert(wLight.canFind("\033[48;2;248;250;252m"), wLight); // Light output surface #F8FAFC
    assert(wLight.canFind("\033[1;38;2;17;22;29m"), wLight);  // L1 title
    assert(wLight.canFind("\033[1;38;2;45;117;82m"), wLight); // Forest sage cmd
    assert(wLight.canFind("\033[38;2;38;108;115m"), wLight);  // Deep teal flag
    assert(wLight.canFind("\033[4;38;2;46;98;126m"), wLight); // Steel-teal link
    assert(wLight.canFind("\033[38;2;95;107;122m\u24D8\033[0m"), wLight); // Calm L4 info notice glyph
    environment.remove("PROHELP_THEME");
    environment["PROHELP_COLOR_MODE"] = "16";
    assert(!wColor.canFind("48;2;"), wColor);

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

    // URL-mode missing-help line has no backticks around the URL, closes underline with SGR 24, and uses `info:` in ASCII.
    auto urlLines = buildMissingHelpLines(InstallHint("https://prohelp.freecli.org", true), 88, true, true);
    auto joined = urlLines.join(" ");
    assert(!joined.canFind("`https://"), joined);
    assert(joined.canFind("\033[4;36mhttps://prohelp.freecli.org\033[24m\033[0m"), joined);
    auto asciiLines = buildMissingHelpLines(InstallHint("https://prohelp.freecli.org", true), 88, false, false);
    assert(asciiLines.length > 0 && asciiLines[0].startsWith("info: "), asciiLines.join("\n"));

    // Start marker: blank line 1 + inline Consolas-native `֍` (U+058D) before optional icon/name, zero placeholder diamond.
    environment.remove("PROHELP_FORCE_TTY");
    environment.remove("PROHELP_ASCII");
    environment.remove("PROHELP_UNICODE");
    auto markerPlain = renderStartMarker(true, false);
    assert(markerPlain == "\u058D", markerPlain);
    assert(!markerPlain.canFind("\033["), markerPlain);

    environment["PROHELP_COLOR_MODE"] = "16";
    auto marker16 = renderStartMarker(true, true);
    assert(marker16.canFind("\033[36m\u058D\033[0m"), marker16);

    environment["PROHELP_COLOR_MODE"] = "truecolor";
    environment["PROHELP_THEME"] = "dark";
    auto markerTC = renderStartMarker(true, true);
    assert(markerTC.canFind("112;174;178") && markerTC.canFind("\u058D"), markerTC);
    environment.remove("PROHELP_THEME");
    environment.remove("PROHELP_COLOR_MODE");

    assert(renderStartMarker(false, false) == "::");

    assert(wInstalled.startsWith("\n") && wInstalled.endsWith("\n\n"), wInstalled);
    assert(wInstalled.split("\n")[0] == "", wInstalled);
    assert(wInstalled.split("\n")[1].startsWith("\u058D  dubx"), wInstalled);
    assert(!wInstalled.canFind("\u25CA"), wInstalled);
    assert(!wPipe.startsWith("\n") && !wPipe.endsWith("\n\n"), wPipe);
    assert(wPipe.split("\n")[0] != "", wPipe);
    assert(!wPipe.canFind("\u058D") && !wPipe.canFind("\u25CA"), wPipe);
    assert(!l.split("\n")[0].startsWith("::"), l);
    assert(p1.split("\n")[0] == "" && p1.split("\n")[1].startsWith("\u058D  dubx"), p1);
    assert(p2.split("\n")[0] == "" && p2.split("\n")[1].startsWith("\u058D  dubx"), p2);
    auto tpTty = renderTopics(cmd, "dubx", "en", 80, true, false);
    assert(tpTty.split("\n")[0] == "" && tpTty.split("\n")[1].startsWith("\u058D  dubx"), tpTty);
    assert(!tp.split("\n")[0].startsWith("::"), tp);
    assert(inf.split("\n")[0] == "" && inf.split("\n")[1].startsWith("\u058D  dubx"), inf);
    assert(!inf2.split("\n")[0].startsWith("::"), inf2);
    auto pgTty = renderTopicPage(cmd, srch, ["search"], "dubx", "en", 80, 40, true, false, 1);
    assert(pgTty.split("\n")[0] == "" && pgTty.split("\n")[1].startsWith("\u058D  dubx"), pgTty);
    auto pgPipe = renderTopicPage(cmd, srch, ["search"], "dubx", "en", 80, 40, false, false, 1);
    assert(!pgPipe.split("\n")[0].startsWith("::"), pgPipe);

    auto allTty = renderAll(cmd, "dubx", "en", 80, true, false, true, true);
    assert(allTty.startsWith("\n") && allTty.endsWith("\n\n"), allTty);
    auto allLines = allTty.split("\n");
    assert(allLines[0] == "" && allLines[1].startsWith("\u058D  dubx"), allTty);
    size_t markerCount = 0;
    foreach (ln; allLines)
        if (ln.canFind("\u058D")) markerCount++;
    assert(markerCount == 1, "expected exactly 1 start marker in renderAll");
}

unittest {
    // Spec claims render itemized shell matrices in `help info`, and `renderWelcome`
    // stays silent unless an actual environment incompatibility is detected.
    auto cmd = new Command();
    cmd.name = "sample";
    cmd.title = "Sample CLI";
    cmd.appVersion = "1.0.0";
    cmd.summary = "Demo app";
    cmd.specs = [SpecClaim("basic", "1.0.0"), SpecClaim("extended", "1.0.0")];

    EnvCompatReport cleanRep;
    cleanRep.env.shell = "plush";
    cleanRep.env.terminal = "windows-terminal";
    cleanRep.status = EnvCompatStatus.fullySupported;

    environment["PROHELP_SIMULATE_HELP_APP"] = "1";
    scope (exit) environment.remove("PROHELP_SIMULATE_HELP_APP");

    auto wClean = renderWelcome(cmd, "sample", "en", 100, true, false, &cleanRep);
    assert(!wClean.canFind("Environment incompatibility"), wClean);

    EnvCompatReport caveatRep;
    caveatRep.env.shell = "pwsh";
    caveatRep.env.terminal = "windows-terminal";
    caveatRep.status = EnvCompatStatus.supportedWithCaveats;
    caveatRep.findings = [EnvFinding(EnvCompatStatus.supportedWithCaveats, "Extended 1.0.0", "Fallback active.", "")];

    auto wCaveat = renderWelcome(cmd, "sample", "en", 100, true, false, &caveatRep);
    assert(!wCaveat.canFind("Environment incompatibility"), wCaveat);

    EnvCompatReport badRep;
    badRep.env.shell = "git-bash";
    badRep.env.terminal = "mintty";
    badRep.status = EnvCompatStatus.incompatible;
    badRep.findings = [EnvFinding(EnvCompatStatus.incompatible, "Basic / NS-15", "Path conversion enabled.", "Set MSYS_NO_PATHCONV=1.")];

    auto wBad = renderWelcome(cmd, "sample", "en", 100, true, false, &badRep);
    assert(wBad.canFind("Environment incompatibility (Basic / NS-15)"), wBad);
    assert(wBad.canFind("sample help compatibility"), wBad);

    auto info = renderInfo(cmd, "sample", "en", 100, false, false, true, true, true, &cleanRep);
    assert(info.canFind("FreeCLI Basic 1.0.0 [FC-B]"), info);
    assert(info.canFind("FreeCLI Extended 1.0.0 [FC-E]"), info);
    assert(info.canFind("bash 5.x"), info);
    assert(info.canFind("FREECLI_UI_PROTOCOL=1"), info);
    assert(info.canFind("Current Environment:"), info);
    assert(info.canFind("Fully supported in this environment."), info);
}

unittest {
    // Extended >16-color quantization, 256-color detection, and light-theme surface adaptation.
    foreach (sample; [
        [0, 0, 0], [10, 13, 18], [11, 18, 23], [13, 17, 25],
        [24, 16, 18], [128, 64, 32], [248, 250, 252], [255, 255, 255]
    ]) {
        ubyte idx = rgbToAnsi256Extended(cast(ubyte) sample[0], cast(ubyte) sample[1], cast(ubyte) sample[2]);
        assert(idx >= 16, "extended 256-color index must never fall in 0..15");
    }
    assert(rgbToAnsi256Extended(13, 17, 25) >= 232); // avoids pure-black 16 for non-black dark surfaces

    assert(bgSgrForHex("#0D1119", ColorDepth.none) == "");
    assert(bgSgrForHex("#0D1119", ColorDepth.ansi16) == "");
    assert(isBase16HexColor("#000000") && isBase16HexColor("#ff0000") && isBase16HexColor("#000080"));
    assert(!isBase16HexColor("#0B1217"));
    assert(bgSgrForHex("#000000", ColorDepth.truecolor) == "");
    assert(bgSgrForHex("#FF0000", ColorDepth.ansi256) == "");
    auto bg256 = bgSgrForHex("#0D1119", ColorDepth.ansi256, HelpTheme.dark);
    assert(bg256.startsWith("\033[48;5;") && bg256.endsWith("m"), bg256);
    int idx256 = bg256["\033[48;5;".length .. $ - 1].to!int;
    assert(idx256 >= 16 && idx256 <= 255, bg256);

    auto bgTc = bgSgrForHex("#0D1119", ColorDepth.truecolor, HelpTheme.dark);
    assert(bgTc == "\033[48;2;13;17;25m", bgTc);

    // Light theme auto-adapts dark tool background hex to high-lightness pastel tint.
    ubyte r = 13, g = 17, b = 25;
    adaptBgRgbForTheme(r, g, b, HelpTheme.light);
    assert(r >= 230 && g >= 230 && b >= 230);

    // Env-driven depth detection: 256-color and explicit 16-color TERM overrides.
    auto savedMode = environment.get("PROHELP_COLOR_MODE", "");
    auto savedPlushMode = environment.get("PLUSH_COLOR_MODE", "");
    auto savedTerm = environment.get("TERM", "");
    auto savedCt = environment.get("COLORTERM", "");
    auto savedWt = environment.get("WT_SESSION", "");
    scope (exit) {
        if (savedMode.length) environment["PROHELP_COLOR_MODE"] = savedMode; else environment.remove("PROHELP_COLOR_MODE");
        if (savedPlushMode.length) environment["PLUSH_COLOR_MODE"] = savedPlushMode; else environment.remove("PLUSH_COLOR_MODE");
        if (savedTerm.length) environment["TERM"] = savedTerm; else environment.remove("TERM");
        if (savedCt.length) environment["COLORTERM"] = savedCt; else environment.remove("COLORTERM");
        if (savedWt.length) environment["WT_SESSION"] = savedWt; else environment.remove("WT_SESSION");
    }

    environment.remove("PROHELP_COLOR_MODE");
    environment.remove("PLUSH_COLOR_MODE");
    environment.remove("COLORTERM");
    environment.remove("WT_SESSION");
    environment["TERM"] = "xterm-256color";
    assert(detectEnabledColorDepth() == ColorDepth.ansi256);
    auto p256 = resolvePalette(true, "#0D1119");
    assert(p256.bg.startsWith("\033[48;5;"), p256.bg);
    assert(!p256.bg.canFind("48;2;"));

    environment["TERM"] = "vt100";
    assert(detectEnabledColorDepth() == ColorDepth.ansi16);
    assert(resolvePalette(true, "#0D1119").bg == "");

    environment["TERM"] = "xterm-256color";
    environment["PROHELP_COLOR_MODE"] = "256";
    auto painted = paintSurfaceText("hello\nworld\n", "#0D1119", true);
    assert(painted.canFind("\033[48;5;") && painted.canFind("\033[24m\033[K\033[0m\n"), painted);

    environment["PROHELP_COLOR_MODE"] = "16";
    auto unpainted16 = paintSurfaceText("hello\n", "#0D1119", true);
    assert(unpainted16 == "hello\n", unpainted16);
    assert(!paintSurfaceText("hello\n", "#0D1119", false).canFind("\033["), "non-TTY must stay plain");

    environment["PROHELP_COLOR_MODE"] = "truecolor";
    auto wLightCustom = paintSurfaceLines(["hi"], "#0D1119", true);
    assert(wLightCustom.length == 1 && wLightCustom[0].canFind("\033[48;2;"), wLightCustom[0]);
}
