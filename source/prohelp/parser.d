module prohelp.parser;

import prohelp.termout;
import std.string;
import std.conv : to;
import std.array;
import std.algorithm;
import std.path;
import prohelp.schemanode;
import prohelp.content;
import prohelp.docmodel;

public class Option {
    string[] flags;
    string description;
    string dominance = "medium"; // "high", "medium", "low"
}

public class Example {
    string title;
    string command;
}

public class Section {
    string name;
    string summary;
    string content;
    string contentRef;     // path relative to schema dir
    string contentFormat;  // text | asciidoc | markdown | centrmark | sdl
    bool inlineExpand = false;
    /// What the children of this topic are. "" (default) = subtopics, rendered
    /// under a "Topics" label. "commands" = the children are the tool's commands,
    /// rendered under a "Commands" label. A topic named `commands` with no
    /// `kind` is treated as "commands".
    string kind;
    /// Sibling names this entry builds on (`depends-on "list" "show"`). Siblings
    /// are shown in conceptual order: an entry comes after everything it depends
    /// on; otherwise the declared order is kept.
    string[] dependsOn;
    Section[] subsections;
    Option[] options;
    Example[] examples;
    /// Parsed body. `content` stays plain text for the existing renderers.
    DocModel bodyDoc;

    /// True when the children of this topic are commands.
    bool listsCommands() const {
        if (kind.length) return kind == "commands";
        return name == "commands";
    }

    // Line budget calculation based on simulated Text Mode output format
    int calculateLineCount(int level) {
        // Unicode box borders and visual headers:
        // Top border + Title: 1 line
        // Description/Summary: 2 lines
        // Spacer: 1 line
        int count = 4;

        if (content.length > 0) {
            count += 2; // Content + spacer
        }

        if (examples.length > 0) {
            count += 2; // header + spacer
            foreach (ex; examples) {
                count += ex.title.length ? 2 : 1;
            }
        }

        if (subsections.length > 0) {
            count += 2; // Header + spacer
            count += subsections.length;
        }

        if (options.length > 0) {
            auto high = options.filter!(o => o.dominance == "high").array;
            auto med = options.filter!(o => o.dominance == "medium").array;
            auto low = options.filter!(o => o.dominance == "low").array;

            if (high.length > 0) {
                count += 2; // priority header + spacer
                count += high.length;
            }
            if (med.length > 0) {
                count += 2; // priority header + spacer
                count += med.length;
            }
            if (low.length > 0) {
                count += 2; // priority header + spacer
                count += low.length;
            }
        }

        // Bottom border line: 1
        count += 1;
        return count;
    }
}

public class LocaleInfo {
    string summary;
    string description;
}

public struct UsageRow {
    string syntax;
    string summary;
}

public struct SpecClaim {
    string name;
    string version_;
    string profile = "universal";
}

public class Command {
    string name;           // binary / invocation name
    string title;          // full application name (optional; defaults to name)
    string summary;
    string description;
    string homepage;       // repository / project homepage
    string docsUrl;        // online documentation
    string issuesUrl;      // issue tracker entrypoint
    string issuesAiUrl;    // optional AI-prequalified report UI wrapping GitHub/etc.
    string bareMode;       // "welcome" (default), "help", or "acts"
    string copyright;      // optional copyright notice for `help info`
    string license;        // optional SPDX/license name for `help info`
    string iconPath;       // optional app icon asset path (`icon "assets/icon/app.svg"`)
    string iconFromExe;    // optional companion exe icon reference (`icon from-exe="../App.exe"`)
    int iconResourceIndex; // optional Win32 RT_GROUP_ICON index/ID (default 0)
    string iconGlyph;      // optional single-width terminal icon glyph override (`icon-glyph`)
    string backgroundColor;// optional #RRGGBB output surface background (`background "#0A0D12"`)
    UsageRow[] usageLines; // optional root `usage` rows
    SpecClaim[] specs;     // declared FreeCLI spec conformance claims (`spec "basic" "1.0.0"`)
    /// Version of the consuming program. Set by the host at build time
    /// (`InterceptConfig.withVersion(import("VERSION"))`), never authored in the schema.
    string appVersion;
    LocaleInfo[string] locales; // locale -> info
    Section[] sections;
    string schemaDir = "."; // directory of the schema file (for content-ref)
    /// Parsed description when the schema body had markup. Plain `description` is unchanged.
    DocModel rootDoc;

