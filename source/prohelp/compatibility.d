module prohelp.compatibility;

import prohelp.content;
import prohelp.docmodel;
import prohelp.parser;

import std.algorithm : canFind;
import std.array : appender;
import std.conv : to;
import std.path : baseName;
import std.process : environment;
import std.string;

/**
 * One shell/terminal row derived from a FreeCLI spec version.
 */
public struct DerivedShellRow {
    string target;
    string status;
    string notes;
}

/**
 * Canonical spec tier metadata and its pinned Target Shell & Terminal Matrix.
 */
public struct SpecMatrixInfo {
    string canonicalName;
    string version_;
    string title;
    string shortCode;
    string extendsSpec;
    string buildMeta;
    bool known;
    DerivedShellRow[] derivedShells;
}

public enum EnvCompatStatus {
    fullySupported,
    supportedWithCaveats,
    incompatible
}

public struct ShellEnvSnapshot {
    string shell = "unknown";
    string terminal = "unknown";
    bool isTTY;
    bool isWindows;
    uint winOutputCP;
    string term;
    string msystem;
    bool msysPathConvDisabled;
    bool hasUiProtocol;
    string uiProtocolVersion;
}

public struct EnvFinding {
    EnvCompatStatus severity;
    string specRef;
    string message;
    string remediation;
}

public struct EnvCompatReport {
    ShellEnvSnapshot env;
    EnvCompatStatus status = EnvCompatStatus.fullySupported;
    EnvFinding[] findings;

    string statusLabel() const {
        final switch (status) {
            case EnvCompatStatus.fullySupported: return "Fully supported";
            case EnvCompatStatus.supportedWithCaveats: return "Supported with caveats";
            case EnvCompatStatus.incompatible: return "Incompatibility detected";
        }
    }
}

/// Normalize legacy aliases (`sos` -> `basic`).
public string canonicalSpecName(string name) {
    auto low = name.strip().toLower();
    if (low == "sos")
        return "basic";
    return low;
}

public string specDisplayTitle(string name) {
    switch (canonicalSpecName(name)) {
        case "basic": return "FreeCLI Basic";
        case "extended": return "FreeCLI Extended";
        case "frontier": return "FreeCLI Frontier";
        case "shims": return "FreeCLI Shims";
        case "service": return "FreeCLI Service";
        default: return name;
    }
}

