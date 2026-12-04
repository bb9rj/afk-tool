# Roblox Multi-Window Manager — AutoHotkey v2

A small AutoHotkey v2 utility that detects multiple Roblox windows, arranges them on screen, and periodically runs a configurable sequence of mouse/keyboard actions on selected windows using a simple GUI.

The script operates entirely at the desktop/OS level: it moves and activates windows and sends normal input events (clicks and keystrokes) to them. It does not modify any program files or memory.

![AFK Tool: Settings, Default Actions and main window](screenshots/ui-preview.png)

*Left to right: the Settings dialog, the Actions dialog and the main window.*

-----------------------------------------------------------------------

## Features

**Multi-Window Detection**
- Detects Roblox windows by process name and title.
- Supports:
  - Web/desktop Roblox (`RobloxPlayerBeta.exe`)
  - Optional UWP (Microsoft Store) Roblox windows.
- Windows are processed in a stable order (sorted by window handle), so every cycle starts at the same window.

**Configurable Action Sequences**
- Runs a user-defined sequence of commands (clicks, waits, key presses, key holds) on each selected window.
- Actions are a single comma-separated string, edited at runtime in the **Actions** dialog with named presets.
- Presets can be saved, replaced and deleted (right-click a preset button). Deleted built-in presets can be brought back with **Restore**.
- Line breaks in the action text are flattened to spaces when saved, so long sequences can be written across several lines.
- Mouse clicks use a natural multi-step approach before landing on the target for reliability. `pclick` gives a precise click for small or circular targets.