    string effectiveBareMode() const {
        return bareMode.length ? bareMode.toLower() : "welcome";
    }

    // Recursive search through section path (falls back to commands topics)
    Section findSection(string[] path) {
        if (path.length == 0) return null;
        auto direct = findSectionRecursive(sections, path);
        if (direct !is null) return direct;
        foreach (sec; sections) {
            if (sec.listsCommands) {
                auto found = findSectionRecursive(sec.subsections, path);
                if (found !is null) return found;
            }
        }
        return null;
    }

    private Section findSectionRecursive(Section[] list, string[] path) {
        if (path.length == 0) return null;
        foreach (sec; list) {
            if (sec.name == path[0]) {
                if (path.length == 1) return sec;
                return findSectionRecursive(sec.subsections, path[1..$]);
            }
        }
        return null;
    }
}

/// Level 0 root page: header chrome plus one row per top-level section.
int commandRootLineCount(const Command cmd) {
    return 6 + cast(int) cmd.sections.length;
}

/// Display level 1 ≤ 40 lines; level 2+ ≤ 60.
int sectionLineBudget(int displayLevel) {
    return (displayLevel <= 1) ? 40 : 60;
}

/// Read a help schema from disk. The extension picks the syntax: `help.kdl`
/// is KDL (preferred); `help.sdl` is SDL (deprecated, still read).
public Command parseHelpSchema(string filename, bool warnBudgets = true) {
    import std.file : readText;
    return parseHelpSchemaContent(readText(filename), filename, warnBudgets, schemaBaseDir(filename));
}

/// Parse schema text from memory (embedded or interpreter preview). `sourceLabel`
/// picks the syntax the same way a path does: `.kdl` is KDL, anything else SDL.
/// `contentBase` is the directory content-ref paths are relative to. Embedded
/// content leaves it empty, which resolves beside the executable and then any
/// compiled-in body. It does not use the working directory.
public Command parseHelpSchemaContent(string content, string sourceLabel, bool warnBudgets = true, string contentBase = "") {
    auto syntax = schemaSyntaxFor(sourceLabel);
    auto nodes = parseSchemaNodes(content, sourceLabel);
    return buildCommand(nodes, syntax, sourceLabel, warnBudgets, contentBase);
}

/// Read `help.kdl` from disk as KDL, whatever its extension.
public Command parseHelpKDL(string filename, bool warnBudgets = true) {
    import std.file : readText;
    return parseHelpKDLContent(readText(filename), filename, warnBudgets, schemaBaseDir(filename));
}

/// Parse KDL schema text from memory.
public Command parseHelpKDLContent(string content, string sourceLabel, bool warnBudgets = true, string contentBase = "") {
    return buildCommand(parseKdlNodes(content, sourceLabel), SchemaSyntax.kdl,
        sourceLabel, warnBudgets, contentBase);
}

/// Read `help.sdl` from disk as SDL. SDL schemas are deprecated; new files are
/// KDL (`prohelp migrate` converts).
public Command parseHelpSDL(string filename, bool warnBudgets = true) {
    import std.file : readText;
    return parseHelpSDLContent(readText(filename), filename, warnBudgets, schemaBaseDir(filename));
}

/// Parse SDL schema text from memory, whatever the label says.
public Command parseHelpSDLContent(string content, string sourceLabel, bool warnBudgets = true, string contentBase = "") {
    return buildCommand(parseSdlNodes(content, sourceLabel), SchemaSyntax.sdl,
        sourceLabel, warnBudgets, contentBase);
}

private string schemaBaseDir(string filename) {
    try {
        return dirName(absolutePath(filename));
    } catch (Exception) {
        return "";
    }
}

private Command buildCommand(SchemaNode[] nodes, SchemaSyntax syntax, string sourceLabel,
        bool warnBudgets, string contentBase) {
    auto cmd = parseHelpRoot(nodes, syntax, sourceLabel, warnBudgets);
    if (contentBase.length)
        cmd.schemaDir = contentBase;
    else
        cmd.schemaDir = executableDirectory();
    resolveContentRefs(cmd);
    return cmd;
}

