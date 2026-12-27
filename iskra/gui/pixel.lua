--[[
  Iskra OS - tryb graficzny CraftOS-PC (term.setGraphicsMode)

  CraftOS-PC pozwala przelaczyc ekran w tryb pikselowy: 1 = 16 kolorow,
  2 = 256 kolorow (paleta 0-255). W trybie graficznym ekran pokazuje
  WYLACZNIE piksele - tekst znika. Dlatego:

    * kazde okno dostaje wlasne, wirtualne plotno (Canvas) z pelnym API
      CraftOS-PC: setGraphicsMode, setPixel, drawPixels, getPixels,
      setPaletteColor (0-255), setFrozen, getSize(true)...
    * gdy na ekranie jest choc jedno okno w trybie graficznym, pulpit
      przelacza prawdziwy ekran w tryb 2 i sam rysuje tekst jako piksele
      (czcionka CC z lib/font.lua), a w miejsca okien graficznych wkleja
      ich plotna (Renderer),
    * funkcje graficzne prawdziwego terminala sa podmieniane (install), tak
      aby kazdy proces trafial do plotna swojego okna - rowniez przez
      podokna tworzone przez program (window.create).

  Wspolrzedne pikseli liczone sa od 0, jak w CraftOS-PC.
]]

local pixel = {}

local FW, FH = 6, 9 -- rozmiar znaku w pikselach

-- Domyslna paleta CC (indeksy 0-15 = kolory blit "0".."f").
local DEFAULT_PALETTE = {
    [0] = 0xF0F0F0, 0xF2B233, 0xE57FD8, 0x99B2F2, 0xDEDE6C, 0x7FCC19, 0xF2B2CC, 0x4C4C4C,
    0x999999, 0x4C99B2, 0xB266E5, 0x3366CC, 0x7F664C, 0x57A64E, 0xCC4C4C, 0x111111,
}
pixel.DEFAULT_PALETTE = DEFAULT_PALETTE

local function unpackRGB(v)
    return math.floor(v / 65536) % 256 / 255, math.floor(v / 256) % 256 / 255, v % 256 / 255
end
pixel.unpackRGB = unpackRGB

-- log2 dla kolorow colors.* (jak log2i w CraftOS-PC): 2^n -> n, inne -> najwyzszy bit
local function log2i(n)
    if type(n) ~= "number" or n < 1 then return -1 end
    local i = 0
    n = math.floor(n)
    while n > 1 do
        n = math.floor(n / 2)
        i = i + 1
    end
    return i
end

local function checkInt(n, value, name)
    if type(value) ~= "number" then
        error(("bad argument #%d (expected number, got %s)"):format(n, type(value)), 3)
    end
    return math.floor(value)
end

-- ---------------------------------------------------------------------
-- Plotno okna
-- ---------------------------------------------------------------------
local Canvas = {}
Canvas.__index = Canvas

local BLACK = string.char(15)

--[[ cw, ch - rozmiar okna w znakach; padX, padB - dodatkowe piksele
     plotna z bokow (z kazdej strony) i od dolu: okno bez maksymalizacji
     rysuje tez w wewnetrznej polowie komorek swojej ramki (pulpit wkleja
     tam te piksele), wiec plotno jest o pol komorki wieksze. ]]
function pixel.canvas(cw, ch, padX, padB)
    padX, padB = padX or 0, padB or 0
    local c = setmetatable({ mode = 0, w = cw * FW + 2 * padX, h = ch * FH + padB, padX = padX, padB = padB,
        rows = {}, palette = {}, version = 0, palVersion = 0, frozen = false, stamp = 0, rowStamp = {} }, Canvas)
    local line = string.rep(BLACK, c.w)
    for y = 1, c.h do c.rows[y] = line end
    return c
end

