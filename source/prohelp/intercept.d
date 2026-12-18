module prohelp.intercept;

import prohelp.termout;
import std.string;
import std.conv;
import std.array;
import std.algorithm;
import std.file;
import std.path : baseName, stripExtension;
import prohelp.blocks;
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
    int page = 1;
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
    // Bare invocation (`args.length < 2`): welcome screen by default, full help if `bare "help"`,
    // or pass through to host if `bare "acts"`.
    if (args.length < 2) {
        string schemaPath = defaultNodeSchemaName(".");
        if (!config.isConfigured && !exists(schemaPath))
            return InterceptResult(InterceptKind.pass);

        prepareConsoleOutput();
        Command cmd;
        try {
            cmd = config.isConfigured ? loadCommand(config) : parseHelpSchema(schemaPath);
        } catch (Exception e) {
            stderr.writeln(e.msg);
            return InterceptResult(InterceptKind.usageError);
        }
        if (config.appVersion.length)
            cmd.appVersion = config.appVersion;
        fillEmbeddedShellHelp(cmd);
        ensureCompatibilityTopic(cmd);

        auto mode = cmd.effectiveBareMode();
        if (mode == "acts")
            return InterceptResult(InterceptKind.pass);

        string[] localeKeys;
        foreach (k; cmd.locales.keys)
            localeKeys ~= k;
        bool warnFallback;
        string localeCode = resolveHelpLocale(getSystemLocale(), localeKeys, false, warnFallback);
        string invoked = args.length && args[0].length ? invocationName(args) : cmd.name;
        if (!invoked.length || invoked == "tool")
            invoked = cmd.name;

        int w, h;
        getTerminalSize(w, h);
        bool tty = isStdoutTTY();
        bool color = shouldUseColor(tty);
        if (mode == "help")
            write(renderLanding(cmd, invoked, localeCode, w, h, tty, color, 1));
        else
            write(renderWelcome(cmd, invoked, localeCode, w, tty, color));
        stdout.flush();
        return InterceptResult(InterceptKind.shown);
    }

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
            string schemaPath = defaultNodeSchemaName(".");
            if (!exists(schemaPath)) {
                stderr.writeln("error: help document 'help.kdl' was not found");
                stderr.writeln(seeLine(invocationName(args)));
                return InterceptResult(InterceptKind.usageError);
            }
            cmd = parseHelpSchema(schemaPath);
        }
    } catch (Exception e) {
        stderr.writeln(e.msg);
        return InterceptResult(InterceptKind.usageError);
    }

    if (config.appVersion.length)
        cmd.appVersion = config.appVersion;
    fillEmbeddedShellHelp(cmd);
    ensureCompatibilityTopic(cmd);

    string schemaLabel = config.isConfigured
        ? (config.schemaLabel.length > 0 ? config.schemaLabel : "help.kdl")
        : "help.kdl";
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
    string invoked = args.length && args[0].length ? invocationName(args) : cmd.name;
    if (!invoked.length || invoked == "tool")
        invoked = cmd.name;

    TopicPath directCross;
    bool crossInitial = false;
    if (path.length == 1) {
        directCross = parseTopicTarget(path[0]);
        if (directCross.tool.length)
            crossInitial = true;
    }

    bool builtinTopics = (path == ["topics"]) && (cmd.findSection(["topics"]) is null);
    bool builtinInfo = (path == ["info"]) && (cmd.findSection(["info"]) is null);
    bool builtinUsage = (path == ["usage"]);

    Section targetSection;
    if (path.length == 0 || builtinUsage) {
        auto rootSec = new Section();
        rootSec.name = cmd.name;
        rootSec.summary = cmd.summary;
        rootSec.content = cmd.description;
        rootSec.subsections = cmd.sections;
        targetSection = rootSec;
    } else if (!crossInitial && !builtinTopics && !builtinInfo) {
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
        int w, h;
        getTerminalSize(w, h);
        bool tty = isStdoutTTY();
        bool color = shouldUseColor(tty);
        if (builtinTopics) {
            write(renderTopics(cmd, invoked, localeCode, w, tty, color));
        } else if (builtinInfo) {
            write(renderInfo(cmd, invoked, localeCode, w, tty, color,
                config.conformsSet, config.conforms));
        } else if (cls.dumpSubtree) {
            if (path.length == 0 || builtinUsage)
                write(renderAll(cmd, invoked, localeCode, w, tty, color,
                    config.conformsSet, config.conforms));
            else
                printSubtreeRecursive(cmd, targetSection, path, invoked, localeCode, w, color);
        } else if (path.length == 0 || builtinUsage) {
            write(renderLanding(cmd, invoked, localeCode, w, h, tty, color, cls.page));
        } else {
            write(renderTopicPage(cmd, targetSection, path, invoked, localeCode, w, h, tty, color, cls.page));
        }
        stdout.flush();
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

        string suffix;
        if (splitColonTrigger(tok, suffix)) {
            r.matched = true;
            r.error = unsupportedColonTriggerMessage(tool, tok, suffix);
            return r;
        }

        if (low == "-h" || low == "--help") {
            if (sawTrigger) {
                r.matched = true;
                r.error = twoTriggers(tool);
                return r;
            }
            sawTrigger = true;
            continue;
        }

        if (low == "help") {
            if (!sawTrigger && pending.length == 0) {
                sawTrigger = true;
                continue;
            }
            if (sawTrigger)
                r.path ~= tok;
            else
                pending ~= tok;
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

        if (sp.kind == SlashKind.endOfOptions) {
            // NS-15: everything after a bare `--` is an operand.
            if (sawTrigger)
                r.path ~= args[i .. $];
            break;
        }
        if (sp.kind == SlashKind.badDash) {
            r.matched = true;
            r.error = "error: invalid option '" ~ tok ~ "': three or more dashes are not an option\n" ~ seeLine(tool);
            return r;
        }

        if (sp.kind == SlashKind.switchPath && sp.segments.length) {
            auto head = sp.segments[0].toLower();
            if (head == "lang") {
                if (sp.hasEquals) {
                    if (sawLang) {
                        setLang(langError, "error: option '-lang' given twice");
                        continue;
                    }
                    string whyEq;
                    if (!acceptOutputLangCode(sp.equalsValue, whyEq)) {
                        setLang(langError, "error: invalid language code '" ~ sp.equalsValue
                            ~ "'\n  write: en_us, en-US or enus");
                        continue;
                    }
                    r.lang = sp.equalsValue;
                    sawLang = true;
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
            if (!sawTrigger && pending.length > 0) {
                pending ~= sp.segments;
                continue;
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
    if (r.path.length) {
        auto last = r.path[$ - 1];
        if (isPositiveDigits(last)) {
            try {
                int p = to!int(last);
                if (p >= 1) {
                    r.page = p;
                    r.path = r.path[0 .. $ - 1];
                }
            } catch (Exception) {
            }
        }
    }
    return r;
}

private bool isPositiveDigits(string s) {
    if (!s.length) return false;
    foreach (c; s)
        if (c < '0' || c > '9') return false;
    return true;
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

private bool isEmptyModeToken(string low) {
    return low == "help/" || low == "-help/" || low == "--help/";
}

private bool looksLikeBareSwitch(string tok) {
    return tok.length >= 2 && tok[0] == '-' && !(tok.startsWith("./"));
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

private string unsupportedColonTriggerMessage(string tool, string tok, string suffix) {
    bool wantInteract;
    bool wantPane;
    bool wantText;
    bool wantJson;
    string lang;
    bool validHint = true;

    foreach (part; suffix.split(",")) {
        auto opt = part.strip().toLower();
        if (!opt.length)
            continue;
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
        if (modeKeyLooksLikeLanguage(opt) && !lang.length) {
            string why;
            if (acceptOutputLangCode(opt, why)) {
                lang = opt;
                continue;
            }
        }
        validHint = false;
        break;
    }

    int modes = (wantInteract && wantPane && !wantText && !wantJson)
        ? 1
        : (wantInteract ? 1 : 0) + (wantPane ? 1 : 0) + (wantText ? 1 : 0) + (wantJson ? 1 : 0);

    if (validHint && modes <= 1) {
        HelpMode mode = HelpMode.none;
        if (wantPane) mode = HelpMode.pane;
        else if (wantInteract) mode = HelpMode.interact;
        else if (wantText) mode = HelpMode.text;
        else if (wantJson) mode = HelpMode.json;
        return "error: '" ~ tok ~ "' is no longer supported\n  use: " ~ replacementFor(mode, lang) ~ "\n" ~ seeLine(tool);
    }
    return "error: '" ~ tok ~ "' is no longer supported\n" ~ seeLine(tool);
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
        names ~= ["topics", "info", "usage"];
        foreach (s; cmd.sections) {
            if (s.listsCommands)
                foreach (sub; s.subsections)
                    names ~= sub.name;
        }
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

private void printSubtreeRecursive(Command cmd, Section sec, string[] path, string invokedAs,
        string localeCode, int width, bool enableColor) {
    write(renderTopicPage(cmd, sec, path, invokedAs, localeCode, width, 100_000, false, enableColor, 1));
    stdout.flush();
    foreach (sub; sec.subsections) {
        write("\n");
        printSubtreeRecursive(cmd, sub, path ~ sub.name, invokedAs, localeCode, width, enableColor);
    }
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
    assert(!q.matched);

    auto qm = classifyHelpArgs(["tool", "--?"]);
    assert(!qm.matched);

    auto old = classifyHelpArgs(["tool", "?:i"]);
    assert(old.matched && old.error.canFind("?:i"));
    assert(old.error.canFind("no longer supported"));
    assert(old.error.canFind("use: -help/i"));

    auto oldPane = classifyHelpArgs(["tool", "?:i,pane"]);
    assert(oldPane.matched && oldPane.error.canFind("use: -help/pane"));

    auto oldLang = classifyHelpArgs(["tool", "?:de"]);
    assert(oldLang.matched && oldLang.error.canFind("use: -help -lang de"));

    auto oldBoth = classifyHelpArgs(["tool", "?:de,i"]);
    assert(oldBoth.matched && oldBoth.error.canFind("use: -help/i -lang de"));

    auto glued = classifyHelpArgs(["tool", "?i"]);
    assert(!glued.matched);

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

    auto eq = classifyHelpArgs(["tool", "--lang=de", "-help"]);
    assert(!eq.error.length && eq.lang == "de");

    auto dblHelp = classifyHelpArgs(["tool", "--help/json"]);
    assert(!dblHelp.error.length && dblHelp.matched);

    auto tripled = classifyHelpArgs(["tool", "---help"]);
    assert(tripled.error.canFind("three or more dashes"));

    auto ended = classifyHelpArgs(["tool", "--", "-help"]);
    assert(!ended.matched);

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

    // Trailing bare `help` is data, not a help trigger (`path add help`).
    auto trailingData = classifyHelpArgs(["path", "add", "help"]);
    assert(!trailingData.matched);

    // Page number parsed from trailing digits.
    auto paged = classifyHelpArgs(["tool", "help", "2"]);
    assert(paged.matched && paged.path.length == 0 && paged.page == 2);
    auto pagedTopic = classifyHelpArgs(["tool", "help", "usage", "3"]);
    assert(pagedTopic.matched && pagedTopic.path == ["usage"] && pagedTopic.page == 3);

    // Bare run behavior: welcome (default), help, and acts.
    assert(interceptHelp(["t"], cfg).kind == InterceptKind.shown);
    auto cfgHelp = InterceptConfig.fromContent(
        "command \"t\" {\n  bare \"help\"\n  summary \"s\"\n  description \"d\"\n"
        ~ "  topic \"usage\" {\n    summary \"u\"\n    content \"body\"\n  }\n}\n",
        "help.kdl");
    assert(interceptHelp(["t"], cfgHelp).kind == InterceptKind.shown);
    auto cfgActs = InterceptConfig.fromContent(
        "command \"t\" {\n  bare \"acts\"\n  summary \"s\"\n  description \"d\"\n"
        ~ "  topic \"usage\" {\n    summary \"u\"\n    content \"body\"\n  }\n}\n",
        "help.kdl");
    assert(interceptHelp(["t"], cfgActs).kind == InterceptKind.pass);
    assert(interceptHelp(["t", "--help"], cfgActs).kind == InterceptKind.shown);
    assert(interceptHelp(["t", "help", "topics"], cfgActs).kind == InterceptKind.shown);
    assert(interceptHelp(["t", "help", "info"], cfgActs).kind == InterceptKind.shown);
}