private void resolveContentRefs(Command cmd) {
    import std.file : readText;
    import std.path : buildNormalizedPath;

    void walk(Section sec) {
        if (sec.contentRef.length && sec.content.length == 0) {
            auto fmt = inferContentFormat(sec.contentRef, sec.contentFormat);
            auto full = locateContentRef(cmd.schemaDir, sec.contentRef);
            if (full.length) {
                try {
                    sec.content = readContentFile(full, fmt);
                    sec.bodyDoc = parseDocModel(readText(full), fmt);
                } catch (Exception e) {
                    stderr.writeln("prohelp warning: ", e.msg);
                    sec.content = "(content-ref failed to load: " ~ sec.contentRef ~ ")";
                }
            } else {
                string raw;
                if (embeddedContentProvider !is null)
                    raw = embeddedContentProvider(sec.contentRef);
                if (raw.length) {
                    sec.content = renderContentBody(raw, fmt);
                    sec.bodyDoc = parseDocModel(raw, fmt);
                } else {
                    auto shown = cmd.schemaDir.length
                        ? buildNormalizedPath(cmd.schemaDir, sec.contentRef)
                        : sec.contentRef;
                    stderr.writeln("prohelp warning: prohelp content-ref not found: " ~ shown);
                    sec.content = "(content-ref failed to load: " ~ sec.contentRef ~ ")";
                }
            }
        } else if (sec.content.length && sec.bodyDoc.blocks.length == 0) {
            auto fmt = sec.contentFormat.length
                ? parseContentFormat(sec.contentFormat)
                : ContentFormat.text;
            sec.bodyDoc = parseDocModel(sec.content, fmt);
        }
        foreach (sub; sec.subsections) walk(sub);
    }
    foreach (sec; cmd.sections) walk(sec);
    if (cmd.rootDoc.blocks.length == 0 && cmd.description.length)
        cmd.rootDoc = parseDocModel(cmd.description, ContentFormat.text);
}

unittest {
    auto cmd = parseHelpSDLContent(`command "git" {
        summary "Git"
        section "commit" {
            summary "Record changes"
            content-format "markdown"
            content "See [options](commit/options)."
        }
    }`, "mem.sdl", false);
    assert(cmd.sections[0].content == "See [options](commit/options).");
    bool saw;
    foreach (b; cmd.sections[0].bodyDoc.blocks) {
        foreach (sp; b.spans) {
            if (sp.kind == SpanKind.link && sp.target == "commit/options")
                saw = true;
        }
    }
    assert(saw);
}

