module prohelp.docmodel;

import prohelp.content;

import std.algorithm : canFind;
import std.array;
import std.string;

/**
 * Structured body for one help topic.
 *
 * The plain-text converters (`markdownToPlain`, `asciidocToPlain`,
 * `centrmarkToPlain`) stay the text-mode path. This model is parsed from
 * the same Markdown, AsciiDoc, or CentrMark source and kept alongside it.
 */

enum BlockKind {
    heading,
    paragraph,
    list,
    code
}

enum ListOrder {
    unordered,
    ordered
}

enum SpanKind {
    text,
    code,
    emphasis,
    link
}

struct InlineSpan {
    SpanKind kind;
    string text;
    /// Topic path (`git/commit/options`) or cross-tool target (`tool:path`).
    string target;
}

struct DocBlock {
    BlockKind kind;
    int headingLevel;
    ListOrder listOrder;
    InlineSpan[] spans;
    InlineSpan[][] items;
    string code;
    string codeInfo;
}

struct DocModel {
    DocBlock[] blocks;
}

DocModel parseDocModel(string raw, ContentFormat fmt) {
    DocModel doc;
    if (!raw.length)
        return doc;
    auto lines = normalizeNewlines(raw).splitLines();
    if (fmt == ContentFormat.centrmark)
        lines = skipCentrFrontmatter(lines);
    doc.blocks = parseLines(lines, fmt);
    return doc;
}

private string normalizeNewlines(string input) {
    return input.replace("\r\n", "\n").replace("\r", "\n");
}

private string[] skipCentrFrontmatter(string[] lines) {
    if (!lines.length || lines[0].strip() != "---")
        return lines;
    size_t i = 1;
    while (i < lines.length && lines[i].strip() != "---")
        i++;
    if (i < lines.length)
        i++;
    return lines[i .. $];
}

private bool structured(ContentFormat fmt) {
    return fmt == ContentFormat.markdown
        || fmt == ContentFormat.asciidoc
        || fmt == ContentFormat.centrmark;
}

private DocBlock[] parseLines(string[] lines, ContentFormat fmt) {
    DocBlock[] blocks;
    InlineSpan[] para;
    size_t i = 0;

    void flushPara() {
        if (!para.length)
            return;
        DocBlock b;
        b.kind = BlockKind.paragraph;
        b.spans = para;
        blocks ~= b;
        para = [];
    }

    while (i < lines.length) {
        auto rawLine = lines[i];
        auto trimmed = rawLine.strip();

        if (fmt == ContentFormat.asciidoc && isAsciidocAttribute(trimmed)) {
            i++;
            continue;
        }
        if (fmt == ContentFormat.asciidoc && trimmed.startsWith("[source")) {
            i++;
            continue;
        }
        if (fmt == ContentFormat.asciidoc && (trimmed == "====" || trimmed == "****")) {
            i++;
            continue;
        }

        if (structured(fmt) && trimmed.startsWith("```")) {
            flushPara();
            DocBlock b;
            b.kind = BlockKind.code;
            b.codeInfo = trimmed.length > 3 ? trimmed[3 .. $].strip() : "";
            i++;
            auto code = appender!string();
            while (i < lines.length && !lines[i].strip().startsWith("```")) {
                if (code.data.length)
                    code.put('\n');
                code.put(lines[i]);
                i++;
            }
            if (i < lines.length)
                i++;
            b.code = code.data;
            blocks ~= b;
            continue;
        }

        if (fmt == ContentFormat.asciidoc && trimmed == "----") {
            flushPara();
            i++;
            auto code = appender!string();
            while (i < lines.length && lines[i].strip() != "----") {
                if (code.data.length)
                    code.put('\n');
                code.put(lines[i]);
                i++;
            }
            if (i < lines.length)
                i++;
            DocBlock b;
            b.kind = BlockKind.code;
            b.code = code.data;
            blocks ~= b;
            continue;
        }

        if (fmt == ContentFormat.centrmark && trimmed == "((") {
            flushPara();
            i++;
            string[] inner;
            while (i < lines.length && lines[i].strip() != "))") {
                inner ~= lines[i];
                i++;
            }
            if (i < lines.length)
                i++;
            blocks ~= parseLines(inner, fmt);
            continue;
        }

        if (fmt == ContentFormat.centrmark && trimmed.startsWith(":::") && trimmed != ":::") {
            flushPara();
            DocBlock h;
            h.kind = BlockKind.heading;
            h.headingLevel = 3;
            h.spans = [InlineSpan(SpanKind.text, directiveName(trimmed))];
            blocks ~= h;
            i++;
            string[] inner;
            while (i < lines.length && !lines[i].strip().startsWith(":::")) {
                inner ~= lines[i];
                i++;
            }
            if (i < lines.length)
                i++;
            blocks ~= parseLines(inner, ContentFormat.markdown);
            continue;
        }

        int level;
        string title;
        if (structured(fmt) && matchDocHeading(rawLine, fmt, level, title)) {
            flushPara();
            DocBlock h;
            h.kind = BlockKind.heading;
            h.headingLevel = level;
            h.spans = parseInlines(title, fmt);
            blocks ~= h;
            i++;
            continue;
        }

        string itemText;
        ListOrder order;
        if (structured(fmt) && matchListItem(trimmed, fmt, order, itemText)) {
            flushPara();
            DocBlock list;
            list.kind = BlockKind.list;
            list.listOrder = order;
            while (i < lines.length && matchListItem(lines[i].strip(), fmt, order, itemText)) {
                if (order != list.listOrder && list.items.length)
                    break;
                list.listOrder = list.items.length ? list.listOrder : order;
                list.items ~= parseInlines(itemText, fmt);
                i++;
            }
            blocks ~= list;
            continue;
        }

        if (!trimmed.length) {
            flushPara();
            i++;
            continue;
        }

        auto spans = parseInlines(rawLine.stripRight(), fmt);
        if (para.length)
            pushSpan(para, InlineSpan(SpanKind.text, " "));
        foreach (sp; spans)
            pushSpan(para, sp);
        i++;
    }
    flushPara();
    return blocks;
}

