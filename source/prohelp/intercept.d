module prohelp.intercept;

import std.stdio;
import std.string;
import std.conv;
import std.array;
import std.algorithm;
import std.file;
import std.path : baseName, stripExtension;
import prohelp.config;
import prohelp.jsonhelp;
import prohelp.parser;
import prohelp.renderer;
import prohelp.locale;
import prohelp.pager;
import prohelp.windowtui;
import prohelp.topicpath;
import prohelp.embedded;
import prohelp.registration;
import prohelp.nudge;
import prohelp.console;
import prohelp.compatibility;
import prohelp.switchpath;

enum HelpMode {
    none,
    text,
    interact,
    pane,
    json
}

struct HelpClassification {
    bool matched;
    string error;
    HelpMode mode;
    string modeName;
    string lang;
    string deprecation;
    string[] path;
    bool dumpSubtree;
    bool listLanguages;
    bool listLocales;
}

/// True when `intercept` will consume this argv (including usage errors).
bool isHelpInvocation(string[] args) {
    return classifyHelpArgs(args).matched;
}

enum InterceptKind {
    /// Not a help invocation. The caller keeps parsing.
    pass,
    /// Help was written to stdout. Exit 0.
    shown,
    /// Usage error was written to stderr. Exit 2 (CH-16, CH-18, CH-27).
    usageError
}

struct InterceptResult {
    InterceptKind kind;

    bool consumed() const {
        return kind != InterceptKind.pass;
    }

    int exitCode() const {
        return kind == InterceptKind.usageError ? 2 : 0;
    }
}

/**
 * Render help, or report a usage error.
 * `intercept` still returns whether the argv was consumed, including errors,
 * so older `if (intercept(args)) return;` callers keep compiling.
 * Those callers exit 0 on a usage error. Use this result when the process
 * should exit 2.
 */
public InterceptResult interceptHelp(string[] args, InterceptConfig config = InterceptConfig.init) {
    auto cls = classifyHelpArgs(args);
    if (!cls.matched)
        return InterceptResult(InterceptKind.pass);

    prepareConsoleOutput();

    if (cls.deprecation.length)
        stderr.writeln(cls.deprecation);
    if (cls.error.length) {
        stderr.writeln(cls.error);
        return InterceptResult(InterceptKind.usageError);
    }

    Command cmd;
    try {
        if (config.isConfigured) {
            cmd = loadCommand(config);
        } else {
            string schemaPath = "help.sdl";
            if (!exists(schemaPath)) {
                stderr.writeln("error: help document 'help.sdl' was not found");
                stderr.writeln(seeLine(invocationName(args)));
                return InterceptResult(InterceptKind.usageError);
            }
            cmd = parseHelpSDL(schemaPath);
        }
    } catch (Exception e) {
        stderr.writeln(e.msg);
        return InterceptResult(InterceptKind.usageError);
    }

    fillEmbeddedShellHelp(cmd);
    ensureCompatibilityTopic(cmd);

    string schemaLabel = config.isConfigured
        ? (config.schemaLabel.length > 0 ? config.schemaLabel : "help.sdl")
        : "help.sdl";
    warnMissingCommandMetadata(cmd, schemaLabel, isStdoutTTY());

    if (cls.listLocales) {
        writeln("Available translations in " ~ schemaLabel ~ ":");
        writeln("  - en (Default English)");
        foreach (lang; cmd.locales.keys)
            writeln("  - " ~ lang);
        return InterceptResult(InterceptKind.shown);
    }

    string[] localeKeys;
    foreach (k; cmd.locales.keys)
        localeKeys ~= k;
    bool warnFallback;
    string requested = cls.lang.length ? cls.lang : getSystemLocale();
    string localeCode = resolveHelpLocale(requested, localeKeys, cls.lang.length > 0, warnFallback);
    if (cls.lang.length && warnFallback)
        stderr.writeln("notice: no '" ~ cls.lang ~ "' help; showing English");
    else if (cls.lang.length) {
        auto norm = normalizeLocaleCode(cls.lang);
        if (norm != localeCode && localeCode != "en")
            stderr.writeln("notice: no '" ~ cls.lang ~ "' help; showing " ~ localeCode);
    }

    string[] path = normalizeTopicArgs(cls.path);

    if (path.length == 1 && path[0] == "?") {
        writeln("Available languages in " ~ schemaLabel ~ ":");
        writeln("  - en (English / Fallback)");
        foreach (lang; cmd.locales.keys)
            writeln("  - " ~ lang);
        return InterceptResult(InterceptKind.shown);
    }

    TopicPath directCross;
    bool crossInitial = false;
    if (path.length == 1) {
        directCross = parseTopicTarget(path[0]);
        if (directCross.tool.length)
            crossInitial = true;
    }

    Section targetSection;
    if (path.length == 0) {
        auto rootSec = new Section();
        rootSec.name = cmd.name;
        rootSec.summary = cmd.summary;
        rootSec.content = cmd.description;
        rootSec.subsections = cmd.sections;
        targetSection = rootSec;
        if (!invokedAsHelpWrapper())
            warnIfHelpWrapperMissing(isStdoutTTY());
    } else if (!crossInitial) {
        targetSection = cmd.findSection(path);
        if (targetSection is null) {
            writeUnknownPath(cmd, args, path);
            return InterceptResult(InterceptKind.usageError);
        }
    }

    bool useTUI = cls.mode == HelpMode.interact || cls.mode == HelpMode.pane;
    bool forceSinglePane = cls.mode == HelpMode.pane;
    bool windowMode = useTUI && isStdoutTTY() && !forceSinglePane;
    if (crossInitial && !windowMode) {
        writeUnknownPath(cmd, args, [directCross.display()]);
        return InterceptResult(InterceptKind.usageError);
    }

    if (cls.mode == HelpMode.json) {
        writeln(renderHelpJson(cmd, path, localeCode));
        stdout.flush();
        return InterceptResult(InterceptKind.shown);
    }

    if (useTUI && isStdoutTTY()) {
        if (forceSinglePane)
            launchInteractiveTUI(cmd, path, localeCode);
        else
            launchWindowTUI(cmd, path, localeCode);
    } else {
        bool color = isStdoutTTY();
        if (cls.dumpSubtree)
            printSubtreeRecursive(cmd, targetSection, path, localeCode, color);
        else {
            string box = renderSectionBox(cmd, targetSection, path, localeCode, color);
            write(maybeAsciiBoxes(box));
            stdout.flush();
        }
    }

    return InterceptResult(InterceptKind.shown);
}

