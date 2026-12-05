module prohelp.embedded;

import std.algorithm;
import std.string;
import prohelp.content;
import prohelp.parser;

shared static this() {
    embeddedContentProvider = &provideEmbeddedContent;
}

string provideEmbeddedContent(string refPath) {
    version (ProhelpExecutable) {
        auto n = refPath.replace("\\", "/");
        if (n == "docs/shell-help.adoc" || n.endsWith("/docs/shell-help.adoc"))
            return embeddedShellHelpAdoc;
    }
    return "";
}

version (ProhelpExecutable) {
    private enum embeddedShellHelpAdoc = import("shell-help.adoc");
}

/// Fill shell-help section body when content-ref cannot resolve (installed binary).
public void fillEmbeddedShellHelp(Command cmd) {
    version (ProhelpExecutable) {
        auto sec = cmd.findSection(["shell-help"]);
        if (sec is null) return;
        if (!sec.content.length || sec.content.canFind("content-ref failed")) {
            sec.content = asciidocToPlain(embeddedShellHelpAdoc);
        }
    }
}
