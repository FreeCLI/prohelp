module prohelp.helpbin;

import prohelp.optsyntax;

/// What the `help` binary should do with its arguments (NS-15, 2026-12-12).
enum HelpBinAction {
    dispatch,   /// show help for `topics`
    ownHelp,    /// `help -h`, `help -help`, `help --help`: print the binary's own usage
    usageError  /// invalid option; print `message` on stderr and exit 2 (CD-8)
}

struct HelpBinPlan {
    HelpBinAction action;
    string[] topics;
    string message;
}

private OptionSchema helpBinSchema() {
    return OptionSchema.fromFlags(["-h", "-help"]);
}

/**
 * Read the `help` binary's arguments.
 *
 * `-h`, `-help` and `--help` print the binary's own usage when they come
 * first. A bare `--` ends options: every later token is a topic, even if it
 * starts with a dash. Three or more dashes (`---help`) and any other option
 * are usage errors, found with the NS-15 classifier.
 */
HelpBinPlan planHelpBin(string[] args) {
    HelpBinPlan p;
    auto schema = helpBinSchema();
    bool ended;
    foreach (i, tok; args) {
        if (ended) {
            p.topics ~= tok;
            continue;
        }
        auto t = classifyOption(tok, schema);
        final switch (t.kind) {
            case OptKind.endOfOptions:
                ended = true;
                continue;
            case OptKind.operand:
            case OptKind.stdio:
                p.topics ~= tok;
                continue;
            case OptKind.error:
                p.action = HelpBinAction.usageError;
                p.message = "help: " ~ t.message;
                return p;
            case OptKind.shortOpt:
            case OptKind.longOpt:
            case OptKind.bundle:
                if (i == 0 && !t.hasValue && t.names.length == 1
                        && (t.names[0] == "h" || t.names[0] == "help")) {
                    p.action = HelpBinAction.ownHelp;
                    return p;
                }
                p.action = HelpBinAction.usageError;
                p.message = "help: unknown option '" ~ tok ~ "'\n  usage: help [--] <command> [topic...]"
                    ~ "\n  help -help prints this program's own usage";
                return p;
        }
    }
    return p;
}

unittest {
    auto own1 = planHelpBin(["--help"]);
    assert(own1.action == HelpBinAction.ownHelp);
    assert(planHelpBin(["-help"]).action == HelpBinAction.ownHelp);
    assert(planHelpBin(["-h"]).action == HelpBinAction.ownHelp);

    auto bad = planHelpBin(["---help"]);
    assert(bad.action == HelpBinAction.usageError);
    assert(bad.message.canFindHelper("three or more dashes"));
    assert(planHelpBin(["git", "---x"]).action == HelpBinAction.usageError);

    auto unk = planHelpBin(["--verbose"]);
    assert(unk.action == HelpBinAction.usageError);
    assert(unk.message.canFindHelper("unknown option '--verbose'"));
    assert(planHelpBin(["-verb"]).action == HelpBinAction.usageError);
    assert(planHelpBin(["-ofile"]).action == HelpBinAction.usageError);
    assert(planHelpBin(["git", "--help"]).action == HelpBinAction.usageError);

    auto after = planHelpBin(["--", "---help"]);
    assert(after.action == HelpBinAction.dispatch && after.topics == ["---help"]);
    auto after2 = planHelpBin(["--", "--help", "-x"]);
    assert(after2.action == HelpBinAction.dispatch && after2.topics == ["--help", "-x"]);

    auto plain = planHelpBin(["git", "commit"]);
    assert(plain.action == HelpBinAction.dispatch && plain.topics == ["git", "commit"]);
    assert(planHelpBin([]).action == HelpBinAction.dispatch);
    auto dash = planHelpBin(["-"]);
    assert(dash.action == HelpBinAction.dispatch && dash.topics == ["-"]);
}

private bool canFindHelper(string hay, string needle) {
    import std.string : indexOf;
    return hay.indexOf(needle) >= 0;
}