/// Consumed help, including usage errors. Prefer `interceptHelp` for the exit code.
public bool intercept(string[] args, InterceptConfig config = InterceptConfig.init) {
    return interceptHelp(args, config).consumed;
}

HelpClassification classifyHelpArgs(string[] args) {
    HelpClassification r;
    if (args.length < 2)
        return r;

    bool sawTrigger;
    bool sawMode;
    bool sawLang;
    string langError;
    string[] pending;
    string[] unknownSwitches;
    bool pendingDump;
    string tool = invocationName(args);

    size_t i = 1;
    while (i < args.length) {
        auto tok = args[i];
        i++;
        if (!tok.length)
            continue;
        auto low = tok.toLower();

        if (isEmptyModeToken(low)) {
            r.matched = true;
            r.error = "error: empty help mode after '/'\n" ~ modesLine();
            return r;
        }

        if (low == ":" || low == "::") {
            if (low == "::") {
                if (sawTrigger)
                    r.path ~= args[i .. $];
                break;
            }
            if (i < args.length) {
                if (sawTrigger)
                    r.path ~= args[i];
                i++;
            }
            continue;
        }

        if (isGluedHelpKey(tok)) {
            // Provisional (CH-27): glued `?i` warns and still opens help for this release.
            if (sawTrigger) {
                r.matched = true;
                r.error = twoTriggers(tool);
                return r;
            }
            sawTrigger = true;
            r.deprecation = deprecationLine(tok, gluedReplacement(tok));
            auto key = tok[1 .. $].toLower();
            HelpMode gluedMode;
            if (lookupMode(key, gluedMode)) {
                sawMode = true;
                r.mode = gluedMode;
                r.modeName = key;
            } else if (modeKeyLooksLikeLanguage(key)) {
                if (!sawLang) {
                    sawLang = true;
                    r.lang = key;
                }
            } else {
                r.matched = true;
                r.error = unknownModeMessage(tool, key);
                return r;
            }
            continue;
        }

        string suffix;
        if (splitColonTrigger(tok, suffix)) {
            if (sawTrigger) {
                r.matched = true;
                r.error = twoTriggers(tool);
                return r;
            }
            sawTrigger = true;
            if (!applyDeprecatedSuffix(tool, tok, suffix, sawMode, sawLang, r))
                return r;
            continue;
        }

        if (low == "?" || low == "help" || low == "--?" || low == "-h" || low == "--help") {
            if (sawTrigger) {
                r.matched = true;
                r.error = twoTriggers(tool);
                return r;
            }
            sawTrigger = true;
            continue;
        }

        if (low == "*" || low == "all") {
            pendingDump = true;
            continue;
        }

        auto sp = parseSlashToken(tok);
        if (sp.kind == SlashKind.dottedValue || sp.kind == SlashKind.quotedHyphen) {
            auto text = sp.valueText;
            if (sawTrigger)
                r.path ~= text;
            else
                pending ~= text;
            continue;
        }
        if (sp.kind == SlashKind.valueEscape && sp.valueText.length) {
            if (sawTrigger)
                r.path ~= sp.valueText;
            else
                pending ~= sp.valueText;
            continue;
        }

        if (sp.kind == SlashKind.legacyDash) {
            if (sp.segments.length == 1 && sp.segments[0].toLower() == "help" && !sp.hasEquals) {
                if (sawTrigger) {
                    r.matched = true;
                    r.error = twoTriggers(tool);
                    return r;
                }
                sawTrigger = true;
                continue;
            }
            if (sp.segments.length && sp.segments[0].toLower() == "help") {
                r.matched = true;
                r.error = "error: invalid option '" ~ tok ~ "'\n  use: -help"
                    ~ (sp.segments.length > 1 ? "/" ~ sp.segments[1] : "")
                    ~ "\n" ~ seeLine(tool);
                return r;
            }
            if (sawTrigger) {
                r.matched = true;
                r.error = "error: unknown option '" ~ tok ~ "'\n" ~ seeLine(tool);
                return r;
            }
            unknownSwitches ~= tok;
            continue;
        }

        if (sp.kind == SlashKind.switchPath && sp.segments.length) {
            auto head = sp.segments[0].toLower();
            if (head == "lang") {
                if (sp.hasEquals) {
                    setLang(langError, "error: invalid option '-lang=" ~ sp.equalsValue
                        ~ "': hyphen switches take a space-separated value\n  write: -lang " ~ sp.equalsValue);
                    continue;
                }
                if (sp.segments.length != 1) {
                    setLang(langError, "error: invalid option '" ~ tok
                        ~ "': hyphen switches take a space-separated value\n  write: -lang de");
                    continue;
                }
                if (sawLang) {
                    setLang(langError, "error: option '-lang' given twice");
                    continue;
                }
                if (i >= args.length || looksLikeBareSwitch(args[i])) {
                    setLang(langError, "error: option '-lang' needs a language code\n" ~ seeLine(tool));
                    continue;
                }
                auto nxt = args[i];
                i++;
                if (nxt == ":") {
                    if (i >= args.length || looksLikeBareSwitch(args[i])) {
                        setLang(langError, "error: option '-lang' needs a language code\n" ~ seeLine(tool));
                        continue;
                    }
                    nxt = args[i];
                    i++;
                }
                if (nxt.startsWith("./"))
                    nxt = nxt[2 .. $];
                else if (nxt.startsWith(".\\"))
                    nxt = nxt[2 .. $];
                if (nxt.length >= 2 && nxt[0] == '"' && nxt[$ - 1] == '"')
                    nxt = nxt[1 .. $ - 1];
                string why;
                if (!acceptOutputLangCode(nxt, why)) {
                    if (why == "codeset")
                        setLang(langError, "error: invalid language code '" ~ nxt
                            ~ "': no codeset or modifier\n  write: en_us, en-US or enus");
                    else
                        setLang(langError, "error: invalid language code '" ~ nxt
                            ~ "'\n  write: en_us, en-US or enus");
                    continue;
                }
                r.lang = nxt;
                sawLang = true;
                continue;
            }
            if (head == "h") {
                if (sp.segments.length == 1 && !sp.hasEquals) {
                    if (sawTrigger) {
                        r.matched = true;
                        r.error = twoTriggers(tool);
                        return r;
                    }
                    sawTrigger = true;
                    continue;
                }
                r.matched = true;
                r.error = "error: invalid option '" ~ tok ~ "': a one-letter option takes no '/key'\n  use: "
                    ~ hModeHint(sp);
                return r;
            }
            if (head == "help") {
                if (sp.hasEquals) {
                    r.matched = true;
                    r.error = "error: invalid option '" ~ tok
                        ~ "': hyphen switches take a space-separated value\n  write: -help/interact";
                    return r;
                }
                if (sawTrigger) {
                    r.matched = true;
                    if (sawMode && sp.segments.length == 2)
                        applyModeKey(tool, tok, sp.segments[1], sawMode, r);
                    else
                        r.error = twoTriggers(tool);
                    return r;
                }
                sawTrigger = true;
                if (sp.segments.length == 1)
                    continue;
                if (sp.segments.length != 2) {
                    r.matched = true;
                    r.error = "error: unknown help mode in '" ~ tok ~ "'\n" ~ seeLine(tool);
                    return r;
                }
                if (!applyModeKey(tool, tok, sp.segments[1], sawMode, r))
                    return r;
                continue;
            }
            if (sawTrigger) {
                r.matched = true;
                r.error = "error: unknown option '" ~ tok ~ "'\n" ~ seeLine(tool);
                return r;
            }
            unknownSwitches ~= tok;
            continue;
        }

        if (sp.kind == SlashKind.topic && sp.segments.length && sp.segments[0].toLower() == "help") {
            if (sawTrigger) {
                r.matched = true;
                if (sawMode && sp.segments.length == 2)
                    applyModeKey(tool, tok, sp.segments[1], sawMode, r);
                else
                    r.error = twoTriggers(tool);
                return r;
            }
            sawTrigger = true;
            if (sp.segments.length != 2) {
                r.matched = true;
                r.error = "error: unknown help mode in '" ~ tok ~ "'\n" ~ seeLine(tool);
                return r;
            }
            if (!applyModeKey(tool, tok, sp.segments[1], sawMode, r))
                return r;
            continue;
        }

        if (sp.kind == SlashKind.topic) {
            if (sawTrigger)
                r.path ~= sp.segments;
            else
                pending ~= sp.segments;
            continue;
        }

        if (sawTrigger)
            r.path ~= tok;
        else
            pending ~= tok;
    }

    if (!sawTrigger)
        return HelpClassification.init;
    if (langError.length) {
        r.matched = true;
        r.error = langError;
        return r;
    }
    if (unknownSwitches.length) {
        r.matched = true;
        r.error = "error: unknown option '" ~ unknownSwitches[0] ~ "'\n" ~ seeLine(tool);
        return r;
    }
    r.matched = true;
    if (pendingDump)
        r.dumpSubtree = true;
    if (pending.length)
        r.path = pending ~ r.path;
    if (r.path.length == 1 && r.path[0] == "?")
        r.listLanguages = true;
    return r;
}

