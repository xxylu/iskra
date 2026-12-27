--[[
  Iskra OS - instalator (interfejs w pikselach, w stylu Ustawien)

  Uruchamia go install.lua z katalogu tymczasowego, w ktorym sa biblioteki
  systemu (iskra.root wskazuje tam). Globalne "installer": { tmp, repo,
  branch, ref (commit), self (plik install.lua), theme }.
  Zwraca "reboot" / "done" (zainstalowano) albo nil (anulowano).

  Kroki: Witaj (wymagania, co nowego) -> Rodzaj instalacji (gdy system
  juz jest: podmiana plikow albo czysta instalacja) -> Konta (uzytkownik
  i root) -> Ustawienia (motyw, zegar, skala, etykieta, autostart) ->
  Aplikacje (systemowe zawsze, reszta do wyboru) -> Podsumowanie ->
  Instalowanie (pobieranie do pamieci, dopiero potem zapis na dysk) -> Gotowe.
]]

local ENV = _ENV or getfenv(1)
local I = installer
local LIB = fs.combine(iskra.root, "lib")
local papp = assert(loadfile(fs.combine(LIB, "papp.lua"), nil, ENV))()
local update = dofile(fs.combine(LIB, "update.lua"))
local users = dofile(fs.combine(LIB, "users.lua"))
local util = dofile(fs.combine(LIB, "util.lua"))
local CATALOG = dofile(fs.combine(LIB, "catalog.lua"))
local pui = papp.pui
local floor, min, max = math.floor, math.min, math.max

users.setup { fs = fs, path = "/iskra/etc/passwd" }

local A = papp.new()
local SBW, BOT = 104, 26         -- pasek krokow, pasek przyciskow na dole
local RH = 18

-- ---------------------------------------------------------------------
-- Stan
-- ---------------------------------------------------------------------
local function dirSize(path)
    if not fs.exists(path) then return 0 end
    if not fs.isDir(path) then return fs.getSize(path) end
    local n = 0
    for _, name in ipairs(fs.list(path)) do n = n + dirSize(fs.combine(path, name)) end
    return n
end

-- Zainstalowany juz system: wersja, konta, aplikacje.
local function detect()
    if not (fs.exists("/iskra/kernel.lua") or fs.exists("/iskra.lua")) then return nil end
    local ex = { version = fs.exists("/.version") and update.current("") or nil, apps = {} }
    ex.accounts = fs.exists("/iskra/etc/passwd") and users.any()
    ex.users = ex.accounts and users.list() or {}
    ex.removed = update.removedApps("")
    if fs.isDir("/iskra/apps") then
        for _, n in ipairs(fs.list("/iskra/apps")) do ex.apps[n] = true end
    end
    ex.size = dirSize("/iskra") + dirSize("/iskra.lua")
    return ex
end

local ex = detect()
local field = pui.field
local st = {
    step = "welcome",
    mode = ex and "replace" or "new",       -- "new" | "replace" | "clean"
    user = field { placeholder = "np. ala" }, pass = field { mask = true }, pass2 = field { mask = true },
    rpass = field { mask = true }, rpass2 = field { mask = true },
    theme = (ex and settings.get("iskra.theme") == "dark") and "dark" or "light",
    clock = "real", scale = 100, autostart = true,
    label = field { text = os.getComputerLabel() or "iskra" },
    apps = {},
    scroll = 0, focus = nil, blink = true,
}
for _, e in ipairs(CATALOG) do
    -- podmiana plikow: zostaja aplikacje, ktore sa (i nowe w katalogu)
    st.apps[e.id] = e.system or not ex or ex.apps[e.id] or not ex.removed[e.id]
end
I.theme = st.theme
A:applyTheme()

local net = { task = nil, remote = nil, err = nil }     -- .version i lista plikow
local job = { task = nil, phase = nil, files = nil, err = nil, done = 0, total = 0 }
local result = nil

net.task = update.task(function(t)
    local body, err, code = update.fetchFile(t, I.repo, I.ref, update.FILE)
    if not body then
        error(code == 404 and ("W repozytorium nie ma pliku " .. update.FILE) or update.netError(err, code), 0)
    end
    local info, perr = update.parse(body)
    if not info then error(perr, 0) end
    local paths, sizes = update.tree(t, I.repo, I.ref)
    return { info = info, paths = paths, sizes = sizes }
end)

-- ---------------------------------------------------------------------
-- Wybor plikow
-- ---------------------------------------------------------------------
local function removedSet()
    local r = {}
    for _, e in ipairs(CATALOG) do
        if not e.system and not st.apps[e.id] then r[e.id] = { name = e.name } end
    end
    return r
end

