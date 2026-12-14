module prohelp.schemanode;

/**
 * Format-neutral node tree for help schemas.
 *
 * `help.kdl` (KDL 2, preferred) and `help.sdl` (SDL, deprecated) both parse
 * into `SchemaNode`s, and the help model in `prohelp.parser` reads only this
 * tree. The same tree is what `prohelp migrate` writes back out as KDL.
 */

import std.algorithm : canFind, endsWith, startsWith;
import std.array : appender, Appender, replicate, split;
import std.conv : to;
import std.format : format;
import std.string : toLower;
import std.utf : decode;

/// Which node syntax a schema file is written in.
enum SchemaSyntax {
    sdl,
    kdl,
}

/// The node syntax a schema label or path names. `.kdl` is KDL; everything
/// else that reaches the node parser is SDL.
SchemaSyntax schemaSyntaxFor(string label) {
    return label.toLower().endsWith(".kdl") ? SchemaSyntax.kdl : SchemaSyntax.sdl;
}

/// Name of the node that holds a topic in each syntax. SDL keeps the original
/// name `section` so existing files load unchanged.
string topicNodeName(SchemaSyntax syntax) {
    return syntax == SchemaSyntax.kdl ? "topic" : "section";
}

enum SchemaValueKind {
    null_,
    bool_,
    int_,
    float_,
    string_,
}

/// One argument or property value.
struct SchemaValue {
    SchemaValueKind kind;
    string text;      /// string payload, or the decimal spelling of a number
    bool flag;        /// bool payload

    static SchemaValue str(string s) {
        SchemaValue v;
        v.kind = SchemaValueKind.string_;
        v.text = s;
        return v;
    }

    static SchemaValue boolean(bool b) {
        SchemaValue v;
        v.kind = SchemaValueKind.bool_;
        v.flag = b;
        return v;
    }

    static SchemaValue number(string spelling, bool isFloat) {
        SchemaValue v;
        v.kind = isFloat ? SchemaValueKind.float_ : SchemaValueKind.int_;
        v.text = spelling;
        return v;
    }

    static SchemaValue nil() {
        return SchemaValue.init;
    }

    bool isString() const { return kind == SchemaValueKind.string_; }
    bool isBool() const { return kind == SchemaValueKind.bool_; }
}

struct SchemaProp {
    string name;
    SchemaValue value;
}

/// A node: name, positional values, named properties, child nodes.
final class SchemaNode {
    string name;
    SchemaValue[] values;
    SchemaProp[] props;
    SchemaNode[] children;
    /// 1-based source line when the parser reports one, else 0.
    size_t line;

    this(string name) {
        this.name = name;
    }

    /// String value at `i`, or "" when absent or not a string.
    string str(size_t i = 0) const {
        if (i < values.length && values[i].isString)
            return values[i].text;
        return "";
    }

    /// True when value `i` exists and is a string.
    bool hasStr(size_t i = 0) const {
        return i < values.length && values[i].isString;
    }

    /// Bool value at `i`; `fallback` when absent. The strings "true"/"false"
    /// are accepted too, so a quoted flag still reads as written.
    bool boolean(size_t i = 0, bool fallback = false) const {
        if (i >= values.length) return fallback;
        auto v = values[i];
        if (v.isBool) return v.flag;
        if (v.isString) {
            auto t = v.text.toLower();
            if (t == "true") return true;
            if (t == "false") return false;
        }
        return fallback;
    }

    /// Deep copy with every node named `from` renamed to `to`.
    SchemaNode renamed(string from, string to) const {
        auto n = new SchemaNode(name == from ? to : name);
        n.values = values.dup;
        n.props = props.dup;
        n.line = line;
        foreach (c; children)
            n.children ~= c.renamed(from, to);
        return n;
    }
}

