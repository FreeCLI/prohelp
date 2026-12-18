module prohelp.pager;

import prohelp.optsyntax : displayFlags;
import prohelp.termout;
import std.string;
import std.conv;
import std.array;
import std.algorithm;
import prohelp.parser;
import prohelp.renderer;
import prohelp.clipboard;
import prohelp.console;
import prohelp.tuiinput;

public class TUIState {
    Command cmd;
    Section activeSection;
    string[] path;
    string localeCode;

    // Viewport bounds
    int width;
    int height;

    // Search query
    string searchQuery = "";
    bool searchFocused = false;

    // List navigation
    int selectedIndex = 0;
    string[] filteredItemNames;
    bool isDrilledDown = false;

    // Scroll offset
    int scrollOffset = 0;

    // Highlight / Selection
    bool highlightMode = false;
    int selectStartRow = -1, selectStartCol = -1;
    int selectEndRow = -1, selectEndCol = -1;

    // Terminal virtual screen buffer for copy-parsing
    char[][] screenBuffer;

    this(Command cmd, string localeCode) {
        this.cmd = cmd;
        this.localeCode = localeCode;
        
        // Initial setup at root level
        auto rootSec = new Section();
        rootSec.name = cmd.name;
        rootSec.summary = cmd.summary;
        rootSec.content = cmd.description;
        rootSec.subsections = cmd.sections;
        this.activeSection = rootSec;
        
        updateTerminalSize();
    }

    void updateTerminalSize() {
        getTerminalSize(width, height);
        
        // Resize screen buffer
        screenBuffer = new char[][](height);
        foreach (i; 0 .. height) {
            screenBuffer[i] = new char[](width);
            screenBuffer[i][] = ' ';
        }
    }

    void clearScreenBuffer() {
        foreach (row; 0 .. height) {
            screenBuffer[row][] = ' ';
        }
    }
}

// Starts the full-screen human TUI browser (single-pane fallback).
public void launchInteractiveTUI(Command cmd, string[] initialPath, string localeCode) {
    prepareConsoleOutput();
    TUIState state = new TUIState(cmd, localeCode);

    // Drill down to initial path if provided
    if (initialPath.length > 0) {
        Section cur = state.activeSection;
        foreach (p; initialPath) {
            bool found = false;
            foreach (sub; cur.subsections) {
                if (sub.name == p) {
                    state.activeSection = sub;
                    state.path ~= p;
                    cur = sub;
                    found = true;
                    break;
                }
            }
            if (!found) break;
        }
    }

    runRawSession({
        bool running = true;
        state.updateTerminalSize();
        while (running) {
            renderTUIFrame(state);
            running = processKeyboardInput(state);
        }
    });
}

