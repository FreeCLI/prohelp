module prohelp.optsyntax;

import std.algorithm : all, canFind, filter, startsWith;
import std.array : array, split;
import std.ascii : isLower, isDigit;
import std.string : indexOf;

/**
 * Option syntax (NS-15, decided 2026-12-12).
 *
 * `-x` is a short option and `--long` a long option (`--long=value` too).
 * `-long` is also accepted when `long` is a declared long name. `-xvz` is a
 * bundle when every letter is a declared short, even if a long option is
 * named `xvz`; that long is then reached only as `--xvz` (decided
 * 2026-12-12, 0.5.2). `-x,v,z` and `-x-v-z` are always bundles. Bare `--` ends
 * options and a lone `-` is the stdin/stdout operand. Nesting uses `/`
 * (`--video/codec x264`).
 *
 * Deliberate breaks from GNU: long names are never abbreviated (`--verb` is
 * not `--verbose`), short options take no attached value (`-ofile`; write
 * `-o file` or `--out=file`), and three or more dashes are a usage error.
 */
struct OptionSchema {
    /// Declared one-letter names, without dashes (`"v"`).
    string[] shorts;
    /// Declared long names, without dashes (`"verbose"`, `"video/codec"`).
    string[] longs;

    bool hasShort(string s) const { return shorts.canFind(s); }
    bool hasLong(string s) const { return longs.canFind(s); }

    /// Build from declared spellings such as `"-v"`, `"--verbose"`, `"-help"`.
    static OptionSchema fromFlags(const string[] flags) {
        OptionSchema s;
        foreach (f; flags) {
            auto name = declaredName(f);
            if (!name.length)
                continue;
            if (name.length == 1) {
                if (!s.shorts.canFind(name)) s.shorts ~= name;
            } else if (!s.longs.canFind(name)) {
                s.longs ~= name;
            }
        }
        return s;
    }
}

enum OptKind {
    operand,      /// not an option (a value or a bare-word node)
    stdio,        /// lone `-`
    endOfOptions, /// bare `--`
    shortOpt,     /// `-x`
    longOpt,      /// `--long`, `--long=v`, `-long` (declared), `--a/b`
    bundle,       /// `-xvz` (declared shorts), `-x,v,z`, `-x-v-z`
    error         /// usage error; `message` says why (exit 2, CD-8)
}

struct OptToken {
    OptKind kind;
    /// Option names without dashes; one per letter for a bundle.
    string[] names;
    bool hasValue;
    string value;
    string message;
}

/// Name a declared spelling stands for, or "" when it is not an option spelling.
string declaredName(string flag) {
    if (flag.startsWith("---") || flag == "--" || flag == "-")
        return "";
    if (flag.startsWith("--"))
        return stripValue(flag[2 .. $]);
    if (flag.length > 1 && flag[0] == '-')
        return stripValue(flag[1 .. $]);
    return "";
}

private string stripValue(string body) {
    auto eq = body.indexOf('=');
    auto sp = body.indexOf(' ');
    auto cut = eq;
    if (sp != -1 && (cut == -1 || sp < cut)) cut = sp;
    auto lt = body.indexOf('<');
    if (lt != -1 && (cut == -1 || lt < cut)) cut = lt;
    return cut == -1 ? body : body[0 .. cut];
}

/// True for a lower-case kebab-case word (`dry-run`, `x264`), optionally a `/` path of them.
bool isKebabPath(string name) {
    if (!name.length) return false;
    foreach (seg; name.split('/')) {
        if (!seg.length || seg[0] == '-' || seg[$ - 1] == '-') return false;
        if (seg.canFind("--")) return false;
        foreach (c; seg)
            if (!(isLower(c) || isDigit(c) || c == '-')) return false;
    }
    return true;
}

private bool isLetter(string s) {
    return s.length == 1 && (isLower(s[0]) || isDigit(s[0]) || (s[0] >= 'A' && s[0] <= 'Z'));
}

private OptToken fail(string msg) {
    OptToken t;
    t.kind = OptKind.error;
    t.message = msg;
    return t;
}

