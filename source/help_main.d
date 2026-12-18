module help_main;

import prohelp.termout;
import prohelp.dispatch;
import prohelp.helpbin;

/**
 * Legacy binary name `help`. Prefer the shell function from
 * `prohelp wrapper install` (builtins beat PATH on bash/zsh).
 * This binary remains for Windows/cmd-adjacent use and explicit help.exe calls.
 *
 * Options follow NS-15 (2026-12-12): `-h`, `-help` and `--help` print this
 * program's usage; `---x` and other invalid options exit 2; after a bare `--`
 * every token is a topic.
 */
int main(string[] argv) {
    auto plan = planHelpBin(argv.length > 1 ? argv[1 .. $] : []);
    final switch (plan.action) {
        case HelpBinAction.ownHelp:
            writeln("help — prohelp PATH dispatcher (prefer: prohelp wrapper install)");
            writeln("Usage: help [--] <command> [topic...]");
            writeln("Docs:  https://freecli.github.io/prohelp/shell-help.html");
            return 0;
        case HelpBinAction.usageError:
            stderr.writeln(plan.message);
            return 2;
        case HelpBinAction.dispatch:
            return runAsHelp(plan.topics);
    }
}