/// Structural equality (names, values, properties, children; not lines).
bool sameTree(const SchemaNode a, const SchemaNode b) {
    if (a.name != b.name) return false;
    if (a.values != b.values) return false;
    if (a.props != b.props) return false;
    if (a.children.length != b.children.length) return false;
    foreach (i; 0 .. a.children.length)
        if (!sameTree(a.children[i], b.children[i])) return false;
    return true;
}

bool sameTrees(const SchemaNode[] a, const SchemaNode[] b) {
    if (a.length != b.length) return false;
    foreach (i; 0 .. a.length)
        if (!sameTree(a[i], b[i])) return false;
    return true;
}

/// First difference between two trees, as a path and a message ("" when equal).
string firstDifference(const SchemaNode[] a, const SchemaNode[] b, string where = "") {
    if (a.length != b.length)
        return format("%s: %s nodes versus %s", where.length ? where : "document", a.length, b.length);
    foreach (i; 0 .. a.length) {
        auto here = (where.length ? where ~ " / " : "") ~ a[i].name
            ~ (a[i].hasStr ? " \"" ~ a[i].str ~ "\"" : "");
        if (a[i].name != b[i].name)
            return here ~ ": node renamed to " ~ b[i].name;
        if (a[i].values != b[i].values)
            return here ~ ": values differ";
        if (a[i].props != b[i].props)
            return here ~ ": properties differ";
        auto d = firstDifference(a[i].children, b[i].children, here);
        if (d.length) return d;
    }
    return "";
}

// ---------------------------------------------------------------------------
// Readers

/// Parse SDL text into top-level nodes (via sdlang-d).
SchemaNode[] parseSdlNodes(string content, string label) {
    import sdlang : parseSource, Tag, Value;

    SchemaValue conv(Value v, string where) {
        if (auto p = v.peek!string) return SchemaValue.str(*p);
        if (auto p = v.peek!bool) return SchemaValue.boolean(*p);
        if (auto p = v.peek!int) return SchemaValue.number((*p).to!string, false);
        if (auto p = v.peek!long) return SchemaValue.number((*p).to!string, false);
        if (auto p = v.peek!float) return SchemaValue.number((*p).to!string, true);
        if (auto p = v.peek!double) return SchemaValue.number((*p).to!string, true);
        if (auto p = v.peek!real) return SchemaValue.number((*p).to!string, true);
        if (auto p = v.peek!dchar) return SchemaValue.str((*p).to!string);
        if (v.peek!(typeof(null)) !is null) return SchemaValue.nil();
        throw new Exception("prohelp schema error in '" ~ label ~ "': " ~ where
            ~ " uses an SDL value type (date, duration, or binary) that help schemas do not support");
    }

    SchemaNode walk(Tag t) {
        auto n = new SchemaNode(t.name);
        n.line = t.location.line + 1;
        foreach (v; t.values)
            n.values ~= conv(v, "'" ~ t.name ~ "'");
        foreach (a; t.attributes)
            n.props ~= SchemaProp(a.name, conv(a.value, "'" ~ t.name ~ "' attribute '" ~ a.name ~ "'"));
        foreach (c; t.tags)
            n.children ~= walk(c);
        return n;
    }

    Tag root;
    try {
        root = parseSource(content, label);
    } catch (Exception e) {
        throw new Exception("prohelp schema parse error in '" ~ label ~ "': " ~ e.msg);
    }
    SchemaNode[] result;
    foreach (t; root.tags)
        result ~= walk(t);
    return result;
}

