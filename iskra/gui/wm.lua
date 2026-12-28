--[[
  NexiOS - warstwa graficzna: menedzer okien, pulpit i sesje (wm)

  Menedzer okien to zwykly proces jadra (dziala jako root), ktory
  rejestruje sie jako:
    * serwer wejscia      - jadro przekazuje mu cala mysz i klawiature,
    * serwer wyswietlania - jadro prosi go o przerysowanie ("redraw"),
                            gdy ktorys program z oknem cos narysowal.

  Kazde okno to bufor z API "window" (nigdy niewidoczny). Programy rysuja
  w swoim buforze, a menedzer sklada z nich klatke (pulpit -> okna od dolu
  do gory -> pasek zadan -> powiadomienia -> menu) i wysyla na ekran tylko
  te wiersze, ktore sie zmienily.

  Sesje: kazdy zalogowany uzytkownik ma wlasna sesje - swoje okna, pasek
  zadan, pulpit (pliki z ~/Pulpit + ikony aplikacji), motyw i ustawienia
  (~/.iskra/config). Widoczna jest jedna sesja naraz; pozostale dzialaja
  w tle (przelaczanie uzytkownikow). Gdy nikt nie jest zalogowany albo
  ekran jest zablokowany, na calym ekranie dziala ekran logowania
  (system/login.lua) - okno "overlay" bez ramki.

  Na CraftOS-PC ekran jest zawsze w trybie graficznym (256 kolorow): tekst
  rysujemy czcionka CC jako piksele, tapeta ma pelna rozdzielczosc, napisy
  na pulpicie nie maja tla, a kazde okno ma wlasne plotno pikselowe
  (gui/pixel.lua) dla term.setGraphicsMode. Na komputerach bez grafiki
  (CC w Minecrafcie) zostaje zwykly tryb tekstowy.

  Stan (sesje, okna) trzymany jest w tym module, a nie w procesie - jesli
  proces pulpitu sie wysypie, init uruchamia go ponownie, a okna programow
  przetrwaja.
]]

local wm = {}

local kernel, ui, ROOT, rootShell, users, registry, wallpaperLib
local native, realNative, W, H, frame
local lastFrame = {}
local wmPid = nil

-- sesje uzytkownikow
local sessions = {}     -- nazwa -> sesja
local session = nil     -- aktywna (widoczna) sesja albo nil (ekran logowania)
local overlay = nil     -- okno ekranu logowania (caly ekran, bez ramki)
local loginRetry = 0

-- Stan aktywnej sesji. To aliasy pol sesji, podmieniane w bindSession -
-- dzieki temu reszta kodu po prostu uzywa "windows", "focused" itd.
local windows, taskOrder, toasts, icons = {}, {}, {}, {}
local focused = nil
local apps, appById = {}, {}
local cfg = {}

local byPid = {}        -- PID -> okno (wszystkie sesje)
local menu = nil
local drag, capture = nil, nil
local iconDrag, selectedIcon = nil, nil
--[[ Pasek zadan: h - wysokosc w wierszach (tryb graficzny: 2, rysowany
     w pikselach; tekstowy: 1), items - elementy paska { kind = "start" /
     "task" / "more" / "user" / "clock", x1, x2 (piksele albo komorki), win },
     hover - klucz elementu pod kursorem, clock - napis zegara. ]]
local bar = { h = 1, items = {}, clock = "" }
local lastTitleClick = { win = nil, time = 0 }
local hoverWin, hoverPart = nil, nil  -- przycisk okna pod kursorem (mouse_move)
local cascade = 0

-- tryb graficzny (tylko CraftOS-PC)
local pixel, fontData       -- moduly przekazane w setup
local PX = nil              -- { real = oryginalne funkcje terminala, renderer = ... }
local pixelOn = false       -- prawdziwy ekran jest w trybie pikselowym
--[[ Warstwy klatki w trybie graficznym (liczone przy kazdym skladaniu):
     owner[y][x]  - co widac w komorce: nil = pulpit (tapeta), false =
                    element systemu (pasek, ramka, menu...), okno = tresc okna
     clearAt[y][x] - komorka pulpitu z przezroczystym tlem: true = litera
                    (albo nic) na tapecie, liczba 1-63 = maska subpikseli
     shadeAt[y][x] - subpiksele tapety przyciemnione cieniem
     outlineAt[y][x] - kolor cienia litery (podpisy ikon)
     spriteAt[y][x] - fragment ikony pikselowej: { ikona, kolumna 0-3,
                    wiersz 0-2, przyciemniona } (nakladany na to, co pod spodem) ]]
local owner = {}
local clearAt, shadeAt, outlineAt, spriteAt = {}, {}, {}, {}
local backPix, backKey = nil, ""  -- piksele tla (tapeta albo tlo ekranu logowania)
local lastSig = {}          -- podpisy narysowanych wierszy (zeby nie rysowac dwa razy)
local blinkOn, blinkTimer = true, nil
-- przydzial prawdziwej palety: key - stan okien, gen - numer przydzialu,
-- hw - kolory ustawione w palecie (16-255), maps - plotno -> { pix, idx }
local PAL = { key = nil, gen = 0, hw = {}, maps = {}, hwGen = 0 }

-- Dodatkowe piksele plotna okna (z kazdego boku, od dolu): okno z ramka
-- rysuje tez w wewnetrznej polowie komorek ramki - pol komorki (3 x 6 px).
function PAL.pads(win)
    if win.maximized or win.overlay then return 0, 0 end
    return 3, 6
end

-- Wiersz pod oknem z dolna ramka: w pikselach jest w nim tez dol tresci
-- okna (padB), wiec okno nie moze nim wchodzic pod pasek zadan.
function PAL.foot(win)
    if not PX or (win and (win.maximized or win.overlay)) then return 0 end
    return 1
end

-- Wiersze pikseli na ekran: przez gui/display.lua (skala, rozdzielczosc
-- logiczna, kopia pulpitu na monitorach), jesli jest.
function PAL.draw(x, y, rows)
    if PAL.disp then return PAL.disp:drawPixels(x, y, rows) end
    return PX.real.drawPixels(x, y, rows)
end

-- Prostokat x1..x2, y1..y2 przykryty przez v (false = system, okno = tresc okna).
local function cover(x1, y1, x2, y2, v)
    for y = math.max(1, y1), math.min(H, y2) do
        local row, spr = owner[y], spriteAt[y]
        local edg = PAL.edges and PAL.edges[y]
        local chr = PAL.ch and PAL.ch[y]
        for x = math.max(1, x1), math.min(W, x2) do
            row[x] = v
            if spr then spr[x] = nil end
            if edg then edg[x] = nil end
            if chr then chr[x] = nil end
        end
    end
end

local function coverWindow(win)
    if win.maximized then
        cover(win.x, win.y, win.x + win.w - 1, win.y, false)
    elseif PAL.fr then
        -- ramka w pikselach (gui/frames.lua): komorki rogow okna nie sa
        -- przykryte - zaokraglony rog lezy na tym, co pod oknem
        local x1, x2, yb = win.x - 1, win.x + win.w, win.y + win.h
        cover(win.x, win.y, x2 - 1, win.y, false)
        cover(x1, win.y + 1, x2, yb - 1, false)
        cover(win.x, yb, x2 - 1, yb, false)
    else
        cover(win.x - 1, win.y, win.x + win.w, win.y + win.h, false)
    end
    cover(win.x, win.y + 1, win.x + win.w - 1, win.y + win.h - 1, win)
end

-- ---------------------------------------------------------------------
-- Wyglad
-- ---------------------------------------------------------------------
local THEMES = {
    light = {
        taskbar = colors.gray, taskbarText = colors.white,
        start = colors.orange, startOpen = colors.red, startText = colors.white,
        task = colors.gray, taskText = colors.white,
        taskActive = colors.lightGray, taskActiveText = colors.black,
        taskMinText = colors.lightGray,
        clock = colors.black, clockText = colors.white,
        titleActive = colors.blue, titleActiveText = colors.white,
        titleInactive = colors.lightGray, titleInactiveText = colors.gray,
        borderActive = colors.blue, borderInactive = colors.lightGray,
        lightClose = colors.red, lightMin = colors.orange, lightMax = colors.lime, lightOff = colors.gray,
        menu = colors.white, menuText = colors.black, menuSel = colors.lightBlue, menuSelText = colors.black,
        menuSep = colors.lightGray, menuDisabled = colors.lightGray,
        menuHeader = colors.orange, menuHeaderText = colors.white,
        toast = colors.white, toastText = colors.black,
        iconSel = colors.lightBlue, iconSelText = colors.black,
        wallpaper = colors.cyan,
    },
    dark = {
        taskbar = colors.gray, taskbarText = colors.white,
        start = colors.orange, startOpen = colors.red, startText = colors.black,
        task = colors.black, taskText = colors.lightGray,
        taskActive = colors.lightGray, taskActiveText = colors.black,
        taskMinText = colors.gray,
        clock = colors.black, clockText = colors.white,
        titleActive = colors.blue, titleActiveText = colors.white,
        titleInactive = colors.gray, titleInactiveText = colors.lightGray,
        borderActive = colors.blue, borderInactive = colors.gray,
        lightClose = colors.red, lightMin = colors.orange, lightMax = colors.lime, lightOff = colors.lightGray,
        menu = colors.black, menuText = colors.white, menuSel = colors.blue, menuSelText = colors.white,
        menuSep = colors.gray, menuDisabled = colors.gray,
        menuHeader = colors.orange, menuHeaderText = colors.black,
        toast = colors.gray, toastText = colors.white,
        iconSel = colors.blue, iconSelText = colors.white,
        wallpaper = colors.black,
    },
}
local T = THEMES.light
local LEVEL_COLOR = { info = colors.blue, ok = colors.green, warn = colors.orange, error = colors.red }

-- kolor podpisow ikon dla danej tapety (czytelnosc)
local LIGHT_WALLPAPER = { [colors.lightBlue] = true, [colors.white] = true, [colors.lightGray] = true,
    [colors.yellow] = true, [colors.lime] = true, [colors.pink] = true }

local HEX, HEXIDX = {}, {}
for i = 0, 15 do
    HEX[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1)
    HEXIDX[HEX[2 ^ i]] = i
end

-- Przyciemnienie kolorow (cien pod menu i powiadomieniami).
local SHADE = {
    ["0"] = "8", ["1"] = "c", ["2"] = "a", ["3"] = "9", ["4"] = "1", ["5"] = "d", ["6"] = "2", ["7"] = "f",
    ["8"] = "7", ["9"] = "7", ["a"] = "7", ["b"] = "7", ["c"] = "f", ["d"] = "7", ["e"] = "c", ["f"] = "f",
}

settings.define("iskra.theme", {
    description = "Domyslny motyw NexiOS dla nowych kont: \"light\" albo \"dark\".", default = "light", type = "string",
})

local function invalidate() kernel.invalidate() end

local function clamp(v, lo, hi)
    if hi < lo then return lo end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function isGraphical(win)
    return win.canvas ~= nil and win.canvas.mode > 0
end

local function quote(s) return '"' .. s .. '"' end

local WALLPAPER_MODES = { fill = true, stretch = true, fit = true, center = true, tile = true }

-- Kolor tapety aktywnej sesji (z kontrola poprawnosci).
local function wallpaper()
    local c = cfg.wallpaper
    if HEX[c] then return c end
    return T.wallpaper
end

-- ---------------------------------------------------------------------
-- Ustawienia sesji (~/.iskra/config)
-- ---------------------------------------------------------------------
local function configPath(S) return fs.combine(S.home, ".iskra/config") end

local function loadConfig(S)
    local data
    local h = fs.open(configPath(S), "r")
    if h then
        -- plik nalezy do uzytkownika: czytamy go jak dane, z limitem wykonania
        local fn = load("return " .. (h.readAll() or ""), "config", "t", {})
        h.close()
        if fn then
            local ok, res = registry.limited(fn, 100000)
            if ok then data = res end
        end
    end
    if type(data) ~= "table" then data = {} end
    for _, k in ipairs { "desktop", "pos", "assoc" } do
        if type(data[k]) ~= "table" then data[k] = {} end
    end
    if data.theme ~= "light" and data.theme ~= "dark" then data.theme = nil end
    if data.clock ~= "real" then data.clock = "game" end
    if data.wallpaper ~= nil and not HEX[data.wallpaper] then data.wallpaper = nil end
    if data.shadows ~= nil and type(data.shadows) ~= "boolean" then data.shadows = nil end
    if type(data.wallpaperImage) ~= "string" or #data.wallpaperImage > 255 then data.wallpaperImage = nil end
    if not WALLPAPER_MODES[data.wallpaperMode] then data.wallpaperMode = nil end
    return data
end

local function saveConfig(S)
    local dir = fs.combine(S.home, ".iskra")
    local ok = pcall(function()
        if not fs.isDir(dir) then fs.makeDir(dir) end
        local h = assert(fs.open(configPath(S), "w"))
        h.write(textutils.serialize(S.config))
        h.close()
    end)
    return ok
end

local function applyTheme()
    local name = cfg.theme or settings.get("iskra.theme")
    if not THEMES[name] then name = "light" end
    ui.setTheme(name)
    T = THEMES[name]
end

-- ---------------------------------------------------------------------
-- Aplikacje i pulpit sesji
-- ---------------------------------------------------------------------
local function appAvailable(app)
    return app.requires ~= "graphics" or PX ~= nil
end

