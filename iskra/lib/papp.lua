--[[
  Iskra OS - szkielet aplikacji graficznej (papp)

  Wspolny poczatek wszystkich aplikacji rysowanych w pikselach (lib/pui.lua),
  zeby wygladaly i zachowywaly sie tak samo jak Ustawienia:

    local papp = dofile(fs.combine(iskra.root, "lib/papp.lua"))
    (wczytany przez loadfile w srodowisku aplikacji - widzi gui, kernel, app:
       local ENV = _ENV or getfenv(1)
       local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))() )
    local A = papp.new { colors = { light = {...}, dark = {...} } }
    function A:draw() ... end          -- rysuje cale okno w A.S
    A:run(function(ev) ... end)        -- petla zdarzen (true = przerysuj)

  A ma: S (powierzchnia), F (czcionka), hb (strefy klikniec), pal (paleta),
  TH (kolory motywu - indeksy palety, zmieniane w miejscu po zmianie
  motywu), kit (kontrolki), ctx (dla okien modalnych kit:menu / kit:dialog),
  hover (klucz strefy pod kursorem), W, H (rozmiar w pikselach).

  Wspolne zachowanie: zmiana motywu (iskra_theme), zmiana rozmiaru okna,
  podswietlanie pod kursorem, komunikaty na dole (A:say), haslo roota
  w oknie dialogowym (A:asRoot), ikony aplikacji i plikow (.ipx).
]]

local ROOT = (iskra and iskra.root) or "/iskra"
local pui = dofile(fs.combine(ROOT, "lib/pui.lua"))
local FONT_DATA = dofile(fs.combine(ROOT, "lib/font.lua"))
local floor, min, max = math.floor, math.min, math.max

local papp = { pui = pui, FONT = FONT_DATA, ROOT = ROOT }

-- Czy mozna uruchomic wersje graficzna (CraftOS-PC z trybem 256 kolorow).
function papp.available()
    return term.setGraphicsMode ~= nil and gui and gui.graphics and gui.graphics() and true or false
end

--[[ Uruchamia wersje tekstowa aplikacji - dla CC bez trybu graficznego.
     file - nazwa pliku obok main.lua aplikacji albo pelna sciezka (z "/"),
     env - srodowisko aplikacji (_ENV / getfenv). ]]
function papp.fallback(file, env, ...)
    local path = file
    if not file:find("/", 1, true) then
        local dir = (type(app) == "table" and app.dir) or fs.getDir(shell and shell.getRunningProgram() or "")
        path = fs.combine(dir, file)
    end
    local fn, err = loadfile(path, nil, env)
    if not fn then error(err, 0) end
    return fn(...)
end

-- Rodzaj pliku (nazwa ikony w /iskra/icons) - jak w lib/apps.lua.
local KIND = {
    lua = "lua", [""] = "program",
    txt = "text", md = "text", log = "text", cfg = "text", json = "text", conf = "text", csv = "text",
    nfp = "image", nft = "image", bimg = "image", iwp = "image", png = "image", ipx = "image",
    cpp = "cpp", cc = "cpp", h = "cpp", c = "c",
}
function papp.ext(name)
    local e = tostring(name):match("^.+%.([%w_]+)$")
    return e and e:lower() or ""
end
function papp.kind(name, isDir)
    if isDir then return "dir" end
    return KIND[papp.ext(name)] or "other"
end

-- Rozmiar w bajtach, jednostki dziesietne jak w Finderze (1 KB = 1000 B,
-- limit dysku CC 1000000 B = "1 MB"): "512 B", "12 KB", "2.8 MB", "677 GB".
function papp.size(n)
    n = tonumber(n) or 0
    if n < 1000 then return floor(n) .. " B" end
    local units = { "KB", "MB", "GB", "TB" }
    local u = 0
    repeat
        n = n / 1000
        u = u + 1
    until n < 999.5 or u == #units
    local s = n < 9.95 and ("%.1f"):format(n):gsub("%.0$", "") or tostring(floor(n + 0.5))
    return s .. " " .. units[u]
end

-- Opis miejsca na dysku dla sciezki: "zajęte 2.8 MB z 1 MB" (dysk komputera,
-- kernel.disk) albo "wolne 1.2 MB" (inne dyski). short - bez slowa
-- "zajęte" ("2.8 MB z 1 MB"; "1.2 MB wolne").
function papp.space(path, short)
    local d = fs.getDrive(path) == "hdd" and kernel and kernel.disk and kernel.disk() or nil
    if d and d.used then
        local s = papp.size(d.used) .. (d.limit and (" z " .. papp.size(d.limit)) or "")
        return short and s or ("zajęte " .. s)
    end
    local free = papp.size(fs.getFreeSpace(path))
    return short and (free .. " wolne") or ("wolne " .. free)
