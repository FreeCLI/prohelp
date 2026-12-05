module prohelp.switchpath;

import std.algorithm : canFind, filter;
import std.array : array;
import std.string;

/**
 * Split one argv token on `/`, the namespace separator for legacy shells.
 *
 * `-video/codec` is a switch path `[video, codec]`. `commit/options` is a
 * topic path `[commit, options]`. `-help/interact` is a switch path
 * `[help, interact]`. Consumer tools can use the same split for their own
 * nested settings.
 *
 * A level is not part of the path. `-clean 2` and `-clean high` are the
 * switch `-clean` plus a value (see `prohelp.level`). Repeated `!` and
 * `--2` / `--high` are not intensity.
 *
 * Values that start with a hyphen follow NS-15. This parser does not invent
 * a second rule: a token still wrapped in double quotes whose text starts
 * with `-` is a quoted value (open-shell), and a token that is `:` / `::`
 * or starts with `./` is a value escape (legacy shells). The caller decides
 * which following token is the value.
 */
enum SlashKind {
    plain,
    topic,
    switchPath,
    legacyDash,
    valueEscape,
    dottedValue,
    quotedHyphen
}

struct SlashToken {
    SlashKind kind;
    string[] segments;
    string raw;
    bool hasEquals;
    string equalsValue;
    /// Quoted hyphen text, dotted-value text, or the text after a leading `:`.
    string valueText;
}

SlashToken parseSlashToken(string raw) {
    SlashToken t;
    t.raw = raw;
    auto tok = raw;
    if (!tok.length)
        return t;

    if (tok.length >= 3 && tok[0] == '"' && tok[$ - 1] == '"') {
        auto inner = tok[1 .. $ - 1];
        if (inner.length && inner[0] == '-') {
            t.kind = SlashKind.quotedHyphen;
            t.valueText = inner;
            return t;
        }
    }

    if (tok == ":" || tok == "::") {
        t.kind = SlashKind.valueEscape;
        return t;
    }
    if (tok.length > 1 && tok[0] == ':') {
        t.kind = SlashKind.valueEscape;
        t.valueText = tok[1 .. $];
        return t;
    }
    if (tok.startsWith("./") || tok.startsWith(".\\")) {
        t.kind = SlashKind.dottedValue;
        t.valueText = tok[2 .. $];
        return t;
    }

    if (tok.startsWith("--")) {
        t.kind = SlashKind.legacyDash;
        splitSwitchBody(tok[2 .. $], t);
        return t;
    }
    if (tok.length > 1 && tok[0] == '-') {
        t.kind = SlashKind.switchPath;
        splitSwitchBody(tok[1 .. $], t);
        return t;
    }

    if (tok.canFind("://"))
        return t;
    // Windows drive (`C:/...`) and `tool:path` stay one token.
    auto colon = tok.indexOf(':');
    if (colon > 0)
        return t;
    if (tok.canFind('/')) {
        t.kind = SlashKind.topic;
        t.segments = tok.split('/').filter!(a => a.length > 0).array;
        return t;
    }
    return t;
}

private void splitSwitchBody(string body, ref SlashToken t) {
    auto eq = body.indexOf('=');
    if (eq != -1) {
        t.hasEquals = true;
        t.equalsValue = body[eq + 1 .. $];
        body = body[0 .. eq];
    }
    if (!body.length)
        return;
    t.segments = body.split('/').filter!(a => a.length > 0).array;
}

unittest {
    auto video = parseSlashToken("-video/codec");
    assert(video.kind == SlashKind.switchPath);
    assert(video.segments == ["video", "codec"]);
    assert(!video.hasEquals);

    auto help = parseSlashToken("-help/interact");
    assert(help.kind == SlashKind.switchPath);
    assert(help.segments == ["help", "interact"]);

    auto bare = parseSlashToken("-help");
    assert(bare.segments == ["help"]);

    auto topic = parseSlashToken("commit/options");
    assert(topic.kind == SlashKind.topic);
    assert(topic.segments == ["commit", "options"]);

    auto legacy = parseSlashToken("--help");
    assert(legacy.kind == SlashKind.legacyDash);
    assert(legacy.segments == ["help"]);

    auto eq = parseSlashToken("-lang=de");
    assert(eq.hasEquals);
    assert(eq.segments == ["lang"]);
    assert(eq.equalsValue == "de");

    auto dotted = parseSlashToken("./help");
    assert(dotted.kind == SlashKind.dottedValue);
    assert(dotted.valueText == "help");

    auto esc = parseSlashToken(":");
    assert(esc.kind == SlashKind.valueEscape);

    auto quoted = parseSlashToken("\"-final.mkv\"");
    assert(quoted.kind == SlashKind.quotedHyphen);
    assert(quoted.valueText == "-final.mkv");

    auto cross = parseSlashToken("git:commit/options");
    assert(cross.kind == SlashKind.plain);
    assert(cross.segments.length == 0);

    auto clean = parseSlashToken("-clean");
    assert(clean.kind == SlashKind.switchPath);
    assert(clean.segments == ["clean"]);
}
