/**
 * Console-safe text output (FreeCLI CLI Output CO-21..CO-26).
 *
 * Rules, per output handle (stdout and stderr decided independently):
 *   - Windows console handle  -> text is converted from UTF-8 to UTF-16 and
 *                                written with WriteConsoleW. Works on any
 *                                console code page (437 by default).
 *   - any other handle        -> raw UTF-8 bytes, no BOM, no newline
 *     (file, pipe, NUL)         translation, whatever the code page is.
 *   - every other OS          -> UTF-8.
 *
 * The console code page is never changed (no SetConsoleOutputCP/SetConsoleCP):
 * the console is shared with the parent shell and a killed process cannot
 * restore it.
 *
 * Use in a module instead of std.stdio's output names:
 *
 *     import std.stdio : File, stdin, readln; // input and files only
 *     import prohelp.termout;                  // write, writeln, writef,
 *                                              // writefln, stdout, stderr
 *
 * Consumers may use the same API for their own non-help output, or call
 * termPut(File, text) directly.
 */
module prohelp.termout;

import std.conv : text;
import std.format : format;

static import std.stdio;
import std.stdio : File;

version (Windows) {
    import core.sys.windows.windows;
} else {
    import std.utf : byDchar, encode;
}

/// True when this File is a Windows console handle. Always false elsewhere.
bool isConsoleFile(ref File f) {
    version (Windows) {
        if (!f.isOpen)
            return false;
        return isConsoleHandle(f.windowsHandle);
    } else {
        return false;
    }
}

/// True when stdout is a Windows console. Always false elsewhere.
bool stdoutIsConsole() {
    auto f = std.stdio.stdout;
    return isConsoleFile(f);
}

/// True when stderr is a Windows console. Always false elsewhere.
bool stderrIsConsole() {
    auto f = std.stdio.stderr;
    return isConsoleFile(f);
}

private __gshared string gStdoutBgHex;

/// Set an optional `#RRGGBB` background surface applied to interactive stdout lines
/// when color depth is >16 colors (256-color or TrueColor). Ignored on pipes, stderr,
/// and 16-color terminals.
void setStdoutBackground(string hex) {
    gStdoutBgHex = hex;
}

/// Clear the active stdout surface background.
void clearStdoutBackground() {
    gStdoutBgHex = "";
}

/// Currently configured stdout surface background `#RRGGBB` (or empty).
string stdoutBackground() {
    return gStdoutBgHex;
}

/// RAII guard for temporarily applying a surface background on stdout.
struct ScopedStdoutBackground {
    private string prev;
    this(string hex) {
        prev = gStdoutBgHex;
        gStdoutBgHex = hex;
    }
    ~this() {
        gStdoutBgHex = prev;
    }
}

private const(char)[] maybePaintStdout(File f, const(char)[] s, bool allowPaint) {
    if (!allowPaint || !gStdoutBgHex.length || !s.length)
        return s;
    bool isOut = f.isOpen && f == std.stdio.stdout;
    if (!isOut)
        return s;
    import prohelp.blocks : paintSurfaceText;
    return paintSurfaceText(s.idup, gStdoutBgHex, true);
}

/**
 * Write UTF-8 text to f: UTF-16 through WriteConsoleW when f is a Windows
 * console, raw UTF-8 bytes otherwise.
 */
void termPut(File f, const(char)[] s) {
    if (s.length == 0)
        return;
    version (Windows) {
        if (f.isOpen) {
            auto h = f.windowsHandle;
            if (isConsoleHandle(h)) {
                f.flush(); // keep order with anything already buffered
                enableVt(h);
                writeConsoleUtf8(h, maybePaintStdout(f, s, true));
                return;
            }
        }
    } else {
        import core.sys.posix.unistd : isatty, STDOUT_FILENO;
        if (f.isOpen && f == std.stdio.stdout && isatty(STDOUT_FILENO) != 0) {
            f.rawWrite(maybePaintStdout(f, s, true));
            return;
        }
    }
    f.rawWrite(s);
}

/// Convert UTF-8 to UTF-16; each invalid byte becomes U+FFFD.
wstring toWide(const(char)[] s) {
    version (Windows) {
        wchar[] r = new wchar[s.length];
        size_t done = 0;
        size_t i = 0;
        while (i < s.length) {
            size_t end = chunkEnd(s, i, 4000);
            int n = MultiByteToWideChar(CP_UTF8, 0, s.ptr + i, cast(int)(end - i),
                r.ptr + done, cast(int)(r.length - done));
            if (n > 0)
                done += n;
            i = end;
        }
        return cast(wstring) r[0 .. done].idup;
    } else {
        wchar[] r;
        foreach (dchar d; s.byDchar) {
            wchar[2] pair;
            auto n = encode(pair, d);
            r ~= pair[0 .. n];
        }
        return cast(wstring) r.idup;
    }
}

/// End index of the next chunk of at most max bytes that does not cut a UTF-8 sequence.
private size_t chunkEnd(const(char)[] s, size_t start, size_t max) {
    size_t end = start + max;
    if (end >= s.length)
        return s.length;
    while (end > start + 1 && (s[end] & 0xC0) == 0x80)
        --end;
    return end;
}

/// A stdout or stderr that routes every write through termPut.
struct TermStream {
    bool err;

    private File target() const {
        return err ? std.stdio.stderr : std.stdio.stdout;
    }

    void put(const(char)[] s) { termPut(target(), s); }
    void write(T...)(T args) { termPut(target(), text(args)); }
    void writeln(T...)(T args) { termPut(target(), text(args, "\n")); }
    void writef(Char, A...)(in Char[] fmt, A args) { termPut(target(), format(fmt, args)); }
    void writefln(Char, A...)(in Char[] fmt, A args) { termPut(target(), format(fmt, args) ~ "\n"); }
    void flush() { target().flush(); }
    bool isConsole() const { auto f = target(); return isConsoleFile(f); }
}