end

local App = {}
App.__index = App

--[[ opts:
     colors   - dodatkowe kolory aplikacji: { light = { klucz = 0xRRGGBB }, dark = {...} }
     palFirst, palLast - miejsca palety na kolory interfejsu (domyslnie 16-205) ]]
function papp.new(opts)
    opts = opts or {}
    local A = setmetatable({ opts = opts }, App)
    A.pui, A.FONT, A.ROOT = pui, FONT_DATA, ROOT
    A.F = pui.font(FONT_DATA)
    -- terminal okna (nie term.current() z chwili rysowania - program moze
    -- przekierowac term, np. Terminal dla shella)
    local out = term.current()
    A.term = out
    out.setGraphicsMode(2)
    A.W, A.H = out.getSize(true)
    A.S = pui.surface(A.W, A.H, 0)
    A.hb = pui.hitbox()
    -- kolory ikon (206-253, jak na pulpicie) i kolory interfejsu
    A.ICON_PAL = pui.iconPalette(fs.combine(ROOT, "icons/paleta.txt"))
    for i, v in pairs(A.ICON_PAL) do out.setPaletteColor(i, v) end
    A.pal = pui.palette(opts.palFirst or 16, opts.palLast or 205, function(i, hex) out.setPaletteColor(i, hex) end)
    for i, v in pairs(A.ICON_PAL) do A.pal:define(i, v) end
    A.TH = {}
    A.focused = true
    A.icons = {}
    A.clicks = {}
    A.ctx = {
        S = A.S,
        render = function() A:render() end,
        present = function() A:present() end,
        onEvent = function(ev) return A:modalEvent(ev) end,
        onResize = function() A:resized() end,
    }
    A:applyTheme()
    return A
end

-- ---------------------------------------------------------------------
-- Motyw
-- ---------------------------------------------------------------------
function App:applyTheme()
    self.themeName = gui.config("theme") == "dark" and "dark" or "light"
    local pal, TH = self.pal, self.TH
    pal:reset()
    for k in pairs(TH) do TH[k] = nil end
    for k, v in pairs(pui.THEMES[self.themeName]) do TH[k] = pal:color(v) end
    local extra = self.opts.colors and self.opts.colors[self.themeName]
    if extra then
        for k, v in pairs(extra) do TH[k] = pal:color(v) end
    end
    self.kit = self.kit or pui.kit(self.F, pal, TH)
    self.S:invalidate()
    if self.onTheme then self:onTheme() end
end

function App:dark() return self.themeName == "dark" end

-- Nowy rozmiar okna (term_resize) - takze gdy otwarty jest dialog.
function App:resized()
    local w, h = self.term.getSize(true)
    self.S:resize(w, h, self.TH.page)
    self.W, self.H = w, h
    if self.onResize then self:onResize(w, h) end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
function App:render()
    local S = self.S
    self.W, self.H = S.w, S.h
    self.hb:clear()
    S:unclip()
    if self.draw then self:draw() end
    S:unclip()
    self:drawToast()
end

function App:present() self.S:present(self.term) end

function App:refresh()
    self:render()
    self:present()
end

-- Tekst czcionka proporcjonalna (y - gora wielkich liter). Zwraca x za napisem.
function App:text(x, y, s, c, bold) return self.S:text(self.F, x, y, s, c or self.TH.text, bold) end
function App:fit(s, w, bold) return self.F:fit(s, w, bold) end
function App:width(s, bold) return self.F:width(s, bold) end

-- Tekst wysrodkowany w poziomie w (x, w).
function App:center(x, w, y, s, c, bold)
    local tw = self.F:width(s, bold)
    return self:text(x + floor((w - tw) / 2), y, s, c, bold)
end

-- Pasek narzedzi / stanu: tlo i linia oddzielajaca (bottom - linia u dolu).
function App:bar(y, h, lineAtTop)
    local S, TH = self.S, self.TH
    S:fill(0, y, self.W, h, TH.side)
    S:fill(0, lineAtTop and y or (y + h - 1), self.W, 1, TH.sideLine)
end

-- ---------------------------------------------------------------------
-- Komunikaty (na dole okna, znikaja po kilku sekundach)
-- ---------------------------------------------------------------------
function App:say(text, level)
    self.message, self.messageLevel = tostring(text), level or "ok"
    if self.messageTimer then os.cancelTimer(self.messageTimer) end
    self.messageTimer = os.startTimer(4)
end

