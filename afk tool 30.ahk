#Requires AutoHotkey v2.0
#SingleInstance Force   ; a second copy would drive the same windows
SetWorkingDir A_ScriptDir
CoordMode("Mouse", "Client")
CoordMode("Pixel", "Client")   ; ifcolor / readcolor use the same window-relative coordinates as click
SetTitleMatchMode(2)
SetControlDelay(1)
SetWinDelay(50)
SetKeyDelay(-1)
SetMouseDelay(10)

; ====================== USER CONFIGURATION ======================
; Edit these values directly to customize behavior

; --- Window Detection ---
global WEB_ENABLED := true          ; Include web Roblox windows (RobloxPlayerBeta.exe)
global UWP_ENABLED := false         ; Include UWP Roblox windows (Microsoft Store version)

; --- Default Actions ---
global DEFAULT_KEYS := "wait 1000,click 410 460,r,1,k,2,3,m,r,m,r,m,r,m,r,l,click 410 460,wait 1000"          ; Default actions to send (comma-separated)

; --- Sleep Duration ---
global SLEEP_DURATION := 120000     ; Time between cycles in milliseconds (120000 = 2 minutes)
                                    ; Options: 0, 120000 (2 min), 300000 (5 min), 600000 (10 min)

; --- Window Behavior ---
global MINIMIZE_AFTER_ACTIONS := false  ; Minimize windows after running actions
global DEBUG_CLICKS := true             ; Show click position indicator
global LOG_COLOR_CHECKS := false        ; Write every ifcolor/ifnotcolor reading to color_log.txt (Settings > Log color checks)

; --- Layout Settings ---
global GUI_CORNER_MARGIN := 30      ; Gap between the tool window and the screen edge (F10)
global GRID_TIGHTNESS := 1.2        ; Grid layout density (lower = more rows, higher = more columns)
global EDGE_NUDGE := 8              ; Pixels to nudge windows from screen edge

; --- Waterfall Settings ---
global WATERFALL_OFFSET_X := 30     ; Horizontal spacing between cascaded windows
global WATERFALL_OFFSET_Y := 30     ; Vertical spacing between cascaded windows
global WATERFALL_WIDTH := 480       ; Width of cascaded windows
global WATERFALL_HEIGHT := 360      ; Height of cascaded windows

; --- Tile Settings ---
global TILE_WIDTH_OFFSET := 240     ; Reduce usable width by this amount for tiling
global TILE_HEIGHT_OFFSET := 224    ; Reduce usable height by this amount for tiling

; --- Stack Settings ---
global STACK_WINDOW_WIDTH := 100    ; Width of stacked windows
global STACK_WINDOW_HEIGHT := 80    ; Height of stacked windows

; ==================== TECHNICAL CONSTANTS ====================
; Don't change these unless you know what you're doing

global WINDOW_RESTORE_DELAY := 50
global WINDOW_MOVE_DELAY := 15
global WINDOW_MOVE_VERIFY_DELAY := 15
global ACTIVATION_RETRY_MAX := 20
global ACTIVATION_RETRY_DELAY := 100
global KEY_SEND_DELAY := 100
global BIG_MODE := false      ; finger-friendly (2x) main window, saved in SETTINGS_FILE
global CLICK_PRE_DELAY  := 150  ; ms between MouseMove and Click
global CLICK_POST_DELAY := 30   ; ms after Click before next command (was 150; nearly every click is followed by a wait or waitcolor anyway)
global WAITCOLOR_DEFAULT_MAX := 1500  ; waitcolor/waitnotcolor give up after this many ms when no limit is given
global WAITCOLOR_SETTLE := 100        ; ms to pause after a waitcolor match so the UI is ready for the next click
global CLICK_HOLD_DELAY := 50   ; ms between mouse down and mouse up
global COLOR_SPREAD := 80       ; ifcolor with no color: "colored" needs max minus min of R,G,B at least this...
global COLOR_MIN_BRIGHT := 120  ; ...and the brightest channel at least this (greyed-out boxes read near-black, about 54)
global COLOR_TOLERANCE := 40    ; ifcolor with a color: each of R,G,B must be within this many levels
global TOOLTIP_DURATION := 700
global LOG_MAX_BYTES := 5000000  ; error_log.txt / color_log.txt move to .old past this size (one old copy kept). Color logging is about 3 MB/day; use 500000 when not debugging
global KEEPALIVE_PRESET := "Keep alive"   ; windows not selected to run run the preset with this name (edit it like any preset)
global KEEPALIVE_DEFAULT := "m, l, r, wait 600, click 640 114"   ; built-in text, and the fallback if the preset is deleted
global SETTINGS_FILE := A_ScriptDir . "\afk_settings.ini"   ; saved presets, last actions, cycle time

; ====================== END CONFIGURATION ======================

; ---------------------- Application State ----------------------
class AppStateManager {
    __New() {
        this.isRunning := false
        this.loopAlive := false   ; true while StartLoop's loop is executing (even if paused)
        this.activeWindows := []
        this.excludedWindows := Map()
        this.selectionMade := false
        this.minimizeWindows := Map()   ; per-window "minimize after actions" flags
    }
}

; ---------------------- Globals ----------------------
global sleepOptions := Map("00 Sec", 0, "02 Min", 120000, "05 Min", 300000, "10 Min", 600000)

global mainGui, statusField, keysInput
global appState
global heldKeys := Map()   ; keys currently held by "down KEY" commands
global passNumber := 0     ; counts passes over all windows (shown in the color log)
global logWinLabel := ""   ; "win 2/5" for the window currently running actions (shown in the color log)

; --- Debug log (Settings > Debug log): debug_log.txt, general information, nothing specific to one sequence ---
; Levels, each one includes the ones before it:
;   0 Off
;   1 Anomalies  header at each start, plus anything abnormal: waitcolor timeouts, invalid commands, command errors,
;                activation that needed retries or failed, a turn much slower than that window's recent average,
;                a window whose client size differs from the first window's, the window count changing
;   2 Summary    window info at the start of each turn, one line per turn, one line per pass
;   3 Full       every command as it runs (elapsed ms, result), every if result, skipped commands, F6/F7 events
global DEBUG_LEVEL := 0
global DEBUG_LEVELS := ["Off", "Anomalies", "Summary", "Full"]
global DEBUG_LOG_MAX_BYTES := 2000000   ; debug_log.txt rolls to .old past this size (Full is large, Summary is a few KB a day)
global SCRIPT_VERSION := "30c"           ; shown in the window title and the debug log header
global turn := NewTurn()   ; counters for the current turn
global turnAvg := Map()          ; window id -> recent average turn time in ms (for the slow turn check)
global lastActivateTries := 0    ; filled in by ActivateWindow
global lastActivateMs := 0
global prevWindowCount := ""     ; Roblox window count at the previous pass
global firstClientSize := ""     ; client size of the first window this pass, the others are compared with it

; ---------------------- Utility Functions ----------------------
NewTurn() {
    return {run: 0, skipped: 0, ifRun: 0, ifSkip: 0, waitOk: 0, waitTimeout: 0, invalid: 0, errors: 0}
}

; true when each of R, G, B of pixel color c is within COLOR_TOLERANCE of want (both 0xRRGGBB)
ColorNear(c, want) {
    return Abs(((c >> 16) & 0xFF) - ((want >> 16) & 0xFF)) <= COLOR_TOLERANCE
        && Abs(((c >> 8) & 0xFF) - ((want >> 8) & 0xFF)) <= COLOR_TOLERANCE
        && Abs((c & 0xFF) - (want & 0xFF)) <= COLOR_TOLERANCE
}

; sleep in short chunks so a stop (F6) ends the wait within 250 ms
SleepWhileRunning(ms) {
    while (ms > 0 && appState.isRunning) {
        chunk := Min(ms, 250)
        Sleep(chunk)
        ms -= chunk
    }
}

LogError(context, errorObj) {
    try {
        timestamp := FormatTime(A_Now, "yyyy-MM-dd HH:mm:ss")
        msg := Format("[{}] {} - {}`n", timestamp, context, errorObj.Message)
        AppendLog("error_log.txt", msg)
    }
}