private void renderTUIFrame(TUIState state) {
    state.updateTerminalSize();
    state.clearScreenBuffer();
    auto bx = boxChars();

    auto sb = appender!string();
    // Clear viewport using terminal sequences
    sb.put("\033[2J\033[H");

    // 1. Header Row
    string hierarchy = state.cmd.name;
    if (state.path.length > 0) hierarchy ~= " > " ~ state.path.join(" > ");
    hierarchy ~= " (Locale: " ~ state.localeCode ~ ")";
    string header = " " ~ hierarchy ~ " ";
    int headPad = state.width - 2 - cast(int)header.length;
    if (headPad < 0) headPad = 0;
    string headerLine = bx.tl ~ header ~ replicate(bx.h, headPad) ~ bx.tr;
    sb.put("\033[2m" ~ headerLine ~ "\033[0m\n");
    
    // Copy header text into screen buffer
    string rawHeader = stripStyles(headerLine);
    foreach (col; 0 .. min(state.width, rawHeader.length)) {
        state.screenBuffer[0][col] = rawHeader[col];
    }

    // 2. Search / Filter bar
    string focusIndicator = state.searchFocused ? "<color=cyan>█</>" : " ";
    string searchBox = " Search: [ " ~ state.searchQuery ~ focusIndicator ~ replicate(" ", max(0, state.width - 15 - cast(int)state.searchQuery.length)) ~ " ]";
    sb.put(parseColors(searchBox ~ "\n", true));
    string rawSearch = stripStyles(searchBox);
    foreach (col; 0 .. min(state.width, rawSearch.length)) {
        state.screenBuffer[1][col] = rawSearch[col];
    }

    // Divider
    string div = bx.lj ~ replicate(bx.h, state.width - 2) ~ bx.rj;
    sb.put("\033[2m" ~ div ~ "\033[0m\n");
    foreach (col; 0 .. min(state.width, div.length)) {
        state.screenBuffer[2][col] = div[col];
    }

    // 3. Compile Content List
    string[] items;
    state.filteredItemNames = [];

    // Filter subsections
    foreach (sub; state.activeSection.subsections) {
        if (state.searchQuery.length == 0 || sub.name.toLower().indexOf(state.searchQuery.toLower()) != -1) {
            state.filteredItemNames ~= sub.name;
            items ~= "  <color=green>section</>  <color=bold>" ~ sub.name ~ "</>" ~ replicate(" ", max(1, 15 - cast(int)sub.name.length)) ~ "<color=dim>" ~ sub.summary ~ "</>";
        }
    }
    // Filter options
    foreach (opt; state.activeSection.options) {
        string flagsStr = displayFlags(opt.flags);
        if (state.searchQuery.length == 0 || flagsStr.toLower().indexOf(state.searchQuery.toLower()) != -1 || opt.description.toLower().indexOf(state.searchQuery.toLower()) != -1) {
            state.filteredItemNames ~= flagsStr;
            string tier = opt.dominance == "high" ? "<color=cyan>high</>" : (opt.dominance == "low" ? "<color=dim>low</>" : "med ");
            items ~= "  " ~ tier ~ "  <color=yellow>" ~ flagsStr ~ "</>" ~ replicate(" ", max(1, 20 - cast(int)flagsStr.length)) ~ "<color=dim>" ~ opt.description ~ "</>";
        }
    }

    // Clamping selection index
    if (state.selectedIndex >= items.length) {
        state.selectedIndex = max(0, cast(int)items.length - 1);
    }

    // Print content area
    int contentAreaHeight = state.height - 6; // header(1), search(1), div(1), footer(2), border(1)
    
    foreach (i; 0 .. contentAreaHeight) {
        int itemIdx = i + state.scrollOffset;
        string line;
        
        if (itemIdx < items.length) {
            bool isSelected = (itemIdx == state.selectedIndex);
            string prefix = isSelected ? "\033[1;36m█\033[0m" : " ";
            line = prefix ~ " " ~ items[itemIdx];
        } else {
            line = "  "; // Empty row spacer
        }

        // Pad line to viewport width
        string rawLine = stripStyles(line);
        int pad = state.width - 1 - cast(int)rawLine.length;
        if (pad < 0) pad = 0;
        
        string fullLine = line ~ replicate(" ", pad) ~ "\033[2m" ~ bx.v ~ "\033[0m";
        sb.put(parseColors(fullLine ~ "\n", true));

        // Copy raw characters to virtual screen buffer
        string cleanLine = stripStyles(fullLine);
        foreach (col; 0 .. min(state.width, cleanLine.length)) {
            state.screenBuffer[3 + i][col] = cleanLine[col];
        }
    }

    // 4. Divider and Footer
    string bottomDiv = bx.lj ~ replicate(bx.h, state.width - 2) ~ bx.rj;
    sb.put("\033[2m" ~ bottomDiv ~ "\033[0m\n");
    foreach (col; 0 .. min(state.width, bottomDiv.length)) {
        state.screenBuffer[state.height - 2][col] = bottomDiv[col];
    }

    // Footer guides
    string hToggle = state.highlightMode ? "<color=red>[Highlight: ON]</>" : "<color=green>[Highlight: OFF]</>";
    string footer = " [Arrows] Move  [Shift/v] Highlight  " ~ hToggle ~ "  [Ctrl+F] Find  [Ctrl+Esc] Exit";
    int footPad = state.width - 2 - cast(int)stripStyles(footer).length;
    if (footPad < 0) footPad = 0;
    string footerLine = bx.bl ~ footer ~ replicate(bx.h, footPad) ~ bx.br;
    sb.put(parseColors(footerLine, true));
    
    string rawFooter = stripStyles(footerLine);
    foreach (col; 0 .. min(state.width, rawFooter.length)) {
        state.screenBuffer[state.height - 1][col] = rawFooter[col];
    }

    // If Highlight Mode is active, we apply visual overlays on screen buffer using ANSI sequences
    if (state.highlightMode && state.selectStartRow != -1) {
        // Draw frame with color replacements manually (we print the output, but in this case, 
        // we can redraw highlighted selection lines using standard terminal VT cursor sequences).
        write(maybeAsciiBoxes(sb.data));
        stdout.flush();

        // Overlay the inverted rectangle
        int rStart = min(state.selectStartRow, state.selectEndRow);
        int rEnd = max(state.selectStartRow, state.selectEndRow);
        int cStart = min(state.selectStartCol, state.selectEndCol);
        int cEnd = max(state.selectStartCol, state.selectEndCol);

        for (int r = rStart; r <= rEnd; r++) {
            if (r < 0 || r >= state.height) continue;
            // ANSI cursor reposition (1-indexed)
            writef("\033[%d;%dH\033[7m", r + 1, cStart + 1);
            
            // Print selected characters
            int span = cEnd - cStart + 1;
            if (span > 0 && cStart + span <= state.width) {
                write(cast(string)state.screenBuffer[r][cStart .. cStart + span]);
            }
            write("\033[27m"); // turn off invert
        }
        stdout.flush();
    } else {
        // Flat output
        write(maybeAsciiBoxes(sb.data));
        stdout.flush();
    }
}