function App:drawToast()
    if not self.message then return end
    local S, F, TH, pal = self.S, self.F, self.TH, self.pal
    local ax, aw = self.toastX or 0, self.toastW or self.W
    local text = F:fit(self.message, max(20, aw - 44))
    local w = F:width(text) + 32
    local x = ax + floor((aw - w) / 2)
    local y = self.H - 26 - (self.toastLift or 0)
    S:shadow(x, y, w, 18, 9, pal, 1.4)
    S:rrect(x, y, w, 18, 9, TH.toast, pal)
    local lv = self.messageLevel
    S:disc(x + 8, y + 5, 8, lv == "error" and TH.danger or (lv == "warn" and TH.warn or TH.ok), pal)
    S:text(F, x + 22, y + 6, text, TH.toastText)
    self.hb:add("toast", x, y, w, 18)
end

-- ---------------------------------------------------------------------
-- Okna modalne i haslo roota
-- ---------------------------------------------------------------------
-- Zdarzenia, ktore przychodza, gdy otwarte jest menu albo okno dialogowe.
function App:modalEvent(ev)
    if ev[1] == "iskra_theme" then
        self:applyTheme()
        return true
    elseif ev[1] == "timer" and ev[2] == self.messageTimer then
        self.message, self.messageTimer = nil, nil
        return true
    end
    if self.onModalEvent then return self:onModalEvent(ev) end
end

function App:menu(x, y, items, opts) return self.kit:menu(self.ctx, x, y, items, opts) end
function App:alert(title, text) return self.kit:alert(self.ctx, title, text) end
function App:confirm(title, text, yes, no, danger) return self.kit:confirm(self.ctx, title, text, yes, no, danger) end
function App:prompt(title, text, default, mask) return self.kit:prompt(self.ctx, title, text, default, mask) end
function App:dialog(spec) return self.kit:dialog(self.ctx, spec) end

