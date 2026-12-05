module prohelp.locale;

import std.string;
import std.process;
import std.algorithm;

version(Windows) {
    import core.sys.windows.windows;
    
    // Explicit Win32 binding to GetUserDefaultLocaleName for safety in D compilers
    extern(Windows) int GetUserDefaultLocaleName(wchar* lpLocaleName, int cchLocaleName);
}

public string getSystemLocale() {
    string locale = "en";

    version(Windows) {
        wchar[85] buffer;
        int len = GetUserDefaultLocaleName(buffer.ptr, 85);
        if (len > 1) {
            import std.utf : toUTF8;
            // slice to length minus the null terminator
            string full = toUTF8(buffer[0 .. len - 1]);
            locale = full.strip().toLower().replace("_", "-");
        }
    } else {
        // POSIX standard locale checks
        string lang = environment.get("LC_ALL", 
            environment.get("LC_MESSAGES", 
            environment.get("LANG", "")));
            
        if (lang.length > 0) {
            // Strip any charset encodings e.g., de_DE.UTF-8 -> de_DE
            ptrdiff_t dotIdx = lang.indexOf('.');
            if (dotIdx != -1) {
                lang = lang[0 .. dotIdx];
            }
            // Strip modifier suffixes e.g., en_US@euro -> en_US
            ptrdiff_t atIdx = lang.indexOf('@');
            if (atIdx != -1) {
                lang = lang[0 .. atIdx];
            }
            locale = lang.replace("_", "-").toLower();
        }
    }

    return locale;
}

/// `de`, `en-US`, `en_us`, and hyphenless `enus` become a lowercase tag.
/// `enus` becomes `en-us`. Tags that already contain `-` or `_` keep their subtags.
string normalizeLocaleCode(string raw) {
    auto s = raw.strip().toLower().replace("_", "-");
    if (!s.canFind('-') && s.length == 4 && allAlpha(s))
        return s[0 .. 2] ~ "-" ~ s[2 .. $];
    return s;
}

/**
 * Shape of a language tag: ISO 639 primary (`de`, `eng`), a tag with `-` or
 * `_` (`en-US`, `zh-Hant`), or a 4-letter hyphenless form (`enus`).
 * Reserved help modes are filtered by the caller. `text` and `pane` match
 * the 4-letter shape, so they must be rejected as modes before this is used
 * as a hint.
 */
bool looksLikeLanguageCode(string raw) {
    auto s = raw.strip().toLower().replace("_", "-");
    if (!s.length)
        return false;
    if (s.length == 2 || s.length == 3)
        return allAlpha(s);
    if (s.canFind('-')) {
        auto parts = s.split('-');
        if (parts.length < 2)
            return false;
        if (parts[0].length < 2 || parts[0].length > 3 || !allAlpha(parts[0]))
            return false;
        foreach (p; parts[1 .. $]) {
            if (p.length < 2 || p.length > 8 || !allAlphaNum(p))
                return false;
        }
        return true;
    }
    if (s.length == 4 && allAlpha(s))
        return true;
    return false;
}

/**
 * `-lang` wins over the OS locale, then English.
 * `en` and `en-US` resolve to English when the document has no finer tag.
 * A primary subtag matches (`de-DE` matches a document locale `de`).
 * `warnFallback` is set only for an explicit `-lang` whose language is absent.
 */
string resolveHelpLocale(string requested, string[] documentLocales, bool explicitRequest, out bool warnFallback) {
    warnFallback = false;
    if (!requested.length)
        return "en";
    auto n = normalizeLocaleCode(requested);
    if (n == "en" || localeListed(n, documentLocales))
        return n;
    if (n.startsWith("en-"))
        return "en";
    auto primary = n.split("-")[0];
    if (primary != n && (primary == "en" || localeListed(primary, documentLocales)))
        return primary;
    if (explicitRequest)
        warnFallback = true;
    return "en";
}

private bool localeListed(string code, string[] documentLocales) {
    foreach (l; documentLocales) {
        if (l.toLower() == code)
            return true;
    }
    return false;
}

private bool allAlpha(string s) {
    if (!s.length)
        return false;
    foreach (char c; s) {
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')))
            return false;
    }
    return true;
}

/**
 * CH-29 / IL-3 shape check for `-lang`.
 * Accepts BCP 47, POSIX underscores, and hyphenless codes.
 * A `.codeset` or `@modifier` is rejected (`problem` is `"codeset"`).
 * Any other malformed token sets `problem` to `"shape"`.
 * Registered-subtag checks are not done here: prohelp does not ship the
 * IANA registry. A well-formed code the document lacks falls back (CH-29).
 */