/// Read one argv token against the tool's declared options.
OptToken classifyOption(string tok, const OptionSchema schema) {
    OptToken t;
    if (tok == "-") { t.kind = OptKind.stdio; return t; }
    if (tok == "--") { t.kind = OptKind.endOfOptions; return t; }
    if (!tok.length || tok[0] != '-') { t.kind = OptKind.operand; return t; }
    if (tok.startsWith("---"))
        return fail("invalid option '" ~ tok ~ "': three or more dashes are not an option");

    if (tok.startsWith("--")) {
        auto body = tok[2 .. $];
        auto eq = body.indexOf('=');
        if (eq != -1) { t.hasValue = true; t.value = body[eq + 1 .. $]; body = body[0 .. eq]; }
        if (!isKebabPath(body))
            return fail("invalid option '" ~ tok ~ "': long names are lower-case kebab-case");
        if (schema.longs.length && !schema.hasLong(body)) {
            foreach (l; schema.longs)
                if (l.startsWith(body))
                    return fail("unknown option '--" ~ body ~ "': long names are not abbreviated; did you mean '--" ~ l ~ "'?");
        }
        t.kind = OptKind.longOpt;
        t.names = [body];
        return t;
    }

    auto body = tok[1 .. $];
    // Explicit bundles: -x,v,z and -x-v-z.
    if (body.canFind(',')) {
        auto parts = body.split(',');
        if (!parts.all!(p => isLetter(p)))
            return fail("invalid option '" ~ tok ~ "': an explicit group lists single letters (-x,v,z)");
        t.kind = OptKind.bundle;
        t.names = parts;
        return t;
    }
    auto eq = body.indexOf('=');
    if (eq != -1) { t.hasValue = true; t.value = body[eq + 1 .. $]; body = body[0 .. eq]; }

    // A one-dash name made only of declared short letters is a GNU bundle,
    // even when a long option has that name; `--name` still means the long.
    if (schema.hasLong(body) && !(body.length > 1 && !t.hasValue && allDeclaredShorts(body, schema))) {
        t.kind = OptKind.longOpt;
        t.names = [body];
        return t;
    }
    if (body.canFind('-') && !body.canFind('/')) {
        auto parts = body.split('-');
        if (parts.all!(p => isLetter(p)) && !t.hasValue) {
            t.kind = OptKind.bundle;
            t.names = parts;
            return t;
        }
        if (parts.length && parts[0].length == 1)
            return fail("invalid option '" ~ tok ~ "': a letter-hyphen name collides with an explicit group; write --" ~ body);
    }
    if (body.length == 1) {
        t.kind = OptKind.shortOpt;
        t.names = [body];
        return t;
    }
    if (body.canFind('/') || body.canFind('-') || !schema.shorts.length) {
        // A path or an undeclared long name written with one dash.
        if (!isKebabPath(body))
            return fail("invalid option '" ~ tok ~ "': long names are lower-case kebab-case");
        t.kind = OptKind.longOpt;
        t.names = [body];
        return t;
    }
    // -xvz: a GNU bundle only when every letter is a declared short.
    string[] letters;
    foreach (c; body) letters ~= [c].idup;
    if (!t.hasValue && letters.all!(l => schema.hasShort(l))) {
        t.kind = OptKind.bundle;
        t.names = letters;
        return t;
    }
    if (schema.hasShort(letters[0]))
        return fail("invalid option '" ~ tok ~ "': short options take no attached value; write -"
            ~ letters[0] ~ " " ~ body[1 .. $] ~ " or use the long form with =");
    if (!isKebabPath(body))
        return fail("invalid option '" ~ tok ~ "': long names are lower-case kebab-case");
    t.kind = OptKind.longOpt;
    t.names = [body];
    return t;
}

/// Check-time problems with one declared spelling (empty when fine).
string checkDeclaredFlag(string flag) {
    if (!flag.length || flag[0] != '-')
        return "";
    if (flag.startsWith("---"))
        return "'" ~ flag ~ "': three or more dashes are a usage error, not an option";
    if (flag == "--" || flag == "-")
        return "";
    auto dbl = flag.startsWith("--");
    auto name = declaredName(flag);
    if (!name.length)
        return "'" ~ flag ~ "': empty option name";
    if (flag[dbl ? 2 : 1 .. $].canFind(','))
        return "'" ~ flag ~ "': declare each option separately; -x,v,z is a user-side group";
    if (dbl && name.length == 1)
        return "'" ~ flag ~ "': a one-letter option is written -" ~ name;
    if (name.length == 1)
        return "";
    if (!isKebabPath(name))
        return "'" ~ flag ~ "': option names are lower-case kebab-case";
    auto first = name.split('/')[0];
    auto parts = first.split('-');
    if (parts.length > 1 && parts[0].length == 1)
        return "'" ~ flag ~ "': a name that starts with a letter and a hyphen collides with an explicit group (-x-v-z)";
    return "";
}

private bool allDeclaredShorts(string body, const OptionSchema schema) {
    if (body.canFind('/') || body.canFind('-'))
        return false;
    foreach (c; body)
        if (!schema.hasShort([c].idup)) return false;
    return true;
}

/**
 * Long names that a one-dash `-name` would read as a bundle of the tool's
 * own declared shorts (NS-15 item 3, narrowed 2026-12-12). Allowed: `--name`
 * is the long, `-name` is the bundle. Reported as a note, not an error.
 */
