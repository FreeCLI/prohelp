module app;

import std.array;
import std.algorithm;
import std.string;
import prohelp.termout;
import prohelp.check;
import prohelp.migrate;
import prohelp.config;
import prohelp.dispatch;
import prohelp.intercept : interceptHelp, isHelpInvocation, InterceptKind;
import prohelp.registration;
import prohelp.scaffold;
import prohelp.wrapper;
version (ProhelpExecutable)
{
    import dui.cli_launch : CliLaunchSpec;
    import dui.window.cli_launch_window : runCliWithLaunchWindow;
    import tgc.gcobj;
}

version (ProhelpExecutable) {
    private enum embeddedHelpKdl = import("help.kdl");
    /// Version source: the root VERSION file (skill version-source).
    private enum prohelpVersion = import("VERSION");
}

private bool isSchemaPath(string arg) {
    return isHelpSchemaPath(arg);
}

private InterceptConfig parseCliConfig(ref string[] args) {
    InterceptConfig config;

    while (args.length > 0) {
        if (args[0] == "--schema" || args[0] == "-f") {
            if (args.length < 2) {
                stderr.writeln("prohelp error: Missing path after '" ~ args[0] ~ "'.");
                return InterceptConfig.init;
            }
            config = InterceptConfig.fromFile(args[1]);
            args = args[2 .. $];
            continue;
        }

        if (args[0] == "--") {
            args = args[1 .. $];
            break;
        }

        if (isSchemaPath(args[0])) {
            config = InterceptConfig.fromFile(args[0]);
            args = args[1 .. $];
            continue;
        }

        break;
    }

    if (!config.isConfigured) {
        version (ProhelpExecutable) {
            config = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl")
                .withVersion(prohelpVersion)
                .withConformance(true);
        } else {
            config = InterceptConfig.cwdDefault();
        }
    }

    return config;
}

void main(string[] argv) {
    version (ProhelpExecutable)
    {
        CliLaunchSpec spec;
        spec.toolName = "prohelp";
        runCliWithLaunchWindow(spec, () { runProhelp(argv); return 0; });
    }
    else
        runProhelp(argv);
}

void runProhelp(string[] argv) {
    string[] args = argv.dup;
    string program = args.length > 0 ? args[0] : "prohelp";
    string[] tail = args.length > 1 ? args[1 .. $].dup : [];

    if (tail.length == 1 && (tail[0] == "--version" || tail[0] == "-V" || tail[0] == "version")) {
        version (ProhelpExecutable) {
            writeln("prohelp ", prohelpVersion.strip());
        } else {
            writeln("prohelp");
        }
        return;
    }

    if (tail.length && tail[0] == "wrapper") {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runWrapperCommand(tail[1 .. $]));
    }

    if (tail.length && (tail[0] == "--as-help" || tail[0] == "as-help")) {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runAsHelp(tail[1 .. $]));
    }

    if (tail.length && tail[0] == "init") {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runInitCommand(tail[1 .. $]));
    }

    if (tail.length && tail[0] == "fill") {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runFillCommand(tail[1 .. $]));
    }

    if (tail.length && tail[0] == "migrate") {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runMigrateCommand(tail[1 .. $]));
    }

    if (tail.length && tail[0] == "check") {
        import core.stdc.stdlib : exit;
        exit(cast(ubyte) runCheckCommand(tail[1 .. $]));
    }

    InterceptConfig config = parseCliConfig(tail);

    if (!config.isConfigured && tail.length > 0 && (tail[0] == "--schema" || tail[0] == "-f")) {
        return;
    }

    if (!config.isConfigured) {
        stderr.writeln("prohelp error: No help schema available.");
        return;
    }

    string progLabel = config.schemaPath.length ? "" : program;
    string[] helpArgs;
    if (tail.length == 0) {
        helpArgs = [progLabel];
    } else if (isHelpInvocation([program] ~ tail)) {
        helpArgs = [progLabel] ~ tail;
    } else {
        stderr.writeln("prohelp error: Unrecognized arguments.");
        stderr.writeln("Run 'prohelp --help' for built-in help, or:");
        stderr.writeln("  prohelp init [--name myapp] [--fill]");
        stderr.writeln("  prohelp fill [help.kdl]");
        stderr.writeln("  prohelp check [help.kdl] [--strict]");
        stderr.writeln("  prohelp migrate [help.sdl] [--output help.kdl] [--force]");
        stderr.writeln("  prohelp wrapper install");
        stderr.writeln("  prohelp --as-help <command>");
        stderr.writeln("  prohelp path/to/help.kdl --help");
        stderr.writeln("  prohelp path/to/help.md --help");
        return;
    }

    auto helpResult = interceptHelp(helpArgs, config);
    if (helpResult.kind == InterceptKind.usageError) {
        import core.stdc.stdlib : exit;
        exit(2);
    }
}