-- Wczytuje aplikacje sesji. Zwraca true, gdy lista sie zmienila.
local function scanApps(S)
    local list, errors = registry.scan { fs.combine(ROOT, "apps"), fs.combine(S.home, ".iskra/apps") }
    S.apps, S.appById = {}, {}
    local ids = {}
    for _, app in ipairs(list) do
        if appAvailable(app) then
            S.apps[#S.apps + 1] = app
            S.appById[app.id] = app
            ids[#ids + 1] = app.id .. "=" .. app.name .. (app.desktop and "+" or "")
        end
    end
    -- bledy w app.lua (np. literowka) - jedno powiadomienie na blad
    S.scanErrors = S.scanErrors or {}
    for _, err in ipairs(errors or {}) do
        if not S.scanErrors[err] then
            S.scanErrors[err] = true
            wm.notify("Błąd aplikacji: " .. err, "error", S)
        end
    end
    if S == session then apps, appById = S.apps, S.appById end
    local sig = table.concat(ids, ",")
    local changed = S.appsSig ~= nil and S.appsSig ~= sig
    S.appsSig = sig
    return changed
end

local function onDesktop(S, app)
    local v = S.config.desktop[app.id]
    if v == nil then return app.desktop == true end
    return v == true
end

-- Elementy pulpitu: ikony aplikacji + pliki i foldery z ~/Pulpit.
local function desktopItems(S)
    local items = {}
    for _, app in ipairs(S.apps) do
        if onDesktop(S, app) then
            items[#items + 1] = { key = "app:" .. app.id, app = app, label = app.label or app.name, rows = app.icon,
                px = app.pixelIcon }
        end
    end
    -- kosz (lib/trash.lua): ikona pusta albo pelna
    if S.config.trashIcon ~= false and PAL.trash then
        local kind = PAL.trash.count(S.home) > 0 and "trash_full" or "trash"
        items[#items + 1] = { key = "trash", trash = true, full = kind == "trash_full", label = "Kosz",
            rows = registry.kindIcon(kind), px = registry.kindPixelIcon(kind) }
    end
    local names = fs.isDir(S.desktopDir) and fs.list(S.desktopDir) or {}
    local files = {}
    for _, name in ipairs(names) do
        if name:sub(1, 1) ~= "." then
            local path = "/" .. fs.combine(S.desktopDir, name)
            local isDir = fs.isDir(path)
            files[#files + 1] = { key = "file:" .. name, file = path, name = name, isDir = isDir,
                label = name, rows = registry.fileIcon(name, isDir), px = registry.filePixelIcon(name, isDir) }
        end
    end
    table.sort(files, function(a, b)
        if a.isDir ~= b.isDir then return a.isDir end
        return a.name:lower() < b.name:lower()
    end)
    for _, f in ipairs(files) do items[#items + 1] = f end
    return items
end

local function desktopSignature(S)
    local parts = {}
    local names = fs.isDir(S.desktopDir) and fs.list(S.desktopDir) or {}
    for _, name in ipairs(names) do
        parts[#parts + 1] = name .. (fs.isDir(fs.combine(S.desktopDir, name)) and "/" or "")
    end
    if PAL.trash then parts[#parts + 1] = PAL.trash.count(S.home) > 0 and "#kosz+" or "#kosz" end
    return table.concat(parts, "|")
end

-- Siatka ikon: komorki 10x5 od drugiego wiersza ekranu.
local CELL_W, CELL_H, GRID_TOP = 10, 5, 2

local function gridSize()
    return math.max(1, math.floor(W / CELL_W)), math.max(1, math.floor((H - 1 - bar.h) / CELL_H))
end

-- Rozklada ikony na siatce. Polozenia zapamietane w ustawieniach
-- uzytkownika maja pierwszenstwo; nowe ikony trafiaja w pierwsze wolne
-- miejsce (kolumnami) i tez sa zapamietywane, wiec nic nie "skacze".
local function layoutIcons(S)
    S = S or session
    if not S then return end
    local cols, rows = gridSize()
    local items = desktopItems(S)
    local pos = S.config.pos
    local used, present, changed = {}, {}, false
    for _, it in ipairs(items) do
        present[it.key] = true
        local p = pos[it.key]
        if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) and p[1] >= 0 and p[2] >= 0
            and p[1] < cols and p[2] < rows and not used[p[1] .. "," .. p[2]] then
            it.col, it.row = p[1], p[2]
            used[p[1] .. "," .. p[2]] = it
        end
    end
    for _, it in ipairs(items) do
        if not it.col then
            for c = 0, cols - 1 do
                for r = 0, rows - 1 do
                    if not it.col and not used[c .. "," .. r] then
                        it.col, it.row = c, r
                        used[c .. "," .. r] = it
                        pos[it.key] = { c, r }
                        changed = true
                    end
                end
            end
        end
    end
    for k in pairs(pos) do
        if not present[k] then
            pos[k] = nil
            changed = true
        end
    end
    local out = {}
    for _, it in ipairs(items) do
        if it.col then
            it.x, it.y = 1 + it.col * CELL_W, GRID_TOP + it.row * CELL_H
            it.neighbor = used[(it.col + 1) .. "," .. it.row]
            out[#out + 1] = it
        end
    end
    S.icons = out
    local hidden = #items - #out
    if hidden > 0 and hidden ~= S.hiddenIcons then
        wm.notify("Na pulpicie brak miejsca na " .. hidden .. " ikon(y) - ukryj część w Ustawieniach > Pulpit", "warn", S)
    end
    S.hiddenIcons = hidden
    S.desktopSig = desktopSignature(S)
    if S == session then icons = out end
    if changed then saveConfig(S) end
    invalidate()
end

local function iconAt(x, y)
    for i = #icons, 1, -1 do
        local it = icons[i]
        if x >= it.x + 1 and x <= it.x + 8 and y >= it.y and y <= it.y + 3 then return it end
    end
end

local function iconByKey(key)
    for _, it in ipairs(icons) do
        if it.key == key then return it end
    end
end

-- ---------------------------------------------------------------------
-- Okna: fokus, rozmiar
-- ---------------------------------------------------------------------
local function indexOf(list, item)
    for i = 1, #list do if list[i] == item then return i end end
end

local function topVisible(except, list)
    list = list or windows
    for i = #list, 1, -1 do
        local w = list[i]
        if not w.minimized and w ~= except then return w end
    end
end

-- Zmiana aktywnego okna. Programy dostaja zdarzenie "iskra_focus" z
-- argumentem true/false (np. ui.menu zamyka sie po utracie fokusu).
local function setFocus(win)
    if focused == win then return end
    local old = focused
    focused = win
    if old and byPid[old.pid] then kernel.post(old.pid, "iskra_focus", false) end
    if win and byPid[win.pid] then kernel.post(win.pid, "iskra_focus", true) end
    invalidate()
end

local function focusWin(win)
    if not win then
        setFocus(nil)
        return
    end
    local S = win.session
    if not S then return end
    win.minimized = false
    local i = indexOf(S.windows, win)
    if i then table.remove(S.windows, i) end
    S.windows[#S.windows + 1] = win
    if S == session then
        setFocus(win)
    else
        S.focused = win
    end
    invalidate()
end

local finishLogout

local function removeWin(win)
    byPid[win.pid] = nil
    if capture == win then capture = nil end
    if hoverWin == win then hoverWin, hoverPart = nil, nil end
    if drag and drag.win == win then drag = nil end
    if win == overlay then
        overlay = nil
        invalidate()
        return
    end
    local S = win.session
    if not S then return end
    local i = indexOf(S.windows, win)
    if i then table.remove(S.windows, i) end
    i = indexOf(S.taskOrder, win)
    if i then table.remove(S.taskOrder, i) end
    if S == session then
        if focused == win then
            focused = nil
            setFocus(topVisible())
        end
    elseif S.focused == win then
        S.focused = topVisible(nil, S.windows)
    end
    if S.loggingOut and #S.windows == 0 then finishLogout(S) end
    invalidate()
end

-- Ustawia polozenie i rozmiar okna (razem z paskiem tytulu).
local function setBounds(win, x, y, w, h)
    w = clamp(w, win.minW, W)
    h = clamp(h, win.minH, H - bar.h)
    win.x, win.y = x, y
    local padX, padB = PAL.pads(win)
    local c = win.canvas
    if w ~= win.w or h ~= win.h or (c and (c.padX ~= padX or c.padB ~= padB)) then
        win.w, win.h = w, h
        win.buf.reposition(1, 1, w, h - 1)
        if c then c:resize(w, h - 1, padX, padB) end
        kernel.post(win.pid, "term_resize")
    end
    invalidate()
end

local function maximize(win)
    if win.maximized then return end
    win.restore = { x = win.x, y = win.y, w = win.w, h = win.h }
    win.maximized = true
    setBounds(win, 1, 1, W, H - bar.h)
end

local function unmaximize(win)
    if not win.maximized then return end
    win.maximized = false
    local r = win.restore
    setBounds(win, r.x, r.y, r.w, r.h)
end

local function toggleMax(win)
    if win.maximized then unmaximize(win) else maximize(win) end
end

local function minimize(win)
    win.minimized = true
    if focused == win then setFocus(topVisible(win)) end
    invalidate()
end

-- ---------------------------------------------------------------------
-- Srodowisko programow
-- ---------------------------------------------------------------------
local ms = {}   -- zgodnosc z API multishell (bg, fg, shell.openTab, edit...)
local api = {}  -- API "gui" dla aplikacji
local SYS = {}  -- prywatne API dla programow systemowych (ekran logowania)
local binDir
local callerOpts
local requireMakers = {}   -- uzytkownik -> cc.require.make z jego piaskownicy

--[[ Podpowiedzi (Tab) argumentow polecen z iskra/bin: pliki i katalogi,
     same katalogi albo nazwy programow (dalej - pliki). ]]
function wm.binCompletion(completion)
    local function files(sh, _, text) return fs.complete(text, sh.dir(), true, true) end
    local function dirs(sh, _, text) return fs.complete(text, sh.dir(), false, true) end
    local function progs(sh, i, text)
        if i == 1 then return sh.completeProgram(text) end
        return files(sh, i, text)
    end
    local kinds = {
        [files] = "cat head tail grep wc sort uniq cut tee less more ls cp mv rm touch stat file du find tree "
            .. "basename dirname realpath open code cpp",
        [dirs] = "cd mkdir rmdir",
        [progs] = "which man sudo bgrun",
    }
    for fn, names in pairs(kinds) do
        for name in names:gmatch("%S+") do
            completion[fs.combine(ROOT, "bin/" .. name .. ".lua")] = { fnComplete = fn }
        end
    end
end

--[[ Wlasny obiekt "shell" dla kazdego programu w oknie: zmiany sciezek,
     aliasow czy katalogu nie wplywaja na innych (wspolny shell dawalby
     uzytkownikowi furtke do procesow roota), a shell.run uruchamia
     polecenie w nowym shellu w piaskownicy wlasciciela procesu. ]]
local function newShell(user, program)
    local dir = rootShell.dir()
    -- polecenia systemu (iskra/bin) przed programami CraftOS: ls, cp, mv,
    -- rm, mkdir, cd... z opcjami jak w Linuksie (programy CraftOS list,
    -- copy, move i delete zostaja pod tymi nazwami)
    local base = rootShell.path()
    local path = base:sub(1, 2) == ".:" and (".:" .. binDir .. base:sub(2)) or (binDir .. ":" .. base)
    local aliases = rootShell.aliases()
    for a, prog in pairs { ls = "list", cp = "copy", mv = "move", rm = "delete" } do
        if aliases[a] == prog then aliases[a] = nil end
    end
    local completion = {}
    for k, v in pairs(rootShell.getCompletionInfo()) do completion[k] = v end
    wm.binCompletion(completion)
    local sh = {}
    local function runShell(...)
        local G = kernel.envFor(user) or _G
        return G.os.run({ shell = sh, multishell = kernel.readonly(ms) }, "/rom/programs/shell.lua", ...)
    end
    sh.dir = function() return dir end
    sh.setDir = function(d) dir = fs.combine(d, "") end
    sh.path = function() return path end
    sh.setPath = function(p) path = p end
    sh.aliases = function()
        local c = {}
        for k, v in pairs(aliases) do c[k] = v end
        return c
    end
    sh.setAlias = function(a, p) aliases[a] = p end
    sh.clearAlias = function(a) aliases[a] = nil end
    sh.getCompletionInfo = function()
        local c = {}
        for k, v in pairs(completion) do c[k] = v end
        return c
    end
    sh.setCompletionFunction = function(prog, fn) completion[prog] = { fnComplete = fn } end
    sh.resolve = function(p)
        local first = p:sub(1, 1)
        if first == "/" or first == "\\" then return fs.combine(p, "") end
        return fs.combine(dir, p)
    end
    sh.run = function(...) return runShell(...) end
    sh.execute = function(...) return runShell(...) end
    sh.exit = function() end
    sh.getRunningProgram = function() return program end
    sh.openTab = function(...) return wm.runCommand(table.concat({ ... }, " "), false, callerOpts()) end
    sh.switchTab = function(id) ms.setFocus(id) end
    return setmetatable(sh, { __index = function(_, k)
        -- pozostale funkcje tylko do odczytu (resolveProgram, programs, complete...)
        local v = rootShell[k]
        if type(v) == "function" then return v end
    end })
end

-- Uzupelnia srodowisko programu o API systemu (w wersji tylko do odczytu).
local function makeEnv(env, dir, user, program)
    env = env or {}
    if env.shell == nil then env.shell = newShell(user, program) end
    if env.multishell == nil then env.multishell = kernel.readonly(ms) end
    if env.kernel == nil then env.kernel = kernel.readonly(kernel) end
    if env.gui == nil then env.gui = kernel.readonly(api) end
    if env.ui == nil then env.ui = kernel.readonly(ui) end
    if env.require == nil then
        local make = requireMakers[user]
        if not make then
            local G = kernel.envFor(user) or _G
            make = G.dofile("rom/modules/main/cc/require.lua").make
            requireMakers[user] = make
        end
        env.require, env.package = make(env, dir or "/")
    end
    return env
end

-- Uzytkownik procesu, ktory wywoluje API (pulpit dziala w imieniu sesji).
local function callerUser()
    local pid = kernel.getpid()
    if not pid or pid == wmPid then return session and session.user end
    return kernel.whoami()
end

local function callerSession()
    local pid = kernel.getpid()
    if not pid or pid == wmPid then return session end
    local win = byPid[pid]
    if win and win.session then return win.session end
    return sessions[kernel.whoami()] or session
end

local function centerPos(w, h)
    return math.max(1, math.floor((W - w) / 2) + 1), math.max(1, math.floor((H - bar.h - h) / 2) + 1)
end

--[[ Otwiera nowe okno z procesem. spec:
  title, w, h, x, y  - wyglad i polozenie
  path | fn          - program (sciezka) albo funkcja
  args, env, name    - argumenty, srodowisko, nazwa procesu
  app                - id aplikacji z rejestru
  user, session      - wlasciciel procesu i sesja okna (domyslnie aktywna)
  overlay            - okno na caly ekran bez ramki (ekran logowania)
  focus = false      - otworz w tle (pod aktywnym oknem)
  maximized          - od razu na caly ekran
  baseTitle/lockTitle - jak traktowac tytuly ustawiane przez shell
  immediate          - uruchom program od razu (multishell.launch)
  Zwraca PID albo nil i blad. ]]
function wm.open(spec)
    local user = spec.user or (spec.session and spec.session.user) or (session and session.user) or "root"
    local S = nil
    if not spec.overlay then
        S = spec.session or sessions[user] or session
        if not S then return nil, "Nikt nie jest zalogowany" end
    end
    local x, y, w, h
    if spec.overlay then
        x, y, w, h = 1, 0, W, H + 1
    else
        w = clamp(spec.w or 34, 14, W)
        local foot = PAL.foot()
        h = clamp(spec.h or 12, 3, H - bar.h - foot)
        x, y = spec.x, spec.y
        if not x then
            x = 3 + (cascade % 7) * 3
            y = 2 + (cascade % 5)
            cascade = cascade + 1
        end
        x = clamp(x, 1, W - w + 1)
        y = clamp(y, 1, H - bar.h - h + 1 - foot)
    end

    -- Bufor poza ekranem (rodzic-atrapa). Jest juz pusty (czarne tlo) - nie
    -- wolamy clear(), bo okno CraftOS-PC w trybie graficznym czysci wtedy ekran.
    local buf = kernel.offscreen(w, h - 1)
    -- Program widzi tylko zwykle metody terminala (bez reposition, setVisible...).
    local proxy = {}
    for k, v in pairs(realNative) do
        if type(v) == "function" and buf[k] then proxy[k] = buf[k] end
    end

    local win = {
        title = spec.title or "Okno", baseTitle = spec.baseTitle, lockTitle = spec.lockTitle,
        x = x, y = y, w = w, h = h, minW = 14, minH = 3,
        buf = buf, term = proxy, app = spec.app, session = S, user = user, overlay = spec.overlay,
    }
    if PX then
        win.canvas = pixel.canvas(w, h - 1, PAL.pads(win))
        win.canvasApi = win.canvas:api(buf)
        for k, f in pairs(win.canvasApi) do proxy[k] = f end
    end
    local env
    if spec.path then env = makeEnv(spec.env, fs.getDir(spec.path), user, spec.path) end
    -- Okno rejestrujemy przed startem procesu (moze on ruszyc od razu).
    local function register(pid)
        win.pid = pid
        byPid[pid] = win
        if spec.overlay then
            overlay = win
            return
        end
        S.taskOrder[#S.taskOrder + 1] = win
        local cur = (S == session) and focused or S.focused
        if spec.focus == false and cur then
            table.insert(S.windows, #S.windows, win) -- tuz pod aktywnym oknem
        else
            S.windows[#S.windows + 1] = win
            if S == session then setFocus(win) else S.focused = win end
        end
        if spec.maximized then maximize(win) end
    end
    local pid, err = kernel.spawn {
        fn = spec.fn, path = spec.path, args = spec.args, env = env, user = user,
        name = spec.name or win.title, term = proxy, window = win,
        immediate = spec.immediate, onCreate = register,
    }
    if not pid then
        wm.notify("Nie można uruchomić: " .. tostring(err), "error", S)
        return nil, err
    end
    invalidate()
    return pid
end

-- Otwiera program systemowy z katalogu system/ (dialogi pulpitu).
local function openSystem(name, args, spec)
    spec = spec or {}
    spec.path = fs.combine(ROOT, "system/" .. name .. ".lua")
    spec.args = args
    spec.name = spec.name or name
    if spec.center and spec.w and spec.h then
        spec.x, spec.y = centerPos(spec.w, spec.h)
    end
    return wm.open(spec)
end

-- Uruchamia aplikacje z rejestru (folder /iskra/apps/<id>).
-- opts: session, user (domyslnie aktywna sesja i jej uzytkownik)
function wm.launchApp(id, args, opts)
    opts = opts or {}
    local S = opts.session or session
    local app = S and S.appById[id]
    if not app then
        wm.notify("Nie ma aplikacji: " .. tostring(id), "error", S)
        return nil
    end
    if app.single then
        for _, win in ipairs(S.windows) do
            if win.app == id and byPid[win.pid] then
                focusWin(win)
                return win.pid
            end
        end
    end
    local spec = {
        title = app.name, w = app.w, h = app.h, app = id, name = app.id, args = {},
        session = S, user = opts.user or S.user,
        env = { app = { id = app.id, name = app.name, dir = app.dir } },
    }
    if app.command then
        local terminal = S.appById.terminal
        spec.path = terminal and terminal.main or fs.combine(ROOT, "apps/terminal/main.lua")
        local cmd = app.command
        for _, a in ipairs(args or {}) do cmd = cmd .. " " .. quote(tostring(a)) end
        spec.args = { cmd }
        spec.lockTitle = true
    else
        for i, a in ipairs(args or {}) do spec.args[i] = a end
        spec.path = app.main
        spec.baseTitle = app.baseTitle and app.name or nil
        spec.lockTitle = app.lockTitle
    end
    spec.maximized = app.maximized
    return wm.open(spec)
end

-- Uruchamia polecenie shella w nowym oknie terminala.
-- hold = true: po zakonczeniu okno czeka na klawisz.
function wm.runCommand(cmdline, hold, opts)
    opts = opts or {}
    local S = opts.session or session
    if not S then return nil end
    local args = { cmdline }
    if hold then table.insert(args, 1, "--hold") end
    local terminal = S.appById.terminal
    return wm.open {
        title = ui.trunc(cmdline, 24), lockTitle = true,
        path = terminal and terminal.main or fs.combine(ROOT, "apps/terminal/main.lua"),
        args = args, w = 36, h = 13, name = "terminal", session = S, user = opts.user,
    }
end

-- Aplikacje, ktore moga otworzyc plik (dla "Otworz za pomoca").
local function handlersFor(S, path)
    local name, isDir = fs.getName(path), fs.isDir(path)
    local ext = registry.ext(name)
    local list = registry.handlers(S.apps, name, isDir)
    local def = (not isDir) and S.config.assoc[ext] or nil
    if not (def and S.appById[def]) then
        def = list[1] and registry.accepts(list[1], name, isDir) == 2 and list[1].id or nil
    end
    local out = {}
    for _, app in ipairs(list) do
        out[#out + 1] = {
            id = app.id, name = app.name, color = app.color,
            recommended = registry.accepts(app, name, isDir) == 2, default = app.id == def,
        }
    end
    return out, def
end

function wm.openWith(path, opts)
    opts = opts or {}
    return openSystem("openwith", { path }, {
        title = "Otworz za pomoca", w = PX and 36 or 34, h = PX and 16 or 13, center = true,
        session = opts.session or session, user = opts.user,
    })
end

--[[ Otwiera plik albo folder: aplikacja wybrana przez uzytkownika dla
     rozszerzenia, a jesli brak - pierwsza aplikacja, ktora je zna.
     appId - wymuszona aplikacja, remember - zapamietaj wybor. ]]
function wm.openFile(path, appId, remember, opts)
    opts = opts or {}
    local S = opts.session or session
    if not S or type(path) ~= "string" then return nil end
    path = "/" .. fs.combine(path, "")
    if not fs.exists(path) then
        wm.notify("Nie ma pliku " .. path, "error", S)
        return nil
    end
    local isDir = fs.isDir(path)
    if appId and not S.appById[appId] then appId = nil end
    if appId and remember and not isDir then
        local ext = registry.ext(path)
        if ext ~= "" then
            S.config.assoc[ext] = appId
            saveConfig(S)
        end
    end
    if not appId then
        local _, def = handlersFor(S, path)
        appId = def
    end
    if not appId then return wm.openWith(path, opts) end
    return wm.launchApp(appId, { path }, { session = S, user = opts.user })
end

function wm.close(win, force)
    if not win or not byPid[win.pid] then return end
    if force or win.closing then -- drugie klikniecie w X zabija od razu
        kernel.kill(win.pid, true)
        return
    end
    win.closing = kernel.uptime()
    kernel.post(win.pid, "terminate")
end

-- Powiadomienie w sesji S (domyslnie aktywnej).
-- text moze miec polskie litery (UTF-8): w pikselach karta z czcionka
-- systemu (gui/menus.lua), w trybie tekstowym - bez ogonkow.
function wm.notify(text, level, S)
    S = S or session
    if not S then return end
    text = tostring(text)
    local lines = ui.wrap(ui.ascii(text), 28)
    if #lines > 3 then lines = { lines[1], lines[2], ui.trunc(lines[3] .. " ...", 28) } end
    local list = S.toasts
    list[#list + 1] = { text = text, lines = lines, level = level or "info", expires = kernel.uptime() + 3 + #lines }
    while #list > 3 do table.remove(list, 1) end
    if S == session then invalidate() end
end

-- ---------------------------------------------------------------------
-- Zgodnosc z multishell: programy CraftOS (bg, fg, edit -> Run) otwieraja
-- nowe okna, a shell ustawia tytul okna na nazwe uruchomionego programu.
-- ---------------------------------------------------------------------
function ms.getCurrent() return kernel.getpid() end
function ms.getCount() return #windows end
function ms.getFocus() return focused and focused.pid end

-- Czy wywolujacy moze zmieniac okno (swoje okna albo root).
local function mayControl(win)
    local pid = kernel.getpid()
    if not pid or pid == wmPid then return true end
    local u = kernel.whoami()
    return u == "root" or u == win.user
end

function ms.setFocus(n)
    local win = byPid[n]
    if not win or win.overlay or not mayControl(win) then return false end
    focusWin(win)
    return true
end

function ms.getTitle(n)
    local win = byPid[n]
    return win and win.title
end

function ms.setTitle(n, title)
    local win = byPid[n]
    if not win or win.lockTitle or not mayControl(win) then return end
    title = tostring(title)
    if not win.baseTitle and not win.app then kernel.setName(n, title) end
    if win.baseTitle then
        title = (title == "shell") and win.baseTitle or (win.baseTitle .. ": " .. title)
    end
    if win.title ~= title then
        win.title = title
        invalidate()
    end
end

function ms.launch(env, path, ...)
    local args = table.pack(...)
    local pid
    local user = callerUser()
    pid = wm.open {
        title = (fs.getName(path):gsub("%.lua$", "")), focus = false, w = 36, h = 13, immediate = true,
        user = user, session = callerSession(),
        fn = function()
            -- os.run z piaskownicy wlasciciela (zwykle os.run dalby programowi prawdziwe _G)
            local G = kernel.envFor(user) or _G
            G.os.run(env, path, table.unpack(args, 1, args.n))
            local win = byPid[pid]
            if win and not win.interacted then
                term.setCursorBlink(false)
                term.setTextColor(colors.yellow)
                write("Nacisnij dowolny klawisz...")
                os.pullEvent("key")
            end
        end,
    }
    return pid
end

-- ---------------------------------------------------------------------
-- API "gui" dla aplikacji
-- ---------------------------------------------------------------------
local function ownWin() return byPid[kernel.getpid() or -1] end
function callerOpts() return { session = callerSession(), user = callerUser() } end

function api.setTitle(title)
    local win = ownWin()
    if win then
        win.title = tostring(title)
        invalidate()
    end
end
function api.getTitle()
    local win = ownWin()
    return win and win.title
end
function api.notify(text, level) wm.notify(text, level, callerSession()) end
function api.open(id, ...) return wm.launchApp(id, { ... }, callerOpts()) end
-- Otwiera dowolny program Lua w nowym oknie (z dostepem do kernel/gui/ui).
function api.openProgram(path, opts)
    opts = opts or {}
    return wm.open {
        path = path, args = opts.args, title = opts.title or (fs.getName(path):gsub("%.lua$", "")),
        w = opts.w, h = opts.h, x = opts.x, y = opts.y, maximized = opts.maximized,
        user = callerUser(), session = callerSession(),
    }
end
function api.run(cmdline, hold) return wm.runCommand(cmdline, hold, callerOpts()) end
function api.close() wm.close(ownWin()) end
-- Program obsluzyl "terminate" i nie chce byc zamkniety (np. pyta o zapis):
-- pulpit nie zabije go po 2 sekundach.
function api.cancelClose()
    local win = ownWin()
    if win then win.closing = nil end
end
function api.isFocused()
    local win = ownWin()
    return win ~= nil and win == focused
end
function api.focus(pid) return ms.setFocus(pid or kernel.getpid()) end
-- Minimalizuje okno programu (np. przed zrzutem ekranu); gui.focus() je przywraca.
function api.minimize()
    local win = ownWin()
    if not win or win.overlay or win.minimized then return false end
    minimize(win)
    return true
end
-- Zrzut calego ekranu do pliku PNG (CraftOS-PC zapisuje go w swoim
-- folderze "screenshots"). Tylko z widocznej, odblokowanej sesji.
function api.screenshot()
    local S = callerSession()
    if not S or S ~= session or overlay then return false, "Sesja nie jest widoczna" end
    if type(realNative.screenshot) ~= "function" then return false, "Zrzuty ekranu wymagaja CraftOS-PC" end
    local ok, err = pcall(realNative.screenshot)
    if not ok then return false, tostring(err) end
    return true
end
function api.apps()
    local S = callerSession()
    local out = {}
    for _, app in ipairs(S and S.apps or {}) do
        out[#out + 1] = {
            id = app.id, name = app.name, label = app.label, color = app.color, required = app.required,
            opens = app.opens, dir = app.dir, desktop = onDesktop(S, app), menu = app.menu ~= false,
        }
    end
    return out
end
function api.windows()
    local out = {}
    local S = callerSession()
    for i, win in ipairs(S and S.taskOrder or {}) do
        out[i] = { pid = win.pid, title = win.title, minimized = win.minimized == true, focused = win == focused }
    end
    return out
end
-- Czy okna moga uzywac trybu graficznego CraftOS-PC (term.setGraphicsMode)?
function api.graphics() return PX ~= nil end

-- Ekrany (gui/display.lua): opis, zmiana ustawienia, przywrocenie calosci.
function api.display()
    if not PAL.disp then return nil end
    local info = PAL.disp:info()
    info.config = PAL.disp:config()
    return info
end
function api.setDisplay(target, key, value)
    if not PAL.disp then return nil, "Ten ekran nie ma trybu graficznego" end
    local r = PAL.disp:set(target, key, value)
    PAL.displayChanged(r)
    return r ~= nil
end
function api.restoreDisplay(cfg)
    if not PAL.disp or type(cfg) ~= "table" then return false end
    PAL.disp:restore(cfg)
    PAL.displayChanged("resize")
    return true
end
--[[ Odswiezanie okna CraftOS-PC: ile razy na sekunde emulator pokazuje
     obraz (config "clockSpeed", domyslnie 20; wspolne dla calego emulatora
     i zapamietywane przez niego). nil bez API config (CC w Minecrafcie).
     Zakres 10-120 - przy 0 CraftOS-PC dzieli przez zero. ]]
function api.refreshRate()
    if type(config) ~= "table" or type(config.get) ~= "function" then return nil end
    local ok, v = pcall(config.get, "clockSpeed")
    return ok and tonumber(v) or nil
end
function api.setRefreshRate(hz)
    hz = tonumber(hz)
    if not hz or type(config) ~= "table" or type(config.set) ~= "function" then return false end
    hz = math.max(10, math.min(120, math.floor(hz)))
    return (pcall(config.set, "clockSpeed", hz)) and api.refreshRate() == hz
end
api.launch = ms.launch

-- Uzytkownik i jego katalogi.
function api.user() return callerUser() end
function api.home()
    local S = callerSession()
    local u = callerUser()
    if u and u ~= (S and S.user) then return users.home(u) end
    return S and S.home or "/"
end
function api.desktop()
    local S = callerSession()
    return S and S.desktopDir
end

-- Ustawienia sesji: theme ("light"/"dark"), wallpaper (kolor albo nil =
-- domyslna), wallpaperImage (sciezka obrazka albo nil), wallpaperMode
-- ("fill", "stretch", "fit", "center", "tile"), clock ("game"/"real"),
-- shadows (false = bez cieni pod oknami, menu i powiadomieniami).
local CONFIG_CHECK = {
    theme = function(v) return v == "light" or v == "dark" end,
    wallpaper = function(v) return v == nil or HEX[v] ~= nil end,
    wallpaperImage = function(v) return v == nil or (type(v) == "string" and #v <= 255) end,
    wallpaperMode = function(v) return v == nil or WALLPAPER_MODES[v] == true end,
    clock = function(v) return v == "game" or v == "real" end,
    shadows = function(v) return v == nil or type(v) == "boolean" end,
    trashIcon = function(v) return v == nil or type(v) == "boolean" end,
}

local function setConfig(S, key, value)
    local check = CONFIG_CHECK[key]
    if not check then return false, "Nieznane ustawienie: " .. tostring(key) end
    if not check(value) then return false, "Nieprawidlowa wartosc ustawienia " .. key end
    S.config[key] = value
    saveConfig(S)
    if key == "trashIcon" then layoutIcons(S) end
    if S == session then
        if key == "theme" then
            applyTheme()
            for _, win in ipairs(S.windows) do kernel.post(win.pid, "iskra_theme", ui.themeName) end
        end
        invalidate()
    end
    return true
end

function api.config(key)
    local S = callerSession()
    if not S then return nil end
    if key == "theme" then return S.config.theme or ui.themeName end
    if key == "wallpaper" then
        local t = THEMES[S.config.theme or settings.get("iskra.theme")] or THEMES.light
        return S.config.wallpaper or t.wallpaper
    end
    if key == "wallpaperMode" then return S.config.wallpaperMode or "fill" end
    return S.config[key]
end
function api.setConfig(key, value)
    local S = callerSession()
    if not S then return false, "Brak sesji" end
    return setConfig(S, key, value)
end
function api.setWallpaper(color) return api.setConfig("wallpaper", color) end

-- Obrazek jako tapeta (.nfp, .nft, .bimg, .iwp); nil = sam kolor. mode - opcjonalnie.
function api.setWallpaperImage(path, mode)
    local S = callerSession()
    if not S then return false, "Brak sesji" end
    if path ~= nil then
        if type(path) ~= "string" then return false, "Zla sciezka" end
        path = "/" .. fs.combine(path, "")
        if not wallpaperLib.EXT[wallpaperLib.ext(path)] then
            return false, "Tapeta musi byc plikiem .nfp, .nft, .bimg albo .iwp"
        end
        if not users.policy(callerUser() or S.user, fs.combine(path, ""), "read") or not fs.exists(path)
            or fs.isDir(path) then
            return false, "Nie ma pliku " .. path
        end
    end
    if mode ~= nil then
        local ok, err = setConfig(S, "wallpaperMode", mode)
        if not ok then return false, err end
    end
    S.wallpaperError = nil
    return setConfig(S, "wallpaperImage", path)
end
function api.theme() return ui.themeName end

-- Wspolny schowek sesji (kopiowanie tekstu miedzy oknami, np. w Code).
do
local CLIP_MAX = 64 * 1024
function api.setClipboard(text)
    local S = callerSession()
    if not S then return false end
    if type(text) ~= "string" then text = tostring(text) end
    if #text > CLIP_MAX then return false, "Za duzo tekstu (najwyzej 64 KB)" end
    S.clipboard = text
    return true
end
end
function api.clipboard()
    local S = callerSession()
    return S and S.clipboard or ""
end

-- Ikona aplikacji na pulpicie (true/false).
function api.setDesktopApp(id, visible)
    local S = callerSession()
    if not S or not S.appById[id] then return false end
    S.config.desktop[id] = visible and true or false
    saveConfig(S)
    layoutIcons(S)
    return true
end
function api.resetIcons()
    local S = callerSession()
    if not S then return end
    S.config.pos = {}
    layoutIcons(S)
end

-- Skojarzenia plikow: rozszerzenie -> id aplikacji (nil = domyslne).
function api.setAssoc(ext, id)
    local S = callerSession()
    if not S or type(ext) ~= "string" then return false end
    S.config.assoc[ext:lower()] = id
    saveConfig(S)
    return true
end
function api.assoc()
    local S = callerSession()
    local out = {}
    for k, v in pairs(S and S.config.assoc or {}) do out[k] = v end
    return out
end

function api.openFile(path, appId, remember) return wm.openFile(path, appId, remember, callerOpts()) end
function api.openWith(path) return wm.openWith(path, callerOpts()) end
function api.handlers(path)
    local S = callerSession()
    if not S or type(path) ~= "string" or not fs.exists(path) then return {} end
    return (handlersFor(S, path))
end

--[[ Wykonuje fn(...) jako root: pyta o haslo roota w oknie programu (chyba
     ze bylo podane w ciagu ostatnich 5 minut). Zwraca true i wyniki fn,
     albo nil i komunikat ("Anulowano" / "Nieprawidlowe haslo roota"). ]]
function api.sudo(reason, fn, ...)
    if kernel.sudoValid() then return kernel.sudo(nil, fn, ...) end
    local text = reason or "Ta operacja wymaga uprawnien roota."
    for attempt = 1, 3 do
        local pw = ui.password("Haslo roota", attempt == 1 and text or ("Nieprawidlowe haslo. " .. text))
        if not pw then return nil, "Anulowano" end
        local res = table.pack(kernel.sudo(pw, fn, ...))
        if res[1] then return table.unpack(res, 1, res.n) end
    end
    return nil, "Nieprawidlowe haslo roota"
end

-- Sesje
function api.lock() if callerSession() == session then wm.lock() end end
function api.switchUser() if callerSession() == session then wm.switchUser() end end
function api.logout() wm.logout(callerSession()) end
function api.sessions()
    local out = {}
    for name, S in pairs(sessions) do out[#out + 1] = { user = name, active = S == session } end
    table.sort(out, function(a, b) return a.user < b.user end)
    return out
end

-- ---------------------------------------------------------------------
-- Rysowanie (klatka tekstowa)
-- ---------------------------------------------------------------------

-- Nazwa pod ikona: przy dlugich nazwach zostawiamy rozszerzenie.
local function fitName(name, w)
    if #name <= w then return name end
    local base, ext = name:match("^(.+)(%.[%w_]+)$")
    if base and #ext <= 5 then
        return base:sub(1, w - #ext - 1) .. "~" .. ext
    end
    return name:sub(1, w - 1) .. "~"
end

local underHex, writeOnWallpaper  -- tapeta z obrazka (nizej)
local cellLum, cellBusy           -- jasnosc i "ruchliwosc" tapety w komorce (tryb graficzny, nizej)

local wpActive = nil      -- wiersze tapety z obrazka w biezacej klatce (albo nil)

-- Ikona w trybie graficznym: komorki z przezroczystym tlem ("." w .nft)
-- pokazuja prawdziwe piksele tapety (albo okna pod przeciagana ikona).
-- Ikona pikselowa (px, .ipx) jest nakladana na piksele pod spodem przy
-- skladaniu wiersza (spriteAt); dim - przyciemniona (zaznaczona).
local function drawIconRowsPixel(rows, x, y, wp, px, dim)
    if px then
        for r = 0, 2 do
            local yy = y + r
            if yy >= 1 and yy <= H - bar.h then
                for i = 0, 3 do
                    local xx = x + i
                    if xx >= 1 and xx <= W then
                        local own = owner[yy][xx]
                        if own == nil then
                            clearAt[yy][xx] = true
                            frame.setCursorPos(xx, yy)
                            frame.blit(" ", wp, wp)
                        elseif own then
                            owner[yy][xx] = false -- nad oknem: pod ikona tekst okna
                        end
                        shadeAt[yy][xx], outlineAt[yy][xx] = nil, nil
                        spriteAt[yy][xx] = { px, i, r, dim }
                    end
                end
            end
        end
        return
    end
    for r = 1, 3 do
        local row = rows[r]
        local yy = y + r - 1
        if row and yy >= 1 and yy <= H - bar.h then
            for i = 1, #row[1] do
                local xx = x + i - 1
                if xx >= 1 and xx <= W then
                    local ch, fc, bc = row[1]:sub(i, i), row[2]:sub(i, i), row[3]:sub(i, i)
                    local own = owner[yy][xx]
                    if bc == "." and own ~= nil then
                        -- nad oknem (przeciaganie): tlo z komorki pod spodem
                        local _, _, lb = frame.getLine(yy)
                        bc = lb:sub(xx, xx)
                        if fc == "." then ch, fc = " ", bc end
                        if own then owner[yy][xx] = false end
                    elseif bc == "." then
                        clearAt[yy][xx] = true
                        if fc == "." then ch, fc = " ", wp end
                        bc = wp
                    else
                        if fc == "." then fc = bc end
                        if own == nil then clearAt[yy][xx] = nil elseif own then owner[yy][xx] = false end
                    end
                    shadeAt[yy][xx], outlineAt[yy][xx] = nil, nil
                    frame.setCursorPos(xx, yy)
                    frame.blit(ch, fc, bc)
                end
            end
        end
    end
end

-- Podpis na tapecie (tryb graficzny): litery bez tla, kolor czytelny na
-- tapecie pod calym napisem; jasne litery dostaja cien (jak w macOS).
-- Podkladka (przyciemnienie o dwa tony) na subpikselach mask komorki (x, y).
local function plate(x, y, mask)
    if x < 1 or x > W or owner[y][x] ~= nil or not clearAt[y][x] then return end
    local old = shadeAt[y][x] or 0
    local v = 0
    for i = 0, 5 do
        if math.floor(old / 2 ^ i) % 2 == 1 or math.floor(mask / 2 ^ i) % 2 == 1 then v = v + 2 ^ i end
    end
    shadeAt[y][x] = 64 + v
end

local function labelOnWallpaper(x, y, text, muted)
    if y < 1 or y > H - bar.h then return end
    local sum, busy, n = 0, 0, 0
    for i = 1, #text do
        local xx = x + i - 1
        if xx >= 1 and xx <= W and owner[y][xx] == nil then
            sum, busy, n = sum + cellLum(xx, y), busy + cellBusy(xx, y), n + 1
        end
    end
    local lum = n > 0 and sum / n or 0
    busy = n > 0 and busy / n or 0
    local fg, shadowColor
    if not muted and busy > 85 then
        -- drobny wzor pod napisem (szachownica, paski): litery by w nim
        -- zginely - pod podpisem przyciemniona podkladka z marginesem
        -- pol komorki (prawa polowa komorki przed, lewa za napisem)
        for i = 1, #text do plate(x + i - 1, y, 63) end
        plate(x - 1, y, 2 + 8 + 32)
        plate(x + #text, y, 1 + 4 + 16)
        fg, shadowColor = "0", 15
    elseif muted then
        fg = lum > 150 and "7" or "8"
    elseif lum > 185 then
        -- tylko na naprawde jasnej tapecie czarne litery; inaczej biale z cieniem
        fg = "f"
    else
        fg, shadowColor = "0", 15
    end
    for i = 1, #text do
        local xx = x + i - 1
        if xx >= 1 and xx <= W and owner[y][xx] == nil then
            clearAt[y][xx] = true
            outlineAt[y][xx] = shadowColor
            frame.setCursorPos(xx, y)
            frame.blit(text:sub(i, i), fg, HEX[wallpaper()] or "9")
        end
    end
end

local function drawIconRows(rows, x, y, wp, px, dim)
    if pixelOn then return drawIconRowsPixel(rows, x, y, wp, px, dim) end
    for r = 1, 3 do
        local row = rows[r]
        if row then
            frame.setCursorPos(x, y + r - 1)
            local f, b
            if wpActive then
                -- przezroczyste piksele ikony pokazuja tapete pod spodem
                local yy = y + r - 1
                local i = 0
                b = row[3]:gsub(".", function(c)
                    i = i + 1
                    if c == "." then return underHex(x + i - 1, yy, wp) end
                end)
                i = 0
                local bb = b
                f = row[2]:gsub(".", function(c)
                    i = i + 1
                    if c == "." then return bb:sub(i, i) end
                end)
            else
                f, b = row[2]:gsub("%.", wp), row[3]:gsub("%.", wp)
            end
            frame.blit(row[1], f, b)
        end
    end
end

local function drawIcon(it, wp, ghost)
    local x, y = it.x, it.y
    if ghost then x, y = ghost[1] - 4, ghost[2] - 1 end
    drawIconRows(it.rows, x + 3, y, wp, it.px, not ghost and selectedIcon == it.key)
    -- podpis do 10 znakow; gdy podpis ikony obok tez jest dlugi - do 9 (odstep)
    local maxW = 10
    if not ghost and it.neighbor and #it.neighbor.label >= 9 then maxW = 9 end
    local label = fitName(it.label, maxW)
    local lx = x + math.floor((10 - #label) / 2)
    if pixelOn and not ghost and selectedIcon ~= it.key then
        labelOnWallpaper(lx, y + 3, label)
        return
    end
    if pixelOn and y + 3 >= 1 and y + 3 <= H - bar.h then
        -- zaznaczony podpis (albo przeciagana ikona) ma wlasne tlo
        for i = 0, #label - 1 do
            local xx = lx + i
            if xx >= 1 and xx <= W then
                if owner[y + 3][xx] == nil then clearAt[y + 3][xx] = nil else owner[y + 3][xx] = false end
                shadeAt[y + 3][xx], outlineAt[y + 3][xx] = nil, nil
            end
        end
    end
    frame.setCursorPos(lx, y + 3)
    if not ghost and selectedIcon ~= it.key and wpActive then
        writeOnWallpaper(x + math.floor((10 - #label) / 2), y + 3, label)
        return
    end
    if ghost or selectedIcon == it.key then
        frame.setBackgroundColor(T.iconSel)
        frame.setTextColor(T.iconSelText)
    else
        frame.setBackgroundColor(wallpaper())
        frame.setTextColor(LIGHT_WALLPAPER[wallpaper()] and colors.black or colors.white)
    end
    frame.write(label)
end

-- ---------------------------------------------------------------------
-- Ramki i cienie z "polowek" komorek (znaki teletekstu CC 128-159)
--
-- Komorka znaku to 2x3 "piksele": TL TR / ML MR / BL BR. Znak 128+bity
-- (TL=1, TR=2, ML=4, MR=8, BL=16) ma wybrane piksele w kolorze tekstu,
-- reszta - w kolorze tla (prawy dolny piksel jest zawsze tlem, dlatego
-- czesc ksztaltow trzeba zapisac z odwroconymi kolorami).
--
-- Ramka nie zastepuje komorki pod spodem, tylko jest z nia skladana
-- piksel po pikselu: zostaje to, co lezalo pod spodem (np. ramka innego
-- okna, cien, ikona), a ramka zajmuje swoja polowke. Komorka moze miec
-- tylko 2 kolory - gdy po zlozeniu wychodza 3, ramka "wybrzusza sie"
-- w obrebie tej komorki (bierze piksele trzeciego koloru), zamiast
-- gubic fragment ramki sasiada.
-- ---------------------------------------------------------------------
local MASK = {
    right = { 2, 4, 6 },  -- prawa polowa (lewa krawedz okna)
    left = { 1, 3, 5 },   -- lewa polowa (prawa krawedz okna, cien z prawej)
    top = { 1, 2 },       -- gorny pasek (dolna krawedz okna, cien od dolu)
    tr = { 2 },           -- rog: prawy gorny piksel
    tl = { 1 },           -- rog: lewy gorny piksel
    bottom = { 3, 4, 5, 6 },          -- dolne 2/3 (cien pod dolna ramka)
    shadowCorner = { 2, 3, 4, 5, 6 }, -- rog cienia (bez piksela ramki)
}

local function decodeCell(ch, f, b)
    local code = ch:byte() or 32
    local px = {}
    if code >= 128 and code <= 159 then
        local bits = code - 128
        for i = 1, 5 do
            px[i] = (bits % 2 == 1) and f or b
            bits = math.floor(bits / 2)
        end
        px[6] = b
    else
        -- zwykly znak (tekst) nie da sie podzielic - liczy sie jego tlo
        for i = 1, 6 do px[i] = b end
    end
    return px
end

local function encodeCell(px)
    local bg = px[6]
    local fg, bits = bg, 0
    for i = 5, 1, -1 do
        bits = bits * 2
        if px[i] ~= bg then
            fg = px[i]
            bits = bits + 1
        end
    end
    return string.char(128 + bits), fg, bg
end

-- Sklada komorke (x, y) klatki z ramka: piksele z maski dostaja kolor
-- paint(stary_kolor) - stala barwa ramki albo przyciemnienie (cien).
local compositeCell
do
local function maskBits(mask)
    local v = 0
    for _, i in ipairs(mask) do v = v + 2 ^ (i - 1) end
    return v
end

function compositeCell(x, y, mask, paint, isShadow)
    if x < 1 or x > W or y < 1 or y > H - bar.h then return end
    if isShadow and pixelOn and owner[y][x] == nil and clearAt[y][x] then
        -- cien na tapecie: przyciemniamy jej prawdziwe piksele (bez znakow)
        local old = shadeAt[y][x] or 0
        local strong = old >= 64          -- podkladka podpisu (przyciemniona mocniej)
        old = old % 64
        local add = maskBits(mask)
        local v = 0
        for i = 0, 5 do
            if math.floor(old / 2 ^ i) % 2 == 1 or math.floor(add / 2 ^ i) % 2 == 1 then v = v + 2 ^ i end
        end
        shadeAt[y][x] = strong and v + 64 or v
        return
    end
    -- komorka zmieniana po ramce okna graficznego: juz nie jego krawedz
    local edg = PAL.edges and PAL.edges[y]
    if edg then edg[x] = nil end
    local t, f, b = frame.getLine(y)
    local px = decodeCell(t:sub(x, x), f:sub(x, x), b:sub(x, x))
    local painted = {}
    for _, i in ipairs(mask) do
        px[i] = paint(px[i])
        painted[i] = true
    end
    -- najwyzej dwa kolory: kolor ramki + najczestszy z pozostalych
    local count, mainColor, best = {}, nil, -1
    for _, i in ipairs(mask) do count[px[i]] = (count[px[i]] or 0) + 1 end
    for c, n in pairs(count) do
        if n > best then mainColor, best = c, n end
    end
    local other, otherN = nil, -1
    local rest = {}
    for i = 1, 6 do
        if px[i] ~= mainColor then rest[px[i]] = (rest[px[i]] or 0) + 1 end
    end
    for c, n in pairs(rest) do
        if n > otherN then other, otherN = c, n end
    end
    for i = 1, 6 do
        if px[i] ~= mainColor and px[i] ~= other then
            -- wybrzuszenie ramki, ale nie w prawy dolny piksel: on jest zawsze
            -- tlem znaku, a ramka ma zostac kolorem tekstu (bez odwracania)
            if i == 6 and not painted[6] then px[i] = other else px[i] = mainColor end
        end
    end
    local ch, fg, bg = encodeCell(px)
    frame.setCursorPos(x, y)
    frame.blit(ch, fg, bg)
end
end

local function darken(c) return SHADE[c] or "f" end

local function shadowsOn() return cfg.shadows ~= false end

-- Cienki cien (pol komorki) pod menu i powiadomieniami.
local function shadow(x, y, w, h)
    if not shadowsOn() then return end
    for row = y + 1, y + h - 1 do compositeCell(x + w, row, MASK.left, darken, true) end
    for col = x + 1, x + w - 1 do compositeCell(col, y + h, MASK.top, darken, true) end
    compositeCell(x + w, y + h, MASK.tl, darken, true)
end

-- Cienka obramowka okna (pol komorki), w kolorze paska tytulu - wypukla:
-- ramka lezy na ZEWNETRZNEJ polowie komorek wokol okna (lewa polowa po
-- lewej stronie, prawa po prawej, dolny rzad pod spodem), a wewnetrzna
-- polowa przedluza krawedz okna (jego piksele). Okno jest wiec o pol
-- komorki szersze z bokow i od dolu, a komorki ramki naleza w calosci do
-- okna - nic spod spodu nie przeswituje i ramki sasiednich okien sie nie
-- mieszaja. Rysowana po tresci okna (czyta kolory jego krawedzi).
local function cellAt(x, y)
    local t, f, b = frame.getLine(y)
    return decodeCell(t:sub(x, x), f:sub(x, x), b:sub(x, x))
end

-- Komorka z pikseli px: kolor ramki fc zostaje, z pozostalych najwyzej
-- jeden (najczestszy) - komorka moze miec tylko 2 kolory.
local function putFrameCell(x, y, px, fc)
    if x < 1 or x > W or y < 1 or y > H - bar.h then return end
    local count, other, best = {}, nil, -1
    for i = 1, 6 do
        if px[i] ~= fc then count[px[i]] = (count[px[i]] or 0) + 1 end
    end
    for c, n in pairs(count) do if n > best then other, best = c, n end end
    for i = 1, 6 do if px[i] ~= fc and px[i] ~= other then px[i] = other end end
    local ch, fg, bg = encodeCell(px)
    frame.setCursorPos(x, y)
    frame.blit(ch, fg, bg)
end

local function border(win, color)
    -- ramka w pikselach (gui/frames.lua): pasek tytulu, rogi i cien rysuje ona,
    -- tu zostaja tylko wewnetrzne polowki komorek bokow i dolu
    local px = pixelOn and PAL.fr ~= nil
    local fc = HEX[color]
    local x1, x2, yb = win.x - 1, win.x + win.w, win.y + win.h
    local last = math.min(yb - 1, H - bar.h)
    for y = math.max(1, px and win.y + 1 or win.y), last do
        local a = cellAt(win.x, y)          -- pierwsza kolumna okna
        putFrameCell(x1, y, { fc, a[1], fc, a[3], fc, a[5] }, fc)
        local b = cellAt(x2 - 1, y)         -- ostatnia kolumna okna
        putFrameCell(x2, y, { b[2], fc, b[4], fc, b[6], fc }, fc)
    end
    if yb <= H - bar.h and yb - 1 >= 1 then
        for x = math.max(1, win.x), math.min(W, x2 - 1) do
            local c = cellAt(x, yb - 1)     -- ostatni wiersz okna
            putFrameCell(x, yb, { c[5], c[6], c[5], c[6], fc, fc }, fc)
        end
        if not px then
            local a = cellAt(win.x, yb - 1)
            putFrameCell(x1, yb, { fc, a[5], fc, a[5], fc, fc }, fc)
            local b = cellAt(x2 - 1, yb - 1)
            putFrameCell(x2, yb, { b[6], fc, b[6], fc, fc, fc }, fc)
        end
    end
    -- cien (pol komorki, przesuniety o jeden wiersz/kolumne) - poza ramka
    if shadowsOn() and not px then
        for y = win.y + 1, yb do compositeCell(x2 + 1, y, MASK.left, darken, true) end
        for x = win.x, x2 do compositeCell(x, yb + 1, MASK.top, darken, true) end
        compositeCell(x2 + 1, yb + 1, MASK.tl, darken, true)
    end
end

-- Najblizszy kolor systemowy (znak hex) piksela idx plotna c - komorki na
-- krawedziach okna graficznego dostaja go jako tlo, zeby ramka okna
-- (pol komorki) przedluzala jego brzeg, a nie czarny pasek.
do
local SYS_RGB = nil
function PAL.nearestHex(c, idx)
    if not SYS_RGB then
        SYS_RGB = {}
        for i = 0, 15 do SYS_RGB[i] = { pixel.unpackRGB(pixel.DEFAULT_PALETTE[i]) } end
    end
    local cache = c.nearHex
    if not cache or c.nearVer ~= c.palVersion then
        cache = {}
        c.nearHex, c.nearVer = cache, c.palVersion
    end
    local h = cache[idx]
    if h then return h end
    local p = c.palette[idx] or SYS_RGB[idx] or { 0, 0, 0 }
    local best, bd = 15, math.huge
    for i = 0, 15 do
        local q = SYS_RGB[i]
        local dr, dg, db = p[1] - q[1], p[2] - q[2], p[3] - q[3]
        local d = dr * dr * 3 + dg * dg * 4 + db * db * 2
        if d < bd then best, bd = i, d end
    end
    h = ("0123456789abcdef"):sub(best + 1, best + 1)
    cache[idx] = h
    return h
end
end

--[[ Ramka okna graficznego: komorki ramki maja zewnetrzna polowe w kolorze
     ramki, a wewnetrzna pokazuje piksele plotna okna - plotno okna z ramka
     jest o pol komorki wieksze (PAL.pads), wiec program rysuje az do ramki.
     PAL.edges[y][x] = { okno, rodzaj }: L/R - bok, B - dol, BL/BR - rogi.
     Okno albo menu rysowane pozniej (cover) kasuje wpis. ]]
do
-- kolumny pikseli komorki (od 0) zajete przez plotno i czy to bok (9 wierszy)
local INNER = {
    L = { 3, 5, true }, R = { 0, 2, true }, B = { 0, 5, false }, BL = { 3, 5, false }, BR = { 0, 2, false },
}
function PAL.addEdges(win)
    local E = PAL.edges
    if not E then return end
    local x1, x2, yb = win.x - 1, win.x + win.w, win.y + win.h
    local function put(x, y, kind)
        if x >= 1 and x <= W and y >= 1 and y <= H - bar.h then
            local row = E[y]
            if not row then
                row = {}
                E[y] = row
            end
            row[x] = { win, kind }
        end
    end
    for y = win.y + 1, yb - 1 do
        put(x1, y, "L")
        put(x2, y, "R")
    end
    for x = win.x, x2 - 1 do put(x, yb, "B") end
    put(x1, yb, "BL")
    put(x2, yb, "BR")
end

-- pierwszy wiersz plotna (od 1) pod komorka ramki w wierszu ekranu y
local function firstRow(win, y, kind)
    if INNER[kind][3] then return (y - win.y - 1) * pixel.FH + 1 end
    return (win.h - 1) * pixel.FH + 1
end

-- podpis komorki (wiersz ekranu przerysowany, gdy zmienia sie krawedz plotna)
function PAL.edgeSig(x, y, e)
    local win, kind = e[1], e[2]
    local c = win.canvas
    local m = PAL.maps[c]
    local r1 = firstRow(win, y, kind)
    local ver = c:changed(r1, r1 + (INNER[kind][3] and pixel.FH or 6) - 1)
    return "e" .. x .. kind .. win.pid .. ":" .. tostring(ver) .. ":" .. c.w .. "x" .. c.h
        .. tostring(c:view()) .. tostring(m and m.pix)
end

-- wpisuje piksele plotna w wewnetrzne polowy komorek xs wiersza ekranu y
function PAL.applyEdges(out, y, xs)
    local FW, FH = pixel.FW, pixel.FH
    local erow = PAL.edges[y]
    for _, x in ipairs(xs) do
        local e = erow[x]
        local win, kind = e[1], e[2]
        local c = win.canvas
        local rows = c:view()
        local m = PAL.maps[c]
        local map = m and m.pix
        local spec = INNER[kind]
        local c0, c1 = spec[1], spec[2]
        local padX = c.padX or 0
        -- kolumna plotna pod lewa kolumna c0 komorki
        local sx = padX + (x - win.x) * FW + c0
        local r1 = firstRow(win, y, kind)
        local a = (x - 1) * FW
        local n = c1 - c0 + 1
        for r = 1, spec[3] and FH or 6 do
            local src = rows[r1 + r - 1]
            if src and sx >= 0 and sx + n <= #src then
                local seg = src:sub(sx + 1, sx + n)
                if map then seg = seg:gsub(".", map) end
                local line = out[r]
                out[r] = line:sub(1, a + c0) .. seg .. line:sub(a + c1 + 2)
            end
        end
    end
end
end

local function drawContent(win)
    local cw, ch = win.buf.getSize()
    if isGraphical(win) and pixelOn then
        local c = win.canvas
        local rows = c:view()
        local FW, FH = pixel.FW, pixel.FH
        local ox = c.padX or 0
        local function at(px, py)
            local r = rows[py + 1]
            return PAL.nearestHex(c, r and r:byte(px + ox + 1) or 15)
        end
        local blank, black = string.rep(" ", cw), string.rep("f", cw)
        for row = 1, ch do
            local line = black
            if row == ch then
                local t = {}
                for x = 1, cw do t[x] = at((x - 1) * FW + 3, ch * FH - 2) end
                line = table.concat(t)
            end
            if cw >= 2 then
                local py = (row - 1) * FH + 4
                line = at(1, py) .. line:sub(2, cw - 1) .. at(cw * FW - 2, py)
            end
            frame.setCursorPos(win.x, win.y + row)
            frame.blit(blank, line, line)
        end
    else
        for row = 1, ch do
            local t, f, b = win.buf.getLine(row)
            frame.setCursorPos(win.x, win.y + row)
            frame.blit(t, f, b)
        end
    end
end

-- Przyciski okna jak w macOS - po lewej stronie paska tytulu: zamknij
-- (czerwony), minimalizuj (zolty), maksymalizuj (zielony). Okno
-- nieaktywne ma szare kropki - kolorowe, gdy kursor jest nad przyciskami;
-- wtedy kazdy pokazuje symbol swojej akcji. W trybie graficznym pasek
-- tytulu i ramke rysuje gui/frames.lua (w pikselach).
local LIGHTS = {
    { part = "close", color = "lightClose", symbol = "\215" },
    { part = "min", color = "lightMin", symbol = "-" },
    { part = "max", color = "lightMax", symbol = "+" },
}

-- Przycisk pod kursorem: px, py - piksel ekranu (tryb graficzny), rx -
-- kolumna paska tytulu od 1 (tekstowy: kropki w kolumnach 2, 4 i 6).
local function lightAt(win, rx, px, py)
    if pixelOn and PAL.fr and px then
        return PAL.fr.lightAt(px - (win.x - (win.maximized and 1 or 2)) * pixel.FW, py - (win.y - 1) * pixel.FH)
    end
    if rx >= 1 and rx <= 6 then return LIGHTS[math.floor((rx + 1) / 2)].part end
end

local function drawWindow(win)
    local active = win == focused
    local w = win.w
    -- pasek tytulu: " o o o    Tytul    " (tytul na srodku, za przyciskami)
    local tbg = HEX[active and T.titleActive or T.titleInactive]
    local tfg = HEX[active and T.titleActiveText or T.titleInactiveText]
    local hover = hoverWin == win and hoverPart
    local text, fg = " ", tfg
    for _, l in ipairs(LIGHTS) do
        local mark = "\7"
        if hover then mark = (l.part == "max" and win.maximized) and "\18" or l.symbol end
        text = text .. mark .. " "
        fg = fg .. HEX[(active or hover) and T[l.color] or T.lightOff] .. tfg
    end
    local title = ui.trunc(win.title, math.max(0, w - 8))
    local tx = math.max(8, math.floor((w - #title) / 2) + 1)
    if tx + #title - 1 > w then tx = 8 end
    text = (text .. string.rep(" ", tx - 8) .. title .. string.rep(" ", w)):sub(1, w)
    fg = (fg .. string.rep(tfg, w)):sub(1, w)
    frame.setCursorPos(win.x, win.y)
    frame.blit(text, fg, string.rep(tbg, w))
    -- zawartosc okna (okno graficzne: piksele wklei kompozytor pikselowy)
    drawContent(win)
    -- ramka na koncu: przedluza krawedz tytulu i tresci o pol komorki
    if not win.maximized then border(win, active and T.borderActive or T.borderInactive) end
end

--[[ Ramka okna w pikselach (gui/frames.lua): warstwa okna w komorkach
     PAL.ch[y][x] - sama warstwa K albo lista warstw od dolu. Pasek tytulu,
     boki i dol przykrywaja to, co pod spodem, a rogi i cien sa
     polprzezroczyste - dopisywane na wierzch (komorka bez innych ramek
     dostaje sama K). Po coverWindow, przed nastepnym oknem. ]]
function PAL.frameCells(win)
    local K = PAL.fr.get(win, { active = win == focused, hover = hoverWin == win and hoverPart or nil,
        shadow = shadowsOn() })
    local FW, FH = pixel.FW, pixel.FH
    local x1, x2, yb = win.x - 1, win.x + win.w, win.y + win.h
    K.x0 = (win.maximized and win.x - 1 or win.x - 2) * FW
    K.y0 = (win.y - 1) * FH
    -- okno tekstowe: wnetrze dolnych rogow w kolorze brzegu tresci
    K.fillL, K.fillR = nil, nil
    if not win.maximized and not isGraphical(win) and yb - 1 >= 1 and yb - 1 <= H then
        K.fillL = HEXIDX[cellAt(win.x, yb - 1)[5]]
        K.fillR = HEXIDX[cellAt(x2 - 1, yb - 1)[6]]
    end
    K.sig = K.tok .. "@" .. K.x0 .. "," .. K.y0 .. ":" .. tostring(K.fillL) .. tostring(K.fillR)
    local CH = PAL.ch
    local maxY = H - bar.h
    -- own: w komorce jest tez tresc okna (dolne rogi okna graficznego)
    local function put(x, y, over, own)
        if x < 1 or x > W or y < 1 or y > maxY then return end
        local row = CH[y]
        if not row then
            row = {}
            CH[y] = row
        end
        local l = over and row[x]
        if not l then
            row[x] = K
            return
        elseif l.ow then
            l = { l, K }
            row[x] = l
        else
            l[#l + 1] = K
        end
        if own then l.content = K end
    end
    for x = win.x, x2 - 1 do put(x, win.y) end
    if win.maximized then return end
    for y = win.y + 1, yb - 1 do
        put(x1, y)
        put(x2, y)
    end
    for x = win.x, x2 - 1 do put(x, yb) end
    put(x1, win.y, true)
    put(x2, win.y, true)
    local g = isGraphical(win)
    put(x1, yb, true, g)
    put(x2, yb, true, g)
    if K.shadow then
        for y = win.y, yb + 1 do
            put(x1 - 1, y, true)
            put(x2 + 1, y, true)
        end
        for x = x1, x2 do put(x, yb + 1, true) end
    end
end

local function clockString()
    if cfg.clock == "real" then
        return os.date("%H:%M")
    end
    return textutils.formatTime(os.time(), true)
end

-- ---------------------------------------------------------------------
-- Pasek zadan w trybie graficznym: 2 wiersze (18 pikseli) rysowane
-- w pikselach (lib/pui.lua) - polprzezroczyste tlo z przeswitujaca
-- tapeta, przycisk Start z gradientem, przyciski okien z ikonami
-- aplikacji i nazwami (czcionka proporcjonalna), uzytkownik i zegar.
-- Element pod kursorem jest podswietlony.
-- ---------------------------------------------------------------------
do
local BAR_COLORS = {
    light = {
        base = 0xECECF1, alpha = 0.80, line = 0xB2B2BA, light = 0xFBFBFD,
        hover = 0xDADAE1, active = 0xFFFFFF, activeLine = 0xC3C3CB, open = 0xD0D0D8,
        text = 0x1C1C1E, sub = 0x55555C, min = 0x8E8E93, accent = 0x0A84FF,
        start = { 0xFFB84D, 0xFFA733, 0xF7961A, 0xEE880D }, startHover = { 0xFFC468, 0xFFB347, 0xFCA22B, 0xF5951C },
        startOpen = { 0xE5800C, 0xDC780A, 0xD27008, 0xC86806 }, startText = 0xFFFFFF,
    },
    dark = {
        base = 0x1E1E21, alpha = 0.80, line = 0x050506, light = 0x3A3A3F,
        hover = 0x37373C, active = 0x4B4B51, activeLine = 0x5E5E65, open = 0x2E2E33,
        text = 0xF2F2F7, sub = 0xB4B4BA, min = 0x7C7C82, accent = 0x0A84FF,
        start = { 0xFFB84D, 0xFFA733, 0xF7961A, 0xEE880D }, startHover = { 0xFFC468, 0xFFB347, 0xFCA22B, 0xF5951C },
        startOpen = { 0xE5800C, 0xDC780A, 0xD27008, 0xC86806 }, startText = 0xFFFFFF,
    },
}
local BY, BHT, TY = 2, 15, 6     -- przyciski: wiersze 2-16; gora liter: 6
local byte = string.byte

-- kolory paska w palecie (po zmianie motywu - od nowa)
local function colorsFor(theme)
    local pal = bar.pal
    if bar.themeKey ~= theme then
        bar.themeKey, bar.C = theme, nil
        for i = pal.first, pal.last do PAL.icons.palette[i] = nil end
        PAL.icons.palVersion = PAL.icons.palVersion + 1
        pal:reset()
        if bar.pm then bar.pm.reset() end
        if PAL.fr then PAL.fr.reset() end
    end
    if bar.C then return bar.C end
    local spec = BAR_COLORS[theme]
    local C = {}
    for k, v in pairs(spec) do
        if type(v) == "table" then
            -- gradient: 4 kolory rozciagniete na wysokosc przycisku
            local list = {}
            for j = 1, BHT do list[j] = pal:color(v[math.min(#v, math.floor((j - 1) * #v / BHT) + 1)]) end
            C[k] = list
        elseif k ~= "alpha" then
            C[k] = pal:color(v)
        end
    end
    C.tint = {}
    for i = 0, 15 do C.tint[i] = pal:mix(i, C.base, spec.alpha) end
    bar.C = C
    return C
end

-- mala ikona aplikacji okna (12 x 13 z ikony .ipx) albo nil
local function miniIcon(win)
    local app = win.app and appById[win.app]
    local px = app and app.pixelIcon
    if not px then return nil, app end
    bar.mini = bar.mini or setmetatable({}, { __mode = "k" })
    local m = bar.mini[px]
    if not m then
        m = bar.pui.minify(px, 2)
        bar.mini[px] = m
    end
    return m, app
end

local function drawTaskIcon(S, C, win, x, y)
    local F = bar.font
    local m, app = miniIcon(win)
    if m then
        S:image(m, x, y)
        return
    end
    -- bez ikony pikselowej: zaokraglony kwadrat w kolorze aplikacji z litera
    local col = app and app.color and HEXIDX[HEX[app.color]] or 8
    S:rrect(x, y, 12, 12, 3, col, bar.pal, C.base)
    local letter = (win.title or "?"):sub(1, 1):upper()
    S:text(F, x + math.floor((12 - F:width(letter, true)) / 2), y + 3, letter, 0, true)
end

local function hoverBox(S, C, it, color)
    S:rrect(it.x1, BY, it.x2 - it.x1 + 1, BHT, 4, color or C.hover, bar.pal, C.base)
end

function bar.drawPixel()
    local F, pal = bar.font, bar.pal
    local FW, FH = pixel.FW, pixel.FH
    local BW, BH = W * FW, bar.h * FH
    local theme = (ui.themeName == "dark") and "dark" or "light"
    local C = colorsFor(theme)

    -- uklad (w pikselach): Start | okna ... | zegar (konto - w menu Start)
    local items = {}
    local startLabel = W >= 30 and "Start" or nil
    local sw = startLabel and (9 + 7 + 5 + F:width(startLabel, true) + 10) or 25
    items[1] = { kind = "start", key = "start", x1 = 3, x2 = 3 + sw - 1 }
    bar.clock = clockString()
    local clock = { kind = "clock", key = "clock", x2 = BW - 4 }
    clock.x1 = clock.x2 - (F:width(bar.clock) + 16) + 1
    local left, right = items[1].x2 + 8, clock.x1 - 8
    local n, gap = #taskOrder, 3
    if n > 0 then
        local avail = right - left + 1
        local bw = math.min(118, math.floor((avail + gap) / n) - gap)
        local shown, iconOnly = n, false
        if bw < 46 then
            iconOnly, bw = true, 24
            if n * (bw + gap) - gap > avail then shown = math.max(0, math.floor((avail + gap) / (bw + gap)) - 1) end
        end
        local x = left
        for i = 1, shown do
            local win = taskOrder[i]
            items[#items + 1] = { kind = "task", key = "task:" .. win.pid, x1 = x, x2 = x + bw - 1, win = win, iconOnly = iconOnly }
            x = x + bw + gap
        end
        if shown < n then items[#items + 1] = { kind = "more", key = "more", x1 = x, x2 = x + 23, n = n - shown } end
    end
    items[#items + 1] = clock
    bar.items = items

    -- podpis stanu: rysujemy od nowa tylko, gdy cos sie zmienilo
    local parts = { theme, W, H, backKey, bar.hover or "-", menu and menu.kind or "-", focused and focused.pid or 0, bar.clock }
    for _, it in ipairs(items) do
        local w = it.win
        parts[#parts + 1] = it.key .. ":" .. it.x1 .. ":" .. it.x2 .. ":" .. (w and (w.title .. (w.minimized and "/m" or "")) or (it.n or ""))
    end
    local sig = table.concat(parts, "|")
    if sig == bar.sig and bar.surf then return end
    bar.sig = sig

    local S = bar.surf
    if S then S:resize(BW, BH, C.base) else S = bar.pui.surface(BW, BH, C.base) bar.surf = S end
    -- tlo: tapeta pod paskiem rozjasniona (motyw jasny) / przyciemniona (ciemny)
    local px, tint = S.px, C.tint
    local top = (H - bar.h) * FH
    for r = 0, BH - 1 do
        local src = backPix and backPix[top + r + 1]
        local b = r * BW
        if src then
            for x = 1, BW do px[b + x] = tint[byte(src, x) or 15] or C.base end
        else
            for x = 1, BW do px[b + x] = C.base end
        end
    end
    S:fill(0, 0, BW, 1, C.line)
    S:fill(0, 1, BW, 1, C.light)

    for _, it in ipairs(items) do
        local w = it.x2 - it.x1 + 1
        local hov = bar.hover == it.key
        if it.kind == "start" then
            local open = menu and menu.kind == "start"
            S:rrect(it.x1, BY + 1, w, BHT, 5, pal:mix(C.base, 15, 0.22), pal, C.base)
            S:rrect(it.x1, BY, w, BHT, 5, open and C.startOpen or (hov and C.startHover or C.start), pal, C.base)
            S:symbol("grid", it.x1 + 9, TY, C.startText)
            if startLabel then S:text(F, it.x1 + 9 + 7 + 5, TY, startLabel, C.startText, true) end
        elseif it.kind == "task" then
            local win = it.win
            local act = win == focused
            if act then
                S:rrect(it.x1, BY, w, BHT, 4, C.activeLine, pal, C.base)
                S:rrect(it.x1 + 1, BY + 1, w - 2, BHT - 2, 3, C.active, pal)
            elseif hov then
                hoverBox(S, C, it)
            end
            local ix = it.iconOnly and (it.x1 + math.floor((w - 12) / 2)) or (it.x1 + 5)
            drawTaskIcon(S, C, win, ix, 3)
            if not it.iconOnly then
                local tx = ix + 12 + 5
                S:text(F, tx, TY, F:fit(win.title or "", it.x2 - 5 - tx), win.minimized and C.min or C.text)
            end
            if act then S:rrect(ix + 2, BY + BHT - 2, 8, 2, 1, C.accent, pal) end
        elseif it.kind == "more" then
            if hov then hoverBox(S, C, it) end
            local label = "+" .. it.n
            S:text(F, it.x1 + math.floor((w - F:width(label, true)) / 2), TY, label, C.text, true)
        elseif it.kind == "clock" then
            if hov then hoverBox(S, C, it) end
            S:text(F, it.x1 + 8, TY, bar.clock, C.text)
        end
    end
end

-- Paleta pulpitu dla biezacego motywu (przed rysowaniem okien: ramki
-- w pikselach biora z niej kolory).
function bar.syncTheme()
    if bar.pal then colorsFor((ui.themeName == "dark") and "dark" or "light") end
end

-- 9 wierszy pikseli r-tego wiersza paska (1..bar.h) w kolorach prawdziwej palety
function bar.rows(r)
    local lut = bar.lut()
    local out = {}
    for i = 0, pixel.FH - 1 do out[i + 1] = bar.surf:rowString((r - 1) * pixel.FH + i, lut) end
    return out
end
end

-- Element paska pod pozycja pos (piksel w trybie graficznym, komorka w tekstowym).
function bar.itemAt(pos)
    for _, it in ipairs(bar.items) do
        if pos >= it.x1 and pos <= it.x2 then return it end
    end
end

-- Pasek zadan w trybie tekstowym (komputery bez grafiki): jeden wiersz.
local function drawTaskbar()
    if bar.on then return bar.drawPixel() end
    frame.setCursorPos(1, H)
    frame.setBackgroundColor(T.taskbar)
    frame.clearLine()
    -- przycisk Start
    local label = " \4 Start "
    local items = { { kind = "start", key = "start", x1 = 1, x2 = #label } }
    frame.setCursorPos(1, H)
    frame.setBackgroundColor((menu and menu.kind == "start") and T.startOpen or T.start)
    frame.setTextColor(T.startText)
    frame.write(label)
    -- zegar (konto i sesja - w menu Start)
    bar.clock = clockString()
    local clock = " " .. bar.clock .. " "
    local clockX = W - #clock + 1
    frame.setCursorPos(clockX, H)
    frame.setBackgroundColor(T.clock)
    frame.setTextColor(T.clockText)
    frame.write(clock)
    -- przyciski okien (gdy sie nie mieszcza - ostatni przycisk "+N" z lista)
    local n = #taskOrder
    local x = #label + 2
    local avail = clockX - 1 - x
    local shown = n
    local bw = n > 0 and math.min(14, math.floor((avail + 1) / n) - 1) or 0
    if n > 0 and bw < 5 then
        bw = 5
        shown = math.max(0, math.floor((avail + 1) / (bw + 1)) - 1)
    end
    for i = 1, (n > 0 and shown or 0) do
        local win = taskOrder[i]
        local bg, fg = T.task, T.taskText
        if win == focused then
            bg, fg = T.taskActive, T.taskActiveText
        elseif win.minimized then
            fg = T.taskMinText
        end
        frame.setCursorPos(x, H)
        frame.setBackgroundColor(bg)
        frame.setTextColor(fg)
        frame.write(ui.pad(" " .. win.title, bw))
        items[#items + 1] = { kind = "task", key = "task:" .. win.pid, x1 = x, x2 = x + bw - 1, win = win }
        x = x + bw + 1
    end
    if n > 0 and shown < n then
        local more = ui.pad(" +" .. (n - shown), bw)
        frame.setCursorPos(x, H)
        frame.setBackgroundColor(T.task)
        frame.setTextColor(colors.yellow)
        frame.write(more)
        items[#items + 1] = { kind = "more", key = "more", x1 = x, x2 = x + bw - 1, n = n - shown }
    end
    items[#items + 1] = { kind = "clock", key = "clock", x1 = clockX, x2 = W }
    bar.items = items
end

local function drawMenu()
    local m = menu
    -- tryb graficzny: menu w pikselach (sklada je flushPixels)
    if m.P then return bar.pm.render(m) end
    local y = m.y
    if m.header then
        frame.setCursorPos(m.x, y)
        frame.setBackgroundColor(T.menuHeader)
        frame.setTextColor(T.menuHeaderText)
        frame.write(ui.pad(" " .. ui.ascii(m.header), m.w))
        y = y + 1
    end
    for i, it in ipairs(m.items) do
        frame.setCursorPos(m.x, y)
        frame.setBackgroundColor(T.menu)
        if it == "-" then
            frame.setTextColor(T.menuSep)
            frame.write(string.rep("\140", m.w))
        else
            local sel = m.sel == i
            frame.setBackgroundColor(sel and T.menuSel or T.menu)
            frame.setTextColor(it.disabled and T.menuDisabled or (sel and T.menuSelText or T.menuText))
            local label = "   " .. ui.ascii(it.label)
            if it.sub then label = ui.pad(label, m.w - 2) .. "\16" end
            frame.write(ui.pad(label, m.w))
            if it.color then
                frame.setCursorPos(m.x + 1, y)
                frame.setBackgroundColor(it.color)
                frame.write(" ")
            end
        end
        y = y + 1
    end
    if pixelOn then cover(m.x, m.y, m.x + m.w - 1, m.y + m.h - 1, false) end
    shadow(m.x, m.y, m.w, m.h)
end

local function toastWidth(t)
    local w = 0
    for _, l in ipairs(t.lines) do w = math.max(w, #l) end
    return w + 3
end

-- Powiadomienia w prawym dolnym rogu, nad paskiem zadan (najnowsze na dole).
-- W pikselach - karty z gui/menus.lua (skladane w flushPixels, bar.tp).
local function drawToasts()
    bar.tp = nil
    if pixelOn and bar.pm then
        local shadow = shadowsOn() and (ui.themeName == "dark" and 0.55 or 0.3) or nil
        bar.pm.toasts(toasts, { w = W * pixel.FW, top = (H - bar.h) * pixel.FH, shadow = shadow })
        local tp = {}
        for _, t in ipairs(toasts) do
            t.x = nil
            if t.P then
                t.P.r1, t.P.r2 = bar.pm.rows(t, pixel.FH)
                tp[#tp + 1] = t
            end
        end
        bar.tp = tp[1] and tp or nil
        return
    end
    local y = H - bar.h
    for i = #toasts, 1, -1 do
        local t = toasts[i]
        local w = toastWidth(t)
        local x = W - w
        y = y - #t.lines
        if y < 1 then
            t.x = nil
        else
            t.x, t.y, t.w, t.h = x, y, w, #t.lines
            for j, l in ipairs(t.lines) do
                frame.setCursorPos(x, y + j - 1)
                frame.setBackgroundColor(LEVEL_COLOR[t.level] or LEVEL_COLOR.info)
                frame.write(" ")
                frame.setBackgroundColor(T.toast)
                frame.setTextColor(T.toastText)
                frame.write(ui.pad(" " .. l, w - 1))
            end
            if pixelOn then cover(x, y, x + w - 1, y + t.h - 1, false) end
            shadow(x, y, w, t.h)
        end
        y = y - 1
    end
end

-- Kursor tekstowy aktywnego okna (np. migajacy kursor w terminalu):
-- zwraca polozenie na ekranie i kolor albo nil.
local function cursorInfo()
    local win = overlay or focused
    if not win or win.minimized or (menu and not overlay) or isGraphical(win) then return nil end
    local cx, cy = win.buf.getCursorPos()
    local cw, ch = win.buf.getSize()
    local sx, sy = win.x + cx - 1, win.y + cy
    local maxY = overlay and H or (H - bar.h)
    if win.buf.getCursorBlink() and cx >= 1 and cx <= cw and cy >= 1 and cy <= ch
        and sx >= 1 and sx <= W and sy >= 1 and sy <= maxY then
        return sx, sy, win.buf.getTextColor()
    end
end

-- ---------------------------------------------------------------------
-- Wyjscie na ekran: tryb tekstowy
-- ---------------------------------------------------------------------
local function flushText()
    for y = 1, H do
        local t, f, b = frame.getLine(y)
        local last = lastFrame[y]
        if not last or last[1] ~= t or last[2] ~= f or last[3] ~= b then
            native.setCursorPos(1, y)
            native.blit(t, f, b)
            lastFrame[y] = { t, f, b }
        end
    end
    local sx, sy, color = cursorInfo()
    if sx then
        native.setTextColor(color)
        native.setCursorPos(sx, sy)
        native.setCursorBlink(true)
    else
        native.setCursorBlink(false)
    end
end

-- ---------------------------------------------------------------------
-- Wyjscie na ekran: tryb pikselowy (CraftOS-PC)
-- ---------------------------------------------------------------------
-- Na CraftOS-PC ekran jest zawsze w trybie graficznym: cala klatka jest
-- rysowana jako piksele (tekst czcionka CC), co daje tapete w pelnej
-- rozdzielczosci, litery bez tla na pulpicie i okna graficzne obok tekstu.
-- Tryb tekstowy zostaje tylko dla komputerow bez grafiki (CC w Minecrafcie).
local function needPixelMode()
    return PX ~= nil
end

-- Przywraca domyslne kolory 0-15 (w trybie 2 indeksy sa "surowe").
local function resetPalette()
    for i = 0, 15 do PX.real_setPalette(i, pixel.unpackRGB(pixel.DEFAULT_PALETTE[i])) end
end

local function setPixelMode(on)
    if on == pixelOn then return end
    if on then
        native.setCursorBlink(false)
        PX.real.setGraphicsMode(2)
        resetPalette()
        lastSig, PAL.key, PAL.hw, PAL.maps = {}, nil, {}, {}
        PAL.hwGen = PAL.hwGen + 1
    else
        resetPalette()
        -- kolory 16-255 jak po starcie CraftOS-PC (czarne) - dla kolejnych programow
        for i = 16, 255 do PX.real_setPalette(i, 0, 0, 0) end
        PX.real.setGraphicsMode(0)
        lastFrame = {}
    end
    pixelOn = on
end

-- ---------------------------------------------------------------------
-- Paleta: okna dziela jedna prawdziwa palete 256 kolorow. Kolory 0-15
-- naleza zawsze do systemu (ramki, paski, tekst), wiec okno, ktore zmienia
-- swoje kolory (tekstowe albo graficzne), dostaje na nie wolne miejsca
-- 16-255, a jego piksele sa przemapowywane. Pierwszenstwo ma aktywne okno,
-- potem okna od gory; gdy miejsc braknie - najblizszy dostepny kolor.
-- ---------------------------------------------------------------------
local allocatePalette
do
local DEFAULT_RGB = {}

local function rgbDist(a, b)
    local dr, dg, db = a[1] - b[1], a[2] - b[2], a[3] - b[3]
    return dr * dr * 3 + dg * dg * 4 + db * db * 2
end

local function sameRGB(a, b)
    return math.abs(a[1] - b[1]) < 1e-4 and math.abs(a[2] - b[2]) < 1e-4 and math.abs(a[3] - b[3]) < 1e-4
end

local BLACK_RGB = { 0, 0, 0 }

function allocatePalette()
    -- okna z wlasnymi kolorami: aktywne, potem od gory
    local list = {}
    local function add(win)
        local c = win.canvas
        if c and not win.minimized and next(c.palette) then list[#list + 1] = c end
    end
    if overlay then
        add(overlay)              -- ekran logowania (graficzny) - caly ekran
    elseif focused then
        add(focused)
    end
    -- kolory ikon pikselowych pulpitu: zaraz po aktywnym oknie
    if not PAL.icons and registry then
        local pal = {}
        for i, v in pairs(registry.ICON_PALETTE or {}) do pal[i] = { pixel.unpackRGB(v) } end
        PAL.icons = { mode = 2, palette = pal, palVersion = 1 }
    end
    if PAL.icons and next(PAL.icons.palette) and not overlay then list[#list + 1] = PAL.icons end
    if not overlay then
        for i = #windows, 1, -1 do
            if windows[i] ~= focused then add(windows[i]) end
        end
    end
    local keyParts = {}
    for i, c in ipairs(list) do keyParts[i] = tostring(c) .. ":" .. c.palVersion .. ":" .. c.mode end
    local key = table.concat(keyParts, "|")
    if key == PAL.key then return end
    PAL.key = key

    local want = {}          -- miejsce -> kolor
    for i = 0, 15 do
        if not DEFAULT_RGB[i] then DEFAULT_RGB[i] = { pixel.unpackRGB(pixel.DEFAULT_PALETTE[i]) } end
        want[i] = DEFAULT_RGB[i]
    end
    local function freeSlot(prefer)
        if prefer and prefer >= 16 and not want[prefer] then return prefer end
        for s = 255, 16, -1 do if not want[s] then return s end end
    end
    local function exact(p)
        for s = 16, 255 do if want[s] and sameRGB(want[s], p) then return s end end
    end
    local function nearest(p)
        local best, bd = 15, math.huge
        for s = 0, 255 do
            local q = want[s]
            if q then
                local d = rgbDist(p, q)
                if d < bd then best, bd = s, d end
            end
        end
        return best
    end
    local maps, changed = {}, false
    for _, c in ipairs(list) do
        local idx = {}
        c.slotOf = c.slotOf or {}
        if c.mode == 2 then
            for i = 16, 255 do
                local p = c.palette[i]
                if p then
                    if not want[i] then
                        want[i] = p                      -- to samo miejsce (bez przemapowania)
                    elseif not sameRGB(want[i], p) then
                        local s = exact(p) or freeSlot(c.slotOf[i])
                        if s then want[s] = want[s] or p else s = nearest(p) end
                        idx[i], c.slotOf[i] = s, s
                    end
                end
            end
        end
        for i = 0, 15 do
            local p = c.palette[i]
            if p and not sameRGB(p, DEFAULT_RGB[i]) then
                local s = exact(p) or freeSlot(c.slotOf[i])
                if s then want[s] = want[s] or p else s = nearest(p) end
                idx[i], c.slotOf[i] = s, s
            end
        end
        local pix, sig = nil, {}
        for i, s in pairs(idx) do
            pix = pix or {}
            pix[pixel.CHR[i]] = pixel.CHR[s]
            sig[#sig + 1] = i .. ">" .. s
        end
        table.sort(sig)
        local m = { pix = pix, idx = next(idx) and idx or nil, sig = table.concat(sig, ",") }
        local old = PAL.maps[c]
        if not old or old.sig ~= m.sig then changed = true end
        maps[c] = m
    end
    for c in pairs(PAL.maps) do if not maps[c] then changed = true end end
    PAL.maps = maps
    -- prawdziwa paleta: tylko to, co sie zmienilo (wolne miejsca - czarne,
    -- jak nieustawione kolory 16-255 w CraftOS-PC)
    for s = 16, 255 do
        local p = want[s] or BLACK_RGB
        local h = PAL.hw[s]
        if not h or not sameRGB(h, p) then
            PX.real_setPalette(s, p[1], p[2], p[3])
            PAL.hw[s] = { p[1], p[2], p[3] }
            PAL.hwGen = PAL.hwGen + 1
        end
    end
    if changed then
        PAL.gen = PAL.gen + 1
        lastSig = {}
    end
end

--[[ Kolor posredni w prawdziwej palecie: piksel ekranu under (indeks
     0-255) zmieszany z kolorem hex (0xRRGGBB) w proporcji t (0-1) ->
     najblizszy kolor palety. Do wygladzania brzegow i cieni menu. ]]
local cache, cacheGen = {}, nil
local Rr, Gg, Bb = {}, {}, {}
function PAL.blend(under, hex, t)
    if cacheGen ~= PAL.hwGen then
        cache, cacheGen = {}, PAL.hwGen
        for s = 0, 255 do
            local p = (s < 16 and { pixel.unpackRGB(pixel.DEFAULT_PALETTE[s]) }) or PAL.hw[s] or BLACK_RGB
            Rr[s], Gg[s], Bb[s] = p[1], p[2], p[3]
        end
    end
    local tq = math.floor(t * 32 + 0.5)
    local key = (under * 33 + tq) * 16777216 + hex
    local v = cache[key]
    if v then return v end
    local f = tq / 32
    local ur, ug, ub = Rr[under] or 0, Gg[under] or 0, Bb[under] or 0
    local r = ur + ((math.floor(hex / 65536) % 256) / 255 - ur) * f
    local g = ug + ((math.floor(hex / 256) % 256) / 255 - ug) * f
    local b = ub + ((hex % 256) / 255 - ub) * f
    local best, bd = under, math.huge
    for s = 0, 255 do
        local dr, dg, db = Rr[s] - r, Gg[s] - g, Bb[s] - b
        local d = dr * dr * 3 + dg * dg * 4 + db * db * 2
        if d < bd then best, bd = s, d end
    end
    cache[key] = best
    return best
end
end

-- ---------------------------------------------------------------------
-- Warstwy klatki (tryb graficzny)
-- ---------------------------------------------------------------------
-- Nowa klatka: cala powierzchnia to pulpit (desktop = true: tlo przezroczyste,
-- widac tapete) albo nieprzezroczysty tekst (ekran logowania).
local function beginLayers(desktop)
    PAL.edges = {}
    PAL.ch = {}
    for y = 1, H do
        owner[y], shadeAt[y], outlineAt[y], spriteAt[y] = {}, {}, {}, {}
        local row = {}
        if desktop and y <= H - bar.h then
            for x = 1, W do row[x] = true end
        end
        clearAt[y] = row
    end
end

-- Przyciemnienie kolorow 0-15 w pikselach tapety: cienie (o ton) i
-- podkladka pod podpisem na "ruchliwej" tapecie (o dwa tony).
local SHADE_IDX, SHADE2_IDX = {}, {}
for k, v in pairs(SHADE) do SHADE_IDX[HEXIDX[k]] = HEXIDX[v] end
for k, v in pairs(SHADE_IDX) do SHADE2_IDX[k] = SHADE_IDX[v] end

--[[ Tapeta pod komorka (zapamietane do zmiany tapety):
     cellLum  - srednia jasnosc pikseli (0-255),
     cellBusy - "ruchliwosc": srednia roznica jasnosci sasiednich pikseli
                (0 = gladki kolor, ~40-70 dithering, >100 wzory co 1-2 px). ]]
do
local lumCache, busyCache, lumKey = {}, {}, nil
local LUM = {}
local function measure(x, y)
    if lumKey ~= backKey then lumCache, busyCache, lumKey = {}, {}, backKey end
    local k = y * 1024 + x
    if lumCache[k] then return lumCache[k], busyCache[k] end
    if not LUM[0] then for i = 0, 15 do LUM[i] = wallpaperLib.luminance(i) end end
    local FW, FH = pixel.FW, pixel.FH
    local sum, n, diff, pairs_ = 0, 0, 0, 0
    local px0 = (x - 1) * FW
    local prev = nil
    for r = 1, FH do
        local row = backPix[(y - 1) * FH + r]
        if row then
            local cur = {}
            local last
            for i = 1, FW do
                local l = LUM[row:byte(px0 + i) or 15] or 0
                cur[i] = l
                sum, n = sum + l, n + 1
                if last then diff, pairs_ = diff + math.abs(l - last), pairs_ + 1 end
                if prev then diff, pairs_ = diff + math.abs(l - prev[i]), pairs_ + 1 end
                last = l
            end
            prev = cur
        end
    end
    local lum = n > 0 and sum / n or 0
    local busy = pairs_ > 0 and diff / pairs_ or 0
    lumCache[k], busyCache[k] = lum, busy
    return lum, busy
end
function cellLum(x, y)
    if not backPix then return wallpaperLib.luminance(HEX[wallpaper()] or "9") end
    local lum = measure(x, y)
    return lum
end
function cellBusy(x, y)
    if not backPix then return 0 end
    local _, busy = measure(x, y)
    return busy
end
end

--[[ Naklada ikony pikselowe (spriteAt) na gotowe piksele wiersza ekranu y:
     xs - kolumny z ikonami. Piksel 255 - przezroczysty, 254 - cien
     (przyciemnienie tego, co pod spodem), inne - kolor ikony (logiczny
     indeks: 0-15 systemowe, 206-253 paleta ikon -> miejsce prawdziwej palety). ]]
local overlaySprites
do
local lut, dark, lutGen = {}, {}, nil
local DARK = nil                -- logiczny kolor -> ciemniejszy logiczny kolor
local function darkTable()
    local rgb = {}
    for i = 0, 15 do rgb[i] = { pixel.unpackRGB(pixel.DEFAULT_PALETTE[i]) } end
    for i, v in pairs(registry and registry.ICON_PALETTE or {}) do rgb[i] = { pixel.unpackRGB(v) } end
    local t = {}
    for i, c in pairs(rgb) do
        if i < 16 then
            t[i] = SHADE_IDX[i] or i
        else
            local want = { c[1] * 0.6, c[2] * 0.6, c[3] * 0.62 }
            local best, bd = 15, math.huge
            for j, q in pairs(rgb) do
                local dr, dg, db = q[1] - want[1], q[2] - want[2], q[3] - want[3]
                local d = dr * dr * 3 + dg * dg * 4 + db * db * 2
                if d < bd then best, bd = j, d end
            end
            t[i] = best
        end
    end
    return t
end
local function buildLut()
    DARK = DARK or darkTable()
    local m = PAL.icons and PAL.maps[PAL.icons]
    local pix = m and m.pix
    for v = 0, 253 do
        local c = pixel.CHR[v]
        lut[v] = (pix and pix[c] or c):byte()
    end
    for v = 0, 253 do dark[v] = lut[DARK[v] or v] end
    lutGen = PAL.gen
end
-- logiczne kolory pulpitu (ikony, pasek zadan) -> miejsca prawdziwej palety
function bar.lut()
    if lutGen ~= PAL.gen then buildLut() end
    return lut
end
function overlaySprites(out, y, xs)
    if lutGen ~= PAL.gen then buildLut() end
    local FW, FH = pixel.FW, pixel.FH
    local srow, shd, own = spriteAt[y], shadeAt[y], owner[y]
    local floor, char, unpack = math.floor, string.char, table.unpack
    for _, x in ipairs(xs) do
        local sp = srow[x]
        local rows, cx, cy, dim = sp[1].rows, sp[2] * FW, sp[3] * FH, sp[4]
        local mask = own[x] == nil and shd[x] or nil
        if mask and mask >= 64 then mask = mask - 64 end
        local a = (x - 1) * FW
        for r = 1, FH do
            local src = rows[cy + r]
            if src then
                local base = out[r]
                local px = { base:byte(a + 1, a + FW) }
                local any = false
                for i = 1, FW do
                    local v = src:byte(cx + i)
                    if v == 254 then
                        px[i] = SHADE_IDX[px[i]] or px[i]
                        any = true
                    elseif v and v ~= 255 then
                        local shaded = dim
                        if mask and not shaded then
                            local sub = floor((r - 1) / 3) * 2 + floor((i - 1) / 3)
                            shaded = floor(mask / 2 ^ sub) % 2 == 1
                        end
                        px[i] = shaded and dark[v] or lut[v]
                        any = true
                    end
                end
                if any then out[r] = base:sub(1, a) .. char(unpack(px)) .. base:sub(a + FW + 1) end
            end
        end
    end
end
end

local function flushPixels()
    allocatePalette()
    local cx, cy, ccolor = cursorInfo()
    if not blinkOn then cx = nil end
    -- kursor tylko w widocznej (nieprzykrytej) komorce swojego okna
    if cx and not overlay and owner[cy][cx] ~= focused then cx = nil end
    local opts = { back = backPix, shadeMap = SHADE_IDX, shadeMap2 = SHADE2_IDX }
    for y = 1, H do
        if bar.on and y > H - bar.h then
            -- pasek zadan (tryb graficzny): gotowe piksele z bar.render
            local sig = "bar|" .. bar.sig .. "|" .. PAL.gen
            if sig ~= lastSig[y] then
                PAL.draw(0, (y - 1) * pixel.FH, bar.rows(y - (H - bar.h)))
                lastSig[y] = sig
            end
        else
            local t, f, b = frame.getLine(y)
            local row = owner[y]
            local parts = { t, f, b, PAL.gen }
            local spans, cmap
            local clr, shd, otl, spr = clearAt[y], shadeAt[y], outlineAt[y], spriteAt[y]
            local useClear, useShade, useOutline, sprites
            local x = 1
            while x <= W do
                local win = row[x]
                if win then
                    local x2 = x
                    while x2 < W and row[x2 + 1] == win do x2 = x2 + 1 end
                    local c = win.canvas
                    local m = c and PAL.maps[c]
                    if c and isGraphical(win) then
                        spans = spans or {}
                        local py = (y - win.y - 1) * pixel.FH
                        spans[#spans + 1] = {
                            x1 = x, x2 = x2, rows = c:view(), map = m and m.pix,
                            px = (x - win.x) * pixel.FW + (c.padX or 0), py = py,
                        }
                        parts[#parts + 1] = win.pid .. ":" .. tostring(c:changed(py + 1, py + pixel.FH)) .. ":"
                            .. x .. ":" .. x2 .. ":" .. (x - win.x) .. ":" .. (y - win.y) .. ":" .. tostring(c:view())
                    elseif m and m.idx then
                        cmap = cmap or {}
                        for xx = x, x2 do cmap[xx] = m.idx end
                        parts[#parts + 1] = "m" .. x .. "-" .. x2
                    end
                    x = x2 + 1
                else
                    local sp = spr[x]
                    if sp then
                        sprites = sprites or {}
                        sprites[#sprites + 1] = x
                        parts[#parts + 1] = "p" .. x .. ":" .. tostring(sp[1]) .. sp[2] .. sp[3] .. (sp[4] and "d" or "")
                    end
                    if win == nil and clr[x] then
                        useClear = useClear or {}
                        useClear[x] = clr[x]
                        parts[#parts + 1] = "c" .. x .. "=" .. tostring(clr[x])
                        if shd[x] then
                            useShade = useShade or {}
                            useShade[x] = shd[x]
                            parts[#parts + 1] = "s" .. shd[x]
                        end
                        if otl[x] then
                            useOutline = useOutline or {}
                            useOutline[x] = otl[x]
                            parts[#parts + 1] = "o" .. otl[x]
                        end
                    end
                    x = x + 1
                end
            end
            if useClear then parts[#parts + 1] = backKey end
            -- ramki okien graficznych (wewnetrzna polowa = piksele okna)
            local edgeXs
            local erow = PAL.edges and PAL.edges[y]
            if erow and next(erow) then
                for xx = 1, W do
                    local e = erow[xx]
                    if e then
                        edgeXs = edgeXs or {}
                        edgeXs[#edgeXs + 1] = xx
                        parts[#parts + 1] = PAL.edgeSig(xx, y, e)
                    end
                end
            end
            -- ramki okien w pikselach (gui/frames.lua)
            local chXs
            local crow = PAL.ch and PAL.ch[y]
            if crow and next(crow) then
                local xx = 1
                while xx <= W do
                    local l = crow[xx]
                    if l then
                        chXs = chXs or {}
                        chXs[#chXs + 1] = xx
                        if l.ow then
                            -- komorki z ta sama jedna ramka: jeden podpis
                            local x2 = xx
                            while x2 < W and crow[x2 + 1] == l do
                                x2 = x2 + 1
                                chXs[#chXs + 1] = x2
                            end
                            parts[#parts + 1] = "F" .. xx .. "-" .. x2 .. ":" .. l.sig
                            xx = x2
                        else
                            local s = "F" .. xx
                            for _, K in ipairs(l) do s = s .. ":" .. K.sig end
                            parts[#parts + 1] = s
                        end
                    end
                    xx = xx + 1
                end
                if chXs then parts[#parts + 1] = "h" .. PAL.hwGen end
            end
            local curX, curC
            if cx and cy == y then
                curX, curC = cx, HEXIDX[HEX[ccolor]]
                parts[#parts + 1] = "k" .. cx .. ":" .. curC
            end
            -- powiadomienia (karty w pikselach), pod menu
            local tps
            if bar.tp then
                for _, t in ipairs(bar.tp) do
                    local P = t.P
                    if y >= P.r1 and y <= P.r2 then
                        tps = tps or {}
                        tps[#tps + 1] = t
                        parts[#parts + 1] = "T" .. tostring(P) .. P.sig .. ":" .. PAL.hwGen
                    end
                end
            end
            -- menu w pikselach (z cieniem) nad wszystkim
            local mp = menu and menu.P
            if mp and (y < mp.r1 or y > mp.r2) then mp = nil end
            if mp then parts[#parts + 1] = "M" .. tostring(mp) .. (mp.sig or "") .. ":" .. PAL.hwGen end
            local sig = table.concat(parts, "|")
            if sig ~= lastSig[y] then
                opts.py = (y - 1) * pixel.FH
                opts.clear, opts.shade, opts.outline, opts.cmap = useClear, useShade, useOutline, cmap
                local out = PX.renderer:row(t, f, b, spans, curX, curC, opts)
                if sprites then overlaySprites(out, y, sprites) end
                if edgeXs then PAL.applyEdges(out, y, edgeXs) end
                if chXs then PAL.fr.composite(out, y, chXs, crow, bar.lut(), PAL.blend, PAL.gen .. ":" .. PAL.hwGen) end
                if tps then
                    for _, t in ipairs(tps) do bar.pm.composite(t, out, y, pixel.FH, W * pixel.FW, bar.lut(), PAL.blend) end
                end
                if mp then bar.pm.composite(menu, out, y, pixel.FH, W * pixel.FW, bar.lut(), PAL.blend) end
                PAL.draw(0, (y - 1) * pixel.FH, out)
                lastSig[y] = sig
            end
        end
    end
end

-- Wychodzi z trybu pikselowego i oddaje prawdziwe funkcje terminala
-- (przy zamykaniu systemu).
-- Takze dla iskra.lua - na wypadek awarii jadra przed jego sprzataniem.
function wm.shutdownGraphics()
    if not PX then return end
    if PAL.disp then PAL.disp:shutdown() end
    if pixelOn and PX.real then setPixelMode(false) end
    pixel.uninstall()
end

-- ---------------------------------------------------------------------
-- Tapeta z obrazka (lib/wallpaper.lua): wiersze pulpitu liczone raz
-- i zapamietane, dopoki nie zmieni sie plik, tryb, kolor albo ekran.
-- ---------------------------------------------------------------------
local wpCache = { key = nil, lines = nil }

local function readWallpaper(S, path)
    local rel = fs.combine(path, "")
    -- wm dziala jako root: czytamy tylko to, co moze przeczytac uzytkownik
    if not users.policy(S.user, rel, "read") then return nil, "brak dostepu do " .. path end
    if not fs.exists(rel) or fs.isDir(rel) then return nil, "nie ma pliku " .. path end
    if fs.getSize(rel) > wallpaperLib.MAX_BYTES then return nil, "plik jest za duzy (najwyzej 512 KB)" end
    local h = fs.open(rel, "rb")
    if not h then return nil, "nie mozna otworzyc " .. path end
    local data = h.readAll() or ""
    h.close()
    return wallpaperLib.parse(data, wallpaperLib.ext(rel), registry.limited)
end

-- Obrazek tapety sesji (wczytany raz, do zmiany pliku albo ustawien).
local imgCache = { key = nil, img = nil }

local function wallpaperImage()
    local S = session
    local path = S and cfg.wallpaperImage
    if not path or not wallpaperLib then return nil end
    local key = table.concat({ S.user, path, tostring(S.wallpaperStamp) }, "|")
    if imgCache.key == key then return imgCache.img end
    imgCache.key, imgCache.img = key, nil
    local ok, img, err = pcall(readWallpaper, S, path)
    if ok and img then
        imgCache.img = img
        S.wallpaperError = nil
        return img
    end
    if not ok then err = img end
    -- jedno ostrzezenie na plik (nie przy kazdym przeliczeniu)
    if S.wallpaperError ~= path then
        S.wallpaperError = path
        wm.notify("Tapeta: " .. tostring(err), "warn", S)
    end
    return nil
end

-- Tryb tekstowy: tapeta jako wiersze znakow (polowki komorek).
local function wallpaperLines()
    local img = wallpaperImage()
    if not img then return nil end
    local base = HEX[wallpaper()] or "9"
    local mode = cfg.wallpaperMode or "fill"
    local key = table.concat({ imgCache.key, mode, W, H, base }, "|")
    if wpCache.key == key then return wpCache.lines end
    wpCache.key, wpCache.lines = key, nil
    local ok, lines = pcall(wallpaperLib.render, img, mode, W, H - 1, base)
    if not ok then
        wm.notify("Tapeta: " .. tostring(lines), "warn")
        return nil
    end
    lines[H] = { (" "):rep(W), base:rep(W), base:rep(W) }
    wpCache.lines = lines
    return lines
end

-- Tryb graficzny: piksele tapety na caly ekran - takze pod paskiem zadan
-- (pasek jest polprzezroczysty i przeswituje przez niego tapeta).
local wallpaperPixels
do
local pixCache = { key = nil, rows = nil }
local function glyphRows(code) return PX.renderer:bitsOf(code) end

function wallpaperPixels()
    local img = wallpaperImage()
    local base = HEX[wallpaper()] or "9"
    local mode = cfg.wallpaperMode or "fill"
    local key = table.concat({ "wp", tostring(img and imgCache.key), mode, W, H, base }, "|")
    if pixCache.key == key then return pixCache.rows, key end
    local FW, FH = pixel.FW, pixel.FH
    local ok, rows = pcall(wallpaperLib.renderPixels, img, mode, W * FW, H * FH, base, FW, FH, glyphRows)
    if not ok then
        wm.notify("Tapeta: " .. tostring(rows), "warn")
        rows = wallpaperLib.renderPixels(nil, mode, W * FW, H * FH, base, FW, FH, glyphRows)
    end
    pixCache.key, pixCache.rows = key, rows
    return rows, key
end
end

-- Kolor tla tapety w komorce (x, y) - pod przezroczystymi pikselami ikon.
function underHex(x, y, wp)
    local lines = wpActive
    if lines and lines[y] then
        local c = lines[y][3]:sub(x, x)
        if c ~= "" then return c end
    end
    return wp
end

-- Napis na tapecie: kazdy znak w kolorze czytelnym na swoim tle.
function writeOnWallpaper(x, y, text, mutedText)
    local f, b = {}, {}
    for i = 1, #text do
        local bg = underHex(x + i - 1, y, "9")
        local fg = wallpaperLib.textOn(bg)
        if mutedText then fg = (fg == "f") and "7" or "8" end
        f[i], b[i] = fg, bg
    end
    frame.setCursorPos(x, y)
    frame.blit(text, table.concat(f), table.concat(b))
end

local function fillScreen(hex)
    -- zamiast frame.clear() (w CraftOS-PC przy trybie graficznym czysci
    -- on caly ekran) wypelniamy wiersze recznie
    local blank, line = string.rep(" ", W), string.rep(hex, W)
    for y = 1, H do
        frame.setCursorPos(1, y)
        frame.blit(blank, line, line)
    end
end

-- Ekran logowania (okno "overlay" na caly ekran).
local function composeOverlay()
    if PX then setPixelMode(true) end
    bar.on = false
    if pixelOn and overlay and isGraphical(overlay) then
        -- ekran logowania w trybie graficznym: jego plotno na caly ekran
        allocatePalette()
        local c = overlay.canvas
        local rows = c:view()
        local m = PAL.maps[c]
        local map = m and m.pix
        local FH = pixel.FH
        local blank = string.rep("\15", W * pixel.FW)
        for y = 1, H do
            local sig = "ov|" .. tostring(c:changed((y - 1) * FH + 1, y * FH)) .. "|" .. tostring(rows) .. "|"
                .. tostring(map) .. "|" .. PAL.gen .. "|" .. c.w
            if sig ~= lastSig[y] then
                local out = {}
                for r = 1, FH do
                    local src = rows[(y - 1) * FH + r] or blank
                    if map then src = src:gsub(".", map) end
                    out[r] = src
                end
                PAL.draw(0, (y - 1) * FH, out)
                lastSig[y] = sig
            end
        end
        return
    end
    fillScreen("f")
    if overlay then
        local _, ch = overlay.buf.getSize()
        for row = 1, math.min(ch, H) do
            local t, f, b = overlay.buf.getLine(row)
            frame.setCursorPos(1, row)
            frame.blit(t, f, b)
        end
    end
    if not pixelOn then return flushText() end
    beginLayers(false)
    backPix, backKey = nil, ""
    if overlay and overlay.backdrop then
        -- tlo ekranu logowania w pelnej rozdzielczosci (SYS.setBackdrop)
        local bd = overlay.backdrop
        backPix, backKey = bd.rows, bd.key
        for y = 1, H do
            local m = bd.mask[y]
            if m then
                local row = clearAt[y]
                for x = 1, W do
                    local v = m[x]
                    if v == true or (type(v) == "number" and v > 0 and v < 63) or v == 0 then
                        row[x] = (v == 0) and true or v
                    end
                end
            end
        end
    end
    flushPixels()
end

function wm.compose()
    if overlay or not session then return composeOverlay() end
    setPixelMode(needPixelMode())
    local wp = HEX[wallpaper()] or "9"
    if pixelOn then
        beginLayers(true)
        bar.syncTheme()
        wpActive = nil
        backPix, backKey = wallpaperPixels()
        fillScreen(wp)
    else
        wpActive = wallpaperLines()
        if wpActive then
            for y = 1, H do
                local line = wpActive[y]
                frame.setCursorPos(1, y)
                frame.blit(line[1], line[2], line[3])
            end
        else
            fillScreen(wp)
        end
    end
    for _, it in ipairs(icons) do drawIcon(it, wp) end
    for _, win in ipairs(windows) do
        if not win.minimized then
            drawWindow(win)
            if pixelOn then
                coverWindow(win)
                if isGraphical(win) and not win.maximized then PAL.addEdges(win) end
                if PAL.fr then PAL.frameCells(win) end
            end
        end
    end
    if iconDrag and iconDrag.moved then drawIcon(iconDrag.item, wp, { iconDrag.x, iconDrag.y }) end
    bar.on = pixelOn and bar.h > 1
    drawTaskbar()
    if pixelOn then cover(1, H - bar.h + 1, W, H, false) end
    drawToasts()
    if menu then drawMenu() end
    if pixelOn then flushPixels() else flushText() end
end

-- ---------------------------------------------------------------------
-- Menu (Start, sesja, pulpit, ikona, okno)
-- ---------------------------------------------------------------------
--[[ Otwiera menu. x, y - komorka (tryb tekstowy); opts: anchor - polozenie
     w pikselach (gui/menus.lua: at / above / side), sub - drugi wiersz karty
     uzytkownika. Bez anchor menu podreczne otwiera sie w miejscu klikniecia. ]]
local function openMenu(kind, x, y, items, header, opts)
    opts = opts or {}
    if pixelOn and bar.pm then
        local FW, FH = pixel.FW, pixel.FH
        local m = { kind = kind, items = items, header = header, sub = opts.sub, anchor = opts.anchor }
        if not m.anchor then m.anchor = { at = bar.clickAt or { (x - 1) * FW, (y - 1) * FH } } end
        local top = (H - bar.h) * FH
        if kind ~= "start" then
            -- za dlugie menu: reszta pozycji w podmenu "Wiecej"
            local k = bar.pm.fitCount(m, top - 6)
            if k then
                local head, rest = {}, {}
                for i = 1, k do head[i] = items[i] end
                for i = k + 1, #items do
                    if items[i] ~= "-" or (#rest > 0 and i < #items) then rest[#rest + 1] = items[i] end
                end
                if head[#head] == "-" then head[#head] = nil end
                head[#head + 1] = { label = "Więcej", sub = true, action = function(pm, _, zone)
                    openMenu("context", 1, 1, rest, nil, {
                        anchor = zone and { side = { x = zone.x2 + 6, y = zone.y1 - 4, x0 = pm.P.x - 2 } },
                    })
                end }
                m.items = head
            end
        end
        local shadow = shadowsOn() and (ui.themeName == "dark" and 0.55 or 0.3) or nil
        local P = bar.pm.build(m, { w = W * FW, top = top, shadow = shadow })
        P.r1, P.r2 = bar.pm.rows(m, FH)
        m.x, m.y = math.floor(P.x / FW) + 1, math.floor(P.y / FH) + 1
        m.w = math.floor((P.x + P.w - 1) / FW) + 2 - m.x
        m.h = math.floor((P.y + P.h - 1) / FH) + 2 - m.y
        menu = m
        bar.clickAt = nil
        invalidate()
        return
    end
    -- za dlugie menu: reszta pozycji w podmenu "Wiecej"
    local maxRows = H - bar.h - (header and 1 or 0)
    if #items > maxRows then
        local rest = {}
        for i = maxRows, #items do rest[#rest + 1] = items[i] end
        local head = {}
        for i = 1, maxRows - 1 do head[i] = items[i] end
        head[maxRows] = { label = "Wiecej", sub = true, action = function(m, row)
            openMenu("context", m.x + m.w, row, rest)
        end }
        items = head
    end
    local w = header and (#ui.ascii(header) + 3) or 6
    for _, it in ipairs(items) do
        if it ~= "-" then w = math.max(w, #ui.ascii(it.label) + (it.sub and 7 or 5)) end
    end
    w = math.min(w, W)
    local h = #items + (header and 1 or 0)
    if kind == "start" then
        x, y = 1, H - bar.h - h + 1
    else
        x = clamp(x, 1, W - w + 1)
        y = clamp(y, 1, H - bar.h - h + 1)
    end
    menu = { kind = kind, x = x, y = y, w = w, h = h, items = items, header = header }
    invalidate()
end

local function closeMenu()
    menu = nil
    invalidate()
end

-- Polozenie menu nad elementem paska zadan (tryb graficzny).
local function aboveBar(it, right)
    if not (pixelOn and it) then return nil end
    return { above = { x1 = it.x1, x2 = it.x2, y = (H - bar.h) * pixel.FH }, right = right }
end

--[[ Menu sesji (konto, blokada, zasilanie). opts.power - tylko zasilanie
     (przycisk w menu Start), opts.anchor - polozenie. ]]
local function sessionMenu(x, y, opts)
    if not session then return end
    opts = opts or {}
    local root = session.user == "root"
    local power = {
        { label = "Uruchom ponownie", icon = "refresh", action = function() kernel.shutdown("reboot") end },
        { label = "Wyłącz komputer", icon = "power", action = function() kernel.shutdown("shutdown") end },
        { label = root and "Wyjdź do CraftOS" or "Wyjdź do CraftOS...", icon = "prompt", action = function()
            if root then
                kernel.shutdown("exit")
            else
                openSystem("sudo", { "exit" }, { title = "Haslo roota", w = PX and 38 or 36, h = PX and 12 or 10, center = true })
            end
        end },
    }
    if opts.power then return openMenu("context", x, y, power, nil, opts) end
    local items = {
        { label = "Zablokuj ekran", icon = "lock", action = function() wm.lock() end },
        { label = "Przełącz użytkownika", icon = "users", action = function() wm.switchUser() end },
        { label = "Wyloguj", icon = "logout", action = function() wm.logout() end },
        "-",
    }
    for _, it in ipairs(power) do items[#items + 1] = it end
    opts.sub = root and "Administrator" or "Konto użytkownika"
    openMenu("session", x, y, items, session.user, opts)
end

local function startMenu()
    -- nowe aplikacje widac bez ponownego logowania
    if scanApps(session) then layoutIcons(session) end
    local function run()
        for _, win in ipairs(windows) do
            if win.app == "run" and byPid[win.pid] then return focusWin(win) end
        end
        -- w pikselach: pole z lista podpowiedzi (system/run.lua), na srodku ekranu
        local px = PX ~= nil
        openSystem("run", {}, { title = "Uruchom", app = "run", w = px and 40 or 34, h = px and 10 or 8, center = px })
    end
    local items = {}
    if pixelOn and bar.pm then
        -- menu Start w pikselach: szukanie, siatka aplikacji, stopka
        for _, app in ipairs(apps) do
            if app.menu ~= false then
                local id = app.id
                items[#items + 1] = { label = app.name, short = app.label, app = app,
                    action = function() wm.launchApp(id) end }
            end
        end
        local st = bar.items[1]
        items[#items + 1] = { foot = "user", label = session.user, hint = "Konto i sesja", action = function()
            sessionMenu(1, 1, { anchor = aboveBar(st) })
        end }
        items[#items + 1] = { foot = "run", icon = "prompt", label = "Uruchom...", action = run }
        items[#items + 1] = { foot = "power", icon = "power", label = "Zasilanie", action = function(_, _, zone)
            sessionMenu(1, 1, { power = true, anchor = aboveBar(zone and { x1 = zone.x1, x2 = zone.x2 } or st, true) })
        end }
        return openMenu("start", 1, 1, items, nil, { anchor = aboveBar(st) })
    end
    for _, app in ipairs(apps) do
        if app.menu ~= false then
            local id = app.id
            items[#items + 1] = { label = app.name, color = app.color, action = function() wm.launchApp(id) end }
        end
    end
    items[#items + 1] = "-"
    items[#items + 1] = { label = "Uruchom...", action = run }
    items[#items + 1] = { label = "Sesja", sub = true, action = function(m, row)
        sessionMenu(m.x + m.w, row)
    end }
    local label = os.getComputerLabel()
    openMenu("start", 1, 1, items, "NexiOS" .. (label and (" - " .. label) or ""))
end

local function fileDialog(action, path, title)
    -- "Nowy plik" ma wlasny formularz; reszta to jeden dialog na cale okno
    -- w pikselach: okno-dialog z ikona (system/fileops.lua), troche wieksze
    local w, h = 36, action == "newfile" and 10 or 8
    if PX then w, h = 38, (action == "newfile" and 13) or 11 end
    openSystem("fileops", { action, path }, { title = title, w = w, h = h, center = true })
end

local function desktopMenu(x, y)
    local dir = session.desktopDir
    openMenu("context", x, y, {
        { label = "Nowy plik...", icon = "newfile", action = function() fileDialog("newfile", dir, "Nowy plik") end },
        { label = "Nowy folder...", icon = "newdir", action = function() fileDialog("newdir", dir, "Nowy folder") end },
        "-",
        { label = "Terminal", icon = "prompt", action = function() wm.launchApp("terminal") end },
        { label = "Pokaż pulpit w Plikach", icon = "folder", action = function() wm.launchApp("files", { dir }) end },
        "-",
        { label = "Zmień tapetę...", icon = "picture", disabled = not appById.settings, action = function()
            wm.launchApp("settings", { "look" })
        end },
        { label = "Uporządkuj ikony", icon = "grid", action = function()
            session.config.pos = {}
            layoutIcons(session)
        end },
        { label = "Ustawienia", icon = "gear", disabled = not appById.settings, action = function() wm.launchApp("settings") end },
    })
end

-- Przenosi plik z pulpitu do kosza (pliki spoza dysku komputera - okno
-- usuwania na zawsze).
function PAL.toTrash(path)
    local id, err = PAL.trash.put(session.home, path)
    if id then
        wm.notify("Przeniesiono do kosza: " .. fs.getName(path), "ok")
    elseif err == "external" then
        fileDialog("delete", path, "Usun")
    else
        wm.notify(err, "error")
    end
    layoutIcons(session)
end
function PAL.openTrash() wm.launchApp("files", { PAL.trash.dir(session.home) }) end

local function iconMenu(it, x, y)
    if it.trash then
        openMenu("context", x, y, {
            { label = "Otwórz", icon = "open", action = PAL.openTrash },
            "-",
            { label = "Opróżnij kosz...", icon = "trash", danger = true, disabled = not it.full,
                action = function() fileDialog("emptytrash", session.home, "Kosz") end },
            { label = "Usuń z pulpitu", action = function()
                setConfig(session, "trashIcon", false)
                wm.notify("Ikonę kosza można przywrócić w Ustawieniach", "info")
            end },
        }, "Kosz")
        return
    end
    if it.app then
        local id = it.app.id
        openMenu("context", x, y, {
            { label = "Otwórz", icon = "open", action = function() wm.launchApp(id) end },
            "-",
            { label = "Usuń z pulpitu", icon = "trash", action = function()
                session.config.desktop[id] = false
                saveConfig(session)
                layoutIcons(session)
                wm.notify("Ikonę można przywrócić w Ustawieniach", "info")
            end },
        }, it.app.name)
        return
    end
    local path = it.file
    openMenu("context", x, y, {
        { label = "Otwórz", icon = "open", action = function() wm.openFile(path) end },
        { label = "Otwórz za pomocą...", action = function() wm.openWith(path) end },
        { label = "Edytuj", icon = "pencil", disabled = it.isDir or not (appById.code or appById.editor), action = function()
            wm.launchApp(appById.code and "code" or "editor", { path })
        end },
        "-",
        { label = "Ustaw jako tapetę", icon = "picture",
            disabled = it.isDir or not wallpaperLib.EXT[wallpaperLib.ext(path) or ""],
            action = function()
                local ok, err = api.setWallpaperImage(path)
                if not ok then wm.notify(err, "error") end
            end },
        { label = "Zmień nazwę...", icon = "text", action = function() fileDialog("rename", path, "Zmien nazwe") end },
        { label = "Przenieś do kosza", icon = "trash", action = function() PAL.toTrash(path) end },
        { label = "Usuń na zawsze...", danger = true, action = function() fileDialog("delete", path, "Usun") end },
        "-",
        { label = "Pokaż w Plikach", icon = "folder", action = function() wm.launchApp("files", { session.desktopDir }) end },
    }, pixelOn and it.name or fitName(it.name, 20))
end

local function windowMenu(win, x, y, opts)
    openMenu("context", x, y, {
        { label = win.maximized and "Przywróć" or "Maksymalizuj", icon = win.maximized and "restore" or "maximize",
            action = function() toggleMax(win) end },
        { label = "Minimalizuj", icon = "minus", action = function() minimize(win) end },
        "-",
        { label = "Zamknij", icon = "close", action = function() wm.close(win) end },
        { label = "Zakończ proces " .. win.pid, icon = "xmark", danger = true, action = function() wm.close(win, true) end },
    }, pixelOn and win.title or nil, opts)
end

-- Pozycja menu pod komorka x, y (tryb graficzny: piksel px, py).
local function menuItemAt(x, y, px, py)
    local m = menu
    if m.P then return bar.pm.hit(m, px, py) end
    if x < m.x or x >= m.x + m.w or y < m.y or y >= m.y + m.h then return nil, false end
    local i = y - m.y + 1 - (m.header and 1 or 0)
    local it = m.items[i]
    if it and it ~= "-" and not it.disabled then return i, true end
    return nil, true
end

local function activate(i)
    local m = menu
    local it = m.items[i]
    local row = m.y + i - 1 + (m.header and 1 or 0)
    local zone = m.P and bar.pm.zoneOf(m, i)
    closeMenu()
    local ok, err = pcall(it.action, m, row, zone)
    if not ok then wm.notify(err, "error") end
end

local function menuKey(k)
    local m = menu
    if m.P then
        local r, i = bar.pm.key(m, k)
        if r == "activate" then
            activate(i)
        elseif r == "close" then
            closeMenu()
        elseif r then
            invalidate()
        end
        return
    end
    if k == keys.up or k == keys.down then
        local step = k == keys.up and -1 or 1
        local i = m.sel or (step == 1 and 0 or #m.items + 1)
        for _ = 1, #m.items do
            i = (i + step - 1) % #m.items + 1
            local it = m.items[i]
            if it ~= "-" and not it.disabled then break end
        end
        m.sel = i
        invalidate()
    elseif (k == keys.enter or k == keys.numPadEnter or k == keys.right) and m.sel then
        if k ~= keys.right or m.items[m.sel].sub then activate(m.sel) end
    elseif k == keys.backspace or k == keys.tab or k == keys.left then
        closeMenu()
    end
end

-- ---------------------------------------------------------------------
-- Obsluga wejscia
-- ---------------------------------------------------------------------

-- Ktore okno (i ktora jego czesc) lezy pod komorka x, y.
-- Czesci: "title", "content" oraz krawedzie ramki do zmiany rozmiaru:
-- "left", "right", "bottom", "bl" (lewy dolny rog), "br" (prawy dolny rog).
local function hitTest(x, y)
    for i = #windows, 1, -1 do
        local w = windows[i]
        if not w.minimized then
            local b = w.maximized and 0 or 1
            local right, bottom = w.x + w.w - 1, w.y + w.h - 1
            if x >= w.x - b and x <= right + b and y >= w.y and y <= bottom + b then
                if x < w.x then return w, (y > bottom) and "bl" or "left" end
                if x > right then return w, (y > bottom) and "br" or "right" end
                if y > bottom then return w, "bottom" end
                if y == w.y then return w, "title" end
                return w, "content"
            end
        end
    end
end

-- Zdarzenie myszy -> wspolrzedne komorki (x, y) oraz piksela (px, py, od 0).
-- W trybie pikselowym CraftOS-PC podaje piksele, w tekstowym - komorki.
local function eventPos(ev)
    local x, y = ev[3], ev[4]
    if pixelOn then
        if PAL.disp then x, y = PAL.disp:mouse(x, y) end
        return math.floor(x / pixel.FW) + 1, math.floor(y / pixel.FH) + 1, x, y
    end
    return x, y, (x - 1) * 6 + 3, (y - 1) * 9 + 4
end

-- Wysyla zdarzenie myszy do okna we wspolrzednych lokalnych: komorki dla
-- okien tekstowych, piksele (od 0) dla okien w trybie graficznym.
local function postMouse(win, name, button, x, y, px, py)
    if isGraphical(win) then
        local c = win.canvas
        kernel.post(win.pid, name, button,
            clamp(px - (win.x - 1) * pixel.FW + (c.padX or 0), 0, c.w - 1), clamp(py - win.y * pixel.FH, 0, c.h - 1))
    else
        local cw, ch = win.buf.getSize()
        kernel.post(win.pid, name, button, clamp(x - win.x + 1, 1, cw), clamp(y - win.y, 1, ch))
    end
end

-- Klikniecie w pasek zadan; pos - piksel (tryb graficzny) albo komorka.
local function onTaskbarClick(button, pos)
    local it = bar.itemAt(pos)
    if not it then return end
    -- kolumna ekranu elementu (menu otwieraja sie nad nim)
    local cx = pixelOn and (math.floor(it.x1 / pixel.FW) + 1) or it.x1
    if it.kind == "start" then
        if menu and menu.kind == "start" then closeMenu() else startMenu() end
    elseif it.kind == "clock" then
        setConfig(session, "clock", cfg.clock == "real" and "game" or "real")
    elseif it.kind == "more" then
        local items = {}
        for _, win in ipairs(taskOrder) do
            items[#items + 1] = { label = pixelOn and win.title or ui.trunc(win.title, 24),
                app = pixelOn and win.app and appById[win.app] or nil, action = function() focusWin(win) end }
        end
        openMenu("context", cx, H, items, nil, { anchor = aboveBar(it, true) })
    elseif it.kind == "task" then
        if button == 2 then
            focusWin(it.win)
            windowMenu(it.win, cx, H, { anchor = aboveBar(it) })
        elseif it.win == focused then
            minimize(it.win)
        else
            focusWin(it.win)
        end
    end
end

local function openIcon(it)
    if it.trash then
        PAL.openTrash()
    elseif it.app then
        wm.launchApp(it.app.id)
    else
        wm.openFile(it.file)
    end
end

-- Upuszczenie przeciaganej ikony: na wolne miejsce - przesuniecie, na
-- inna ikone - zamiana miejscami, plik na folder - przeniesienie pliku.
local function dropIcon(it, x, y)
    local cols, rows = gridSize()
    local col = clamp(math.floor((x - 1) / CELL_W), 0, cols - 1)
    local row = clamp(math.floor((y - GRID_TOP) / CELL_H), 0, rows - 1)
    local target
    for _, other in ipairs(icons) do
        if other.col == col and other.row == row then target = other end
    end
    if target == it then return end
    -- na kosz: plik do kosza, ikona aplikacji znika z pulpitu
    if target and target.trash and (it.file or it.app) then
        if it.file then return PAL.toTrash(it.file) end
        session.config.desktop[it.app.id] = false
        saveConfig(session)
        layoutIcons(session)
        return wm.notify("Usunięto ikonę " .. it.app.name .. " z pulpitu", "info")
    end
    if target and target.isDir and it.file then
        local dest = fs.combine(target.file, it.name)
        if fs.exists(dest) then
            wm.notify("W folderze " .. target.name .. " jest już " .. it.name, "error")
        else
            local ok, err = pcall(fs.move, it.file, dest)
            if ok then
                wm.notify("Przeniesiono " .. it.name .. " do " .. target.name, "ok")
            else
                wm.notify(err, "error")
            end
        end
        layoutIcons(session)
        return
    end
    local pos = session.config.pos
    if target then pos[target.key] = { it.col, it.row } end
    pos[it.key] = { col, row }
    saveConfig(session)
    layoutIcons(session)
end

local function onClick(button, x, y, px, py)
    if overlay then
        capture = overlay
        postMouse(overlay, "mouse_click", button, x, y, px, py)
        return
    end
    if not session then return end
    -- miejsce klikniecia w pikselach: tu otwiera sie menu podreczne
    bar.clickAt = pixelOn and { px, py } or nil
    -- otwarte menu (lezy nad powiadomieniami)
    if menu then
        local i, inside = menuItemAt(x, y, px, py)
        if inside then
            if i then activate(i) end
            return
        end
        local kind = menu.kind
        closeMenu()
        -- klikniecie poza paskiem zamyka tylko menu; w przycisk, ktory je
        -- otworzyl - tez (bez ponownego otwierania)
        if y <= H - bar.h then return end
        local it = bar.itemAt(pixelOn and px or x)
        if it and (kind == "start" and it.kind == "start") then
            return
        end
    end
    -- powiadomienie: klikniecie zamyka
    for i, t in ipairs(toasts) do
        local P = t.P
        local hit = t.x and x >= t.x and x < t.x + t.w and y >= t.y and y < t.y + t.h
        if P and pixelOn and px then hit = px >= P.x and px < P.x + P.w and py >= P.y and py < P.y + P.h end
        if hit then
            table.remove(toasts, i)
            invalidate()
            return
        end
    end
    -- pasek zadan
    if y > H - bar.h then
        onTaskbarClick(button, pixelOn and px or x)
        return
    end
    -- okna
    local win, part = hitTest(x, y)
    if win then
        if win ~= focused then focusWin(win) end
        if part == "title" then
            local light = lightAt(win, x - win.x + 1, px, py)
            if button == 2 then
                windowMenu(win, x, y + 1)
            elseif light == "close" then
                wm.close(win)
            elseif light == "max" then
                toggleMax(win)
            elseif light == "min" then
                minimize(win)
            else
                local t = os.epoch("utc")
                if lastTitleClick.win == win and t - lastTitleClick.time < 400 then
                    lastTitleClick.win = nil
                    toggleMax(win)
                else
                    lastTitleClick.win, lastTitleClick.time = win, t
                    if not win.maximized then drag = { win = win, mode = "move", dx = x - win.x } end
                end
            end
        elseif part == "content" then
            capture = win
            win.interacted = true
            postMouse(win, "mouse_click", button, x, y, px, py)
        elseif button == 1 then
            -- krawedz ramki: zmiana rozmiaru
            drag = {
                win = win, mode = "resize",
                left = part == "left" or part == "bl",
                right = part == "right" or part == "br",
                bottom = part == "bottom" or part == "bl" or part == "br",
            }
        end
        return
    end
    -- pulpit
    setFocus(nil)
    local it = iconAt(x, y)
    if it then
        selectedIcon = it.key
        if button == 1 then
            iconDrag = { item = it, sx = x, sy = y, x = x, y = y, moved = false }
        elseif button == 2 then
            iconMenu(it, x, y)
        end
        invalidate()
        return
    end
    if selectedIcon then
        selectedIcon = nil
        invalidate()
    end
    if button == 2 then desktopMenu(x, y) end
end

local function onDrag(button, x, y, px, py)
    if overlay then
        postMouse(overlay, "mouse_drag", button, x, y, px, py)
        return
    end
    if iconDrag then
        if x ~= iconDrag.sx or y ~= iconDrag.sy then iconDrag.moved = true end
        if iconDrag.x ~= x or iconDrag.y ~= y then
            iconDrag.x, iconDrag.y = x, y
            invalidate()
        end
        return
    end
    if drag then
        local win = drag.win
        if drag.mode == "move" then
            local nx = clamp(x - drag.dx, 5 - win.w, W - 4)
            local ny = clamp(y, 1, H - bar.h)
            if nx ~= win.x or ny ~= win.y then
                win.x, win.y = nx, ny
                invalidate()
            end
        else
            local nx, nw, nh = win.x, win.w, win.h
            if drag.right then nw = math.min(x, W) - win.x end
            local lowest = H - bar.h + 1 - PAL.foot(win)
            if drag.bottom then nh = math.min(y, lowest) - win.y end
            if drag.left then
                local right = win.x + win.w - 1
                nx = clamp(x + 1, 1, right - win.minW + 1)
                nw = right - nx + 1
            end
            nh = math.min(nh, lowest - win.y)
            if nx ~= win.x or nw ~= win.w or nh ~= win.h then setBounds(win, nx, win.y, nw, nh) end
        end
        return
    end
    if capture and byPid[capture.pid] then
        postMouse(capture, "mouse_drag", button, x, y, px, py)
    end
end

local function onUp(button, x, y, px, py)
    if iconDrag then
        local d = iconDrag
        iconDrag = nil
        invalidate()
        if d.moved then dropIcon(d.item, x, y) else openIcon(d.item) end
        return
    end
    if drag then
        drag = nil
        return
    end
    if capture and byPid[capture.pid] then
        postMouse(capture, "mouse_up", button, x, y, px, py)
    end
    capture = nil
end

local function onScroll(dir, x, y, px, py)
    if overlay then
        postMouse(overlay, "mouse_scroll", dir, x, y, px, py)
        return
    end
    if menu then
        if menu.P and bar.pm.scroll(menu, dir) then invalidate() end
        return
    end
    local win, part = hitTest(x, y)
    if win and part == "content" then
        postMouse(win, "mouse_scroll", dir, x, y, px, py)
    end
end

-- Ruch myszy bez przycisku (tylko CraftOS-PC): podswietlenie w menu
-- i przekazanie do okna pod kursorem.
local function onMove(name, button, x, y, px, py)
    if overlay then
        postMouse(overlay, name, button, x, y, px, py)
        return
    end
    -- element paska zadan pod kursorem (podswietlenie w trybie graficznym)
    local hk = nil
    if session and y > H - bar.h then
        local it = bar.itemAt(pixelOn and px or x)
        hk = it and it.key
    end
    if hk ~= bar.hover then
        bar.hover = hk
        if bar.on then invalidate() end
    end
    if menu then
        local i, inside = menuItemAt(x, y, px, py)
        local sel = inside and i or nil
        if sel ~= menu.sel or hoverWin then
            menu.sel = sel
            hoverWin, hoverPart = nil, nil
            invalidate()
        end
        return
    end
    local win, part = hitTest(x, y)
    -- przyciski okna pod kursorem: kolorowe kropki z symbolem akcji
    local hw, hp = nil, nil
    if win and part == "title" then
        hp = lightAt(win, x - win.x + 1, px, py)
        if hp then hw = win end
    end
    if hw ~= hoverWin or hp ~= hoverPart then
        hoverWin, hoverPart = hw, hp
        invalidate()
    end
    if win and part == "content" then postMouse(win, name, button, x, y, px, py) end
end

local function onKeyboard(ev)
    if overlay then
        kernel.post(overlay.pid, table.unpack(ev, 1, ev.n))
        return
    end
    if not session then return end
    if menu then
        if ev[1] == "key" then
            menuKey(ev[2])
        elseif (ev[1] == "char" or ev[1] == "paste") and menu.P and type(ev[2]) == "string" then
            if bar.pm.char(menu, (ev[2]:gsub("[%c]", ""))) then invalidate() end
        end
        return
    end
    local win = focused
    if win and byPid[win.pid] then
        win.interacted = true
        kernel.post(win.pid, table.unpack(ev, 1, ev.n))
        return
    end
    -- pulpit bez aktywnego okna: Enter otwiera zaznaczona ikone, Delete ja usuwa
    if ev[1] == "key" and selectedIcon then
        local it = iconByKey(selectedIcon)
        if it and (ev[2] == keys.enter or ev[2] == keys.numPadEnter) then
            openIcon(it)
        elseif it and ev[2] == keys.delete and it.file then
            PAL.toTrash(it.file)
        end
    end
end

-- Pliki upuszczone na ekran komputera: trafiaja do aktywnego okna (shell
-- i menedzer plikow umieja je zapisac), a bez okna - na pulpit uzytkownika.
local function onFileTransfer(ev)
    if overlay or not session then return end
    local win = focused
    if win and byPid[win.pid] then
        kernel.post(win.pid, table.unpack(ev, 1, ev.n))
        return
    end
    local ok, err = pcall(function()
        for _, file in ipairs(ev[2].getFiles()) do
            local name = fs.getName(file.getName())
            local path = fs.combine(session.desktopDir, name)
            local h = assert(fs.open(path, "wb"))
            h.write(file.readAll() or "")
            h.close()
            wm.notify("Zapisano na pulpicie: " .. name, "ok")
        end
    end)
    if not ok then wm.notify(err, "error") end
    layoutIcons(session)
end

local function onScreenResize()
    if PAL.disp then W, H = PAL.disp:compute() else W, H = native.getSize() end
    frame.reposition(1, 1, W, H)
    lastFrame, lastSig = {}, {}
    for _, S in pairs(sessions) do
        for _, win in ipairs(S.windows) do
            if win.maximized then
                setBounds(win, 1, 1, W, H - bar.h)
            else
                setBounds(win, clamp(win.x, 5 - win.w, W - 4), clamp(win.y, 1, H - bar.h),
                    math.min(win.w, W), math.min(win.h, H - bar.h - PAL.foot(win)))
            end
        end
        layoutIcons(S)
    end
    if overlay then
        overlay.w, overlay.h = W, H + 1
        overlay.buf.reposition(1, 1, W, H)
        if overlay.canvas then overlay.canvas:resize(W, H) end
        kernel.post(overlay.pid, "term_resize")
    end
    if menu then closeMenu() end
    invalidate()
end

-- Po zmianie ustawien ekranu (gui.setDisplay) albo monitorow: "resize" -
-- nowy rozmiar pulpitu, "redraw" - tylko cala klatka od nowa.
function PAL.displayChanged(r)
    if r == "resize" then
        onScreenResize()
    elseif r then
        lastFrame, lastSig = {}, {}
        invalidate()
    end
end

local showLogin

local function onProcessExit(pid, ok, err, name, trace)
    local win = byPid[pid]
    if win then
        local S = win.session
        removeWin(win)
        if win.overlay then
            if not ok then
                kernel.log("error", "Ekran logowania: %s", tostring(err))
            end
            return
        end
        if not ok and S and not S.loggingOut then
            if win.app == "crash" then
                wm.notify(win.title .. ": " .. tostring(err), "error", S)
            else -- raport bledu w osobnym oknie (zamiast powiadomienia)
                openSystem("crash", { win.title, tostring(err), trace or "" }, {
                    title = "Blad programu", app = "crash", w = 42, h = PX and 15 or 13, center = PX ~= nil,
                    session = S, user = win.user,
                })
            end
        end
        if S then layoutIcons(S) end -- program mogl zmienic pliki na pulpicie
    elseif not ok then
        wm.notify("Proces " .. tostring(name) .. " (" .. pid .. "): " .. tostring(err), "error")
    end
end

-- IPC do uslugi "wm": powiadomienia od kazdego (w jego sesji), a otwieranie
-- programow tylko od procesow roota (np. uslug systemowych).
local function onIpc(from, cmd, ...)
    local info = kernel.info(from)
    local user = info and info.user
    if cmd == "notify" then
        local text, level = ...
        if user == "root" then
            wm.notify(text, level)
        elseif sessions[user] then
            wm.notify(text, level, sessions[user])
        end
    elseif user ~= "root" then
        return
    elseif cmd == "open" then
        wm.launchApp(...)
    elseif cmd == "run" then
        wm.runCommand(...)
    end
end

local appScan = 0
local function onTick()
    local changed = clockString() ~= bar.clock
    -- ustawienia ekranu zapisuje proces pulpitu (plik w katalogu systemu)
    if PAL.disp and PAL.disp.dirty then PAL.disp:save() end
    local t = kernel.uptime()
    for i = #toasts, 1, -1 do
        if toasts[i].expires <= t then
            table.remove(toasts, i)
            changed = true
        end
    end
    for _, S in pairs(sessions) do
        for _, win in ipairs(S.windows) do
            if win.closing and t - win.closing > 2 and byPid[win.pid] then
                kernel.kill(win.pid, true)
                if not S.loggingOut then wm.notify("Wymuszono zamknięcie: " .. win.title, "warn", S) end
            end
        end
        if S.loggingOut and #S.windows == 0 then finishLogout(S) end
    end
    -- pliki na pulpicie mogly sie zmienic (np. w Plikach albo w terminalu)
    if session and desktopSignature(session) ~= session.desktopSig then layoutIcons(session) end
    -- nowe / zmienione aplikacje (np. dopisany folder w ~/.iskra/apps) co 3 s
    appScan = (appScan or 0) + 1
    if session and appScan % 3 == 0 and scanApps(session) then layoutIcons(session) end
    -- plik tapety zmieniony (np. zapisany w Paint) - przeliczamy ja
    if session and session.config.wallpaperImage and appScan % 2 == 0 then
        local rel = fs.combine(session.config.wallpaperImage, "")
        local ok, a = pcall(fs.attributes, rel)
        local stamp = (ok and a) and (tostring(a.modified) .. ":" .. tostring(a.size)) or "brak"
        if stamp ~= session.wallpaperStamp then
            session.wallpaperStamp = stamp
            changed = true
        end
    end
    if not session and not overlay then
        loginRetry = loginRetry + 1
        if loginRetry >= 2 then showLogin() end
    end
    if changed then invalidate() end
end

-- ---------------------------------------------------------------------
-- Sesje
-- ---------------------------------------------------------------------

-- Ustawia widoczna sesje (nil = ekran logowania).
local function bindSession(S)
    if session then
        session.focused = focused
        if focused and byPid[focused.pid] then kernel.post(focused.pid, "iskra_focus", false) end
    end
    menu, drag, capture, iconDrag, selectedIcon = nil, nil, nil, nil, nil
    hoverWin, hoverPart = nil, nil
    focused = nil
    session = S
    if S then
        windows, taskOrder, toasts, icons = S.windows, S.taskOrder, S.toasts, S.icons
        apps, appById, cfg = S.apps, S.appById, S.config
        applyTheme()
        setFocus(S.focused)
        -- okna sesji rysuja sie od nowa w jej motywie
        for _, win in ipairs(S.windows) do kernel.post(win.pid, "iskra_theme", ui.themeName) end
    else
        windows, taskOrder, toasts, icons = {}, {}, {}, {}
        apps, appById, cfg = {}, {}, {}
        T = THEMES.light
        ui.setTheme("light")
    end
    lastFrame, lastSig = {}, {}
    invalidate()
end

local function notifyLogin()
    if overlay then kernel.post(overlay.pid, "iskra_accounts") end
end

-- Logowanie: nowa sesja albo powrot do istniejacej.
local function startSession(name)
    local S = sessions[name]
    if S then
        bindSession(S)
        return S
    end
    local home = users.home(name)
    S = {
        user = name, home = home, desktopDir = fs.combine(home, "Pulpit"),
        windows = {}, taskOrder = {}, toasts = {}, icons = {}, focused = nil,
    }
    for _, dir in ipairs { home, S.desktopDir, fs.combine(home, ".iskra") } do
        if not fs.isDir(dir) then pcall(fs.makeDir, dir) end
    end
    S.config = loadConfig(S)
    scanApps(S)
    sessions[name] = S
    bindSession(S)
    layoutIcons(S)
    kernel.log("info", "Zalogowano: %s", name)
    -- demony uzytkownika (~/.iskra/daemons) wlaczone do autostartu
    if name ~= "root" then kernel.post(kernel.lookup("daemond") or -1, "iskra_session", "login", name) end
    return S
end

-- Konczy wylogowanie, gdy okna sesji sie zamknely.
function finishLogout(S)
    if sessions[S.user] ~= S then return end
    sessions[S.user] = nil
    if S.user ~= "root" then
        kernel.post(kernel.lookup("daemond") or -1, "iskra_session", "logout", S.user)
        for _, p in ipairs(kernel.list()) do
            if p.user == S.user then kernel.kill(p.pid, true) end
        end
    end
    kernel.log("info", "Wylogowano: %s", S.user)
    notifyLogin()
end

function showLogin(mode, user)
    loginRetry = 0
    if overlay and byPid[overlay.pid] then return end
    openSystem("login", { mode or "login", user }, {
        overlay = true, user = "root", title = "Logowanie", env = { sys = SYS },
    })
end

function wm.lock()
    if not session then return end
    local user = session.user
    kernel.sudoForget(user)
    bindSession(nil)
    showLogin("lock", user)
end

function wm.switchUser()
    if not session then return end
    kernel.sudoForget(session.user)
    bindSession(nil)
    showLogin("switch")
end

function wm.logout(S)
    S = S or session
    if not S or S.loggingOut then return end
    S.loggingOut = true
    kernel.sudoForget(S.user)
    for _, win in ipairs(S.windows) do wm.close(win) end
    if S == session then
        bindSession(nil)
        showLogin("login")
    end
    if #S.windows == 0 then finishLogout(S) end
end

-- API dla ekranu logowania (tylko programy systemowe dostaja je w "sys").
function SYS.hasAccounts() return users.any() end

-- Tapeta konta dla ekranu logowania: wiersze { tekst, fg, tlo } na ekran
-- w x h albo nil (brak obrazka) oraz kolor tla. Konfiguracje i obrazek
-- czytamy jak pulpit: jako dane i z uprawnieniami tego uzytkownika.
function SYS.background(name, w, h)
    if type(name) ~= "string" or not users.exists(name) then return nil end
    local S = { user = name, home = users.home(name) }
    local ok, data = pcall(loadConfig, S)
    if not ok or type(data) ~= "table" then return nil end
    local t = THEMES[data.theme or settings.get("iskra.theme")] or THEMES.light
    local base = HEX[data.wallpaper or t.wallpaper] or "9"
    if not data.wallpaperImage then return nil, base end
    local rok, img = pcall(readWallpaper, S, data.wallpaperImage)
    if not rok or not img then return nil, base end
    local lok, lines = pcall(wallpaperLib.render, img, data.wallpaperMode or "fill", w, h, base)
    if not lok then return nil, base end
    return lines, base
end

-- Tryb graficzny: ekran logowania pokazuje tapete konta w pelnej
-- rozdzielczosci (przyciemniona mapa dim: hex -> hex). mask[y][x]:
-- 0 = sama tapeta, true = litera na tapecie, 1-62 = maska subpikseli
-- ksztaltu (zaokraglone rogi, awatar), nil/63 = komorka nieprzezroczysta.
-- Wywoluje tylko proces ekranu logowania; mask = nil wylacza tlo.
local backdropCache = { key = nil, rows = nil }

--[[ Tryb graficzny: tapeta konta name w pelnej rozdzielczosci ekranu -
     wiersze bajtow (kolory 0-15). Konto bez obrazka: wbudowana tapeta
     "gory". Konfiguracje i obrazek czytamy jak pulpit: z uprawnieniami
     tego uzytkownika. Dla ekranu logowania (tylko programy systemowe). ]]
function SYS.wallpaperRows(name)
    if not PX then return nil end
    name = type(name) == "string" and name or ""
    local FW, FH = pixel.FW, pixel.FH
    local img, mode, base, ipath, S = nil, "fill", "b", "", nil
    if name ~= "" and users.exists(name) then
        S = { user = name, home = users.home(name) }
        local ok, data = pcall(loadConfig, S)
        if ok and type(data) == "table" then
            local t = THEMES[data.theme or settings.get("iskra.theme")] or THEMES.light
            base = HEX[data.wallpaper or t.wallpaper] or "9"
            ipath, mode = data.wallpaperImage or "", data.wallpaperMode or "fill"
        end
    end
    local key = table.concat({ name, tostring(ipath), mode, base, W, H }, "|")
    if backdropCache.wkey == key then return backdropCache.wrows end
    if S and ipath ~= "" then
        local rok, im = pcall(readWallpaper, S, ipath)
        if rok and im then img = im end
    end
    if not img then
        local h = fs.open(fs.combine(ROOT, "wallpapers/gory.bimg"), "rb")
        if h then
            img = wallpaperLib.parse(h.readAll() or "", "bimg")
            h.close()
        end
        mode = "fill"
    end
    local ok, rows = pcall(wallpaperLib.renderPixels, img, mode, W * FW, H * FH, base, FW, FH,
        function(code) return PX.renderer:bitsOf(code) end)
    if not ok then rows = wallpaperLib.renderPixels(nil, mode, W * FW, H * FH, base, FW, FH) end
    backdropCache.wkey, backdropCache.wrows = key, rows
    return rows
end

-- Tryb graficzny (tekstowy ekran logowania): tapeta konta w pelnej
-- rozdzielczosci (przyciemniona mapa dim: hex -> hex). mask[y][x]:
-- 0 = sama tapeta, true = litera na tapecie, 1-62 = maska subpikseli
-- ksztaltu (zaokraglone rogi, awatar), nil/63 = komorka nieprzezroczysta.
-- Wywoluje tylko proces ekranu logowania; mask = nil wylacza tlo.
function SYS.setBackdrop(name, mask, dim)
    local win = byPid[kernel.getpid() or -1]
    if not PX or not win or win ~= overlay then return false end
    if mask == nil then
        overlay.backdrop = nil
        invalidate()
        return true
    end
    name = type(name) == "string" and name or ""
    local src = SYS.wallpaperRows(name)
    local key = table.concat({ "login", tostring(backdropCache.wkey), tostring(dim) }, "|")
    if backdropCache.key ~= key then
        local rows = {}
        if type(dim) == "table" then
            local map = {}
            for k, v in pairs(dim) do
                if HEXIDX[k] and HEXIDX[v] then map[string.char(HEXIDX[k])] = string.char(HEXIDX[v]) end
            end
            for i = 1, #src do rows[i] = src[i]:gsub(".", map) end
        else
            for i = 1, #src do rows[i] = src[i] end
        end
        backdropCache.key, backdropCache.rows = key, rows
    end
    overlay.backdrop = { key = key, rows = backdropCache.rows, mask = mask }
    invalidate()
    return true
end
function SYS.pixel() return PX ~= nil end

function SYS.accounts()
    local out = {}
    for _, name in ipairs(users.list()) do
        out[#out + 1] = { name = name, loggedIn = sessions[name] ~= nil }
    end
    return out
end
function SYS.login(name, password)
    if not users.exists(name) then return false, "Nie ma konta " .. tostring(name) end
    if not users.check(name, password) then
        kernel.log("warn", "Nieudane logowanie: %s", tostring(name))
        return false, "Nieprawidlowe haslo"
    end
    local S = sessions[name]
    if S and S.loggingOut then return false, "Trwa wylogowywanie - sprobuj za chwile" end
    startSession(name)
    return true
end
function SYS.setup(user, password, rootPassword)
    if users.any() then return false, "Konta juz istnieja" end
    local ok, err = users.validName(user)
    if not ok then return false, err end
    if user == "root" then return false, "Wybierz inna nazwe niz root" end
    ok, err = users.add("root", rootPassword)
    if not ok then return false, err end
    ok, err = users.add(user, password)
    if not ok then return false, err end
    kernel.log("info", "Utworzono konta: root, %s", user)
    return true
end
function SYS.power(mode)
    if mode == "reboot" or mode == "shutdown" then kernel.shutdown(mode) end
end

-- ---------------------------------------------------------------------
-- Inicjalizacja i proces pulpitu
-- ---------------------------------------------------------------------

--[[ ctx: kernel, ui, users, registry, root (katalog systemu), shell (shell,
     z ktorego uruchomiono system), term (ekran), pixel + font (tryb
     graficzny CraftOS-PC, opcjonalnie). ]]
function wm.setup(ctx)
    kernel, ui, ROOT, rootShell = ctx.kernel, ctx.ui, ctx.root, ctx.shell
    users, registry = ctx.users, ctx.registry
    wallpaperLib = ctx.wallpaper
    PAL.trash = dofile(fs.combine(ROOT, "lib/trash.lua"))
    native = ctx.term
    realNative = term.native()
    W, H = native.getSize()
    frame = kernel.offscreen(W, H)
    pixel, fontData = ctx.pixel, ctx.font
    -- tryb graficzny jest jedynym trybem pulpitu, jesli komputer go obsluguje
    if pixel and fontData and pixel.supported(realNative) then
        PX = { renderer = pixel.renderer(fontData) }
        if ctx.display then
            PAL.disp = ctx.display.new {
                term = native, path = "/" .. fs.combine(ROOT, "etc/display"), palette = pixel.DEFAULT_PALETTE,
            }
            W, H = PAL.disp:size()
            frame = kernel.offscreen(W, H)
        end
        -- kolory pulpitu spoza 0-15 (pseudo-plotno w przydziale palety):
        -- paleta ikon (206-253) i kolory paska zadan (160-205)
        local pal = {}
        for i, v in pairs(registry.ICON_PALETTE or {}) do pal[i] = { pixel.unpackRGB(v) } end
        PAL.icons = { mode = 2, palette = pal, palVersion = 1 }
        if ctx.pui then
            bar.pui, bar.h = ctx.pui, 2
            bar.font = ctx.pui.font(fontData)
            bar.pal = ctx.pui.palette(100, 205, function(i, hex)
                PAL.icons.palette[i] = { pixel.unpackRGB(hex) }
                PAL.icons.palVersion = PAL.icons.palVersion + 1
            end)
            for i, v in pairs(registry.ICON_PALETTE or {}) do bar.pal:define(i, v) end
            -- menu pulpitu w pikselach (gui/menus.lua)
            if ctx.menus then
                bar.pm = ctx.menus
                bar.pm.setup {
                    pui = ctx.pui, font = bar.font, pal = bar.pal,
                    theme = function() return (ui.themeName == "dark") and "dark" or "light" end,
                    colorIndex = function(c) return c and HEXIDX[HEX[c]] end,
                    appIcon = function(app)
                        local px = app and app.pixelIcon
                        if not px then return nil end
                        bar.mini = bar.mini or setmetatable({}, { __mode = "k" })
                        local m = bar.mini[px]
                        if not m then
                            m = bar.pui.minify(px, 2)
                            bar.mini[px] = m
                        end
                        return m
                    end,
                }
            end
            -- ramki okien w pikselach (gui/frames.lua); bez niej - z polowek komorek
            local ok, fr = pcall(dofile, fs.combine(ROOT, "gui/frames.lua"))
            if ok and type(fr) == "table" then
                fr.setup {
                    pui = ctx.pui, font = bar.font, pal = bar.pal,
                    theme = function() return (ui.themeName == "dark") and "dark" or "light" end,
                }
                PAL.fr = fr
            elseif not ok then
                kernel.log("warn", "Ramki okien: %s", tostring(fr))
            end
        end
    end

    -- Polecenia systemu (ps, sudo...) dochodza do sciezki programow shella.
    binDir = "/" .. fs.combine(ROOT, "bin")
end

wm.api = api
wm.multishell = ms

-- Glowna petla procesu pulpitu.
function wm.run()
    wmPid = kernel.getpid()
    kernel.setInputServer()
    kernel.setDisplayServer()
    kernel.register("wm")
    kernel.watch()
    if PX and not PX.real then
        -- funkcje graficzne terminala trafiaja odtad do plotna okna procesu
        PX.real = pixel.install(realNative, function()
            local win = byPid[kernel.getpid() or -1]
            return win and win.canvasApi
        end)
        local setPal = PX.real.setPaletteColor or realNative.setPaletteColor
        PX.real_setPalette = function(i, r, g, b) setPal(i, r, g, b) end
        if PAL.disp then
            PAL.disp:bind(PX.real.drawPixels, PX.real_setPalette)
            PX.real_setPalette = function(i, r, g, b) PAL.disp:setPalette(i, r, g, b) end
        end
        kernel.atExit(wm.shutdownGraphics)
    end
    if PAL.disp then PAL.disp:scan() end
    lastFrame, lastSig = {}, {}
    drag, capture, menu, iconDrag = nil, nil, nil, nil
    -- po restarcie pulpitu: usun okna procesow, ktore juz nie istnieja
    for _, S in pairs(sessions) do
        for i = #S.windows, 1, -1 do
            if not kernel.exists(S.windows[i].pid) then removeWin(S.windows[i]) end
        end
    end
    if overlay and not kernel.exists(overlay.pid) then overlay = nil end
    if session then layoutIcons(session) end
    if not session and not overlay then showLogin("login") end
    local tick = os.startTimer(1)
    invalidate()

    while true do
        local ev = table.pack(os.pullEventRaw())
        local name = ev[1]
        if name:sub(1, 6) == "mouse_" and (type(ev[3]) ~= "number" or type(ev[4]) ~= "number") then
            name = nil -- uszkodzone zdarzenie (np. z os.queueEvent) - ignorujemy
        end
        if name == "redraw" then
            wm.compose()
            -- miganie kursora w trybie pikselowym rysujemy sami
            if pixelOn and cursorInfo() and not blinkTimer then
                blinkTimer = os.startTimer(0.4)
            end
        elseif name == "timer" then
            if ev[2] == tick then
                tick = os.startTimer(1)
                onTick()
            elseif ev[2] == blinkTimer then
                blinkTimer = nil
                blinkOn = not blinkOn
                if pixelOn then invalidate() end
            end
        elseif name == "mouse_click" or name == "mouse_drag" or name == "mouse_up"
            or name == "mouse_scroll" or name == "mouse_move" or name == "mouse_move_relative" then
            local x, y, px, py = eventPos(ev)
            if name == "mouse_click" then onClick(ev[2], x, y, px, py)
            elseif name == "mouse_drag" then onDrag(ev[2], x, y, px, py)
            elseif name == "mouse_up" then onUp(ev[2], x, y, px, py)
            elseif name == "mouse_scroll" then onScroll(ev[2], x, y, px, py)
            else onMove(name, ev[2], x, y, px, py) end
        elseif name == "key" or name == "key_up" or name == "char" or name == "paste" then
            onKeyboard(ev)
        elseif name == "terminate" then
            -- Ctrl+T trafia do aktywnego okna (ekranu logowania nie da sie zamknac)
            if not overlay and focused and byPid[focused.pid] then kernel.post(focused.pid, "terminate") end
        elseif name == "file_transfer" then
            onFileTransfer(ev)
        elseif name == "term_resize" then
            onScreenResize()
        elseif name == "peripheral" or name == "peripheral_detach" or name == "monitor_resize" then
            if PAL.disp and PAL.disp:event(ev) then PAL.displayChanged("redraw") end
        elseif name == "process_exit" then
            onProcessExit(ev[2], ev[3], ev[4], ev[5], ev[6])
        elseif name == "ipc" then
            onIpc(table.unpack(ev, 2, ev.n))
        end
    end
end

-- Dostep dla programow systemowych (przekazywany w srodowisku jako "sys").
wm.sys = SYS

return wm
