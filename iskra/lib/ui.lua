--[[
  Iskra OS - biblioteka interfejsu dla aplikacji (ui)

  Rysuje zawsze na term.current(), czyli w oknie aplikacji. Zawiera:
    * tekst:    ui.trunc, ui.pad, ui.wrap, ui.formatSize, ui.formatTime
    * rysunek:  ui.fill, ui.write, ui.center, ui.button
    * klikanie: ui.hitbox()   - strefy klikniec (przyciski, wiersze...)
    * lista:    ui.list{...}  - przewijana lista z zaznaczeniem
    * dialogi:  ui.alert, ui.confirm, ui.prompt, ui.password, ui.menu -
                modalne okienka rysowane wewnatrz okna aplikacji
    * motywy:   ui.theme - kolory biezacego motywu ("light" albo "dark");
                aplikacje rysuja kolorami z ui.theme, a po zmianie motywu
                dostaja zdarzenie "iskra_theme" i rysuja sie od nowa
]]

local ui = {}

ui.themes = {
    light = {
        bg = colors.white, fg = colors.black,
        panel = colors.lightGray, panelText = colors.black,      -- paski narzedzi
        status = colors.gray, statusText = colors.white,         -- paski stanu
        title = colors.blue, titleText = colors.white,           -- naglowki dialogow
        muted = colors.lightGray, mutedText = colors.gray,
        button = colors.lightGray, buttonText = colors.black,
        primary = colors.blue, primaryText = colors.white,
        danger = colors.red, dangerText = colors.white,
        select = colors.lightBlue, selectText = colors.black,
        field = colors.lightGray, fieldText = colors.black,
        menu = colors.lightGray, menuText = colors.black, menuSel = colors.lightBlue,
        menuDisabled = colors.gray, menuSep = colors.gray,
        scroll = colors.lightGray, scrollThumb = colors.gray,
        accent = colors.blue, ok = colors.green, warn = colors.orange, error = colors.red,
    },
    dark = {
        bg = colors.gray, fg = colors.white,
        panel = colors.black, panelText = colors.white,
        status = colors.black, statusText = colors.lightGray,
        title = colors.blue, titleText = colors.white,
        muted = colors.black, mutedText = colors.lightGray,
        button = colors.lightGray, buttonText = colors.black,
        primary = colors.blue, primaryText = colors.white,
        danger = colors.red, dangerText = colors.white,
        select = colors.blue, selectText = colors.white,
        field = colors.black, fieldText = colors.white,
        menu = colors.black, menuText = colors.white, menuSel = colors.blue,
        menuDisabled = colors.gray, menuSep = colors.gray,
        scroll = colors.black, scrollThumb = colors.lightGray,
        accent = colors.lightBlue, ok = colors.lime, warn = colors.yellow, error = colors.red,
    },
}

-- Tabela biezacego motywu. Zmieniamy jej zawartosc w miejscu, wiec
-- zapamietane odwolania (local th = ui.theme) dalej sa aktualne.
ui.theme = {}
ui.themeName = nil

function ui.setTheme(name)
    local t = ui.themes[name] or ui.themes.light
    for k in pairs(ui.theme) do ui.theme[k] = nil end
    for k, v in pairs(t) do ui.theme[k] = v end
    ui.themeName = ui.themes[name] and name or "light"
end
ui.setTheme("light")

local HEX = {}
for i = 0, 15 do HEX[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1) end

-- Kolor (np. colors.red) -> znak dla term.blit ("e").
function ui.hex(color) return HEX[color] or "0" end

-- Kolor motywu jako znak dla term.blit, np. ui.th("bg").
function ui.th(token) return HEX[ui.theme[token]] or "0" end

