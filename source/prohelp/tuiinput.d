module prohelp.tuiinput;

import prohelp.console;

import prohelp.termout;

version (Windows) {
    import core.sys.windows.windows;
} else {
    import core.sys.posix.termios;
    import core.sys.posix.unistd;
}

/**
 * Raw-mode keys shared by the single-pane viewer and the topic-window viewer.
 *
 * arsd.terminal (arsd-official ~>12, BSL-1.0) already sits under prohelp-cli.
 * It is not used here. The readers below already match this program's keys,
 * and a second raw-mode owner would not remove the console UTF-8 setup.
 * See the nested-windows page in the docs.
 */

enum KeyCode {
    none,
    up,
    down,
    left,
    right,
    enter,
    escape,
    backspace,
    tab,
    backtab,
    ctrlEsc,
    ctrlC,
    ctrlF,
    highlightToggle,
    character
}

struct Key {
    KeyCode code;
    dchar ch;
}

version (Posix) {
    private termios originalTermios;
    private bool termiosSaved = false;

    extern (C) void restoreTerminalPOSIX() {
        if (termiosSaved)
            tcsetattr(STDIN_FILENO, TCSANOW, &originalTermios);
    }
}

void runRawSession(void delegate() loop) {
    prepareConsoleOutput();
    version (Windows) {
        HANDLE hInput = GetStdHandle(STD_INPUT_HANDLE);
        HANDLE hOutput = GetStdHandle(STD_OUTPUT_HANDLE);
        DWORD origInputMode, origOutputMode;
        GetConsoleMode(hInput, &origInputMode);
        GetConsoleMode(hOutput, &origOutputMode);

        SetConsoleMode(hInput, origInputMode & ~(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT));
        SetConsoleMode(hOutput, origOutputMode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);

        scope (exit) {
            SetConsoleMode(hInput, origInputMode);
            SetConsoleMode(hOutput, origOutputMode);
            write("\033[2J\033[H");
            stdout.flush();
        }
        loop();
    } else {
        termios raw;
        tcgetattr(STDIN_FILENO, &originalTermios);
        termiosSaved = true;
        raw = originalTermios;
        raw.c_lflag &= ~(ICANON | ECHO | ISIG);
        tcsetattr(STDIN_FILENO, TCSANOW, &raw);
        scope (exit) {
            restoreTerminalPOSIX();
            write("\033[2J\033[H");
            stdout.flush();
        }
        loop();
    }
}

/// One console read. Windows may return several keys. Shift stops the batch,
/// matching the single-pane viewer, which returns as soon as Shift is seen.
Key[] pollKeyBatch() {
    version (Windows) {
        enum ushort VK_TAB_LOCAL = 0x09;
        enum uint SHIFT_PRESSED_LOCAL = 0x0010;

        HANDLE hInput = GetStdHandle(STD_INPUT_HANDLE);
        INPUT_RECORD[128] records;
        DWORD read;
        Key[] keys;
        if (!ReadConsoleInputW(hInput, records.ptr, 128, &read))
            return keys;
        foreach (i; 0 .. read) {
            if (records[i].EventType != KEY_EVENT)
                continue;
            auto keyEvent = records[i].Event.KeyEvent;
            WORD vk = keyEvent.wVirtualKeyCode;
            DWORD ctrl = keyEvent.dwControlKeyState;
            if (vk == VK_SHIFT) {
                if (!keyEvent.bKeyDown)
                    keys ~= Key(KeyCode.highlightToggle);
                return keys;
            }
            if (!keyEvent.bKeyDown)
                continue;
            bool control = (ctrl & (LEFT_CTRL_PRESSED | RIGHT_CTRL_PRESSED)) != 0;
            bool shift = (ctrl & SHIFT_PRESSED_LOCAL) != 0;
            if (vk == VK_ESCAPE && control) {
                keys ~= Key(KeyCode.ctrlEsc);
                continue;
            }
            if (vk == 'C' && control) {
                keys ~= Key(KeyCode.ctrlC);
                continue;
            }
            if (vk == 'F' && control) {
                keys ~= Key(KeyCode.ctrlF);
                continue;
            }
            if (vk == VK_TAB_LOCAL) {
                keys ~= Key(shift ? KeyCode.backtab : KeyCode.tab);
                continue;
            }
            if (vk == VK_UP) {
                keys ~= Key(KeyCode.up);
                continue;
            }
            if (vk == VK_DOWN) {
                keys ~= Key(KeyCode.down);
                continue;
            }
            if (vk == VK_LEFT) {
                keys ~= Key(KeyCode.left);
                continue;
            }
            if (vk == VK_RIGHT) {
                keys ~= Key(KeyCode.right);
                continue;
            }
            if (vk == VK_ESCAPE) {
                keys ~= Key(KeyCode.escape);
                continue;
            }
            if (vk == VK_RETURN) {
                keys ~= Key(KeyCode.enter);
                continue;
            }
            if (vk == VK_BACK) {
                keys ~= Key(KeyCode.backspace);
                continue;
            }
            wchar ch = keyEvent.uChar.UnicodeChar;
            if (ch >= 32 && ch < 127)
                keys ~= Key(KeyCode.character, ch);
        }
        return keys;
    } else {
        char[16] buf;
        ssize_t n = read(STDIN_FILENO, buf.ptr, 16);
        if (n <= 0)
            return [];
        if (buf[0] == '\033') {
            if (n == 1)
                return [Key(KeyCode.escape)];
            if (n >= 3 && buf[1] == '[') {
                char code = buf[2];
                if (code == 'A')
                    return [Key(KeyCode.up)];
                if (code == 'B')
                    return [Key(KeyCode.down)];
                if (code == 'C')
                    return [Key(KeyCode.right)];
                if (code == 'D')
                    return [Key(KeyCode.left)];
                if (code == 'Z')
                    return [Key(KeyCode.backtab)];
            }
            return [];
        }
        if (buf[0] == 3)
            return [Key(KeyCode.ctrlC)];
        if (buf[0] == 6)
            return [Key(KeyCode.ctrlF)];
        if (buf[0] == 'v')
            return [Key(KeyCode.highlightToggle)];
        if (buf[0] == 9)
            return [Key(KeyCode.tab)];
        if (buf[0] == 10 || buf[0] == 13)
            return [Key(KeyCode.enter)];
        if (buf[0] == 127 || buf[0] == 8)
            return [Key(KeyCode.backspace)];
        if (buf[0] >= 32 && buf[0] < 127)
            return [Key(KeyCode.character, buf[0])];
        return [];
    }
}