private Command parseHelpRoot(SchemaNode[] nodes, SchemaSyntax syntax, string sourceLabel, bool warnBudgets) {
    SchemaNode cmdTag;
    foreach (n; nodes)
        if (n.name == "command") {
            cmdTag = n;
            break;
        }
    if (cmdTag is null) {
        throw new Exception("prohelp schema error: Root 'command' node is missing in '" ~ sourceLabel ~ "'");
    }

    if (!cmdTag.hasStr(0)) {
        throw new Exception("prohelp schema error: 'command' node must have a name value (string) in '" ~ sourceLabel ~ "'");
    }

    auto cmd = new Command();
    cmd.name = cmdTag.str(0);
    auto topicName = topicNodeName(syntax);

    foreach (child; cmdTag.children) {
        if (child.name == "summary") {
            cmd.summary = child.str(0);
        } else if (child.name == "description") {
            cmd.description = child.str(0);
        } else if (child.name == "title" || child.name == "full-name" || child.name == "app-name") {
            if (child.hasStr(0)) cmd.title = child.str(0);
        } else if (child.name == "homepage" || child.name == "repo" || child.name == "repository") {
            if (child.hasStr(0)) cmd.homepage = child.str(0);
        } else if (child.name == "docs" || child.name == "docs-url" || child.name == "documentation") {
            if (child.hasStr(0)) cmd.docsUrl = child.str(0);
        } else if (child.name == "issues" || child.name == "issues-url") {
            if (child.hasStr(0)) cmd.issuesUrl = child.str(0);
        } else if (child.name == "issues-ai" || child.name == "issues-ai-url" || child.name == "report") {
            if (child.hasStr(0)) cmd.issuesAiUrl = child.str(0);
        } else if (child.name == "bare") {
            if (child.hasStr(0)) cmd.bareMode = child.str(0).strip().toLower();
        } else if (child.name == "copyright") {
            if (child.hasStr(0)) cmd.copyright = child.str(0);
        } else if (child.name == "license") {
            if (child.hasStr(0)) cmd.license = child.str(0);
        } else if (child.name == "icon" || child.name == "app.icon") {
            if (child.hasStr(0)) cmd.iconPath = child.str(0);
            foreach (prop; child.props) {
                if ((prop.name == "from-exe" || prop.name == "from_exe" || prop.name == "exe") && prop.value.isString)
                    cmd.iconFromExe = prop.value.text;
                else if (prop.name == "resource-index" || prop.name == "resource_index" || prop.name == "index") {
                    if (prop.value.text.length) {
                        try cmd.iconResourceIndex = to!int(prop.value.text);
                        catch (Exception) {}
                    }
                } else if ((prop.name == "glyph" || prop.name == "char") && prop.value.isString)
                    cmd.iconGlyph = prop.value.text;
                else if ((prop.name == "svg" || prop.name == "png" || prop.name == "path" || prop.name == "file")
                        && prop.value.isString && !cmd.iconPath.length)
                    cmd.iconPath = prop.value.text;
            }
            foreach (sub; child.children) {
                if ((sub.name == "svg" || sub.name == "png" || sub.name == "path" || sub.name == "file") && sub.hasStr(0) && !cmd.iconPath.length)
                    cmd.iconPath = sub.str(0);
                else if ((sub.name == "from-exe" || sub.name == "from_exe" || sub.name == "exe") && sub.hasStr(0))
                    cmd.iconFromExe = sub.str(0);
                else if ((sub.name == "resource-index" || sub.name == "resource_index" || sub.name == "index")
                        && sub.values.length && sub.values[0].text.length) {
                    try cmd.iconResourceIndex = to!int(sub.values[0].text);
                    catch (Exception) {}
                } else if ((sub.name == "glyph" || sub.name == "char") && sub.hasStr(0))
                    cmd.iconGlyph = sub.str(0);
            }
        } else if (child.name == "icon-glyph" || child.name == "icon_glyph") {
            if (child.hasStr(0)) cmd.iconGlyph = child.str(0);
        } else if (child.name == "background" || child.name == "background-color" || child.name == "bg") {
            if (child.hasStr(0)) cmd.backgroundColor = child.str(0).strip();
        } else if (child.name == "theme") {
            foreach (sub; child.children) {
                if ((sub.name == "background" || sub.name == "background-color" || sub.name == "bg") && sub.hasStr(0))
                    cmd.backgroundColor = sub.str(0).strip();
            }
        } else if (child.name == "usage") {
            if (child.hasStr(0))
                cmd.usageLines ~= UsageRow(child.str(0), child.hasStr(1) ? child.str(1) : "");
        } else if (child.name == "spec") {
            SpecClaim sc;
            if (child.hasStr(0))
                sc.name = child.str(0).strip().toLower();
            if (child.hasStr(1))
                sc.version_ = child.str(1).strip();
            if (child.hasStr(2))
                sc.profile = child.str(2).strip().toLower();
            foreach (prop; child.props) {
                if (prop.name == "name" && prop.value.isString)
                    sc.name = prop.value.text.strip().toLower();
                else if (prop.name == "version" && prop.value.isString)
                    sc.version_ = prop.value.text.strip();
                else if (prop.name == "profile" && prop.value.isString)
                    sc.profile = prop.value.text.strip().toLower();
            }
            if (!sc.profile.length)
                sc.profile = "universal";
            if (sc.name.length)
                cmd.specs ~= sc;
        } else if (child.name == "locale") {
            parseLocale(child, cmd);
        } else if (child.name == topicName) {
            auto sec = new Section();
            parseSection(child, sec, 0, warnBudgets, syntax, sourceLabel);
            cmd.sections ~= sec;
        } else {
            rejectWrongTopicName(child, syntax, sourceLabel);
        }
    }

    if (!cmd.title.length) cmd.title = cmd.name;

    applyConceptualOrder(cmd.sections);

    return cmd;
}

