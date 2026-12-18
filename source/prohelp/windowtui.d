module prohelp.windowtui;

import prohelp.optsyntax : displayFlags;
import prohelp.console;
import prohelp.content;
import prohelp.crosstool;
import prohelp.docmodel;
import prohelp.parser;
import prohelp.renderer;
import prohelp.topicpath;
import prohelp.tuiinput;

import std.algorithm : canFind, max, min;
import std.array;
import std.conv : to;
import prohelp.termout;
import std.string;

/**
 * One topic window in the nested viewer.
 *
 * Enter follows the focused link and pushes a child. Esc and Backspace pop.
 * A link whose tool is not installed is marked missing and is not followed.
 */
struct BodyLink {
    string label;
    string summary;
    TopicPath target;
    bool missing;
    bool childSection;

    bool followable() const {
        if (missing || target.external)
            return false;
        return target.segments.length > 0 || target.tool.length > 0;
    }
}

struct HelpWindow {
    Command command;
    string tool;
    string[] path;
    string title;
    DocModel doc;
    Section section;
    BodyLink[] links;
    int scroll;
    int focus = -1;
    int bodyLines;
    bool missingTool;
}

struct RenderLine {
    string text;
    int linkIndex = -1;
}

class WindowSession {
    Command home;
    string localeCode;
    CrossToolHelp cross;
    HelpWindow[] stack;

    this(Command home, string localeCode, CrossToolHelp cross) {
        this.home = home;
        this.localeCode = localeCode;
        this.cross = cross is null ? new TableCrossToolHelp() : cross;
    }

    void openInitial(string[] path) {
        stack = [];
        if (path.length == 1) {
            auto tp = parseTopicTarget(path[0]);
            if (tp.tool.length) {
                openCross(tp, true);
                return;
            }
        }
        pushTopic(home, [], "", true);
        string[] acc;
        foreach (seg; path) {
            acc ~= seg;
            if (home.findSection(acc) is null)
                break;
            pushTopic(home, acc, "", true);
        }
    }

    bool followFocused() {
        if (!stack.length)
            return false;
        auto top = stack[$ - 1];
        if (top.focus < 0 || top.focus >= cast(int) top.links.length)
            return false;
        return openLink(top.links[top.focus], top);
    }

    /// False when the last window closed and the session should end.
    bool closeTop() {
        if (stack.length)
            stack.popBack();
        return stack.length > 0;
    }

    void moveFocus(int dir) {
        if (!stack.length || !stack[$ - 1].links.length)
            return;
        auto links = stack[$ - 1].links;
        int n = cast(int) links.length;
        int i = stack[$ - 1].focus;
        foreach (_; 0 .. n) {
            i += dir;
            if (i >= n)
                i = 0;
            if (i < 0)
                i = n - 1;
            if (links[i].followable) {
                stack[$ - 1].focus = i;
                return;
            }
        }
    }

    private bool openLink(BodyLink link, HelpWindow from) {
        if (!link.followable)
            return false;
        if (!link.target.tool.length) {
            auto cmd = from.command is null ? home : from.command;
            auto path = resolveTopicSegments(cmd, from.path, link.target.segments);
            if (path is null)
                return false;
            pushTopic(cmd, path, from.tool, false);
            return true;
        }
        return openCross(link.target, false);
    }

    private bool openCross(TopicPath tp, bool withAncestors) {
        if (!cross.installed(tp.tool)) {
            stack ~= missingWindow(tp);
            return true;
        }
        auto cmd = cross.load(tp.tool, tp.segments);
        if (cmd is null) {
            stack ~= missingWindow(tp);
            return true;
        }
        if (!tp.segments.length) {
            pushTopic(cmd, [], tp.tool, false);
            return true;
        }
        if (cmd.findSection(tp.segments) is null)
            return false;
        if (withAncestors) {
            pushTopic(cmd, [], tp.tool, false);
            string[] acc;
            foreach (seg; tp.segments) {
                acc ~= seg;
                if (cmd.findSection(acc) is null)
                    break;
                pushTopic(cmd, acc, tp.tool, false);
            }
            return true;
        }
        pushTopic(cmd, tp.segments, tp.tool, false);
        return true;
    }

    private void pushTopic(Command cmd, string[] path, string tool, bool inheritTool) {
        HelpWindow w;
        if (!path.length)
            w = windowForRoot(cmd, cross);
        else {
            auto sec = cmd.findSection(path);
            if (sec is null)
                return;
            w = windowForSection(cmd, sec, path, cross);
        }
        w.command = cmd;
        w.tool = tool;
        if (!w.tool.length && inheritTool && stack.length)
            w.tool = stack[$ - 1].tool;
        stack ~= w;
    }
}