/// Parse KDL text (KDL 2; KDL 1 is accepted as a fallback) into top-level nodes.
SchemaNode[] parseKdlNodes(string content, string label) {
    import kdl : parseKdl, KdlDocument, KdlNode, KdlValue, KdlValueKind;

    SchemaValue conv(const KdlValue v) {
        final switch (v.kind) {
            case KdlValueKind.null_: return SchemaValue.nil();
            case KdlValueKind.bool_: return SchemaValue.boolean(v.asBool);
            case KdlValueKind.int_:
                return SchemaValue.number(v.spelling.length ? v.spelling : v.asInt.to!string, false);
            case KdlValueKind.float_:
                return SchemaValue.number(v.spelling.length ? v.spelling : v.asFloat.to!string, true);
            case KdlValueKind.string_: return SchemaValue.str(v.asString);
        }
    }

    SchemaNode walk(const KdlNode k) {
        auto n = new SchemaNode(k.name);
        foreach (v; k.arguments)
            n.values ~= conv(v);
        foreach (p; k.properties)
            n.props ~= SchemaProp(p.name, conv(p.value));
        foreach (c; k.children)
            n.children ~= walk(c);
        return n;
    }

    KdlDocument doc;
    try {
        doc = parseKdl(content);
    } catch (Exception e) {
        throw new Exception("prohelp schema parse error in '" ~ label ~ "': " ~ e.msg);
    }
    SchemaNode[] result;
    foreach (k; doc.nodes)
        result ~= walk(k);
    return result;
}

/// Parse a schema in whichever syntax `label` names.
SchemaNode[] parseSchemaNodes(string content, string label) {
    return schemaSyntaxFor(label) == SchemaSyntax.kdl
        ? parseKdlNodes(content, label)
        : parseSdlNodes(content, label);
}

// ---------------------------------------------------------------------------
// KDL writer

/// Code points KDL 2 does not allow literally in a document.
private bool needsUnicodeEscape(dchar c) {
    if (c < 0x20 || c == 0x7F) return true;
    if (c >= 0x200E && c <= 0x200F) return true;
    if (c >= 0x202A && c <= 0x202E) return true;
    if (c >= 0x2066 && c <= 0x2069) return true;
    if (c == 0xFEFF) return true;
    return false;
}

private bool isBareIdentifier(string s) {
    import std.ascii : isDigit;
    if (!s.length) return false;
    static immutable reserved = ["true", "false", "null", "inf", "-inf", "nan"];
    foreach (r; reserved)
        if (s == r) return false;
    if (isDigit(s[0])) return false;
    if ((s[0] == '-' || s[0] == '+' || s[0] == '.') && s.length > 1 && isDigit(s[1])) return false;
    if ((s[0] == '-' || s[0] == '+') && s.length > 2 && s[1] == '.' && isDigit(s[2])) return false;
    foreach (dchar c; s) {
        if (c <= 0x20 || c == 0x7F) return false;
        if ("\\/(){}[];=\"#".canFind(c)) return false;
        if (needsUnicodeEscape(c)) return false;
    }
    return true;
}

private void putEscaped(ref Appender!string sb, string s, bool multiline) {
    size_t i = 0;
    while (i < s.length) {
        size_t start = i;
        dchar c = decode(s, i);
        switch (c) {
            case '\\': sb.put("\\\\"); break;
            case '"':
                // In a multi-line string only a run of three quotes has to be broken up.
                if (multiline && !s[i .. $].startsWith("\"\""))
                    sb.put('"');
                else
                    sb.put("\\\"");
                break;
            case '\n': sb.put("\\n"); break;
            case '\r': sb.put("\\r"); break;
            case '\t': sb.put("\\t"); break;
            case '\b': sb.put("\\b"); break;
            case '\f': sb.put("\\f"); break;
            default:
                if (needsUnicodeEscape(c))
                    sb.put(format("\\u{%x}", cast(uint) c));
                else
                    sb.put(s[start .. i]);
        }
    }
}

/// A KDL quoted string for `s` on one line.
string kdlQuote(string s) {
    auto sb = appender!string();
    sb.put('"');
    putEscaped(sb, s, false);
    sb.put('"');
    return sb.data;
}

/// A KDL 2 multi-line string whose lines sit at `indent`. Returns null when
/// `s` cannot be written that way (no newline, or a carriage return).
private string kdlMultiline(string s, string indent) {
    if (!s.canFind('\n') || s.canFind('\r')) return null;
    auto sb = appender!string();
    sb.put("\"\"\"\n");
    foreach (line; s.split('\n')) {
        if (line.length) {
            sb.put(indent);
            putEscaped(sb, line, true);
        }
        sb.put('\n');
    }
    sb.put(indent);
    sb.put("\"\"\"");
    return sb.data;
}