-- Komunikat bledu bez "plik:linia: " na poczatku.
function papp.errmsg(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

-- Wykonuje fn jako root (okno z haslem roota). Zwraca true i wyniki fn albo nil.
function App:asRoot(reason, fn, ...)
    local fargs = table.pack(...)
    local function run(pw) return table.pack(pcall(kernel.sudo, pw, fn, table.unpack(fargs, 1, fargs.n))) end
    local res
    if kernel.sudoValid() then
        res = run(nil)
    else
        local text = reason or "Ta operacja wymaga uprawnień roota."
        for attempt = 1, 3 do
            local pw = self:prompt("Hasło roota", attempt == 1 and text or ("Nieprawidłowe hasło. " .. text), nil, true)
            if not pw then return nil end
            res = run(pw)
            if not res[1] or res[2] then break end
        end
    end
    if not res[1] then
        self:say(papp.errmsg(res[2]), "error")
        return nil
    end
    if not res[2] then
        self:say(res[3] or "Nieprawidłowe hasło roota", "error")
        return nil
    end
    return true, table.unpack(res, 3, res.n)
end

-- ---------------------------------------------------------------------
-- Ikony (.ipx 24x27 albo zmniejszone o polowe: 12x13)
-- ---------------------------------------------------------------------
function App:loadIcon(path, small)
    local key = path .. (small and "|s" or "")
    local ic = self.icons[key]
    if ic == nil then
        ic = pui.loadIpx(path, self.ICON_PAL) or false
        if ic and small then ic = pui.minify(ic, 2) end
        self.icons[key] = ic
    end
    return ic or nil
end

-- Ikona typu pliku (folder, tekst, lua, obrazek ...).
function App:fileIcon(name, isDir, small)
    return self:loadIcon(fs.combine(ROOT, "icons/" .. papp.kind(name, isDir) .. ".ipx"), small)
        or self:loadIcon(fs.combine(ROOT, "icons/other.ipx"), small)
end

-- Ikona aplikacji (folder aplikacji) albo nil.
function App:appIcon(dir, small)
    if not dir then return nil end
    return self:loadIcon(fs.combine(dir, "icon.ipx"), small)
end

-- ---------------------------------------------------------------------
-- Kontrolki (rysowane w S, ze strefami klikniec w hb)
-- ---------------------------------------------------------------------
-- Przycisk (h = 14). style: nil, "primary", "danger". Zwraca szerokosc.
function App:button(id, x, y, text, style, w, opts)
    opts = opts or {}
    w = w or self.F:width(text) + 16
    if opts.disabled then
        local S, TH, pal = self.S, self.TH, self.pal
        S:rrect(x, y, w, 14, 4, pal:mix(TH.btn, opts.bg or TH.page, 0.4), pal, opts.bg or TH.page)
        S:text(self.F, x + floor((w - self.F:width(text)) / 2), y + 4, text, TH.menuDisabled)
        return w
    end
    self.kit:button(self.S, x, y, text, style, w, self.hover == (opts.key or id), opts.bg or self.TH.page)
    self.hb:add(id, x, y, w, 15, opts.data, opts.key)
    return w
end

--[[ Przycisk paska narzedzi: bez tla, pod kursorem podswietlony.
     sym - symbol z pui.SYMBOLS albo nil, label - napis albo nil.
     opts: w, h (16), bg (tlo pod spodem), on (wcisniety), disabled, fg,
     data, key. Zwraca szerokosc. ]]
function App:tool(id, x, y, sym, label, opts)
    opts = opts or {}
    local S, F, TH, pal = self.S, self.F, self.TH, self.pal
    local s = sym and pui.SYMBOLS[sym]
    local cw = (s and s.w or 0) + (label and F:width(label) or 0) + ((s and label) and 4 or 0)
    local w = opts.w or (cw + (label and 14 or 10))
    local h = opts.h or 16
    local bg = opts.bg or TH.side
    local key = opts.key or id
    if opts.on then
        S:rrect(x, y, w, h, 4, TH.toolOn, pal, bg)
    elseif self.hover == key and not opts.disabled then
        S:rrect(x, y, w, h, 4, TH.toolHover, pal, bg)
    end
    local fg = opts.disabled and TH.menuDisabled or (opts.fg or TH.text)
    local cx = x + floor((w - cw) / 2)
    if s then
        S:symbol(sym, cx, y + floor((h - s.h) / 2), opts.symFg or fg)
        cx = cx + s.w + 4
    end
    if label then S:text(F, cx, y + floor((h - 7) / 2), label, fg) end
    if not opts.disabled then self.hb:add(id, x, y, w, h, opts.data, key) end
    return w
end

-- Szerokosc przycisku paska narzedzi (bez rysowania).
function App:toolWidth(sym, label)
    local s = sym and pui.SYMBOLS[sym]
    local cw = (s and s.w or 0) + (label and self.F:width(label) or 0) + ((s and label) and 4 or 0)
    return cw + (label and 14 or 10)
end

-- Przycisk segmentowy; opts = { { id, label } ... }. Zwraca szerokosc.
function App:segmented(x, y, opts, cur, bg)
    local rects, total = self.kit:segmented(self.S, x, y, opts, cur, self.hover, bg or self.TH.side)
    for _, r in ipairs(rects) do self.hb:add(r.id, r.x, r.y, r.w, r.h) end
    return total
end

function App:segWidth(opts)
    local _, total = self.kit:segWidths(opts)
    return total
end

function App:switch(id, x, y, on, bg)
    self.kit:switch(self.S, x, y, on, bg or self.TH.card)
    self.hb:add(id, x, y, 24, 14)
end

-- Przycisk z lista (etykieta i strzalki gora/dol, jak NSPopUpButton).
function App:popup(id, x, y, w, text, bg)
    local S, F, TH, pal = self.S, self.F, self.TH, self.pal
    bg = bg or TH.card
    local fill = self.hover == id and pal:mix(TH.btn, TH.text, 0.08) or TH.btn
    S:rrect(x, y + 1, w, 14, 4, TH.btnShadow, pal, bg)
    S:rrect(x, y, w, 14, 4, fill, pal, bg)
    S:text(F, x + 7, y + 4, F:fit(text, w - 22), TH.btnText)
    S:symbol("updown", x + w - 11, y + 4, TH.btnText)
    self.hb:add(id, x, y, w, 15)
end

--[[ Pasek przewijania (3 px, zaokraglony) przy prawej krawedzi obszaru:
     x - kolumna, y/h - wysokosc obszaru, total - wysokosc tresci,
     visible - widoczna czesc, offset - przewiniecie. Strefa id (data =
     geometria dla App:scrollTo). ]]
function App:scrollbar(id, x, y, h, total, visible, offset)
    if total <= visible or h < 8 then return end
    local S, TH, pal = self.S, self.TH, self.pal
    local th = max(12, floor(h * visible / total))
    local maxOff = total - visible
    local ty = y + floor((h - th) * min(1, offset / maxOff) + 0.5)
    S:rrect(x, ty + 1, 3, th - 2, 1, TH.scroll, pal)
    self.hb:add(id, x - 3, y, 8, h, { y = y, h = h, th = th, max = maxOff })
end

-- Przewiniecie dla klikniecia / przeciagniecia paska w punkcie my.
function App:scrollTo(z, my)
    local g = z.data
    if not g then return 0 end
    local t = (my - g.y - g.th / 2) / max(1, g.h - g.th)
    return floor(max(0, min(1, t)) * g.max + 0.5)
end

-- Podwojne klikniecie: true, gdy ten sam klucz kliknieto dwa razy w 0,5 s.
function App:double(key)
    local t = os.epoch("utc")
    local last = self.clicks
    if last.key == key and t - last.time < 500 then
        last.key = nil
        return true
    end
    last.key, last.time = key, t
    return false
end

-- ---------------------------------------------------------------------
-- Okno-dialog (okna systemowe: haslo roota, nowy folder, usuwanie ...)
-- ---------------------------------------------------------------------
papp.ESC = keys.escape or 1   -- Esc (w CraftOS-PC kod 1, jak w LWJGL)

-- Symbol z pui.SYMBOLS powiekszony 2x (na kafelek ikony).
function App:bigSymbol(name, x, y, c)
    local s = pui.SYMBOLS[name]
    if not s then return end
    local pts = s.pts
    for i = 1, #pts, 2 do self.S:fill(x + pts[i] * 2, y + pts[i + 1] * 2, 2, 2, c) end
end

-- Kafelek ikony (28x28): symbol na kolorowym tle (tone - klucz koloru TH).
function App:iconTile(x, y, sym, tone, bg)
    local S, TH, pal = self.S, self.TH, self.pal
    S:rrect(x, y, 28, 28, 7, TH[tone or "accent"] or TH.accent, pal, bg or TH.page)
    local s = pui.SYMBOLS[sym]
    if s then self:bigSymbol(sym, x + floor((28 - s.w * 2) / 2), y + floor((28 - s.h * 2) / 2), TH.accentText) end
end

--[[ Cale okno jest dialogiem (tytul i ramke ma juz okno). Po lewej kafelek
     z ikona, po prawej tytul, tekst, pole i przyciski na dole. spec:
       icon, tone ("accent" | "danger" | "warn") - kafelek ikony
       title, text
       input = { text, mask, placeholder, pos } - pole tekstowe (pos - kursor)
       chips = { { id =, label = } ... } - szybki wybor pod polem;
         chipOn(id, field) -> zaznaczony?, onChip(id, field)
       buttons = { "OK", "Anuluj" } (pierwszy - domyslny), danger
       submit(i, text, field) - wywolywane po wybraniu przycisku; zwraca
         komunikat bledu (okno zostaje, komunikat zamiast tekstu) albo nil
     Enter - pierwszy przycisk, Esc - ostatni. Zwraca numer przycisku
     (nil - okno zamknieto) i tekst pola. ]]
function App:page(spec)
    local buttons = spec.buttons or { "OK" }
    local field = spec.input and pui.field {
        text = spec.input.text, mask = spec.input.mask, placeholder = spec.input.placeholder,
    } or nil
    if field and spec.input.pos then field.pos = spec.input.pos end
    local err = nil
    local blink, blinkTimer = true, nil
    local result, resultText = nil, nil
    local PAD = 14

    local function resetBlink()
        if not field then return end
        blink = true
        if blinkTimer then os.cancelTimer(blinkTimer) end
        blinkTimer = os.startTimer(0.5)
    end

    function self:draw()
        local S, TH, W, H = self.S, self.TH, self.W, self.H
        S:fill(0, 0, W, H, TH.page)
        self:iconTile(PAD, 12, spec.icon or "info", spec.tone)
        local tx = PAD + 28 + 12
        local tw = W - tx - PAD
        local by = H - 10 - 14
        local y = 14
        self:text(tx, y, self:fit(spec.title or "", tw, true), TH.text, true)
        y = y + 14
        -- miejsce na tekst: do pola / chipow / przyciskow
        local below = (field and 22 or 0) + (spec.chips and 20 or 0)
        local maxLines = max(1, floor((by - 6 - below - y) / 10))
        local lines = self.F:wrap(err or spec.text or "", tw)
        for i = 1, min(#lines, maxLines) do
            local l = lines[i]
            if i == maxLines and #lines > maxLines then l = self:fit(l .. " ...", tw) end
            self:text(tx, y, l, err and TH.danger or TH.sub)
            y = y + 10
        end
        y = max(y + 4, by - 6 - below)
        if field then
            field:draw(self.kit, S, tx, y, tw, self.focused, blink, TH.page)
            self.hb:add("field", tx, y, tw, 16)
            y = y + 22
        end
        if spec.chips then
            local cx = tx
            for _, c in ipairs(spec.chips) do
                local cw = self.F:width(c.label) + 12
                if cx + cw > tx + tw then break end
                local on = spec.chipOn and spec.chipOn(c.id, field)
                local key = "chip:" .. c.id
                local fill = on and TH.accent or (self.hover == key and TH.toolHover or TH.btn)
                S:rrect(cx, y, cw, 13, 6, fill, self.pal, TH.page)
                self:text(cx + 6, y + 3, c.label, on and TH.accentText or TH.btnText)
                self.hb:add("chip", cx, y, cw, 13, c.id, key)
                cx = cx + cw + 4
            end
        end
        -- przyciski od prawej; pierwszy (domyslny) skrajnie z prawej
        local bx = W - PAD
        for i = 1, #buttons do
            local label = buttons[i]
            local bw = max(52, self.F:width(label) + 16)
            bx = bx - bw
            local style = i == 1 and (spec.danger and "danger" or "primary") or nil
            self:button("btn", bx, by, label, style, bw, { data = i, key = "btn:" .. i })
            bx = bx - 6
        end
    end

    local function choose(i)
        local text = field and field.text or nil
        if spec.submit then
            local e = spec.submit(i, text, field)
            if e then
                err = e
                resetBlink()
                return true
            end
        end
        result, resultText = i, text
        return "quit"
    end

    resetBlink()
    self:run(function(ev)
        local name = ev[1]
        if name == "timer" and ev[2] == blinkTimer then
            blink = not blink
            blinkTimer = os.startTimer(0.5)
            return true
        elseif name == "mouse_click" then
            local z = self.hb:test(ev[3], ev[4])
            if not z then return nil end
            if z.id == "btn" then return choose(z.data) end
            if z.id == "field" and field then
                field:click(self.F, ev[3])
                resetBlink()
            elseif z.id == "chip" and spec.onChip then
                spec.onChip(z.data, field)
                resetBlink()
            end
            return true
        elseif name == "key" then
            local k = ev[2]
            if k == papp.ESC then
                if #buttons > 1 then return choose(#buttons) end
                return "quit"
            end
            if k == keys.enter or k == keys.numPadEnter then return choose(1) end
            if field and field:event("key", k) then
                resetBlink()
                return true
            end
        elseif (name == "char" or name == "paste") and field then
            if field:event(name, ev[2]) then
                resetBlink()
                return true
            end
        end
    end)
    if blinkTimer then os.cancelTimer(blinkTimer) end
    return result, resultText
end

-- ---------------------------------------------------------------------
-- Petla zdarzen
-- ---------------------------------------------------------------------
--[[ Wspolne zdarzenia. Zwraca: przerysowac?, zdarzenie obsluzone (nie
     przekazywac aplikacji)? ]]
function App:handle(ev)
    local name = ev[1]
    if name == "mouse_move" then
        local z = ev[3] and self.hb:test(ev[3], ev[4])
        local k = (z and z.id ~= "nop") and z.key or nil
        if k ~= self.hover then
            self.hover = k
            return true, false
        end
        return false, false
    elseif name == "mouse_click" then
        local z = self.hb:test(ev[3], ev[4])
        if z and z.id == "toast" then
            self.message = nil
            return true, true
        end
    elseif name == "iskra_theme" then
        self:applyTheme()
        return true, false
    elseif name == "term_resize" then
        self:resized()
        return true, false
    elseif name == "timer" and ev[2] == self.messageTimer then
        self.message, self.messageTimer = nil, nil
        return true, true
    elseif name == "iskra_focus" then
        self.focused = ev[2] and true or false
        if not ev[2] then self.hover = nil end
        return true, false
    end
    return false, false
end

--[[ Petla: onEvent(ev) zwraca true (przerysuj), "quit" (koniec) albo nil.
     "terminate" konczy aplikacje (A.onTerminate moze temu zapobiec,
     zwracajac false). ]]
function App:run(onEvent)
    self:refresh()
    while true do
        local ev = table.pack(os.pullEventRaw())
        if ev[1] == "terminate" then
            if not self.onTerminate or self:onTerminate() ~= false then return end
            self:refresh()
        else
            local dirty, consumed = self:handle(ev)
            local r
            if not consumed then r = onEvent(ev) end
            if r == "quit" then return end
            if dirty or r then self:refresh() end
        end
    end
end

-- ---------------------------------------------------------------------
-- Lista na karcie (Uruchom, Otworz za pomoca): wiersze stalej wysokosci,
-- zaznaczenie w kolorze akcentu, podswietlenie pod kursorem, pasek
-- przewijania (klikniecie i przeciaganie), kolko myszy i klawisze.
-- ---------------------------------------------------------------------
local List = {}
List.__index = List

-- Kolory tekstu wiersza: zaznaczony (aktywne / nieaktywne okno) albo zwykly.
function App:rowColors(on)
    local TH = self.TH
    if not on then return TH.text, TH.sub end
    if self.focused then return TH.selText, TH.selSub end
    return TH.selDimText, TH.selDimText
end

--[[ spec: id (strefy wierszy, domyslnie "row"), rowH (16), homeEnd (false -
     Home / End zostaja dla pola tekstowego). Pola: sel, top, visible, n. ]]
function App:list(spec)
    spec = spec or {}
    return setmetatable({
        app = self, id = spec.id or "row", rowH = spec.rowH or 16, homeEnd = spec.homeEnd ~= false,
        sel = 1, top = 0, visible = 1, n = 0, follow = true,
    }, List)
end

function List:move(d)
    if self.n == 0 then return end
    self.sel = max(1, min(self.n, self.sel + d))
    self.follow = true
end

function List:select(i)
    self.sel, self.follow = i or 1, true
end

--[[ Karta z lista n wierszy w (x, y, w, h). row(i, rx, ry, rw, on, fg, sub)
     rysuje tresc wiersza. Bez wierszy - tekst empty na srodku. ]]
function List:draw(x, y, w, h, n, row, empty)
    local A = self.app
    local S, TH, pal, RH = A.S, A.TH, A.pal, self.rowH
    self.n = n
    if h < RH + 4 then return false end
    S:rrect(x, y, w, h, 6, TH.card, pal, TH.page)
    self.visible = max(1, floor((h - 4) / RH))
    if n == 0 then
        local lines = A.F:wrap(empty or "", w - 24)
        local ty = y + floor((h - #lines * 10) / 2) + 2
        for i, l in ipairs(lines) do A:center(x, w, ty + (i - 1) * 10, l, TH.sub) end
        return true
    end
    if self.sel > n then self.sel = n end
    if self.follow then
        if self.sel > self.top + self.visible then self.top = self.sel - self.visible end
        if self.sel <= self.top then self.top = self.sel - 1 end
        self.follow = false
    end
    self.top = max(0, min(self.top, n - self.visible))
    local rx, rw = x + 2, w - 4 - (n > self.visible and 5 or 0)
    for i = self.top + 1, min(n, self.top + self.visible) do
        local ry = y + 2 + (i - self.top - 1) * RH
        local on, key = i == self.sel, self.id .. ":" .. i
        if on then
            S:rrect(rx, ry, rw, RH, 4, A.focused and TH.sel or TH.selDim, pal, TH.card)
        elseif A.hover == key then
            S:rrect(rx, ry, rw, RH, 4, TH.hover, pal, TH.card)
        end
        local fg, sub = A:rowColors(on)
        row(i, rx, ry, rw, on, fg, sub)
        A.hb:add(self.id, rx, ry, rw, RH, i, key)
    end
    A:scrollbar(self.id .. ":scroll", x + w - 6, y + 3, h - 6, n * RH, self.visible * RH, self.top * RH)
    return true
end

--[[ Zdarzenie: nil (nie dla listy), true (zmiana - przerysuj), "click"
     (klikniety wiersz list.sel), "activate" (Enter albo podwojne klikniecie). ]]
function List:event(ev)
    local name, A = ev[1], self.app
    if name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if not z then return nil end
        if z.id == self.id then
            self.sel = z.data
            if A:double(self.id .. ":" .. z.data) then return "activate" end
            return "click"
        elseif z.id == self.id .. ":scroll" then
            self.drag = z
            self.top = floor(A:scrollTo(z, ev[4]) / self.rowH + 0.5)
            return true
        end
    elseif name == "mouse_drag" and self.drag then
        self.top = floor(A:scrollTo(self.drag, ev[4]) / self.rowH + 0.5)
        return true
    elseif name == "mouse_up" and self.drag then
        self.drag = nil
        return true
    elseif name == "mouse_scroll" then
        self.top = max(0, min(self.top + ev[2], self.n - self.visible))
        return true
    elseif name == "key" then
        local k = ev[2]
        if k == keys.up then self:move(-1)
        elseif k == keys.down then self:move(1)
        elseif k == keys.pageUp then self:move(-self.visible)
        elseif k == keys.pageDown then self:move(self.visible)
        elseif self.homeEnd and k == keys.home then self:move(-self.n)
        elseif self.homeEnd and k == keys["end"] then self:move(self.n)
        elseif (k == keys.enter or k == keys.numPadEnter) and self.n > 0 then return "activate"
        else return nil end
        return true
    end
    return nil
end

-- ---------------------------------------------------------------------
-- Dokument (Edytor, Paint): tytul okna, zapis (jako root, gdy brak
-- uprawnien), "Zapisac zmiany?", wybor pliku do otwarcia.
-- ---------------------------------------------------------------------
local Doc = {}
Doc.__index = Doc

--[[ spec: app (poczatek tytulu okna, np. "Edytor"), noun ("Dokument"),
     file (tekst pytania o sciezke), default() - sciezka nowego pliku,
     ext (wymuszane rozszerzenie, np. "nfp"), binary (zapis bajtow),
     data() - zawartosc do zapisu, newText (pytanie o nowy plik).
     Dokument ma pola path i dirty (aplikacja dodaje wlasne). ]]
function App:document(spec)
    return setmetatable({ app = self, spec = spec, path = nil, dirty = false }, Doc)
end

function Doc:name() return self.path and fs.getName(self.path) or "Bez tytułu" end

-- Tytul okna (ASCII): "Edytor - notatki.txt *".
function Doc:updateTitle()
    local t = self.spec.app .. " - " .. pui.ascii(self:name()) .. (self.dirty and " *" or "")
    if t ~= self.lastTitle then
        gui.setTitle(t)
        self.lastTitle = t
    end
end

-- Sciezka od uzytkownika (wzgledna - od katalogu domowego) albo nil.
function Doc:askPath(title, default)
    local p = self.app:prompt(title, self.spec.file or "Ścieżka do pliku:", default)
    if not p or p == "" then return nil end
    if p:sub(1, 1) ~= "/" then p = "/" .. fs.combine(gui.home(), p) end
    return p
end

local function writeDoc(path, data, binary)
    local h, err = fs.open(path, binary and "wb" or "w")
    if not h then error(err or ("Nie można zapisać " .. path), 0) end
    h.write(data)
    h.close()
end

function Doc:saveAs(path)
    local A, data, binary = self.app, self.spec.data(), self.spec.binary
    local ok, err = pcall(writeDoc, path, data, binary)
    if not ok then
        err = papp.errmsg(err)
        if err:find("Access denied", 1, true) or err:find("Brak uprawnien", 1, true) then
            if not A:asRoot("Zapis w " .. path .. " wymaga hasła roota.", writeDoc, path, data, binary) then return false end
        else
            A:alert("Zapisz", err)
            return false
        end
    end
    self.path, self.dirty = path, false
    A:say("Zapisano " .. fs.getName(path))
    return true
end

-- Zapisz (as - "Zapisz jako"). false, gdy anulowano albo blad.
function Doc:save(as)
    local A, path = self.app, self.path
    if as or not path then
        path = self:askPath(as and "Zapisz jako" or "Zapisz", self.path or self.spec.default())
        if not path then return false end
        local ext = self.spec.ext
        if ext and not path:lower():match("%." .. ext .. "$") then path = path .. "." .. ext end
        if fs.isDir(path) then
            A:alert("Zapisz", path .. " to folder.")
            return false
        end
        if path ~= self.path and fs.exists(path) and not A:confirm("Zapisz",
            "Plik " .. fs.getName(path) .. " już istnieje. Zastąpić go?", "Zastąp", "Anuluj", true) then
            return false
        end
    end
    return self:saveAs(path)
end

-- Niezapisane zmiany: zapisac? false, gdy anulowano.
function Doc:confirmDiscard()
    if not self.dirty then return true end
    local r = self.app:dialog {
        title = "Zapisać zmiany?",
        text = self.spec.noun .. " " .. self:name() .. " ma niezapisane zmiany. Jeśli go nie zapiszesz, zostaną utracone.",
        buttons = { "Zapisz", "Nie zapisuj", "Anuluj" },
    }
    if r == 1 then return self:save() end
    return r == 2
end

--[[ "Otworz": po "Zapisac zmiany?" pyta o plik (od folderu dir). Zwraca
     sciezke i true (plik istnieje), sciezke i false (nowy plik, po
     potwierdzeniu) albo nil (anulowano). ]]
function Doc:ask(dir)
    if not self:confirmDiscard() then return nil end
    local A = self.app
    dir = fs.combine(dir or "", "")
    local p = self:askPath("Otwórz", dir == "" and "/" or ("/" .. dir .. "/"))
    if not p then return nil end
    if fs.isDir(p) then
        A:alert("Otwórz", p .. " to folder.")
        return nil
    end
    if not fs.exists(p) then
        if not A:confirm("Otwórz", "Plik " .. p .. " nie istnieje. " .. (self.spec.newText or "Utworzyć nowy?"),
            "Utwórz", "Anuluj") then
            return nil
        end
        return p, false
    end
    return p, true
end

return papp