private void setLang(ref string langError, string msg) {
    if (!langError.length)
        langError = msg;
}

private string invocationName(string[] args) {
    if (!args.length || !args[0].length)
        return "tool";
    auto name = baseName(stripExtension(args[0]));
    return name.length ? name : "tool";
}

private string seeLine(string tool) {
    return "  see: " ~ tool ~ " help";
}

private string modesLine() {
    return "  modes: i, interact, text, json";
}

private string twoTriggers(string tool) {
    return "error: more than one help trigger\n" ~ seeLine(tool);
}

private string deprecationLine(string tok, string replacement) {
    return "warning: '" ~ tok ~ "' is deprecated and will be removed in the next release\nuse: " ~ replacement;
}

private bool isEmptyModeToken(string low) {
    return low == "help/" || low == "-help/" || low == "--help/";
}

private bool looksLikeBareSwitch(string tok) {
    return tok.length >= 2 && tok[0] == '-' && !(tok.startsWith("./"));
}

private bool isGluedHelpKey(string tok) {
    if (tok.length < 2 || tok[0] != '?')
        return false;
    if (tok[1] == ':')
        return false;
    foreach (char c; tok[1 .. $]) {
        bool alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        if (!alpha)
            return false;
    }
    return true;
}

private string gluedReplacement(string tok) {
    auto key = tok[1 .. $].toLower();
    HelpMode mode;
    if (lookupMode(key, mode))
        return replacementFor(mode, "");
    if (modeKeyLooksLikeLanguage(key))
        return "-help -lang " ~ key;
    auto sug = suggestMode(key);
    if (sug.length)
        return "-help/" ~ sug;
    return "-help/interact";
}

