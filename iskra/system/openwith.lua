--[[
  Iskra OS - okno "Otworz za pomoca..." (wersja graficzna)
  Uzycie: openwith <plik>

  Pokazuje aplikacje z folderu aplikacji, ktore potrafia otworzyc plik
  (najpierw te, ktore znaja jego rozszerzenie). "Zawsze otwieraj pliki .x"
  zapisuje wybor w ustawieniach uzytkownika. Dwuklik albo Enter - otworz,
  strzalki - wybor, spacja - przelacznik, Esc - zamknij.
  Bez trybu graficznego - wersja tekstowa z system/openwith_tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then
    return papp.fallback(fs.combine(iskra.root, "system/openwith_tui.lua"), ENV, table.unpack(args))
end

local floor, max, min = math.floor, math.max, math.min

local path = "/" .. fs.combine(args[1] or "", "")
local name = fs.getName(path)
local isDir = fs.isDir(path)
local ext = name:match("^.+%.([%w_]+)$")
ext = ext and ext:lower() or ""
local canRemember = ext ~= "" and not isDir
local remember = false

local handlers = gui.handlers(path)
local dirs = {}
for _, a in ipairs(gui.apps()) do dirs[a.id] = a.dir end
local A = papp.new()
local ROW, PAD = 15, 12
local list = A:list { rowH = ROW }   -- lista aplikacji (lib/papp.lua)
for i, h in ipairs(handlers) do
    if h.default then list:select(i) end
end

local function open()
    local h = handlers[list.sel]
    if not h then return false end
    gui.openFile(path, h.id, remember and canRemember)
    return true
end

function A:draw()
    local S, TH, pal, W, H = self.S, self.TH, self.pal, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    -- naglowek: ikona pliku, nazwa i podpowiedz
    local ic = self:fileIcon(name, isDir)
    local tx = PAD
    if ic then
        S:image(ic, PAD, 9)
        tx = PAD + 24 + 8
    end
    self:text(tx, 12, self:fit(name, W - tx - PAD, true), TH.text, true)
    self:text(tx, 24, self:fit("Wybierz aplikację do otwarcia.", W - tx - PAD), TH.sub)

    -- przyciski i przelacznik od dolu
    local by = H - 10 - 14
    local bx = W - PAD
    local labels = { "Otwórz", "Anuluj" }
    for i = 1, 2 do
        local bw = max(52, self:width(labels[i]) + 16)
        bx = bx - bw
        if i == 1 then
            self:button("ok", bx, by, labels[i], "primary", bw, { disabled = handlers[list.sel] == nil })
        else
            self:button("cancel", bx, by, labels[i], nil, bw)
        end
        bx = bx - 6
    end
    local ly = 42
    local lb = by - 8
    if canRemember then
        local cy = by - 20
        local on = remember
        S:box(PAD, cy, 11, 11, 3, on and TH.accent or TH.field, on and TH.accent or TH.fieldBorder, pal, TH.page)
        if on then S:symbol("check", PAD + 2, cy + 3, TH.accentText) end
        local label = self:fit("Zawsze dla plików ." .. ext, W - PAD * 2 - 16)
        self:text(PAD + 16, cy + 2, label, TH.text)
        self.hb:add("remember", PAD, cy - 2, 16 + self:width(label), 15)
        lb = cy - 7
    end

    -- lista aplikacji na karcie
    list:draw(PAD, ly, W - PAD * 2, lb - ly, #handlers, function(i, rx, ry, rw, on, fg, sub)
        local h = handlers[i]
        local aic = self:appIcon(dirs[h.id], true)
        if aic then S:image(aic, rx + 6, ry + 1) end
        local detail = h.default and "domyślna" or (h.recommended and "polecana" or "")
        local dw = detail ~= "" and self:width(detail) or 0
        if dw > 0 then self:text(rx + rw - 8 - dw, ry + 4, detail, sub) end
        self:text(rx + 24, ry + 4, self:fit(h.name, rw - 24 - dw - 16), fg)
    end, "Żadna aplikacja nie otwiera tego pliku")
end

A:run(function(ev)
    local name = ev[1]
    local r = list:event(ev)
    if r == "activate" then
        if open() then return "quit" end
        return true
    elseif r then
        return true
    end
    if name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if not z then return nil end
        if z.id == "ok" then
            if open() then return "quit" end
        elseif z.id == "cancel" then
            return "quit"
        elseif z.id == "remember" then
            remember = not remember
        end
        return true
    elseif name == "key" then
        local k = ev[2]
        if k == papp.ESC then return "quit" end
        if k == keys.space and canRemember then
            remember = not remember
        elseif k == keys.enter or k == keys.numPadEnter then
            if open() then return "quit" end   -- brak aplikacji na liscie
        else
            return nil
        end
        return true
    end
end)