-- Zwraca true, gdy rozmiar plotna sie zmienil.
function Canvas:resize(cw, ch, padX, padB)
    padX, padB = padX or self.padX or 0, padB or self.padB or 0
    local w, h = cw * FW + 2 * padX, ch * FH + padB
    self.padX, self.padB = padX, padB
    if w == self.w and h == self.h then return false end
    local rows = {}
    for y = 1, h do
        local old = self.rows[y] or ""
        if #old >= w then
            rows[y] = old:sub(1, w)
        else
            rows[y] = old .. string.rep(BLACK, w - #old)
        end
    end
    self.rows, self.w, self.h = rows, w, h
    self.version = self.version + 1
    self.stamp = self.stamp + 1
    for y = 1, h do self.rowStamp[y] = self.stamp end
    return true
end

-- Znacznik zmian wierszy y1..y2 (od 1) - kompozytor przerysowuje tylko
-- te wiersze ekranu, ktorych piksele naprawde sie zmienily.
function Canvas:changed(y1, y2)
    if self.frozen then return "F" .. self.version end
    local m = 0
    local rs = self.rowStamp
    for y = y1, y2 do
        local v = rs[y]
        if v and v > m then m = v end
    end
    return m
end

-- Wiersze do wyswietlenia (po setFrozen(true) - zamrozona kopia).
function Canvas:view() return self.snapshot or self.rows end

function Canvas:graphical() return self.mode > 0 end

local function touch(c)
    if not c.frozen then c.version = c.version + 1 end
end

-- Wstawia napis pikseli (bajty = indeksy kolorow) w wiersz y od kolumny x (0-based).
local function splice(c, y, x, s)
    local row = c.rows[y + 1]
    c.rows[y + 1] = row:sub(1, x) .. s .. row:sub(x + #s + 1)
    c.stamp = c.stamp + 1
    c.rowStamp[y + 1] = c.stamp
end

--[[ Zwraca tabele funkcji terminala dla programu w oknie. buf to bufor
     tekstowy okna (window) - w trybie tekstowym czesc wywolan trafia do niego. ]]
function Canvas:api(buf)
    local c = self
    local t = {}

    function t.setGraphicsMode(m)
        if type(m) ~= "boolean" and type(m) ~= "number" then
            error("bad argument #1 (expected boolean or number, got " .. type(m) .. ")", 2)
        end
        if type(m) == "number" and (m < 0 or m > 2) then
            error(("bad argument #1 (invalid mode %d)"):format(m), 2)
        end
        local mode = type(m) == "boolean" and (m and 1 or 0) or math.floor(m)
        if mode ~= c.mode then
            c.mode = mode
            c.version = c.version + 1
            c.palVersion = c.palVersion + 1
        end
    end

    function t.getGraphicsMode()
        if c.mode == 0 then return false end
        return c.mode
    end

    function t.setPixel(x, y, color)
        x, y = checkInt(1, x), checkInt(2, y)
        color = checkInt(3, color)
        local idx = c.mode == 2 and color or log2i(color)
        if x < 0 or y < 0 or x >= c.w or y >= c.h then return end
        if idx < 0 or idx > (c.mode == 2 and 255 or 15) then
            error(("bad argument #3 (invalid color %d)"):format(idx), 2)
        end
        splice(c, y, x, string.char(idx))
        touch(c)
    end

    function t.getPixel(x, y)
        x, y = checkInt(1, x), checkInt(2, y)
        if x < 0 or y < 0 or x >= c.w or y >= c.h then return nil end
        local idx = c.rows[y + 1]:byte(x + 1)
        if c.mode == 1 then return 2 ^ idx end
        if c.mode == 2 then return idx end
    end

    function t.drawPixels(x, y, data, w, h)
        x, y = checkInt(1, x), checkInt(2, y)
        if x >= c.w or y >= c.h then return end
        if type(data) == "number" then -- wypelnienie jednym kolorem
            w, h = checkInt(4, w), checkInt(5, h)
            if w < 0 then error("bad argument #4 (width cannot be negative)", 2) end
            if h < 0 then error("bad argument #5 (height cannot be negative)", 2) end
            local color = math.floor(data)
            if color < 0 then return end
            local idx = c.mode == 2 and color or log2i(color)
            if idx < 0 or idx > (c.mode == 2 and 255 or 15) then
                error("bad argument #3 (color index out of bounds)", 2)
            end
            local x1, x2 = math.max(x, 0), math.min(x + w, c.w)
            if x2 <= x1 then return end
            local s = string.rep(string.char(idx), x2 - x1)
            for yy = math.max(y, 0), math.min(y + h, c.h) - 1 do splice(c, yy, x1, s) end
            touch(c)
            return
        end
        if type(data) ~= "table" then
            error("bad argument #3 (expected table or number, got " .. type(data) .. ")", 2)
        end
        local undefinedWidth = w == nil
        w = w and checkInt(4, w) or 0
        h = h and checkInt(5, h) or #data
        if w < 0 then error("bad argument #4 (width cannot be negative)", 2) end
        if h < 0 then error("bad argument #5 (height cannot be negative)", 2) end
        for hh = math.max(-y, 0), math.min(h, c.h - y) - 1 do
            local row = data[hh + 1]
            if type(row) == "string" then
                local offset = x < 0 and -x or 0
                local len = math.min(#row, c.w - x)
                if not undefinedWidth and w < len then len = w end
                if offset < len then splice(c, y + hh, x + offset, row:sub(offset + 1, len)) end
            elseif type(row) == "table" then
                local cw = undefinedWidth and math.min(#row, math.max(c.w - x, 0)) or math.min(w, c.w - x)
                local first = math.max(-x, 0)
                if cw > first then
                    local cur = c.rows[y + hh + 1]
                    local bytes = { cur:byte(x + first + 1, x + cw) }
                    for ww = first, cw - 1 do
                        local v = row[ww + 1]
                        if type(v) == "number" and v >= 0 then
                            local idx = c.mode == 2 and math.floor(v) or log2i(v)
                            if idx >= 0 and idx <= 255 then bytes[ww - first + 1] = idx end
                        end
                    end
                    splice(c, y + hh, x + first, string.char(table.unpack(bytes)))
                end
            end
        end
        touch(c)
    end

    function t.getPixels(x, y, w, h, asString)
        x, y = checkInt(1, x), checkInt(2, y)
        w, h = checkInt(3, w), checkInt(4, h)
        if w < 0 then error("bad argument #3 (width cannot be negative)", 2) end
        if h < 0 then error("bad argument #4 (height cannot be negative)", 2) end
        if asString ~= nil and type(asString) ~= "boolean" then
            error("bad argument #5 (expected boolean, got " .. type(asString) .. ")", 2)
        end
        local out = {}
        local x1, x2 = math.max(x, 0), math.min(x + w, c.w) -- zakres w plotnie
        for hh = 0, h - 1 do
            local yy = y + hh
            if asString then
                if yy < 0 or yy >= c.h or x2 <= x1 then
                    out[hh + 1] = string.rep(BLACK, w)
                else
                    out[hh + 1] = string.rep(BLACK, x1 - x) .. c.rows[yy + 1]:sub(x1 + 1, x2)
                        .. string.rep(BLACK, x + w - x2)
                end
            else
                local row = {}
                for ww = 0, w - 1 do
                    local xx = x + ww
                    if yy < 0 or yy >= c.h or xx < 0 or xx >= c.w then
                        row[ww + 1] = -1
                    else
                        local idx = c.rows[yy + 1]:byte(xx + 1)
                        row[ww + 1] = c.mode == 2 and idx or 2 ^ idx
                    end
                end
                out[hh + 1] = row
            end
        end
        return out
    end

    function t.clear()
        if c.mode > 0 then
            local line = string.rep(BLACK, c.w)
            c.stamp = c.stamp + 1
            for yy = 1, c.h do
                c.rows[yy] = line
                c.rowStamp[yy] = c.stamp
            end
            touch(c)
        else
            buf.clear()
        end
    end

    function t.getSize(m)
        if m == true or (type(m) == "number" and m > 0) then return c.w, c.h end
        if m ~= nil and type(m) ~= "boolean" and type(m) ~= "number" then
            error("bad argument #1 (expected boolean or number, got " .. type(m) .. ")", 2)
        end
        return buf.getSize()
    end

    -- Paleta jak w CraftOS-PC: jedna na wszystkie tryby - kolory 0-15 sa
    -- wspolne dla tekstu i grafiki, 16-255 tylko w trybie 2 (domyslnie
    -- czarne). Kompozytor przenosi zmienione kolory okna na wolne miejsca
    -- prawdziwej palety, wiec reszta pulpitu nie zmienia barw.
    local function paletteIndex(color)
        local idx = c.mode == 2 and checkInt(1, color) or log2i(checkInt(1, color))
        if idx < 0 or idx > (c.mode == 2 and 255 or 15) then
            error(("bad argument #1 (invalid color %d)"):format(math.floor(color)), 3)
        end
        return idx
    end

    function t.setPaletteColor(color, r, g, b)
        local idx = paletteIndex(color)
        if g == nil and b == nil then
            r, g, b = unpackRGB(checkInt(2, r))
        else
            if type(r) ~= "number" then error("bad argument #2 (expected number, got " .. type(r) .. ")", 2) end
            if type(g) ~= "number" then error("bad argument #3 (expected number, got " .. type(g) .. ")", 2) end
            if type(b) ~= "number" then error("bad argument #4 (expected number, got " .. type(b) .. ")", 2) end
        end
        local function clamp01(v) return v < 0 and 0 or (v > 1 and 1 or v) end
        r, g, b = clamp01(r), clamp01(g), clamp01(b)
        local p = c.palette[idx]
        if p and p[1] == r and p[2] == g and p[3] == b then return end
        c.palette[idx] = { r, g, b }
        c.palVersion = c.palVersion + 1
    end
    t.setPaletteColour = t.setPaletteColor

    function t.getPaletteColor(color)
        local idx = paletteIndex(color)
        local p = c.palette[idx]
        if p then return p[1], p[2], p[3] end
        if DEFAULT_PALETTE[idx] then return unpackRGB(DEFAULT_PALETTE[idx]) end
        return 0, 0, 0
    end
    t.getPaletteColour = t.getPaletteColor

    function t.setFrozen(f)
        if type(f) ~= "boolean" then error("bad argument #1 (expected boolean, got " .. type(f) .. ")", 2) end
        if f and not c.frozen then
            local snap = {}
            for i = 1, c.h do snap[i] = c.rows[i] end
            c.snapshot = snap
        elseif not f then
            c.snapshot = nil
        end
        c.frozen = f
        c.version = c.version + 1
    end
    function t.getFrozen() return c.frozen end

    -- Mysz jest wspolna dla calego pulpitu - te wywolania ignorujemy.
    function t.showMouse() end
    function t.relativeMouse() end

    return t
end

-- ---------------------------------------------------------------------
-- Podmiana funkcji graficznych prawdziwego terminala
-- ---------------------------------------------------------------------
local GFX_METHODS = {
    "setGraphicsMode", "getGraphicsMode", "setPixel", "getPixel", "drawPixels", "getPixels",
    "setFrozen", "getFrozen", "showMouse", "relativeMouse",
}

-- Paleta zalezy od trybu: w trybie tekstowym kolor to 2^i, w graficznym -
-- indeks 0-255. Programy bez okna (multishell CraftOS, uslugi) widza
-- ekran w trybie tekstowym, wiec ich kolory przeliczamy na indeksy.
local PALETTE_METHODS = { "setPaletteColor", "setPaletteColour", "getPaletteColor", "getPaletteColour" }

local installed = nil

-- Czy ten terminal to CraftOS-PC z trybem graficznym?
function pixel.supported(native)
    return type(native) == "table" and type(native.setGraphicsMode) == "function"
        and type(native.drawPixels) == "function" and type(native.getGraphicsMode) == "function"
end

-- 2^i -> i (kolor trybu tekstowego), inaczej nil.
local function textColorIndex(color)
    if type(color) ~= "number" then return nil end
    for i = 0, 15 do
        if color == 2 ^ i then return i end
    end
    return nil
end

--[[ Podmienia funkcje graficzne (i palete) w tabeli natywnego terminala.
     canvasApi() zwraca API plotna biezacego procesu (albo nil dla procesow
     bez okna - dla nich terminal udaje tryb tekstowy). Zwraca tabele
     oryginalnych funkcji (tylko pulpit z nich korzysta). ]]
function pixel.install(native, canvasApi)
    if installed then return installed.real end
    local real = {}
    for _, k in ipairs(GFX_METHODS) do real[k] = native[k] end
    for _, k in ipairs(PALETTE_METHODS) do real[k] = native[k] end
    for _, k in ipairs(GFX_METHODS) do
        native[k] = function(...)
            local api = canvasApi()
            if api then return api[k](...) end
            if k == "getGraphicsMode" then return false end
            if k == "getFrozen" then return false end
        end
    end
    -- Bez tego np. multishell CraftOS-PC przy zmianie rozmiaru okna wola
    -- window.redraw -> setPaletteColour(colors.cyan = 512) na ekranie w
    -- trybie 2 -> "invalid color 512" -> koniec powloki i wylaczenie
    -- komputera (a kolory 1-128 trafialyby w zle miejsca palety).
    for _, k in ipairs(PALETTE_METHODS) do
        local realFn = real[k]
        if realFn then
            native[k] = function(color, ...)
                local api = canvasApi()
                if api and api[k] then return api[k](color, ...) end
                if real.getGraphicsMode() then
                    local i = textColorIndex(color)
                    if not i then
                        error(("bad argument #1 (invalid color %s)"):format(tostring(color)), 2)
                    end
                    return realFn(i, ...)
                end
                return realFn(color, ...)
            end
        end
    end
    installed = { native = native, real = real }
    return real
end

function pixel.uninstall()
    if not installed then return end
    for _, k in ipairs(GFX_METHODS) do installed.native[k] = installed.real[k] end
    for _, k in ipairs(PALETTE_METHODS) do
        if installed.real[k] then installed.native[k] = installed.real[k] end
    end
    installed = nil
end

-- ---------------------------------------------------------------------
-- Rasteryzacja: wiersz znakow -> 9 wierszy pikseli
-- ---------------------------------------------------------------------
local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local HEXIDX = {}
for i = 0, 15 do HEXIDX[("0123456789abcdef"):sub(i + 1, i + 1)] = i end

local CHR = {}
for i = 0, 255 do CHR[i] = string.char(i) end
pixel.CHR = CHR

local POW2 = {}
for i = 0, 8 do POW2[i] = 2 ^ i end
local function hasBit(v, i) return math.floor(v / POW2[i]) % 2 == 1 end -- i od 0

-- Subpiksele komorki (TL TR ML MR BL BR, jak znaki 128-159): lewy gorny
-- piksel i rozmiar bloku. Komorka 6x9 = 2x3 bloki po 3x3 piksele.
local SUB_X, SUB_Y = { 0, 3, 0, 3, 0, 3 }, { 0, 0, 3, 3, 6, 6 }

local Renderer = {}
Renderer.__index = Renderer

function pixel.renderer(fontData)
    local bits = {} -- bits[znak * 9 + wiersz] = wartosc 0-63
    local lookup = {}
    for i = 1, #ALPHA do lookup[ALPHA:byte(i)] = i - 1 end
    for i = 1, #fontData do bits[i - 1] = lookup[fontData:byte(i)] or 0 end
    local r = setmetatable({ bits = bits, cache = {}, cacheSize = 0, rowsOf = {}, empty = {} }, Renderer)
    for c = 0, 255 do
        local any = false
        for y = 0, FH - 1 do if (bits[c * FH + y] or 0) ~= 0 then any = true end end
        r.empty[c] = not any
    end
    return r
end

-- Wiersze znaku c: tabela FH liczb 0-63 (najstarszy bit = lewa kolumna).
function Renderer:bitsOf(c)
    local b = self.rowsOf[c]
    if not b then
        b = {}
        for r = 0, FH - 1 do b[r + 1] = self.bits[c * FH + r] or 0 end
        self.rowsOf[c] = b
    end
    return b
end

-- 9 napisow po 6 bajtow dla znaku c (0-255) w kolorach fg/bg (indeksy
-- prawdziwej palety 0-255). cursor: kolor kursora "_" na znaku (albo nil).
function Renderer:glyph(c, fg, bg, cursor)
    local key = (c * 256 + fg) * 256 + bg
    local g = not cursor and self.cache[key]
    if g then return g end
    g = {}
    local fgc, bgc = CHR[fg], CHR[bg]
    local cc = cursor and CHR[cursor]
    for r = 0, FH - 1 do
        local v = self.bits[c * FH + r] or 0
        local u = cursor and self.bits[95 * FH + r] or 0 -- "_"
        local px = {}
        for col = 0, FW - 1 do
            local i = FW - 1 - col
            if hasBit(u, i) then
                px[col + 1] = cc
            elseif hasBit(v, i) then
                px[col + 1] = fgc
            else
                px[col + 1] = bgc
            end
        end
        g[r + 1] = table.concat(px)
    end
    if not cursor then
        if self.cacheSize > 8192 then self.cache, self.cacheSize = {}, 0 end
        self.cache[key] = g
        self.cacheSize = self.cacheSize + 1
    end
    return g
end

--[[ Komorka z przezroczystym tlem: pod spodem piksele "back" (tapeta),
     na nich:
       opaque > 0 - maska subpikseli (bity 0-5: TL TR ML MR BL BR), ktore
                    biora kolor z samej komorki (ksztalty z polowek znaku),
       inaczej    - litera: tylko jej zapalone piksele w kolorze fg; outline
                    (kolor albo nil) - cien litery przesuniety o piksel.
     shade - maska subpikseli tla do przyciemnienia (cienie okien),
     shadeMap[bajt] - ciemniejszy kolor. Zwraca 9 napisow po 6 bajtow. ]]
function Renderer:clearCell(back, px0, py0, ch, fg, bg, shade, outline, opaque, shadeMap, shadeMap2)
    local px = {}
    for r = 0, FH - 1 do
        local row = back[py0 + r + 1]
        local base = r * FW
        if row then
            local a, b, c, d, e, f = row:byte(px0 + 1, px0 + FW)
            px[base + 1], px[base + 2], px[base + 3] = a or 15, b or 15, c or 15
            px[base + 4], px[base + 5], px[base + 6] = d or 15, e or 15, f or 15
        else
            for col = 1, FW do px[base + col] = 15 end
        end
    end
    local function block(i, fn)
        local x0, y0 = SUB_X[i], SUB_Y[i]
        for r = y0, y0 + 2 do
            for col = x0, x0 + 2 do
                local k = r * FW + col + 1
                px[k] = fn(px[k])
            end
        end
    end
    if shade and shade > 0 and shadeMap then
        -- shade >= 64: podkladka podpisu - mocniejsze przyciemnienie
        local map = shadeMap
        if shade >= 64 then shade, map = shade - 64, shadeMap2 or shadeMap end
        for i = 1, 6 do
            if hasBit(shade, i - 1) then block(i, function(v) return map[v] or v end) end
        end
    end
    if opaque and opaque > 0 then
        local bitsT = (ch >= 128 and ch <= 159) and ch - 128 or nil
        for i = 1, 6 do
            if hasBit(opaque, i - 1) then
                local col = bg
                if bitsT and i <= 5 and hasBit(bitsT, i - 1) then col = fg end
                block(i, function() return col end)
            end
        end
    elseif not self.empty[ch] then
        local rows = self:bitsOf(ch)
        if outline then
            -- cien litery: w prawo, w dol i po skosie (litery zajmuja kolumny
            -- 0-4 i wiersze 0-7, wiec cien miesci sie w komorce)
            for r = 0, FH - 1 do
                local v = rows[r + 1]
                if v ~= 0 then
                    for col = 0, FW - 1 do
                        if hasBit(v, FW - 1 - col) then
                            if col + 1 < FW then px[r * FW + col + 2] = outline end
                            if r + 1 < FH then
                                px[(r + 1) * FW + col + 1] = outline
                                if col + 1 < FW then px[(r + 1) * FW + col + 2] = outline end
                            end
                        end
                    end
                end
            end
        end
        for r = 0, FH - 1 do
            local v = rows[r + 1]
            if v ~= 0 then
                for col = 0, FW - 1 do
                    if hasBit(v, FW - 1 - col) then px[r * FW + col + 1] = fg end
                end
            end
        end
    end
    local out = {}
    for r = 0, FH - 1 do
        local base = r * FW
        out[r + 1] = CHR[px[base + 1]] .. CHR[px[base + 2]] .. CHR[px[base + 3]]
            .. CHR[px[base + 4]] .. CHR[px[base + 5]] .. CHR[px[base + 6]]
    end
    return out
end

--[[ Rasteryzuje jeden wiersz ekranu.
     t, f, b - wiersz w formacie blit (znaki, kolory, tla)
     spans   - lista { x1, x2, rows, px, py, map }: komorki x1..x2 biora piksele
               z plotna (rows = wiersze plotna, px/py = lewy gorny rog w plotnie,
               map = zamiana kolorow plotna na kolory prawdziwej palety albo nil)
     cursorX, cursorColor - kursor tekstowy (opcjonalnie)
     opts (opcjonalnie) - komorki z przezroczystym tlem:
       back, py   - piksele tla calego ekranu i pierwszy wiersz tego wiersza ekranu
       clear[x]   - true: litera na tle; liczba 1-63: maska subpikseli komorki
       shade[x]   - maska subpikseli tla do przyciemnienia, shadeMap - mapa kolorow
       outline[x] - kolor cienia litery
       cmap[x]    - kolory komorki (paleta okna): indeks 0-15 -> indeks palety
     Zwraca tabele 9 napisow (piksele wiersza ekranu). ]]
function Renderer:row(t, f, b, spans, cursorX, cursorColor, opts)
    local out = {}
    for r = 1, FH do out[r] = {} end
    local n = #t
    local x, s = 1, 1
    local clear = opts and opts.clear
    local shade = opts and opts.shade
    local outline = opts and opts.outline
    local cmap = opts and opts.cmap
    local back, py = opts and opts.back, opts and opts.py or 0
    while x <= n do
        local span = spans and spans[s]
        if span and x == span.x1 then
            local len = (span.x2 - span.x1 + 1) * FW
            for r = 1, FH do
                local row = span.rows[span.py + r] or ""
                local piece = row:sub(span.px + 1, span.px + len)
                if #piece < len then piece = piece .. string.rep(BLACK, len - #piece) end
                if span.map then piece = piece:gsub(".", span.map) end
                local o = out[r]
                o[#o + 1] = piece
            end
            x = span.x2 + 1
            s = s + 1
        elseif clear and clear[x] and back then
            local c = t:byte(x)
            local sh = shade and shade[x]
            if clear[x] == true and self.empty[c] and not sh then
                -- czyste tlo: caly ciag takich komorek naraz
                local x2 = x
                while x2 < n and clear[x2 + 1] == true and self.empty[t:byte(x2 + 1)] and not (shade and shade[x2 + 1])
                    and not (spans and spans[s] and spans[s].x1 == x2 + 1) do
                    x2 = x2 + 1
                end
                local a, z = (x - 1) * FW + 1, x2 * FW
                for r = 1, FH do
                    local row = back[py + r]
                    local piece = row and row:sub(a, z) or ""
                    if #piece < z - a + 1 then piece = piece .. string.rep(BLACK, z - a + 1 - #piece) end
                    local o = out[r]
                    o[#o + 1] = piece
                end
                x = x2 + 1
            else
                local fg, bg = HEXIDX[f:sub(x, x)] or 0, HEXIDX[b:sub(x, x)] or 15
                local g = self:clearCell(back, (x - 1) * FW, py, c, fg, bg, sh, outline and outline[x],
                    clear[x] ~= true and clear[x] or nil, opts.shadeMap, opts.shadeMap2)
                for r = 1, FH do
                    local o = out[r]
                    o[#o + 1] = g[r]
                end
                x = x + 1
            end
        else
            local fg, bg = HEXIDX[f:sub(x, x)] or 0, HEXIDX[b:sub(x, x)] or 15
            local cm = cmap and cmap[x]
            if cm then fg, bg = cm[fg] or fg, cm[bg] or bg end
            local cur = x == cursorX and cursorColor or nil
            if cur and cm then cur = cm[cur] or cur end
            local g = self:glyph(t:byte(x), fg, bg, cur)
            for r = 1, FH do
                local o = out[r]
                o[#o + 1] = g[r]
            end
            x = x + 1
        end
    end
    for r = 1, FH do out[r] = table.concat(out[r]) end
    return out
end

pixel.FW, pixel.FH = FW, FH
return pixel