/// KDL help names a topic `topic`. A `section` node in a KDL file is the old
/// SDL spelling; say so instead of silently dropping the subtree.
private void rejectWrongTopicName(const SchemaNode node, SchemaSyntax syntax, string sourceLabel) {
    if (syntax == SchemaSyntax.kdl && node.name == "section") {
        throw new Exception("prohelp schema error in '" ~ sourceLabel ~ "': KDL help names a topic 'topic', not 'section'"
            ~ (node.hasStr(0) ? " (section \"" ~ node.str(0) ~ "\")" : "") ~ ".");
    }
}

private void parseLocale(SchemaNode locTag, Command cmd) {
    if (!locTag.hasStr(0)) return;
    string lang = locTag.str(0).toLower();

    auto info = new LocaleInfo();
    foreach (child; locTag.children) {
        if (child.name == "summary") {
            info.summary = child.str(0);
        } else if (child.name == "description") {
            info.description = child.str(0);
        }
    }
    cmd.locales[lang] = info;
}

private void parseSection(SchemaNode secTag, Section sec, int level, bool warnBudgets,
        SchemaSyntax syntax, string sourceLabel) {
    auto topicName = topicNodeName(syntax);
    if (!secTag.hasStr(0)) {
        throw new Exception("prohelp schema error: '" ~ topicName ~ "' node must specify a string name.");
    }
    sec.name = secTag.str(0);

    foreach (child; secTag.children) {
        if (child.name == "summary") {
            sec.summary = child.str(0);
        } else if (child.name == "content") {
            sec.content = child.str(0);
        } else if (child.name == "content-ref" || child.name == "content_ref" || child.name == "content-file") {
            if (child.hasStr(0)) sec.contentRef = child.str(0);
            foreach (p; child.props)
                if (p.name == "format" && p.value.isString)
                    sec.contentFormat = p.value.text;
            foreach (sub; child.children) {
                if (sub.name == "format" && sub.hasStr(0))
                    sec.contentFormat = sub.str(0);
            }
        } else if (child.name == "content-format") {
            if (child.hasStr(0)) sec.contentFormat = child.str(0);
        } else if (child.name == "inline") {
            sec.inlineExpand = child.boolean(0);
        } else if (child.name == "kind") {
            if (child.hasStr(0))
                sec.kind = child.str(0).toLower();
        } else if (child.name == "depends-on") {
            foreach (v; child.values)
                if (v.isString)
                    sec.dependsOn ~= v.text;
        } else if (child.name == topicName) {
            auto sub = new Section();
            parseSection(child, sub, level + 1, warnBudgets, syntax, sourceLabel);
            sec.subsections ~= sub;
        } else if (child.name == "example") {
            sec.examples ~= parseExample(child);
        } else if (child.name == "option") {
            sec.options ~= parseOption(child, "medium");
        } else if (child.name == "dominance") {
            if (child.hasStr(0)) {
                string dom = child.str(0);
                foreach (optTag; child.children) {
                    if (optTag.name == "option") {
                        sec.options ~= parseOption(optTag, dom);
                    }
                }
            }
        } else {
            rejectWrongTopicName(child, syntax, sourceLabel);
        }
    }
}

/// Problems found while ordering siblings by `depends-on`.
public struct OrderProblem {
    string entry;
    string message;
}

/**
 * Conceptual order (least dependent first). Stable topological sort: walk the
 * declared order and take the first entry whose sibling dependencies are all
 * placed. Names that are not siblings are ignored here (reported by
 * `conceptualOrderProblems`). A cycle keeps declared order for the entries in it.
 */
