module prohelp.console;

import std.process;
import std.string;

import prohelp.termout : prepareTermOutput;

/**
 * Windows consoles often start on an OEM code page (e.g. 437). Prohelp builds
 * its text as UTF-8 (Unicode box drawing) and prints it through
 * prohelp.termout, which writes UTF-16 with WriteConsoleW to a console and raw
 * UTF-8 bytes to a file or pipe (FreeCLI CLI Output CO-21..CO-26). The console
 * code page is never changed. Call prepareConsoleOutput() before printing help.
 *
 * Env overrides:
 *   PROHELP_ASCII=1     force ASCII boxes / punctuation
 *   PROHELP_UNICODE=1   force Unicode (already the default)
 */

private bool gPrepared = false;

/// Box-drawing glyphs for static/TUI frames.
struct BoxChars {
    string tl, tr, bl, br, h, v, lj, rj;
}

private bool envTruthy(string name) {
    auto v = environment.get(name, "");
    if (v.length == 0)
        return false;
    if (v == "1")
        return true;
    return v == "true" || v == "TRUE" || v == "yes" || v == "YES";
}

void prepareConsoleOutput() {
    if (gPrepared)
        return;
    gPrepared = true;
    prepareTermOutput();
}

bool useUnicodeBoxes() {
    if (!gPrepared)
        prepareConsoleOutput();
    if (envTruthy("PROHELP_ASCII"))
        return false;
    if (envTruthy("PROHELP_UNICODE"))
        return true;
    return true;
}

BoxChars boxChars() {
    // Always build frames with Unicode; maybeAsciiBoxes() transliterates if needed.
    BoxChars bx;
    bx.tl = "\xE2\x94\x8C"; // ┌
    bx.tr = "\xE2\x94\x90"; // ┐
    bx.bl = "\xE2\x94\x94"; // └
    bx.br = "\xE2\x94\x98"; // ┘
    bx.h  = "\xE2\x94\x80"; // ─
    bx.v  = "\xE2\x94\x82"; // │
    bx.lj = "\xE2\x94\x9C"; // ├
    bx.rj = "\xE2\x94\xA4"; // ┤
    return bx;
}

string maybeAsciiBoxes(string text) {
    if (useUnicodeBoxes())
        return text;
    // Byte-level UTF-8 box drawing → ASCII (avoid source-level Unicode glyphs here).
    enum utl = "\xE2\x94\x8C";
    enum utr = "\xE2\x94\x90";
    enum ubl = "\xE2\x94\x94";
    enum ubr = "\xE2\x94\x98";
    enum uh  = "\xE2\x94\x80";
    enum uv  = "\xE2\x94\x82";
    enum ulj = "\xE2\x94\x9C";
    enum urj = "\xE2\x94\xA4";
    return text
        .replace(utl, "+").replace(utr, "+")
        .replace(ubl, "+").replace(ubr, "+")
        .replace(ulj, "+").replace(urj, "+")
        .replace(uv, "|").replace(uh, "-");
}

string dashEm() {
    return useUnicodeBoxes() ? "\xE2\x80\x94" : "--"; // —
}

string arrowRight() {
    return useUnicodeBoxes() ? "\xE2\x86\x92" : "->"; // →
}