private bool multilineRoundTrips(string literal, string expected) {
    try {
        auto nodes = parseKdlNodes("x " ~ literal ~ "\n", "check.kdl");
        return nodes.length == 1 && nodes[0].values.length == 1
            && nodes[0].values[0].isString && nodes[0].values[0].text == expected;
    } catch (Exception) {
        return false;
    }
}

private string kdlValue(const SchemaValue v, string indent) {
    final switch (v.kind) {
        case SchemaValueKind.null_: return "#null";
        case SchemaValueKind.bool_: return v.flag ? "#true" : "#false";
        case SchemaValueKind.int_: return v.text;
        case SchemaValueKind.float_:
            string t = v.text;
            auto low = t.toLower();
            if (low == "nan") return "#nan";
            if (low == "inf" || low == "infinity") return "#inf";
            if (low == "-inf" || low == "-infinity") return "#-inf";
            if (!t.canFind('.') && !low.canFind('e')) t ~= ".0";
            return t;
        case SchemaValueKind.string_:
            if (v.text.canFind('\n')) {
                auto ml = kdlMultiline(v.text, indent);
                if (ml !is null && multilineRoundTrips(ml, v.text))
                    return ml;
            }
            return kdlQuote(v.text);
    }
}

private string kdlName(string s) {
    return isBareIdentifier(s) ? s : kdlQuote(s);
}

private void writeNode(ref Appender!string sb, const SchemaNode n, int depth, string unit) {
    auto pad = replicate(unit, depth);
    auto inner = replicate(unit, depth + 1);
    sb.put(pad);
    sb.put(kdlName(n.name));
    foreach (v; n.values) {
        sb.put(' ');
        sb.put(kdlValue(v, inner));
    }
    foreach (p; n.props) {
        sb.put(' ');
        sb.put(kdlName(p.name));
        sb.put('=');
        sb.put(kdlValue(p.value, inner));
    }
    if (n.children.length) {
        sb.put(" {\n");
        foreach (c; n.children)
            writeNode(sb, c, depth + 1, unit);
        sb.put(pad);
        sb.put('}');
    }
    sb.put('\n');
}

/// Write nodes as a KDL 2 document. Strings with line breaks become
/// multi-line strings when that reads back identically.
string writeKdl(const SchemaNode[] nodes, string unit = "    ") {
    auto sb = appender!string();
    foreach (n; nodes)
        writeNode(sb, n, 0, unit);
    return sb.data;
}

// ---------------------------------------------------------------------------
// SDL to KDL

/// Result of converting an SDL help schema to KDL.
struct MigrationResult {
    string kdl;
    /// Lines in the SDL source that hold a comment. Comments are not carried over.
    size_t commentLines;
}

/// Count SDL lines that carry a comment (`//`, `#`, `--`, `/* */`) outside strings.
size_t countSdlCommentLines(string sdl) {
    enum char backtick = '\x60';
    size_t count;
    bool inBlock;
    bool inBacktick;
    foreach (line; sdl.split('\n')) {
        bool hasComment = inBlock;
        bool inStr;
        for (size_t i = 0; i < line.length; i++) {
            char c = line[i];
            if (inBlock) {
                if (c == '*' && i + 1 < line.length && line[i + 1] == '/') { inBlock = false; i++; }
                continue;
            }
            if (inBacktick) {
                if (c == backtick) inBacktick = false;
                continue;
            }
            if (inStr) {
                if (c == '\\') { i++; continue; }
                if (c == '"') inStr = false;
                continue;
            }
            if (c == '"') { inStr = true; continue; }
            if (c == backtick) { inBacktick = true; continue; }
            if (c == '#') { hasComment = true; break; }
            if (c == '/' && i + 1 < line.length && line[i + 1] == '/') { hasComment = true; break; }
            if (c == '-' && i + 1 < line.length && line[i + 1] == '-') { hasComment = true; break; }
            if (c == '/' && i + 1 < line.length && line[i + 1] == '*') { hasComment = true; inBlock = true; i++; }
        }
        if (hasComment) count++;
    }
    return count;
}