public Section[] conceptualOrder(Section[] list, out OrderProblem[] problems) {
    bool[string] present;
    foreach (s; list) present[s.name] = true;
    foreach (s; list)
        foreach (d; s.dependsOn) {
            if ((d in present) is null)
                problems ~= OrderProblem(s.name, "depends-on '" ~ d ~ "', which is not a sibling");
            else if (d == s.name)
                problems ~= OrderProblem(s.name, "depends on itself");
        }

    Section[] ordered;
    bool[string] placed;
    auto remaining = list.dup;
    while (remaining.length) {
        ptrdiff_t pick = -1;
        foreach (i, s; remaining) {
            bool ready = true;
            foreach (d; s.dependsOn)
                if (d != s.name && (d in present) !is null && (d in placed) is null) {
                    ready = false;
                    break;
                }
            if (ready) { pick = cast(ptrdiff_t) i; break; }
        }
        if (pick < 0) {
            pick = 0;
            problems ~= OrderProblem(remaining[0].name, "is part of a depends-on cycle; declared order kept");
        }
        auto s = remaining[pick];
        ordered ~= s;
        placed[s.name] = true;
        remaining = remaining[0 .. pick] ~ remaining[pick + 1 .. $];
    }
    return ordered;
}

/// Reorder every level of the tree in place by `depends-on`.
public void applyConceptualOrder(ref Section[] list) {
    OrderProblem[] ignored;
    list = conceptualOrder(list, ignored);
    foreach (s; list)
        applyConceptualOrder(s.subsections);
}

unittest {
    Section mk(string n, string[] deps = null) {
        auto s = new Section();
        s.name = n;
        s.dependsOn = deps;
        return s;
    }
    OrderProblem[] probs;
    // engine is declared first but builds on the others: it moves last.
    auto got = conceptualOrder([mk("engine", ["sync"]), mk("list"), mk("show", ["list"]),
        mk("sync", ["list"])], probs);
    assert(got.map!(s => s.name).array == ["list", "show", "sync", "engine"]);
    assert(probs.length == 0);
    // No metadata: declared order stays.
    got = conceptualOrder([mk("b"), mk("a"), mk("c")], probs);
    assert(got.map!(s => s.name).array == ["b", "a", "c"]);
    // A cycle and an unknown name are reported, nothing is dropped.
    got = conceptualOrder([mk("x", ["y"]), mk("y", ["x"]), mk("z", ["nope"])], probs);
    assert(got.length == 3);
    assert(probs.canFind!(p => p.message.canFind("cycle")));
    assert(probs.canFind!(p => p.message.canFind("not a sibling")));

    auto cmd = parseHelpSDLContent(`command "t" {
        summary "s"
        section "commands" {
            summary "c"
            section "stop" {
                summary "x"
                depends-on "start-it"
            }
            section "start-it" {
                summary "y"
            }
        }
        section "guide" {
            summary "g"
            kind "commands"
        }
        section "notes" {
            summary "n"
        }
    }`, "mem.sdl", false);
    assert(cmd.sections[0].listsCommands);
    assert(cmd.sections[1].listsCommands);
    assert(!cmd.sections[2].listsCommands);
    assert(cmd.sections[0].subsections[0].name == "start-it");
    assert(cmd.sections[0].subsections[1].dependsOn == ["start-it"]);
}

private Example parseExample(SchemaNode exTag) {
    auto ex = new Example();
    if (exTag.values.length >= 2) {
        ex.title = exTag.str(0);
        ex.command = exTag.str(1);
    } else if (exTag.values.length == 1) {
        ex.command = exTag.str(0);
    }
    return ex;
}

unittest {
    import std.file : chdir, getcwd, mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.datetime.systime : Clock;

    auto root = buildPath(tempDir, "prohelp-cref-" ~ Clock.currTime.stdTime.to!string);
    auto schemaDir = buildPath(root, "schema");
    auto other = buildPath(root, "other");
    mkdirRecurse(schemaDir);
    mkdirRecurse(other);
    void removeTree() {
        try {
            rmdirRecurse(root);
        } catch (Exception) {
        }
    }
    scope (exit) removeTree();
    write(buildPath(schemaDir, "body.txt"), "from-schema");
    write(buildPath(other, "body.txt"), "from-cwd");
    write(buildPath(other, "only-in-cwd.txt"), "from-cwd");
    write(buildPath(schemaDir, "help.sdl"),
        "command \"t\" {\n  summary \"s\"\n  description \"d\"\n"
        ~ "  section \"a\" {\n    summary \"s\"\n    content-ref \"body.txt\"\n  }\n}\n");

    auto cwd = getcwd();
    chdir(other);
    scope (exit) chdir(cwd);

    auto fromFile = parseHelpSDL(buildPath(schemaDir, "help.sdl"), false);
    assert(fromFile.sections.length == 1);
    assert(fromFile.sections[0].content == "from-schema");

    auto embedded = parseHelpSDLContent(
        "command \"t\" {\n  summary \"s\"\n  description \"d\"\n"
        ~ "  section \"a\" {\n    summary \"s\"\n    content-ref \"only-in-cwd.txt\"\n  }\n}\n",
        "help.sdl", false);
    assert(!embedded.sections[0].content.canFind("from-cwd"));
    assert(embedded.schemaDir != other);
}

