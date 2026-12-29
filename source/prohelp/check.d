module prohelp.check;

import std.algorithm;
import std.array;
import std.conv : to;
import std.file;
import std.path;
import prohelp.termout;
import std.string;
import prohelp.config;
import prohelp.console;
import prohelp.nudge;
import prohelp.renderer : docsRepeatsRepo;
import prohelp.parser;
import prohelp.optsyntax;

enum FindingLevel { error, warning, info }

struct Finding {
    FindingLevel level;
    string where;
    string message;
}

struct CheckReport {
    string schemaPath;
    Finding[] findings;
    int errors;
    int warnings;
    int infos;

    bool passed(bool strict) const {
        if (errors > 0) return false;
        if (strict && warnings > 0) return false;
        return true;
    }
}

/// Default schema lookup in the working directory.
string defaultSchemaPath() {
    static immutable names = [
        "help.kdl", "help.sdl", "help.md", "help.markdown",
        "help.adoc", "help.asciidoc", "help.cmk"
    ];
    foreach (name; names) {
        if (exists(name) && isFile(name)) return name;
    }
    return "help.kdl";
}

bool looksEmpty(string value) {
    auto t = value.strip();
    if (!t.length) return true;
    auto lower = t.toLower();
    if (lower == "todo" || lower == "tbd" || lower == "n/a" || lower == "xxx")
        return true;
    if (lower.startsWith("todo ") || lower.startsWith("(required)")
            || lower.startsWith("your "))
        return true;
    return t.canFind("TODO");
}

Command loadSchemaForCheck(string path) {
    if (isNodeSchemaPath(path))
        return parseHelpSchema(path, false);
    return loadCommand(InterceptConfig.fromFile(path));
}

CheckReport checkSchemaFile(string path) {
    CheckReport report;
    report.schemaPath = path;
    if (!exists(path) || !isFile(path)) {
        add(report, FindingLevel.error, path, "schema file not found");
        return report;
    }
    Command cmd;
    try {
        cmd = loadSchemaForCheck(path);
    } catch (Exception e) {
        add(report, FindingLevel.error, path, e.msg);
        return report;
    }
    checkCommand(report, cmd);
    return report;
}