HelpWindow missingWindow(TopicPath tp) {
    HelpWindow w;
    w.tool = tp.tool;
    w.path = tp.segments;
    w.title = tp.display();
    w.missingTool = true;
    w.doc = parseDocModel("missing", ContentFormat.text);
    w.focus = -1;
    return w;
}

HelpWindow windowForRoot(Command cmd, CrossToolHelp cross) {
    auto sec = new Section();
    sec.name = cmd.name;
    sec.summary = cmd.summary.length ? cmd.summary : cmd.name;
    sec.content = cmd.description;
    sec.subsections = cmd.sections;
    if (cmd.rootDoc.blocks.length)
        sec.bodyDoc = cmd.rootDoc;
    else if (cmd.description.length)
        sec.bodyDoc = parseDocModel(cmd.description, ContentFormat.text);
    return windowForSection(cmd, sec, [], cross);
}

HelpWindow windowForSection(Command cmd, Section sec, string[] path, CrossToolHelp cross) {
    HelpWindow w;
    w.command = cmd;
    w.section = sec;
    w.path = path;
    w.title = path.length ? cmd.name ~ " > " ~ path.join(" > ") : cmd.name;
    if (sec.bodyDoc.blocks.length)
        w.doc = sec.bodyDoc;
    else if (sec.content.length)
        w.doc = parseDocModel(sec.content, ContentFormat.text);
    w.links = collectLinks(w.doc, path, sec, cross);
    w.focus = firstFollowable(w.links);
    return w;
}

BodyLink[] collectLinks(DocModel doc, string[] path, Section sec, CrossToolHelp cross) {
    BodyLink[] links;
    foreach (sp; eachLinkSpan(doc)) {
        BodyLink link;
        link.label = sp.text;
        link.target = parseTopicTarget(sp.target);
        if (link.target.tool.length && (cross is null || !cross.installed(link.target.tool)))
            link.missing = true;
        links ~= link;
    }
    if (sec !is null) {
        foreach (sub; sec.subsections) {
            BodyLink link;
            link.label = sub.name;
            link.summary = sub.summary;
            link.childSection = true;
            link.target.segments = path ~ sub.name;
            links ~= link;
        }
    }
    return links;
}

int firstFollowable(const(BodyLink)[] links) {
    foreach (i, link; links) {
        if (link.followable)
            return cast(int) i;
    }
    return -1;
}

private InlineSpan[] eachLinkSpan(DocModel doc) {
    InlineSpan[] found;
    foreach (b; doc.blocks) {
        final switch (b.kind) {
            case BlockKind.heading:
            case BlockKind.paragraph:
                foreach (sp; b.spans)
                    if (sp.kind == SpanKind.link)
                        found ~= sp;
                break;
            case BlockKind.list:
                foreach (item; b.items)
                    foreach (sp; item)
                        if (sp.kind == SpanKind.link)
                            found ~= sp;
                break;
            case BlockKind.code:
                break;
        }
    }
    return found;
}

