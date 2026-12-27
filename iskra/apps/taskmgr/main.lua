--[[
  Iskra OS - Menedzer zadan (wersja graficzna)

  Jak Monitor aktywnosci w macOS. Na pasku narzedzi: zakonczenie
  i wstrzymanie zaznaczonego procesu oraz przelacznik "Procesy / Dziennik".

  Procesy: tabela procesow jadra (kliknij naglowek kolumny, zeby sortowac),
  prawy przycisk - menu (zakoncz, wymus zakonczenie, wstrzymaj, pokaz okno).
  "% CPU" - ile czasu procesora proces zajmowal przez ostatnie ~3 s,
  "Opoznienie" - sredni czas obslugi jednego zdarzenia (tyle czekaja w tym
  czasie inne procesy, bo planista jadra jest kooperacyjny). Laczny czas
  CPU i najdluzsze zdarzenie - na pasku stanu po zaznaczeniu procesu.
  Procesy innych uzytkownikow wymagaja hasla roota.
  Dziennik: log jadra (ostrzezenia i bledy w kolorze), przewija sie sam,
  dopoki jestes na jego koncu.

  Klawisze: strzalki - zaznaczenie, Delete - zakoncz, Tab - zakladka.
  Bez trybu graficznego - wersja tekstowa z tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end

local floor, max, min = math.floor, math.max, math.min

local A = papp.new()
local TBH, HDR, ROW, STH = 24, 16, 14, 16   -- pasek narzedzi, naglowek tabeli, wiersz, pasek stanu
local tab = "procs"
local procs, logRows = {}, {}
local selPid = nil
local sortKey, sortDesc = "pid", false
local scroll, logScroll, follow = 0, 0, true
local view = { y = 0, h = 0 }               -- obszar listy (liczony w draw)
local logWidth = nil

local STATUS = {
    running = "Działa", waiting = "Czeka", suspended = "Wstrzymany", dead = "Zakończony",
}

-- Laczny czas CPU: "850 ms", "12.4 s", "3:05:10".
local function fmtCpu(ms)
    ms = ms or 0
    if ms < 1000 then return floor(ms + 0.5) .. " ms" end
    if ms < 100000 then return ("%.1f s"):format(ms / 1000) end
    if ms < 3600000 then return floor(ms / 1000) .. " s" end
    return ui.formatTime(ms / 1000)
end

-- Obciazenie w procentach: "0.0", "3.4", "27".
local function fmtLoad(pct)
    pct = pct or 0
    if pct < 10 then return ("%.1f"):format(pct) end
    return tostring(floor(pct + 0.5))
end

-- Czas obslugi zdarzenia: "0.12 ms", "3.4 ms", "18 ms"; "-" - brak zdarzen.
local function fmtLat(ms)
    if not ms then return "-" end
    if ms < 0.01 then return "<0.01 ms" end
    if ms < 1 then return ("%.2f ms"):format(ms) end
    if ms < 10 then return ("%.1f ms"):format(ms) end
    return floor(ms + 0.5) .. " ms"
end

local function fmtClock(sec)
    sec = floor(sec or 0)
    if sec >= 3600 then return ui.formatTime(sec) end
    return ("%02d:%02d"):format(floor(sec / 60), sec % 60)
end

local function kindOf(p)
    if p.critical then return "system" end
    if p.windowed then return "okno" end
    if p.service then return "usługa" end
    return "proces"
end

-- ---------------------------------------------------------------------
-- Dane
-- ---------------------------------------------------------------------
local function sortProcs()
    local k = sortKey
    table.sort(procs, function(a, b)
        local va, vb = a[k], b[k]
        if k == "name" or k == "user" or k == "status" then
            va, vb = tostring(va or ""):lower(), tostring(vb or ""):lower()
        else
            va, vb = tonumber(va) or 0, tonumber(vb) or 0
        end
        if va == vb then return a.pid < b.pid end
        if sortDesc then return va > vb end
        return va < vb
    end)
end

local function refresh()
    procs = kernel.list()
    sortProcs()
    local found = false
    for _, p in ipairs(procs) do if p.pid == selPid then found = true end end
    if not found then selPid = nil end
    logWidth = nil   -- dziennik zawijany od nowa przy rysowaniu
end

local function selected()
    for i, p in ipairs(procs) do
        if p.pid == selPid then return p, i end
    end
end

-- Wiersze dziennika zawiniete do szerokosci w.
local function buildLog(w)
    logRows = {}
    local F = A.F
    for _, e in ipairs(kernel.getLog()) do
        local prefix = fmtClock(e.time)
        local lines = F:wrap(tostring(e.msg), max(20, w))
        for i, l in ipairs(lines) do
            logRows[#logRows + 1] = { time = i == 1 and prefix or nil, text = l, level = e.level, pid = e.pid }
        end
    end
    logWidth = w
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function act(kind, p)
    p = p or selected()
    if not p then return end
    local function fn()
        if kind == "term" then return kernel.kill(p.pid) end
        if kind == "kill" then return kernel.kill(p.pid, true) end
        if p.status == "suspended" then return kernel.resume(p.pid) end
        return kernel.suspend(p.pid)
    end
    if kind == "kill" and p.critical and not A:confirm("Wymuś zakończenie",
            p.name .. " to proces systemowy. Na pewno go zabić?", "Zabij", "Anuluj", true) then
        return
    end
    local ok, err = fn()
    if not ok and tostring(err):find("Brak uprawnien", 1, true) then
        -- proces innego uzytkownika: mozna powtorzyc jako root
        local done, a, b = A:asRoot("Proces " .. p.pid .. " należy do użytkownika " .. tostring(p.user) .. ".", fn)
        if not done then return refresh() end
        ok, err = a, b
    end
    if not ok then
        A:say(err or "Nie udało się", "error")
    elseif kind == "term" then
        A:say("Wysłano prośbę o zakończenie: " .. p.name)
    elseif kind == "kill" then
        A:say("Zabito proces " .. p.name)
    end
    refresh()
end

-- Okno "Zakonczyc proces?" (jak w Monitorze aktywnosci).
local function quitDialog(p)
    p = p or selected()
    if not p then return end
    local r = A:dialog {
        title = "Zakończyć proces " .. p.name .. "?",
        text = "Zakończ prosi program o zamknięcie. Wymuś zakończenie zatrzymuje go od razu (niezapisane dane przepadną).",
        buttons = { "Zakończ", "Wymuś", "Anuluj" },
    }
    if r == 1 then act("term", p) elseif r == 2 then act("kill", p) end
end

local function contextMenu(p, x, y)
    local items = {
        { label = "Zakończ...", disabled = not p },
        { label = "Wymuś zakończenie", disabled = not p },
        { label = (p and p.status == "suspended") and "Wznów" or "Wstrzymaj", disabled = not p },
        "-",
        { label = "Pokaż okno", disabled = not (p and p.windowed) },
        { label = "Odśwież" },
    }
    local c = A:menu(x, y, items)
    if c == 1 then quitDialog(p)
    elseif c == 2 then act("kill", p)
    elseif c == 3 then act("pause", p)
    elseif c == 5 then gui.focus(p.pid)
    elseif c == 6 then refresh()
    end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
-- Kolumny tabeli dopasowane do szerokosci okna (waskie - mniej kolumn).
local function columns(W)
    local cols = {
        { id = "name", label = "Nazwa" },
        { id = "pid", label = "PID", w = 28, right = true, prio = 1 },
        { id = "user", label = "Użytkownik", w = 56, prio = 5 },
        { id = "status", label = "Stan", w = 60, prio = 2 },
        { id = "load", label = "% CPU", w = 34, right = true, prio = 3 },
        { id = "lat", label = "Opóźnienie", w = 61, right = true, prio = 4 },
        { id = "events", label = "Zdarzenia", w = 48, right = true, prio = 6 },
    }
    -- kolumny wg waznosci, dopoki na nazwe zostaje co najmniej 70 px
    local fixed, on = 0, {}
    for prio = 1, 6 do
        for _, c in ipairs(cols) do
            if c.prio == prio and W - 16 - fixed - (c.w + 8) >= 70 then
                on[c.id] = true
                fixed = fixed + c.w + 8
            end
        end
    end
    local out = {}
    for _, c in ipairs(cols) do
        if not c.prio or on[c.id] then out[#out + 1] = c end
    end
    out[1].w = max(30, W - 16 - fixed)
    local x = 8
    for _, c in ipairs(out) do
        c.x = x
        x = x + c.w + 8
    end
    return out
end

local function cell(p, id)
    if id == "pid" then return tostring(p.pid) end
    if id == "user" then return tostring(p.user or "?") end
    if id == "status" then return STATUS[p.status] or tostring(p.statusLabel or p.status) end
    if id == "load" then return fmtLoad(p.load) end
    if id == "lat" then return fmtLat(p.lat) end
    if id == "events" then return tostring(p.events or 0) end
    return tostring(p.name)
end

local function drawToolbar()
    local S, TH, W = A.S, A.TH, A.W
    A:bar(0, TBH)
    local p = selected()
    local x = 6
    x = x + A:tool("quit", x, 4, "xmark", nil, { disabled = not p }) + 2
    local paused = p and p.status == "suspended"
    x = x + A:tool("pause", x, 4, paused and "play" or "pause", nil, { disabled = not p }) + 2
    local opts = { { id = "tab:procs", label = "Procesy" }, { id = "tab:log", label = "Dziennik" } }
    local sw = A:segWidth(opts)
    local sx = max(x + 8, floor((W - sw) / 2))
    A:segmented(sx, 5, opts, "tab:" .. tab, TH.side)
    local up = "Czas pracy " .. ui.formatTime(kernel.uptime())
    local uw = A:width(up)
    if sx + sw + 12 + uw <= W - 8 then A:text(W - 8 - uw, 9, up, TH.sub) end
end

local function drawStatus(text)
    local S, TH, W, H = A.S, A.TH, A.W, A.H
    A:bar(H - STH, STH, true)
    A:text(8, H - STH + 5, A:fit(text, W - 16), TH.sub)
end

local function drawProcs()
    local S, TH, pal, W, H = A.S, A.TH, A.pal, A.W, A.H
    local cols = columns(W)
    local top = TBH
    -- naglowek tabeli
    S:fill(0, top, W, HDR, TH.card)
    S:fill(0, top + HDR - 1, W, 1, TH.sep)
    for i, c in ipairs(cols) do
        local key = "sort:" .. c.id
        local on = sortKey == c.id
        if A.hover == key then S:fill(c.x - 4, top, c.w + 8, HDR - 1, TH.hover) end
        local lw = A:width(c.label, on)
        local lx = c.right and (c.x + c.w - lw) or c.x
        A:text(lx, top + 5, A:fit(c.label, c.w), on and TH.text or TH.head, on)
        if on then
            local sx = c.right and (lx - 9) or (lx + lw + 4)
            if sx >= c.x - 4 and sx + 7 <= c.x + c.w + 4 then
                S:symbol(sortDesc and "chevD" or "chevU", sx, top + 6, TH.sub)
            end
        end
        if i > 1 then S:fill(c.x - 5, top + 3, 1, HDR - 7, TH.sep) end
        A.hb:add(key, c.x - 4, top, c.w + 8, HDR)
    end
    -- wiersze
    local y0 = top + HDR
    local vh = H - STH - y0
    view.y, view.h = y0, vh
    local total = #procs * ROW
    scroll = max(0, min(scroll, max(0, total - vh)))
    S:fill(0, y0, W, vh, TH.card)
    local old = S:clip(0, y0, W, vh)
    for i, p in ipairs(procs) do
        local ry = y0 + (i - 1) * ROW - scroll
        if ry + ROW > y0 and ry < y0 + vh then
            local sel = p.pid == selPid
            local bg = sel and (A.focused and TH.sel or TH.selDim) or (i % 2 == 0 and TH.alt or TH.card)
            S:fill(0, ry, W, ROW, bg)
            local fg = sel and (A.focused and TH.selText or TH.selDimText) or TH.text
            local sub = sel and fg or TH.sub
            for _, c in ipairs(cols) do
                local text = cell(p, c.id)
                local color = sub
                if c.id == "name" then
                    -- kropka: stan procesu
                    local dot = p.status == "suspended" and TH.warn or (p.critical and TH.danger or (p.windowed and TH.accent or TH.ok))
                    if sel then dot = fg end
                    S:disc(c.x, ry + 4, 6, dot, pal, bg)
                    A:text(c.x + 10, ry + 4, A:fit(text, c.w - 10), fg)
                else
                    if c.id == "status" and not sel then
                        color = p.status == "suspended" and TH.warn or TH.sub
                    end
                    text = A:fit(text, c.w)
                    local tx = c.right and (c.x + c.w - A:width(text)) or c.x
                    A:text(tx, ry + 4, text, color)
                end
            end
            A.hb:add("row", 0, max(ry, y0), W, ROW, p, "row:" .. p.pid)
        end
    end
    S:unclip(old)
    A:scrollbar("scroll", W - 5, y0, vh, total, vh, scroll)
    -- pasek stanu: szczegoly zaznaczonego procesu
    local p = selected()
    local st = kernel.stats()
    local text
    if p then
        text = ("%s - PID %d, %s, %s, CPU łącznie %s, najdłużej %s, rodzic %d, start %s"):format(
            p.name, p.pid, tostring(p.user), kindOf(p), fmtCpu(p.cpu), fmtLat(p.peak),
            p.parent or 0, fmtClock(p.started))
    else
        local total = 0
        for _, q in ipairs(procs) do total = total + (q.load or 0) end
        text = ("Procesy: %d   Obciążenie: %s%%   Zdarzenia: %d"):format(st.processes, fmtLoad(total), st.events)
    end
    drawStatus(text)
end

local function drawLog()
    local S, TH, pal, W, H = A.S, A.TH, A.pal, A.W, A.H
    local y0 = TBH
    local vh = H - STH - y0
    local tw = A:width("00:00") + 18
    local textW = W - tw - 16
    if logWidth ~= textW then buildLog(textW) end
    view.y, view.h = y0, vh
    local LH = 11
    local total = #logRows * LH + 8
    local maxScroll = max(0, total - vh)
    if follow then logScroll = maxScroll end
    logScroll = max(0, min(logScroll, maxScroll))
    S:fill(0, y0, W, vh, TH.card)
    local old = S:clip(0, y0, W, vh)
    local COL = { warn = TH.warn, error = TH.danger, debug = TH.sub }
    for i, r in ipairs(logRows) do
        local ry = y0 + 4 + (i - 1) * LH - logScroll
        if ry + LH > y0 and ry < y0 + vh then
            if r.time then
                A:text(8, ry + 2, r.time, TH.sub)
                local c = COL[r.level]
                if c then S:disc(8 + tw - 12, ry + 2, 6, c, pal, TH.card) end
            end
            A:text(8 + tw, ry + 2, r.text, (r.level == "warn" or r.level == "error") and COL[r.level] or TH.text)
        end
    end
    S:unclip(old)
    A:scrollbar("logscroll", W - 5, y0, vh, total, vh, logScroll)
    local st = kernel.stats()
    drawStatus(("Wpisy: %d   Procesy: %d   Zdarzenia: %d"):format(#kernel.getLog(), st.processes, st.events))
end

function A:draw()
    self.S:fill(0, 0, self.W, self.H, self.TH.page)
    self.toastLift = STH
    drawToolbar()
    if tab == "procs" then drawProcs() else drawLog() end
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
local function ensureVisible()
    local _, i = selected()
    if not i then return end
    local ry = (i - 1) * ROW
    if ry < scroll then scroll = ry end
    if ry + ROW > scroll + view.h then scroll = ry + ROW - view.h end
end

local function setTab(t)
    tab = t
    follow = true
    refresh()
end

local drag = nil
refresh()
local timer = os.startTimer(1)
A:run(function(ev)
    local name = ev[1]
    if name == "timer" and ev[2] == timer then
        timer = os.startTimer(1)
        refresh()
        return true
    elseif name == "mouse_click" then
        local btn, x, y = ev[2], ev[3], ev[4]
        local z = A.hb:test(x, y)
        drag = nil
        if z then
            local id = z.id
            if id == "tab:procs" or id == "tab:log" then
                setTab(id:sub(5))
            elseif id == "quit" then
                quitDialog()
            elseif id == "pause" then
                act("pause")
            elseif id:sub(1, 5) == "sort:" then
                local k = id:sub(6)
                if sortKey == k then sortDesc = not sortDesc else sortKey, sortDesc = k, k == "load" or k == "lat" or k == "events" end
                sortProcs()
            elseif id == "row" then
                selPid = z.data.pid
                if btn == 2 then
                    A:refresh()
                    contextMenu(z.data, x, y)
                elseif A:double("row:" .. z.data.pid) and z.data.windowed then
                    gui.focus(z.data.pid)
                end
            elseif id == "scroll" or id == "logscroll" then
                drag = z
                if id == "scroll" then scroll = A:scrollTo(z, y) else
                    logScroll = A:scrollTo(z, y)
                    follow = logScroll >= z.data.max
                end
            end
        elseif tab == "procs" and y >= view.y and y < view.y + view.h then
            selPid = nil
            if btn == 2 then
                A:refresh()
                contextMenu(nil, x, y)
            end
        end
        return true
    elseif name == "mouse_drag" and drag then
        if drag.id == "scroll" then scroll = A:scrollTo(drag, ev[4]) else
            logScroll = A:scrollTo(drag, ev[4])
            follow = logScroll >= drag.data.max
        end
        return true
    elseif name == "mouse_up" then
        drag = nil
    elseif name == "mouse_scroll" then
        if tab == "procs" then
            scroll = max(0, scroll + ev[2] * ROW * 2)
        else
            logScroll = max(0, logScroll + ev[2] * 22)
            local total = #logRows * 11 + 8
            follow = logScroll >= total - view.h
        end
        return true
    elseif name == "key" then
        local k = ev[2]
        if k == keys.tab then
            setTab(tab == "procs" and "log" or "procs")
        elseif tab == "procs" then
            local _, i = selected()
            if k == keys.up or k == keys.down then
                i = i and (i + (k == keys.up and -1 or 1)) or 1
                i = max(1, min(#procs, i))
                selPid = procs[i] and procs[i].pid
                ensureVisible()
            elseif k == keys.home then
                selPid = procs[1] and procs[1].pid
                ensureVisible()
            elseif k == keys["end"] then
                selPid = procs[#procs] and procs[#procs].pid
                ensureVisible()
            elseif k == keys.delete then
                quitDialog()
            else
                return nil
            end
        else
            if k == keys.up or k == keys.pageUp then
                logScroll = logScroll - (k == keys.up and 11 or view.h)
                follow = false
            elseif k == keys.down or k == keys.pageDown then
                logScroll = logScroll + (k == keys.down and 11 or view.h)
                follow = logScroll >= #logRows * 11 + 8 - view.h
            elseif k == keys["end"] then
                follow = true
            else
                return nil
            end
        end
        return true
    end
end)