void checkCommand(ref CheckReport report, Command cmd) {
    if (!cmd.name.length)
        add(report, FindingLevel.error, "command", "missing command name");

    void requireField(string field, string value, FindingLevel level = FindingLevel.warning) {
        if (looksEmpty(value))
            add(report, level, "command", field ~ " is empty — fill it so help is usable");
    }

    requireField("summary", cmd.summary);
    requireField("description", cmd.description);
    foreach (field; essentialMetaFields) {
        string value;
        if (field == "homepage") value = cmd.homepage;
        else if (field == "docs") value = cmd.docsUrl;
        else if (field == "issues") value = cmd.issuesUrl;
        if (looksEmpty(value))
            add(report, FindingLevel.warning, "command",
                "essential field `" ~ field ~ "` is empty (discovery / contact)");
    }

    if (!looksEmpty(cmd.docsUrl) && docsRepeatsRepo(cmd.docsUrl, cmd.homepage))
        add(report, FindingLevel.warning, "command",
            "`docs` points at the repository, so help hides it; set it to a docs page (for example docs.freecli.org/<tool>/) or remove it");

    if (cmd.bareMode.length && !["welcome", "help", "acts"].canFind(cmd.bareMode.toLower()))
        add(report, FindingLevel.error, "command",
            "bare must be \"welcome\", \"help\", or \"acts\" (got '" ~ cmd.bareMode ~ "')");

    if (cmd.backgroundColor.length) {
        import prohelp.blocks : isBase16HexColor;
        if (!isHexColor6(cmd.backgroundColor))
            add(report, FindingLevel.warning, "command",
                "`background` should be a 6-digit hex color like \"#0A0D12\" (got '" ~ cmd.backgroundColor ~ "')");
        else if (isBase16HexColor(cmd.backgroundColor))
            add(report, FindingLevel.warning, "command",
                "`background` must not be one of the 16 base ANSI colors (got '" ~ cmd.backgroundColor ~ "')");
    }

    if (looksEmpty(cmd.iconPath) && looksEmpty(cmd.iconFromExe) && looksEmpty(cmd.iconGlyph))
        add(report, FindingLevel.info, "command",
            "no app icon declared — set `icon \"assets/icon/app.svg\"` or `icon from-exe=\"App.exe\"` (or `icon-glyph`) in help.kdl; see `prohelp help meta`");

    if (cmd.usageLines.length > 4)
        add(report, FindingLevel.warning, "command",
            "usage has more than 4 rows (" ~ cmd.usageLines.length.to!string ~ "); keep root usage concise");

    if (!cmd.sections.length)
        add(report, FindingLevel.warning, "command",
            "no topics — readers cannot drill into help");

    checkSpecClaims(report, cmd);

    foreach (sec; cmd.sections)
        if (sec.name == "start")
            add(report, FindingLevel.warning, "topic 'start'",
                "the start topic is retired; put the commands to try first in an `examples` topic");

    void checkOrder(Section[] list, string where) {
        OrderProblem[] probs;
        conceptualOrder(list, probs);
        foreach (p; probs)
            add(report, FindingLevel.warning, where.length ? "topic '" ~ where ~ " / " ~ p.entry ~ "'" : "topic '" ~ p.entry ~ "'",
                p.message);
        foreach (s; list)
            checkOrder(s.subsections, where.length ? where ~ " / " ~ s.name : s.name);
    }
    checkOrder(cmd.sections, "");

    add(report, FindingLevel.info, "command",
        "bare mode: " ~ cmd.effectiveBareMode());

    foreach (lang, loc; cmd.locales) {
        auto where = "locale '" ~ lang ~ "'";
        if (looksEmpty(loc.summary))
            add(report, FindingLevel.warning, where, "summary is empty");
        if (looksEmpty(loc.description))
            add(report, FindingLevel.warning, where, "description is empty");
    }

    foreach (sec; cmd.sections)
        walkSection(report, sec, sec.name, 1);

    checkOptionSyntax(report, cmd);
}

void checkSpecClaims(ref CheckReport report, Command cmd) {
    static immutable knownSpecs = ["basic", "extended", "frontier", "shims", "service"];
    foreach (sc; cmd.specs) {
        auto low = sc.name.strip().toLower();
        if (low == "sos") {
            add(report, FindingLevel.warning, "spec '" ~ sc.name ~ "'",
                "deprecated spec name 'sos'; use 'basic' (FreeCLI Basic)");
        } else if (!knownSpecs.canFind(low)) {
            add(report, FindingLevel.warning, "spec '" ~ sc.name ~ "'",
                "unknown FreeCLI spec '" ~ sc.name ~ "' (expected: basic, extended, frontier, shims, service)");
        }
        if (!sc.version_.strip().length) {
            add(report, FindingLevel.error, "spec '" ~ sc.name ~ "'",
                "spec version is empty (e.g. spec \"basic\" \"1.0.0\")");
        }
    }
}

