module prohelp.topicpath;

import prohelp.parser;

import std.algorithm : canFind, filter;
import std.array;
import std.string;

/**
 * A help topic address.
 *
 * `git/commit/options` and `git commit options` are paths inside the current
 * tool. `git:commit/options` names another tool (`git`) and the path
 * `commit/options` inside that tool's help.
 */
struct TopicPath {
    string tool;
    string[] segments;
    bool external;
    string raw;

    string display() const {
        if (external)
            return raw;
        if (tool.length) {
            auto rest = segments.join("/");
            return rest.length ? tool ~ ":" ~ rest : tool;
        }
        return segments.join("/");
    }
}

TopicPath parseTopicTarget(string raw) {
    TopicPath tp;
    tp.raw = raw.strip();
    auto s = tp.raw;
    if (!s.length)
        return tp;
    auto lower = s.toLower();
    if (lower.startsWith("http://") || lower.startsWith("https://") || lower.startsWith("mailto:")) {
        tp.external = true;
        return tp;
    }
    auto colon = s.indexOf(':');
    if (colon > 0 && !s.canFind("://")) {
        auto tool = s[0 .. colon].strip();
        auto rest = s[colon + 1 .. $];
        if (rest.startsWith("//") || rest.startsWith("/") || rest.startsWith("\\")) {
            tp.external = true;
            return tp;
        }
        if (isToolName(tool)) {
            tp.tool = tool;
            tp.segments = splitTopic(rest.strip());
            return tp;
        }
    }
    tp.segments = splitTopic(s);
    return tp;
}

/// Expand a slash path in one argument. Leave `tool:path` as a single token.
string[] normalizeTopicArgs(string[] tokens) {
    string[] out_;
    foreach (t; tokens) {
        if (t.indexOf(':') > 0 && !t.canFind("://") && isToolName(t[0 .. t.indexOf(':')])) {
            out_ ~= t;
            continue;
        }
        if (t.canFind('/') && !t.canFind(' ') && !t.canFind('\\')) {
            foreach (part; t.split('/')) {
                if (part.length)
                    out_ ~= part;
            }
        } else {
            out_ ~= t;
        }
    }
    return out_;
}

bool isToolName(string s) {
    if (!s.length)
        return false;
    if (!isIdentStart(s[0]))
        return false;
    foreach (c; s[1 .. $]) {
        if (!isIdentChar(c))
            return false;
    }
    return true;
}

/// Absolute path first, then a path relative to the current topic.
string[] resolveTopicSegments(Command cmd, string[] here, string[] target) {
    if (!target.length)
        return [];
    if (cmd.findSection(target) !is null)
        return target;
    auto rel = here ~ target;
    if (cmd.findSection(rel) !is null)
        return rel;
    return null;
}

private string[] splitTopic(string s) {
    if (!s.length)
        return [];
    if (s.canFind('/')) {
        return s.split('/').filter!(a => a.length > 0).array;
    }
    if (s.canFind(' ') || s.canFind('\t')) {
        return s.split().filter!(a => a.length > 0).array;
    }
    return [s];
}

private bool isIdentStart(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

private bool isIdentChar(char c) {
    return isIdentStart(c) || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.';
}

unittest {
    auto slash = parseTopicTarget("git/commit/options");
    assert(slash.tool.length == 0);
    assert(!slash.external);
    assert(slash.segments == ["git", "commit", "options"]);

    auto spaced = parseTopicTarget("git commit options");
    assert(spaced.segments == ["git", "commit", "options"]);

    auto cross = parseTopicTarget("git:commit/options");
    assert(cross.tool == "git");
    assert(cross.segments == ["commit", "options"]);
    assert(cross.display() == "git:commit/options");

    auto crossSpace = parseTopicTarget("git:commit options");
    assert(crossSpace.tool == "git");
    assert(crossSpace.segments == ["commit", "options"]);

    auto url = parseTopicTarget("https://example.com/docs");
    assert(url.external);
    assert(url.tool.length == 0);

    assert(normalizeTopicArgs(["commit/options"]) == ["commit", "options"]);
    assert(normalizeTopicArgs(["commit", "options"]) == ["commit", "options"]);
    assert(normalizeTopicArgs(["git:commit/options"]) == ["git:commit/options"]);
}

unittest {
    auto cmd = new Command();
    cmd.name = "git";
    auto commit = new Section();
    commit.name = "commit";
    auto options = new Section();
    options.name = "options";
    commit.subsections ~= options;
    cmd.sections ~= commit;

    assert(resolveTopicSegments(cmd, [], ["commit", "options"]) == ["commit", "options"]);
    assert(resolveTopicSegments(cmd, ["commit"], ["options"]) == ["commit", "options"]);
    assert(resolveTopicSegments(cmd, ["commit"], ["missing"]) is null);
}