public SpecMatrixInfo lookupSpecMatrix(string name, string version_) {
    auto canon = canonicalSpecName(name);
    SpecMatrixInfo info;
    info.canonicalName = canon;
    info.version_ = version_.strip();
    info.title = specDisplayTitle(canon);
    info.known = true;

    switch (canon) {
        case "basic":
            info.shortCode = "FC-B";
            info.buildMeta = "+fcli-basic." ~ (info.version_.length ? info.version_ : "1.0");
            info.derivedShells = [
                DerivedShellRow("bash 5.x", "Supported", "POSIX pipes & argv"),
                DerivedShellRow("zsh 5.9+", "Supported", "POSIX pipes & argv"),
                DerivedShellRow("pwsh 7.x", "Supported", "UTF-8 no-BOM defaults"),
                DerivedShellRow("PowerShell 5.1", "Caveat", "UTF-8/ANSI redirection hazard (TE-1, TE-2)"),
                DerivedShellRow("cmd", "Supported", "Flat argv; use --help/interact"),
                DerivedShellRow("fish 3+", "Supported", "POSIX pipes & argv"),
                DerivedShellRow("nu 0.100+", "Supported", "Structured/plain fallback"),
                DerivedShellRow("plush 0.5+", "Supported", "Cross-shell lowering"),
            ];
            break;
        case "extended":
            info.shortCode = "FC-E";
            info.extendsSpec = "basic 1.0.0";
            info.buildMeta = "+fcli-ext." ~ (info.version_.length ? info.version_ : "1.0");
            info.derivedShells = [
                DerivedShellRow("Windows Terminal", "Supported", "OSC 8 hyperlinks & TrueColor"),
                DerivedShellRow("iTerm2 / kitty / WezTerm", "Supported", "OSC 8 hyperlinks & TrueColor"),
                DerivedShellRow("VTE / VS Code terminal", "Supported", "OSC 8 hyperlinks & TrueColor"),
                DerivedShellRow("plush 0.5+ / open-terminal", "Supported", "FREECLI_UI_PROTOCOL=1 Component Output & resize reflow"),
            ];
            break;
        case "frontier":
            info.shortCode = "FC-F";
            info.extendsSpec = "extended 1.0.0";
            info.buildMeta = "+fcli-frontier." ~ (info.version_.length ? info.version_ : "0.1");
            info.derivedShells = [
                DerivedShellRow("plush 0.5+ frontier mode", "Supported", "Typed AST, IL-* input language, schema hints"),
                DerivedShellRow("Schema-first --help/json tools", "Supported", "Structured introspection & lowering to Basic"),
            ];
            break;
        case "shims":
            info.shortCode = "FC-S";
            info.buildMeta = "+fcli-shims." ~ (info.version_.length ? info.version_ : "1.0");
            info.derivedShells = [
                DerivedShellRow("~/.local/bin native dispatch", "Supported", "SH-1..SH-17 signed stub & KDL manifest"),
            ];
            break;
        case "service":
            info.shortCode = "FC-V";
            info.buildMeta = "+fcli-svc." ~ (info.version_.length ? info.version_ : "1.0");
            info.derivedShells = [
                DerivedShellRow("Multi-instance manager", "Supported", "SM-1..SM-15 lifecycle & status contract"),
            ];
            break;
        default:
            info.known = false;
            info.shortCode = "FC";
            info.buildMeta = "";
            break;
    }
    return info;
}

/// Pure, deterministic environment snapshot builder (testable on any host).
public ShellEnvSnapshot detectCurrentShellEnv(const string[string] env, bool isTTY, uint winOutputCP, bool isWindows) {
    string get(string key) {
        if (auto p = key in env)
            return *p;
        return "";
    }

    ShellEnvSnapshot snap;
    snap.isTTY = isTTY;
    snap.isWindows = isWindows;
    snap.winOutputCP = winOutputCP;
    snap.term = get("TERM");
    snap.msystem = get("MSYSTEM");
    snap.msysPathConvDisabled = get("MSYS_NO_PATHCONV").length > 0 || get("MSYS2_ARG_CONV_EXCL").length > 0;
    snap.uiProtocolVersion = get("FREECLI_UI_PROTOCOL");
    snap.hasUiProtocol = snap.uiProtocolVersion.length > 0;

    // Shell detection (most specific marker first).
    auto psChannel = get("POWERSHELL_DISTRIBUTION_CHANNEL");
    auto psModulePath = get("PSModulePath").toLower();
    if (get("PLUSH_SESSION").length > 0 || get("FREECLI_UI_PROTOCOL").length > 0) {
        snap.shell = "plush";
    } else if (get("NU_VERSION").length > 0) {
        snap.shell = "nushell";
    } else if (snap.msystem.length > 0 || get("MINGW_PREFIX").length > 0) {
        snap.shell = "git-bash";
    } else if (psChannel.length > 0) {
        snap.shell = "pwsh";
    } else if (get("ZSH_VERSION").length > 0) {
        snap.shell = "zsh";
    } else if (get("BASH_VERSION").length > 0) {
        snap.shell = "bash";
    } else if (get("FISH_VERSION").length > 0) {
        snap.shell = "fish";
    } else if (isWindows && psModulePath.canFind("windowspowershell")
            && !get("WT_SESSION").length
            && !get("PLUSH_SESSION").length
            && !get("NU_VERSION").length) {
        snap.shell = "powershell-5.1";
    } else if (get("SHELL").length > 0) {
        snap.shell = baseName(get("SHELL")).toLower();
    } else if (isWindows && get("COMSPEC").length > 0) {
        snap.shell = "cmd";
    } else {
        snap.shell = "unknown";
    }

    // Terminal detection.
    if (!isTTY) {
        snap.terminal = "non-tty";
    } else if (get("WT_SESSION").length > 0) {
        snap.terminal = "windows-terminal";
    } else if (get("TERM_PROGRAM") == "vscode") {
        snap.terminal = "vscode";
    } else if (get("KITTY_WINDOW_ID").length > 0) {
        snap.terminal = "kitty";
    } else if (get("WEZTERM_EXECUTABLE").length > 0) {
        snap.terminal = "wezterm";
    } else if (get("TERM_PROGRAM") == "iTerm.app") {
        snap.terminal = "iterm2";
    } else if (get("VTE_VERSION").length > 0) {
        snap.terminal = "vte";
    } else if (isWindows) {
        snap.terminal = "conhost";
    } else if (snap.term.length > 0) {
        snap.terminal = snap.term;
    } else {
        snap.terminal = "unknown";
    }

    return snap;
}