-- ---------------------------------------------------------------------
-- Tekst
-- ---------------------------------------------------------------------
-- Napis UTF-8 -> ASCII bez polskich znakow (czcionka CC ich nie ma).
local ASCII = {
    ["\196\133"] = "a", ["\196\135"] = "c", ["\196\153"] = "e", ["\197\130"] = "l", ["\197\132"] = "n",
    ["\195\179"] = "o", ["\197\155"] = "s", ["\197\186"] = "z", ["\197\188"] = "z",
    ["\196\132"] = "A", ["\196\134"] = "C", ["\196\152"] = "E", ["\197\129"] = "L", ["\197\131"] = "N",
    ["\195\147"] = "O", ["\197\154"] = "S", ["\197\185"] = "Z", ["\197\187"] = "Z",
}
function ui.ascii(s)
    return (tostring(s):gsub("[\195-\197][\128-\191]", ASCII))
end

function ui.trunc(s, w)
    s = tostring(s)
    if w <= 0 then return "" end
    if #s <= w then return s end
    if w <= 2 then return s:sub(1, w) end
    return s:sub(1, w - 2) .. ".."
end

function ui.pad(s, w, align)
    s = ui.trunc(s, w)
    local gap = w - #s
    if align == "right" then return string.rep(" ", gap) .. s end
    if align == "center" then
        local l = math.floor(gap / 2)
        return string.rep(" ", l) .. s .. string.rep(" ", gap - l)
    end
    return s .. string.rep(" ", gap)
end

