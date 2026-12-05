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
        ~ "Intensity is the switch's own value. -clean 2, -clean high, and -verbose 0 "
        ~ "(0 means off) reach the program as written. A bare -clean uses that switch's "
        ~ "default level. A trailing ! is not intensity. --2 and --high are not intensity. "
        ~ "There is no ~ fallback.\n"
        ~ "\n"
        ~ "Bash and zsh\n"
        ~ "  Unquoted ? is a glob. It may expand to file names, vanish, or fail with "
        ~ "\"no matches found\" (zsh). The same is true of ?? and of glued keys such as ?i.\n"
        ~ "  Spellings that remain available: -help, help, -help/interact, help/interact, "
        ~ "and -help/interactive (the same view). Short forms that also reach the program: "
        ~ "-help/i and help/i. Set a language with -lang de.\n"
        ~ "\n"
        ~ "Git Bash and MSYS\n"
        ~ "  A one-letter switch and a slash are rewritten before a native program sees them. "
        ~ "-h/i does not arrive as -h/i. A leading /i is rewritten as a drive path. "
        ~ "Use -help/interact or help/interact.\n"
        ~ "\n"
        ~ "PowerShell\n"
        ~ "  An unquoted switch with a dot is split at the dot. -video.codec arrives as two "
        ~ "arguments. Use a slash: -video/codec.\n"
        ~ "\n"
        ~ "cmd.exe\n"
        ~ "  / is passed through. When delayed expansion is on, ! is consumed. Intensity does "
        ~ "not use !, so write -clean 2 or -clean high.\n"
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
