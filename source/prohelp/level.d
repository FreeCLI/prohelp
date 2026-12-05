module prohelp.level;

import std.string;

/**
 * Intensity is the switch's own value: `-clean 2`, `-clean high`,
 * `-verbose 0`. `0` means off. A bare switch uses the tool's default level.
 *
 * The shared names are `low`, `med`, and `high`. `medium` is accepted as
 * `med`. Numbers are a single digit, `0` through `9`.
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

bool parseLevelValue(string token, out LevelValue value) {
    auto s = token.strip().toLower();
    if (!s.length)
        return false;
    if (s == "low") {
        value = LevelValue(false, 0, LevelName.low);
        return true;
    }
    if (s == "med" || s == "medium") {
        value = LevelValue(false, 0, LevelName.med);
        return true;
    }
    if (s == "high") {
        value = LevelValue(false, 0, LevelName.high);
        return true;
    }
    if (s.length == 1 && s[0] >= '0' && s[0] <= '9') {
        value = LevelValue(true, s[0] - '0', LevelName.none);
        return true;
    }
    return false;
}

unittest {
    LevelValue v;
    assert(parseLevelValue("2", v) && v.numeric && v.number == 2 && !v.disabled);
    assert(parseLevelValue("0", v) && v.disabled);
    assert(parseLevelValue("high", v) && v.name == LevelName.high && !v.numeric);
    assert(parseLevelValue("LOW", v) && v.name == LevelName.low);
    assert(parseLevelValue("med", v) && v.name == LevelName.med);
    assert(parseLevelValue("medium", v) && v.name == LevelName.med);
    assert(!parseLevelValue("10", v));
    assert(!parseLevelValue("Makefile", v));
    assert(!parseLevelValue("--2", v));
    assert(!parseLevelValue("--high", v));
    assert(!parseLevelValue("-clean!!", v));
    assert(!parseLevelValue("", v));
    assert(!parseLevelValue("!", v));
}
