--[[
  Iskra OS - Menedzer zadan
  Zakladka "Procesy": lista procesow jadra; mozna je zakonczyc (terminate),
  zabic (kill) albo wstrzymac i wznowic. Procesy innych uzytkownikow
  wymagaja hasla roota. Zakladka "Dziennik": log jadra.
]]

local th = ui.theme
local tab = "procs"
local hb = ui.hitbox()
local procs, logLines = {}, {}
local follow = true
local W, H = term.getSize()

-- %CPU z ostatnich ~3 s i opoznienie (sredni czas obslugi zdarzenia)
local function fmtLoad(pct)
    pct = pct or 0
    if pct < 10 then return ("%.1f"):format(pct) end
    return tostring(math.floor(pct + 0.5))
end

local function fmtLat(ms)
    if not ms then return "-" end
    if ms < 0.01 then return "<.01ms" end
    if ms < 1 then return ("%.2fms"):format(ms) end
    if ms < 10 then return ("%.1fms"):format(ms) end
    if ms < 10000 then return math.floor(ms + 0.5) .. "ms" end
    return math.floor(ms / 1000) .. "s"
end

local function fmtClock(sec)
    sec = math.floor(sec)
    if sec >= 3600 then return ui.formatTime(sec) end
    return ("%02d:%02d"):format(math.floor(sec / 60), sec % 60)
end

-- Kolumny dopasowane do szerokosci okna (na wasskim ekranie mniej kolumn).
local function columns(w)
    local cols = { user = w >= 30, cpu = w >= 38, events = w >= 45 }   -- events: kolumna opoznienia
    local fixed = 4 + 1 + 1 + 8 + (cols.user and 7 or 0) + (cols.cpu and 7 or 0) + (cols.events and 7 or 0)
    cols.name = math.max(4, w - fixed)
    return cols
end