**Color-Aware Commands**
- `waitcolor` / `waitnotcolor` wait until a pixel matches (or stops matching) a color, instead of using a fixed delay. A timeout just continues, so the worst case equals a fixed wait.
- `ifcolor` / `ifnotcolor` ... `endif` run or skip a block of commands depending on a pixel color, so a sequence can react to what is on screen.
- `readcolor` records a pixel's color for working out the right values.
- See [Action Command Syntax](#action-command-syntax).

**Keep-Alive Windows**
- Windows that are **not** selected to run the main sequence run the preset named **Keep alive** instead (default: `m, l, r, wait 600, click 640 114`), so idle windows are not logged out.
- It is an ordinary preset: edit the text in the Actions dialog and save it under the same name.

**Cycle Timer**
- Repeats the action sequence in cycles with a configurable delay between passes.
- Preset options: 0 seconds, 2 minutes, 5 minutes, 10 minutes. The choice is saved.

**Window Layout Modes**
- **Stack:** Shrinks and stacks all windows in a small region.
- **Tile:** Arranges windows into a grid layout.
- **Waterfall:** Cascades windows diagonally across the screen.
- Layout operations respect any active window selection.

**Window Selection**
- The Settings dialog has a **Run** checkbox per window to choose exactly which Roblox windows run the main sequence, and a **Min** checkbox per window to minimize that window after its actions.
- Click a window's name to bring it to the front for identification.
- **Save**, **All**, **None** and **Close** buttons.

**Settings Dialog**
- Web / UWP window type toggles.
- Min all (minimize after actions).
- Debug (shows a red indicator at each click position before firing).
- Click delay (ms) — adjustable for slow machines.
- Log color checks — writes every `ifcolor` / `ifnotcolor` reading to `color_log.txt`.
- Debug log level — Off, Anomalies, Summary or Full (see [Logging](#logging)).

**Big Mode**
- The ⤢ button switches the main window to a 2x, finger-friendly size (⤡ switches back). The choice is saved.

**Saved Settings**
- Presets, the last-used actions, cycle time, Web/UWP, minimize options, debug options, click delay and big mode are saved to `afk_settings.ini` next to the script. The values in `USER CONFIGURATION` are only the defaults until changed in the app.

**Responsive Stop**
- F6 stops the loop within ~250 ms regardless of how long the current wait or key hold is, and stops the running sequence immediately instead of firing the remaining commands.
- Keys held by `down` commands are released when the sequence ends or is stopped.
- Pressing F7 while the loop is already running does nothing; F6 followed by F7 resumes.

**Hotkeys**

| Key | Action |
|-----|--------|
| F7 | Start loop |
| F6 | Stop / pause loop |
| F10 | Move the GUI to the corner of the screen |

The ▶ / ❚❚ button on the main window does the same as F7 / F6. Stack, Tile and Waterfall are buttons on the main window, the debug click indicator is a Settings checkbox, and closing the main window asks for confirmation before exiting.

**Single Instance**
- Starting a second copy replaces the first, so two copies never drive the same windows.

-----------------------------------------------------------------------

## Logging

Logs are written next to the script and roll over to a `.old` file when they get large (one old copy is kept).

| File | Contents |
|------|----------|
| `error_log.txt` | Errors with timestamp and context. |
| `color_log.txt` | Pixel readings from `ifcolor`, `ifnotcolor`, `waitcolor` and `readcolor`, when **Log color checks** is on. Off by default; roughly 3 MB a day at a 2 minute cycle. |
| `debug_log.txt` | General run information, set by the **Debug log** level in Settings. |

**Debug log levels** (each level includes the ones before it):

| Level | Records |
|-------|---------|
| Off | Nothing (default). |
| Anomalies | A header at each F7 start (script version, delays, tolerances, windows found and selected, actions length and hash), then only abnormal events: `waitcolor` timeouts, invalid commands, command errors, slow or failed window activation, unusually slow turns, windows whose client size differs, and the window count changing. |
| Summary | Adds window info at the start of each turn, one line per turn (time, commands run or skipped, `if` results, `waitcolor` results, errors) and one line per pass. |
| Full | Adds every command as it runs with elapsed time and result, every `if` result, skipped commands, activation time and F6/F7 events. |

-----------------------------------------------------------------------

## User Configuration

These values are defined at the top of the script under `USER CONFIGURATION`. Once you change a setting in the app it is saved to `afk_settings.ini` and takes priority.

**Window Detection**
```
global WEB_ENABLED := true       ; Desktop Roblox (RobloxPlayerBeta.exe)
global UWP_ENABLED := false      ; Microsoft Store Roblox
```

**Default Actions**
```
global DEFAULT_KEYS := "wait 1000,click 410 460,..."
```

**Cycle Duration**
```
global SLEEP_DURATION := 120000  ; ms between cycles (120000 = 2 min)
```

**Window Behavior**
```
global MINIMIZE_AFTER_ACTIONS := false
global DEBUG_CLICKS := true
global LOG_COLOR_CHECKS := false
```

**Layout Settings**
```
global GUI_CORNER_MARGIN := 30     ; Gap between the tool window and the screen edge (F10)
global GRID_TIGHTNESS := 1.2       ; Tile grid density
global EDGE_NUDGE := 8             ; Pixel offset from screen edges
global WATERFALL_OFFSET_X := 30
global WATERFALL_OFFSET_Y := 30
global WATERFALL_WIDTH := 480
global WATERFALL_HEIGHT := 360
global TILE_WIDTH_OFFSET := 240
global TILE_HEIGHT_OFFSET := 224
global STACK_WINDOW_WIDTH := 100
global STACK_WINDOW_HEIGHT := 80
```

**Technical Constants**
```
global ACTIVATION_RETRY_MAX := 20
global ACTIVATION_RETRY_DELAY := 100   ; ms per retry
global KEY_SEND_DELAY := 100
global CLICK_PRE_DELAY := 150          ; ms between mouse move and click
global CLICK_HOLD_DELAY := 50          ; ms between mouse down and mouse up
global CLICK_POST_DELAY := 30          ; ms after click before next command
global WAITCOLOR_DEFAULT_MAX := 1500   ; waitcolor gives up after this many ms if no limit is given
global WAITCOLOR_SETTLE := 100         ; ms to pause after a waitcolor match
global COLOR_TOLERANCE := 40           ; per-channel tolerance when a color is given
global COLOR_SPREAD := 80              ; ifcolor with no color: min spread of R,G,B ...
global COLOR_MIN_BRIGHT := 120         ; ... and min brightest channel
global LOG_MAX_BYTES := 5000000        ; error_log / color_log roll over past this size
global DEBUG_LOG_MAX_BYTES := 2000000  ; debug_log rolls over past this size
global KEEPALIVE_PRESET := "Keep alive"
```

-----------------------------------------------------------------------

## Action Command Syntax

Actions are defined as a comma-separated string in the Actions dialog or `DEFAULT_KEYS`. Commands are not case sensitive for key names.

| Command | Example | Description |
|---------|---------|-------------|
| `wait N` | `wait 1000` | Sleep N milliseconds (stoppable with F6) |
| `click X Y` | `click 410 460` | Move to (X, Y) in client coords and click |
| `pclick X Y` | `pclick 664 200` | Precise click for small or circular targets: no random jitter, a longer settle before the click |
| `hold KEY MS` | `hold w 6000` | Hold key down for N ms then release |
| `down KEY` / `up KEY` | `down shift` ... `up shift` | Hold a key down across several commands (for example shift-click) |
| `waitcolor X Y RRGGBB [MS]` | `waitcolor 585 165 B3B5CC 800` | Wait until the pixel at (X, Y) is within tolerance of the color, up to MS milliseconds (default 1500). A timeout just continues. |
| `waitnotcolor X Y RRGGBB [MS]` | `waitnotcolor 340 425 83F613 1000` | Wait until the pixel is no longer that color |
| `ifcolor X Y [RRGGBB]` | `ifcolor 100 425 84F614` | Run the commands up to the matching `endif` only if the pixel matches. With no color, it matches a "colored and bright" pixel (not grey or near-black). |
| `ifnotcolor X Y [RRGGBB]` | `ifnotcolor 100 425 FF4949` | The opposite: run the block only if the pixel does not match |
| `endif` | `endif` | End of an `ifcolor` / `ifnotcolor` block |
| `readcolor X Y` | `readcolor 100 425` | Append the pixel's color to `color_log.txt` (to find the right color for a check) |
| any key | `r`, `space`, `enter` | Send that key |

Coordinates are **client coordinates** — use the "Client" values from AHK Window Spy, not Screen. Pixel colors are read from the screen, so the window must be on top; the loop activates each window first.

If a pixel cannot be read, or an `ifcolor` has bad syntax, the check counts as true. Colors match when each of R, G and B is within `COLOR_TOLERANCE` of the target.

Example sequences:
```
r,1,k,2,3,m
wait 1000,click 410 460,wait 1000
hold e 500,hold e 500,hold e 500
wait 2000,click 180 517,wait 15000,click 104 212,wait 2000,click 660 212
ifcolor 356 210,down shift,pclick 356 210,up shift,wait 1000,endif
click 585 165,waitcolor 465 420 87F714 800,click 465 420
```

**Built-in presets:** Zone, Eggs, Hatch, Mine, Key, Keep alive, Orbs. Save your own from the Actions dialog.

-----------------------------------------------------------------------

## GUI Overview

**Main GUI** (`F7, F6, F10`; the window title shows the script version)
- **▶ / ❚❚** — start or pause the loop.
- **Actions** — opens the action editor with presets and the cycle timer.
- **⤢ / ⤡** — switch between normal and big (finger-friendly) size.
- **Stack / Tile / Waterfall** — window layout operations.
- **Settings** — opens the settings dialog.
- Status line shows current state, active command, window counter, and countdown between cycles.

**Actions Dialog**
- Text box for the action command string.
- Cycle timer dropdown (00 Sec, 02 Min, 05 Min, 10 Min).
- Preset buttons: left-click to load one, right-click to delete it.
- **Save** stores the text as a named preset (asking before replacing a built-in), **Restore** brings back deleted built-in presets, **Apply** saves and uses the action text and closes the dialog, **Close** closes it without applying. The cycle time takes effect as soon as it is changed in the dropdown.

**Settings Dialog**
- Window list: **Run** checkbox per window (windows left unticked run the Keep alive preset), click a name to activate that window, **Min** checkbox per window.
- **Save / All / None / Close** buttons.
- Web / UWP toggles, Min all, Debug (click indicator), Click delay (ms).
- Log color checks and the Debug log level dropdown.

-----------------------------------------------------------------------

## Main Loop Behavior

When started (F7):

1. Detects all Roblox windows per Web/UWP settings, in handle order.
2. Maintains an active window list — auto-adds new windows unless explicitly excluded.
3. For each window:
   - Restores if minimized, activates, waits for foreground focus (with retries).
   - Runs the action sequence on active windows; runs the **Keep alive** preset on the others.
   - Optionally minimizes after actions.
4. Counts down the configured sleep duration in the status bar.
5. Repeats until F6 is pressed or the program is exited.

-----------------------------------------------------------------------

## Requirements

- AutoHotkey v2.0 or later.
- Windows OS with Roblox desktop or UWP client.

## Installation

1. Install [AutoHotkey v2](https://www.autohotkey.com/).
2. Save `afk tool 30.ahk` anywhere on your machine.
3. Double-click the `.ahk` file to run.
4. Press F7 to start and F6 to stop. Close the main window (with confirmation) to exit.

Settings and logs are created in the same folder as the script. Optionally compile to a standalone `.exe` with the AutoHotkey compiler.

-----------------------------------------------------------------------

## Disclaimer

This script runs purely at the desktop input and window-management level.  
It activates windows, moves/resizes them, and sends normal mouse/keyboard input.  
It does not modify, inspect, or hook into Roblox or any other application's memory or files.  
Use responsibly and in accordance with the terms of service of any software you run it with.

-----------------------------------------------------------------------

## License

MIT License