/// Live shell and terminal environment snapshot.
public ShellEnvSnapshot detectCurrentShellEnv() {
    import prohelp.renderer : isStdoutTTY;

    string[string] env;
    try {
        foreach (k, v; environment.toAA())
            env[k] = v;
    } catch (Exception) {
    }

    bool tty = isStdoutTTY();
    uint cp = 0;
    bool isWin = false;
    version (Windows) {
        import core.sys.windows.windows : GetConsoleOutputCP;
        isWin = true;
        cp = GetConsoleOutputCP();
    }
    return detectCurrentShellEnv(env, tty, cp, isWin);
}

/// Evaluate declared specs against the active shell/terminal environment.
/// Emits `incompatible` findings ONLY for real incompatibilities; emits
/// `supportedWithCaveats` (non-blocking, hidden from bare welcome output)
/// when an upper-tier spec gracefully falls back to Basic.
public EnvCompatReport evaluateEnvironmentCompatibility(const SpecClaim[] specs, const ShellEnvSnapshot env) {
    EnvCompatReport report;
    report.env = env;

    bool hasExtended = false;
    bool hasFrontier = false;
    foreach (sc; specs) {
        auto c = canonicalSpecName(sc.name);
        if (c == "extended") hasExtended = true;
        if (c == "frontier") {
            hasFrontier = true;
            hasExtended = true;
        }
    }

    void addFinding(EnvCompatStatus sev, string specRef, string msg, string rem) {
        report.findings ~= EnvFinding(sev, specRef, msg, rem);
        if (sev == EnvCompatStatus.incompatible)
            report.status = EnvCompatStatus.incompatible;
        else if (sev == EnvCompatStatus.supportedWithCaveats && report.status == EnvCompatStatus.fullySupported)
            report.status = EnvCompatStatus.supportedWithCaveats;
    }

    // 1. MSYS2 / Git Bash automatic path conversion.
    if (env.msystem.length > 0 && !env.msysPathConvDisabled) {
        addFinding(
            EnvCompatStatus.incompatible,
            "Basic / NS-15",
            "Git Bash / MSYS2 path conversion is enabled and rewrites leading '/' paths and '-x/...' switches.",
            "Set MSYS_NO_PATHCONV=1 or MSYS2_ARG_CONV_EXCL='*', and use long flags like --help/interact."
        );
    }

    // 2. TERM=dumb on interactive TTY.
    if (env.isTTY && env.term == "dumb") {
        addFinding(
            EnvCompatStatus.incompatible,
            "Basic / CH-19",
            "TERM=dumb disables interactive help and terminal features.",
            "Set a standard TERM value (for example xterm-256color) or use non-interactive --help."
        );
    }

    // 3. Windows legacy conhost with non-UTF-8 output code page.
    if (env.terminal == "conhost" && env.winOutputCP != 0 && env.winOutputCP != 65001) {
        string note = hasExtended
            ? "OSC 8 hyperlinks and TrueColor are also unavailable in legacy conhost."
            : "Switch to Windows Terminal or run 'chcp 65001' for full UTF-8 rendering.";
        addFinding(
            EnvCompatStatus.incompatible,
            "Basic / TE-8",
            "Legacy Windows conhost is using non-UTF-8 output code page " ~ env.winOutputCP.to!string ~ ".",
            note
        );
    }

    // 4. Windows PowerShell 5.1 encoding hazard.
    if (env.shell == "powershell-5.1") {
        addFinding(
            EnvCompatStatus.incompatible,
            "Basic / TE-1, TE-2",
            "Windows PowerShell 5.1 defaults to ANSI/UTF-16 redirection, which can silently corrupt UTF-8 files.",
            "Prefer PowerShell 7+ (pwsh) or Plush Shell (plush)."
        );
    }

    // Non-blocking caveats (shown in `help info` & `help compatibility`, NOT on bare welcome).
    if (hasExtended && !env.hasUiProtocol) {
        addFinding(
            EnvCompatStatus.supportedWithCaveats,
            "Extended 1.0.0",
            "FREECLI_UI_PROTOCOL is not advertised by this shell; using clean Basic output fallback.",
            "Run inside Plush Shell (plush) for Component Output and live resize reflow."
        );
    }

    if (hasFrontier && env.shell != "plush") {
        addFinding(
            EnvCompatStatus.supportedWithCaveats,
            "Frontier 0.1.0",
            "Running outside a Frontier shell; using lowered Basic argv compatibility path.",
            "Run inside Plush Shell (plush) frontier mode for full schema-first interaction."
        );
    }

    return report;
}