/// NS-15 (2026-12-12): declared option spellings, bundle collisions, and example tokens.
void checkOptionSyntax(ref CheckReport report, Command cmd) {
    string[] flags;
    void collect(Section sec, string path) {
        auto where = "topic '" ~ path ~ "'";
        foreach (opt; sec.options) {
            foreach (f; opt.flags) {
                auto problem = checkDeclaredFlag(f);
                if (problem.length)
                    add(report, FindingLevel.error, where, "NS-15: " ~ problem);
                flags ~= f;
            }
        }
        foreach (i, ex; sec.examples) {
            foreach (tok; ex.command.split()) {
                auto t = tok.strip("\"'`");
                if (t.startsWith("---"))
                    add(report, FindingLevel.error, where, "NS-15: example #" ~ (i + 1).to!string
                        ~ " uses '" ~ t ~ "'; three or more dashes are a usage error");
                else if (t == "?" || (t.startsWith("?") && t.length > 1 && t[1] != '?' && t[1] != '/'))
                    add(report, FindingLevel.error, where, "CH-27: example #" ~ (i + 1).to!string
                        ~ " uses '" ~ t ~ "'; write -help, -help/i or help");
            }
        }
        foreach (sub; sec.subsections)
            collect(sub, path ~ " / " ~ sub.name);
    }
    foreach (sec; cmd.sections)
        collect(sec, sec.name);

    auto schema = OptionSchema.fromFlags(flags);
    foreach (name; bundleCollisions(schema))
        add(report, FindingLevel.info, "command", "NS-15: long option '" ~ name
            ~ "' is spelled only as '--" ~ name ~ "'; '-" ~ name
            ~ "' is read as a bundle of declared short options");
}

private bool isHexColor6(string s) {
    if (s.length != 7 || s[0] != '#') return false;
    foreach (c; s[1 .. $]) {
        bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!ok) return false;
    }
    return true;
}

private bool isAllDigits(string s) {
    if (!s.length) return false;
    foreach (c; s)
        if (c < '0' || c > '9') return false;
    return true;
}

private void walkSection(ref CheckReport report, Section sec, string path, int displayLevel) {
    auto where = "topic '" ~ path ~ "'";
    if (isAllDigits(sec.name))
        add(report, FindingLevel.error, where,
            "topic name cannot be all digits (reserved for page numbers)");
    if (looksEmpty(sec.summary))
        add(report, FindingLevel.warning, where, "summary is empty");

    bool hasBody = sec.content.length > 0 || sec.contentRef.length > 0
        || sec.options.length > 0 || sec.examples.length > 0
        || sec.subsections.length > 0;
    if (!hasBody)
        add(report, FindingLevel.warning, where,
            "empty — add content, options, examples, or subtopics");

    if (sec.subsections.length == 0 && sec.options.length == 0
            && looksEmpty(sec.content) && !sec.contentRef.length
            && !sec.examples.length) {
        // already flagged empty
    } else if (sec.subsections.length == 0 && sec.options.length == 0
            && sec.examples.length == 0) {
        add(report, FindingLevel.info, where,
            "no options or examples — fine for prose, thin for a CLI leaf");
    }

    foreach (i, ex; sec.examples) {
        if (looksEmpty(ex.command))
            add(report, FindingLevel.warning, where,
                "example #" ~ (i + 1).to!string ~ " has no command string");
    }

    if (sec.listsCommands && sec.subsections.length > 15) {
        add(report, FindingLevel.warning, where,
            "lists " ~ sec.subsections.length.to!string ~ " direct commands; consider grouping into sub-topics (target <= 15)");
    }

    foreach (sub; sec.subsections)
        walkSection(report, sub, path ~ " / " ~ sub.name, displayLevel + 1);
}

private void add(ref CheckReport report, FindingLevel level, string where, string message) {
    report.findings ~= Finding(level, where, message);
    final switch (level) {
        case FindingLevel.error: report.errors++; break;
        case FindingLevel.warning: report.warnings++; break;
        case FindingLevel.info: report.infos++; break;
    }
}

