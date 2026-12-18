module prohelp.migrate;

/**
 * `prohelp migrate`: convert a `help.sdl` to `help.kdl`.
 *
 * The SDL tree is rewritten as KDL with `section` renamed to `topic`. The
 * output is read back and compared node for node, and both files are loaded
 * as help and compared as JSON help, before anything is written.
 */

import std.file;
import std.path;
import prohelp.termout;
import std.string;
import prohelp.config;
import prohelp.jsonhelp : renderHelpJson;
import prohelp.parser;
import prohelp.schemanode;

/// `help.sdl` → `help.kdl`; `demo-help.sdl` → `demo-help.kdl`.
string kdlPathFor(string sdlPath) {
    return setExtension(sdlPath, ".kdl");
}

/// Convert SDL schema text and prove the KDL loads as the same help.
/// `base` is the directory content-ref paths resolve against.
MigrationResult migrateSchemaText(string sdl, string label, string base) {
    auto r = migrateSdlToKdl(sdl, label);
    auto before = parseHelpSDLContent(sdl, label, false, base);
    auto after = parseHelpKDLContent(r.kdl, kdlPathFor(label), false, base);
    if (renderHelpJson(before, [], "") != renderHelpJson(after, [], ""))
        throw new Exception("prohelp migrate: the KDL file loads as different help than the SDL file");
    return r;
}

void printMigrateUsage() {
    writeln("Usage: prohelp migrate [help.sdl] [--output help.kdl] [--force] [--stdout]");
    writeln("  Converts an SDL help schema to KDL. 'section' becomes 'topic'; everything else");
    writeln("  keeps its name. The SDL file is left in place: delete it once your build");
    writeln("  embeds help.kdl. When both exist, help.kdl is the one that loads.");
    writeln("  Default input: ./help.sdl. Default output: the input path with .kdl.");
    writeln("  --output, -o PATH  write here instead");
    writeln("  --force            overwrite an existing output file");
    writeln("  --stdout           print the KDL instead of writing a file");
}

int runMigrateCommand(string[] args) {
    string input;
    string output;
    bool force;
    bool toStdout;
    for (size_t i = 0; i < args.length; i++) {
        auto arg = args[i];
        if (arg == "--help" || arg == "-h" || arg == "-help") {
            printMigrateUsage();
            return 0;
        }
        if (arg == "--force" || arg == "-f") {
            force = true;
            continue;
        }
        if (arg == "--stdout") {
            toStdout = true;
            continue;
        }
        if (arg == "--output" || arg == "-o") {
            if (i + 1 >= args.length) {
                stderr.writeln("prohelp migrate: ", arg, " needs a path");
                return 2;
            }
            output = args[++i];
            continue;
        }
        if (arg.startsWith("--output=")) {
            output = arg["--output=".length .. $];
            continue;
        }
        if (arg.startsWith("-")) {
            stderr.writeln("prohelp migrate: unknown flag ", arg);
            return 2;
        }
        if (input.length) {
            stderr.writeln("prohelp migrate: extra argument ", arg);
            return 2;
        }
        input = arg;
    }

    if (!input.length) input = "help.sdl";
    if (!exists(input) || !isFile(input)) {
        stderr.writeln("prohelp migrate: '", input, "' not found");
        return 2;
    }
    if (!isSdlSchemaPath(input)) {
        stderr.writeln("prohelp migrate: '", input, "' is not an SDL schema (.sdl)");
        return 2;
    }
    if (!output.length) output = kdlPathFor(input);

    MigrationResult r;
    try {
        string base;
        try {
            base = dirName(absolutePath(input));
        } catch (Exception) {
        }
        r = migrateSchemaText(readText(input), input, base);
    } catch (Exception e) {
        stderr.writeln(e.msg);
        return 1;
    }

    if (toStdout) {
        write(r.kdl);
    } else {
        if (exists(output) && !force) {
            stderr.writeln("prohelp migrate: '", output, "' already exists. Pass --force to overwrite.");
            return 2;
        }
        std.file.write(output, r.kdl);
        writeln("Wrote ", output, " from ", input, " (section is now topic).");
    }
    auto note = toStdout ? stderr : stdout;
    if (r.commentLines)
        note.writeln("Note: ", r.commentLines, " comment line(s) in ", input,
            " are not carried over. Copy any you need into ", output, " as // comments.");
    if (!toStdout) {
        writeln("Next:");
        writeln("  prohelp check ", output);
        writeln("  If the program embeds the schema, embed ", baseName(output),
            " and pass \"", baseName(output), "\" as the label, then delete ", input, ".");
    }
    return 0;
}

unittest {
    import std.algorithm : canFind;
    import std.conv : to;
    import std.datetime.systime : Clock;

    auto dir = buildPath(tempDir, "prohelp-migrate-" ~ Clock.currTime.stdTime.to!string);
    mkdirRecurse(dir);
    void cleanup() {
        try rmdirRecurse(dir);
        catch (Exception) {}
    }
    scope (exit) cleanup();
    auto sdlPath = buildPath(dir, "help.sdl");
    std.file.write(buildPath(dir, "body.txt"), "from a file");
    std.file.write(sdlPath, "# a comment\ncommand \"t\" {\n    summary \"s\"\n"
        ~ "    section \"a\" {\n        summary \"x\"\n        content-ref \"body.txt\"\n    }\n}\n");
    assert(runMigrateCommand([sdlPath]) == 0);
    auto kdlPath = buildPath(dir, "help.kdl");
    assert(exists(kdlPath));
    auto text = readText(kdlPath);
    assert(text.canFind("topic \"a\""), text);
    auto cmd = parseHelpSchema(kdlPath, false);
    assert(cmd.sections[0].content == "from a file");
    // A second run refuses to overwrite without --force.
    assert(runMigrateCommand([sdlPath]) == 2);
    assert(runMigrateCommand([sdlPath, "--force"]) == 0);
    assert(runMigrateCommand([kdlPath]) == 2);
    assert(kdlPathFor("x/demo-help.sdl") == buildPath("x", "demo-help.kdl")
        || kdlPathFor("x/demo-help.sdl") == "x/demo-help.kdl");
}
