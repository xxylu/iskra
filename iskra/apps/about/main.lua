--[[
  Iskra OS - O systemie (wersja graficzna)

  Jak "Ten Mac" w macOS: po lewej duza ikona, nazwa i wersja systemu,
  po prawej karta z informacjami o komputerze (odswiezana co sekunde).
  Bez trybu graficznego - wersja tekstowa z tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end

local pui = papp.pui
local floor, max, min = math.floor, math.max, math.min

local A = papp.new()
local scroll, contentH = 0, 0
local bigIcon = nil

local function info()
    local label = os.getComputerLabel()
    local scr = kernel.screen()
    local st = kernel.stats()
    return {
        { "Użytkownik", tostring(kernel.whoami()) },
        { "Komputer", "#" .. os.getComputerID() .. (label and (" \"" .. label .. "\"") or "") },
        { "Jądro", tostring(kernel.version) },
        { "Ekran", scr.w .. " x " .. scr.h },
        { "Grafika", gui.graphics() and "256 kolorów" or "tekstowa" },
        { "Czas pracy", ui.formatTime(kernel.uptime()) },
        { "Procesy", tostring(st.processes) },
        { "Wolne miejsce", papp.size(fs.getFreeSpace("/")) },
    }
end

local function icon()
    if bigIcon == nil then
        local ic = A:appIcon(app and app.dir or fs.combine(iskra.root, "apps/about"))
        bigIcon = ic and pui.magnify(ic, 2) or false
    end
    return bigIcon or nil
end

function A:draw()
    local S, TH, pal, W, H = self.S, self.TH, self.pal, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    local wide = W >= 230
    local rows = info()
    local RH = 14

    -- lewa kolumna (albo naglowek w waskim oknie): ikona, nazwa, wersja
    local lx, lw = 0, wide and 100 or W
    local y = 10 - (wide and 0 or scroll)
    local ic = icon()
    local small = H < 150 or not wide
    if ic then
        local img = small and self:appIcon(app and app.dir) or ic
        if img then
            S:image(img, lx + floor((lw - img.w) / 2), y)
            y = y + img.h + 6
        end
    end
    self:center(lx, lw, y, "Iskra OS", TH.text, true)
    y = y + 12
    self:center(lx, lw, y, "Wersja " .. tostring(iskra.version), TH.sub)
    y = y + 11
    local host = (_HOST or ""):gsub("%s*%(.-%)%s*$", "")
    if host ~= "" then
        local lines = self.F:wrap(host, lw - 12)
        for i = 1, min(#lines, 2) do
            self:center(lx, lw, y, lines[i], TH.sub)
            y = y + 10
        end
    end
    local bw = self.F:width("OK") + 32
    local by
    if wide then
        by = H - 14 - 10
        self:button("ok", lx + floor((lw - bw) / 2), by, "OK", "primary", bw)
    end

    -- karta z informacjami
    local cx = wide and lw or 10
    local cw = W - cx - 10
    local cy = wide and (10 - scroll) or (y + 6)
    local ch = #rows * RH + 6
    S:box(cx, cy, cw, ch, 7, TH.card, TH.cardBorder, pal, TH.page)
    local labelW = 0
    for _, r in ipairs(rows) do labelW = max(labelW, self:width(r[1])) end
    local vx = cx + 10 + labelW + 10
    for i, r in ipairs(rows) do
        local ry = cy + 3 + (i - 1) * RH
        if i > 1 then S:fill(cx + 10, ry, cw - 20, 1, TH.sep) end
        self:text(cx + 10, ry + 4, r[1], TH.sub)
        self:text(vx, ry + 4, self:fit(r[2], cx + cw - 10 - vx), TH.text)
    end
    local bottom = cy + ch + 10
    if not wide then
        by = bottom
        self:button("ok", floor((W - bw) / 2), by, "OK", "primary", bw)
        bottom = by + 14 + 10
    end
    contentH = wide and (ch + 16) or (bottom + scroll)
    self:scrollbar("scroll", W - 5, 0, H, contentH, H, scroll)
end

local timer = os.startTimer(1)
A:run(function(ev)
    local name = ev[1]
    if name == "timer" and ev[2] == timer then
        timer = os.startTimer(1)
        return true
    elseif name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if z and z.id == "ok" then return "quit" end
        if z and z.id == "scroll" then
            scroll = A:scrollTo(z, ev[4])
            return true
        end
    elseif name == "mouse_scroll" then
        local old = scroll
        scroll = max(0, min(max(0, contentH - A.H), scroll + ev[2] * 14))
        return scroll ~= old
    elseif name == "key" then
        if ev[2] == keys.enter or ev[2] == keys.numPadEnter or ev[2] == keys.space then return "quit" end
    end
end)
