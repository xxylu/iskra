--[[
  Iskra OS - raport bledu programu (otwierany automatycznie przez pulpit,
  gdy program w oknie zakonczy sie bledem), wersja graficzna.
  Argumenty: tytul okna, komunikat bledu, slad stosu.
  Na karcie - slad stosu (przewijany); "Kopiuj" - caly raport do schowka.
  Bez trybu graficznego - wersja tekstowa z system/crash_tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then
    return papp.fallback(fs.combine(iskra.root, "system/crash_tui.lua"), ENV, table.unpack(args))
end

local floor, max, min = math.floor, math.max, math.min

local title, message, trace = tostring(args[1] or "?"), tostring(args[2] or "?"), tostring(args[3] or "")
local A = papp.new()
local PAD, LH = 14, 10
local lines, linesW = {}, nil
local scroll, viewH = 0, 0

-- Wiersze karty: komunikat bledu, potem slad stosu (bez naglowka
-- "stack traceback"), zawiniete do szerokosci w. Pierwsze wiersze
-- (komunikat) - kolorem tekstu.
local msgLines = 0
local function build(w)
    lines = {}
    for _, part in ipairs(A.F:wrap(message, w)) do lines[#lines + 1] = part end
    msgLines = #lines
    local first = true
    for raw in trace:gmatch("[^\n]+") do
        -- slad z debug.traceback zaczyna sie od komunikatu - juz jest wyzej
        if not raw:match("^stack traceback") and raw ~= message then
            if first then
                lines[#lines + 1] = ""
                first = false
            end
            local l = raw:gsub("^%s+", ""):gsub("\t", " ")
            for _, part in ipairs(A.F:wrap(l, w)) do lines[#lines + 1] = part end
        end
    end
    linesW = w
end

function A:draw()
    local S, TH, pal, W, H = self.S, self.TH, self.pal, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    self:iconTile(PAD, 12, "xmark", "danger")
    local tx = PAD + 28 + 12
    local tw = W - tx - PAD
    self:text(tx, 14, self:fit("Program przestał działać", tw, true), TH.text, true)
    self:text(tx, 28, self:fit(title, tw), TH.sub)
    local y = 38

    -- przyciski
    local by = H - 10 - 14
    local bx = W - PAD
    local w1 = max(52, self:width("Zamknij") + 16)
    bx = bx - w1
    self:button("ok", bx, by, "Zamknij", "primary", w1)
    local w2 = max(52, self:width("Kopiuj") + 16)
    bx = bx - 6 - w2
    self:button("copy", bx, by, "Kopiuj", nil, w2)

    -- karta ze sladem stosu (cala szerokosc)
    local cy = max(y + 4, 46)
    local ch = by - 8 - cy
    if ch < LH + 8 then return end
    S:rrect(PAD, cy, W - PAD * 2, ch, 6, TH.card, pal, TH.page)
    local iw = W - PAD * 2 - 20
    if linesW ~= iw then build(iw) end
    viewH = ch - 8
    local total = #lines * LH
    scroll = max(0, min(scroll, max(0, total - viewH)))
    local old = S:clip(PAD, cy + 4, W - PAD * 2, viewH)
    for i, l in ipairs(lines) do
        local ly = cy + 5 + (i - 1) * LH - scroll
        if ly + LH > cy and ly < cy + ch then self:text(PAD + 8, ly, l, i <= msgLines and TH.text or TH.sub) end
    end
    S:unclip(old)
    self:scrollbar("scroll", W - PAD - 6, cy + 3, ch - 6, total, viewH, scroll)
end

A:run(function(ev)
    local name = ev[1]
    if name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if not z then return nil end
        if z.id == "ok" then return "quit" end
        if z.id == "copy" then
            gui.setClipboard(title .. ": " .. message .. (trace ~= "" and ("\n" .. trace) or ""))
            A:say("Skopiowano raport do schowka")
        elseif z.id == "scroll" then
            scroll = A:scrollTo(z, ev[4])
        end
        return true
    elseif name == "mouse_drag" then
        local z = A.hb:test(ev[3], ev[4])
        if z and z.id == "scroll" then
            scroll = A:scrollTo(z, ev[4])
            return true
        end
    elseif name == "mouse_scroll" then
        scroll = max(0, scroll + ev[2] * LH * 2)
        return true
    elseif name == "key" then
        local k = ev[2]
        if k == keys.enter or k == keys.numPadEnter or k == papp.ESC then return "quit" end
        if k == keys.up or k == keys.down then
            scroll = max(0, scroll + (k == keys.up and -LH or LH))
            return true
        end
    end
end)