// Dynamic parser to extract formatted Markdown from grid cells
private string extractMarkdownFromBuffer(TUIState state) {
    int rStart = min(state.selectStartRow, state.selectEndRow);
    int rEnd = max(state.selectStartRow, state.selectEndRow);
    int cStart = min(state.selectStartCol, state.selectEndCol);
    int cEnd = max(state.selectStartCol, state.selectEndCol);

    auto md = appender!string();
    md.put("```markdown\n");

    for (int r = rStart; r <= rEnd; r++) {
        if (r < 0 || r >= state.height) continue;
        string line = cast(string)state.screenBuffer[r][cStart .. min(state.width, cEnd + 1)];
        line = line.stripRight();
        
        // Clean up UI borders
        auto bx = boxChars();
        line = line.replace("┌", "").replace("┐", "").replace("└", "").replace("┘", "")
                   .replace("├", "").replace("┤", "").replace("│", "").replace("─", "")
                   .replace(bx.tl, "").replace(bx.tr, "").replace(bx.bl, "").replace(bx.br, "")
                   .replace(bx.lj, "").replace(bx.rj, "").replace(bx.v, "");
        // Horizontal ASCII "-" is also prose; leave content hyphens intact.
        // Unicode box horizontals are stripped above.
        
        if (line.strip().length > 0) {
            md.put(line ~ "\n");
        }
    }
    md.put("```\n");
    return md.data;
}

private bool processKeyboardInput(TUIState state) {
    auto keys = pollKeyBatch();
    if (!keys.length)
        return true;
    foreach (key; keys) {
        if (!applyPagerKey(state, key))
            return false;
    }
    return true;
}

private bool applyPagerKey(TUIState state, Key key) {
    switch (key.code) {
        case KeyCode.none:
            return true;
        case KeyCode.highlightToggle:
            state.highlightMode = !state.highlightMode;
            if (state.highlightMode) {
                state.selectStartRow = state.selectedIndex + 3 - state.scrollOffset;
                state.selectStartCol = 4;
                state.selectEndRow = state.selectStartRow;
                state.selectEndCol = state.width - 4;
            } else {
                state.selectStartRow = -1;
            }
            return true;
        case KeyCode.ctrlEsc:
            return false;
        case KeyCode.ctrlC:
            version (Windows) {
                if (state.highlightMode && state.selectStartRow != -1)
                    copyToClipboard(extractMarkdownFromBuffer(state));
                return true;
            } else {
                if (state.highlightMode && state.selectStartRow != -1) {
                    copyToClipboard(extractMarkdownFromBuffer(state));
                    return true;
                }
                return false;
            }
        case KeyCode.ctrlF:
            state.searchFocused = true;
            state.searchQuery = "";
            state.highlightMode = false;
            return true;
        case KeyCode.up:
            if (state.highlightMode)
                state.selectEndRow = max(0, state.selectEndRow - 1);
            else if (state.selectedIndex > 0)
                state.selectedIndex--;
            return true;
        case KeyCode.down:
            if (state.highlightMode)
                state.selectEndRow = min(state.height - 1, state.selectEndRow + 1);
            else
                state.selectedIndex++;
            return true;
        case KeyCode.left:
            if (state.highlightMode)
                state.selectEndCol = max(0, state.selectEndCol - 1);
            return true;
        case KeyCode.right:
            if (state.highlightMode)
                state.selectEndCol = min(state.width - 1, state.selectEndCol + 1);
            return true;
        case KeyCode.escape:
            if (state.highlightMode) {
                state.highlightMode = false;
                state.selectStartRow = -1;
            } else if (state.searchQuery.length > 0) {
                state.searchQuery = "";
            } else if (state.path.length > 0) {
                popPagerLevel(state);
                version (Posix)
                    state.selectedIndex = 0;
            }
            return true;
        case KeyCode.enter:
            if (!state.highlightMode)
                drillPager(state);
            return true;
        case KeyCode.backspace:
            if (!state.highlightMode && state.searchQuery.length > 0)
                state.searchQuery = state.searchQuery[0 .. $ - 1];
            return true;
        case KeyCode.character:
            version (Posix) {
                if (key.ch == 'q' && !state.highlightMode)
                    return false;
            }
            if (state.highlightMode)
                return true;
            if (key.ch >= 32 && key.ch < 127)
                state.searchQuery ~= key.ch.to!string;
            return true;
        default:
            return true;
    }
}

private void popPagerLevel(TUIState state) {
    state.path.popBack();
    state.activeSection = state.cmd.findSection(state.path);
    if (state.activeSection is null) {
        auto rootSec = new Section();
        rootSec.name = state.cmd.name;
        rootSec.summary = state.cmd.summary;
        rootSec.content = state.cmd.description;
        rootSec.subsections = state.cmd.sections;
        state.activeSection = rootSec;
    }
}

private void drillPager(TUIState state) {
    if (state.selectedIndex >= state.filteredItemNames.length)
        return;
    string selectName = state.filteredItemNames[state.selectedIndex];
    foreach (sub; state.activeSection.subsections) {
        if (sub.name == selectName) {
            state.path ~= sub.name;
            state.activeSection = sub;
            state.selectedIndex = 0;
            state.searchQuery = "";
            break;
        }
    }
}