/**
 * Built-in `compatibility` topic (CH-28). Every tool that renders help
 * through prohelp gets this page. A schema may already have a section
 * named `compatibility`; its text is kept under "This tool".
 */
void ensureCompatibilityTopic(Command cmd) {
    enum marker = "Declared specifications";
    enum legacyMarker = "Shell notes";
    auto existing = cmd.findSection(["compatibility"]);
    string body = buildCompatibilityBody(cmd.specs);
    if (existing is null) {
        auto sec = new Section();
        sec.name = "compatibility";
        sec.summary = "Declared FreeCLI specs, shell matrix, and environment check";
        sec.content = body;
        sec.bodyDoc = parseDocModel(sec.content, ContentFormat.text);
        cmd.sections ~= sec;
        return;
    }
    if (!existing.summary.length)
        existing.summary = "Shells where a spelling does not reach the program";
    if (existing.content.startsWith(marker) || existing.content.startsWith(legacyMarker)) {
        if (!existing.bodyDoc.blocks.length)
            existing.bodyDoc = parseDocModel(existing.content, ContentFormat.text);
        return;
    }
    if (existing.content.length)
        existing.content = body ~ "\n\nThis tool\n" ~ existing.content;
    else
        existing.content = body;
    auto fmt = existing.contentFormat.length
        ? parseContentFormat(existing.contentFormat)
        : ContentFormat.text;
    existing.bodyDoc = parseDocModel(existing.content, fmt);
}

string buildCompatibilityBody(const SpecClaim[] specs) {
    import std.conv : to;

    auto sb = appender!string();
    sb.put("Declared specifications\n");
    auto activeSpecs = specs.length ? specs : [SpecClaim("basic", "1.0.0", "universal")];
    foreach (sc; activeSpecs) {
        auto info = lookupSpecMatrix(sc.name, sc.version_);
        sb.put("  ");
        sb.put(info.title);
        if (sc.version_.length) {
            sb.put(" ");
            sb.put(sc.version_);
        }
        if (sc.profile.length && sc.profile != "universal") {
            sb.put(" (profile: ");
            sb.put(sc.profile);
            sb.put(")");
        }
        sb.put("\n");
        foreach (row; info.derivedShells) {
            sb.put("    - ");
            sb.put(row.target);
            sb.put(" [");
            sb.put(row.status);
            sb.put("] ");
            sb.put(row.notes);
            sb.put("\n");
        }
    }

    auto envReport = evaluateEnvironmentCompatibility(specs, detectCurrentShellEnv());
    sb.put("\nCurrent environment\n");
    sb.put("  Shell: ");
    sb.put(envReport.env.shell);
    sb.put("    Terminal: ");
    sb.put(envReport.env.terminal);
    sb.put("\n  Status: ");
    sb.put(envReport.statusLabel());
    sb.put("\n");
    foreach (f; envReport.findings) {
        sb.put("  - ");
        sb.put(f.specRef);
        sb.put(": ");
        sb.put(f.message);
        sb.put("\n");
    }

    sb.put("\n");
    sb.put(compatibilityBody());
    return sb.data;
}