-- Pliki do pobrania i ich laczny rozmiar.
local function selection()
    local rem = net.remote
    if not rem then return {}, 0 end
    local removed, paths, total = removedSet(), {}, 0
    for _, p in ipairs(rem.paths) do
        if update.wanted(p, removed) then
            paths[#paths + 1] = p
            total = total + (rem.sizes[p] or 0)
        end
    end
    return paths, total
end

local function appSize(id)
    local rem = net.remote
    if not rem then return 0 end
    local prefix, n = "iskra/apps/" .. id .. "/", 0
    for _, p in ipairs(rem.paths) do
        if p:sub(1, #prefix) == prefix then n = n + (rem.sizes[p] or 0) end
    end
    return n
end

local function freeSpace()
    local free = fs.getFreeSpace("/")
    if ex and st.mode ~= "new" then free = free + ex.size end
    return free
end

-- ---------------------------------------------------------------------
-- Kroki
-- ---------------------------------------------------------------------
local LABEL = {
    welcome = "Witaj", mode = "Rodzaj", accounts = "Konta", settings = "Ustawienia",
    apps = "Aplikacje", summary = "Podsumowanie", install = "Instalowanie", done = "Gotowe",
}

local function needAccounts() return not (st.mode == "replace" and ex and ex.accounts) end

local function steps()
    local s = { "welcome" }
    if ex then s[#s + 1] = "mode" end
    if needAccounts() then s[#s + 1] = "accounts" end
    for _, id in ipairs { "settings", "apps", "summary", "install", "done" } do s[#s + 1] = id end
    return s
end

local function stepIndex(id)
    for i, s in ipairs(steps()) do if s == id then return i end end
    return 1
end

local FIELDS = {
    accounts = { "user", "pass", "pass2", "rpass", "rpass2" },
    settings = { "label" },
}

local blinkTimer = nil
local function setFocus(name)
    st.focus = name
    st.follow = name ~= nil     -- przewin tak, zeby pole bylo widac
    st.blink = true
    if blinkTimer then os.cancelTimer(blinkTimer) blinkTimer = nil end
    if name then blinkTimer = os.startTimer(0.5) end
end

local function go(id)
    st.step = id
    st.scroll = 0
    A.message = nil
    local f = FIELDS[id]
    setFocus(f and f[1] or nil)
end

-- ---------------------------------------------------------------------
-- Rysowanie: elementy
-- ---------------------------------------------------------------------
local CX, CW, L, R = 0, 0, 0, 0      -- obszar tresci; wnetrze karty od L do R

local function title(y, text)
    A:text(CX + 2, y + 2, A:fit(text, CW - 4, true), A.TH.text, true)
    return y + 19
end

local function para(y, text, fg, x, w)
    x, w = x or (CX + 2), w or (CW - 4)
    for _, l in ipairs(A.F:wrap(text, w)) do
        A:text(x, y, l, fg or A.TH.sub)
        y = y + 10
    end
    return y
end

local function header(y, text)
    A:text(CX + 8, y + 1, pui.upper(text), A.TH.head)
    return y + 12
end

local function card(y, h)
    A.S:box(CX, y, CW, h, 7, A.TH.card, A.TH.cardBorder, A.pal, A.TH.page)
end

local function sep(y) A.S:fill(L, y, R - L + 1, 1, A.TH.sep) end

local function rowLabel(y, text, w, fg)
    A:text(L, y + 6, A:fit(text, w or (R - L)), fg or A.TH.text)
end

local function rightText(y, text, fg)
    local w = A:width(text)
    A:text(R - w + 1, y + 6, text, fg or A.TH.sub)
    return R - w + 1
end

-- kolko stanu: ok / blad / ostrzezenie / czekanie
local function dot(x, y, kind)
    local TH = A.TH
    local c = kind == "ok" and TH.ok or kind == "error" and TH.danger or kind == "warn" and TH.warn or TH.sep
    A.S:disc(x, y, 8, c, A.pal, TH.card)
end

local function checkbox(x, y, on, disabled)
    local TH, S = A.TH, A.S
    local fill = on and (disabled and A.pal:mix(TH.accent, TH.card, 0.5) or TH.accent) or TH.card
    S:box(x, y, 11, 11, 3, fill, on and fill or TH.fieldBorder, A.pal, TH.card)
    if on then S:symbol("check", x + 2, y + 3, TH.accentText) end
end

local function radio(x, y, on)
    local TH, S, pal = A.TH, A.S, A.pal
    S:disc(x, y, 11, on and TH.accent or TH.fieldBorder, pal, TH.card)
    S:disc(x + 1, y + 1, 9, on and TH.accent or TH.card, pal)
    if on then S:disc(x + 3, y + 3, 5, TH.accentText, pal) end
end

local fieldY = {}   -- polozenie pol w tresci (przewijanie do aktywnego pola)
local function fieldRow(y, name, text, lw)
    local f = st[name]
    fieldY[name] = y + st.scroll
    A:text(L, y + 6, text, A.TH.text)
    local fx = L + lw + 8
    f:draw(A.kit, A.S, fx, y + 1, R - fx + 1, st.focus == name, st.blink, A.TH.card)
    A.hb:add("field", L, y, R - L + 1, 18, name, "field:" .. name)
end

-- ---------------------------------------------------------------------
-- Rysowanie: strony
-- ---------------------------------------------------------------------
local PAGE = {}

function PAGE.welcome(y)
    local TH = A.TH
    y = title(y, "Witaj w Iskra OS")
    local rem = net.remote
    local what = rem and ("Iskra OS " .. update.label(rem.info)) or "Iskra OS"
    y = para(y, "Instalator zainstaluje " .. what .. " z repozytorium github.com/" .. I.repo .. ".") + 6
    y = header(y, "Wymagania")
    card(y, 3 * RH)
    local _, total = selection()
    local free = freeSpace()
    local enough = not rem or total <= free
    local checks = {
        { "Tryb graficzny", "ok", "CraftOS-PC", TH.sub },
        { "Połączenie z GitHubem", rem and "ok" or (net.err and "error" or "wait"),
            rem and "OK" or (net.err and "Błąd" or "Sprawdzanie..."), rem and TH.ok or (net.err and TH.danger or TH.sub) },
        { "Miejsce na dysku", rem and (enough and "ok" or "warn") or "wait",
            rem and papp.size(total) or "...", enough and TH.sub or TH.warn },
    }
    for i, c in ipairs(checks) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        dot(L, ry + 5, c[2])
        local rx = rightText(ry, c[3], c[4])
        A:text(L + 13, ry + 6, A:fit(c[1], rx - L - 19), TH.text)
    end
    y = y + 3 * RH
    if net.err then y = para(y + 5, net.err, TH.danger, CX + 8, CW - 16) end
    if rem and not enough then
        y = para(y + 5, "Na dysku może zabraknąć miejsca na wszystkie pliki.", TH.warn, CX + 8, CW - 16)
    end
    y = y + 12
    if ex then
        y = para(y, "Na tym komputerze jest już Iskra OS"
            .. (ex.version and (" " .. update.label(ex.version)) or "") .. ".", TH.sub) + 8
    end
    if rem and #rem.info.notes > 0 then
        y = header(y, "Co nowego")
        local items, h = {}, 8
        for _, note in ipairs(rem.info.notes) do
            local lines = {}
            for part in (note .. "\n"):gmatch("([^\n]*)\n") do
                for _, l in ipairs(A.F:wrap(part, R - L - 8)) do lines[#lines + 1] = l end
            end
            items[#items + 1] = lines
            h = h + #lines * 10 + 3
        end
        card(y, h)
        local ly = y + 6
        for _, lines in ipairs(items) do
            A.S:disc(L + 1, ly + 2, 3, TH.sub, A.pal)
            for _, l in ipairs(lines) do
                A:text(L + 9, ly, l, TH.text)
                ly = ly + 10
            end
            ly = ly + 3
        end
        y = y + h
    end
    return y
end

function PAGE.mode(y)
    local TH = A.TH
    y = title(y, "Rodzaj instalacji")
    local who = ex.accounts and (" Konta: " .. table.concat(ex.users, ", ") .. ".") or ""
    y = para(y, "Na tym komputerze jest już Iskra OS"
        .. (ex.version and (" " .. update.label(ex.version)) or "") .. "." .. who) + 6
    local opts = {
        { id = "replace", title = "Podmień pliki systemowe",
            text = "Nowe pliki systemu. Konta, pliki użytkowników i ustawienia zostaną zachowane.", fg = TH.sub },
        { id = "clean", title = "Czysta instalacja",
            text = "Usuwa system, wszystkie konta oraz pliki w /home i /root, potem instaluje od nowa.",
            fg = TH.danger },
    }
    for _, o in ipairs(opts) do
        local lines = A.F:wrap(o.text, R - L - 18)
        local h = 8 + 11 + #lines * 10 + 6
        local on = st.mode == o.id
        card(y, h)
        if A.hover == "mode:" .. o.id and not on then
            A.S:rrect(CX + 3, y + 3, CW - 6, h - 6, 5, TH.hover, A.pal, TH.card)
        end
        radio(L, y + 8, on)
        A:text(L + 18, y + 9, A:fit(o.title, R - L - 18, true), TH.text, true)
        local ly = y + 21
        for _, l in ipairs(lines) do
            A:text(L + 18, ly, l, o.fg)
            ly = ly + 10
        end
        A.hb:add("mode", CX, y, CW, h, o.id, "mode:" .. o.id)
        y = y + h + 8
    end
    return y
end

function PAGE.accounts(y)
    y = title(y, "Konta")
    local lw = max(A:width("Nazwa"), A:width("Hasło"), A:width("Powtórz"))
    y = header(y, "Twoje konto")
    card(y, 3 * 20 + 6)
    fieldRow(y + 3, "user", "Nazwa", lw)
    fieldRow(y + 23, "pass", "Hasło", lw)
    fieldRow(y + 43, "pass2", "Powtórz", lw)
    y = y + 66 + 10
    y = header(y, "Administrator (root)")
    card(y, 2 * 20 + 6)
    fieldRow(y + 3, "rpass", "Hasło", lw)
    fieldRow(y + 23, "rpass2", "Powtórz", lw)
    y = y + 46
    return para(y + 5, "Nazwa: małe litery, cyfry i _ (do 16 znaków). Hasło roota jest potrzebne do zmian"
        .. " w systemie, np. instalowania aplikacji.", A.TH.sub, CX + 8, CW - 16)
end

function PAGE.settings(y)
    local TH = A.TH
    y = title(y, "Ustawienia")
    card(y, 5 * RH)
    local rows = {
        { "Motyw", { { id = "theme:light", label = "Jasny" }, { id = "theme:dark", label = "Ciemny" } }, "theme:" .. st.theme },
        { "Zegar", { { id = "clock:real", label = "Rzeczywisty" }, { id = "clock:game", label = "Czas gry" } }, "clock:" .. st.clock },
        { "Skala", { { id = "scale:100", label = "100%" }, { id = "scale:125", label = "125%" },
            { id = "scale:150", label = "150%" } }, "scale:" .. st.scale },
    }
    local ry = y
    for i, r in ipairs(rows) do
        if i > 1 then sep(ry) end
        local sw = A:segWidth(r[2])
        rowLabel(ry, r[1], R - L - sw - 4)
        A:segmented(R - sw + 1, ry + 2, r[2], r[3], TH.card)
        ry = ry + RH
    end
    sep(ry)
    local lw = A:width("Etykieta komputera")
    A:text(L, ry + 6, "Etykieta komputera", TH.text)
    local fx = L + lw + 8
    fieldY.label = ry + st.scroll
    st.label:draw(A.kit, A.S, fx, ry + 1, R - fx + 1, st.focus == "label", st.blink, TH.card)
    A.hb:add("field", fx, ry, R - fx + 1, 18, "label", "field:label")
    ry = ry + RH
    sep(ry)
    rowLabel(ry, "Uruchamiaj przy starcie", R - L - 30)
    A:switch("autostart", R - 23, ry + 2, st.autostart, TH.card)
    return para(y + 5 * RH + 5, "Wszystko można później zmienić w Ustawieniach systemu.", TH.sub, CX + 8, CW - 16)
end

function PAGE.apps(y)
    local TH = A.TH
    y = title(y, "Aplikacje")
    y = para(y, "Aplikacje systemowe są instalowane zawsze. Pozostałe można doinstalować później"
        .. " w Ustawieniach > Aplikacje.") + 6
    local AH = 17
    card(y, #CATALOG * AH + 4)
    local n = 0
    for i, e in ipairs(CATALOG) do
        local ry = y + 2 + (i - 1) * AH
        if i > 1 then A.S:fill(L + 16, ry, R - L - 15, 1, TH.sep) end
        local on = st.apps[e.id]
        if on then n = n + 1 end
        if not e.system and A.hover == "app:" .. e.id then
            A.S:rrect(CX + 3, ry + 1, CW - 6, AH - 2, 4, TH.hover, A.pal, TH.card)
        end
        checkbox(L, ry + 3, on, e.system)
        local right = e.system and "wymagana" or papp.size(appSize(e.id))
        local rx = rightText(ry - 1, right, TH.sub)
        A:text(L + 16, ry + 5, A:fit(e.name, rx - L - 22), e.system and TH.sub or TH.text)
        if not e.system then A.hb:add("app", CX, ry, CW, AH, e.id, "app:" .. e.id) end
    end
    y = y + #CATALOG * AH + 4
    local _, total = selection()
    return para(y + 5, "Wybrane: " .. n .. " z " .. #CATALOG .. ", razem z systemem " .. papp.size(total) .. ".",
        TH.sub, CX + 8, CW - 16)
end

local MODE_TEXT = { new = "Nowa instalacja", replace = "Podmiana plików", clean = "Czysta instalacja" }

function PAGE.summary(y)
    local TH = A.TH
    y = title(y, "Podsumowanie")
    local paths, total = selection()
    local n = 0
    for _, e in ipairs(CATALOG) do if st.apps[e.id] then n = n + 1 end end
    local rows = {
        { "Instalacja", MODE_TEXT[st.mode] },
        { "Wersja", update.label(net.remote.info) },
        { "Konto", needAccounts() and (util.trim(st.user.text) .. " i root") or "bez zmian" },
        { "Aplikacje", n .. " z " .. #CATALOG },
        { "Do pobrania", papp.size(total) .. " (" .. util.plural(#paths, "plik", "pliki", "plików") .. ")" },
        { "Motyw i skala", (st.theme == "dark" and "Ciemny" or "Jasny") .. ", " .. st.scale .. "%" },
        { "Autostart", st.autostart and "Tak" or "Nie" },
    }
    card(y, #rows * RH)
    for i, r in ipairs(rows) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        local rx = rightText(ry, A:fit(r[2], floor((R - L) * 0.6)), TH.sub)
        rowLabel(ry, r[1], rx - L - 6)
    end
    y = y + #rows * RH
    if st.mode == "clean" then
        y = para(y + 6, "Uwaga: czysta instalacja usunie wszystkie konta i pliki w /home i /root.", TH.danger,
            CX + 8, CW - 16)
    else
        y = para(y + 6, "Pliki są najpierw pobierane do pamięci - dysk zmienia się dopiero po pobraniu wszystkich.",
            TH.sub, CX + 8, CW - 16)
    end
    return y
end

local PHASES = {
    { id = "download", label = "Pobieranie plików" },
    { id = "prepare", label = "Przygotowanie dysku" },
    { id = "write", label = "Zapisywanie plików" },
    { id = "config", label = "Konta i ustawienia" },
}

function PAGE.install(y)
    local TH, S, pal = A.TH, A.S, A.pal
    y = title(y, "Instalowanie")
    local cur = 0
    for i, p in ipairs(PHASES) do if p.id == job.phase then cur = i end end
    local status
    if job.err then
        status = "Instalacja nie powiodła się"
    elseif job.phase == "download" then
        local t = job.task
        status = (t and t.total > 0) and ("Pobieranie plików: " .. t.count .. " z " .. t.total) or "Łączenie..."
    elseif job.phase == "write" then
        status = "Zapisywanie plików: " .. job.done .. " z " .. job.total
    else
        status = (PHASES[cur] and PHASES[cur].label or "") .. "..."
    end
    card(y, 34)
    A:text(L, y + 7, A:fit(status, R - L), job.err and TH.danger or TH.text, true)
    local frac = 0
    if job.phase == "download" and job.task and job.task.total > 0 then
        frac = 0.6 * job.task.count / job.task.total
    elseif job.phase == "prepare" then
        frac = 0.62
    elseif job.phase == "write" then
        frac = 0.65 + 0.3 * job.done / max(1, job.total)
    elseif job.phase == "config" then
        frac = 0.97
    end
    S:rrect(L, y + 20, R - L + 1, 6, 3, TH.sep, pal, TH.card)
    local fw = floor((R - L + 1) * frac)
    if fw >= 6 then S:rrect(L, y + 20, fw, 6, 3, job.err and TH.danger or TH.accent, pal, TH.sep) end
    y = y + 34 + 10
    card(y, #PHASES * 16 + 4)
    for i, p in ipairs(PHASES) do
        local ry = y + 2 + (i - 1) * 16
        local kind = (i < cur or (i == cur and job.phase == "finished")) and "ok"
            or (i == cur and (job.err and "error" or "warn")) or "wait"
        dot(L, ry + 4, kind)
        A:text(L + 13, ry + 5, p.label, i <= cur and TH.text or TH.sub)
    end
    y = y + #PHASES * 16 + 4
    if job.err then y = para(y + 6, job.err, TH.danger, CX + 8, CW - 16) end
    return y
end

function PAGE.done(y)
    local TH = A.TH
    A:iconTile(CX + 2, y + 4, "check", "ok", TH.page)
    A:text(CX + 40, y + 6, "Gotowe", TH.text, true)
    local ly = para(y + 18, "Zainstalowano Iskra OS " .. update.label(net.remote.info) .. ".", TH.sub, CX + 40, CW - 42)
    y = max(y + 44, ly + 8)
    local who = needAccounts() and util.trim(st.user.text) or nil
    y = para(y, "Po ponownym uruchomieniu komputera system wystartuje" .. (st.autostart and " sam" or
        " poleceniem iskra") .. (who and (" - zaloguj się jako " .. who .. ".") or "."))
    return para(y + 4, "Pliki instalatora zostaną usunięte.")
end

-- ---------------------------------------------------------------------
-- Rysowanie: calosc
-- ---------------------------------------------------------------------
local logo = A:loadIcon(fs.combine(iskra.root, "apps/about/icon.ipx"), true)

local function drawSidebar()
    local S, TH, pal, H = A.S, A.TH, A.pal, A.H
    S:fill(0, 0, SBW, H, TH.side)
    S:fill(SBW - 1, 0, 1, H, TH.sideLine)
    if logo then S:image(logo, 9, 8) end
    A:text(26, 8, "Iskra OS", TH.text, true)
    A:text(26, 18, "Instalator", TH.sub)
    local y = 36
    local cur = stepIndex(st.step)
    for i, id in ipairs(steps()) do
        local on, done = i == cur, i < cur
        if on then S:rrect(5, y, SBW - 11, 16, 5, TH.sel, pal, TH.side) end
        local bg = on and TH.sel or TH.side
        if done then
            S:disc(10, y + 3, 10, TH.ok, pal, bg)
            S:symbol("check", 11, y + 5, 0)
        else
            S:disc(10, y + 3, 10, on and TH.selText or TH.sideLine, pal, bg)
            local d = tostring(i)
            S:text(A.F, 10 + floor((10 - A.F:width(d)) / 2) + 1, y + 5, d, on and TH.sel or TH.sub)
        end
        A:text(25, y + 5, A:fit(LABEL[id], SBW - 30), on and TH.selText or (done and TH.text or TH.sub))
        y = y + 16
    end
end

-- przyciski na dole: { id, tekst, styl, wylaczony } od prawej + lewy
local function buttons()
    local s = st.step
    if s == "install" then
        if job.err then return { { "retry", "Spróbuj ponownie", "primary" } }, { "cancel", "Zakończ" } end
        return { { "stop", "Anuluj", nil, job.phase ~= "download" } }, nil
    elseif s == "done" then
        return { { "reboot", "Uruchom ponownie", "primary" }, { "finish", "Zakończ" } }, nil
    end
    local nextText = s == "summary" and "Zainstaluj" or "Dalej"
    local style = (s == "summary" and st.mode == "clean") and "danger" or "primary"
    local list = { { "next", nextText, style, s == "welcome" and not net.remote } }
    if s ~= "welcome" then list[2] = { "back", "Wstecz" } end
    return list, { "cancel", "Anuluj" }
end

function A:draw()
    local S, TH, W, H = self.S, self.TH, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    CX, CW = SBW + 12, max(80, W - SBW - 24)
    L, R = CX + 9, CX + CW - 10
    self.toastX, self.toastW, self.toastLift = SBW, W - SBW, BOT - 4
    local VH = H - BOT
    local old = S:clip(SBW, 0, W - SBW, VH)
    local y0 = 10 - st.scroll
    local last = PAGE[st.step](y0)
    S:unclip(old)
    local contentH = last - y0 + 18
    local maxScroll = max(0, contentH - VH)
    if st.scroll > maxScroll then
        st.scroll = maxScroll
        return self:draw()
    end
    if maxScroll > 0 then
        local th = max(12, floor(VH * VH / contentH))
        local ty = floor((VH - th) * st.scroll / maxScroll)
        S:rrect(W - 5, ty + 2, 3, th - 4, 1, TH.scroll, self.pal)
    end
    st.maxScroll = maxScroll
    -- aktywne pole tekstowe w widocznej czesci
    if st.follow and st.focus and fieldY[st.focus] then
        st.follow = false
        local fy = fieldY[st.focus]
        local want = st.scroll
        if fy - want < 4 then want = fy - 4 end
        if fy - want + 22 > VH then want = fy + 22 - VH end
        want = max(0, min(maxScroll, want))
        if want ~= st.scroll then
            st.scroll = want
            return self:draw()
        end
    end
    drawSidebar()
    -- pasek przyciskow
    S:fill(SBW, H - BOT, W - SBW, BOT, TH.page)
    S:fill(SBW, H - BOT, W - SBW, 1, TH.sep)
    local right, left = buttons()
    local bx, by = W - 12, H - BOT + 6
    for _, b in ipairs(right) do
        local bw = max(44, self.F:width(b[2]) + 16)
        bx = bx - bw
        self:button(b[1], bx, by, b[2], b[3], bw, { disabled = b[4] })
        bx = bx - 6
    end
    if left then self:button(left[1], SBW + 12, by, left[2], nil, max(44, self.F:width(left[2]) + 16)) end
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function fail(text, fieldName)
    A:say(text, "error")
    if fieldName then setFocus(fieldName) end
    return false
end

local function validAccounts()
    local name = util.trim(st.user.text)
    if name == "" then return fail("Wpisz nazwę użytkownika", "user") end
    local ok, err = users.validName(name)
    if not ok then return fail(err, "user") end
    if name == "root" then return fail("Wybierz inną nazwę niż root", "user") end
    if st.pass.text == "" then return fail("Hasło nie może być puste", "pass") end
    if st.pass.text ~= st.pass2.text then
        st.pass2:set("")
        return fail("Hasła się różnią", "pass2")
    end
    if st.rpass.text == "" then return fail("Hasło roota nie może być puste", "rpass") end
    if st.rpass.text ~= st.rpass2.text then
        st.rpass2:set("")
        return fail("Hasła roota się różnią", "rpass2")
    end
    return true
end

local function writeTable(path, t)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.isDir(dir) then fs.makeDir(dir) end
    local h = assert(fs.open(path, "w"))
    h.write(textutils.serialize(t))
    h.close()
end

local function readTable(path)
    if not fs.exists(path) then return nil end
    local h = fs.open(path, "r")
    if not h then return nil end
    local t = textutils.unserialize(h.readAll() or "")
    h.close()
    return type(t) == "table" and t or nil
end

-- Usuwa stary system przed zapisem (podmiana: bez kont, ustawien
-- i aplikacji zewnetrznych; czysta instalacja: takze konta i katalogi domowe).
local function prepareDisk()
    if st.mode == "clean" then
        for _, p in ipairs { "/iskra", "/home", "/root", "/tmp", "/iskra.lua", "/.version", "/startup/iskra.lua" } do
            if fs.exists(p) then fs.delete(p) end
        end
        users.reload()
    elseif st.mode == "replace" and fs.isDir("/iskra") then
        for _, n in ipairs(fs.list("/iskra")) do
            if n ~= "etc" and n ~= "apps" then fs.delete(fs.combine("/iskra", n)) end
        end
        for _, e in ipairs(CATALOG) do
            local d = fs.combine("/iskra/apps", e.id)
            if fs.exists(d) then fs.delete(d) end
        end
    end
end

local function configure()
    -- konta (nowa albo czysta instalacja)
    if needAccounts() then
        local name = util.trim(st.user.text)
        users.reload()
        if not users.exists("root") then assert(users.add("root", st.rpass.text)) end
        local ok, err = users.add(name, st.pass.text)
        if not ok then error(err, 0) end
        local cfg = { theme = st.theme, clock = st.clock }
        writeTable(fs.combine(users.home(name), ".iskra/config"), cfg)
        writeTable("/root/.iskra/config", cfg)
        fs.makeDir(fs.combine(users.home(name), "Pulpit"))
    end
    -- odinstalowane aplikacje (uaktualnienia ich nie przywroca)
    writeTable("/" .. update.APPS_STATE, { removed = removedSet() })
    -- ekran: skala (monitory z poprzedniej konfiguracji zostaja)
    local disp = readTable("/iskra/etc/display") or {}
    disp.main = disp.main or { res = 1 }
    disp.main.scale = st.scale
    writeTable("/iskra/etc/display", disp)
    -- ustawienia komputera
    settings.set("iskra.theme", st.theme)
    settings.save()
    local label = util.trim(st.label.text)
    os.setComputerLabel(label ~= "" and label or nil)
    if st.autostart then
        if fs.exists("/startup") and not fs.isDir("/startup") then
            -- stary plik startup: dopisujemy uruchomienie systemu
            local h = fs.open("/startup", "a")
            h.write('\nshell.run("/iskra.lua")\n')
            h.close()
        else
            local h = assert(fs.open("/startup/iskra.lua", "w"))
            h.write('shell.run("/iskra.lua")\n')
            h.close()
        end
    elseif fs.exists("/startup/iskra.lua") then
        fs.delete("/startup/iskra.lua")
    end
end

-- Zapis na dysk (po pobraniu wszystkich plikow).
local function writeAll()
    job.err = nil
    local ok, err = pcall(function()
        job.phase = "prepare"
        A:refresh()
        prepareDisk()
        job.phase, job.done, job.total = "write", 0, #job.files
        local n, werr = update.install({ files = job.files }, "", function(i, total)
            job.done = i
            if i % 8 == 0 or i == total then A:refresh() end
        end)
        if not n then error(werr, 0) end
        job.phase = "config"
        A:refresh()
        configure()
    end)
    if not ok then
        job.err = papp.errmsg(err)
        return
    end
    job.phase = "finished"
    go("done")
end

local function startInstall()
    local paths = selection()
    job.files, job.err, job.phase = nil, nil, "download"
    job.task = update.task(update.fetchFiles, I.repo, I.ref, paths)
    go("install")
end

local function onJobDone()
    local t = job.task
    job.task = nil
    if t.cancelled then
        job.phase = nil
        go("summary")
        A:say("Pobieranie przerwane - dysk bez zmian", "warn")
        return
    end
    if not t.ok then
        job.err = "Pobieranie: " .. tostring(t.err)
        return
    end
    job.files = t.result
    writeAll()
end

local function nextStep()
    local s = st.step
    if s == "welcome" and not net.remote then return end
    if s == "accounts" and not validAccounts() then return end
    if s == "summary" then
        if st.mode == "clean" and not A:confirm("Czysta instalacja",
            "Wszystkie konta, pliki w /home i /root oraz ustawienia systemu zostaną usunięte. Kontynuować?",
            "Usuń i zainstaluj", "Anuluj", true) then
            return
        end
        return startInstall()
    end
    local list = steps()
    go(list[stepIndex(s) + 1] or s)
end

local function prevStep()
    local list = steps()
    local i = stepIndex(st.step)
    if i > 1 and st.step ~= "install" and st.step ~= "done" then go(list[i - 1]) end
end

local function cancel()
    if st.step == "done" then
        result = "done"
        return "quit"
    end
    if job.phase and job.phase ~= "download" and not job.err then return end
    local text = job.err and "Część plików mogła zostać już zapisana - system może nie działać do czasu"
        .. " ponownej instalacji." or "Na dysku nic się nie zmieniło. Pliki instalatora zostaną usunięte."
    if A:confirm("Przerwać instalację?", text, "Przerwij", "Wróć", true) then
        if job.task then job.task:cancel() end
        return "quit"
    end
end

A.onTerminate = function()
    if st.step == "install" and job.phase ~= "download" and not job.err then return false end
    return cancel() == "quit"
end

local function fieldList() return FIELDS[st.step] or {} end

local function onClick(z, x)
    local id, data = z.id, z.data
    if id ~= "field" and st.focus then setFocus(nil) end
    if id == "next" then nextStep()
    elseif id == "back" then prevStep()
    elseif id == "cancel" then return cancel() or true
    elseif id == "stop" then
        if job.task then job.task:cancel() onJobDone() end
    elseif id == "retry" then
        if job.files then writeAll() else startInstall() end
    elseif id == "reboot" then
        result = "reboot"
        return "quit"
    elseif id == "finish" then
        result = "done"
        return "quit"
    elseif id == "mode" then
        st.mode = data
    elseif id == "field" then
        setFocus(data)
        st[data]:click(A.F, x)
    elseif id:sub(1, 6) == "theme:" then
        st.theme = id:sub(7)
        I.theme = st.theme
        A:applyTheme()
    elseif id:sub(1, 6) == "clock:" then
        st.clock = id:sub(7)
    elseif id:sub(1, 6) == "scale:" then
        st.scale = tonumber(id:sub(7))
    elseif id == "autostart" then
        st.autostart = not st.autostart
    elseif id == "app" then
        st.apps[data] = not st.apps[data]
    end
    return true
end

A:run(function(ev)
    local name = ev[1]
    if net.task and net.task:event(ev) then
        if net.task.done then
            if net.task.ok then net.remote = net.task.result else net.err = net.task.err end
            net.task = nil
        end
        return true
    end
    if job.task and job.task:event(ev) then
        if job.task.done then onJobDone() end
        return true
    end
    if name == "timer" and ev[2] == blinkTimer then
        st.blink = not st.blink
        blinkTimer = st.focus and os.startTimer(0.5) or nil
        return true
    elseif name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if not z then
            if st.focus then setFocus(nil) end
            return true
        end
        return onClick(z, ev[3])
    elseif name == "mouse_scroll" then
        st.scroll = max(0, min(st.maxScroll or 0, st.scroll + ev[2] * 16))
        return true
    elseif (name == "char" or name == "paste") and st.focus then
        return st[st.focus]:event(name, ev[2]) and true or nil
    elseif name == "key" then
        local k = ev[2]
        if st.focus then
            local r = st[st.focus]:event("key", k)
            if r == "tab" or r == "submit" then
                local list = fieldList()
                local idx = 1
                for i, f in ipairs(list) do if f == st.focus then idx = i end end
                if r == "submit" and idx == #list then
                    setFocus(nil)
                    nextStep()
                else
                    setFocus(list[idx % #list + 1])
                end
                return true
            elseif r then
                st.blink = true
                return true
            end
        end
        if k == keys.enter or k == keys.numPadEnter then
            if st.step == "done" then
                result = "reboot"
                return "quit"
            end
            nextStep()
            return true
        elseif k == papp.ESC then
            prevStep()
            return true
        elseif k == keys.tab and #fieldList() > 0 then
            setFocus(fieldList()[1])
            return true
        elseif k == keys.pageDown or k == keys.pageUp then
            st.scroll = max(0, min(st.maxScroll or 0, st.scroll + (k == keys.pageDown and 60 or -60)))
            return true
        end
    end
end)

if blinkTimer then os.cancelTimer(blinkTimer) end
return result
