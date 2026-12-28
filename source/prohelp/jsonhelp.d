module prohelp.jsonhelp;

import std.algorithm : canFind, count;
import std.array;
import std.string;
import prohelp.parser;

/**
 * JSON help (CH-23). Field names are part of the interface. Child entries are
 * under `topics`; `sections` is a deprecated copy of the same tree.
 * CH-25 option levels, operands, and children are not emitted yet
 * (provisional). Options are name plus summary only.
 */
string renderHelpJson(Command cmd, string[] path, string localeCode) {
    string summary = cmd.summary;
    string description = cmd.description;
    if (localeCode.length) {
        if (auto loc = localeCode in cmd.locales) {
            if (loc.summary.length)
                summary = loc.summary;
            if (loc.description.length)
                description = loc.description;
        }
    }
    Section[] sections = cmd.sections;
    if (path.length) {
        auto target = cmd.findSection(path);
        if (target !is null)
            sections = [target];
    }
    auto buf = appender!string();
    buf.put("{");
    putField(buf, "name", cmd.name.length ? cmd.name : "", true);
    putField(buf, "title", cmd.title.length ? cmd.title : cmd.name, false);
    if (cmd.appVersion.length)
        putField(buf, "version", cmd.appVersion, false);
    putField(buf, "bare", cmd.effectiveBareMode(), false);
    if (cmd.copyright.length)
        putField(buf, "copyright", cmd.copyright, false);
    if (cmd.license.length)
        putField(buf, "license", cmd.license, false);
    putField(buf, "summary", summary, false);
    putField(buf, "description", description, false);
    putField(buf, "homepage", cmd.homepage, false);
    putField(buf, "docs", cmd.docsUrl, false);
    putField(buf, "issues", cmd.issuesUrl, false);
    putField(buf, "locale", localeCode.length ? localeCode : "en", false);
    if (cmd.iconPath.length || cmd.iconFromExe.length || cmd.iconGlyph.length) {
        buf.put(",\"icon\":{");
        bool firstIcon = true;
        if (cmd.iconPath.length) {
            putField(buf, "path", cmd.iconPath, firstIcon);
            firstIcon = false;
        }
        if (cmd.iconFromExe.length) {
            putField(buf, "from_exe", cmd.iconFromExe, firstIcon);
            firstIcon = false;
            buf.put(",\"resource_index\":");
            import std.conv : to;
            buf.put(cmd.iconResourceIndex.to!string);
        }
        if (cmd.iconGlyph.length) {
            putField(buf, "glyph", cmd.iconGlyph, firstIcon);
            firstIcon = false;
        }
        buf.put("}");
    }
    // `topics` is the field name. `sections` repeats the same tree with the old
    // field name for consumers written before 0.7.0; it is deprecated.
    buf.put(",\"topics\":");
    putSections(buf, sections, "topics");
    buf.put(",\"sections\":");
    putSections(buf, sections, "sections");
    buf.put("}");
    return buf.data;
}

private void putSections(ref Appender!string buf, Section[] sections, string childKey) {
    buf.put("[");
    bool first = true;
    foreach (sec; sections) {
        if (!first)
            buf.put(",");
        first = false;
        buf.put("{");
        putField(buf, "name", sec.name, true);
        putField(buf, "summary", sec.summary, false);
        if (sec.listsCommands)
            putField(buf, "kind", "commands", false);
        putField(buf, "body", sec.content, false);
        buf.put(",\"options\":");
        putOptions(buf, sec.options);
        buf.put(",\"");
        buf.put(childKey);
        buf.put("\":");
        putSections(buf, sec.subsections, childKey);
        buf.put("}");
    }
    buf.put("]");
}

private void putOptions(ref Appender!string buf, Option[] options) {
    buf.put("[");
    bool first = true;
    foreach (opt; options) {
        if (!first)
            buf.put(",");
        first = false;
        buf.put("{");
        putField(buf, "name", opt.flags.length ? opt.flags[0] : "", true);
        putField(buf, "summary", opt.description, false);
        buf.put("}");
    }
    buf.put("]");
}

private void putField(ref Appender!string buf, string key, string value, bool first) {
    if (!first)
        buf.put(",");
    buf.put("\"");
    buf.put(key);
    buf.put("\":");
    putString(buf, value);
}

private void putString(ref Appender!string buf, string value) {
    buf.put("\"");
    foreach (char c; value) {
        if (c == '\\' || c == '"') {
            buf.put("\\");
            buf.put(c);
        } else if (c == '\n') {
            buf.put("\\n");
        } else if (c == '\r') {
            buf.put("\\r");
        } else if (c == '\t') {
            buf.put("\\t");
        } else if (c < 0x20) {
            buf.put(" ");
        } else {
            buf.put(c);
        }
    }
    buf.put("\"");
}

unittest {
    auto cmd = new Command();
    cmd.name = "git";
    cmd.title = "Git";
    cmd.summary = "source control";
    cmd.description = "line \"one\"";
    cmd.homepage = "https://example.test";
    cmd.docsUrl = "https://example.test/docs";
    cmd.issuesUrl = "https://example.test/issues";
    auto sec = new Section();
    sec.name = "commit";
    sec.summary = "record changes";
    sec.content = "body";
    cmd.sections ~= sec;
    auto json = renderHelpJson(cmd, [], "en");
    assert(json.canFind("\"name\":\"git\""));
    assert(json.canFind("\"title\":\"Git\""));
    assert(json.canFind("\"docs\":\"https://example.test/docs\""));
    assert(json.canFind("line \\\"one\\\""));
    assert(json.canFind("\"name\":\"commit\""));
    assert(json.canFind("\"topics\":[{\"name\":\"commit\""));
    assert(json.canFind("\"sections\":[{\"name\":\"commit\""));
    auto sub = new Section();
    sub.name = "amend";
    sec.subsections ~= sub;
    json = renderHelpJson(cmd, [], "en");
    // Each tree uses one field name all the way down.
    assert(json.canFind("\"topics\":[{\"name\":\"amend\""));
    assert(json.canFind("\"sections\":[{\"name\":\"amend\""));
    assert(json.count("\"name\":\"amend\"") == 2);
    auto one = renderHelpJson(cmd, ["commit"], "de");
    assert(one.canFind("\"locale\":\"de\""));
    assert(one.canFind("\"name\":\"commit\""));
    assert(!one.canFind("\"icon\":"));
    cmd.iconFromExe = "Vibrato.exe";
    cmd.iconResourceIndex = 0;
    auto withExeIcon = renderHelpJson(cmd, [], "en");
    assert(withExeIcon.canFind("\"icon\":{\"from_exe\":\"Vibrato.exe\",\"resource_index\":0}"), withExeIcon);
    cmd.iconFromExe = "";
    cmd.iconPath = "assets/icon/app.svg";
    auto withPathIcon = renderHelpJson(cmd, [], "en");
    assert(withPathIcon.canFind("\"icon\":{\"path\":\"assets/icon/app.svg\"}"), withPathIcon);
}
