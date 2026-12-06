module prohelp.compatibility;

import prohelp.content;
import prohelp.docmodel;
import prohelp.parser;

import std.algorithm : canFind;
import std.string;

/**
 * Built-in `compatibility` topic (CH-28). Every tool that renders help
 * through prohelp gets this page. A schema may already have a section
 * named `compatibility`; its text is kept under "This tool".
 */
void ensureCompatibilityTopic(Command cmd) {
    enum marker = "Shell notes";
    auto existing = cmd.findSection(["compatibility"]);
    if (existing is null) {
        auto sec = new Section();
        sec.name = "compatibility";
        sec.summary = "Shells where a spelling does not reach the program";
        sec.content = compatibilityBody();
        sec.bodyDoc = parseDocModel(sec.content, ContentFormat.text);
        cmd.sections ~= sec;
        return;
    }
    if (!existing.summary.length)
        existing.summary = "Shells where a spelling does not reach the program";
    if (existing.content.startsWith(marker)) {
        if (!existing.bodyDoc.blocks.length)
            existing.bodyDoc = parseDocModel(existing.content, ContentFormat.text);
        return;
    }
    if (existing.content.length)
        existing.content = compatibilityBody() ~ "\n\nThis tool\n" ~ existing.content;
    else
        existing.content = compatibilityBody();
    auto fmt = existing.contentFormat.length
        ? parseContentFormat(existing.contentFormat)
        : ContentFormat.text;
    existing.bodyDoc = parseDocModel(existing.content, fmt);
}

string compatibilityBody() {
    return "Shell notes\n"
        ~ "\n"
        ~ "Verified on\n"
        ~ "  2026-12-05. Measured: bash 5.2.37, Windows PowerShell 5.1, PowerShell 7.7.0, "
        ~ "Git Bash (MSYS 3.6.10), cmd. From shell documentation, not re-run here: zsh "
        ~ "(NOMATCH), fish, Plus Shell (plush). Rows below say which.\n"
        ~ "\n"
        ~ "Unavailable spellings\n"
        ~ "  Unquoted ? and ?? are a glob in bash (measured: they expand to file names). "
        ~ "In zsh they error with \"no matches found\" (documentation). Glued keys such as "
        ~ "?i are the same glob. They are not available there. Use -help, help, "
        ~ "-help/interact, or help/interact.\n"
        ~ "  A trailing ! is history expansion in interactive bash and zsh, and delayed "
        ~ "expansion in cmd. It is not available there. Write the level value: -clean 2, "
        ~ "-clean high, or -verbose 0 (0 means off). A bare -clean uses that switch's "
        ~ "default level. --2 and --high are not intensity. There is no ~ fallback.\n"
        ~ "  PowerShell splits an unquoted dotted switch. -video.codec arrives as two "
        ~ "arguments (measured). Use -video/codec.\n"
        ~ "  Git Bash and MSYS rewrite a one-letter switch plus a slash, and a leading /i, "
        ~ "before a native program sees them (measured). -h/i is not a mode. "
        ~ "Use -help/interact or help/interact.\n"
        ~ "\n"
        ~ "Always works\n"
        ~ "  -help, help, -help/interact, help/interact, and -help/interactive (the same view) "
        ~ "reach the program on every shell listed above. Short forms that also arrive: "
        ~ "-help/i and help/i. -lang de sets the output language. -clean 2 and -clean high "
        ~ "are level values and need no special character.\n"
        ~ "\n"
        ~ "Quoting facts\n"
        ~ "  A quoted '?' can reach the program. That is a shell fact. It is not the "
        ~ "spelling this help teaches.\n"
        ~ "\n"
        ~ "Legacy lowering\n"
        ~ "  Nested settings use a slash: -video/codec. Help modes use the same slash: "
        ~ "-help/interact. A one-letter switch takes no /key. Dotted names are not used.\n"
        ~ "\n"
        ~ "Language\n"
        ~ "  -lang takes a code, for example -lang de. -help/de is not a language. "
        ~ "It is an unknown mode.\n";
}

unittest {
    auto cmd = new Command();
    cmd.name = "git";
    ensureCompatibilityTopic(cmd);
    auto sec = cmd.findSection(["compatibility"]);
    assert(sec !is null);
    assert(sec.content.canFind("Shell notes"));
    assert(sec.content.canFind("PowerShell"));
    assert(sec.content.canFind("-help/i"));
    assert(sec.content.canFind("-clean 2"));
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
    assert(merged.content.canFind("Shell notes"));
    assert(merged.content.canFind("This tool"));
    assert(merged.content.canFind("-output"));
}