private bool splitColonTrigger(string tok, out string suffix) {
    auto idx = tok.indexOf(':');
    if (idx <= 0)
        return false;
    auto head = tok[0 .. idx].toLower();
    if (head != "?" && head != "help" && head != "--help" && head != "-h" && head != "--?")
        return false;
    suffix = tok[idx + 1 .. $];
    return true;
}

private bool applyDeprecatedSuffix(string tool, string tok, string suffix, ref bool sawMode, ref bool sawLang, ref HelpClassification r) {
    bool wantInteract;
    bool wantPane;
    bool wantText;
    bool wantJson;
    bool listLoc;
    string lang;
    int parts;
    foreach (part; suffix.split(",")) {
        auto opt = part.strip().toLower();
        if (!opt.length)
            continue;
        parts++;
        if (opt == "?") {
            listLoc = true;
            continue;
        }
        if (opt == "i" || opt == "interact" || opt == "interactive") {
            wantInteract = true;
            continue;
        }
        if (opt == "pane") {
            wantPane = true;
            continue;
        }
        if (opt == "text") {
            wantText = true;
            continue;
        }
        if (opt == "json") {
            wantJson = true;
            continue;
        }
        if (opt == "viewport" || opt == "tui" || opt == "txt" || opt == "static") {
            r.matched = true;
            r.error = unknownModeMessage(tool, opt);
            return false;
        }
        if (modeKeyLooksLikeLanguage(opt)) {
            if (lang.length) {
                r.matched = true;
                r.error = "error: option '-lang' given twice\n" ~ seeLine(tool);
                return false;
            }
            lang = opt;
            continue;
        }
        r.matched = true;
        r.error = unknownModeMessage(tool, opt);
        return false;
    }

    bool comboPane = wantInteract && wantPane && !wantText && !wantJson;
    int modes;
    if (comboPane)
        modes = 1;
    else {
        if (wantInteract) modes++;
        if (wantPane) modes++;
        if (wantText) modes++;
        if (wantJson) modes++;
    }
    if (listLoc && (modes > 0 || lang.length)) {
        r.matched = true;
        r.error = "error: unknown help mode in '" ~ tok ~ "'\n" ~ seeLine(tool);
        return false;
    }
    if (modes > 1) {
        r.matched = true;
        r.error = "error: more than one help mode\n  use one of: i, interact, text, json\n" ~ seeLine(tool);
        return false;
    }
    HelpMode mode = HelpMode.none;
    if (comboPane || (wantPane && modes == 1))
        mode = HelpMode.pane;
    else if (wantInteract)
        mode = HelpMode.interact;
    else if (wantText)
        mode = HelpMode.text;
    else if (wantJson)
        mode = HelpMode.json;

    if (modes == 1) {
        if (sawMode) {
            r.matched = true;
            r.error = "error: more than one help mode ('" ~ r.modeName ~ "' and 'more')\n"
                ~ "  use one of: i, interact, text, json\n" ~ seeLine(tool);
            return false;
        }
        sawMode = true;
        r.mode = mode;
        if (mode == HelpMode.pane)
            r.modeName = "pane";
        else if (mode == HelpMode.interact)
            r.modeName = "i";
        else if (mode == HelpMode.text)
            r.modeName = "text";
        else if (mode == HelpMode.json)
            r.modeName = "json";
    }
    if (lang.length) {
        string why;
        if (!acceptOutputLangCode(lang, why)) {
            r.matched = true;
            r.error = "error: invalid language code '" ~ lang ~ "'\n  write: en_us, en-US or enus";
            return false;
        }
        if (sawLang) {
            r.matched = true;
            r.error = "error: option '-lang' given twice\n" ~ seeLine(tool);
            return false;
        }
        sawLang = true;
        r.lang = lang;
    }
    if (listLoc)
        r.listLocales = true;
    auto repl = replacementFor(r.mode, r.lang);
    r.deprecation = deprecationLine(tok, repl);
    return true;
}

