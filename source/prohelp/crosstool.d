module prohelp.crosstool;

import prohelp.content;
import prohelp.docmodel;
import prohelp.parser;
import prohelp.topicpath;

import std.algorithm : canFind;
import std.file : exists, isFile;
import std.path : buildPath, pathSeparator;
import std.process : environment;
import std.string;

/**
 * Loads another tool's help.
 *
 * Tests pass a stand-in. The default checks PATH and, when the tool is
 * installed, runs `tool -help/text` and reads the text. A tool that is not
 * installed yields no command; callers render the link as missing and do
 * not follow it.
 *
 * This is not the host window-messaging client. That client, when it is
 * needed, belongs in a sibling folder (`prohelp-windows`). shell-framework
 * owns the message schema. This seam only fetches help text.
 */
interface CrossToolHelp {
    bool installed(string tool);
    /// Null when the tool is not installed.
    Command load(string tool, string[] topicPath);
}

class TableCrossToolHelp : CrossToolHelp {
    Command[string] byName;

    bool installed(string tool) {
        return (tool in byName) !is null;
    }

    Command load(string tool, string[] topicPath) {
        auto p = tool in byName;
        return p is null ? null : *p;
    }
}

class InvokingCrossToolHelp : CrossToolHelp {
    bool installed(string tool) {
        return toolOnPath(tool);
    }

    Command load(string tool, string[] topicPath) {
        if (!isSafeToolName(tool) || !installed(tool))
            return null;
        auto text = captureToolHelp(tool, topicPath);
        return syntheticCommand(tool, topicPath, text);
    }
}

CrossToolHelp defaultCrossToolHelp() {
    return new InvokingCrossToolHelp();
}

bool isSafeToolName(string tool) {
    if (!isToolName(tool))
        return false;
    if (tool.canFind("/") || tool.canFind("\\") || tool.canFind("..") || tool.canFind(" "))
        return false;
    return true;
}

bool toolOnPath(string tool) {
    if (!isSafeToolName(tool))
        return false;
    return toolOnSearchPath(tool, environment.get("PATH", ""));
}

bool toolOnSearchPath(string tool, string pathEnv) {
    if (!isSafeToolName(tool) || !pathEnv.length)
        return false;
    version (Windows)
        string[] exts = ["", ".exe", ".cmd", ".bat", ".com"];
    else
        string[] exts = [""];
    foreach (dir; pathEnv.split(pathSeparator)) {
        if (!dir.length)
            continue;
        foreach (ext; exts) {
            auto full = buildPath(dir, tool ~ ext);
            if (exists(full) && isFile(full))
                return true;
        }
    }
    return false;
}

string captureToolHelp(string tool, string[] topicPath) {
    import std.process : Config, execute;

    if (!isSafeToolName(tool))
        return "";
    string[] args;
    args ~= tool;
    args ~= "-help/text";
    foreach (seg; topicPath) {
        if (seg.canFind("\0"))
            return "";
        args ~= seg;
    }
    try {
        auto result = execute(args, null, Config.suppressConsole, 256 * 1024);
        return result.output;
    } catch (Exception) {
        return "";
    }
}

Command syntheticCommand(string tool, string[] topicPath, string text) {
    auto cmd = new Command();
    cmd.name = tool;
    cmd.title = tool;
    cmd.summary = "Help from " ~ tool;
    if (!text.length)
        text = "(no help text returned)";
    if (!topicPath.length) {
        cmd.description = text;
        cmd.rootDoc = parseDocModel(text, ContentFormat.text);
        return cmd;
    }
    Section parent;
    foreach (i, seg; topicPath) {
        auto sec = new Section();
        sec.name = seg;
        sec.summary = seg;
        if (i + 1 == topicPath.length) {
            sec.content = text;
            sec.bodyDoc = parseDocModel(text, ContentFormat.text);
        }
        if (parent is null)
            cmd.sections ~= sec;
        else
            parent.subsections ~= sec;
        parent = sec;
    }
    return cmd;
}

unittest {
    assert(isSafeToolName("git"));
    assert(isSafeToolName("prohelp-cli"));
    assert(!isSafeToolName(""));
    assert(!isSafeToolName("../git"));
    assert(!isSafeToolName("git status"));
    assert(!isSafeToolName("git/commit"));
    assert(!toolOnPath("prohelp-no-such-tool-zz"));

    auto other = new Command();
    other.name = "man";
    auto table = new TableCrossToolHelp();
    assert(!table.installed("man"));
    table.byName["man"] = other;
    assert(table.installed("man"));
    assert(table.load("man", ["intro"]) is other);
    assert(table.load("missing", []) is null);

    auto syn = syntheticCommand("man", ["intro"], "Hello intro");
    assert(syn.findSection(["intro"]) !is null);
    assert(syn.findSection(["intro"]).content.canFind("Hello intro"));
}