private bool isAsciidocAttribute(string trimmed) {
    if (trimmed.length < 3 || trimmed[0] != ':')
        return false;
    auto second = trimmed[1 .. $].indexOf(':');
    return second > 0;
}

private string directiveName(string trimmed) {
    auto open = trimmed.length > 3 ? trimmed[3 .. $].strip() : "";
    if (!open.length)
        return "note";
    auto bracket = open.indexOf('[');
    if (bracket >= 0)
        open = open[0 .. bracket].strip();
    else {
        auto sp = open.indexOf(' ');
        if (sp >= 0)
            open = open[0 .. sp].strip();
    }
    return open.length ? open : "note";
}

private bool matchDocHeading(string line, ContentFormat fmt, out int level, out string title) {
    auto t = line.stripRight();
    if (fmt == ContentFormat.asciidoc) {
        if (!t.length || t[0] != '=')
            return false;
        level = 0;
        while (level < cast(int) t.length && t[level] == '=')
            level++;
        if (level == 0 || level > 6)
            return false;
        title = t[level .. $].strip();
        return title.length > 0;
    }
    if (!t.length || t[0] != '#')
        return false;
    level = 0;
    while (level < cast(int) t.length && t[level] == '#')
        level++;
    if (level == 0 || level > 6)
        return false;
    if (level < cast(int) t.length && t[level] != ' ' && t[level] != '\t')
        return false;
    title = t[level .. $].strip();
    while (title.length && title[$ - 1] == '#')
        title = title[0 .. $ - 1].strip();
    return title.length > 0;
}

private bool matchListItem(string trimmed, ContentFormat fmt, out ListOrder order, out string text) {
    if (trimmed.startsWith("- ") || trimmed.startsWith("* ")
            || (fmt != ContentFormat.asciidoc && trimmed.startsWith("+ "))) {
        order = ListOrder.unordered;
        text = trimmed[2 .. $];
        return true;
    }
    if (fmt == ContentFormat.asciidoc && trimmed.startsWith(". ")) {
        order = ListOrder.ordered;
        text = trimmed[2 .. $];
        return true;
    }
    size_t i = 0;
    if (!trimmed.length || trimmed[0] < '0' || trimmed[0] > '9')
        return false;
    while (i < trimmed.length && trimmed[i] >= '0' && trimmed[i] <= '9')
        i++;
    if (i >= trimmed.length || (trimmed[i] != '.' && trimmed[i] != ')'))
        return false;
    i++;
    if (i >= trimmed.length || trimmed[i] != ' ')
        return false;
    order = ListOrder.ordered;
    text = trimmed[i + 1 .. $];
    return true;
}