; append to a log file, rolling it to <file>.old once it passes LOG_MAX_BYTES so it cannot grow forever.
; The size is checked on the first write and every 100th after that, not on every line.
AppendLog(file, text, maxBytes := 0) {
    static writes := Map()
    n := writes.Get(file, 0)
    writes[file] := n + 1
    if (Mod(n, 100) = 0) {
        limit := maxBytes ? maxBytes : LOG_MAX_BYTES
        try {
            if (FileExist(file) && FileGetSize(file) > limit)
                FileMove(file, file . ".old", 1)
        }
    }
    try FileAppend(text, file, "UTF-8")
}

; DebugLog(level, text): write to debug_log.txt when the Debug log setting is at least that level.
; withWin = false for lines about the pass or the tool itself (no window label).
DebugLog(level, text, withWin := true) {
    if (DEBUG_LEVEL < level)
        return
    try AppendLog("debug_log.txt", Format("[{}] pass {}{}  {}`n", FormatTime(A_Now, "HH:mm:ss"), passNumber
        , (withWin && logWinLabel != "") ? " " . logWinLabel : "", text), DEBUG_LOG_MAX_BYTES)
}

; short checksum of a string, to tell whether two logs ran the same actions text
StrHash(s) {
    h := 5381
    for ch in StrSplit(s)
        h := Mod(h * 33 + Ord(ch), 0xFFFFFFFF)
    return Format("{:08X}", h)
}

; one block at each start, so a log says which settings produced it
DebugHeader() {
    if (DEBUG_LEVEL < 1)
        return
    actions := FlattenKeys(keysInput.Text)
    DebugLog(1, Format("==== START  script {}  level {}  windows {} found, {} selected  web {} uwp {}  min all {}  debug clicks {}  color log {}"
        , SCRIPT_VERSION, DEBUG_LEVELS[DEBUG_LEVEL + 1], GetRobloxWindows().Length, appState.selectionMade ? appState.activeWindows.Length : "all"
        , WEB_ENABLED, UWP_ENABLED, MINIMIZE_AFTER_ACTIONS, DEBUG_CLICKS, LOG_COLOR_CHECKS), false)
    DebugLog(1, Format("settings  click pre/hold/post {}/{}/{}  key delay {}  activation retries {} x {}  waitcolor max {} settle {}  color tolerance {} spread {} bright {}  cycle sleep {}"
        , CLICK_PRE_DELAY, CLICK_HOLD_DELAY, CLICK_POST_DELAY, KEY_SEND_DELAY, ACTIVATION_RETRY_MAX, ACTIVATION_RETRY_DELAY
        , WAITCOLOR_DEFAULT_MAX, WAITCOLOR_SETTLE, COLOR_TOLERANCE, COLOR_SPREAD, COLOR_MIN_BRIGHT, SLEEP_DURATION), false)
    DebugLog(1, Format("actions  {} chars  {} commands  hash {}", StrLen(actions), StrSplit(actions, ",").Length, StrHash(actions)), false)
    DebugLog(3, "actions text  " . actions, false)
}