RenderLine[] layoutWindow(HelpWindow w, int innerWidth) {
    if (innerWidth < 8)
        innerWidth = 8;
    RenderLine[] lines;
    int linkCounter = 0;

    void addWrapped(string styled, int linkIndex) {
        foreach (ln; wrapText(styled, innerWidth))
            lines ~= RenderLine(ln, linkIndex);
    }

    if (w.missingTool) {
        addWrapped("missing", -1);
        return lines;
    }

    if (w.section !is null && w.section.summary.length) {
        addWrapped("<color=bold>" ~ w.section.summary ~ "</>", -1);
        lines ~= RenderLine("");
    }

    foreach (b; w.doc.blocks) {
        final switch (b.kind) {
            case BlockKind.heading:
                auto painted = paintSpans(b.spans, linkCounter, w.focus, w.links);
                addWrapped("<color=cyan><b>" ~ painted.text ~ "</>", painted.linkIndex);
                lines ~= RenderLine("");
                break;
            case BlockKind.paragraph:
                auto painted = paintSpans(b.spans, linkCounter, w.focus, w.links);
                addWrapped(painted.text, painted.linkIndex);
                lines ~= RenderLine("");
                break;
            case BlockKind.list:
                int n = 1;
                foreach (item; b.items) {
                    auto painted = paintSpans(item, linkCounter, w.focus, w.links);
                    string marker = b.listOrder == ListOrder.ordered ? n.to!string ~ ". " : "- ";
                    n++;
                    addWrapped(marker ~ painted.text, painted.linkIndex);
                }
                lines ~= RenderLine("");
                break;
            case BlockKind.code:
                if (b.codeInfo.length)
                    addWrapped("<color=dim>" ~ b.codeInfo ~ "</>", -1);
                if (!b.code.length)
                    addWrapped("<color=dim> </>", -1);
                foreach (codeLine; b.code.splitLines())
                    addWrapped("<color=yellow>  " ~ codeLine ~ "</>", -1);
                lines ~= RenderLine("");
                break;
        }
    }

    if (w.section !is null && w.section.options.length) {
        addWrapped("<color=green>Options</>", -1);
        foreach (opt; w.section.options) {
            string flags = displayFlags(opt.flags);
            addWrapped("  " ~ flags ~ "  <color=dim>" ~ opt.description ~ "</>", -1);
        }
        lines ~= RenderLine("");
    }

    bool anyChild;
    foreach (link; w.links)
        if (link.childSection)
            anyChild = true;
    if (anyChild) {
        bool cmds = w.section !is null && w.section.listsCommands;
        addWrapped(cmds ? "<color=green>Commands</>" : "<color=green>Topics</>", -1);
        foreach (i, link; w.links) {
            if (!link.childSection)
                continue;
            string row = link.label;
            if (link.summary.length)
                row ~= "  <color=dim>" ~ link.summary ~ "</>";
            if (cast(int) i == w.focus)
                row = "<color=cyan><b>" ~ row ~ "</>";
            addWrapped(row, cast(int) i);
        }
    }
    return lines;
}

private struct Painted {
    string text;
    int linkIndex = -1;
}

private Painted paintSpans(InlineSpan[] spans, ref int linkCounter, int focus, BodyLink[] links) {
    auto app = appender!string();
    int first = -1;
    foreach (sp; spans) {
        final switch (sp.kind) {
            case SpanKind.text:
                app.put(sp.text);
                break;
            case SpanKind.code:
                app.put("<color=yellow>");
                app.put(sp.text);
                app.put("</>");
                break;
            case SpanKind.emphasis:
                app.put("<b>");
                app.put(sp.text);
                app.put("</>");
                break;
            case SpanKind.link:
                int idx = linkCounter++;
                if (first < 0)
                    first = idx;
                bool miss = idx < cast(int) links.length && links[idx].missing;
                bool ext = idx < cast(int) links.length && links[idx].target.external;
                string label = sp.text.length ? sp.text : sp.target;
                if (miss) {
                    app.put("<color=dim>");
                    app.put(label);
                    app.put(" (missing)</>");
                } else if (idx == focus) {
                    app.put("<color=cyan><b>");
                    app.put(label);
                    app.put("</>");
                } else if (ext) {
                    app.put("<color=dim>");
                    app.put(label);
                    app.put("</>");
                } else {
                    app.put("<color=blue>");
                    app.put(label);
                    app.put("</>");
                }
                break;
        }
    }
    return Painted(app.data, first);
}

void revealFocus(ref HelpWindow w, RenderLine[] lines, int bodyRows) {
    if (bodyRows < 1)
        bodyRows = 1;
    w.bodyLines = cast(int) lines.length;
    if (w.focus >= 0) {
        int at = -1;
        foreach (i, ln; lines) {
            if (ln.linkIndex == w.focus) {
                at = cast(int) i;
                break;
            }
        }
        if (at >= 0) {
            if (at < w.scroll)
                w.scroll = at;
            else if (at >= w.scroll + bodyRows)
                w.scroll = at - bodyRows + 1;
        }
    }
    int maxScroll = max(0, w.bodyLines - bodyRows);
    if (w.scroll > maxScroll)
        w.scroll = maxScroll;
    if (w.scroll < 0)
        w.scroll = 0;
}

bool applyWindowKey(WindowSession session, Key key) {
    if (!session.stack.length)
        return false;
    switch (key.code) {
        case KeyCode.tab:
            session.moveFocus(1);
            return true;
        case KeyCode.backtab:
            session.moveFocus(-1);
            return true;
        case KeyCode.up:
            if (session.stack[$ - 1].scroll > 0)
                session.stack[$ - 1].scroll--;
            return true;
        case KeyCode.down:
            session.stack[$ - 1].scroll++;
            return true;
        case KeyCode.enter:
            session.followFocused();
            return true;
        case KeyCode.escape:
        case KeyCode.backspace:
            return session.closeTop();
        case KeyCode.ctrlEsc:
        case KeyCode.ctrlC:
            return false;
        case KeyCode.character:
            if (key.ch == 'q' || key.ch == 'Q')
                return false;
            return true;
        default:
            return true;
    }
}