int printCheckReport(const CheckReport report, bool strict, bool color) {
    prepareConsoleOutput();
    auto dim = color ? "\033[2m" : "";
    auto bold = color ? "\033[1m" : "";
    auto reset = color ? "\033[0m" : "";
    auto red = color ? "\033[31m" : "";
    auto yellow = color ? "\033[33m" : "";
    auto cyan = color ? "\033[36m" : "";

    string label(FindingLevel level) {
        final switch (level) {
            case FindingLevel.error: return red ~ "error" ~ reset;
            case FindingLevel.warning: return yellow ~ "warning" ~ reset;
            case FindingLevel.info: return cyan ~ "info" ~ reset;
        }
    }

    writeln(bold, "prohelp check: ", reset, report.schemaPath);
    foreach (f; report.findings) {
        if (f.level == FindingLevel.info && !strict)
            continue;
        writeln("  ", label(f.level), ": ", f.where, " — ", f.message);
    }

    write(dim, report.errors.to!string, " errors, ",
        report.warnings.to!string, " warnings, ",
        report.infos.to!string, " info", reset, "\n");

    if (!strict && report.warnings > 0) {
        writeln(dim, "Ship gate: prohelp check --strict  (fails on warnings)", reset);
        writeln(dim, "CI:        uses: FreeCLI/prohelp/.github/workflows/check-schema.yml", reset);
    }

    if (report.passed(strict)) {
        writeln(color ? "\033[32m" : "", "ok", reset,
            strict ? " (strict)" : " (warnings are advisory)");
        return 0;
    }
    writeln(red, "failed", reset, strict ? " (strict)" : "");
    return 1;
}

int runCheckCommand(string[] args) {
    bool strict = false;
    string path;
    foreach (arg; args) {
        if (arg == "--strict" || arg == "-s") {
            strict = true;
            continue;
        }
        if (arg == "--help" || arg == "-h" || arg == "?") {
            writeln("Usage: prohelp check [path] [--strict]");
            writeln("  Default path: help.kdl (or help.sdl / help.md / help.adoc in cwd)");
            writeln("  --strict  treat completeness warnings as failures (CI ship gate)");
            return 0;
        }
        if (arg.startsWith("-")) {
            stderr.writeln("prohelp check: unknown flag ", arg);
            return 2;
        }
        if (path.length) {
            stderr.writeln("prohelp check: extra argument ", arg);
            return 2;
        }
        path = arg;
    }
    if (!path.length) path = defaultSchemaPath();

    if (isSdlSchemaPath(path) && exists(path))
        stderr.writeln(sdlDeprecationLine(path));
    auto report = checkSchemaFile(path);
    import prohelp.renderer : isStdoutTTY;
    return printCheckReport(report, strict, isStdoutTTY());
}

unittest {
    auto cmd = new Command();
    cmd.name = "demo";
    auto sec = new Section();
    sec.name = "usage";
    foreach (f; [["-x"], ["-v"], ["--xv"], ["---force"], ["-d-lang"], ["--dry-run"]]) {
        auto o = new Option();
        o.flags = f;
        sec.options ~= o;
    }
    auto ex = new Example();
    ex.command = "demo ? ensure";
    sec.examples ~= ex;
    cmd.sections ~= sec;
    CheckReport r;
    checkOptionSyntax(r, cmd);
    assert(r.errors == 3);
    assert(r.infos == 1);
    assert(r.findings.any!(f => f.level == FindingLevel.info && f.message.canFind("'xv'")));
    assert(!r.findings.any!(f => f.level == FindingLevel.error && f.message.canFind("'xv'")));
    assert(r.findings.any!(f => f.message.canFind("CH-27")));
}

unittest {
    auto cmd = new Command();
    cmd.name = "demo";
    CheckReport report;
    report.schemaPath = "memory";
    checkCommand(report, cmd);
    assert(report.warnings > 0);
    assert(report.passed(false));
    assert(!report.passed(true));
}

unittest {
    auto cmd = new Command();
    cmd.name = "demo";
    cmd.specs = [
        SpecClaim("sos", "1.0.0"),
        SpecClaim("unknown", "1.0.0"),
        SpecClaim("basic", "")
    ];
    CheckReport report;
    checkSpecClaims(report, cmd);
    assert(report.errors == 1);
    assert(report.warnings == 2);
    assert(report.findings.any!(f => f.message.canFind("deprecated spec name 'sos'")));
    assert(report.findings.any!(f => f.message.canFind("unknown FreeCLI spec")));
    assert(report.findings.any!(f => f.message.canFind("spec version is empty")));
}
