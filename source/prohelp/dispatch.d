module prohelp.dispatch;

import std.algorithm;
import std.array;
import std.base64;
import std.conv;
import std.file;
import std.path;
import std.process;
import prohelp.termout;
import std.string;
import prohelp.config;
import prohelp.intercept : interceptHelp;
import prohelp.nudge;
import prohelp.orientation;
import prohelp.parser;
import prohelp.registration;

private string[] pathEntries() {
    version (Windows) {
        return environment.get("PATH", "").split(";").filter!(s => s.length > 0).array;
    } else {
        return environment.get("PATH", "").split(":").filter!(s => s.length > 0).array;
    }
}

private string[] candidateNames(string command) {
    string[] names = [command];
    version (Windows) {
        foreach (ext; environment.get("PATHEXT", ".EXE;.CMD;.BAT").split(";")) {
            if (ext.length) names ~= command ~ ext;
        }
    }
    return names;
}

private string normPathKey(string p) {
    version (Windows) {
        import std.uni : toLower;
        return buildNormalizedPath(p).replace("/", `\`).toLower();
    } else {
        return buildNormalizedPath(p);
    }
}

private bool shimTargetsSelf(string candidatePath, string selfKey) {
    if (!selfKey.length) return false;
    string shimPath = stripExtension(candidatePath) ~ ".shim.kdl";
    try {
        if (!exists(shimPath) || !isFile(shimPath))
            return false;
        string txt = readText(shimPath);
        auto lowTxt = normPathKey(txt.replace(`\\`, `\`));
        return lowTxt.canFind(selfKey);
    } catch (Exception) {
        return false;
    }
}

private string[] resolveAll(string command, bool skipSelf = true) {
    string selfKey;
    if (skipSelf) {
        try {
            selfKey = normPathKey(thisExePath());
        } catch (Exception) {
            selfKey = "";
        }
    }
    string[] found;
    foreach (dir; pathEntries()) {
        foreach (name; candidateNames(command)) {
            auto full = buildPath(dir, name);
            if (!exists(full) || !isFile(full))
                continue;
            auto key = normPathKey(full);
            if (selfKey.length && key == selfKey)
                continue;
            if (selfKey.length && shimTargetsSelf(full, selfKey))
                continue;
            if (!found.map!(a => normPathKey(a)).canFind(key))
                found ~= full;
        }
    }
    return found;
}

private bool commandOnPath(string cmd) {
    return resolveAll(cmd).length > 0;
}

/// Adjacent schema: help.kdl preferred, then help.sdl, then document formats; also parent dir.
string findAdjacentHelpSchema(string binaryPath) {
    string dir = dirName(binaryPath);
    string[] names = [
        "help.kdl", "help.sdl", "help.md", "help.markdown", "help.adoc", "help.asciidoc", "help.cmk"
    ];
    foreach (base; [dir, buildPath(dir, "..")]) {
        foreach (name; names) {
            auto c = buildPath(base, name);
            if (exists(c) && isFile(c)) return c;
        }
        // <cmd>.help.md next to binary (optional authoring style)
        auto stem = baseName(stripExtension(binaryPath));
        foreach (ext; [".help.kdl", ".help.sdl", ".help.md", ".help.adoc", ".help.cmk"]) {
            auto c = buildPath(base, stem ~ ext);
            if (exists(c) && isFile(c)) return c;
        }
    }
    return "";
}

private int runExternal(string[] argv) {
    try {
        return wait(spawnProcess(argv));
    } catch (Exception e) {
        stderr.writeln("prohelp: failed to run ", argv.join(" "), ": ", e.msg);
        return 1;
    }
}

private void printCrosslinks(string command) {
    writeln();
    writeln("See also:");
    writefln("  about %s", command);
    writefln("  info %s", command);
    writefln("  man %s", command);
    writefln("  prohelp help shell-help   # configure shell help wrapper");
    writeln();
}

/// True when launching a desktop GUI terminal window for scrollable shell help is safe.
bool isDesktopGuiAvailable(bool inlineRequested) {
    if (inlineRequested)
        return false;
    if (!isStdoutTTYCompat())
        return false;
    if (environment.get("PROHELP_NO_GUI", "") == "1")
        return false;
    if (environment.get("CI", "").toLower() == "true")
        return false;
    if (environment.get("SSH_CONNECTION", "").length > 0 || environment.get("SSH_TTY", "").length > 0)
        return false;
    version (Windows) {
        return environment.get("SESSIONNAME", "").toLower() != "services";
    } else version (OSX) {
        return true;
    } else {
        return environment.get("DISPLAY", "").length > 0
            || environment.get("WAYLAND_DISPLAY", "").length > 0;
    }
}

private bool isPwshSwitch(string tok) {
    if (tok.length < 2 || tok[0] != '-')
        return false;
    char c1 = tok[1];
    if (!((c1 >= 'A' && c1 <= 'Z') || (c1 >= 'a' && c1 <= 'z')))
        return false;
    foreach (char ch; tok[2 .. $]) {
        bool ok = (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
            || (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
        if (!ok) return false;
    }
    return true;
}

private string psSingleQuote(string s) {
    return "'" ~ s.replace("'", "''") ~ "'";
}

/// Builds a PowerShell script that invokes `Microsoft.PowerShell.Core\Get-Help`
/// directly (bypassing `help`'s `| more` line-by-line pager).
string buildPwshHelpScript(string[] subTopics, bool waitMessage) {
    auto cmd = appender!string();
    cmd.put("Microsoft.PowerShell.Core\\Get-Help");
    foreach (tok; subTopics) {
        cmd.put(" ");
        if (isPwshSwitch(tok))
            cmd.put(tok);
        else
            cmd.put(psSingleQuote(tok));
    }
    auto script = appender!string();
    script.put("$__phW = 100; try { if ($Host.UI.RawUI.WindowSize.Width -gt 40) { $__phW = $Host.UI.RawUI.WindowSize.Width - 2 } } catch {}; ");
    script.put(cmd.data);
    script.put(" | Out-String -Width $__phW | Write-Output");
    if (waitMessage) {
        script.put("; Write-Host ''");
        script.put("; Write-Host 'Full PowerShell help loaded (scroll with mouse wheel; close window or type exit when done).' -ForegroundColor DarkGray");
    }
    return script.data;
}

/// Encodes UTF-8 text as UTF-16LE Base64 for PowerShell `-EncodedCommand`.
string encodeUtf16LeBase64(string text) {
    auto wide = toWide(text);
    auto bytes = new ubyte[wide.length * 2];
    foreach (i, wchar ch; wide) {
        bytes[i * 2] = cast(ubyte)(ch & 0xFF);
        bytes[i * 2 + 1] = cast(ubyte)((ch >> 8) & 0xFF);
    }
    return Base64.encode(bytes).idup;
}

private int runPowerShellHelp(string[] nav) {
    bool inlineMode = false;
    string[] subTopics;
    foreach (tok; nav) {
        if (tok == "--inline" || tok == "-inline") {
            inlineMode = true;
            continue;
        }
        subTopics ~= tok;
    }

    string psExe = findFirstExecutableOnPath("pwsh");
    if (!psExe.length)
        psExe = findFirstExecutableOnPath("powershell");
    if (!psExe.length) {
        stderr.writeln("prohelp: neither `pwsh` nor `powershell` was found on PATH.");
        return 1;
    }

    if (isDesktopGuiAvailable(inlineMode)) {
        string encoded = encodeUtf16LeBase64(buildPwshHelpScript(subTopics, true));
        version (Windows) {
            string wtExe = findFirstExecutableOnPath("wt");
            try {
                if (wtExe.length) {
                    spawnProcess([wtExe, "new-window", "--title", "PowerShell Help",
                        psExe, "-NoProfile", "-NoExit", "-EncodedCommand", encoded]);
                } else {
                    static import std.stdio;
                    spawnProcess([psExe, "-NoProfile", "-NoExit", "-EncodedCommand", encoded],
                        std.stdio.stdin, std.stdio.stdout, std.stdio.stderr, null, Config.detached);
                }
                writeln("Opened full PowerShell help in a new scrollable window (pass --inline to print here).");
                return 0;
            } catch (Exception e) {
                stderr.writeln("prohelp: could not open new window (", e.msg, "); printing inline.");
            }
        }
    }

    string encodedInline = encodeUtf16LeBase64(buildPwshHelpScript(subTopics, false));
    return runExternal([psExe, "-NoProfile", "-NonInteractive", "-EncodedCommand", encodedInline]);
}

private int runShellHelp(string shellName, string[] nav) {
    string low = shellName.toLower();
    if (low == "powershell" || low == "pwsh")
        return runPowerShellHelp(nav);

    version (Windows) {
        if (low == "cmd") {
            auto sysRoot = environment.get("SystemRoot", `C:\Windows`);
            auto cmdExe = buildPath(sysRoot, "System32", "cmd.exe");
            string cmdLine = nav.length ? ("help " ~ nav.join(" ")) : "help";
            return runExternal([cmdExe, "/c", cmdLine]);
        }
    }

    string exe = findFirstExecutableOnPath(low);
    if (!exe.length) {
        stderr.writefln("prohelp: shell '%s' was not found on PATH.", shellName);
        return 1;
    }
    if (low == "bash" || low == "zsh") {
        string arg = nav.length ? ("help " ~ nav.map!(t => "'" ~ t.replace("'", "'\"'\"'") ~ "'").join(" ")) : "help";
        return runExternal([exe, "-c", arg]);
    }
    if (low == "fish") {
        string arg = nav.length ? ("help " ~ nav.join(" ")) : "help";
        return runExternal([exe, "-c", arg]);
    }
    if (low == "nu") {
        string arg = nav.length ? ("help " ~ nav.join(" ")) : "help";
        return runExternal([exe, "-c", arg]);
    }
    return 1;
}

private bool binarySpeaksProhelp(string exePath) {
    try {
        auto r = execute([exePath, "-help/json"], null, Config.suppressConsole, 64 * 1024);
        if (r.status != 0)
            return false;
        auto trimmed = r.output.stripLeft();
        return trimmed.startsWith(`{"name":`);
    } catch (Exception) {
        return false;
    }
}

private void printOwnHelpUsage() {
    writeln("Usage: help <command> [topic...]         # PATH apps, prohelp/man/info");
    writeln("       help powershell|pwsh [topic...]   # scrollable PowerShell Get-Help window (--inline to print here)");
    version (Windows)
        writeln("       help cmd [command]                # Windows cmd.exe native help");
    writeln("       prohelp --as-help <command>");
    writeln();
    writeln("Configure wrapper:  prohelp wrapper install");
    writeln("Learn more:         prohelp help shell-help");
    writeln("Web:                ", shellHelpDocsUrl);
}

/**
 * Dispatcher used by the shell `help` function (`prohelp --as-help`) and
 * optionally the legacy `help` binary. Extends shell help to PATH topics.
 */
public int runAsHelp(string[] topics) {
    auto banner = registrationBannerLine();
    if (banner.length) {
        writeln(banner);
        writeln("Docs: ", shellHelpDocsUrl);
        writeln();
    } else {
        warnIfHelpWrapperMissing(isStdoutTTYCompat());
    }

    if (topics.length == 0 || topics[0].toLower() == "help") {
        printOwnHelpUsage();
        return 0;
    }

    string command = topics[0];
    string lowCmd = command.toLower();
    string[] nav = topics.length > 1 ? topics[1 .. $] : [];

    // Explicit shell native help routing (`help powershell`, `help pwsh`, `help cmd`, ...).
    if (lowCmd == "powershell" || lowCmd == "pwsh" || lowCmd == "cmd"
            || lowCmd == "bash" || lowCmd == "zsh" || lowCmd == "fish" || lowCmd == "nu") {
        return runShellHelp(lowCmd, nav);
    }

    auto matches = resolveAll(command, lowCmd == "help");
    string chosen = matches.length ? matches[0] : "";

    Orientation orient = tryLoadOrientationNear(chosen, command);
    if (orient is null && chosen.length) {
        auto schema = findAdjacentHelpSchema(chosen);
        if (schema.length) {
            try {
                orient = fromCommand(loadCommand(InterceptConfig.fromFile(schema)));
            } catch (Exception e) {
                stderr.writeln("prohelp: ", e.msg);
            }
        }
    }

    if (chosen.length) {
        auto schema = findAdjacentHelpSchema(chosen);
        if (schema.length) {
            if (orient !is null) write(renderOrientationCard(orient, false));
            string[] helpArgs = [command, "-help"];
            if (nav.length) helpArgs ~= nav;
            auto helpResult = interceptHelp(helpArgs, InterceptConfig.fromFile(schema));
            if (helpResult.exitCode != 0)
                return helpResult.exitCode;
            printCrosslinks(command);
            return 0;
        }

        // ProHelp-enabled executables with embedded schemas (e.g. dubx, prohelp, plush).
        if (binarySpeaksProhelp(chosen)) {
            string[] runArgs = [chosen, "help"] ~ nav;
            return runExternal(runArgs);
        }
    }

    // No prohelp schema registered for this command — nudge a feature request.
    nudgeMissingProhelpDocs(command, chosen, isStdoutTTYCompat());

    if (orient !is null) write(renderOrientationCard(orient));

    if (commandOnPath("info")) {
        if (runExternal(["info", command]) == 0) {
            printCrosslinks(command);
            return 0;
        }
    }
    if (commandOnPath("man")) {
        if (runExternal(["man", command]) == 0) {
            printCrosslinks(command);
            return 0;
        }
    }
    if (chosen.length) {
        writeln("(falling back to ", chosen, " --help)");
        runExternal([chosen, "--help"]);
        printCrosslinks(command);
        return 0;
    }

    stderr.writefln("prohelp: nothing found for '%s'", command);
    printCrosslinks(command);
    return 1;
}

private bool isStdoutTTYCompat() {
    import prohelp.renderer : isStdoutTTY;
    return isStdoutTTY();
}

unittest {
    // PowerShell script builder: bare, topic + switch, quote escaping, footer flag.
    auto bare = buildPwshHelpScript([], false);
    assert(bare.canFind("Microsoft.PowerShell.Core\\Get-Help"));
    assert(bare.canFind("Out-String -Width"));
    assert(!bare.canFind("Full PowerShell help loaded"));

    auto ex = buildPwshHelpScript(["Get-ChildItem", "-Examples"], true);
    assert(ex.canFind("Get-Help 'Get-ChildItem' -Examples"), ex);
    assert(ex.canFind("Full PowerShell help loaded"), ex);

    auto esc = buildPwshHelpScript(["it's a test"], false);
    assert(esc.canFind("'it''s a test'"), esc);

    // UTF-16LE Base64 matches "a" -> [0x61, 0x00] -> "YQA=".
    assert(encodeUtf16LeBase64("a") == "YQA=", encodeUtf16LeBase64("a"));

    // Inline flag always forces GUI off.
    assert(!isDesktopGuiAvailable(true));
}
