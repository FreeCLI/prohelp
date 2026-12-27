module prohelp.registration;

import std.algorithm;
import std.file;
import std.path;
import std.process;
import prohelp.termout;
import std.string;
import prohelp.console;

/// Canonical docs URL for shell `help` wrapper setup.
enum shellHelpDocsUrl = "https://freecli.github.io/prohelp/shell-help.html";

/// GitHub issues for packaging / wrapper install failures.
enum prohelpIssuesUrl = "https://github.com/FreeCLI/prohelp/issues";

enum prohelpHomepageUrl = "https://github.com/FreeCLI/prohelp";

/// Structured install hint distinguishing a runnable CLI command from a URL.
struct InstallHint {
    string target;
    bool isUrl;
}

/**
 * True when the current process was entered through a shell `help` function
 * that sets PROHELP_AS_HELP=1 (see `prohelp wrapper install`).
 */
bool invokedAsHelpWrapper() {
    auto v = environment.get("PROHELP_AS_HELP", "");
    return v == "1" || v.toLower() == "true" || v.toLower() == "yes";
}

/**
 * True when the installer left a marker that a wrapper is configured for
 * this login (optional; functions may exist without the marker).
 */
bool wrapperInstallMarkerPresent() {
    auto home = environment.get("HOME", environment.get("USERPROFILE", ""));
    if (!home.length) return false;
    auto marker = buildPath(home, ".config", "prohelp", "wrapper-installed");
    return exists(marker);
}

private bool isWindowsSystemDir(string dir) {
    auto norm = dir.strip().toLower().replace("/", `\`);
    if (!norm.length) return false;
    auto sysRoot = environment.get("SystemRoot", `C:\Windows`).toLower().replace("/", `\`).stripRight(`\`);
    return norm == sysRoot ~ `\system32`
        || norm == sysRoot ~ `\syswow64`
        || norm.startsWith(sysRoot ~ `\system32\`)
        || norm.startsWith(sysRoot ~ `\syswow64\`);
}

/// Zero-subprocess, CWD-safe in-process PATH lookup returning the first matching
/// executable path (or empty string if none). On POSIX, ignores shell builtins.
string findFirstExecutableOnPath(string baseName) {
    if (!baseName.length) return "";
    auto pathEnv = environment.get("PATH", "");
    if (!pathEnv.length) return "";
    version (Windows) {
        enum char sep = ';';
        static immutable string[] exts = [".exe", ".cmd", ".bat"];
        foreach (raw; pathEnv.split(sep)) {
            auto dir = raw.strip().strip(`"`);
            if (!dir.length || !isAbsolute(dir)) continue;
            foreach (ext; exts) {
                auto cand = buildPath(dir, baseName ~ ext);
                try {
                    if (exists(cand) && isFile(cand))
                        return cand;
                } catch (Exception) {}
            }
        }
        return "";
    } else {
        import core.sys.posix.unistd : access, X_OK;
        enum char sep = ':';
        foreach (raw; pathEnv.split(sep)) {
            auto dir = raw.strip();
            if (!dir.length || !isAbsolute(dir)) continue;
            auto cand = buildPath(dir, baseName);
            try {
                if (exists(cand) && isFile(cand) && access(cand.toStringz(), X_OK) == 0)
                    return cand;
            } catch (Exception) {}
        }
        return "";
    }
}

/// Best-effort: is `prohelp` resolvable on PATH? (In-process, zero subprocess.)
bool prohelpOnPath() {
    return findFirstExecutableOnPath("prohelp").length > 0;
}

/// Best-effort: is the FreeCLI global `help` app/binary the *first* `help` on PATH?
/// On Windows, if `C:\Windows\System32\help.exe` shadows `~/.local/bin/help.exe`,
/// this returns `false` so we truthfully report it won't run in this shell.
/// On POSIX, checks external executables on PATH only (never shell builtins).
bool helpCommandOnPath() {
    auto found = findFirstExecutableOnPath("help");
    if (!found.length) return false;
    version (Windows) {
        if (isWindowsSystemDir(dirName(found)))
            return false;
    }
    return true;
}

