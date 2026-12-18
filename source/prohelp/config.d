module prohelp.config;

import std.path;
import std.string;
import prohelp.document;
import prohelp.parser;

/// Schema source for a single intercept invocation.
public struct InterceptConfig {
    string schemaPath = "";
    string schemaContent = "";
    string schemaLabel = "help.sdl";
    /// Version of the consuming program, shown in its help. Read it from the
    /// project's version source at build time, for example
    /// `.withVersion(import("VERSION"))`. Do not hand-write it here.
    string appVersion = "";
    bool conformsSet = false;
    bool conforms = false;

    /// Copy of this config that shows `ver` as the program version.
    InterceptConfig withVersion(string ver) const {
        InterceptConfig c = this;
        c.appVersion = ver.strip();
        return c;
    }

    /// Record build-time FreeCLI specification conformance for `help info`.
    InterceptConfig withConformance(bool ok = true) const {
        InterceptConfig c = this;
        c.conformsSet = true;
        c.conforms = ok;
        return c;
    }

    @property bool isConfigured() const {
        return schemaPath.length > 0 || schemaContent.length > 0;
    }

    static InterceptConfig fromFile(string path) {
        InterceptConfig config;
        config.schemaPath = path;
        config.schemaLabel = path;
        return config;
    }

    /// `label` names the syntax: `help.kdl` (KDL), `help.sdl` (SDL, deprecated),
    /// or a document name (`help.md`, `help.adoc`, `help.cmk`). The default stays
    /// `help.sdl` so programs that embed SDL without a label keep working; pass
    /// `"help.kdl"` with KDL content.
    static InterceptConfig fromContent(string content, string label = "help.sdl") {
        InterceptConfig config;
        config.schemaContent = content;
        config.schemaLabel = label;
        return config;
    }

    /// Host-application default: `help.kdl` in the working directory, else the
    /// deprecated `help.sdl`.
    static InterceptConfig cwdDefault() {
        return fromFile(defaultNodeSchemaName("."));
    }
}

/// `help.kdl` when it exists in `dir`, else `help.sdl` when that exists, else
/// `help.kdl` (the name new schemas use).
string defaultNodeSchemaName(string dir) {
    import std.file : exists, isFile;
    foreach (name; ["help.kdl", "help.sdl"]) {
        auto p = dir == "." ? name : buildPath(dir, name);
        if (exists(p) && isFile(p)) return p;
    }
    return dir == "." ? "help.kdl" : buildPath(dir, "help.kdl");
}

/// True when path looks like a prohelp schema (KDL, SDL, or document formats).
bool isHelpSchemaPath(string path) {
    auto lower = path.toLower();
    return lower.endsWith(".kdl")
        || lower.endsWith(".sdl")
        || lower.endsWith(".md")
        || lower.endsWith(".markdown")
        || lower.endsWith(".adoc")
        || lower.endsWith(".asciidoc")
        || lower.endsWith(".cmk");
}

bool isSdlSchemaPath(string path) {
    return path.toLower().endsWith(".sdl");
}

bool isKdlSchemaPath(string path) {
    return path.toLower().endsWith(".kdl");
}

/// True for the node schemas (`help.kdl` or `help.sdl`), as opposed to documents.
bool isNodeSchemaPath(string path) {
    return isKdlSchemaPath(path) || isSdlSchemaPath(path);
}

/// One line for authoring tools (check, fill, migrate) when a schema is SDL.
/// Programs that only show help never print it: their users cannot act on it.
string sdlDeprecationLine(string path) {
    auto kdlPath = path.length > 4 ? path[0 .. $ - 4] ~ ".kdl" : "help.kdl";
    return "prohelp: " ~ path ~ " is SDL, which is deprecated; run 'prohelp migrate " ~ path
        ~ "' to write " ~ kdlPath ~ " (SDL still loads).";
}

public Command loadCommand(const InterceptConfig config) {
    if (config.schemaContent.length > 0) {
        if (isKdlSchemaPath(config.schemaLabel))
            return parseHelpKDLContent(config.schemaContent, config.schemaLabel);
        if (isSdlSchemaPath(config.schemaLabel) || config.schemaLabel.startsWith("embedded"))
            return parseHelpSDLContent(config.schemaContent, config.schemaLabel);
        return parseHelpDocumentContent(config.schemaContent, config.schemaLabel);
    }

    string path = config.schemaPath.length > 0 ? config.schemaPath : defaultNodeSchemaName(".");
    if (isNodeSchemaPath(path)) return parseHelpSchema(path);
    return parseHelpDocument(path);
}
