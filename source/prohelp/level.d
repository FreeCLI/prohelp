module prohelp.level;

import std.string;

/**
 * Intensity is the switch's own value: `-clean 2`, `-clean high`,
 * `-verbose 0`. `0` means off. A bare switch uses the tool's default level.
 *
 * A level switch takes 0 or 1 values. The next token is that value only
 * when it is in the declared set. The shared set is a digit `0` through
 * `9`, plus `low`, `med`, and `high`. `medium` is not in the set, so it
 * is an operand. A tool passes a narrower `LevelSet` to drop names or
 * digits it does not declare.
 *
 * This replaces repeated `!` (`-clean!!`) and hyphen-count intensity, and
 * it replaces modifier tokens such as `--2` and `--high`. Those spellings
 * are not levels. Whether a spelled-out path such as `-clean/level` is also
 * accepted is still open; this module does not treat it as a level.
 *
 * A caller that owns the argv cursor uses `parseLevelValue` on the next
 * token. If it returns false, that token is an operand, not a level.
 */
enum LevelName {
    none,
    low,
    med,
    high
}

struct LevelValue {
    bool numeric;
    int number;
    LevelName name;

    bool disabled() const {
        return numeric && number == 0;
    }
}

/// Which level tokens a switch declares. Defaults are the shared set.
struct LevelSet {
    bool digits = true;
    bool low = true;
    bool med = true;
    bool high = true;
}

bool parseLevelValue(string token, out LevelValue value) {
    return parseLevelValue(token, LevelSet.init, value);
}

bool parseLevelValue(string token, LevelSet allowed, out LevelValue value) {
    auto s = token.strip().toLower();
    if (!s.length)
        return false;
    if (s == "low") {
        if (!allowed.low)
            return false;
        value = LevelValue(false, 0, LevelName.low);
        return true;
    }
    if (s == "med") {
        if (!allowed.med)
            return false;
        value = LevelValue(false, 0, LevelName.med);
        return true;
    }
    if (s == "high") {
        if (!allowed.high)
            return false;
        value = LevelValue(false, 0, LevelName.high);
        return true;
    }
    if (allowed.digits && s.length == 1 && s[0] >= '0' && s[0] <= '9') {
        value = LevelValue(true, s[0] - '0', LevelName.none);
        return true;
    }
    return false;
}

unittest {
    LevelValue v;
    assert(LevelSet.init.digits && LevelSet.init.low && LevelSet.init.med && LevelSet.init.high);
    assert(parseLevelValue("2", v) && v.numeric && v.number == 2 && !v.disabled);
    assert(parseLevelValue("0", v) && v.disabled);
    assert(parseLevelValue("high", v) && v.name == LevelName.high && !v.numeric);
    assert(parseLevelValue("LOW", v) && v.name == LevelName.low);
    assert(parseLevelValue("med", v) && v.name == LevelName.med);
    assert(!parseLevelValue("medium", v));
    assert(!parseLevelValue("10", v));
    assert(!parseLevelValue("Makefile", v));
    assert(!parseLevelValue("--2", v));
    assert(!parseLevelValue("--high", v));
    assert(!parseLevelValue("-clean!!", v));
    assert(!parseLevelValue("", v));
    assert(!parseLevelValue("!", v));

    LevelSet namesOnly;
    namesOnly.digits = false;
    assert(!parseLevelValue("2", namesOnly, v));
    assert(parseLevelValue("high", namesOnly, v) && v.name == LevelName.high);

    LevelSet noMed;
    noMed.med = false;
    assert(!parseLevelValue("med", noMed, v));
    assert(!parseLevelValue("medium", noMed, v));
    assert(parseLevelValue("low", noMed, v) && v.name == LevelName.low);
    assert(parseLevelValue("1", noMed, v) && v.number == 1);
}