/// True when the global `help` system (shell wrapper OR FreeCLI `help` binary
/// winning PATH resolution) is available. Honors `PROHELP_SIMULATE_HELP_APP=1|0`.
bool hasGlobalHelpApp() {
    auto sim = environment.get("PROHELP_SIMULATE_HELP_APP", "");
    if (sim == "1" || sim.toLower() == "true")
        return true;
    if (sim == "0" || sim.toLower() == "false")
        return false;
    if (invokedAsHelpWrapper() || wrapperInstallMarkerPresent())
        return true;
    return helpCommandOnPath();
}

/// Pure install-hint selector separating runnable commands from URLs.
InstallHint globalHelpInstallHint(bool prohelpFound) {
    if (prohelpFound)
        return InstallHint("prohelp wrapper install", false);
    version (Windows) {
        return InstallHint("https://prohelp.freecli.org", true);
    } else {
        return InstallHint("brew install freecli/tap/prohelp", false);
    }
}

/// OS-appropriate install command/URL string for the global `help` app.
string globalHelpInstallCommand() {
    return globalHelpInstallHint(prohelpOnPath()).target;
}

struct RegistrationStatus {
    bool asHelpWrapper;
    bool installMarker;
    bool onPath;
    bool helpAppInstalled;
    bool looksConfigured;
}

RegistrationStatus probeRegistration() {
    RegistrationStatus s;
    s.asHelpWrapper = invokedAsHelpWrapper();
    s.installMarker = wrapperInstallMarkerPresent();
    s.onPath = prohelpOnPath();
    s.helpAppInstalled = hasGlobalHelpApp();
    auto sim = environment.get("PROHELP_SIMULATE_HELP_APP", "");
    if (sim == "0" || sim.toLower() == "false")
        s.looksConfigured = false;
    else if (sim == "1" || sim.toLower() == "true")
        s.looksConfigured = true;
    else
        s.looksConfigured = s.asHelpWrapper || s.installMarker || s.helpAppInstalled;
    return s;
}

/**
 * Emit a short warning when the shell `help` wrapper is missing.
 * Callers should still print normal help afterward.
 */
void warnIfHelpWrapperMissing(bool enableColor = true) {
    auto s = probeRegistration();
    if (s.looksConfigured) return;
    if (environment.get("PROHELP_QUIET", "") == "1") return;

    prepareConsoleOutput();

    auto dim = enableColor ? "\033[2m" : "";
    auto bold = enableColor ? "\033[1m" : "";
    auto reset = enableColor ? "\033[0m" : "";
    auto cyan = enableColor ? "\033[1;36m" : "";
    auto link = enableColor ? "\033[4;36m" : "";

    auto hint = globalHelpInstallHint(s.onPath);
    stderr.writeln("  ", bold, "prohelp:", reset, dim, " `help <command>` is not set up in this shell.", reset);
    if (hint.isUrl)
        stderr.writeln(dim, "  Install from ", reset, link, hint.target, reset, dim, ". More: ", reset, shellHelpDocsUrl);
    else
        stderr.writeln(dim, "  Run `", reset, cyan, hint.target, reset, dim, "`. More: ", reset, shellHelpDocsUrl);
}

string registrationBannerLine() {
    if (invokedAsHelpWrapper()) {
        prepareConsoleOutput();
        return "prohelp: extending shell `help` (builtins " ~ arrowRight() ~ " shell; PATH "
            ~ arrowRight() ~ " prohelp/man/info)";
    }
    return "";
}

unittest {
    // Simulation overrides work deterministically regardless of machine state.
    environment["PROHELP_SIMULATE_HELP_APP"] = "1";
    assert(hasGlobalHelpApp());
    assert(probeRegistration().looksConfigured);

    environment["PROHELP_SIMULATE_HELP_APP"] = "0";
    assert(!hasGlobalHelpApp());
    assert(!probeRegistration().looksConfigured);

    environment.remove("PROHELP_SIMULATE_HELP_APP");

    // InstallHint distinguishes runnable commands from URLs cleanly.
    auto withProhelp = globalHelpInstallHint(true);
    assert(!withProhelp.isUrl && withProhelp.target == "prohelp wrapper install");
    auto withoutProhelp = globalHelpInstallHint(false);
    version (Windows) {
        assert(withoutProhelp.isUrl && withoutProhelp.target.startsWith("https://"));
    } else {
        assert(!withoutProhelp.isUrl && withoutProhelp.target.canFind("brew install"));
    }

    // Empty name returns empty path without spawning subprocesses.
    assert(findFirstExecutableOnPath("").length == 0);
}