/// Drop-in replacements for std.stdio's stdout and stderr.
enum stdout = TermStream(false);
/// ditto
enum stderr = TermStream(true);

/// Drop-in replacements for std.stdio.write, writeln, writef, writefln (stdout).
void write(T...)(T args) { stdout.write(args); }
/// ditto
void writeln(T...)(T args) { stdout.writeln(args); }
/// ditto
void writef(Char, A...)(in Char[] fmt, A args) { stdout.writef(fmt, args); }
/// ditto
void writefln(Char, A...)(in Char[] fmt, A args) { stdout.writefln(fmt, args); }

/**
 * Turn on ANSI escape processing for stdout and stderr when they are consoles
 * (needed on Windows PowerShell 5.1 hosts). The previous modes are put back
 * when the process exits normally. No-op elsewhere. The code page is not touched.
 */
void prepareTermOutput() {
    version (Windows) {
        enableVt(GetStdHandle(STD_OUTPUT_HANDLE));
        enableVt(GetStdHandle(STD_ERROR_HANDLE));
    }
}

version (Windows) {
    private bool isConsoleHandle(HANDLE h) {
        if (h is null || h == INVALID_HANDLE_VALUE)
            return false;
        DWORD mode;
        return GetConsoleMode(h, &mode) != 0;
    }

    private struct SavedMode { HANDLE h; DWORD mode; }
    private __gshared SavedMode[2] gSaved;
    private __gshared size_t gSavedCount;

    private void enableVt(HANDLE h) {
        if (h is null || h == INVALID_HANDLE_VALUE)
            return;
        foreach (i; 0 .. gSavedCount)
            if (gSaved[i].h == h)
                return;
        DWORD mode;
        if (!GetConsoleMode(h, &mode))
            return;
        if (gSavedCount < gSaved.length)
            gSaved[gSavedCount++] = SavedMode(h, mode);
        if (!(mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING))
            SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
    }

    shared static ~this() {
        foreach (i; 0 .. gSavedCount)
            SetConsoleMode(gSaved[i].h, gSaved[i].mode);
    }

    private void writeConsoleUtf8(HANDLE h, const(char)[] s) {
        wchar[4096] buf;
        size_t i = 0;
        while (i < s.length) {
            size_t end = chunkEnd(s, i, 4000);
            int n = MultiByteToWideChar(CP_UTF8, 0, s.ptr + i, cast(int)(end - i),
                buf.ptr, cast(int)buf.length);
            i = end;
            size_t off = 0;
            while (n > 0 && off < cast(size_t) n) {
                DWORD written = 0;
                if (!WriteConsoleW(h, buf.ptr + off, cast(DWORD)(n - off), &written, null)
                        || written == 0)
                    return;
                off += written;
            }
        }
    }
}

unittest {
    // Valid text and a surrogate pair (emoji).
    assert(toWide("a\u2014b") == "a\u2014b"w);
    assert(toWide("\U0001F310") == "\U0001F310"w);
}

version (Windows)
unittest {
    // An invalid byte becomes U+FFFD and the text after it survives.
    string bad = cast(string)[cast(ubyte) 'x', 0xFF, cast(ubyte) 'y'];
    assert(toWide(bad) == "x\uFFFDy"w);
    // Long text is converted in chunks without losing or cutting characters.
    string big;
    foreach (i; 0 .. 5000)
        big ~= "\u2014\U0001F310";
    assert(toWide(big).length == 5000 * 3);
    assert(toWide(big) == (){ wstring w; foreach (i; 0 .. 5000) w ~= "\u2014\U0001F310"w; return w; }());
}

unittest {
    import std.file : exists, read, remove, tempDir;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    // Redirected output: raw UTF-8, no BOM, "\n" stays "\n".
    auto path = buildPath(tempDir, "prohelp-termout-" ~ randomUUID().toString() ~ ".txt");
    scope (exit) { if (exists(path)) remove(path); }
    enum string sample = "em \u2014 box \u250C\u2500\u2510 \U0001F310\nline2\n";
    {
        auto f = File(path, "wb");
        assert(!isConsoleFile(f));
        termPut(f, sample);
        f.close();
    }
    auto bytes = cast(const(ubyte)[]) read(path);
    assert(bytes == cast(const(ubyte)[]) sample);
    assert(bytes.length < 3 || bytes[0 .. 3] != [0xEF, 0xBB, 0xBF]);
}

unittest {
    // The text helpers produce the same text as std.stdio.
    import std.file : exists, read, remove, tempDir;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    auto path = buildPath(tempDir, "prohelp-termout2-" ~ randomUUID().toString() ~ ".txt");
    scope (exit) { if (exists(path)) remove(path); }
    {
        auto f = File(path, "wb");
        termPut(f, text("a", 1, "\n"));
        termPut(f, format("%s-%d\n", "b", 2));
        f.close();
    }
    assert(cast(string) read(path) == "a1\nb-2\n");
}

unittest {
    // Redirected file output remains raw UTF-8 even when a stdout surface background is configured.
    import std.file : exists, read, remove, tempDir;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    auto path = buildPath(tempDir, "prohelp-termout-bg-" ~ randomUUID().toString() ~ ".txt");
    scope (exit) { if (exists(path)) remove(path); }
    {
        auto guard = ScopedStdoutBackground("#0B1217");
        assert(stdoutBackground() == "#0B1217");
        auto f = File(path, "wb");
        termPut(f, "plain text\n");
        f.close();
    }
    assert(stdoutBackground() == "");
    assert(cast(string) read(path) == "plain text\n");
}