private bool applyModeKey(string tool, string tok, string key, ref bool sawMode, ref HelpClassification r) {
    if (key.canFind(',')) {
        r.matched = true;
        r.error = "error: unknown help mode '" ~ key ~ "': a mode key has no commas\n" ~ seeLine(tool);
        return false;
    }
    if (key.canFind('=')) {
        r.matched = true;
        r.error = "error: invalid option '" ~ tok ~ "': hyphen switches take a space-separated value\n  write: -help/interact";
        return false;
    }
    auto low = key.toLower();
    HelpMode mode;
    if (!lookupMode(low, mode)) {
        r.matched = true;
        r.error = unknownModeMessage(tool, key);
        return false;
    }
    if (sawMode) {
        r.matched = true;
        auto a = r.modeName.length ? r.modeName : "help";
        if (a == "pane" || low == "pane")
            r.error = "error: only one help mode is allowed (got '" ~ a ~ "' and '" ~ low ~ "')\n" ~ seeLine(tool);
        else
            r.error = "error: more than one help mode ('" ~ a ~ "' and '" ~ low ~ "')\n"
                ~ "  use one of: i, interact, text, json\n" ~ seeLine(tool);
        return false;
    }
    sawMode = true;
    r.mode = mode;
    r.modeName = low;
    return true;
}