public void launchWindowTUI(Command cmd, string[] initialPath, string localeCode, CrossToolHelp cross = null) {
    auto session = new WindowSession(cmd, localeCode, cross);
    session.openInitial(initialPath);
    runRawSession({
        bool running = true;
        while (running) {
            renderWindowFrame(session);
            foreach (key; pollKeyBatch()) {
                running = applyWindowKey(session, key);
                if (!running)
                    break;
            }
        }
    });
}

private void renderWindowFrame(WindowSession session) {
    int width, height;
    getTerminalSize(width, height);
    if (width < 20)
        width = 20;
    if (height < 6)
        height = 6;
    auto bx = boxChars();
    auto sb = appender!string();
    sb.put("\033[2J\033[H");

    if (!session.stack.length) {
        write(sb.data);
        stdout.flush();
        return;
    }

    enum offR = 1;
    enum offC = 2;
    auto n = session.stack.length;
    bool cascade = n > 1 && (cast(int) n * offR + 8) < height && (cast(int) n * offC + 24) < width;

    if (!cascade) {
        auto crumb = appender!string();
        foreach (i, w; session.stack) {
            if (i)
                crumb.put(" > ");
            crumb.put(w.tool.length ? w.tool ~ ":" ~ w.title : w.title);
        }
        sb.put(parseColors("<color=dim>" ~ crumb.data ~ "</>\n", true));
        putWindow(sb, session.stack[$ - 1], session.localeCode, 0, 1, width, height - 1, bx, true);
    } else {
        foreach (i, ref w; session.stack) {
            int row = cast(int) i * offR;
            int col = cast(int) i * offC;
            bool top = i + 1 == n;
            int ww = width - col;
            int wh = top ? height - row : 1;
            putWindow(sb, w, session.localeCode, col, row, ww, wh, bx, top);
        }
    }
    write(maybeAsciiBoxes(sb.data));
    stdout.flush();
}

private void putWindow(Appender!string sb, ref HelpWindow w, string localeCode,
    int col, int row, int width, int height, BoxChars bx, bool full)
{
    if (width < 4)
        width = 4;
    string title = w.title;
    if (localeCode.length)
        title ~= "  " ~ (useUnicodeBoxes() ? "\U0001F310 " : "") ~ localeCode;
    sb.put(cursor(row, col));
    sb.put(parseColors(edge(bx.tl, title, bx.tr, width, bx), true));
    if (!full || height <= 1)
        return;

    int bodyRows = height - 3;
    if (bodyRows < 1)
        bodyRows = 1;
    auto lines = layoutWindow(w, width - 2);
    revealFocus(w, lines, bodyRows);
    foreach (i; 0 .. bodyRows) {
        int idx = i + w.scroll;
        string inner = idx < cast(int) lines.length ? lines[idx].text : "";
        sb.put(cursor(row + 1 + i, col));
        sb.put(parseColors(contentRow(inner, width, bx), true));
    }
    sb.put(cursor(row + height - 2, col));
    sb.put(parseColors(edge(bx.lj, "", bx.rj, width, bx), true));
    string footer = " Tab link  Enter open  Esc back  q quit";
    sb.put(cursor(row + height - 1, col));
    sb.put(parseColors(edge(bx.bl, footer, bx.br, width, bx), true));
}

private string cursor(int row, int col) {
    return "\033[" ~ (row + 1).to!string ~ ";" ~ (col + 1).to!string ~ "H";
}

private string edge(string left, string title, string right, int width, BoxChars bx) {
    int inner = width - 2;
    if (inner < 0)
        inner = 0;
    string core = title.length ? " " ~ title ~ " " : "";
    if (displayWidth(core) > inner)
        core = " " ~ fitColumns(title, inner < 2 ? 0 : inner - 2) ~ " ";
    if (displayWidth(core) > inner)
        core = fitColumns(core, inner);
    int pad = inner - displayWidth(core);
    if (pad < 0)
        pad = 0;
    return left ~ core ~ replicate(bx.h, pad) ~ right;
}

private string contentRow(string inner, int width, BoxChars bx) {
    int room = width - 2;
    if (room < 0)
        room = 0;
    if (displayWidth(inner) > room)
        inner = fitColumns(inner, room);
    int pad = room - displayWidth(inner);
    if (pad < 0)
        pad = 0;
    return bx.v ~ inner ~ replicate(" ", pad) ~ bx.v;
}