string[] bundleCollisions(const OptionSchema schema) {
    string[] bad;
    foreach (l; schema.longs) {
        if (l.canFind('-') || l.canFind('/') || l.length < 2)
            continue;
        bool all = true;
        foreach (c; l)
            if (!schema.hasShort([c].idup)) { all = false; break; }
        if (all) bad ~= l;
    }
    return bad;
}

unittest {
    auto s = OptionSchema.fromFlags(["-x", "-v", "-z", "-o", "--verbose", "--out", "-help", "--video/codec", "--xv"]);
    assert(s.shorts == ["x", "v", "z", "o"]);
    assert(s.hasLong("verbose") && s.hasLong("help") && s.hasLong("video/codec"));

    assert(classifyOption("-", s).kind == OptKind.stdio);
    assert(classifyOption("--", s).kind == OptKind.endOfOptions);
    assert(classifyOption("file.txt", s).kind == OptKind.operand);
    assert(classifyOption("---x", s).kind == OptKind.error);

    auto v = classifyOption("-v", s);
    assert(v.kind == OptKind.shortOpt && v.names == ["v"]);
    auto lv = classifyOption("--verbose", s);
    assert(lv.kind == OptKind.longOpt && lv.names == ["verbose"]);
    auto eqv = classifyOption("--out=file", s);
    assert(eqv.kind == OptKind.longOpt && eqv.hasValue && eqv.value == "file");
    auto single = classifyOption("-verbose", s);
    assert(single.kind == OptKind.longOpt && single.names == ["verbose"]);
    auto help = classifyOption("-help", s);
    assert(help.kind == OptKind.longOpt);
    auto path = classifyOption("--video/codec", s);
    assert(path.kind == OptKind.longOpt && path.names == ["video/codec"]);

    auto b = classifyOption("-xvz", s);
    assert(b.kind == OptKind.bundle && b.names == ["x", "v", "z"]);
    auto c = classifyOption("-x,v,z", s);
    assert(c.kind == OptKind.bundle && c.names == ["x", "v", "z"]);
    auto h = classifyOption("-x-v-z", s);
    assert(h.kind == OptKind.bundle && h.names == ["x", "v", "z"]);
    // One dash: declared short letters make a bundle, even beside a long `xv`.
    auto xv = classifyOption("-xv", s);
    assert(xv.kind == OptKind.bundle && xv.names == ["x", "v"]);
    // Two dashes: always the long.
    auto lxv = classifyOption("--xv", s);
    assert(lxv.kind == OptKind.longOpt && lxv.names == ["xv"]);

    auto tar = OptionSchema.fromFlags(["-x", "-z", "-J", "--xz", "--extract"]);
    auto txz = classifyOption("-xz", tar);
    assert(txz.kind == OptKind.bundle && txz.names == ["x", "z"]);
    assert(classifyOption("--xz", tar).kind == OptKind.longOpt);
    assert(bundleCollisions(tar) == ["xz"]);

    assert(classifyOption("--verb", s).message.canFind("not abbreviated"));
    assert(classifyOption("-ofile", s).message.canFind("no attached value"));
    assert(classifyOption("-d-lang", s).kind == OptKind.error);
    assert(classifyOption("--Verbose", s).kind == OptKind.error);

    assert(checkDeclaredFlag("---x").length);
    assert(checkDeclaredFlag("--v").length);
    assert(checkDeclaredFlag("-d-lang").length);
    assert(checkDeclaredFlag("--dry_run").length);
    assert(checkDeclaredFlag("--dry-run") == "");
    assert(checkDeclaredFlag("-help") == "");
    assert(checkDeclaredFlag("--no-color") == "");
    assert(checkDeclaredFlag("--out=FILE") == "");
    assert(bundleCollisions(s) == ["xv"]);
}

/// How help lists a declared spelling: long names with two dashes (`-verbose` shows as `--verbose`).
string displayFlag(string flag) {
    if (flag.length > 2 && flag[0] == '-' && flag[1] != '-') {
        auto name = declaredName(flag);
        if (name.length > 1)
            return "-" ~ flag;
    }
    return flag;
}

/// Declared spellings joined for a help row, deduplicated after `displayFlag`.
string displayFlags(const string[] flags) {
    string[] seen;
    foreach (f; flags) {
        auto d = displayFlag(f);
        if (!seen.canFind(d)) seen ~= d;
    }
    import std.array : join;
    return seen.join(", ");
}

unittest {
    assert(displayFlag("-verbose") == "--verbose");
    assert(displayFlag("-v") == "-v");
    assert(displayFlag("--out=FILE") == "--out=FILE");
    assert(displayFlag("-lang CODE") == "--lang CODE");
    assert(displayFlag("path") == "path");
    assert(displayFlags(["-verbose", "--verbose", "-v"]) == "--verbose, -v");
}