private bool lookupMode(string key, out HelpMode mode) {
    switch (key.toLower()) {
        case "i", "interact", "interactive":
            mode = HelpMode.interact;
            return true;
        case "text":
            mode = HelpMode.text;
            return true;
        case "json":
            mode = HelpMode.json;
            return true;
        case "pane":
            mode = HelpMode.pane;
            return true;
        default:
            mode = HelpMode.none;
            return false;
    }
}

private bool modeKeyLooksLikeLanguage(string key) {
    HelpMode mode;
    if (lookupMode(key, mode))
        return false;
    return looksLikeLanguageCode(key);
}

private string suggestMode(string key) {
    auto low = key.toLower();
    if (low == "viewport" || low == "tui" || low == "interactive")
        return "interact";
    if (low == "txt" || low == "static")
        return "text";
    string[] names = ["interact", "interactive", "text", "json", "pane"];
    string best;
    int bestD = int.max;
    foreach (n; names) {
        auto d = editDistance(low, n);
        if (d < bestD) {
            bestD = d;
            best = n;
        }
    }
    if (best == "interactive")
        best = "interact";
    if (bestD <= 3)
        return best;
    return "";
}

private string unknownModeMessage(string tool, string key) {
    if (key.canFind(','))
        return "error: unknown help mode '" ~ key ~ "': a mode key has no commas\n" ~ seeLine(tool);
    if (modeKeyLooksLikeLanguage(key))
        return "error: unknown help mode '" ~ key ~ "'\n  use: -help -lang " ~ key ~ "\n"
            ~ modesLine() ~ "\n" ~ seeLine(tool);
    auto sug = suggestMode(key);
    auto msg = "error: unknown help mode '" ~ key ~ "'";
    if (sug.length)
        msg ~= "\n  did you mean: " ~ sug;
    return msg ~ "\n" ~ seeLine(tool);
}

private string replacementFor(HelpMode mode, string lang) {
    string s;
    final switch (mode) {
        case HelpMode.none:
            s = "-help";
            break;
        case HelpMode.text:
            s = "-help/text";
            break;
        case HelpMode.interact:
            s = "-help/i";
            break;
        case HelpMode.pane:
            s = "-help/pane";
            break;
        case HelpMode.json:
            s = "-help/json";
            break;
    }
    if (lang.length)
        s ~= " -lang " ~ lang;
    return s;
}

private string hModeHint(SlashToken sp) {
    if (sp.segments.length >= 2) {
        HelpMode mode;
        if (lookupMode(sp.segments[1], mode))
            return replacementFor(mode, "");
        if (modeKeyLooksLikeLanguage(sp.segments[1]))
            return "-help -lang " ~ sp.segments[1];
    }
    return "-help/interact";
}

private int editDistance(string a, string b) {
    int[] prev = new int[b.length + 1];
    int[] curr = new int[b.length + 1];
    foreach (j; 0 .. b.length + 1)
        prev[j] = cast(int) j;
    foreach (i, dchar ca; a) {
        curr[0] = cast(int) i + 1;
        foreach (j, dchar cb; b) {
            int cost = ca == cb ? 0 : 1;
            int del = prev[j + 1] + 1;
            int ins = curr[j] + 1;
            int sub = prev[j] + cost;
            int m = del < ins ? del : ins;
            curr[j + 1] = m < sub ? m : sub;
        }
        prev[] = curr[];
    }
    return prev[b.length];
}