local procList = ui.list {
    render = function(p, _, selected, w)
        local c = columns(w)
        local fgc, muted = ui.th(selected and "selectText" or "fg"), ui.th("mutedText")
        if selected then muted = fgc end
        local status = { running = ui.th("ok"), suspended = ui.th("warn") }
        local text = ui.pad(tostring(p.pid), 4, "right") .. " " .. ui.pad(p.name, c.name) .. " "
        local nameColor = p.critical and ui.th("error") or (p.service and ui.th("accent") or fgc)
        if selected then nameColor = fgc end
        local fg = string.rep(muted, 4) .. fgc .. string.rep(nameColor, c.name) .. fgc
        if c.user then
            text = text .. ui.pad(p.user or "?", 6) .. " "
            fg = fg .. string.rep(muted, 7)
        end
        text = text .. ui.pad(p.statusLabel, 8)
        fg = fg .. string.rep(selected and fgc or (status[p.status] or fgc), 8)
        if c.cpu then
            text = text .. " " .. ui.pad(fmtLoad(p.load), 6, "right")
            fg = fg .. string.rep(muted, 7)
        end
        if c.events then
            text = text .. " " .. ui.pad(fmtLat(p.lat), 6, "right")
            fg = fg .. string.rep(muted, 7)
        end
        return text, fg, string.rep(ui.th(selected and "select" or "bg"), #text)
    end,
}

local logList = ui.list {
    render = function(l)
        local colors_ = { warn = ui.th("warn"), error = ui.th("error"), debug = ui.th("mutedText") }
        return l.text, string.rep(colors_[l.level] or ui.th("fg"), #l.text), string.rep(ui.th("bg"), #l.text)
    end,
}

-- ---------------------------------------------------------------------
local function refresh()
    local selPid = procs[procList.sel] and procs[procList.sel].pid
    procs = kernel.list()
    procList:setItems(procs, true)
    for i, p in ipairs(procs) do
        if p.pid == selPid then procList.sel = i end
    end
    procList:clamp()

    logLines = {}
    local width = math.max(10, W - 1)
    for _, e in ipairs(kernel.getLog()) do
        local prefix = "[" .. fmtClock(e.time) .. "] "
        local wrapped = ui.wrap(e.msg, width - #prefix)
        for i, l in ipairs(wrapped) do
            logLines[#logLines + 1] = {
                text = (i == 1 and prefix or string.rep(" ", #prefix)) .. l, level = e.level,
            }
        end
    end
    logList:setItems(logLines, true)
    if follow then
        logList.scroll = math.max(0, #logLines - logList.h)
    end
end

local function act(kind)
    local p = procs[procList.sel]
    if not p then return end
    local ok, err = true, nil
    if kind == "term" then
        ok, err = kernel.kill(p.pid)
    elseif kind == "kill" then
        if p.critical and not ui.confirm("Zabij proces",
                p.name .. " to proces systemowy. Na pewno go zabic?") then
            return
        end
        ok, err = kernel.kill(p.pid, true)
    elseif kind == "pause" then
        if p.status == "suspended" then
            ok, err = kernel.resume(p.pid)
        else
            ok, err = kernel.suspend(p.pid)
        end
    end
    if not ok and tostring(err):find("Brak uprawnien", 1, true) then
        -- proces innego uzytkownika: mozna powtorzyc jako root
        local fn
        if kind == "term" then fn = function() return kernel.kill(p.pid) end
        elseif kind == "kill" then fn = function() return kernel.kill(p.pid, true) end
        elseif p.status == "suspended" then fn = function() return kernel.resume(p.pid) end
        else fn = function() return kernel.suspend(p.pid) end end
        local done, a, b = gui.sudo("Proces " .. p.pid .. " nalezy do uzytkownika " .. tostring(p.user) .. ".", fn)
        if done then
            ok, err = a, b
        elseif a ~= "Anulowano" then
            ok, err = false, a
        else
            ok = true
        end
    end
    if not ok then gui.notify(err, "error") end
    refresh()
end

-- ---------------------------------------------------------------------
local function drawTabs()
    ui.fill(1, 1, W, 1, th.panel)
    local x = 1
    for _, t in ipairs { { "procs", " Procesy " }, { "log", " Dziennik " } } do
        local active = tab == t[1]
        ui.write(x, 1, t[2], active and th.fg or th.mutedText, active and th.bg or th.panel)
        hb:add("tab:" .. t[1], x, 1, #t[2])
        x = x + #t[2]
    end
end

local function draw()
    W, H = term.getSize()
    hb:clear()
    drawTabs()
    if tab == "procs" then
        local c = columns(W)
        local header = " PID " .. ui.pad("Nazwa", c.name) .. " " .. (c.user and ui.pad("Uzytk.", 7) or "")
            .. ui.pad("Stan", 8)
            .. (c.cpu and (" " .. ui.pad("%CPU", 6, "right")) or "")
            .. (c.events and (" " .. ui.pad("Opozn", 6, "right")) or "")
        ui.write(1, 2, ui.pad(header, W), th.statusText, th.status)
        procList.x, procList.y, procList.w, procList.h = 1, 3, W, math.max(1, H - 4)
        procList:clamp()
        procList:draw()
        -- przyciski
        ui.fill(1, H - 1, W, 1, th.bg)
        local p = procs[procList.sel]
        local x = 2
        x = x + ui.button(hb, "term", x, H - 1, "Zakoncz", "normal", not p) + 1
        x = x + ui.button(hb, "kill", x, H - 1, "Zabij", "danger", not p) + 1
        ui.button(hb, "pause", x, H - 1, (p and p.status == "suspended") and "Wznow" or "Wstrzymaj",
            "normal", not p)
        -- szczegoly zaznaczonego procesu
        local info
        if p then
            local kind = p.critical and "system" or (p.windowed and "okno" or (p.service and "usluga" or "proces"))
            info = ("PID %d, %s, rodzic %d, %s, start %s"):format(
                p.pid, tostring(p.user), p.parent, kind, fmtClock(p.started))
        else
            info = "Brak zaznaczenia"
        end
        ui.fill(1, H, W, 1, th.panel)
        ui.write(2, H, ui.trunc(info, W - 2), th.panelText, th.panel)
    else
        logList.x, logList.y, logList.w, logList.h = 1, 2, W, math.max(1, H - 2)
        logList:clamp()
        logList:draw()
        local st = kernel.stats()
        local info = ("Wpisy: %d  Procesy: %d  Zdarzenia: %d"):format(#logLines, st.processes, st.events)
        ui.fill(1, H, W, 1, th.panel)
        ui.write(2, H, ui.trunc(info, W - 2), th.panelText, th.panel)
    end
    -- czas pracy w prawym gornym rogu
    local up = "czas pracy " .. ui.formatTime(kernel.uptime()) .. " "
    if W > 22 + #up then ui.write(W - #up + 1, 1, up, th.mutedText, th.panel) end
end

-- ---------------------------------------------------------------------
refresh()
local timer = os.startTimer(1)
while true do
    draw()
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if name == "timer" and ev[2] == timer then
        timer = os.startTimer(1)
        refresh()
    elseif name == "mouse_click" then
        local id = hb:test(ev[3], ev[4])
        if id == "tab:procs" or id == "tab:log" then
            tab = id:sub(5)
            refresh()
        elseif id then
            act(id)
        elseif tab == "procs" then
            procList:click(ev[3], ev[4])
        end
    elseif name == "mouse_scroll" then
        if tab == "procs" then
            procList:scrollBy(ev[2])
        else
            logList:scrollBy(ev[2])
            follow = logList.scroll >= #logLines - logList.h
        end
    elseif name == "key" then
        local k = ev[2]
        if tab == "procs" then
            if not procList:key(k) then
                if k == keys.delete then act("term")
                elseif k == keys.tab then tab = "log"; refresh() end
            end
        else
            if k == keys.tab then
                tab = "procs"
            elseif k == keys.up or k == keys.pageUp then
                logList:scrollBy(k == keys.up and -1 or -logList.h)
                follow = false
            elseif k == keys.down or k == keys.pageDown then
                logList:scrollBy(k == keys.down and 1 or logList.h)
                follow = logList.scroll >= #logLines - logList.h
            end
        end
    elseif name == "term_resize" then
        refresh()
    end
end