bool acceptOutputLangCode(string raw, out string problem) {
    problem = "";
    auto s = raw.strip();
    if (!s.length) {
        problem = "shape";
        return false;
    }
    if (s.canFind('.') || s.canFind('@')) {
        problem = "codeset";
        return false;
    }
    foreach (char c; s) {
        bool alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        bool digit = c >= '0' && c <= '9';
        if (!alpha && !digit && c != '-' && c != '_') {
            problem = "shape";
            return false;
        }
    }
    if (s.canFind('-') || s.canFind('_')) {
        auto parts = s.replace("_", "-").split("-");
        if (parts.length < 2 || parts.length > 3) {
            problem = "shape";
            return false;
        }
        if (!isAlphaLen(parts[0], 2, 3)) {
            problem = "shape";
            return false;
        }
        if (parts.length == 2) {
            if (!(isAlphaLen(parts[1], 4, 4) || isRegionPart(parts[1]))) {
                problem = "shape";
                return false;
            }
            return true;
        }
        if (!isAlphaLen(parts[1], 4, 4) || !isRegionPart(parts[2])) {
            problem = "shape";
            return false;
        }
        return true;
    }
    string alpha = s;
    if (s.length >= 3 && isDigits(s[$ - 3 .. $]))
        alpha = s[0 .. $ - 3];
    if (!alpha.length || !isAlphaLen(alpha, 2, 9)) {
        problem = "shape";
        return false;
    }
    switch (alpha.length) {
        case 2: .. case 9:
            return true;
        default:
            problem = "shape";
            return false;
    }
}

private bool isAlphaLen(string s, size_t lo, size_t hi) {
    return s.length >= lo && s.length <= hi && allAlpha(s);
}

private bool isRegionPart(string s) {
    if (s.length == 2 && allAlpha(s))
        return true;
    return s.length == 3 && isDigits(s);
}

private bool isDigits(string s) {
    if (!s.length)
        return false;
    foreach (char c; s) {
        if (c < '0' || c > '9')
            return false;
    }
    return true;
}

private bool allAlphaNum(string s) {
    if (!s.length)
        return false;
    foreach (char c; s) {
        bool alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        bool digit = c >= '0' && c <= '9';
        if (!alpha && !digit)
            return false;
    }
    return true;
}

unittest {
    assert(normalizeLocaleCode("de") == "de");
    assert(normalizeLocaleCode("EN-us") == "en-us");
    assert(normalizeLocaleCode("en_US") == "en-us");
    assert(normalizeLocaleCode("enus") == "en-us");
    assert(looksLikeLanguageCode("de"));
    assert(looksLikeLanguageCode("en-US"));
    assert(looksLikeLanguageCode("en_us"));
    assert(looksLikeLanguageCode("enus"));
    assert(!looksLikeLanguageCode("i"));
    assert(!looksLikeLanguageCode("interact"));
    assert(!looksLikeLanguageCode("interactive"));

    bool warn;
    assert(resolveHelpLocale("de", ["de", "es"], true, warn) == "de" && !warn);
    assert(resolveHelpLocale("de-DE", ["de"], true, warn) == "de" && !warn);
    assert(resolveHelpLocale("en-US", ["de"], true, warn) == "en" && !warn);
    assert(resolveHelpLocale("enus", ["de"], true, warn) == "en" && !warn);
    assert(resolveHelpLocale("fr", ["de"], true, warn) == "en" && warn);
    warn = true;
    assert(resolveHelpLocale("fr", ["de"], false, warn) == "en" && !warn);

    string problem;
    assert(acceptOutputLangCode("de", problem));
    assert(acceptOutputLangCode("en-US", problem));
    assert(acceptOutputLangCode("en_us", problem));
    assert(acceptOutputLangCode("enus", problem));
    assert(acceptOutputLangCode("zh-Hant", problem));
    assert(acceptOutputLangCode("es419", problem));
    assert(acceptOutputLangCode("tlh", problem));
    assert(!acceptOutputLangCode("en_US.UTF-8", problem) && problem == "codeset");
    assert(!acceptOutputLangCode("de_DE@euro", problem) && problem == "codeset");
    assert(!acceptOutputLangCode("xx!", problem) && problem == "shape");
    assert(!acceptOutputLangCode("", problem));
}