private void writeUnknownPath(Command cmd, string[] args, string[] path) {
    auto tool = invocationName(args);
    string[] names;
    if (path.length <= 1) {
        foreach (s; cmd.sections)
            names ~= s.name;
    } else {
        auto parent = cmd.findSection(path[0 .. $ - 1]);
        if (parent !is null) {
            foreach (s; parent.subsections)
                names ~= s.name;
        }
    }
    auto leaf = path.length ? path[$ - 1] : "";
    auto sug = suggestFrom(leaf, names);
    stderr.writeln("error: unknown help path '" ~ path.join("/") ~ "'");
    if (sug.length)
        stderr.writeln("  did you mean: " ~ sug);
    stderr.writeln(seeLine(tool));
}

private string suggestFrom(string want, string[] names) {
    if (!want.length || !names.length)
        return "";
    auto low = want.toLower();
    string best;
    int bestD = int.max;
    foreach (n; names) {
        auto d = editDistance(low, n.toLower());
        if (d < bestD) {
            bestD = d;
            best = n;
        }
    }
    if (best.length && bestD <= 3)
        return best;
    return "";
}

private void printSubtreeRecursive(Command cmd, Section sec, string[] path, string localeCode, bool enableColor) {
    string box = renderSectionBox(cmd, sec, path, localeCode, enableColor);
    write(maybeAsciiBoxes(box));
    stdout.flush();
    foreach (sub; sec.subsections)
        printSubtreeRecursive(cmd, sub, path ~ sub.name, localeCode, enableColor);
}

