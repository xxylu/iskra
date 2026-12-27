--[[
  Iskra OS - O systemie (wersja tekstowa - bez trybu graficznego).
  Wersja graficzna: main.lua.
]]

local hb = ui.hitbox()
local th = ui.theme

local function draw()
    local w, h = term.getSize()
    hb:clear()
    ui.fill(1, 1, w, h, th.bg)

    local label = os.getComputerLabel()
    local scr = kernel.screen()
    local sw, sh = scr.w, scr.h
    local st = kernel.stats()
    local rows = {
        { "Uzytkownik", kernel.whoami() },
        { "Jadro", kernel.version },
        { "Komputer", "#" .. os.getComputerID() .. (label and (" " .. label) or "") },
        { "Ekran", sw .. "x" .. sh },
        { "Czas pracy", ui.formatTime(kernel.uptime()) },
        { "Procesy", tostring(st.processes) },
        { "Dysk", (ui.formatSpace("/"):gsub("^zajete ", "")) },
        { "Grafika", gui.graphics() and "256 kolorow" or "tekstowa" },
    }
    -- logo tylko gdy jest miejsce
    local y = 2
    if h >= #rows + 10 then
        ui.center(y, "\\ | /", colors.orange, th.bg)
        ui.center(y + 1, "-- \4 --", colors.yellow, th.bg)
        ui.center(y + 2, "/ | \\", colors.orange, th.bg)
        y = y + 3
    end
    ui.center(y, "Iskra OS " .. iskra.version, th.fg, th.bg)
    y = y + 2
    for _, r in ipairs(rows) do
        if y > h - 2 then break end
        ui.write(3, y, ui.pad(r[1], 11), th.mutedText, th.bg)
        ui.write(14, y, ui.trunc(r[2], w - 15), th.fg, th.bg)
        y = y + 1
    end
    if y <= h - 2 then
        ui.write(3, y, ui.trunc(_HOST or "", w - 4), th.mutedText, th.bg)
    end
    ui.button(hb, "ok", math.floor((w - 4) / 2) + 1, h - 1, "OK", "primary")
end

local timer = os.startTimer(1)
while true do
    draw()
    local ev, a, x, y = os.pullEvent()
    if ev == "timer" and a == timer then
        timer = os.startTimer(1)
    elseif ev == "mouse_click" and hb:test(x, y) == "ok" then
        return
    elseif ev == "key" and (a == keys.enter or a == keys.numPadEnter) then
        return
    end
end