; window facts at the start of a turn, and a check of its client size against the first window of the pass
DebugWindowInfo(id) {
    global firstClientSize
    if (DEBUG_LEVEL < 1)
        return
    try {
        win := "ahk_id " . id
        WinGetPos(&px, &py, &pw, &ph, win)
        WinGetClientPos(, , &cw, &ch, win)
        size := cw . "x" . ch
        state := (WinGetMinMax(win) = 1) ? "maximized" : (WinGetMinMax(win) = -1) ? "minimized" : "normal"
        DebugLog(2, Format("window  id {}  `"{}`"  {}  at {},{} {}x{}  client {}  {}  in front {}", Format("0x{:X}", id)
            , WinGetTitle(win), WinGetProcessName(win), px, py, pw, ph, size, state, WinActive(win) ? "yes" : "no"))
        if (firstClientSize = "")
            firstClientSize := size
        else if (size != firstClientSize)
            DebugLog(1, Format("SIZE MISMATCH  client {} but the first window this pass is {}", size, firstClientSize))
    } catch as err {
        LogError("DebugWindowInfo", err)
    }
}

ShowTooltipTimed(msg, dur := 0) {
    if (dur = 0)
        dur := TOOLTIP_DURATION
    ToolTip(msg)
    SetTimer(HideTooltip, -dur)   ; same function object, so a new tooltip resets the timer
}

HideTooltip() {
    ToolTip()
}

InArray(arr, val) {
    for v in arr
        if (v = val)
            return true
    return false
}

; ---------------------- Window Detection ----------------------
IsRobloxWindow(id, processName := "") {
    try {
        title := WinGetTitle("ahk_id " . id)
        if (processName = "")
            processName := WinGetProcessName("ahk_id " . id)
        
        if InStr(title, "Roblox Account Manager")
            return false
            
        if (processName = "RobloxPlayerBeta.exe")
            return true
            
        if (InStr(title, "Roblox") && StrLen(title) > 6 && !InStr(title, "Microsoft Store"))
            return true
            
        return false
    } catch as err {
        LogError("IsRobloxWindow", err)
        return false
    }
}

GetRobloxWindows() {
    allWindows := []
    seenIDs := Map()

    if (WEB_ENABLED) {
        try {
            regularWindows := WinGetList("ahk_exe RobloxPlayerBeta.exe")
            for id in regularWindows {
                if IsRobloxWindow(id, "RobloxPlayerBeta.exe") && !seenIDs.Has(id) {
                    allWindows.Push(id)
                    seenIDs[id] := true
                }
            }
        } catch as err {
            LogError("GetRobloxWindows-Web", err)
        }
    }

    if (UWP_ENABLED) {
        try {
            uwpWindows := WinGetList("Roblox")
            for id in uwpWindows {
                if IsRobloxWindow(id) && !seenIDs.Has(id) {
                    allWindows.Push(id)
                    seenIDs[id] := true
                }
            }
        } catch as err {
            LogError("GetRobloxWindows-UWP", err)
        }
    }

    ; WinGetList is z-order, and activating a window raises it, so the order would flip every cycle.
    ; Sort by handle (never changes) so every cycle starts from the same window.
    i := 2
    while (i <= allWindows.Length) {
        v := allWindows[i]
        j := i - 1
        while (j >= 1 && allWindows[j] > v) {
            allWindows[j + 1] := allWindows[j]
            j--
        }
        allWindows[j + 1] := v
        i++
    }

    return allWindows
}

GetWindowType(id) {
    try {
        if (WinGetProcessName("ahk_id " . id) = "RobloxPlayerBeta.exe")
            return "Regular"
        else
            return "UWP"
    } catch as err {
        LogError("GetWindowType", err)
        return "Unknown"
    }
}

GetWorkArea(monitor := 1) {
    MonitorGetWorkArea(monitor, &l, &t, &r, &b)
    return { left: l, top: t, width: r - l, height: b - t }
}

; restore if minimized, bring to front, and retry until it is the active window. True when active.
; Re-issues WinActivate every few tries (a single call can be swallowed while Windows is busy).
ActivateWindow(id) {
    global lastActivateTries, lastActivateMs
    win := "ahk_id " . id
    started := A_TickCount
    lastActivateTries := 0
    if (WinGetMinMax(win) = -1)
        WinRestore(win)
    loop ACTIVATION_RETRY_MAX {
        lastActivateTries := A_Index
        if (A_Index = 1 || Mod(A_Index, 5) = 0)
            WinActivate(win)
        if WinActive(win) {
            lastActivateMs := A_TickCount - started
            return true
        }
        Sleep(ACTIVATION_RETRY_DELAY)
    }
    lastActivateMs := A_TickCount - started
    return !!WinActive(win)
}

MoveExact(id, x, y, w, h, nudgeX := 0) {
    win := "ahk_id " . id
    try {
        WinMove(x, y, w, h, win)
        Sleep(WINDOW_MOVE_VERIFY_DELAY)
        WinGetPos(&ax, &ay, &aw, &ah, win)
        dx := x - ax, dy := y - ay
        if (dx || dy)
            WinMove(x + dx, y + dy, w, h, win)
        if (nudgeX)
            WinMove(x + dx - nudgeX, y + dy, w, h, win)
    } catch as err {
        LogError("MoveExact", err)
    }
}

; ---------------------- Command Processing ----------------------
ProcessCommand(cmd, winId := 0) {
    if RegExMatch(cmd, "^wait\s+(\d+)$", &m) {
        SleepWhileRunning(Integer(m[1]))
        return true
    }

    ; "waitcolor x y RRGGBB [maxMs]": poll every 50 ms until the pixel is within COLOR_TOLERANCE of RRGGBB, then continue.
    ; "waitnotcolor ...": the opposite (wait until it is no longer that color). On timeout it just continues, so the
    ; sequence behaves like a fixed wait of maxMs. Skipped inside a failed ifcolor block like any other command.
    if RegExMatch(cmd, "i)^wait(not)?color\s+(\d+)[\s,]+(\d+)\s+([0-9A-Fa-f]{6})(?:\s+(\d+))?$", &m) {
        wantGone := (m[1] != "")
        x := Integer(m[2]), y := Integer(m[3])
        want := Integer("0x" . m[4])
        maxMs := (m[5] != "") ? Integer(m[5]) : WAITCOLOR_DEFAULT_MAX
        started := A_TickCount
        matched := false
        lastRead := "??????"
        while (appState.isRunning) {
            try {
                c := Integer(PixelGetColor(x, y))
                lastRead := Format("{:06X}", c)
                hit := ColorNear(c, want)
                if (wantGone ? !hit : hit) {
                    matched := true
                    break
                }
            } catch as err {
                LogError("waitcolor", err)
                break
            }
            if (A_TickCount - started >= maxMs)
                break
            Sleep(50)
        }
        waited := A_TickCount - started
        if (matched)
            Sleep(WAITCOLOR_SETTLE)
        if (appState.isRunning) {   ; a stop (F6) ends the wait early, which is not a timeout
            if (matched) {
                turn.waitOk += 1
            } else {
                turn.waitTimeout += 1
                DebugLog(1, Format("WAITCOLOR TIMEOUT  {}  last read {} after {} ms", cmd, lastRead, waited))
            }
        }
        if (LOG_COLOR_CHECKS) {
            try AppendLog("color_log.txt", Format("[{}] pass {} {}  {} -> read {} after {} ms  {}`n"
                , FormatTime(A_Now, "HH:mm:ss"), passNumber, logWinLabel, cmd, lastRead, waited
                , matched ? "MATCH" : "TIMEOUT"))
        }
        return true
    }

    ; "readcolor x y": append the pixel's RGB and spread to color_log.txt (for picking COLOR_SPREAD / a target color)
    if RegExMatch(cmd, "i)^readcolor\s+(\d+)[\s,]+(\d+)$", &m) {
        try {
            x := Integer(m[1]), y := Integer(m[2])
            c := PixelGetColor(x, y)
            r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
            wpos := ""
            try {
                WinGetPos(&px, &py, &pw, &ph, "ahk_id " . winId)
                wpos := Format(" [win at {},{} {}x{}]", px, py, pw, ph)   ; screen position, to match a screenshot
            }
            AppendLog("color_log.txt", Format("[{}] window {}{} at {},{} = {:02X}{:02X}{:02X}  spread {}`n"
                , FormatTime(A_Now, "HH:mm:ss"), winId, wpos, x, y, r, g, b, Max(r, g, b) - Min(r, g, b)))
        } catch as err {
            LogError("readcolor", err)
            return false
        }
        return true
    }

    ; "click x y" = jittered approach; "pclick x y" = precise: tiny approach offset, longer rest (dials, sliders)
    if RegExMatch(cmd, "^(p?)click\s+(\d+)[\s,]+(\d+)$", &m) {
        precise := (m[1] = "p")
        x := Integer(m[2]), y := Integer(m[3])

        if (x < 0 || y < 0 || x > 5000 || y > 5000) {
            LogError("ValidateCoordinates", {Message: "Invalid window coords: " . x . "," . y})
            return false
        }

        if (winId && !WinActive("ahk_id " . winId)) {
            if (!ActivateWindow(winId)) {
                LogError("ProcessCommand", {Message: "Could not activate window " . winId . " for click"})
                return false
            }
        }

        if (DEBUG_CLICKS) {
            if (winId) {
                WinGetClientPos(&wx, &wy, , , "ahk_id " . winId)
                d := ShowClickIndicator(wx + x, wy + y)
                Sleep(600)
                try d.Destroy()
            }
        }

        if (precise) {
            ; glide in, nudge 3 px off so the game sees movement, then land exactly
            MouseMove(x + 3, y + 3, 4)
            Sleep(40)
            MouseMove(x, y, 2)
            Sleep(40)
        } else {
            MouseMove(Max(0, x + Random(-35, 35)), Max(0, y + Random(-35, 35)), 4)
            Sleep(40)
            MouseMove(Max(0, x + Random(-10, 10)), Max(0, y + Random(-10, 10)), 3)
            Sleep(30)
            MouseMove(x, y, 2)
        }
        MouseMove(x, y, 0)          ; instant, exact landing so nothing is still gliding
        Sleep(precise ? Max(CLICK_PRE_DELAY, 400) : CLICK_PRE_DELAY)   ; come to rest (precise waits for a slow frame)
        Click("Down")
        Sleep(precise ? Max(CLICK_HOLD_DELAY, 100) : CLICK_HOLD_DELAY)  ; hold still so press and release share one position
        Click("Up")
        Sleep(CLICK_POST_DELAY)

        return true
    }
    
    if RegExMatch(cmd, "^hold\s+(\S+)\s+(\d+)$", &m) {
        key := Trim(m[1]), duration := Integer(m[2])
        Send("{" . key . " Down}")
        SleepWhileRunning(duration)
        Send("{" . key . " Up}")
        Sleep(KEY_SEND_DELAY)
        return true
    }
    
    ; "down shift" / "up shift": hold a key across other commands (e.g. for a shift-click)
    if RegExMatch(cmd, "i)^(down|up)\s+(\S+)$", &m) {
        k := StrLower(m[2])
        try {
            if (StrLower(m[1]) = "down") {
                Send("{" . k . " Down}")
                heldKeys[k] := true
            } else {
                Send("{" . k . " Up}")
                if heldKeys.Has(k)
                    heldKeys.Delete(k)
            }
        } catch {
            return false
        }
        Sleep(KEY_SEND_DELAY)
        return true
    }

    ; anything else is a key name: r, 1, space, enter, tab, shift... (key names are not case sensitive)
    try {
        Send("{" . StrLower(cmd) . "}")
    } catch {
        return false   ; unrecognized command (e.g. malformed "click 410")
    }
    Sleep(KEY_SEND_DELAY)
    return true
}

; ifcolor x y [RRGGBB]     true when the pixel is colored and bright (not grey or dark), or within COLOR_TOLERANCE of RRGGBB
; ifnotcolor x y [RRGGBB]  the opposite
; An unreadable pixel or a malformed condition counts as true, so the group runs as it did before conditions existed.
EvalIf(cmd) {
    if !RegExMatch(cmd, "i)^if(not)?color\s+(\d+)[\s,]+(\d+)(?:\s+([0-9A-Fa-f]{6}))?$", &m) {
        LogError("EvalIf", {Message: "Invalid condition: " . cmd})
        return true
    }
    try {
        c := PixelGetColor(Integer(m[2]), Integer(m[3]))
    } catch as err {
        LogError("EvalIf", err)
        return true
    }
    r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
    if (m[4] = "") {
        hit := (Max(r, g, b) - Min(r, g, b)) >= COLOR_SPREAD && Max(r, g, b) >= COLOR_MIN_BRIGHT
    } else {
        hit := ColorNear(c, Integer("0x" . m[4]))
    }
    result := (m[1] != "") ? !hit : hit
    if (LOG_COLOR_CHECKS) {
        try AppendLog("color_log.txt", Format("[{}] pass {} {}  {} -> read {:02X}{:02X}{:02X}  spread {}  {}`n"
            , FormatTime(A_Now, "HH:mm:ss"), passNumber, logWinLabel, cmd, r, g, b, Max(r, g, b) - Min(r, g, b)
            , result ? "RUN" : "SKIP"))
    }
    return result
}