/**
 * Convert an SDL help schema to KDL: the same tree, with `section` renamed to
 * `topic`. Throws when the written KDL does not read back as that tree.
 */
MigrationResult migrateSdlToKdl(string sdl, string label = "help.sdl") {
    auto src = parseSdlNodes(sdl, label);
    SchemaNode[] renamed;
    foreach (n; src)
        renamed ~= n.renamed(topicNodeName(SchemaSyntax.sdl), topicNodeName(SchemaSyntax.kdl));
    MigrationResult r;
    r.kdl = writeKdl(renamed);
    auto back = parseKdlNodes(r.kdl, "migrated.kdl");
    auto diff = firstDifference(renamed, back);
    if (diff.length)
        throw new Exception("prohelp migrate: the KDL output does not read back the same (" ~ diff ~ ")");
    r.commentLines = countSdlCommentLines(sdl);
    return r;
}

unittest {
    // Quoting, escapes, and the words KDL 2 spells with #.
    assert(kdlQuote("a \"b\" \\ c\td") == "\"a \\\"b\\\" \\\\ c\\td\"");
    assert(kdlQuote("\u200E") == "\"\\u{200e}\"");
    assert(isBareIdentifier("depends-on"));
    assert(!isBareIdentifier("true"));
    assert(!isBareIdentifier("1st"));
    assert(!isBareIdentifier("has space"));
}

unittest {
    auto sdl = q"SDL
// leading comment
command "demo" {
    summary "Demo \"tool\""
    section "commands" {
        summary "What it does"
        section "list" {
            summary "List things"
            inline true
            depends-on "a" "b"
            content "line one\n\n  indented two\nend"
            content-ref "body.adoc" format="asciidoc"
        }
    }
    count 3
    ratio 1.5
}
SDL";
    auto r = migrateSdlToKdl(sdl);
    assert(r.commentLines == 1, r.commentLines.to!string);
    assert(r.kdl.canFind("topic \"commands\""), r.kdl);
    assert(!r.kdl.canFind("section"), r.kdl);
    assert(r.kdl.canFind("inline #true"), r.kdl);
    assert(r.kdl.canFind("\"\"\""), r.kdl);
    assert(r.kdl.canFind("format=\"asciidoc\""), r.kdl);
    auto back = parseKdlNodes(r.kdl, "x.kdl");
    assert(back[0].children[1].children[1].children[3].str
        == "line one\n\n  indented two\nend", r.kdl);
    assert(back[0].children[2].values[0].kind == SchemaValueKind.int_);
    assert(back[0].children[3].values[0].kind == SchemaValueKind.float_);
}

unittest {
    // Text that cannot be a multi-line string falls back to one escaped line.
    auto n = new SchemaNode("content");
    n.values ~= SchemaValue.str("a\r\nb");
    n.values ~= SchemaValue.str("trailing\n");
    n.values ~= SchemaValue.str("q\"\"\"q\nx");
    n.values ~= SchemaValue.str("  \n  ");
    n.values ~= SchemaValue.str("\n");
    auto text = writeKdl([n]);
    auto back = parseKdlNodes(text, "x.kdl");
    assert(sameTree(n, back[0]), text);
}

unittest {
    // KDL 1 spellings still read (fallback), and SDL reads into the same tree.
    auto v1 = parseKdlNodes("command \"t\" {\n    inline true\n}\n", "x.kdl");
    assert(v1[0].children[0].boolean(0));
    auto sdl = parseSdlNodes("command \"t\" {\n    inline true\n}\n", "x.sdl");
    assert(sameTrees(v1, sdl));
}