private void pushSpan(ref InlineSpan[] spans, InlineSpan sp) {
    if (sp.kind == SpanKind.text && sp.text.length == 0)
        return;
    if (sp.kind == SpanKind.text && spans.length && spans[$ - 1].kind == SpanKind.text) {
        spans[$ - 1].text ~= sp.text;
        return;
    }
    spans ~= sp;
}

InlineSpan[] parseInlines(string s, ContentFormat fmt) {
    if (fmt == ContentFormat.text || fmt == ContentFormat.sdl || !s.length)
        return s.length ? [InlineSpan(SpanKind.text, s)] : [];

    InlineSpan[] spans;
    size_t i = 0;
    size_t plain = 0;
    while (i < s.length) {
        InlineSpan sp;
        size_t next;
        if (matchAt(s, i, fmt, sp, next) && next > i) {
            if (plain < i)
                pushSpan(spans, InlineSpan(SpanKind.text, s[plain .. i]));
            pushSpan(spans, sp);
            i = next;
            plain = i;
        } else {
            i++;
        }
    }
    if (plain < s.length)
        pushSpan(spans, InlineSpan(SpanKind.text, s[plain .. $]));
    return spans;
}

private bool matchAt(string s, size_t i, ContentFormat fmt, out InlineSpan sp, out size_t next) {
    if (fmt == ContentFormat.centrmark && s[i] == '@') {
        size_t j = i + 1;
        if (j < s.length && isIdentStart(s[j])) {
            j++;
            while (j < s.length && isIdentChar(s[j]))
                j++;
            if (j < s.length && s[j] == '[') {
                auto rb = s[j + 1 .. $].indexOf(']');
                if (rb >= 0) {
                    size_t after = j + 1 + cast(size_t) rb + 1;
                    if (after < s.length && s[after] == '(') {
                        auto rp = s[after + 1 .. $].indexOf(')');
                        if (rp >= 0) {
                            sp = InlineSpan(SpanKind.text, s[after + 1 .. after + 1 + cast(size_t) rp]);
                            next = after + 1 + cast(size_t) rp + 1;
                            return true;
                        }
                    }
                    sp = InlineSpan(SpanKind.text, s[j + 1 .. j + 1 + cast(size_t) rb]);
                    next = after;
                    return true;
                }
            }
            if (j < s.length && s[j] == '(') {
                auto rp = s[j + 1 .. $].indexOf(')');
                if (rp >= 0) {
                    sp = InlineSpan(SpanKind.text, s[j + 1 .. j + 1 + cast(size_t) rp]);
                    next = j + 1 + cast(size_t) rp + 1;
                    return true;
                }
            }
            sp = InlineSpan(SpanKind.text, "");
            next = j;
            return true;
        }
    }

    if (fmt == ContentFormat.asciidoc && startsWithAt(s, i, "xref:")) {
        auto br = s[i + 5 .. $].indexOf('[');
        if (br > 0) {
            size_t labelAt = i + 5 + cast(size_t) br + 1;
            if (labelAt <= s.length) {
                auto rb = s[labelAt .. $].indexOf(']');
                if (rb >= 0) {
                    sp = InlineSpan(SpanKind.link,
                        s[labelAt .. labelAt + cast(size_t) rb],
                        s[i + 5 .. i + 5 + cast(size_t) br]);
                    next = labelAt + cast(size_t) rb + 1;
                    return true;
                }
            }
        }
    }
    if (fmt == ContentFormat.asciidoc && startsWithAt(s, i, "link:")) {
        auto br = s[i + 5 .. $].indexOf('[');
        if (br > 0) {
            size_t labelAt = i + 5 + cast(size_t) br + 1;
            auto rb = s[labelAt .. $].indexOf(']');
            if (rb >= 0) {
                sp = InlineSpan(SpanKind.link,
                    s[labelAt .. labelAt + cast(size_t) rb],
                    s[i + 5 .. i + 5 + cast(size_t) br]);
                next = labelAt + cast(size_t) rb + 1;
                return true;
            }
        }
    }
    if (fmt == ContentFormat.asciidoc && startsWithAt(s, i, "<<")) {
        auto close = s[i + 2 .. $].indexOf(">>");
        if (close > 0) {
            auto inner = s[i + 2 .. i + 2 + cast(size_t) close];
            auto comma = inner.indexOf(',');
            string target = comma >= 0 ? inner[0 .. comma] : inner;
            string label = comma >= 0 ? inner[comma + 1 .. $] : inner;
            sp = InlineSpan(SpanKind.link, label.strip(), target.strip());
            next = i + 2 + cast(size_t) close + 2;
            return true;
        }
    }

    if (s[i] == '[' && !(i > 0 && s[i - 1] == '!')
            && (fmt == ContentFormat.markdown || fmt == ContentFormat.centrmark)) {
        if (i + 1 < s.length && s[i + 1] == '[') {
            auto close = s[i + 2 .. $].indexOf("]]");
            if (close > 0) {
                auto inner = s[i + 2 .. i + 2 + cast(size_t) close];
                auto bar = inner.indexOf('|');
                string target = bar >= 0 ? inner[0 .. bar] : inner;
                string label = bar >= 0 ? inner[bar + 1 .. $] : inner;
                sp = InlineSpan(SpanKind.link, label, target);
                next = i + 2 + cast(size_t) close + 2;
                return true;
            }
        }
        auto rb = s[i + 1 .. $].indexOf(']');
        if (rb > 0) {
            size_t paren = i + 1 + cast(size_t) rb + 1;
            if (paren < s.length && s[paren] == '(') {
                auto rp = s[paren + 1 .. $].indexOf(')');
                if (rp >= 0) {
                    sp = InlineSpan(SpanKind.link,
                        s[i + 1 .. i + 1 + cast(size_t) rb],
                        s[paren + 1 .. paren + 1 + cast(size_t) rp]);
                    next = paren + 1 + cast(size_t) rp + 1;
                    return true;
                }
            }
        }
    }

    if (s[i] == '`') {
        if (fmt == ContentFormat.asciidoc && i + 2 < s.length && s[i + 1] == '+') {
            auto close = s[i + 2 .. $].indexOf("+`");
            if (close >= 0) {
                sp = InlineSpan(SpanKind.code, s[i + 2 .. i + 2 + cast(size_t) close]);
                next = i + 2 + cast(size_t) close + 2;
                return true;
            }
        }
        auto close = s[i + 1 .. $].indexOf('`');
        if (close > 0) {
            sp = InlineSpan(SpanKind.code, s[i + 1 .. i + 1 + cast(size_t) close]);
            next = i + 1 + cast(size_t) close + 1;
            return true;
        }
    }

    if ((s[i] == '*' || s[i] == '_') && i + 1 < s.length && s[i + 1] == s[i]) {
        string marker = s[i] == '*' ? "**" : "__";
        auto close = s[i + 2 .. $].indexOf(marker);
        if (close > 0) {
            sp = InlineSpan(SpanKind.emphasis, s[i + 2 .. i + 2 + cast(size_t) close]);
            next = i + 2 + cast(size_t) close + 2;
            return true;
        }
    }

    if (s[i] == '*' && (i + 1 >= s.length || s[i + 1] != '*')) {
        auto close = s[i + 1 .. $].indexOf('*');
        if (close > 0) {
            size_t end = i + 1 + cast(size_t) close;
            if (end + 1 >= s.length || s[end + 1] != '*') {
                auto inner = s[i + 1 .. end];
                if (inner.strip().length && !inner.canFind('\n')) {
                    sp = InlineSpan(SpanKind.emphasis, inner);
                    next = end + 1;
                    return true;
                }
            }
        }
    }
    return false;
}