private Option parseOption(SchemaNode optTag, string dominance) {
    auto opt = new Option();
    opt.dominance = dominance;

    if (optTag.values.length > 1) {
        foreach (v; optTag.values[0 .. $ - 1])
            if (v.isString)
                opt.flags ~= v.text;
        opt.description = optTag.str(optTag.values.length - 1);
    } else if (optTag.values.length == 1) {
        opt.description = optTag.str(0);
    }
    return opt;
}

unittest {
    // The same help in KDL (topic) and SDL (section) builds the same model.
    enum sdl = q"SDL
command "t" {
    summary "s"
    section "commands" {
        summary "c"
        section "stop" {
            summary "x"
            depends-on "start-it"
        }
        section "start-it" {
            summary "y"
            inline true
            example "Try" "t start-it"
            dominance "high" {
                option "-f" "--force" "Force it"
            }
            content-ref "body.adoc" {
                format "asciidoc"
            }
        }
    }
}
SDL";
    enum kdlText = q"KDL
command "t" {
    summary "s"
    topic "commands" {
        summary "c"
        topic "stop" {
            summary "x"
            depends-on "start-it"
        }
        topic "start-it" {
            summary "y"
            inline #true
            example "Try" "t start-it"
            dominance "high" {
                option "-f" "--force" "Force it"
            }
            content-ref "body.adoc" format="asciidoc"
        }
    }
}
KDL";
    auto a = parseHelpSchemaContent(sdl, "help.sdl", false);
    auto b = parseHelpSchemaContent(kdlText, "help.kdl", false);
    foreach (cmd; [a, b]) {
        assert(cmd.sections.length == 1);
        auto kids = cmd.sections[0].subsections;
        assert(kids.map!(s => s.name).array == ["start-it", "stop"]);
        assert(kids[0].inlineExpand);
        assert(kids[0].examples[0].command == "t start-it");
        assert(kids[0].options[0].flags == ["-f", "--force"]);
        assert(kids[0].options[0].dominance == "high");
        assert(kids[0].contentFormat == "asciidoc");
    }
    // SDL content with a KDL label is still read as SDL by the SDL entry point.
    assert(parseHelpSDLContent(sdl, "memory", false).sections.length == 1);
    // A KDL file that still says "section" is an error, not a silent drop.
    bool threw;
    try parseHelpSchemaContent("command \"t\" {\n    section \"a\" {\n        summary \"s\"\n    }\n}\n", "help.kdl", false);
    catch (Exception e) threw = e.msg.canFind("'topic', not 'section'");
    assert(threw);

    // Companion exe icon reference: property form and block form.
    auto propExe = parseHelpSchemaContent(
        "command \"vib\" {\n    summary \"s\"\n    icon from-exe=\"Vibrato.exe\" resource-index=2\n}\n",
        "help.kdl", false);
    assert(propExe.iconFromExe == "Vibrato.exe");
    assert(propExe.iconResourceIndex == 2);

    auto blkExe = parseHelpSchemaContent(
        "command \"vib\" {\n    summary \"s\"\n    icon {\n        from-exe \"../Vibrato.exe\"\n        resource-index 0\n        glyph \"V\"\n    }\n}\n",
        "help.kdl", false);
    assert(blkExe.iconFromExe == "../Vibrato.exe");
    assert(blkExe.iconResourceIndex == 0);
    assert(blkExe.iconGlyph == "V");
}