function ui.wrap(text, w)
    local lines = {}
    for para in (tostring(text) .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in para:gmatch("%S+") do
            while #word > w do -- bardzo dlugie slowo: tniemy na kawalki
                if line ~= "" then lines[#lines + 1] = line; line = "" end
                lines[#lines + 1] = word:sub(1, w)
                word = word:sub(w + 1)
            end
            if line == "" then
                line = word
            elseif #line + 1 + #word <= w then
                line = line .. " " .. word
            else
                lines[#lines + 1] = line
                line = word
            end
        end
        lines[#lines + 1] = line
    end
    return lines
end

-- Rozmiar w bajtach, jednostki dziesietne (1 KB = 1000 B): "512 B", "2.8 MB".
function ui.formatSize(n)
    n = tonumber(n) or 0
    if n < 1000 then return math.floor(n) .. " B" end
    local units = { "KB", "MB", "GB", "TB" }
    local u = 0
    repeat
        n = n / 1000
        u = u + 1
    until n < 999.95 or u == #units
    return ("%.1f %s"):format(n, units[u])
end

-- Miejsce na dysku dla sciezki: "zajete 2.8 MB z 1.0 MB" (dysk komputera)
-- albo "wolne 1.2 MB" (inne dyski). Patrz kernel.disk.
function ui.formatSpace(path)
    local k = iskra and iskra.kernel
    local d = fs.getDrive(path) == "hdd" and k and k.disk and k.disk() or nil
    if d and d.used then
        return "zajete " .. ui.formatSize(d.used) .. (d.limit and ("/" .. ui.formatSize(d.limit)) or "")
    end
    return "wolne " .. ui.formatSize(fs.getFreeSpace(path))
end

function ui.formatTime(sec)
    sec = math.floor(sec)
    return ("%d:%02d:%02d"):format(math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
end

-- Czas trwania "mm:ss" (od godziny "h:mm:ss").
function ui.formatClock(sec)
    sec = math.floor(sec or 0)
    if sec >= 3600 then return ui.formatTime(sec) end
    return ("%02d:%02d"):format(math.floor(sec / 60), sec % 60)
end

-- Obciazenie CPU w procentach: "0.0", "3.4", "27".
function ui.formatLoad(pct)
    pct = pct or 0
    if pct < 10 then return ("%.1f"):format(pct) end
    return tostring(math.floor(pct + 0.5))
end

-- Czas obslugi zdarzenia: "0.12 ms", "3.4 ms", "18 ms" (compact: "0.12ms",
-- powyzej 10 s - "12s"); "-" - brak danych.
function ui.formatLatency(ms, compact)
    if not ms then return "-" end
    local u = compact and "ms" or " ms"
    if ms < 0.01 then return (compact and "<.01" or "<0.01") .. u end
    if ms < 1 then return ("%.2f"):format(ms) .. u end
    if ms < 10 then return ("%.1f"):format(ms) .. u end
    if compact and ms >= 10000 then return math.floor(ms / 1000) .. "s" end
    return math.floor(ms + 0.5) .. u
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
function ui.fill(x, y, w, h, bg)
    if w <= 0 or h <= 0 then return end
    local line = string.rep(" ", w)
    term.setBackgroundColor(bg)
    for i = 0, h - 1 do
        term.setCursorPos(x, y + i)
        term.write(line)
    end
end

function ui.write(x, y, s, fg, bg)
    term.setCursorPos(x, y)
    if fg then term.setTextColor(fg) end
    if bg then term.setBackgroundColor(bg) end
    term.write(s)
end

function ui.center(y, s, fg, bg, x, w)
    local tw = term.getSize()
    x, w = x or 1, w or tw
    s = ui.trunc(s, w)
    ui.write(x + math.floor((w - #s) / 2), y, s, fg, bg)
end

-- ---------------------------------------------------------------------
-- Strefy klikniec
-- ---------------------------------------------------------------------
local Hitbox = {}
Hitbox.__index = Hitbox

function ui.hitbox() return setmetatable({ zones = {} }, Hitbox) end

function Hitbox:clear() self.zones = {} end

function Hitbox:add(id, x, y, w, h, data)
    self.zones[#self.zones + 1] = { id = id, x = x, y = y, w = w, h = h or 1, data = data }
end

-- Zwraca id i dane strefy pod punktem (pozniej dodane strefy sa "na wierzchu").
function Hitbox:test(x, y)
    for i = #self.zones, 1, -1 do
        local z = self.zones[i]
        if x >= z.x and x < z.x + z.w and y >= z.y and y < z.y + z.h then
            return z.id, z.data
        end
    end
end

local STYLES = {
    normal = { "button", "buttonText" },
    primary = { "primary", "primaryText" },
    danger = { "danger", "dangerText" },
    flat = { "panel", "panelText" },
}

-- Rysuje przycisk " etykieta " i rejestruje go w hitboxie. Zwraca szerokosc.
function ui.button(hb, id, x, y, label, style, disabled)
    local st = STYLES[style or "normal"] or STYLES.normal
    local text = " " .. label .. " "
    local fg = disabled and ui.theme.mutedText or ui.theme[st[2]]
    ui.write(x, y, text, fg, ui.theme[st[1]])
    if hb and not disabled then hb:add(id, x, y, #text, 1) end
    return #text
end

-- Pole wyboru "[x] etykieta". Zwraca szerokosc.
function ui.checkbox(hb, id, x, y, label, checked, disabled, bg)
    local th = ui.theme
    bg = bg or th.bg
    ui.write(x, y, "[", disabled and th.mutedText or th.fg, bg)
    ui.write(x + 1, y, checked and "x" or " ", disabled and th.mutedText or th.accent, bg)
    ui.write(x + 2, y, "] " .. label, disabled and th.mutedText or th.fg, bg)
    if hb and not disabled then hb:add(id, x, y, #label + 4, 1) end
    return #label + 4
end

-- Przelacznik opcji "(o) etykieta" (jedna z kilku). Zwraca szerokosc.
function ui.radio(hb, id, x, y, label, checked, bg)
    local th = ui.theme
    bg = bg or th.bg
    ui.write(x, y, "(", th.fg, bg)
    ui.write(x + 1, y, checked and "" or " ", th.accent, bg)
    ui.write(x + 2, y, ") " .. label, th.fg, bg)
    if hb then hb:add(id, x, y, #label + 4, 1) end
    return #label + 4
end

-- ---------------------------------------------------------------------
-- Lista z przewijaniem
-- ---------------------------------------------------------------------
local List = {}
List.__index = List

--[[ opts: x, y, w, h - polozenie; render(item, index, selected, width)
     zwraca: tekst, kolor tekstu, kolor tla (tekst przycinany/dopelniany),
     albo trzy napisy w formacie term.blit (tekst, kolory, tla). ]]
function ui.list(opts)
    local l = setmetatable({
        x = opts.x or 1, y = opts.y or 1, w = opts.w or 10, h = opts.h or 5,
        items = opts.items or {}, sel = 1, scroll = 0, render = opts.render,
    }, List)
    return l
end

function List:setItems(items, keepSel)
    self.items = items
    if not keepSel then self.sel, self.scroll = 1, 0 end
    self:clamp()
end

function List:clamp()
    local n = #self.items
    if self.sel > n then self.sel = n end
    if self.sel < 1 then self.sel = n > 0 and 1 or 0 end
    local maxScroll = math.max(0, n - self.h)
    if self.scroll > maxScroll then self.scroll = maxScroll end
    if self.scroll < 0 then self.scroll = 0 end
end

function List:ensureVisible()
    if self.sel < 1 then return end
    if self.sel <= self.scroll then self.scroll = self.sel - 1 end
    if self.sel > self.scroll + self.h then self.scroll = self.sel - self.h end
    self:clamp()
end

function List:draw()
    for row = 1, self.h do
        local i = self.scroll + row
        local item = self.items[i]
        local text, fg, bg = "", ui.theme.fg, ui.theme.bg
        if item then
            text, fg, bg = self.render(item, i, i == self.sel, self.w)
            if i == self.sel and type(fg) ~= "string" then
                fg, bg = fg or ui.theme.selectText, bg or ui.theme.select
            end
        end
        if type(fg) == "string" then
            -- gotowy wiersz w formacie blit
            local n = self.w
            text = (text .. string.rep(" ", n)):sub(1, n)
            fg = (fg .. string.rep(fg:sub(-1) ~= "" and fg:sub(-1) or "f", n)):sub(1, n)
            bg = (bg .. string.rep(bg:sub(-1) ~= "" and bg:sub(-1) or "0", n)):sub(1, n)
            term.setCursorPos(self.x, self.y + row - 1)
            term.blit(text, fg, bg)
        else
            ui.write(self.x, self.y + row - 1, ui.pad(text, self.w), fg or ui.theme.fg, bg or ui.theme.bg)
        end
    end
    -- pasek przewijania
    local n = #self.items
    if n > self.h then
        local barH = math.max(1, math.floor(self.h * self.h / n))
        local barY = math.floor((self.h - barH) * self.scroll / (n - self.h) + 0.5)
        for row = 0, self.h - 1 do
            local on = row >= barY and row < barY + barH
            ui.write(self.x + self.w - 1, self.y + row, " ", nil, on and ui.theme.scrollThumb or ui.theme.scroll)
        end
    end
end

-- Klikniecie: zwraca indeks kliknietego elementu (i zaznacza go) albo nil.
function List:click(x, y)
    if x < self.x or x >= self.x + self.w or y < self.y or y >= self.y + self.h then return nil end
    local i = self.scroll + (y - self.y) + 1
    if self.items[i] then
        self.sel = i
        return i
    end
end

function List:scrollBy(n)
    self.scroll = self.scroll + n
    self:clamp()
end

-- Obsluga klawiszy nawigacji. Zwraca true, jesli klawisz zostal uzyty.
function List:key(k)
    local n = #self.items
    if n == 0 then return false end
    if k == keys.up then self.sel = math.max(1, self.sel - 1)
    elseif k == keys.down then self.sel = math.min(n, self.sel + 1)
    elseif k == keys.pageUp then self.sel = math.max(1, self.sel - self.h)
    elseif k == keys.pageDown then self.sel = math.min(n, self.sel + self.h)
    elseif k == keys.home then self.sel = 1
    elseif k == keys["end"] then self.sel = n
    else return false end
    self:ensureVisible()
    return true
end

-- ---------------------------------------------------------------------
-- Okna dialogowe
-- ---------------------------------------------------------------------

--[[ Pole tekstowe: read() uruchomione w korutynie, w malym okienku.
     Dzieki temu program moze rownoczesnie obslugiwac np. klikniecia w
     przyciski. Uzycie:
       local f = ui.textField(x, y, w, "domyslny tekst")
       -- w petli zdarzen: f.feed(table.unpack(ev, 1, ev.n))
       -- po Enterze: f.done == true, f.result == wpisany tekst
     mask - znak zaslaniajacy wpisywany tekst (np. "*" dla hasel) ]]
function ui.textField(x, y, w, default, bg, fg, mask)
    local field = window.create(term.current(), x, y, w, 1)
    field.setBackgroundColor(bg or ui.theme.field)
    field.setTextColor(fg or ui.theme.fieldText)
    field.clear()
    local r = { done = false, window = field, x = x, y = y, w = w }
    r.co = coroutine.create(function() return read(mask, nil, nil, default) end)
    local function resume(...)
        local old = term.redirect(field)
        local ok, res = coroutine.resume(r.co, ...)
        term.redirect(old)
        return ok, res
    end
    function r.feed(...)
        if r.done then return end
        local ev = ...
        if ev == "mouse_click" or ev == "mouse_drag" or ev == "mouse_up" or ev == "mouse_scroll" then
            -- wspolrzedne wzgledem pola; klikniecia poza polem ignorujemy
            local _, btn, mx, my = ...
            if my ~= y or mx < x or mx >= x + w then return end
            ev = table.pack(ev, btn, mx - x + 1, 1)
        else
            ev = table.pack(...)
        end
        if r.filter == nil or ev[1] == r.filter or ev[1] == "terminate" then
            local ok, res = resume(table.unpack(ev, 1, ev.n))
            if not ok then error(res, 0) end
            if coroutine.status(r.co) == "dead" then
                r.done, r.result = true, res
            else
                r.filter = res
            end
        end
    end
    -- konczy edycje i zwraca tekst (jak po nacisnieciu Enter)
    function r.submit()
        if not r.done then r.feed("key", keys.enter, false) end
        return r.result
    end
    function r.blur() field.setCursorBlink(false) end
    -- przywraca kursor w polu (np. po narysowaniu czegos obok)
    function r.focus()
        if r.done then return end
        field.redraw()
        field.restoreCursor()
    end
    -- czy klikniecie (x, y) trafilo w pole
    function r.hit(mx, my) return my == y and mx >= x and mx < x + w end
    r.feed()
    return r
end

--[[ Formularz: kilka pol tekstowych jedno pod drugim, z etykietami.
     spec: x, y, w (szerokosc razem z etykieta), labelW, gap (odstep
     wierszy, domyslnie 1), bg (tlo etykiet) oraz fields - lista
     { id, label, default, mask }.
     W petli zdarzen: local r = form:event(table.unpack(ev, 1, ev.n));
     r == "submit" po Enterze w ostatnim polu. Wartosci: form:values(). ]]
local Form = {}
Form.__index = Form

function ui.form(spec)
    local f = setmetatable({
        x = spec.x or 1, y = spec.y or 1, w = spec.w or 30, labelW = spec.labelW or 10,
        gap = spec.gap or 1, bg = spec.bg, fields = {}, cur = nil,
    }, Form)
    for i, d in ipairs(spec.fields) do
        f.fields[i] = { id = d.id, label = d.label or "", mask = d.mask, value = d.default or "" }
    end
    f:layout()
    return f
end

-- Przelicza polozenie pol (np. po zmianie rozmiaru okna).
function Form:layout(x, y, w)
    self.x, self.y, self.w = x or self.x, y or self.y, w or self.w
    for i, fl in ipairs(self.fields) do
        fl.y = self.y + (i - 1) * self.gap
        fl.fx = self.x + self.labelW
        fl.fw = math.max(3, self.w - self.labelW)
    end
end

-- Zapamietuje tekst aktywnego pola i konczy jego edycje.
function Form:commit()
    local fl = self.cur and self.fields[self.cur]
    if fl and fl.tf then
        fl.value = fl.tf.done and fl.tf.result or fl.tf.submit() or ""
        fl.tf.blur()
        fl.tf = nil
    end
end

local function fieldText(fl)
    local v = fl.value or ""
    if fl.mask then v = string.rep(fl.mask, #v) end
    return ui.trunc(v, fl.fw - 2)
end

function Form:drawField(fl)
    local th = ui.theme
    ui.write(self.x, fl.y, ui.pad(fl.label, self.labelW), th.fg, self.bg or th.bg)
    ui.fill(fl.fx, fl.y, fl.fw, 1, th.field)
    if fl.tf then
        fl.tf.window.reposition(fl.fx + 1, fl.y)
        fl.tf.window.redraw()
    else
        ui.write(fl.fx + 1, fl.y, fieldText(fl), th.fieldText, th.field)
    end
end

-- Uaktywnia pole o numerze i (albo id).
function Form:focus(i)
    if type(i) == "string" then
        for n, fl in ipairs(self.fields) do if fl.id == i then i = n end end
    end
    local fl = self.fields[i]
    if not fl then return end
    if self.cur ~= i then self:commit() end
    self.cur = i
    if not fl.tf then
        ui.fill(fl.fx, fl.y, fl.fw, 1, ui.theme.field)
        fl.tf = ui.textField(fl.fx + 1, fl.y, fl.fw - 2, fl.value, nil, nil, fl.mask)
    else
        fl.tf.focus()
    end
end

function Form:draw()
    for _, fl in ipairs(self.fields) do self:drawField(fl) end
    if not self.cur then self.cur = 1 end
    self:focus(self.cur)
end

function Form:set(id, value)
    for n, fl in ipairs(self.fields) do
        if fl.id == id then
            if fl.tf then
                fl.tf.blur()
                fl.tf = nil
            end
            fl.value = value or ""
            if self.cur == n then self:focus(n) end
        end
    end
end

function Form:values()
    local cur = self.cur
    self:commit()
    local out = {}
    for _, fl in ipairs(self.fields) do out[fl.id] = fl.value end
    self.cur = cur
    return out
end

-- Wylacza kursor (np. gdy program pokazuje dialog).
function Form:blur()
    self:commit()
end

local function nextField(self)
    if self.cur < #self.fields then
        self:focus(self.cur + 1)
        return nil
    end
    return "submit"
end

function Form:event(...)
    local ev = ...
    if ev == "mouse_click" then
        local _, _, mx, my = ...
        for n, fl in ipairs(self.fields) do
            if my == fl.y and mx >= self.x and mx < fl.fx + fl.fw then
                self:focus(n)
                local tf = fl.tf
                if tf and tf.hit(mx, my) then tf.feed(...) end
                return "focus"
            end
        end
        return nil
    end
    if not self.cur then return nil end
    local fl = self.fields[self.cur]
    if ev == "key" then
        local k = select(2, ...)
        if k == keys.tab or k == keys.down then
            if k == keys.down and self.cur == #self.fields then return nil end
            self:focus(self.cur % #self.fields + 1)
            return "focus"
        elseif k == keys.up then
            if self.cur > 1 then self:focus(self.cur - 1) end
            return "focus"
        end
    end
    if ev == "key" or ev == "char" or ev == "paste" or ev == "key_up" then
        if not fl.tf then self:focus(self.cur) end
        fl.tf.feed(...)
        if fl.tf.done then
            fl.value = fl.tf.result or ""
            fl.tf = nil
            return nextField(self)
        end
    end
    return nil
end

--[[ Wspolny dialog. spec: title, text, buttons (lista etykiet),
     embedded (true -> dialog wypelnia cale okno, bez wlasnej ramki i tytulu:
     dla okien, ktore sa tylko dialogiem - tytul i ramke ma juz okno),
     input (true -> pole tekstowe), default (tekst poczatkowy),
     mask (np. "*" - pole na haslo),
     enter (indeks przycisku dla Enter), keys ({[kod klawisza] = indeks}).
     Zwraca indeks przycisku (albo nil) i wpisany tekst. ]]
function ui.dialog(spec)
    local th = ui.theme
    local tw, tht = term.getSize()
    -- napisy z polskimi literami (wspolne z wersja pikselowa) - bez ogonkow
    local buttons = {}
    for i, b in ipairs(spec.buttons or { "OK" }) do buttons[i] = ui.ascii(b) end
    spec = setmetatable({
        title = spec.title and ui.ascii(spec.title), text = spec.text and ui.ascii(spec.text),
    }, { __index = spec })
    local btnW = 0
    for _, b in ipairs(buttons) do btnW = btnW + #b + 3 end
    local w = math.min(tw - 2, math.max(26, btnW + 5, #(spec.title or "") + 6))
    local lines = ui.wrap(spec.text or "", w - 4)
    local maxLines = tht - (spec.input and 9 or 6)
    while #lines > math.max(1, maxLines) do table.remove(lines) end
    -- +1: pusty wiersz miedzy przyciskami a dolna ramka
    local h = #lines + 5 + (spec.input and 3 or 0)
    local x = math.max(1, math.floor((tw - w) / 2) + 1)
    local y = math.max(1, math.floor((tht - h) / 2) + 1)
    local embedded = spec.embedded
    if embedded then
        -- cale okno: tekst od gory, przyciski w przedostatnim wierszu
        x, y, w, h = 1, 0, tw, tht + 2
        lines = ui.wrap(spec.text or "", w - 4)
        while #lines > math.max(1, tht - (spec.input and 6 or 3)) do table.remove(lines) end
    end
    local hb = ui.hitbox()
    local reader

    local function draw()
        hb:clear()
        if embedded then
            ui.fill(1, 1, tw, tht, th.bg)
        else
            ui.fill(x, y, w, h, th.bg)
            -- cienka ramka (pol znaku) w kolorze paska tytulu, wypukla: lezy
            -- na zewnetrznej polowie komorek brzegu, wewnetrzna polowa ma kolor
            -- dialogu (wnetrze jest o pol znaku wieksze z bokow i od dolu)
            local bgc, tc = ui.hex(th.bg), ui.hex(th.title)
            for row = y + 1, y + h - 2 do
                term.setCursorPos(x, row)
                term.blit("\149", tc, bgc)        -- lewa polowa: ramka
                term.setCursorPos(x + w - 1, row)
                term.blit("\149", bgc, tc)        -- prawa polowa: ramka
            end
            -- dolny brzeg: dolny rzad pikseli (rogi: L i odwrocone L)
            term.setCursorPos(x, y + h - 1)
            term.blit("\138" .. string.rep("\143", w - 2) .. "\133", string.rep(bgc, w), string.rep(tc, w))
            ui.fill(x, y, w, 1, th.title)
            ui.write(x + 1, y, ui.trunc(spec.title or "", w - 2), th.titleText, th.title)
        end
        for i, l in ipairs(lines) do
            ui.write(x + 2, y + 1 + i, l, th.fg, th.bg)
        end
        local by = y + h - 3
        local bx = x + w - 1
        for i = #buttons, 1, -1 do
            local label = buttons[i]
            bx = bx - (#label + 2) - 1
            ui.button(hb, i, bx, by, label, i == (spec.enter or 1) and "primary" or "normal")
        end
    end

    draw()
    if spec.input then
        local fy = y + #lines + 3
        ui.fill(x + 2, fy, w - 4, 1, th.field)
        reader = ui.textField(x + 3, fy, w - 6, spec.default, nil, nil, spec.mask)
    end

    while true do
        local ev = table.pack(os.pullEvent())
        local name = ev[1]
        if name == "mouse_click" then
            local id = hb:test(ev[3], ev[4])
            if id then
                local value
                if reader and id == (spec.enter or 1) then
                    value = reader.submit() -- "OK" myszka: konczymy jak Enterem
                end
                if reader then reader.blur() end
                term.setCursorBlink(false)
                return id, value
            end
            if reader then reader.feed(table.unpack(ev, 1, ev.n)) end
        elseif name == "key" and not reader then
            if ev[2] == keys.enter or ev[2] == keys.numPadEnter then
                return spec.enter or 1
            elseif spec.keys and spec.keys[ev[2]] then
                return spec.keys[ev[2]]
            end
        elseif reader and (name == "key" or name == "char" or name == "paste" or name == "key_up") then
            reader.feed(table.unpack(ev, 1, ev.n))
            if reader.done then
                term.setCursorBlink(false)
                return spec.enter or 1, reader.result
            end
        end
    end
end

-- opts (opcjonalnie): { embedded = true } - dialog na cale okno (bez
-- wlasnej ramki), dla okien, ktore sa tylko tym dialogiem.
local function withOpts(spec, opts)
    if type(opts) == "table" then
        for k, v in pairs(opts) do spec[k] = v end
    end
    return spec
end

function ui.alert(title, text, opts)
    ui.dialog(withOpts({ title = title, text = text, buttons = { "OK" } }, opts))
end

function ui.confirm(title, text, yes, no, opts)
    local r = ui.dialog(withOpts({
        title = title, text = text, buttons = { yes or "Tak", no or "Nie" },
        keys = { [keys.t] = 1, [keys.y] = 1, [keys.n] = 2, [keys.backspace] = 2 },
    }, opts))
    return r == 1
end

-- Zwraca wpisany tekst albo nil (anulowano).
function ui.prompt(title, text, default, opts)
    local r, value = ui.dialog(withOpts({
        title = title, text = text, buttons = { "OK", "Anuluj" }, input = true, default = default,
    }, opts))
    if r == 1 then
        return value
    end
    return nil
end

-- Jak prompt, ale wpisywany tekst jest zasloniety gwiazdkami.
function ui.password(title, text, opts)
    local r, value = ui.dialog(withOpts({
        title = title, text = text, buttons = { "OK", "Anuluj" }, input = true, mask = "*",
    }, opts))
    if r == 1 then
        return value
    end
    return nil
end

--[[ Menu podreczne w punkcie (x, y). items: lista etykiet albo tabel
     { label = "...", disabled = true }; "-" to separator.
     Zwraca indeks wybranej pozycji albo nil. ]]
function ui.menu(x, y, items)
    local th = ui.theme
    local tw, tht = term.getSize()
    local src = items
    items = {}
    for i, it in ipairs(src) do
        if type(it) == "table" then
            items[i] = setmetatable({ label = it.label and ui.ascii(it.label) }, { __index = it })
        else
            items[i] = ui.ascii(it)
        end
    end
    local w = 4
    for _, it in ipairs(items) do
        local label = type(it) == "table" and it.label or it
        if label ~= "-" then w = math.max(w, #label + 2) end
    end
    local h = #items
    if x + w - 1 > tw then x = math.max(1, tw - w + 1) end
    if y + h - 1 > tht then y = math.max(1, tht - h + 1) end
    local sel = nil

    local function draw()
        for i, it in ipairs(items) do
            local label = type(it) == "table" and it.label or it
            local disabled = type(it) == "table" and it.disabled
            if label == "-" then
                ui.write(x, y + i - 1, string.rep("\140", w), th.menuSep, th.menu)
            else
                local bg = (i == sel) and th.menuSel or th.menu
                local fg = disabled and th.menuDisabled or th.menuText
                ui.write(x, y + i - 1, ui.pad(" " .. label, w), fg, bg)
            end
        end
    end
    local function selectable(i)
        local it = items[i]
        if it == nil then return false end
        local label = type(it) == "table" and it.label or it
        return label ~= "-" and not (type(it) == "table" and it.disabled)
    end

    draw()
    while true do
        local ev = table.pack(os.pullEvent())
        if ev[1] == "mouse_click" then
            local mx, my = ev[3], ev[4]
            if mx >= x and mx < x + w and my >= y and my < y + h then
                local i = my - y + 1
                if selectable(i) then return i end
            else
                return nil
            end
        elseif ev[1] == "key" then
            local k = ev[2]
            if k == keys.up or k == keys.down then
                local step = k == keys.up and -1 or 1
                local i = sel or (step == 1 and 0 or #items + 1)
                repeat i = i + step until selectable(i) or i < 1 or i > #items
                if selectable(i) then sel = i end
                draw()
            elseif (k == keys.enter or k == keys.numPadEnter) and sel then
                return sel
            elseif k == keys.backspace or k == keys.tab then
                return nil
            end
        elseif ev[1] == "term_resize" or (ev[1] == "iskra_focus" and not ev[2]) then
            return nil -- zmiana rozmiaru okna albo klikniecie poza oknem
        end
    end
end

return ui