private string fitColumns(string s, int cols) {
    if (cols <= 0)
        return "";
    if (displayWidth(s) <= cols)
        return s;
    auto app = appender!string();
    int n = 0;
    foreach (dchar c; s) {
        if (n + 1 > cols)
            break;
        app.put(c);
        n++;
    }
    return app.data;
}

unittest {
    auto cmd = new Command();
    cmd.name = "git";
    cmd.summary = "Git";
    cmd.description = "Source control.";
    auto commit = new Section();
    commit.name = "commit";
    commit.summary = "Record changes";
    commit.content = "See [options](commit/options).";
    commit.bodyDoc = parseDocModel(commit.content, ContentFormat.markdown);
    auto options = new Section();
    options.name = "options";
    options.summary = "Flags";
    options.content = "Flags for commit.";
    options.bodyDoc = parseDocModel(options.content, ContentFormat.text);
    commit.subsections ~= options;
    cmd.sections ~= commit;

    auto session = new WindowSession(cmd, "en", new TableCrossToolHelp());
    session.openInitial([]);
    assert(session.stack.length == 1);
    assert(session.followFocused());
    assert(session.stack.length == 2);
    assert(session.stack[1].path == ["commit"]);

    bool sawLink;
    foreach (link; session.stack[1].links) {
        if (link.target.segments == ["commit", "options"])
            sawLink = true;
    }
    assert(sawLink);
    session.stack[1].focus = 0;
    assert(session.followFocused());
    assert(session.stack.length == 3);
    assert(session.stack[2].path == ["commit", "options"]);
    assert(session.closeTop());
    assert(session.stack.length == 2);

    auto direct = new WindowSession(cmd, "en", new TableCrossToolHelp());
    direct.openInitial(["commit", "options"]);
    assert(direct.stack.length == 3);
    assert(direct.stack[2].path == ["commit", "options"]);
    assert(applyWindowKey(direct, Key(KeyCode.escape)));
    assert(direct.stack.length == 2);
}

unittest {
    auto home = new Command();
    home.name = "demo";
    home.summary = "Demo";
    auto usage = new Section();
    usage.name = "usage";
    usage.summary = "Usage";
    usage.content = "See [manual](man:intro) and [web](https://example.com).";
    usage.bodyDoc = parseDocModel(usage.content, ContentFormat.markdown);
    home.sections ~= usage;

    auto other = new Command();
    other.name = "man";
    other.summary = "Manual";
    auto intro = new Section();
    intro.name = "intro";
    intro.summary = "Introduction";
    intro.content = "Hello intro";
    intro.bodyDoc = parseDocModel(intro.content, ContentFormat.text);
    other.sections ~= intro;

    auto table = new TableCrossToolHelp();
    table.byName["man"] = other;
    auto session = new WindowSession(home, "en", table);
    session.openInitial(["usage"]);
    assert(session.stack[$ - 1].path == ["usage"]);

    int manAt = -1;
    int webAt = -1;
    foreach (i, link; session.stack[$ - 1].links) {
        if (link.target.tool == "man") {
            assert(!link.missing);
            assert(link.followable);
            manAt = cast(int) i;
        }
        if (link.target.external) {
            assert(!link.followable);
            webAt = cast(int) i;
        }
    }
    assert(manAt >= 0 && webAt >= 0);
    session.stack[$ - 1].focus = webAt;
    auto before = session.stack.length;
    assert(!session.followFocused());
    assert(session.stack.length == before);
    session.stack[$ - 1].focus = manAt;
    assert(session.followFocused());
    assert(session.stack.length == before + 1);
    assert(session.stack[$ - 1].tool == "man");
    assert(session.stack[$ - 1].path == ["intro"]);

    auto missing = new WindowSession(home, "en", new TableCrossToolHelp());
    missing.openInitial(["usage"]);
    bool sawMissing;
    foreach (link; missing.stack[$ - 1].links) {
        if (link.target.tool == "man") {
            assert(link.missing);
            assert(!link.followable);
            sawMissing = true;
        }
    }
    assert(sawMissing);
    auto lines = layoutWindow(missing.stack[$ - 1], 60);
    bool painted;
    foreach (ln; lines)
        if (stripStyles(ln.text).canFind("missing"))
            painted = true;
    assert(painted);

    auto gone = new WindowSession(home, "en", new TableCrossToolHelp());
    gone.openInitial(["man:intro"]);
    assert(gone.stack.length == 1);
    assert(gone.stack[0].missingTool);
    assert(applyWindowKey(gone, Key(KeyCode.enter)));
    assert(gone.stack.length == 1);
    assert(!applyWindowKey(gone, Key(KeyCode.backspace)));
}