string compatibilityBody() {
    return "Shell notes\n"
        ~ "\n"
        ~ "Verified on\n"
        ~ "  2026-12-27. Measured: bash 5.2.37, Windows PowerShell 5.1, PowerShell 7.7.0, "
        ~ "Git Bash (MSYS 3.6.10), cmd, Plush Shell (plush 0.5). From shell documentation: "
        ~ "zsh (NOMATCH), fish.\n"
        ~ "\n"
        ~ "Unavailable spellings\n"
        ~ "  Unquoted ? and ?? are a glob in bash (measured: they expand to file names). "
        ~ "In zsh they error with \"no matches found\" (documentation). Glued keys such as "
        ~ "?i are the same glob. They are not supported. Use --help, help, "
        ~ "--help/interact, or help/interact.\n"
        ~ "  A trailing ! is history expansion in interactive bash and zsh, and delayed "
        ~ "expansion in cmd. It is not available there. Write the level value: --clean 2, "
        ~ "--clean high, or --verbose 0 (0 means off). A bare --clean uses that switch's "
        ~ "default level. --2 and --high are not intensity. There is no ~ fallback.\n"
        ~ "  PowerShell splits an unquoted dotted switch. --video.codec arrives as two "
        ~ "arguments (measured). Use --video/codec.\n"
        ~ "  Git Bash and MSYS rewrite a one-letter switch plus a slash, and a leading /i, "
        ~ "before a native program sees them (measured). -h/i is not a mode. "
        ~ "Use --help/interact or help/interact.\n"
        ~ "\n"
        ~ "Always works\n"
        ~ "  --help, help, --help/interact, help/interact, and --help/interactive (the same view) "
        ~ "reach the program on every shell listed above. Short forms that also arrive: "
        ~ "--help/i and help/i. --lang de sets the output language. --clean 2 and --clean high "
        ~ "are level values and need no special character.\n"
        ~ "\n"
        ~ "Quoting facts\n"
        ~ "  A quoted '?' can reach a program, though ? is not a FreeCLI Basic help trigger.\n"
        ~ "\n"
        ~ "Legacy lowering\n"
        ~ "  Nested settings use a slash: --video/codec. Help modes use the same slash: "
        ~ "--help/interact. A one-letter switch takes no /key. Dotted names are not used.\n"
        ~ "\n"
        ~ "Language\n"
        ~ "  --lang takes a code, for example --lang de. --help/de is not a language. "
        ~ "It is an unknown mode.\n";
}

unittest {
    auto cmd = new Command();
    cmd.name = "git";
    ensureCompatibilityTopic(cmd);
    auto sec = cmd.findSection(["compatibility"]);
    assert(sec !is null);
    assert(sec.content.canFind("Declared specifications"));
    assert(sec.content.canFind("FreeCLI Basic 1.0.0"));
    assert(sec.content.canFind("Current environment"));
    assert(sec.content.canFind("Shell notes"));
    assert(sec.content.canFind("PowerShell"));
    assert(sec.content.canFind("--help/i"));
    assert(sec.content.canFind("--clean 2"));
    assert(sec.content.canFind("no ~ fallback"));
    assert(!sec.content.canFind("~ fallback for"));
    ensureCompatibilityTopic(cmd);
    assert(cmd.findSection(["compatibility"]).content == sec.content);

    auto custom = new Command();
    custom.name = "tool";
    auto author = new Section();
    author.name = "compatibility";
    author.summary = "Extra notes";
    author.content = "This tool's -output value is a path.";
    custom.sections ~= author;
    ensureCompatibilityTopic(custom);
    auto merged = custom.findSection(["compatibility"]);
    assert(merged.summary == "Extra notes");
    assert(merged.content.canFind("Declared specifications"));
    assert(merged.content.canFind("Shell notes"));
    assert(merged.content.canFind("This tool"));
    assert(merged.content.canFind("-output"));
}