unittest {
    foreach (name; ["i", "interact", "interactive", "text", "json", "pane"]) {
        HelpMode mode;
        assert(lookupMode(name, mode), name);
        assert(!modeKeyLooksLikeLanguage(name), name);
        assert(name.length != 2 && name.length != 3, name);
    }
    assert(modeKeyLooksLikeLanguage("de"));
    assert(modeKeyLooksLikeLanguage("en-US"));
    assert(modeKeyLooksLikeLanguage("en_us"));
    assert(modeKeyLooksLikeLanguage("enus"));

    auto plain = classifyHelpArgs(["tool", "commit"]);
    assert(!plain.matched);

    auto help = classifyHelpArgs(["tool", "help", "commit"]);
    assert(help.matched && help.mode == HelpMode.none);
    assert(help.path == ["commit"]);
    assert(!help.deprecation.length);

    auto word = classifyHelpArgs(["tool", "help/interact", "commit/options"]);
    assert(word.matched && word.mode == HelpMode.interact);
    assert(word.path == ["commit", "options"]);

    auto sw = classifyHelpArgs(["tool", "commit", "-help/interactive"]);
    assert(sw.matched && sw.mode == HelpMode.interact);
    assert(sw.path == ["commit"]);
    assert(!sw.deprecation.length);

    auto pane = classifyHelpArgs(["tool", "-help/pane"]);
    assert(pane.matched && pane.mode == HelpMode.pane);

    auto text = classifyHelpArgs(["tool", "help/text"]);
    assert(text.matched && text.mode == HelpMode.text);

    auto json = classifyHelpArgs(["tool", "-help/json"]);
    assert(json.matched && json.mode == HelpMode.json && !json.error.length);

    auto lang = classifyHelpArgs(["tool", "commit", "-lang", "de", "-help/interact"]);
    assert(lang.matched && lang.mode == HelpMode.interact && lang.lang == "de");
    assert(lang.path == ["commit"]);

    auto langFirst = classifyHelpArgs(["tool", "-lang", "en-US", "help", "usage"]);
    assert(langFirst.matched && langFirst.lang == "en-US");
    assert(langFirst.path == ["usage"]);

    auto legacy = classifyHelpArgs(["tool", "--help"]);
    assert(legacy.matched && legacy.mode == HelpMode.none);

    auto q = classifyHelpArgs(["tool", "?"]);
    assert(q.matched && !q.deprecation.length);

    auto old = classifyHelpArgs(["tool", "?:i"]);
    assert(old.matched && old.mode == HelpMode.interact);
    assert(old.deprecation.canFind("?:i"));
    assert(old.deprecation.canFind("deprecated"));
    assert(old.deprecation.canFind("-help/i"));

    auto oldPane = classifyHelpArgs(["tool", "?:i,pane"]);
    assert(oldPane.matched && oldPane.mode == HelpMode.pane);
    assert(oldPane.deprecation.canFind("-help/pane"));

    auto oldLang = classifyHelpArgs(["tool", "?:de"]);
    assert(oldLang.matched && oldLang.lang == "de" && oldLang.mode == HelpMode.none);
    assert(oldLang.deprecation.canFind("-help -lang de"));

    auto oldBoth = classifyHelpArgs(["tool", "?:de,i"]);
    assert(oldBoth.mode == HelpMode.interact && oldBoth.lang == "de");
    assert(oldBoth.deprecation.canFind("-help/i -lang de"));

    auto glued = classifyHelpArgs(["tool", "?i"]);
    assert(glued.matched && !glued.error.length && glued.mode == HelpMode.interact);
    assert(glued.deprecation.canFind("deprecated"));
    assert(glued.deprecation.canFind("-help/i"));

    auto prefix = classifyHelpArgs(["tool", "-help/inter"]);
    assert(prefix.matched && prefix.error.canFind("did you mean: interact"));

    auto locKey = classifyHelpArgs(["tool", "-help/de"]);
    assert(locKey.error.canFind("use: -help -lang de"));
    assert(locKey.error.canFind("unknown help mode 'de'"));

    auto dropped = classifyHelpArgs(["tool", "-help/viewport"]);
    assert(dropped.error.canFind("interact"));

    auto longAlias = classifyHelpArgs(["tool", "help/interactive"]);
    assert(longAlias.matched && longAlias.mode == HelpMode.interact && !longAlias.error.length && !longAlias.deprecation.length);

    auto two = classifyHelpArgs(["tool", "-help/interact", "-help/json"]);
    assert(two.error.canFind("more than one help mode"));
    assert(two.error.canFind("'interact' and 'json'"));

    auto panePair = classifyHelpArgs(["tool", "-help/i", "-help/pane"]);
    assert(panePair.error.canFind("only one help mode is allowed"));
    assert(panePair.error.canFind("'i' and 'pane'"));

    auto hslash = classifyHelpArgs(["tool", "-h/i"]);
    assert(hslash.error.canFind("takes no '/key'"));
    assert(hslash.error.canFind("-help/i"));

    auto eq = classifyHelpArgs(["tool", "-lang=de", "-help"]);
    assert(eq.error.canFind("space-separated"));
    assert(eq.error.canFind("-lang de"));

    auto missing = classifyHelpArgs(["tool", "-help", "-lang"]);
    assert(missing.error.canFind("needs a language code"));

    auto codeset = classifyHelpArgs(["tool", "-help", "-lang", "en_US.UTF-8"]);
    assert(codeset.error.canFind("no codeset or modifier"));

    auto bang = classifyHelpArgs(["tool", "-lang", "xx!", "-help"]);
    assert(bang.error.canFind("invalid language code 'xx!'"));

    auto twice = classifyHelpArgs(["tool", "-help", "-lang", "de", "-lang", "fr"]);
    assert(twice.error.canFind("given twice"));

    auto emptyMode = classifyHelpArgs(["tool", "-help/"]);
    assert(emptyMode.error.canFind("empty help mode"));

    auto comma = classifyHelpArgs(["tool", "-help/i,json"]);
    assert(comma.error.canFind("no commas"));

    auto star = classifyHelpArgs(["tool", "help", "operations", "*"]);
    assert(star.dumpSubtree && star.path == ["operations"]);

    auto passed = interceptHelp(["tool", "commit"]);
    assert(passed.kind == InterceptKind.pass && passed.exitCode == 0);
    assert(!intercept(["tool", "commit"]));

    auto badMode = interceptHelp(["tool", "-help/inter"]);
    assert(badMode.kind == InterceptKind.usageError && badMode.exitCode == 2);
    assert(intercept(["tool", "-help/inter"]));

    auto cfg = InterceptConfig.fromContent(
        "command \"t\" {\n  summary \"s\"\n  description \"d\"\n"
        ~ "  section \"usage\" {\n    summary \"u\"\n    content \"body\"\n  }\n}\n",
        "embedded-unit");
    auto shown = interceptHelp(["t", "-help/text"], cfg);
    assert(shown.kind == InterceptKind.shown && shown.exitCode == 0);
    auto nosuch = interceptHelp(["t", "-help", "nosuch"], cfg);
    assert(nosuch.kind == InterceptKind.usageError && nosuch.exitCode == 2);
    auto js = interceptHelp(["t", "-help/json"], cfg);
    assert(js.kind == InterceptKind.shown && js.exitCode == 0);
}