; the settings file holds one value per line, so line breaks in an action list would cut it off at the first one
FlattenKeys(s) {
    return Trim(RegExReplace(s, "\s*[\r\n]+\s*", " "))
}

; release anything left down by "down KEY" so a stopped or finished sequence never leaves a key stuck
ReleaseHeldKeys() {
    for k, _ in heldKeys
        try Send("{" . k . " Up}")
    heldKeys.Clear()
}

SendCustomKeys(winId := 0, winIndex := 0, winTotal := 0, actionsText := "") {
    global logWinLabel, turn, turnAvg
    global keysInput, statusField

    try {
        turn := NewTurn()
        turnStart := A_TickCount
        ; actionsText overrides the main list (used for keep-alive windows)
        keysText := Trim(RegExReplace((actionsText != "") ? actionsText : keysInput.Text, "[\r\n]+", " "))   ; multi-line pastes: Trim ignores newlines
        if (keysText = "")
            keysText := DEFAULT_KEYS

        keys := StrSplit(keysText, ",")
        logWinLabel := (winIndex && winTotal) ? "win " . winIndex . "/" . winTotal : "win ?"
        if (LOG_COLOR_CHECKS)
            AppendLog("color_log.txt", Format("[{}] pass {} {}  start{}`n", FormatTime(A_Now, "HH:mm:ss"), passNumber
                , logWinLabel, (actionsText != "") ? " (keep alive)" : ""))
        successCount := 0
        depth := 0      ; how many ifcolor blocks are open
        skipAt := 0     ; depth of the failed ifcolor we are skipping (0 = not skipping)

        for index, raw in keys {
            if (!appState.isRunning)   ; F6 pressed: stop here, or the remaining clicks fire with their waits skipped
                break
            cmd := Trim(raw)
            if (cmd = "")
                continue

            try {
                label := (StrLen(cmd) > 12) ? SubStr(cmd, 1, 10) . ".." : cmd
                winPart := (winIndex && winTotal) ? "Window: " . winIndex . "/" . winTotal . ", " : ""

                if RegExMatch(cmd, "i)^if(not)?color\b") {
                    depth++
                    if (skipAt > 0) {
                        turn.skipped += 1   ; nested inside a block that is already being skipped
                        DebugLog(3, "skip  " . cmd)
                    } else if (!EvalIf(cmd)) {
                        skipAt := depth
                        turn.ifSkip += 1
                        statusField.Text := winPart . "skip " . label
                        DebugLog(3, "if  " . cmd . "  -> SKIP block")
                    } else {
                        turn.ifRun += 1
                        DebugLog(3, "if  " . cmd . "  -> RUN")
                    }
                    continue
                }
                if (StrLower(cmd) = "endif") {
                    if (skipAt = depth)
                        skipAt := 0
                    if (depth > 0)
                        depth--
                    continue
                }
                if (skipAt > 0) {
                    turn.skipped += 1
                    DebugLog(3, "skip  " . cmd)
                    continue
                }

                statusField.Text := winPart . label
                cmdStart := A_TickCount
                if !ProcessCommand(cmd, winId) {
                    statusField.Text := "Warning: Invalid command at position " . index
                    LogError("SendCustomKeys", {Message: "Invalid command: " . cmd})
                    turn.invalid += 1
                    DebugLog(1, Format("INVALID COMMAND  #{}  `"{}`"", index, cmd))
                } else {
                    successCount++
                    turn.run += 1
                    DebugLog(3, Format("cmd  {}  {} ms  ok", cmd, A_TickCount - cmdStart))
                }
            } catch as err {
                LogError("SendKeys command: " . cmd, err)
                turn.errors += 1
                DebugLog(1, Format("COMMAND ERROR  `"{}`"  {}", cmd, err.Message))
            }
        }

        ReleaseHeldKeys()

        ; one line per turn, and a check against this window's recent average (not when F6 cut the turn short)
        ms := A_TickCount - turnStart
        DebugLog(2, Format("turn  {} ms  cmds {}  skipped {}  if run {} skip {}  waitcolor ok {} timeout {}  invalid {}  errors {}{}"
            , ms, turn.run, turn.skipped, turn.ifRun, turn.ifSkip, turn.waitOk, turn.waitTimeout, turn.invalid, turn.errors
            , (actionsText != "") ? "  (keep alive)" : ""))
        if (appState.isRunning && winId) {
            if (turnAvg.Has(winId)) {
                avg := turnAvg[winId]
                if (ms > avg * 1.5 && ms - avg > 3000)
                    DebugLog(1, Format("SLOW TURN  {} ms, this window's recent average is {} ms", ms, Round(avg)))
                turnAvg[winId] := avg * 0.8 + ms * 0.2
            } else {
                turnAvg[winId] := ms
            }
        }
        return successCount
    } catch as err {
        LogError("SendCustomKeys", err)
        return 0
    }
}

CalculateGridDimensions(n) {
    if (n <= 0)
        return {cols: 1, rows: 1}
    cols := Ceil(Sqrt(Max(n * GRID_TIGHTNESS, 1)))
    rows := Ceil(n / cols)
    return {cols: cols, rows: rows}
}

SetDebugClicks(val) {
    global DEBUG_CLICKS
    DEBUG_CLICKS := !!val
    SaveSetting("Debug", DEBUG_CLICKS ? 1 : 0)
}

ShowClickIndicator(sx, sy) {
    d := Gui("-Caption +AlwaysOnTop +ToolWindow")
    d.BackColor := "FF3300"
    d.Show("x" . (sx - 10) . " y" . (sy - 10) . " w20 h20 NoActivate")
    return d
}


SetWebEnabled(val) {
    global WEB_ENABLED
    WEB_ENABLED := !!val
    SaveSetting("Web", WEB_ENABLED ? 1 : 0)
    UpdateCheckboxStatus()
}
SetUwpEnabled(val) {
    global UWP_ENABLED
    UWP_ENABLED := !!val
    SaveSetting("Uwp", UWP_ENABLED ? 1 : 0)
    UpdateCheckboxStatus()
}
SetLogColors(val) {
    global LOG_COLOR_CHECKS
    LOG_COLOR_CHECKS := !!val
    SaveSetting("LogColors", LOG_COLOR_CHECKS ? 1 : 0)
}
SetDebugLevel(val) {
    global DEBUG_LEVEL
    DEBUG_LEVEL := Max(0, Min(3, Integer(val)))
    SaveSetting("DebugLevel", DEBUG_LEVEL)
}
SetMinimize(val) {
    global MINIMIZE_AFTER_ACTIONS
    MINIMIZE_AFTER_ACTIONS := !!val
    SaveSetting("MinAll", MINIMIZE_AFTER_ACTIONS ? 1 : 0)
}

SetClickPreDelay(val) {
    global CLICK_PRE_DELAY
    if (!IsInteger(val))
        return
    n := Integer(val)
    if (n >= 0) {
        CLICK_PRE_DELAY := n
        SaveSetting("ClickDelay", n)
    }
}

; ---------------------- Checkbox Status ----------------------
UpdateCheckboxStatus(*) {
    global statusField
    if (!WEB_ENABLED && !UWP_ENABLED)
        statusField.Text := "⚠ None"
    else if (WEB_ENABLED && UWP_ENABLED)
        statusField.Text := "Web+UWP"
    else if (WEB_ENABLED)
        statusField.Text := "Web"
    else
        statusField.Text := "UWP"
}

; ---------------------- Window Operations ----------------------
; Enumerate Roblox windows and add any new ones to the active list (unless the user
; unchecked them in Settings), so new windows show up in Settings and the window
; manager without waiting for F7. RunLoop calls it each pass.
; Returns every Roblox window: Stack / Tile / Waterfall act on all of them, including ones
; unchecked in Settings (those still run keep alive, so they need arranging too).
SyncNewWindows() {
    global appState
    allWindows := GetRobloxWindows()
    for id in allWindows {
        if (!InArray(appState.activeWindows, id) && !appState.excludedWindows.Has(id))
            appState.activeWindows.Push(id)
    }
    return allWindows
}

TileWindows() {
    global statusField
    statusField.Text := "Tiling windows..."

    valid := SyncNewWindows()
    if (valid.Length = 0) {
        statusField.Text := "No Roblox windows found to tile."
        return
    }

    wa := GetWorkArea(1)
    left := wa.left
    top := wa.top
    width := wa.width - TILE_WIDTH_OFFSET
    height := wa.height - TILE_HEIGHT_OFFSET
    
    grid := CalculateGridDimensions(valid.Length)
    cellW := Floor(width / grid.cols)
    cellH := Floor(height / grid.rows)
    
    r := 0, c := 0
    for i, id in valid {
        try {
            x := left + (c * cellW)
            y := top + (r * cellH)
            WinRestore("ahk_id " . id)
            Sleep(WINDOW_RESTORE_DELAY)
            MoveExact(id, x, y, cellW, cellH, EDGE_NUDGE)
            statusField.Text := "Tiling window " . i . " of " . valid.Length . "..."
            Sleep(60)
        } catch as err {
            statusField.Text := "Error tiling window " . i
            LogError("TileWindows", err)
            Sleep(200)
        }
        ; always advance so a failed window doesn't leave its cell for the next one
        c++
        if (c >= grid.cols)
            c := 0, r++
    }
    
    statusField.Text := "Tiled " . valid.Length . " windows in " . grid.cols . "x" . grid.rows . " grid"
}

ResizeAllWindows() {
    global statusField
    statusField.Text := "Stacking windows..."

    idList := SyncNewWindows()
    if (idList.Length = 0) {
        statusField.Text := "No Roblox windows found to resize."
        return
    }
    
    wa := GetWorkArea(1)
    baseX := wa.left, baseY := wa.top
    stacked := 0
    
    for id in idList {
        if (!WinExist("ahk_id " . id))
            continue
        
        try {
            WinRestore("ahk_id " . id)
            Sleep(80)
            MoveExact(id, baseX, baseY, STACK_WINDOW_WIDTH, STACK_WINDOW_HEIGHT, EDGE_NUDGE)
            stacked++
            wt := GetWindowType(id)
            statusField.Text := "Stacked " . wt . " window " . stacked . "..."
            Sleep(120)
        } catch as err {
            statusField.Text := "Error stacking window " . (stacked + 1)
            LogError("ResizeAllWindows", err)
            Sleep(250)
        }
    }
    
    statusField.Text := stacked
        ? "Stacked " . stacked . " windows at " . STACK_WINDOW_WIDTH . "x" . STACK_WINDOW_HEIGHT
        : "No windows found to stack (check Web/UWP settings)"
}

WaterfallWindows() {
    global statusField
    statusField.Text := "Waterfalling windows..."

    valid := SyncNewWindows()
    if (valid.Length = 0) {
        statusField.Text := "No Roblox windows found to waterfall."
        return
    }
    
    wa := GetWorkArea(1)
    left := wa.left, top := wa.top
    right := wa.left + wa.width
    bottom := wa.top + wa.height
    step := 0        ; position within the current cascade
    rowShift := 0    ; vertical shift applied each time the cascade restarts
    i := 0

    for id in valid {
        i++
        try {
            WinRestore("ahk_id " . id)
            Sleep(40)
            x := left + (step * WATERFALL_OFFSET_X)
            y := top + rowShift + (step * WATERFALL_OFFSET_Y)

            ; cascade would run off the right or bottom edge: restart it, shifted down a bit
            if (x + WATERFALL_WIDTH > right || y + WATERFALL_HEIGHT > bottom) {
                step := 0
                rowShift += 60
                if (top + rowShift + WATERFALL_HEIGHT > bottom)
                    rowShift := 0
                x := left
                y := top + rowShift
            }

            MoveExact(id, x, y, WATERFALL_WIDTH, WATERFALL_HEIGHT, EDGE_NUDGE)
            statusField.Text := "Waterfalled window " . i . " of " . valid.Length . "..."
            Sleep(60)
            step++
        } catch as err {
            statusField.Text := "Error waterfalling window " . i
            LogError("WaterfallWindows", err)
            Sleep(200)
        }
    }
    
    statusField.Text := "Waterfalled " . valid.Length . " windows at " 
        . WATERFALL_WIDTH . "x" . WATERFALL_HEIGHT
}

; ---------------------- Window Selector ----------------------
SaveSelection(selector, checkboxes, minBoxes, *) {
    global appState, statusField

    appState.activeWindows := []
    appState.excludedWindows := Map()
    appState.minimizeWindows := Map()

    for id, cb in checkboxes {
        if cb.Value
            appState.activeWindows.Push(id)
        else
            appState.excludedWindows[id] := true
    }

    for id, mcb in minBoxes {
        if mcb.Value
            appState.minimizeWindows[id] := true
    }

    appState.selectionMade := true
    
    statusField.Text := "Selected " . appState.activeWindows.Length . " windows for this session."
    selector.Destroy()
}

CloseSelector(selector, *) {
    selector.Destroy()
}

TryActivateWindow(id, label := "", *) {
    try {
        WinActivate("ahk_id " . id)
        ok := WinActive("ahk_id " . id)
        ShowTooltipTimed((ok ? "Activated " : "Failed ") . label)
    } catch as err {
        ShowTooltipTimed("Error activating " . label, 800)
        LogError("TryActivateWindow", err)
    }
}

SelectAllBound(checkboxes, *) {
    for _, cb in checkboxes
        cb.Value := true
}

SelectNoneBound(checkboxes, *) {
    for _, cb in checkboxes
        cb.Value := false
}

ShowSettingsGUI() {
    global appState, statusField, CLICK_PRE_DELAY

    sg := Gui("+AlwaysOnTop +ToolWindow +Border", "Settings")
    sg.SetFont("s8", "Segoe UI")

    ; --- Windows section ---
    ; column headers, each centred over its column (checkbox squares sit ~7px in from the control's left edge)
    sg.Add("Text", "x2 y6 w30 h14 Center", "Run")
    sg.Add("Text", "x162 y6 w30 h14 Center", "Min")

    idList := SyncNewWindows()
    checkboxes := Map()
    minBoxes := Map()
    y := 24, n := 1

    if (idList.Length = 0) {
        sg.Add("Text", "x10 y" . y . " w180", "No Roblox windows found.")
        y += 20
    } else {
        for , id in idList {
            name := "Win " . n, n++
            isChecked := !appState.selectionMade || InArray(appState.activeWindows, id)
            cb := sg.Add("CheckBox", "x10 y" . y . " w18 h18" . (isChecked ? " Checked" : ""), "")
            checkboxes[id] := cb
            btn := sg.Add("Button", "x30 y" . (y - 2) . " w130 h20", name)
            btn.OnEvent("Click", TryActivateWindow.Bind(id, name))
            minCbWin := sg.Add("CheckBox", "x170 y" . y . " w20 h18" . (appState.minimizeWindows.Has(id) ? " Checked" : ""), "")
            minBoxes[id] := minCbWin
            y += 21
        }
    }

    ; one compact button row: Save / All / None / Close
    saveBtn  := sg.Add("Button", "x8 y" . (y + 4) . " w44 h20 +Default", "Save")
    allBtn   := sg.Add("Button", "x56 y" . (y + 4) . " w44 h20", "All")
    noneBtn  := sg.Add("Button", "x104 y" . (y + 4) . " w44 h20", "None")
    closeBtn := sg.Add("Button", "x152 y" . (y + 4) . " w40 h20", "Close")
    saveBtn.OnEvent("Click", SaveSelection.Bind(sg, checkboxes, minBoxes))
    allBtn.OnEvent("Click", SelectAllBound.Bind(checkboxes))
    noneBtn.OnEvent("Click", SelectNoneBound.Bind(checkboxes))
    closeBtn.OnEvent("Click", (*) => sg.Destroy())
    y += 30

    ; --- Behavior: two compact rows ---
    webCb := sg.Add("CheckBox", "x10 y" . y . " w44" . (WEB_ENABLED ? " Checked" : ""), "Web")
    uwpCb := sg.Add("CheckBox", "x56 y" . y . " w46" . (UWP_ENABLED ? " Checked" : ""), "UWP")
    minCb := sg.Add("CheckBox", "x106 y" . y . " w88" . (MINIMIZE_AFTER_ACTIONS ? " Checked" : ""), "Min all")
    webCb.OnEvent("Click", (*) => SetWebEnabled(webCb.Value))
    uwpCb.OnEvent("Click", (*) => SetUwpEnabled(uwpCb.Value))
    minCb.OnEvent("Click", (*) => SetMinimize(minCb.Value))
    y += 22

    dbgCb := sg.Add("CheckBox", "x10 y" . y . " w56" . (DEBUG_CLICKS ? " Checked" : ""), "Debug")
    dbgCb.OnEvent("Click", (*) => SetDebugClicks(dbgCb.Value))
    sg.Add("Text", "x76 y" . (y + 2) . " w66", "Click delay:")
    delayEdit := sg.Add("Edit", "x142 y" . (y - 1) . " w50 h20 +Number Limit4", CLICK_PRE_DELAY)
    delayEdit.OnEvent("Change", (*) => SetClickPreDelay(delayEdit.Text))
    y += 24

    logCb := sg.Add("CheckBox", "x10 y" . y . " w182" . (LOG_COLOR_CHECKS ? " Checked" : ""), "Log color checks")
    logCb.OnEvent("Click", (*) => SetLogColors(logCb.Value))
    y += 22

    sg.Add("Text", "x10 y" . (y + 3) . " w62", "Debug log:")
    lvlDdl := sg.Add("DropDownList", "x74 y" . y . " w118 Choose" . (DEBUG_LEVEL + 1), DEBUG_LEVELS)
    lvlDdl.OnEvent("Change", (*) => SetDebugLevel(lvlDdl.Value - 1))
    y += 26

    sg.Show("w200 h" . y)
}

; ---------------------- Preset Storage ----------------------
; Custom presets, the last-used actions and the cycle time live in SETTINGS_FILE.
GetBuiltinPresets() {
    return Map(
        "Zone", "wait 1000,click 410 460,r,1,k,2,3,m,r,m,r,m,r,m,r,l,click 410 460,wait 1000",
        "Eggs", "hold e 500,hold e 500,hold e 500,hold e 500,hold e 500,hold e 500",
        "Hatch", "e,e,click 540 430,click 540 430,click 540 430",
        "Mine", "wait 1000,click 395 50,wait 1000,space,click 32 305,click 510 383,wait 1000",
        "Key", "m",
        KEEPALIVE_PRESET, KEEPALIVE_DEFAULT,
        "Orbs", "wait 2000,click 10 10,wait 500,click 180 517,wait 15000,click 104 212,wait 2000,click 660 212,wait 6000,q,wait 2000,hold w 6000,wait 500,click 180 517,wait 2000"
    )
}

LoadPresets() {
    presets := GetBuiltinPresets()
    try {
        for line in StrSplit(IniRead(SETTINGS_FILE, "Hidden"), "`n", "`r") {
            pos := InStr(line, "=")
            hiddenName := (pos > 1) ? SubStr(line, 1, pos - 1) : line
            if presets.Has(hiddenName)
                presets.Delete(hiddenName)
        }
    }
    try {
        section := IniRead(SETTINGS_FILE, "Presets")
        for line in StrSplit(section, "`n", "`r") {
            pos := InStr(line, "=")
            if (pos > 1)
                presets[SubStr(line, 1, pos - 1)] := SubStr(line, pos + 1)   ; custom overrides built-in
        }
    }
    return presets
}

; the action list for keep-alive windows: the preset named KEEPALIVE_PRESET, else the built-in text
GetKeepAliveActions() {
    presets := LoadPresets()
    return presets.Has(KEEPALIVE_PRESET) ? presets[KEEPALIVE_PRESET] : KEEPALIVE_DEFAULT
}

; names of the user's saved presets, read once (instead of one INI read per preset button)
GetCustomPresetNames() {
    names := Map()
    try {
        for line in StrSplit(IniRead(SETTINGS_FILE, "Presets"), "`n", "`r") {
            pos := InStr(line, "=")
            if (pos > 1)
                names[SubStr(line, 1, pos - 1)] := true
        }
    }
    return names
}

SaveSetting(key, value) {
    try IniWrite(value, SETTINGS_FILE, "Settings", key)
}

LoadSavedSettings() {
    global SLEEP_DURATION, BIG_MODE, WEB_ENABLED, UWP_ENABLED, MINIMIZE_AFTER_ACTIONS, DEBUG_CLICKS, LOG_COLOR_CHECKS, CLICK_PRE_DELAY, DEBUG_LEVEL
    BIG_MODE :=(IniRead(SETTINGS_FILE, "Settings", "Big", "0") = "1")
    ; the config values above are the defaults until a setting has been changed in the app
    WEB_ENABLED := (IniRead(SETTINGS_FILE, "Settings", "Web", WEB_ENABLED ? "1" : "0") = "1")
    UWP_ENABLED := (IniRead(SETTINGS_FILE, "Settings", "Uwp", UWP_ENABLED ? "1" : "0") = "1")
    MINIMIZE_AFTER_ACTIONS := (IniRead(SETTINGS_FILE, "Settings", "MinAll", MINIMIZE_AFTER_ACTIONS ? "1" : "0") = "1")
    DEBUG_CLICKS := (IniRead(SETTINGS_FILE, "Settings", "Debug", DEBUG_CLICKS ? "1" : "0") = "1")
    LOG_COLOR_CHECKS := (IniRead(SETTINGS_FILE, "Settings", "LogColors", LOG_COLOR_CHECKS ? "1" : "0") = "1")
    lvl := IniRead(SETTINGS_FILE, "Settings", "DebugLevel", "")
    if (IsInteger(lvl) && lvl >= 0 && lvl <= 3)
        DEBUG_LEVEL := Integer(lvl)
    delay := IniRead(SETTINGS_FILE, "Settings", "ClickDelay", "")
    if (IsInteger(delay) && delay >= 0)
        CLICK_PRE_DELAY := Integer(delay)
    saved := IniRead(SETTINGS_FILE, "Settings", "Sleep", "")
    if (IsInteger(saved) && saved >= 0)
        SLEEP_DURATION := Integer(saved)
}

; ---------------------- Keys Preset GUI ----------------------
ShowKeysPresetGUI(initialText := "") {
    global keysInput, statusField, sleepOptions, SLEEP_DURATION

    presetGui := Gui("+AlwaysOnTop +ToolWindow +Border", "Default Actions")
    presetGui.SetFont("s8", "Segoe UI")

    txt := presetGui.Add("Edit", "x10 y10 w240 h60", (initialText != "") ? initialText : keysInput.Text)

    presetGui.Add("Text", "x10 y77 w40", "Cycle:")
    cycleKeys := []
    for k in sleepOptions
        cycleKeys.Push(k)
    cycleDdl := presetGui.Add("DropDownList", "x60 y74 w180", cycleKeys)
    for index, key in cycleKeys
        if (sleepOptions[key] = SLEEP_DURATION)
            cycleDdl.Choose(index)
    cycleDdl.OnEvent("Change", (*) => UpdateSleepTime(cycleDdl.Text))

    presets := LoadPresets()
    customNames := GetCustomPresetNames()

    x1 := 10, x2 := 130, y := 108, w := 110, h := 22, pad := 6
    i := 0
    for name, cmd in presets {
        row := Floor(i / 2)
        col := Mod(i, 2)
        x := (col = 0) ? x1 : x2
        yPos := y + row * (h + pad)
        label := customNames.Has(name) ? name . " *" : name
        btn := presetGui.Add("Button", Format("x{} y{} w{} h{}", x, yPos, w, h), label)
        btn.OnEvent("Click", SetPreset.Bind(txt, cmd))
        btn.OnEvent("ContextMenu", DeletePreset.Bind(name, presetGui, txt))
        i++
    }

    totalRows := Ceil(presets.Count / 2)
    hintY := y + totalRows * (h + pad)
    ; divider, then one row of four utility buttons (like the Settings panel row) below the presets
    sepY := hintY + 2
    presetGui.Add("Text", Format("x10 y{} w240 h2 0x10", sepY))   ; etched divider
    btnY := sepY + 12
    bw := 54, gap := 8
    saveAs := presetGui.Add("Button", Format("x{} y{} w{} h20", 10, btnY, bw), "Save")
    restoreBtn := presetGui.Add("Button", Format("x{} y{} w{} h20", 10 + (bw + gap), btnY, bw), "Restore")
    save := presetGui.Add("Button", Format("x{} y{} w{} h20 +Default", 10 + 2 * (bw + gap), btnY, bw), "Apply")
    close := presetGui.Add("Button", Format("x{} y{} w{} h20", 10 + 3 * (bw + gap), btnY, bw), "Close")

    restoreBtn.OnEvent("Click", RestoreBuiltins.Bind(presetGui, txt))
    saveAs.OnEvent("Click", SavePresetAs.Bind(presetGui, txt))
    save.OnEvent("Click", (*) => (
        keysInput.Text := FlattenKeys(txt.Text),
        SaveSetting("Keys", keysInput.Text),
        statusField.Text := "Keys: " . keysInput.Text,
        presetGui.Destroy()
    ))
    close.OnEvent("Click", (*) => presetGui.Destroy())

    presetGui.Show(Format("w260 h{}", btnY + 20 + 10))
}

SetPreset(txtEdit, cmd, *) {
    txtEdit.Text := cmd
}

SavePresetAs(presetGui, txt, *) {
    ; own small dialog instead of InputBox so it can be owned by (and stay above) the always-on-top preset window
    dlg := Gui("+AlwaysOnTop +Owner" . presetGui.Hwnd . " +ToolWindow +Border", "Save preset")
    dlg.SetFont("s8", "Segoe UI")
    dlg.Add("Text", "x10 y10 w200", "Name for this preset:")
    nameEdit := dlg.Add("Edit", "x10 y28 w200 h20")
    okBtn := dlg.Add("Button", "x10 y58 w96 h22 Default", "OK")
    cancelBtn := dlg.Add("Button", "x114 y58 w96 h22", "Cancel")

    finish(*) {
        name := Trim(RegExReplace(nameEdit.Text, "[=\[\]]"))
        if (name = "")
            return
        text := FlattenKeys(txt.Text)

        ; same name (any capitalization) as an existing preset: reuse its spelling and confirm
        for existing, _ in LoadPresets() {
            if (StrLower(existing) = StrLower(name)) {
                name := existing
                note := GetBuiltinPresets().Has(name)
                    ? "'" . name . "' is a built-in preset. Replace it with your version?"
                    : "A saved preset named '" . name . "' already exists. Overwrite it?"
                if (MsgBox(note, "Save preset", "YesNo Owner" . dlg.Hwnd) != "Yes")
                    return
                break
            }
        }

        IniWrite(text, SETTINGS_FILE, "Presets", name)
        try IniDelete(SETTINGS_FILE, "Hidden", name)   ; saving under a deleted built-in's name brings it back
        dlg.Destroy()
        presetGui.Destroy()
        ShowKeysPresetGUI(text)
    }
    okBtn.OnEvent("Click", finish)
    cancelBtn.OnEvent("Click", (*) => dlg.Destroy())
    dlg.OnEvent("Escape", (*) => dlg.Destroy())
    dlg.OnEvent("Close", (*) => dlg.Destroy())
    dlg.Show("w220 h90")
}

DeletePreset(name, presetGui, txt, *) {
    builtin := GetBuiltinPresets().Has(name)
    prompt := "Delete preset '" . name . "'?"
    if (builtin)
        prompt .= "`n(Use 'Restore' to bring built-in presets back.)"
    if (MsgBox(prompt, "Presets", "YesNo Owner" . presetGui.Hwnd) != "Yes")
        return
    if (GetCustomPresetNames().Has(name))
        IniDelete(SETTINGS_FILE, "Presets", name)
    if (builtin)
        IniWrite("1", SETTINGS_FILE, "Hidden", name)   ; built-ins are hidden rather than removed from the script
    text := txt.Text
    presetGui.Destroy()
    ShowKeysPresetGUI(text)
}

RestoreBuiltins(presetGui, txt, *) {
    if (MsgBox("Bring back all deleted built-in presets?", "Presets", "YesNo Owner" . presetGui.Hwnd) != "Yes")
        return
    try IniDelete(SETTINGS_FILE, "Hidden")
    text := txt.Text
    presetGui.Destroy()
    ShowKeysPresetGUI(text)
}

; ---------------------- Main GUI ----------------------
LoadGUI(x := 840, y := 476) {
    global mainGui, statusField, keysInput, playButton, BIG_MODE

    ; every coordinate below is in "normal" pixels; k scales layout (and font) for finger-friendly mode
    k := BIG_MODE ? 2 : 1
    mainGui := Gui("+AlwaysOnTop +ToolWindow +E0x200 +Border", "AFK Tool " . SCRIPT_VERSION . " - F7, F6, F10")
    mainGui.SetFont(BIG_MODE ? "s14" : "s8", "Segoe UI")
    P := (x, y, w, h) => Format("x{} y{} w{} h{}", x * k, y * k, w * k, h * k)

    keysInput := { Text: IniRead(SETTINGS_FILE, "Settings", "Keys", DEFAULT_KEYS) }
    ; one toggle: shows ▶ (start, F7) when paused and ❚❚ (pause, F6) while running
    playButton := mainGui.Add("Button", P(6, 6, 46, 20), "▶")
    playButton.OnEvent("Click", (*) => (appState.isRunning ? StopLoop() : StartLoop()))
    presetButton := mainGui.Add("Button", P(56, 6, 88, 20), "Actions")
    presetButton.OnEvent("Click", (*) => ShowKeysPresetGUI())
    bigButton := mainGui.Add("Button", P(148, 6, 46, 20), BIG_MODE ? "⤡" : "⤢")   ; toggles big / finger-friendly mode
    bigButton.OnEvent("Click", ToggleBigMode)

    stackButton := mainGui.Add("Button", P(6, 30, 92, 20), "Stack")
    stackButton.OnEvent("Click", (*) => ResizeAllWindows())
    tileButton := mainGui.Add("Button", P(102, 30, 92, 20), "Tile")
    tileButton.OnEvent("Click", (*) => TileWindows())

    waterfallButton := mainGui.Add("Button", P(6, 54, 92, 20), "Waterfall")
    waterfallButton.OnEvent("Click", (*) => WaterfallWindows())
    settingsButton := mainGui.Add("Button", P(102, 54, 92, 20), "Settings")
    settingsButton.OnEvent("Click", (*) => ShowSettingsGUI())

    statusField := mainGui.Add("Text", P(6, 79, 188, 14), "Ready")

    UpdateCheckboxStatus()
    UpdatePlayButton()
    ; returning 1 keeps the window alive when the user cancels the exit prompt
    mainGui.OnEvent("Close", (*) => (CleanupAndExit(), 1))
    mainGui.Show(Format("x{} y{} w{} h{}", x, y, 200 * k, 98 * k))
}

; rebuild the main window at the other size, keeping its position and status text
ToggleBigMode(*) {
    global mainGui, statusField, BIG_MODE
    mainGui.GetPos(&x, &y)
    oldStatus := statusField.Text
    BIG_MODE := !BIG_MODE
    SaveSetting("Big", BIG_MODE)
    mainGui.Destroy()
    LoadGUI(x, y)
    statusField.Text := oldStatus
    KeepOnScreen()
}

; nudge the main window back inside the work area of the monitor it is on (e.g. after growing in a corner)
KeepOnScreen() {
    global mainGui
    mainGui.GetPos(&x, &y, &w, &h)
    mon := 1
    loop MonitorGetCount() {
        MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        if (x + w // 2 >= l && x + w // 2 < r && y + h // 2 >= t && y + h // 2 < b) {
            mon := A_Index
            break
        }
    }
    MonitorGetWorkArea(mon, &l, &t, &r, &b)
    m := GUI_CORNER_MARGIN   ; same edge margin F10 uses
    mainGui.Move(Max(l + m, Min(x, r - w - m)), Max(t + m, Min(y, b - h - m)))
}

UpdateSleepTime(selected) {
    global sleepOptions, statusField
    if (sleepOptions.Has(selected)) {
        global SLEEP_DURATION := sleepOptions[selected]
        SaveSetting("Sleep", SLEEP_DURATION)
        if (appState.isRunning)
            statusField.Text := "Sleep updated: " . selected . " (next cycle)"
        else
            statusField.Text := "Sleep set: " . selected
    }
}

; ---------------------- Main Loop ----------------------
StartLoop() {
    global statusField, appState

    if (!WEB_ENABLED && !UWP_ENABLED) {
        statusField.Text := "Error: Enable at least one window type!"
        return
    }

    ; already running, or paused but the old loop hasn't wound down yet: never start a second loop
    if (appState.loopAlive) {
        if (!appState.isRunning) {
            appState.isRunning := true   ; resume the existing loop
            DebugLog(3, "F7 resume", false)
            UpdatePlayButton()
            statusField.Text := "Status: Running..."
        }
        return
    }

    appState.loopAlive := true
    appState.isRunning := true
    UpdatePlayButton()
    statusField.Text := "Status: Running..."

    DebugHeader()
    DebugLog(3, "F7 start", false)
    try RunLoop()
    appState.loopAlive := false

    UpdatePlayButton()
    statusField.Text := "Status: Paused"
}

RunLoop() {
    global statusField, appState, passNumber, logWinLabel, prevWindowCount, firstClientSize

    while appState.isRunning {
        passNumber++
        passStart := A_TickCount
        windowsRun := 0
        firstClientSize := ""
        logWinLabel := ""
        keepAlive := ""   ; keep alive preset text, read at most once per pass
        ; auto-detect new windows and add them to the active list (unless unchecked in Settings)
        knownCount := appState.activeWindows.Length
        allWindows := SyncNewWindows()
        if (prevWindowCount != "" && allWindows.Length != prevWindowCount)
            DebugLog(1, Format("WINDOW COUNT CHANGED  {} -> {}", prevWindowCount, allWindows.Length), false)
        prevWindowCount := allWindows.Length
        if (appState.selectionMade && appState.activeWindows.Length > knownCount) {
            statusField.Text := "New window detected and added!"
            Sleep(500)
        }

        ; Remove closed windows from active list
        cleanedActive := []
        for id in appState.activeWindows {
            if (WinExist("ahk_id " . id))
                cleanedActive.Push(id)
        }
        appState.activeWindows := cleanedActive

        mainWindows := appState.activeWindows.Clone()
        total := allWindows.Length
        activeCount := mainWindows.Length

        for i, id in allWindows {
            if (!appState.isRunning)
                break
            if (!WinExist("ahk_id " . id))
                continue
                
            wt := GetWindowType(id)
            
            logWinLabel := "win " . i . "/" . total
            try {
                if ActivateWindow(id) {
                    if (lastActivateTries > 1)
                        DebugLog(1, Format("ACTIVATION SLOW  {} tries, {} ms", lastActivateTries, lastActivateMs))
                    else
                        DebugLog(3, Format("activated  {} ms", lastActivateMs))
                    DebugWindowInfo(id)
                    windowsRun++
                    if InArray(mainWindows, id) {
                        statusField.Text := "Running actions on " . i . "/" . total . " (" . wt . ")"
                        Sleep(100)
                        SendCustomKeys(id, i, total)
                    } else {
                        statusField.Text := "Keeping alive window " . i . "/" . total
                        if (keepAlive = "")
                            keepAlive := GetKeepAliveActions()
                        SendCustomKeys(id, i, total, keepAlive)
                    }
                    MinimizeIfNeeded(id)
                } else {
                    statusField.Text := "Failed to activate window " . i
                    if (LOG_COLOR_CHECKS)
                        AppendLog("color_log.txt", Format("[{}] pass {} win {}/{}  ACTIVATION FAILED`n", FormatTime(A_Now, "HH:mm:ss"), passNumber, i, total))
                    LogError("StartLoop-Activation", {Message: "Failed for ID " . id})
                    DebugLog(1, Format("ACTIVATION FAILED  {} tries, {} ms  id {}", lastActivateTries, lastActivateMs, Format("0x{:X}", id)))
                }
            } catch as err {
                LogError("StartLoop-WindowProcess", err)
                DebugLog(1, "WINDOW ERROR  " . err.Message)
            }
        }

        logWinLabel := ""
        if (!appState.isRunning) {
            DebugLog(2, Format("pass interrupted  {} of {} windows run  {} s", windowsRun, total, Round((A_TickCount - passStart) / 1000, 1)), false)
            break
        }
        DebugLog(2, Format("pass done  {} of {} windows run  {} s  next pass in {} s", windowsRun, total
            , Round((A_TickCount - passStart) / 1000, 1), Round(SLEEP_DURATION / 1000)), false)
        ShowCountdown(SLEEP_DURATION, activeCount, total)
    }
}

UpdatePlayButton() {
    global playButton, appState
    playButton.Text := appState.isRunning ? "❚❚" : "▶"
}

MoveGuiBottomRight() {
    global mainGui
    mainGui.Show("NoActivate")   ; make sure it's visible so its size can be read
    mainGui.GetPos(, , &w, &h)
    wa := GetWorkArea(1)
    mainGui.Move(wa.left + wa.width - w - GUI_CORNER_MARGIN, wa.top + wa.height - h - GUI_CORNER_MARGIN)
}

MinimizeIfNeeded(id) {
    if (!MINIMIZE_AFTER_ACTIONS && !appState.minimizeWindows.Has(id))
        return
    try {
        WinMinimize("ahk_id " . id)
        Sleep(50)
    } catch as err {
        LogError("MinimizeWindow", err)
    }
}

ShowCountdown(dur, winCount, total) {
    global statusField, appState
    start := A_TickCount
    
    while ((A_TickCount - start) < dur && appState.isRunning) {
        remain := (dur - (A_TickCount - start)) // 1000
        mins := Floor(remain / 60)
        secs := Mod(remain, 60)
        statusField.Text := Format("Processed {:d}/{:d} — waiting {:02d}:{:02d}", winCount, total, mins, secs)
        Sleep(1000)
    }
}

StopLoop() {
    global appState, statusField
    if (appState.isRunning)
        DebugLog(3, "F6 pause", false)
    appState.isRunning := false
    ReleaseHeldKeys()
    UpdatePlayButton()
    statusField.Text := "Status: Paused"
}

CleanupAndExit() {
    global appState

    if (MsgBox("Exit the AFK tool?", "Exit", "YesNo Owner" . mainGui.Hwnd) != "Yes")
        return

    appState.isRunning := false

    try ToolTip()

    ExitApp()
}

; ---------------------- Hotkeys ----------------------
F6::StopLoop()
F7::StartLoop()
F10::MoveGuiBottomRight()

; ---------------------- Run ----------------------
appState := AppStateManager()
LoadSavedSettings()
LoadGUI()

; ------------------------------------------------------------
; KEYS TO SEND — SYNTAX REFERENCE
; ------------------------------------------------------------
; You can mix keys, waits, clicks, and holds in any order.
; Separate each command with a comma.
;
; EXAMPLES:
;
; r,l,k
;     → Presses r, then l, then k
;
; e,e,click 540 430,click 540 430,click 540 430
;     → Presses E x2, clicks at (540 430) x3
;
; ifcolor 664 200, click 664 200, endif
;     → Runs the commands up to endif only if the pixel at 664,200 is colored (not grey).
;       Add a color to test for it instead: ifcolor 180 410 5CBF2A (within COLOR_TOLERANCE).
;       ifnotcolor is the opposite. Blocks can nest. A failed block skips everything up to its endif.
;
; pclick 664 200
;     → Like click, with almost no jitter and a longer rest before pressing (dials, sliders)
;
; down shift, pclick 664 200, up shift
;     → Holds shift across the click; held keys are released at the end of the sequence or on pause
;
; waitcolor 340 425 83F613 1500
;     → Waits until the pixel is within COLOR_TOLERANCE of the color (checks every 50 ms), at most 1500 ms, then continues.
;       waitnotcolor waits until it is no longer that color. A timeout just continues, like a fixed wait.
;
; readcolor 664 200
;     → Appends the pixel's RGB and "spread" to color_log.txt, for choosing COLOR_SPREAD or a target color