unittest {
    // Clean Windows Terminal + pwsh 7 environment with Basic+Extended (no UI protocol) -> caveat only, never incompatible.
    string[string] cleanEnv;
    cleanEnv["WT_SESSION"] = "1234";
    cleanEnv["POWERSHELL_DISTRIBUTION_CHANNEL"] = "MSI:Windows 10";
    auto snap = detectCurrentShellEnv(cleanEnv, true, 65001, true);
    assert(snap.shell == "pwsh");
    assert(snap.terminal == "windows-terminal");

    auto repBasic = evaluateEnvironmentCompatibility([SpecClaim("basic", "1.0.0")], snap);
    assert(repBasic.status == EnvCompatStatus.fullySupported);
    assert(repBasic.findings.length == 0);

    auto repExt = evaluateEnvironmentCompatibility([SpecClaim("basic", "1.0.0"), SpecClaim("extended", "1.0.0")], snap);
    assert(repExt.status == EnvCompatStatus.supportedWithCaveats);
    assert(repExt.findings.length == 1);

    // MSYS2 without exclusion -> incompatible.
    string[string] msysEnv;
    msysEnv["MSYSTEM"] = "MINGW64";
    auto msysSnap = detectCurrentShellEnv(msysEnv, true, 65001, true);
    auto msysRep = evaluateEnvironmentCompatibility([SpecClaim("basic", "1.0.0")], msysSnap);
    assert(msysRep.status == EnvCompatStatus.incompatible);
    assert(msysRep.findings.length == 1 && msysRep.findings[0].specRef == "Basic / NS-15");

    // TERM=dumb on TTY -> incompatible.
    string[string] dumbEnv;
    dumbEnv["TERM"] = "dumb";
    dumbEnv["BASH_VERSION"] = "5.2.37";
    auto dumbSnap = detectCurrentShellEnv(dumbEnv, true, 0, false);
    auto dumbRep = evaluateEnvironmentCompatibility([SpecClaim("basic", "1.0.0")], dumbSnap);
    assert(dumbRep.status == EnvCompatStatus.incompatible);
    assert(dumbRep.findings[0].specRef == "Basic / CH-19");

    // Legacy PowerShell 5.1 -> incompatible.
    string[string] ps51Env;
    ps51Env["PSModulePath"] = "C:\\Users\\x\\Documents\\WindowsPowerShell\\Modules";
    auto ps51Snap = detectCurrentShellEnv(ps51Env, true, 65001, true);
    assert(ps51Snap.shell == "powershell-5.1");
    auto ps51Rep = evaluateEnvironmentCompatibility([SpecClaim("basic", "1.0.0")], ps51Snap);
    assert(ps51Rep.status == EnvCompatStatus.incompatible);
    assert(ps51Rep.findings[0].specRef == "Basic / TE-1, TE-2");

    // Plush shell with UI protocol -> fullySupported even for Frontier.
    string[string] plushEnv;
    plushEnv["PLUSH_SESSION"] = "1";
    plushEnv["FREECLI_UI_PROTOCOL"] = "1";
    plushEnv["WT_SESSION"] = "abc";
    auto plushSnap = detectCurrentShellEnv(plushEnv, true, 65001, true);
    auto plushRep = evaluateEnvironmentCompatibility(
        [SpecClaim("basic", "1.0.0"), SpecClaim("extended", "1.0.0"), SpecClaim("frontier", "0.1.0")],
        plushSnap);
    assert(plushRep.status == EnvCompatStatus.fullySupported);
    assert(plushRep.findings.length == 0);
}