private bool startsWithAt(string s, size_t i, string prefix) {
    return i + prefix.length <= s.length && s[i .. i + prefix.length] == prefix;
}

private bool isIdentStart(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

private bool isIdentChar(char c) {
    return isIdentStart(c) || (c >= '0' && c <= '9') || c == '-' || c == '_';
}

unittest {
    auto plain = markdownToPlain("See **care** and `code`.\n\n[flags](usage/flags)");
    assert(plain.canFind("care"));
    assert(!plain.canFind("**"));
    assert(plain.canFind("[flags](usage/flags)"));

    auto doc = parseDocModel("# Title\n\nHello **world** and `code`.\n\nSee [options](git/commit/options).\n\n- one\n- two\n\n1. first\n\n```\ngit status\n```\n",
        ContentFormat.markdown);
    assert(doc.blocks.length >= 5);
    assert(doc.blocks[0].kind == BlockKind.heading);
    assert(doc.blocks[0].spans[0].text == "Title");

    bool emph, code, link;
    string linkTarget;
    foreach (b; doc.blocks) {
        foreach (sp; b.spans) {
            if (sp.kind == SpanKind.emphasis && sp.text == "world")
                emph = true;
            if (sp.kind == SpanKind.code && sp.text == "code")
                code = true;
            if (sp.kind == SpanKind.link) {
                link = true;
                linkTarget = sp.target;
            }
        }
    }
    assert(emph && code && link);
    assert(linkTarget == "git/commit/options");

    bool unordered, ordered, fenced;
    foreach (b; doc.blocks) {
        if (b.kind == BlockKind.list && b.listOrder == ListOrder.unordered) {
            unordered = true;
            assert(b.items.length == 2);
            assert(b.items[0][0].text == "one");
        }
        if (b.kind == BlockKind.list && b.listOrder == ListOrder.ordered) {
            ordered = true;
            assert(b.items[0][0].text == "first");
        }
        if (b.kind == BlockKind.code) {
            fenced = true;
            assert(b.code.canFind("git status"));
        }
    }
    assert(unordered && ordered && fenced);
}

unittest {
    auto doc = parseDocModel("= Title\n\nA paragraph with *emphasis* and `+code+`.\n\nSee xref:git/commit/options[options].\n\n* one\n* two\n\n[source,d]\n----\nwriteln(\"hi\");\n----\n",
        ContentFormat.asciidoc);
    assert(doc.blocks[0].kind == BlockKind.heading);
    bool emph, code, link, list, fenced;
    foreach (b; doc.blocks) {
        foreach (sp; b.spans) {
            if (sp.kind == SpanKind.emphasis && sp.text == "emphasis")
                emph = true;
            if (sp.kind == SpanKind.code && sp.text == "code")
                code = true;
            if (sp.kind == SpanKind.link && sp.target == "git/commit/options" && sp.text == "options")
                link = true;
        }
        if (b.kind == BlockKind.list && b.items.length == 2)
            list = true;
        if (b.kind == BlockKind.code && b.code.canFind("writeln"))
            fenced = true;
    }
    assert(emph && code && link && list && fenced);

    auto cross = parseDocModel("Go <<git:commit/options,commit>> now.", ContentFormat.asciidoc);
    bool saw;
    foreach (b; cross.blocks)
        foreach (sp; b.spans)
            if (sp.kind == SpanKind.link && sp.target == "git:commit/options" && sp.text == "commit")
                saw = true;
    assert(saw);
}

unittest {
    auto doc = parseDocModel(`---
title "Demo"
---

# Hello

Status: @badge[color="success"](Stable). Ask @mention[openshell].

See [[git:commit/options|commit]].

::: warning [title="Note"]
Migrate soon.
:::

- one
- two
`, ContentFormat.centrmark);
    bool hello, stable, mention, link, warning, item;
    foreach (b; doc.blocks) {
        if (b.kind == BlockKind.heading) {
            foreach (sp; b.spans) {
                if (sp.text == "Hello")
                    hello = true;
                if (sp.text == "warning")
                    warning = true;
            }
        }
        foreach (sp; b.spans) {
            if (sp.kind == SpanKind.text && sp.text.canFind("Stable"))
                stable = true;
            if (sp.kind == SpanKind.text && sp.text.canFind("openshell"))
                mention = true;
            if (sp.kind == SpanKind.link && sp.target == "git:commit/options" && sp.text == "commit")
                link = true;
        }
        if (b.kind == BlockKind.list && b.items.length == 2)
            item = true;
    }
    assert(hello && stable && mention && link && warning && item);
}
