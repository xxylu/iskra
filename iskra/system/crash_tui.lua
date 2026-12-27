--[[
  Iskra OS - raport bledu programu (otwierany automatycznie przez pulpit,
  gdy program w oknie zakonczy sie bledem). Wersja tekstowa dla komputerow
  bez trybu graficznego (uruchamia ja system/crash.lua).
  Argumenty: tytul okna, komunikat bledu, slad stosu.
]]

local title, message, trace = ...
local hb = ui.hitbox()
local th = ui.theme
local lines = {}
local list = ui.list {
    render = function(l) return l, th.mutedText, th.bg end,
}

local function rebuild(w)
    lines = {}
    for _, l in ipairs(ui.wrap(message or "?", w - 2)) do lines[#lines + 1] = l end
    if trace and trace ~= "" then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Slad stosu:"
        for raw in tostring(trace):gmatch("[^\n]+") do
            if not raw:match("^stack traceback") then
                for _, l in ipairs(ui.wrap(raw:gsub("^%s+", " "), w - 2)) do lines[#lines + 1] = l end
            end
        end
    end
    list:setItems(lines, true)
end

local function draw()
    local w, h = term.getSize()
    hb:clear()
    ui.fill(1, 1, w, h, th.bg)
    ui.fill(1, 1, w, 1, th.danger)
    ui.write(2, 1, ui.trunc("Program \"" .. tostring(title) .. "\" przestal dzialac", w - 2), th.dangerText, th.danger)
    list.x, list.y, list.w, list.h = 2, 3, w - 2, math.max(1, h - 5)
    rebuild(w - 1)
    list:draw()
    ui.button(hb, "ok", w - 9, h - 1, "Zamknij", "primary")
end

while true do
    draw()
    local ev, a, x, y = os.pullEvent()
    if ev == "mouse_click" and hb:test(x, y) == "ok" then
        return
    elseif ev == "mouse_scroll" then
        list:scrollBy(a)
    elseif ev == "key" and (a == keys.enter or a == keys.numPadEnter) then
        return
    end
end
