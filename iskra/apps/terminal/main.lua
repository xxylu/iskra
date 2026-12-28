--[[
  NexiOS - Terminal (wersja graficzna): shell CraftOS w oknie

  Uzycie: terminal [--hold] [polecenie...]
    bez argumentow  - interaktywny shell (startuje w katalogu domowym)
    polecenie       - uruchamia polecenie i zamyka okno
    --hold          - po zakonczeniu polecenia czeka na klawisz
    /sciezka/plik   - (z "Otworz za pomoca") uruchamia program i czeka
    /sciezka/folder - interaktywny shell w tym folderze

  Shell (i uruchomione w nim programy) pisze na wirtualny ekran tekstowy,
  a okno rysuje go w pikselach - z marginesem, kolorami pasujacymi do
  systemu i kursorem-blokiem. Przy znaku zachety:
    * kolko myszy przewija historie (to, co uciekło u gory ekranu),
    * przeciaganie myszka zaznacza tekst, prawy przycisk - menu
      (Kopiuj, Wklej, Wyczysc ekran).
  Program, ktory wlacza tryb graficzny (term.setGraphicsMode), dostaje
  cale okno; po powrocie do trybu tekstowego terminal rysuje sie znowu.

  Lua i Worm (aplikacje z poleceniem) oraz polecenia uruchamiane przez
  gui.run tez dzialaja w tym oknie.
  Bez trybu graficznego - wersja tekstowa z tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
-- (pelna sciezka: Terminal uruchamia tez aplikacje z poleceniem, np. Lua)
if not papp.available() then
    return papp.fallback("/" .. fs.combine(iskra.root, "apps/terminal/tui.lua"), ENV, table.unpack(args))
end

local floor, max, min = math.floor, math.max, math.min
local byte, char = string.byte, string.char

-- ---------------------------------------------------------------------
-- Argumenty (jak w wersji tekstowej)
-- ---------------------------------------------------------------------
local hold = false
if args[1] == "--hold" then
    hold = true
    table.remove(args, 1)
end
local startDir
if #args == 1 and args[1]:sub(1, 1) == "/" and fs.isDir(args[1]) then
    startDir = fs.combine(args[1], "")
    args = {}
elseif #args == 1 and args[1]:sub(1, 1) == "/" and fs.exists(args[1]) and not fs.isDir(args[1]) then
    local ext = (args[1]:match("%.([%w_]+)$") or ""):lower()
    if ext == "cpp" or ext == "cc" or ext == "c" then
        args = { "cpp", '"' .. args[1] .. '"' }   -- program w C/C++ (bin/cpp.lua)
    else
        args = { '"' .. args[1] .. '"' }
    end
    hold = true
end

-- ---------------------------------------------------------------------
-- Okno i kolory
-- ---------------------------------------------------------------------
-- Kolory terminala (ciemne w obu motywach - programy CC zakladaja czarne
-- tlo). Kolor 15 (czarny) dopasowany do ciemnego motywu systemu.
local TUNED = { [15] = 0x1C1C1E }
local A = papp.new { colors = {
    light = { termBg = 0x1C1C1E, termSel = 0x3A5A8C, termBar = 0x5A5A5E },
    dark = { termBg = 0x1C1C1E, termSel = 0x3A5A8C, termBar = 0x5A5A5E },
} }
local host = term.current()
local S = A.S
local FW, FH = 6, 9

local cols, rows, offX, offY = 1, 1, 0, 0
local function layout()
    cols = max(1, floor((A.W - 6) / FW))
    rows = max(1, floor((A.H - 4) / FH))
    offX = floor((A.W - cols * FW) / 2)
    offY = floor((A.H - rows * FH) / 2)
end
layout()

-- wirtualny ekran tekstowy (bufor bez rodzica)
local vt = kernel.offscreen(cols, rows)
vt.setBackgroundColor(colors.black)
vt.setTextColor(colors.white)
vt.clear()
vt.setCursorPos(1, 1)

-- czcionka CC: wiersze pikseli kazdego znaku (6 bitow, kolumna 0 = najstarszy)
local GLYPH = {}
do
    local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local lut = {}
    for i = 1, #ALPHA do lut[byte(ALPHA, i)] = i - 1 end
    local data = A.FONT
    for c = 0, 255 do
        local pts = {}
        for r = 0, 8 do
            local v = lut[byte(data, c * 9 + r + 1) or 65] or 0
            for col = 0, 5 do
                if floor(v / 2 ^ (5 - col)) % 2 == 1 then pts[#pts + 1] = r * FW + col end
            end
        end
        GLYPH[c] = pts
    end
end

-- kolor CC (znak blit) -> indeks palety okna
local HEXIDX = {}
for i = 0, 15 do HEXIDX[("0123456789abcdef"):sub(i + 1, i + 1)] = i end
local colorMap, colorKey = {}, nil
local function updateColors()
    local parts = {}
    for i = 0, 15 do
        local r, g, b = vt.getPaletteColour(2 ^ i)
        local hex = floor(r * 255 + 0.5) * 65536 + floor(g * 255 + 0.5) * 256 + floor(b * 255 + 0.5)
        if hex == A.pui.SYSTEM[i] and TUNED[i] then hex = TUNED[i] end
        parts[#parts + 1] = hex
        colorMap[i] = hex
    end
    local key = table.concat(parts, ",")
    if key ~= colorKey then
        colorKey = key
        for i = 0, 15 do colorMap[i] = A.pal:color(colorMap[i]) end
        return true
    end
    for i = 0, 15 do colorMap[i] = A.pal:color(colorMap[i]) end
    return false
end

-- ---------------------------------------------------------------------
-- Historia (linie, ktore uciekly u gory) i zaznaczenie
-- ---------------------------------------------------------------------
local history = {}           -- { t, f, b }
local HISTORY_MAX = 500
local back = 0               -- ile linii historii widac (0 = biezacy ekran)
local inRead = false         -- shell czeka na polecenie (read)
local selA, selB = nil, nil  -- zaznaczenie: { x, y } w liniach "widoku"
local childMode = 0          -- tryb graficzny programu (0 = tekst)

local function pushHistory(t, f, b)
    history[#history + 1] = { t, f, b }
    if #history > HISTORY_MAX then table.remove(history, 1) end
end

-- linia y widoku (1..rows) przy przewinieciu o back linii
local function viewLine(y)
    if y <= back then
        local h = history[#history - back + y]
        if h then return h[1], h[2], h[3] end
        return (" "):rep(cols), ("0"):rep(cols), ("f"):rep(cols)
    end
    return vt.getLine(y - back)
end

local function selRange()
    if not selA or not selB then return nil end
    local a, b = selA, selB
    if b[2] < a[2] or (b[2] == a[2] and b[1] < a[1]) then a, b = b, a end
    return a, b
end

local function inSel(x, y, a, b)
    if not a then return false end
    if y < a[2] or y > b[2] then return false end
    if y == a[2] and x < a[1] then return false end
    if y == b[2] and x > b[1] then return false end
    return true
end

local function selectedText()
    local a, b = selRange()
    if not a then return "" end
    local out = {}
    for y = a[2], b[2] do
        local t = viewLine(y)
        local x1 = y == a[2] and a[1] or 1
        local x2 = y == b[2] and b[1] or cols
        out[#out + 1] = (t:sub(x1, x2):gsub("%s+$", ""))
    end
    return table.concat(out, "\n")
end

-- ---------------------------------------------------------------------
-- Rysowanie siatki znakow
-- ---------------------------------------------------------------------
local drawn = {}             -- podpisy narysowanych wierszy
local blinkOn, blinkTimer = true, nil

local function drawRow(y, t, f, b, curX, a, sb)
    local px, sw = S.px, S.w
    local y0 = offY + (y - 1) * FH
    for x = 1, cols do
        local ch = byte(t, x) or 32
        local fg = colorMap[HEXIDX[f:sub(x, x)] or 0] or 0
        local bg = colorMap[HEXIDX[b:sub(x, x)] or 15] or 15
        if inSel(x, y, a, sb) then bg = A.TH.termSel end
        local cursor = x == curX
        if cursor then
            if A.focused then fg, bg = bg, fg end
        end
        local x0 = offX + (x - 1) * FW
        for r = 0, FH - 1 do
            local base = (y0 + r) * sw + x0 + 1
            for c = 0, FW - 1 do px[base + c] = bg end
        end
        local g = GLYPH[ch]
        for k = 1, #g do
            local p = g[k]
            local r = floor(p / FW)
            px[(y0 + r) * sw + x0 + (p - r * FW) + 1] = fg
        end
        if cursor and not A.focused then
            -- okno w tle: pusty kursor (ramka)
            local c = A.TH.termBar
            for r = 0, FH - 1 do
                px[(y0 + r) * sw + x0 + 1] = c
                px[(y0 + r) * sw + x0 + FW] = c
            end
            for c2 = 0, FW - 1 do
                px[y0 * sw + x0 + c2 + 1] = c
                px[(y0 + FH - 1) * sw + x0 + c2 + 1] = c
            end
        end
    end
end

function A:draw()
    if childMode ~= 0 then return end
    local TH = self.TH
    local paletteChanged = updateColors()
    if paletteChanged or self.forceFull then
        drawn = {}
        self.forceFull = false
    end
    -- tlo i margines
    if not drawn.frame then
        S:fill(0, 0, self.W, self.H, colorMap[15])
        drawn.frame = true
        drawn.bg = colorMap[15]
    end
    local cx, cy = vt.getCursorPos()
    local showCursor = vt.getCursorBlink() and blinkOn and back == 0
    local a, b = selRange()
    for y = 1, rows do
        local t, f, bb = viewLine(y)
        local curX = (showCursor and cy == y - back) and cx or nil
        local sig = t .. f .. bb .. tostring(curX) .. tostring(self.focused)
        if a and y >= a[2] and y <= b[2] then sig = sig .. a[1] .. ":" .. a[2] .. ":" .. b[1] .. ":" .. b[2] end
        if drawn[y] ~= sig then
            drawRow(y, t, f, bb, curX, a, b)
            drawn[y] = sig
        end
    end
    -- pasek przewijania historii
    local barSig = back .. "/" .. #history .. tostring(inRead)
    if drawn.bar ~= barSig then
        S:fill(self.W - 4, 0, 4, self.H, colorMap[15])
        if back > 0 and #history > 0 then
            local total = #history + rows
            local h = self.H - 4
            local th = max(10, floor(h * rows / total))
            local ty = 2 + floor((h - th) * (#history - back) / max(1, #history))
            S:rrect(self.W - 4, ty, 3, th, 1, TH.termBar, self.pal)
        end
        drawn.bar = barSig
        -- pasek mogl przykryc ostatnia kolumne: przerysuj wiersze
        for y = 1, rows do drawn[y] = nil end
        return self:draw()
    end
end

-- Pelne przerysowanie (zmiana rozmiaru, motywu, powrot z trybu graficznego).
local function redrawAll()
    drawn = {}
    S:invalidate()
end

function A:onTheme()
    colorKey = nil
    drawn = {}
end

-- ---------------------------------------------------------------------
-- Terminal dla programow (tekst -> vt, grafika -> okno)
-- ---------------------------------------------------------------------
local T = {}
for k, v in pairs(host) do if type(v) == "function" then T[k] = v end end
for k, v in pairs(vt) do if type(v) == "function" then T[k] = v end end

function T.scroll(n)
    if n > 0 then
        for i = 1, min(n, rows) do pushHistory(vt.getLine(i)) end
    end
    vt.scroll(n)
end

local function hostMode()
    host.setGraphicsMode(2)
    A:applyTheme()
    redrawAll()
end

function T.setGraphicsMode(m)
    local mode = (m == true and 1) or (m == false and 0) or tonumber(m) or 0
    if mode == childMode then return end
    childMode = mode
    if mode == 0 then
        hostMode()
    else
        host.setGraphicsMode(mode)
    end
end
function T.getGraphicsMode()
    if childMode == 0 then return false end
    return childMode
end
function T.getSize(px)
    if px then
        if childMode ~= 0 then return host.getSize(true) end
        return cols * FW, rows * FH
    end
    return vt.getSize()
end
local function setPal(i, ...)
    if childMode == 2 then return host.setPaletteColor(i, ...) end
    return vt.setPaletteColour(i, ...)
end
local function getPal(i)
    if childMode == 2 then return host.getPaletteColor(i) end
    return vt.getPaletteColour(i)
end
T.setPaletteColor, T.setPaletteColour = setPal, setPal
T.getPaletteColor, T.getPaletteColour = getPal, getPal
T.current, T.redirect, T.native = nil, nil, nil

-- ---------------------------------------------------------------------
-- Program (shell) w korutynie
-- ---------------------------------------------------------------------
local home = startDir or (gui.home and gui.home() or "/")
local parent = setmetatable({
    dir = function() return fs.combine(home, "") end,
}, { __index = shell })
local withJobs = dofile(fs.combine(iskra.root, "lib/jobs.lua"))
local shellEnv = withJobs.env and withJobs.env({ shell = parent, multishell = multishell }, read)
    or { shell = parent, multishell = multishell, read = withJobs(read) }
local jobRead = shellEnv.read
-- polecenie z argumentow (np. okno Uruchom): potoki i przekierowania tez
if #args > 0 and withJobs.rewrite then
    local line = table.concat(args, " ")
    local cmd = withJobs.rewrite(line)
    if cmd ~= line then args = { cmd } end
end
local function shellRead(...)
    -- program graficzny skonczyl sie bez powrotu do trybu tekstowego
    if childMode ~= 0 then
        childMode = 0
        hostMode()
    end
    inRead = true
    local ok, res = pcall(jobRead, ...)
    inRead = false
    back, selA, selB = 0, nil, nil
    if not ok then error(res, 0) end
    return res
end

local co = coroutine.create(function()
    if #args == 0 then
        term.setTextColor(colors.yellow)
        print("NexiOS " .. iskra.version .. " - uzytkownik " .. kernel.whoami())
        term.setTextColor(colors.white)
    end
    shellEnv.read = shellRead
    os.run(shellEnv, "/rom/programs/shell.lua", table.unpack(args))
end)
local childTerm = T
local filter = nil

local function resume(ev)
    if coroutine.status(co) == "dead" then return end
    if filter ~= nil and filter ~= ev[1] and ev[1] ~= "terminate" then return end
    local prev = term.redirect(childTerm)
    local ok, res = coroutine.resume(co, table.unpack(ev, 1, ev.n or #ev))
    childTerm = term.redirect(prev)
    if not ok then
        local old = term.redirect(T)
        printError(tostring(res))
        term.redirect(old)
        filter = nil
    else
        filter = res
    end
end

-- ---------------------------------------------------------------------
-- Zdarzenia
-- ---------------------------------------------------------------------
local function cellAt(px, py)
    local x = floor((px - offX) / FW) + 1
    local y = floor((py - offY) / FH) + 1
    return max(1, min(cols, x)), max(1, min(rows, y))
end

local MOUSE = { mouse_click = true, mouse_up = true, mouse_drag = true, mouse_scroll = true, mouse_move = true }

local function onResize()
    local w, h = host.getSize(true)
    S:resize(w, h, colorMap[15] or 15)
    A.W, A.H = w, h
    layout()
    vt.reposition(1, 1, cols, rows)
    redrawAll()
    resume({ "term_resize", n = 1 })
end

local function contextMenu(px, py)
    local hasSel = selA ~= nil and selectedText() ~= ""
    A.focused = true
    local c = A:menu(px, py, {
        { label = "Kopiuj", disabled = not hasSel },
        { label = "Wklej", disabled = (gui.clipboard() or "") == "" },
        "-",
        { label = "Wyczyść ekran" },
    })
    redrawAll()
    if c == 1 then
        gui.setClipboard(selectedText())
        selA, selB = nil, nil
    elseif c == 2 then
        resume({ "paste", gui.clipboard(), n = 2 })
    elseif c == 4 then
        history = {}
        back = 0
        vt.clear()
        vt.setCursorPos(1, 1)
        resume({ "key", keys.enter, false, n = 3 })
    end
end

-- zdarzenia w czasie menu (np. timery programu) ida dalej do programu
function A:onModalEvent(ev)
    local n = ev[1]
    if not MOUSE[n] and n ~= "key" and n ~= "char" and n ~= "key_up" and n ~= "paste" then resume(ev) end
end

local selecting = false
local function onMouse(ev)
    local name = ev[1]
    if childMode ~= 0 then return resume(ev) end
    -- przy znaku zachety: przewijanie historii, zaznaczanie, menu
    if inRead then
        if name == "mouse_scroll" then
            back = max(0, min(#history, back - ev[2] * 3))
            return
        elseif name == "mouse_click" then
            local x, y = cellAt(ev[3], ev[4])
            if ev[2] == 2 then
                contextMenu(ev[3], ev[4])
                return
            end
            selA, selB, selecting = { x, y }, nil, true
            return
        elseif name == "mouse_drag" and selecting then
            local x, y = cellAt(ev[3], ev[4])
            selB = { x, y }
            return
        elseif name == "mouse_up" then
            selecting = false
            if not selB then selA = nil end
            return
        elseif name == "mouse_move" then
            return
        end
    end
    local x, y = cellAt(ev[3], ev[4])
    resume({ name, ev[2], x, y, n = 4 })
end

local function startBlink()
    if blinkTimer then os.cancelTimer(blinkTimer) end
    blinkTimer = os.startTimer(0.5)
end

A:render()
A:present()
resume({ n = 0 })
startBlink()
local lastTerminate = 0
while coroutine.status(co) ~= "dead" do
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    if name == "timer" and ev[2] == blinkTimer then
        blinkOn = not blinkOn
        startBlink()
    elseif name == "timer" and ev[2] == A.messageTimer then
        A.message, A.messageTimer = nil, nil
        redrawAll()
    elseif MOUSE[name] then
        onMouse(ev)
    elseif name == "term_resize" then
        onResize()
    elseif name == "iskra_theme" then
        if childMode == 0 then
            A:applyTheme()
            redrawAll()
        end
        resume(ev)
    elseif name == "iskra_focus" then
        A.focused = ev[2] and true or false
        resume(ev)
    elseif name == "terminate" then
        local t = os.epoch("utc")
        resume(ev)
        -- drugie zamkniecie w ciagu 2 s: konczymy niezaleznie od programu
        if t - lastTerminate < 2000 then break end
        lastTerminate = t
    else
        if name == "key" or name == "char" or name == "paste" then
            back, selA, selB = 0, nil, nil
            blinkOn = true
            startBlink()
        end
        resume(ev)
    end
    if childMode == 0 then
        A:render()
        A:present()
    end
end

-- koniec programu
if hold then
    if childMode ~= 0 then hostMode() childMode = 0 end
    local old = term.redirect(T)
    term.setCursorBlink(false)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.yellow)
    if term.getCursorPos() > 1 then print() end
    write("[Koniec - nacisnij klawisz]")
    term.redirect(old)
    A:render()
    A:present()
    repeat
        local ev = os.pullEventRaw()
        if ev == "iskra_theme" then
            A:applyTheme()
            redrawAll()
            A:render()
            A:present()
        elseif ev == "term_resize" then
            onResize()
            A:render()
            A:present()
        end
    until ev == "key" or ev == "mouse_click" or ev == "terminate"
end
