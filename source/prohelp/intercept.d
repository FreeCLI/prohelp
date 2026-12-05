module prohelp.intercept;

import std.stdio;
import std.string;
import std.conv;
import std.array;
import std.algorithm;
import std.file;
import prohelp.config;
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

// First-pass CLI Argument Interceptor
public bool intercept(string[] args, InterceptConfig config = InterceptConfig.init) {
    if (args.length < 2) return false;

    prepareConsoleOutput();

    string trigger = args[1].toLower();

    bool matched = false;
    string configSuffix = "";

    string[] baseTriggers = ["?", "help", "--help", "-h", "--?"];
    foreach (t; baseTriggers) {
        if (trigger == t) {
            matched = true;
            break;
        } else if (trigger.startsWith(t ~ ":")) {
            matched = true;
            configSuffix = trigger[t.length + 1 .. $];
            break;
        }
    }

    if (!matched) return false;

    Command cmd;
    try {
        if (config.isConfigured) {
            cmd = loadCommand(config);
        } else {
            string schemaPath = "help.sdl";
            if (!exists(schemaPath)) {
                stderr.writeln("prohelp error: Mandatory schema file '" ~ schemaPath ~ "' was not found in the current directory.");
                return true;
            }
            cmd = parseHelpSDL(schemaPath);
        }
    } catch (Exception e) {
        stderr.writeln(e.msg);
        return true;
    }

    fillEmbeddedShellHelp(cmd);

    string schemaLabel = config.isConfigured
        ? (config.schemaLabel.length > 0 ? config.schemaLabel : "help.sdl")
        : "help.sdl";
    warnMissingCommandMetadata(cmd, schemaLabel, isStdoutTTY());

    string localeCode = getSystemLocale();
    auto suffix = parseHelpSuffix(configSuffix);
    bool useTUI = suffix.interactive;
    // Provisional (2026-12-05): `pane` forces the single-pane viewport (`?:i,pane`).
    bool forceSinglePane = suffix.forceSinglePane;

    if (suffix.listLocales) {
        writeln("Available translations in " ~ schemaLabel ~ ":");
        writeln("  - en (Default English)");
        foreach (lang; cmd.locales.keys) {
            writeln("  - " ~ lang);
        }
        return true;
    }
    if (suffix.locale.length)
        localeCode = suffix.locale;

    string[] path;
    bool dumpSubtree = false;

    for (size_t i = 2; i < args.length; i++) {
        string token = args[i].strip();
        if (token == "*" || token == "all") {
            dumpSubtree = true;
        } else {
            path ~= token;
        }
    }

    path = normalizeTopicArgs(path);

    if (path.length == 1 && path[0] == "?") {
        writeln("Available languages in " ~ schemaLabel ~ ":");
        writeln("  - en (English / Fallback)");
        foreach (lang; cmd.locales.keys) {
            writeln("  - " ~ lang);
        }
        return true;
    }

    if (localeCode != "en" && (localeCode in cmd.locales) is null) {
        localeCode = "en";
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
        if (!invokedAsHelpWrapper()) {
            warnIfHelpWrapperMissing(isStdoutTTY());
        }
    } else if (!crossInitial) {
        targetSection = cmd.findSection(path);
        if (targetSection is null) {
            writefln("prohelp error: Category path '%s' not found.", path.join(" > "));
            return true;
        }
    }

    bool windowMode = useTUI && isStdoutTTY() && !forceSinglePane;
    if (crossInitial && !windowMode) {
        writefln("prohelp error: Category path '%s' not found.", directCross.display());
        return true;
    }

    if (useTUI && isStdoutTTY()) {
        if (forceSinglePane)
            launchInteractiveTUI(cmd, path, localeCode);
        else
            launchWindowTUI(cmd, path, localeCode);
    } else {
        bool color = isStdoutTTY();

        if (dumpSubtree) {
            printSubtreeRecursive(cmd, targetSection, path, localeCode, color);
        } else {
            string box = renderSectionBox(cmd, targetSection, path, localeCode, color);
            write(maybeAsciiBoxes(box));
            stdout.flush();
        }
    }

    return true;
}

/**
 * Suffix after `?:`. `pane` is provisional: with interactive mode it forces
 * the single-pane viewport (`?:i,pane`). Nested windows are the default.
 */
private struct HelpSuffix {
    bool interactive;
    bool forceSinglePane;
    bool listLocales;
    string locale;
}

private HelpSuffix parseHelpSuffix(string configSuffix) {
    HelpSuffix s;
    if (!configSuffix.length)
        return s;
    foreach (opt; configSuffix.split(",")) {
        opt = opt.strip().toLower();
        if (!opt.length)
            continue;
        if (opt == "i" || opt == "interactive" || opt == "viewport" || opt == "tui")
            s.interactive = true;
        else if (opt == "text" || opt == "txt" || opt == "static")
            s.interactive = false;
        else if (opt == "pane")
            s.forceSinglePane = true;
        else if (opt == "?")
            s.listLocales = true;
        else
            s.locale = opt;
    }
    return s;
}

unittest {
    auto nested = parseHelpSuffix("i");
    assert(nested.interactive);
    assert(!nested.forceSinglePane);

    auto pane = parseHelpSuffix("i,pane");
    assert(pane.interactive && pane.forceSinglePane);

    auto swapped = parseHelpSuffix("pane,i");
    assert(swapped.interactive && swapped.forceSinglePane);

    auto text = parseHelpSuffix("i,text");
    assert(!text.interactive);

    auto loc = parseHelpSuffix("de,i");
    assert(loc.interactive && loc.locale == "de");

    auto list = parseHelpSuffix("?");
    assert(list.listLocales);
}

private void printSubtreeRecursive(Command cmd, Section sec, string[] path, string localeCode, bool enableColor) {
    string box = renderSectionBox(cmd, sec, path, localeCode, enableColor);
    write(maybeAsciiBoxes(box));
    stdout.flush();

    foreach (sub; sec.subsections) {
        printSubtreeRecursive(cmd, sub, path ~ sub.name, localeCode, enableColor);
    }
}
