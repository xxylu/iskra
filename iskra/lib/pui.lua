--[[
  Iskra OS - interfejs rysowany w pikselach (pui)

  Wspolna biblioteka elementow rysowanych w trybie graficznym CraftOS-PC
  (pasek zadan pulpitu, aplikacje - patrz tez lib/papp.lua):

    * czcionka proporcjonalna zbudowana z czcionki CC (lib/font.lua):
      kazdy znak ma swoja szerokosc, sa polskie litery (napisy w UTF-8:
      a/c/e/l/n/o/s/z z ogonkami, kreskami i kropkami, takze wielkie),
    * paleta z mieszaniem kolorow - do wygladzania krawedzi (rogi, kola),
    * powierzchnia pikseli (Surface): prostokaty z zaokraglonymi rogami,
      kola, tekst, symbole, obrazki .ipx, obcinanie i wysylanie na ekran
      (tylko zmienione wiersze),
    * zestaw kontrolek (Kit): przyciski, przelaczniki, przyciski
      segmentowe, pola tekstowe, menu podreczne i okna dialogowe.

  Kolory to indeksy palety 0-255 (0-15 - kolory systemu). W obrazkach
  255 = przezroczysty piksel, 254 = cien. Wspolrzedne pikseli od 0.
]]

local pui = {}

local floor, min, max = math.floor, math.min, math.max
local char, byte, concat = string.char, string.byte, table.concat
local unpack = table.unpack or unpack

-- Domyslna paleta CC (0-15) - jak w gui/pixel.lua.
local SYSTEM = {
    [0] = 0xF0F0F0, 0xF2B233, 0xE57FD8, 0x99B2F2, 0xDEDE6C, 0x7FCC19, 0xF2B2CC, 0x4C4C4C,
    0x999999, 0x4C99B2, 0xB266E5, 0x3366CC, 0x7F664C, 0x57A64E, 0xCC4C4C, 0x111111,
}
pui.SYSTEM = SYSTEM
pui.CLEAR, pui.SHADOW = 255, 254

local POW = {}
for i = 0, 8 do POW[i] = 2 ^ i end
-- czy w wierszu znaku (6 bitow, najstarszy = kolumna 0) zapalona jest kolumna col
local function bit(v, col) return floor(v / POW[5 - col]) % 2 == 1 end

-- =====================================================================
-- Czcionka
-- =====================================================================
local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

--[[ Znak z wierszy rows[r] (r od -2 do 8; wiersz 0 = gora wielkich liter,
     2-6 = male litery, 7-8 = ogonki liter). Zwraca { w = szerokosc,
     pts = { dx, dy, dx, dy, ... } } - piksele od lewej krawedzi znaku. ]]
local function makeGlyph(rows, fixed0, fixed1)
    local x0, x1 = 6, -1
    for _, v in pairs(rows) do
        if v ~= 0 then
            for c = 0, 5 do
                if bit(v, c) then
                    if c < x0 then x0 = c end
                    if c > x1 then x1 = c end
                end
            end
        end
    end
    if x1 < x0 then return { w = 3, pts = {} } end
    if fixed0 then x0, x1 = min(x0, fixed0), max(x1, fixed1) end
    local pts = {}
    for r = -2, 8 do
        local v = rows[r]
        if v and v ~= 0 then
            for c = x0, x1 do
                if bit(v, c) then
                    pts[#pts + 1] = c - x0
                    pts[#pts + 1] = r
                end
            end
        end
    end
    return { w = x1 - x0 + 1, pts = pts }
end

local function fromPicture(pic)
    local rows = {}
    for i, line in ipairs(pic) do
        local v = 0
        for c = 1, #line do
            if line:sub(c, c) == "#" then v = v + POW[6 - c] end
        end
        rows[i - 1] = v
    end
    return rows
end

-- Polskie litery spoza Latin-1. Male: litera bazowa + piksele (kolumna,
-- wiersz) - kreska jak w czcionce CC (dwa piksele w wierszu 0), ogonek
-- pod prawym dolnym rogiem. Wielkie z kreska/kropka: narysowane od nowa
-- (jak "Ó" i "É" w CC: znak w wierszu 0; gdy gora litery siega prawej
-- krawedzi, litera ma 5 wierszy i odstep pod znakiem).
local PL_EXTRA = {
    [0x105] = { 97, { 3, 7, 4, 8 } },   -- a z ogonkiem
    [0x119] = { 101, { 3, 7, 4, 8 } },  -- e z ogonkiem
    [0x107] = { 99, { 3, 0, 4, 0 } },   -- c z kreska
    [0x144] = { 110, { 3, 0, 4, 0 } },  -- n z kreska
    [0x15B] = { 115, { 3, 0, 4, 0 } },  -- s z kreska
    [0x17A] = { 122, { 3, 0, 4, 0 } },  -- z z kreska
    [0x17C] = { 122, { 2, 0 } },        -- z z kropka
    [0x142] = { 108, { 3, 2, 1, 4 } },  -- l przekreslone
    [0x104] = { 65, { 3, 7, 4, 8 } },   -- A z ogonkiem
    [0x118] = { 69, { 3, 7, 4, 8 } },   -- E z ogonkiem
}
local PL_PICTURE = {
    [0x106] = { "...##", ".###.", "#...#", "#....", "#....", "#...#", ".###." }, -- C z kreska
    [0x143] = { "...##", ".....", "#...#", "##..#", "#.#.#", "#..##", "#...#" }, -- N z kreska
    [0x15A] = { "...##", ".....", ".####", "#....", ".###.", "....#", "####." }, -- S z kreska
    [0x179] = { "...##", ".....", "#####", "...#.", "..#..", ".#...", "#####" }, -- Z z kreska
    [0x17B] = { "..#..", ".....", "#####", "...#.", "..#..", ".#...", "#####" }, -- Z z kropka
    [0x141] = { ".#...", ".#...", ".#.#.", ".##..", "##...", ".#...", ".####" }, -- L przekreslone
}

local Font = {}
Font.__index = Font

-- data - napis z lib/font.lua (9 znakow base64 na znak CC).
function pui.font(data)
    local lut = {}
    for i = 1, #ALPHA do lut[ALPHA:byte(i)] = i - 1 end
    local function rowsOf(c)
        local t = {}
        for r = 0, 8 do t[r] = lut[byte(data, c * 9 + r + 1) or 65] or 0 end
        return t
    end
    local F = setmetatable({ g = {}, pl = {}, cache = {}, cacheN = 0 }, Font)
    for c = 0, 255 do
        if c >= 48 and c <= 57 then
            F.g[c] = makeGlyph(rowsOf(c), 0, 4)   -- cyfry rownej szerokosci (zegar)
        else
            F.g[c] = makeGlyph(rowsOf(c))
        end
    end
    F.g[32] = { w = 3, pts = {} }
    for cp, d in pairs(PL_EXTRA) do
        local rows = rowsOf(d[1])
        local ex = d[2]
        for k = 1, #ex, 2 do
            local col, r = ex[k], ex[k + 1]
            local v = rows[r] or 0
            if not bit(v, col) then v = v + POW[5 - col] end
            rows[r] = v
        end
        F.pl[cp] = makeGlyph(rows)
    end
    for cp, pic in pairs(PL_PICTURE) do F.pl[cp] = makeGlyph(fromPicture(pic)) end
    return F
end

-- Znaki napisu: tablica znakow i pozycji (bajtow) ich poczatkow. UTF-8:
-- polskie litery i Latin-1 (czcionka CC ma znaki 160-255), reszta bajtow
-- jak w CC (znak = bajt).
function Font:each(s)
    local hit = self.cache[s]
    if hit then return hit[1], hit[2] end
    local gl, pos = {}, {}
    local g, pl = self.g, self.pl
    local i, n = 1, #s
    while i <= n do
        local b = byte(s, i)
        local glyph, len = nil, 1
        if b >= 0xC2 and b <= 0xC5 and i < n then
            local b2 = byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then
                local cp = (b - 0xC0) * 64 + b2 - 0x80
                glyph = pl[cp] or (cp >= 0xA0 and cp <= 0xFF and g[cp]) or nil
                if glyph then len = 2 end
            end
        end
        gl[#gl + 1] = glyph or g[b]
        pos[#pos + 1] = i
        i = i + len
    end
    if self.cacheN > 2000 then self.cache, self.cacheN = {}, 0 end
    self.cache[s] = { gl, pos }
    self.cacheN = self.cacheN + 1
    return gl, pos
end

-- Szerokosc napisu w pikselach (bold - pogrubiony: kazdy znak o piksel szerszy).
function Font:width(s, bold)
    local gl = self:each(s)
    local n = #gl
    if n == 0 then return 0 end
    local w = 0
    for i = 1, n do w = w + gl[i].w + 1 end
    return w - 1 + (bold and n or 0)
end

-- Napis skrocony do maxW pikseli (z "..." na koncu).
function Font:fit(s, maxW, bold)
    if self:width(s, bold) <= maxW then return s end
    local gl, pos = self:each(s)
    local ell = "..."
    local ew = self:width(ell, bold)
    local w, cut = 0, 0
    for i = 1, #gl do
        local gw = gl[i].w + 1 + (bold and 1 or 0)
        if w + gw + ew > maxW then break end
        w = w + gw
        cut = i
    end
    if cut == 0 then return ew <= maxW and ell or "" end
    return (s:sub(1, (pos[cut + 1] or #s + 1) - 1):gsub("%s+$", "")) .. ell
end

-- Zawijanie tekstu do szerokosci maxW (lista wierszy).
function Font:wrap(s, maxW, bold)
    local lines = {}
    for para in (tostring(s) .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for w0 in para:gmatch("%S+") do
            local word = w0
            if self:width(word, bold) > maxW then word = self:fit(word, maxW, bold) end
            local try = (line == "") and word or (line .. " " .. word)
            if line == "" or self:width(try, bold) <= maxW then
                line = try
            else
                lines[#lines + 1] = line
                line = word
            end
        end
        lines[#lines + 1] = line
    end
    return lines
end

-- Wielkie litery (takze polskie w UTF-8).
local UPPER = {
    ["\196\133"] = "\196\132", ["\196\135"] = "\196\134", ["\196\153"] = "\196\152",
    ["\197\130"] = "\197\129", ["\197\132"] = "\197\131", ["\195\179"] = "\195\147",
    ["\197\155"] = "\197\154", ["\197\186"] = "\197\185", ["\197\188"] = "\197\187",
}
function pui.upper(s)
    return (s:gsub("[\195-\197][\128-\191]", UPPER):upper())
end

-- Napis UTF-8 -> ASCII bez polskich znakow (np. dla trybu tekstowego).
local ASCII = {
    ["\196\133"] = "a", ["\196\135"] = "c", ["\196\153"] = "e", ["\197\130"] = "l", ["\197\132"] = "n",
    ["\195\179"] = "o", ["\197\155"] = "s", ["\197\186"] = "z", ["\197\188"] = "z",
    ["\196\132"] = "A", ["\196\134"] = "C", ["\196\152"] = "E", ["\197\129"] = "L", ["\197\131"] = "N",
    ["\195\147"] = "O", ["\197\154"] = "S", ["\197\185"] = "Z", ["\197\187"] = "Z",
}
function pui.ascii(s)
    return (s:gsub("[\195-\197][\128-\191]", ASCII))
end

-- =====================================================================
-- Symbole (male obrazki jednokolorowe, "#" = piksel)
-- =====================================================================
local SYMBOLS = {
    grid = { "###.###", "###.###", "###.###", ".......", "###.###", "###.###", "###.###" },
    person = { "..###..", ".#####.", ".#####.", "..###..", ".......", ".#####.", "#######" },
    users = { ".#....#..", "###..###.", ".#....#..", ".........", "###..###.", "####.####", "........." },
    gear = { "...#...", ".#####.", ".##.##.", "##...##", ".##.##.", ".#####.", "...#..." },
    look = { "..###..", ".#..##.", "#...###", "#...###", "#...###", ".#..##.", "..###.." },
    picture = { ".....##", ".....##", "..#....", ".###...", "#####.#", "#######", "#######" },
    monitor = { "#######", "#.....#", "#.....#", "#.....#", "#######", "...#...", ".#####." },
    folder = { "###....", "#######", "#######", "#######", "#######", "#######" },
    check = { "......#", ".....##", "#...##.", "##.##..", ".###...", "..#...." },
    chevR = { "##..", ".##.", "..##", ".##.", "##.." },
    chevL = { "..##", ".##.", "##..", ".##.", "..##" },
    chevD = { "##...##", ".##.##.", "..###..", "...#..." },
    chevU = { "...#...", "..###..", ".##.##.", "##...##" },
    updown = { "..#..", ".###.", "##.##", ".....", "##.##", ".###.", "..#.." },
    lock = { ".###.", "#...#", "#...#", "#####", "##.##", "##.##", "#####" },
    plus = { "..#..", "..#..", "#####", "..#..", "..#.." },
    dot = { ".##.", "####", "####", ".##." },
    -- paski narzedzi aplikacji
    arrowL = { "...#...", "..#....", ".#.....", "#######", ".#.....", "..#....", "...#..." },
    arrowR = { "...#...", "....#..", ".....#.", "#######", ".....#.", "....#..", "...#..." },
    arrowU = { "...#...", "..###..", ".#.#.#.", "#..#..#", "...#...", "...#...", "...#..." },
    home = { "...#...", "..###..", ".#####.", "#######", ".#...#.", ".#.#.#.", ".#.#.#." },
    refresh = { "..###.#", ".#...##", "#...###", "#......", "#.....#", ".#...#.", "..###.." },
    search = { ".###...", "#...#..", "#...#..", "#...#..", ".###...", "....##.", ".....##" },
    trash = { "..###..", "#######", ".#####.", ".#.#.#.", ".#.#.#.", ".#.#.#.", "..###.." },
    download = { "...#...", "...#...", ".#.#.#.", "..###..", "...#...", "#.....#", "#######" },
    xmark = { "##...##", "###.###", ".#####.", "..###..", ".#####.", "###.###", "##...##" },
    close = { "#...#", ".#.#.", "..#..", ".#.#.", "#...#" },
    -- znaki na kolkach powiadomien (wykrzyknik, litera i)
    bang = { "##", "##", "##", "##", "..", "##" },
    letterI = { "##", "..", "##", "##", "##", "##" },
    play = { "#....", "##...", "###..", "####.", "###..", "##...", "#...." },
    pause = { "##.##", "##.##", "##.##", "##.##", "##.##", "##.##", "##.##" },
    stop = { "######", "######", "######", "######", "######", "######" },
    minus = { "#####" },
    list = { "#.#####", ".......", "#.#####", ".......", "#.#####", ".......", "#.#####" },
    menu = { "#######", ".......", "#######", ".......", "#######" },
    more = { "##.##.##", "##.##.##" },
    pencil = { ".....##", "....###", "...###.", "..###..", ".###...", "##.....", "#......" },
    bucket = { "..#....", ".#.#...", "#...#..", "##...#.", "###.#.#", "####..#", ".##...#" },
    eraser = { "...###.", "..#####", ".#####.", "#.###..", "#..#...", ".##....", "#######" },
    picker = { ".....##", "....###", "...###.", "..#.#..", ".#.#...", "#.#....", "##....." },
    line = { "......#", ".....#.", "....#..", "...#...", "..#....", ".#.....", "#......" },
    rect = { "#######", "#.....#", "#.....#", "#.....#", "#.....#", "#.....#", "#######" },
    save = { "######.", "#.##.##", "#.##..#", "#.....#", "#.###.#", "#.###.#", "#######" },
    file = { "####..", "#..##.", "#...##", "#....#", "#....#", "#....#", "######" },
    undo = { ".#.....", "##.....", "#####..", "##...#.", ".#....#", "......#", "....##." },
    redo = { ".....#.", ".....##", "..#####", ".#...##", "#....#.", "#......", ".##...." },
    sidebar = { "#######", "#..#..#", "#..#..#", "#..#..#", "#..#..#", "#######" },
    prompt = { "#......", ".#.....", "..#....", ".#.....", "#..####" },
    drive = { ".#####.", "#.....#", "#######", "#.....#", "#...#.#", "#######" },
    info = { "..###..", ".#...#.", "#..#..#", "#.....#", "#..#..#", ".#.#.#.", "..###.." },
    copy = { "####...", "#..#...", "#.####.", "#.#..#.", "###..#.", "..#..#.", "..####." },
    text = { "#######", "#..#..#", "...#...", "...#...", "...#...", "...#...", "..###.." },
    -- menu pulpitu
    power = { "...#...", ".#.#.#.", "#..#..#", "#.....#", "#.....#", ".#...#.", "..###.." },
    logout = { "###....", "#......", "#..#...", "#.#####", "#..#...", "#......", "###...." },
    restore = { "..#####", "..#...#", "#####.#", "#...#.#", "#...###", "#...#..", "#####.." },
    maximize = { "#######", "#######", "#.....#", "#.....#", "#.....#", "#.....#", "#######" },
    open = { "...####", ".....##", "....#.#", "#..#..#", "#.#....", "#......", "#####.." },
    newfile = { "####...", "#..##..", "#...#..", "#..###.", "#...#..", "#......", "#####.." },
    newdir = { "###....", "#######", "#..#..#", "#.###.#", "#..#..#", "#######" },
}
pui.SYMBOLS = {}
for name, pic in pairs(SYMBOLS) do
    local pts = {}
    local w = 0
    for y, line in ipairs(pic) do
        w = max(w, #line)
        for x = 1, #line do
            if line:sub(x, x) == "#" then
                pts[#pts + 1] = x - 1
                pts[#pts + 1] = y - 1
            end
        end
    end
    pui.SYMBOLS[name] = { w = w, h = #pic, pts = pts }
end

-- =====================================================================
-- Kolory motywow (jak w macOS / iOS) - wspolne dla wszystkich aplikacji
-- graficznych (0xRRGGBB; aplikacja zamienia je na indeksy swojej palety)
-- =====================================================================
pui.THEMES = {
    light = {
        page = 0xF2F2F7, side = 0xE7E7EC, sideLine = 0xD3D3D8, sideHover = 0xDADAE0,
        card = 0xFFFFFF, cardBorder = 0xE1E1E6, sep = 0xE6E6EB, hover = 0xF0F0F5, alt = 0xF6F6F9,
        text = 0x1C1C1E, sub = 0x8A8A8F, head = 0x6D6D72,
        accent = 0x0A7AFF, accentText = 0xFFFFFF, sel = 0x0A7AFF, selText = 0xFFFFFF, selSub = 0xCFE4FF,
        selDim = 0xD6D6DC, selDimText = 0x1C1C1E,
        danger = 0xFF3B30, ok = 0x34C759, warn = 0xFF9F0A,
        btn = 0xE5E5EA, btnText = 0x1C1C1E, btnShadow = 0xCDCDD2,
        on = 0x34C759, off = 0xE2E2E7, knob = 0xFFFFFF,
        seg = 0xE3E3E8, segSel = 0xFFFFFF, segText = 0x1C1C1E,
        field = 0xFFFFFF, fieldBorder = 0xC9C9CE,
        menu = 0xFAFAFC, menuBorder = 0xC6C6CC, menuSel = 0x0A7AFF, menuSelText = 0xFFFFFF,
        menuText = 0x1C1C1E, menuDisabled = 0xB0B0B5, menuSep = 0xE0E0E5, dialog = 0xFAFAFC,
        toast = 0x2C2C2E, toastText = 0xF2F2F7, scroll = 0xC2C2C7, bar = 0xECECF1,
        toolHover = 0xDADADF, toolOn = 0xCDCDD3,
    },
    dark = {
        page = 0x1C1C1E, side = 0x252527, sideLine = 0x37373A, sideHover = 0x313134,
        card = 0x2C2C2E, cardBorder = 0x3A3A3C, sep = 0x3A3A3C, hover = 0x363639, alt = 0x313133,
        text = 0xF2F2F7, sub = 0x98989F, head = 0x8E8E93,
        accent = 0x0A84FF, accentText = 0xFFFFFF, sel = 0x0A84FF, selText = 0xFFFFFF, selSub = 0xCFE4FF,
        selDim = 0x48484C, selDimText = 0xF2F2F7,
        danger = 0xFF453A, ok = 0x30D158, warn = 0xFF9F0A,
        btn = 0x3D3D40, btnText = 0xF2F2F7, btnShadow = 0x1F1F21,
        on = 0x30D158, off = 0x48484B, knob = 0xFFFFFF,
        seg = 0x3A3A3D, segSel = 0x636367, segText = 0xF2F2F7,
        field = 0x1C1C1E, fieldBorder = 0x4A4A4D,
        menu = 0x2E2E31, menuBorder = 0x4A4A4E, menuSel = 0x0A84FF, menuSelText = 0xFFFFFF,
        menuText = 0xF2F2F7, menuDisabled = 0x6A6A6F, menuSep = 0x434346, dialog = 0x2E2E31,
        toast = 0xE5E5EA, toastText = 0x1C1C1E, scroll = 0x5A5A5E, bar = 0x1E1E21,
        toolHover = 0x37373A, toolOn = 0x47474B,
    },
}

-- =====================================================================
-- Paleta z mieszaniem kolorow
-- =====================================================================
local Palette = {}
Palette.__index = Palette

local function split(v) return floor(v / 65536) % 256, floor(v / 256) % 256, v % 256 end
pui.split = split

--[[ Paleta: wolne miejsca first..last; set(indeks, 0xRRGGBB) - ustawia
     kolor na ekranie/plotnie (wolane tylko dla nowych kolorow). Gdy miejsc
     braknie - najblizszy znany kolor. ]]
function pui.palette(first, last, set)
    local p = setmetatable({ first = first, last = last, set = set, known = {} }, Palette)
    p:reset()
    return p
end

function Palette:reset()
    self.nextSlot, self.rgb, self.byRGB, self.cache = self.first, {}, {}, {}
    for i = 0, 15 do
        self.rgb[i] = SYSTEM[i]
        self.byRGB[SYSTEM[i]] = i
    end
    for i, v in pairs(self.known) do self.rgb[i] = v end
end

-- Kolor ustawiony poza ta paleta (np. paleta ikon) - znany przy mieszaniu.
function Palette:define(i, hex)
    self.known[i] = hex
    self.rgb[i] = hex
end

function Palette:hex(i) return self.rgb[i] or 0 end

function Palette:nearest(hex)
    local r, g, b = split(hex)
    local best, bd = 15, math.huge
    for i, v in pairs(self.rgb) do
        local r2, g2, b2 = split(v)
        local d = (r - r2) ^ 2 * 3 + (g - g2) ^ 2 * 4 + (b - b2) ^ 2 * 2
        if d < bd then best, bd = i, d end
    end
    return best
end

-- Indeks palety dla koloru 0xRRGGBB (nowe miejsce albo juz uzywane).
function Palette:color(hex)
    local i = self.byRGB[hex]
    if i then return i end
    if self.nextSlot > self.last then return self:nearest(hex) end
    i = self.nextSlot
    self.nextSlot = i + 1
    self.rgb[i], self.byRGB[hex] = hex, i
    if self.set then self.set(i, hex) end
    return i
end

-- Kolor posrodku: t = 0 -> a, t = 1 -> b (indeksy palety).
function Palette:mix(a, b, t)
    local key = (a * 256 + b) * 64 + floor(t * 63 + 0.5)
    local c = self.cache[key]
    if c then return c end
    local r1, g1, b1 = split(self.rgb[a] or 0)
    local r2, g2, b2 = split(self.rgb[b] or 0)
    c = self:color(floor(r1 + (r2 - r1) * t + 0.5) * 65536 + floor(g1 + (g2 - g1) * t + 0.5) * 256
        + floor(b1 + (b2 - b1) * t + 0.5))
    self.cache[key] = c
    return c
end

-- =====================================================================
-- Powierzchnia pikseli
-- =====================================================================
local Surface = {}
Surface.__index = Surface

function pui.surface(w, h, color)
    local s = setmetatable({ w = w, h = h, px = {}, last = {} }, Surface)
    s:unclip()
    local c = color or 15
    for i = 1, w * h do s.px[i] = c end
    return s
end

-- Nowy rozmiar (zawartosc do narysowania od nowa).
function Surface:resize(w, h, color)
    if w == self.w and h == self.h then return end
    self.w, self.h, self.px, self.last = w, h, {}, {}
    local c = color or 15
    for i = 1, w * h do self.px[i] = c end
    self:unclip()
end

-- Obcinanie do prostokata (przecina sie z biezacym). Zwraca poprzednie.
function Surface:clip(x, y, w, h)
    local old = { self.cx1, self.cy1, self.cx2, self.cy2 }
    self.cx1, self.cy1 = max(self.cx1, x), max(self.cy1, y)
    self.cx2, self.cy2 = min(self.cx2, x + w - 1), min(self.cy2, y + h - 1)
    return old
end

function Surface:unclip(old)
    if old then
        self.cx1, self.cy1, self.cx2, self.cy2 = old[1], old[2], old[3], old[4]
    else
        self.cx1, self.cy1, self.cx2, self.cy2 = 0, 0, self.w - 1, self.h - 1
    end
end

function Surface:set(x, y, c)
    if x < self.cx1 or x > self.cx2 or y < self.cy1 or y > self.cy2 then return end
    self.px[y * self.w + x + 1] = c
end

function Surface:get(x, y)
    if x < 0 or y < 0 or x >= self.w or y >= self.h then return nil end
    return self.px[y * self.w + x + 1]
end

function Surface:fill(x, y, w, h, c)
    local x1, y1 = max(x, self.cx1), max(y, self.cy1)
    local x2, y2 = min(x + w - 1, self.cx2), min(y + h - 1, self.cy2)
    if x2 < x1 or y2 < y1 then return end
    local px, sw = self.px, self.w
    for yy = y1, y2 do
        local b = yy * sw + 1
        for xx = x1, x2 do px[b + xx] = c end
    end
end

-- Zamiana kolorow w prostokacie: map[stary] (albo fn(stary), zapamietane w map).
function Surface:map(x, y, w, h, map, fn)
    local x1, y1 = max(x, self.cx1), max(y, self.cy1)
    local x2, y2 = min(x + w - 1, self.cx2), min(y + h - 1, self.cy2)
    local px, sw = self.px, self.w
    for yy = y1, y2 do
        local b = yy * sw + 1
        for xx = x1, x2 do
            local v = px[b + xx]
            local m = map[v]
            if not m and fn then
                m = fn(v)
                map[v] = m
            end
            if m then px[b + xx] = m end
        end
    end
end

-- Piksel z pokryciem n/16 (wygladzanie): pal - paleta do mieszania,
-- under - staly kolor tla (albo nil: piksel, ktory juz tam jest).
function Surface:blend(x, y, c, n, pal, under)
    if n <= 2 or x < self.cx1 or x > self.cx2 or y < self.cy1 or y > self.cy2 then return end
    local i = y * self.w + x + 1
    if n >= 14 or not pal then
        if n >= 8 or pal then self.px[i] = c end
        return
    end
    local t = n <= 6 and 0.3 or (n <= 10 and 0.55 or 0.8)
    self.px[i] = pal:mix(under or self.px[i], c, t)
end

-- Pokrycie pikseli rogu o promieniu r (lewy gorny rog, 4x4 probki).
local cornerCache = {}
local function cornerCov(r)
    local t = cornerCache[r]
    if t then return t end
    t = {}
    for j = 0, r - 1 do
        local row = {}
        for i = 0, r - 1 do
            local n = 0
            for sy = 0, 3 do
                for sx = 0, 3 do
                    local dx, dy = r - (i + (sx + 0.5) / 4), r - (j + (sy + 0.5) / 4)
                    if dx * dx + dy * dy <= r * r then n = n + 1 end
                end
            end
            row[i] = n
        end
        t[j] = row
    end
    cornerCache[r] = t
    return t
end
-- (tez dla programow skladajacych wlasne ksztalty: menu pulpitu, logowanie)
pui.cornerCov = cornerCov

-- Kolor awatara konta (ten sam na ekranie logowania, w menu Start i w Ustawieniach).
pui.AVATARS = { 0x0A84FF, 0xBF5AF2, 0x32ADE6, 0x30D158, 0xFF9F0A, 0xFF453A, 0xFF375F, 0xAC8E68 }
function pui.avatarHex(name)
    local n = 0
    name = tostring(name or "")
    for i = 1, #name do n = n + name:byte(i) end
    return pui.AVATARS[n % #pui.AVATARS + 1]
end

--[[ Prostokat z zaokraglonymi rogami (promien r). c - kolor albo lista
     kolorow kolejnych wierszy (gradient). pal - wygladzanie rogow
     (mieszanie z tlem under albo z pikselami pod spodem). ]]
function Surface:rrect(x, y, w, h, r, c, pal, under)
    if w <= 0 or h <= 0 then return end
    r = max(0, min(r or 0, floor(w / 2), floor(h / 2)))
    local cov = r > 0 and cornerCov(r)
    local grad = type(c) == "table"
    for j = 0, h - 1 do
        local yy = y + j
        if yy >= self.cy1 and yy <= self.cy2 then
            local col = grad and (c[j + 1] or c[#c]) or c
            local cj = nil
            if r > 0 then
                if j < r then cj = j elseif j >= h - r then cj = h - 1 - j end
            end
            if cj then
                local row = cov[cj]
                for i = 0, r - 1 do
                    local n = row[i]
                    if n >= 16 then
                        self:set(x + i, yy, col)
                        self:set(x + w - 1 - i, yy, col)
                    else
                        self:blend(x + i, yy, col, n, pal, under)
                        self:blend(x + w - 1 - i, yy, col, n, pal, under)
                    end
                end
                self:fill(x + r, yy, w - 2 * r, 1, col)
            else
                self:fill(x, yy, w, 1, col)
            end
        end
    end
end

-- Zaokragla rogi tego, co juz narysowano w prostokacie (np. obrazka):
-- piksele poza rogiem dostaja kolor outside (wygladzone przez pal).
function Surface:roundCorners(x, y, w, h, r, outside, pal)
    r = max(0, min(r, floor(w / 2), floor(h / 2)))
    if r == 0 then return end
    local cov = cornerCov(r)
    for j = 0, r - 1 do
        local row = cov[j]
        for i = 0, r - 1 do
            local n = row[i]
            if n < 16 then
                for _, p in ipairs { { x + i, y + j }, { x + w - 1 - i, y + j }, { x + i, y + h - 1 - j },
                    { x + w - 1 - i, y + h - 1 - j } } do
                    local px, py = p[1], p[2]
                    if px >= self.cx1 and px <= self.cx2 and py >= self.cy1 and py <= self.cy2 then
                        local k = py * self.w + px + 1
                        if n <= 2 or not pal then
                            if n < 8 or not pal then self.px[k] = outside end
                        else
                            self.px[k] = pal:mix(outside, self.px[k], n <= 6 and 0.3 or (n <= 10 and 0.55 or 0.8))
                        end
                    end
                end
            end
        end
    end
end

-- Prostokat z ramka grubosci 1 (border) i wnetrzem fill.
function Surface:box(x, y, w, h, r, fill, border, pal, under)
    if border then
        self:rrect(x, y, w, h, r, border, pal, under)
        self:rrect(x + 1, y + 1, w - 2, h - 2, max(0, r - 1), fill, pal)
    else
        self:rrect(x, y, w, h, r, fill, pal, under)
    end
end

-- Kolo o srednicy d (lewy gorny rog x, y), wygladzone.
local discCache = {}
local function discCov(d)
    local t = discCache[d]
    if t then return t end
    t = {}
    local rr, c = d / 2, d / 2
    for j = 0, d - 1 do
        local row = {}
        for i = 0, d - 1 do
            local n = 0
            for sy = 0, 3 do
                for sx = 0, 3 do
                    local dx, dy = i + (sx + 0.5) / 4 - c, j + (sy + 0.5) / 4 - c
                    if dx * dx + dy * dy <= rr * rr then n = n + 1 end
                end
            end
            row[i] = n
        end
        t[j] = row
    end
    discCache[d] = t
    return t
end

function Surface:disc(x, y, d, c, pal, under)
    if d <= 0 then return end
    local cov = discCov(d)
    for j = 0, d - 1 do
        local row = cov[j]
        for i = 0, d - 1 do
            local n = row[i]
            if n >= 16 then self:set(x + i, y + j, c) else self:blend(x + i, y + j, c, n, pal, under) end
        end
    end
end

-- Cien pod prostokatem: przyciemnione piksele wokol (pal:mix z czarnym).
function Surface:shadow(x, y, w, h, r, pal, strength)
    local k = strength or 1
    local map1, map2 = {}, {}
    local function d1(v) return pal:mix(v, 15, 0.10 * k) end
    local function d2(v) return pal:mix(v, 15, 0.14 * k) end
    -- miekki brzeg (piksel z bokow, 2 od dolu) i ciemniejszy pas tuz pod spodem
    self:map(x - 1, y + 1, w + 2, h + 1, map1, d1)
    self:map(x + 1, y + h, w - 2, 1, map2, d2)
end

-- Tekst czcionka F od (x, y) - y to gora wielkich liter. Zwraca x za napisem.
function Surface:text(F, x, y, s, c, bold)
    local gl = F:each(s)
    local px, sw = self.px, self.w
    local cx1, cy1, cx2, cy2 = self.cx1, self.cy1, self.cx2, self.cy2
    for k = 1, #gl do
        local g = gl[k]
        local pts = g.pts
        for p = 1, #pts, 2 do
            local xx, yy = x + pts[p], y + pts[p + 1]
            if yy >= cy1 and yy <= cy2 then
                local b = yy * sw + 1
                if xx >= cx1 and xx <= cx2 then px[b + xx] = c end
                if bold and xx + 1 >= cx1 and xx + 1 <= cx2 then px[b + xx + 1] = c end
            end
        end
        x = x + g.w + 1 + (bold and 1 or 0)
    end
    return x
end

-- Symbol z pui.SYMBOLS w kolorze c.
function Surface:symbol(name, x, y, c)
    local s = pui.SYMBOLS[name]
    if not s then return end
    local pts = s.pts
    for p = 1, #pts, 2 do self:set(x + pts[p], y + pts[p + 1], c) end
end

--[[ Obrazek { w, h, rows } (wiersze - napisy bajtow-kolorow): 255 jest
     przezroczysty, 254 przyciemnia tlo (shade[kolor]; bez shade - pomijany).
     map - opcjonalna zamiana kolorow obrazka. ]]
function Surface:image(img, x, y, shade, map)
    for j = 0, img.h - 1 do
        local yy = y + j
        local src = img.rows[j + 1]
        if src and yy >= self.cy1 and yy <= self.cy2 then
            local b = yy * self.w + 1
            for i = 0, img.w - 1 do
                local xx = x + i
                if xx >= self.cx1 and xx <= self.cx2 then
                    local v = byte(src, i + 1) or 255
                    if v < 254 then
                        self.px[b + xx] = map and map[v] or v
                    elseif v == 254 and shade then
                        local u = self.px[b + xx]
                        self.px[b + xx] = shade[u] or u
                    end
                end
            end
        end
    end
end

-- Kopia pikseli (np. tlo pod menu) i przywrocenie.
function Surface:snapshot()
    local t, px = {}, self.px
    for i = 1, self.w * self.h do t[i] = px[i] end
    return t
end

function Surface:restore(t)
    local px = self.px
    for i = 1, self.w * self.h do px[i] = t[i] end
end

-- Wiersz y jako napis bajtow (map - zamiana indeksow, np. na prawdziwa palete).
local tmp = {}
function Surface:rowString(y, map, x0, w)
    x0, w = x0 or 0, w or self.w
    local px = self.px
    local a = y * self.w + x0 + 1
    local parts = {}
    local i, last = a, a + w - 1
    while i <= last do
        local j = min(i + 199, last)
        if map then
            local n = 0
            for k = i, j do
                n = n + 1
                tmp[n] = map[px[k]] or px[k]
            end
            parts[#parts + 1] = char(unpack(tmp, 1, n))
        else
            parts[#parts + 1] = char(unpack(px, i, j))
        end
        i = j + 1
    end
    return concat(parts)
end

-- Wysyla zmienione wiersze na terminal t (term.drawPixels, tryb 2), od (ox, oy).
function Surface:present(t, ox, oy)
    ox, oy = ox or 0, oy or 0
    local last = self.last
    local run, runY = nil, nil
    for y = 0, self.h - 1 do
        local s = self:rowString(y)
        if s ~= last[y] then
            last[y] = s
            if run then
                run[#run + 1] = s
            else
                run, runY = { s }, y
            end
        elseif run then
            t.drawPixels(ox, oy + runY, run)
            run = nil
        end
    end
    if run then t.drawPixels(ox, oy + runY, run) end
end

-- Zapomina, co bylo na ekranie (nastepne present wysle wszystko).
function Surface:invalidate() self.last = {} end

-- =====================================================================
-- Obrazki .ipx (ikony 24x27: 255 przezroczysty, 254 cien)
-- =====================================================================

-- Paleta ikon (indeks 206-253 -> 0xRRGGBB) z pliku paleta.txt.
function pui.iconPalette(path)
    local out = {}
    local h = fs and fs.open(path, "r")
    if not h then return out end
    for line in ((h.readAll() or "") .. "\n"):gmatch("(.-)\r?\n") do
        local i, c = line:match("^%s*(%x%x)%s+#?(%x%x%x%x%x%x)%s*$")
        i = i and tonumber(i, 16)
        if i and i >= 206 and i <= 253 then out[i] = tonumber(c, 16) end
    end
    h.close()
    return out
end

function pui.parseIpx(data, palette)
    local w, h
    local rows = {}
    for line in (tostring(data) .. "\n"):gmatch("(.-)\r?\n") do
        if not w then
            local a, b = line:match("^%s*ipx%s+(%d+)%s+(%d+)%s*$")
            if a then w, h = tonumber(a), tonumber(b) end
        elseif not line:match("^%s*%-%-") and not line:match("^%s*#") and line:match("%S") and #rows < h then
            local px = {}
            for k = 1, w do
                local t = line:sub(k * 2 - 1, k * 2)
                local v
                if t == "::" then
                    v = 254
                else
                    v = tonumber(t, 16)
                    if not (v and (v < 16 or (palette and palette[v]))) then v = 255 end
                end
                px[k] = char(v)
            end
            rows[#rows + 1] = concat(px)
        end
    end
    if not w or w < 1 or #rows == 0 then return nil end
    return { w = w, h = #rows, rows = rows }
end

function pui.loadIpx(path, palette)
    if not (fs and fs.exists(path)) then return nil end
    local h = fs.open(path, "r")
    if not h then return nil end
    local data = h.readAll()
    h.close()
    return pui.parseIpx(data, palette)
end

-- Obrazek zmniejszony k razy (kolor najczestszy w bloku k x k; cien
-- i przezroczystosc - przezroczyste).
function pui.minify(img, k)
    local w, h = floor(img.w / k), floor(img.h / k)
    local rows = {}
    for y = 0, h - 1 do
        local row = {}
        for x = 0, w - 1 do
            local cnt, best, bn, opaque = {}, 255, 0, 0
            for j = 0, k - 1 do
                local src = img.rows[y * k + j + 1]
                for i = 0, k - 1 do
                    local v = src and byte(src, x * k + i + 1) or 255
                    if v < 254 then
                        opaque = opaque + 1
                        local n = (cnt[v] or 0) + 1
                        cnt[v] = n
                        if n > bn then best, bn = v, n end
                    end
                end
            end
            row[x + 1] = (opaque * 2 >= k * k) and best or 255
        end
        rows[y + 1] = char(unpack(row))
    end
    return { w = w, h = h, rows = rows }
end

-- Obrazek powiekszony k razy (kazdy piksel - kwadrat k x k).
function pui.magnify(img, k)
    local rows = {}
    for y = 1, img.h do
        local src = img.rows[y]
        local t = {}
        for x = 1, img.w do t[x] = string.rep(src:sub(x, x), k) end
        local line = concat(t)
        for j = 1, k do rows[#rows + 1] = line end
    end
    return { w = img.w * k, h = img.h * k, rows = rows }
end

-- =====================================================================
-- Strefy klikniec (w pikselach)
-- =====================================================================
local Hitbox = {}
Hitbox.__index = Hitbox

function pui.hitbox() return setmetatable({ zones = {} }, Hitbox) end
function Hitbox:clear() self.zones = {} end

-- key - unikalny klucz strefy (podswietlenie pod kursorem), id - akcja.
function Hitbox:add(id, x, y, w, h, data, key)
    self.zones[#self.zones + 1] = { id = id, x = x, y = y, w = w, h = h, data = data, key = key or id }
end

-- Strefa pod punktem (pozniej dodane leza wyzej).
function Hitbox:test(x, y)
    for i = #self.zones, 1, -1 do
        local z = self.zones[i]
        if x >= z.x and x < z.x + z.w and y >= z.y and y < z.y + z.h then return z end
    end
end

-- =====================================================================
-- Kontrolki
-- =====================================================================
--[[ Kit: F - czcionka, pal - paleta, th - kolory (indeksy palety):
       text, sub, accent, accentText, danger, btn, btnText, btnHover,
       on, off, knob, seg, segSel, segText, field, fieldBorder, card,
       cardBorder, menu, menuBorder, menuSel, menuSelText, menuText,
       menuDisabled, menuSep, dialog ]]
local Kit = {}
Kit.__index = Kit

function pui.kit(F, pal, th) return setmetatable({ F = F, pal = pal, th = th }, Kit) end

Kit.BTN_H = 14

-- Przycisk (h = 14). style: nil, "primary", "danger". Zwraca szerokosc.
function Kit:button(S, x, y, label, style, w, hover, bg)
    local th, F = self.th, self.F
    local tw = F:width(label)
    w = w or tw + 16
    local fill, fg = th.btn, th.btnText
    if style == "primary" then
        fill, fg = th.accent, th.accentText
    elseif style == "danger" then
        fill, fg = th.danger, th.accentText
    end
    if hover then fill = self.pal:mix(fill, style and 15 or th.text, 0.12) end
    S:rrect(x, y + 1, w, self.BTN_H, 4, th.btnShadow or fill, self.pal, bg)
    S:rrect(x, y, w, self.BTN_H, 4, fill, self.pal, bg)
    S:text(F, x + floor((w - tw) / 2), y + 4, label, fg)
    return w
end

-- Przelacznik 24 x 14 (jak w iOS: zielony z galka po prawej = wlaczony).
function Kit:switch(S, x, y, on, bg)
    local th = self.th
    S:rrect(x, y, 24, 14, 7, on and th.on or th.off, self.pal, bg)
    local kx = on and x + 11 or x + 1
    S:disc(kx, y + 2, 12, self.pal:mix(on and th.on or th.off, 15, 0.25), self.pal)
    S:disc(kx, y + 1, 12, th.knob, self.pal)
end

-- Szerokosci segmentow (opts: { { id, label } ... }).
function Kit:segWidths(opts)
    local ws, total = {}, 0
    for i, o in ipairs(opts) do
        ws[i] = self.F:width(o.label) + 10
        total = total + ws[i]
    end
    return ws, total
end

-- Przycisk segmentowy (h = 14). Zwraca liste prostokatow segmentow.
function Kit:segmented(S, x, y, opts, cur, hover, bg)
    local th, F, pal = self.th, self.F, self.pal
    local ws, total = self:segWidths(opts)
    S:rrect(x, y, total, 14, 4, th.seg, pal, bg)
    local rects = {}
    local sx = x
    for i, o in ipairs(opts) do
        local w = ws[i]
        local sel = o.id == cur
        if sel then
            S:rrect(sx + 1, y + 2, w - 2, 12, 3, pal:mix(th.seg, 15, 0.12), pal)
            S:rrect(sx + 1, y + 1, w - 2, 12, 3, th.segSel, pal)
        elseif hover == o.id then
            S:rrect(sx + 1, y + 1, w - 2, 12, 3, pal:mix(th.seg, th.text, 0.08), pal)
        elseif i > 1 and opts[i - 1].id ~= cur then
            S:fill(sx, y + 4, 1, 6, pal:mix(th.seg, th.text, 0.18))
        end
        local tw = F:width(o.label, sel)
        S:text(F, sx + floor((w - tw) / 2), y + 4, o.label, th.segText, sel)
        rects[i] = { id = o.id, x = sx, y = y, w = w, h = 14 }
        sx = sx + w
    end
    return rects, total
end

-- Ptaszek (7 x 6) i strzalka ">" (4 x 5).
function Kit:check(S, x, y, c) S:symbol("check", x, y, c or self.th.accent) end
function Kit:chevron(S, x, y, c) S:symbol("chevR", x, y, c or self.th.sub) end

-- ---------------------------------------------------------------------
-- Pole tekstowe
-- ---------------------------------------------------------------------
local Field = {}
Field.__index = Field

-- opts: text, mask (true - haslo), placeholder.
function pui.field(opts)
    opts = opts or {}
    local f = setmetatable({ text = opts.text or "", mask = opts.mask, placeholder = opts.placeholder, off = 0 }, Field)
    f.pos = #f.text
    return f
end

-- poprzedni / nastepny poczatek znaku UTF-8
local function prevChar(s, i)
    i = i - 1
    while i > 0 and (byte(s, i) or 0) >= 0x80 and (byte(s, i) or 0) < 0xC0 do i = i - 1 end
    return max(0, i)
end
local function nextChar(s, i)
    i = i + 1
    while i < #s and (byte(s, i + 1) or 0) >= 0x80 and (byte(s, i + 1) or 0) < 0xC0 do i = i + 1 end
    return min(#s, i)
end

function Field:set(text)
    self.text = text or ""
    self.pos = #self.text
    self.off = 0
end

-- Pozycja kursora (piksele od poczatku tekstu) dla pozycji bajtu i.
function Field:caretX(F, i)
    if self.mask then
        local n = #F:each(self.text:sub(1, i))
        return n * 6
    end
    local prefix = self.text:sub(1, i)
    return prefix == "" and 0 or F:width(prefix) + 1
end

--[[ Rysuje pole (x, y, w; h = 16). focused - aktywne, blink - kursor
     widoczny. Kolory z kit.th: field, fieldBorder, accent, text, sub. ]]
function Field:draw(kit, S, x, y, w, focused, blink, bg)
    local th, F, pal = kit.th, kit.F, kit.pal
    local h = 16
    self.x, self.y, self.w, self.h = x, y, w, h
    if focused then
        S:rrect(x - 1, y - 1, w + 2, h + 2, 5, pal:mix(bg or th.card, th.accent, 0.45), pal, bg)
        S:box(x, y, w, h, 4, th.field, th.accent, pal)
    else
        S:box(x, y, w, h, 4, th.field, th.fieldBorder, pal, bg)
    end
    local inner = w - 12
    local cx = self:caretX(F, self.pos)
    if cx - self.off > inner then self.off = cx - inner end
    if cx - self.off < 0 then self.off = cx end
    local full = self:caretX(F, #self.text)
    if full - self.off < inner then self.off = max(0, full - inner) end
    local old = S:clip(x + 4, y + 2, w - 8, h - 4)
    local tx = x + 6 - self.off
    if self.text == "" and self.placeholder then
        -- jak w macOS: szary napis widac, dopoki nic nie wpisano (kursor przed nim)
        S:text(F, x + 6 + (focused and 2 or 0), y + 5, self.placeholder, th.sub)
    elseif self.mask then
        local n = #F:each(self.text)
        for i = 0, n - 1 do S:symbol("dot", tx + i * 6, y + 6, th.text) end
    else
        S:text(F, tx, y + 5, self.text, th.text)
    end
    if focused and blink then S:fill(tx + cx - (self.mask and 1 or 0), y + 3, 1, 10, th.accent) end
    S:unclip(old)
end

function Field:hit(mx, my)
    return self.x and mx >= self.x and mx < self.x + self.w and my >= self.y and my < self.y + self.h
end

-- Klikniecie w pole: kursor w najblizszym miejscu.
function Field:click(F, mx)
    local rel = mx - (self.x + 6) + self.off
    local best, bd = 0, math.huge
    local i = 0
    while true do
        local d = math.abs(self:caretX(F, i) - rel)
        if d < bd then best, bd = i, d end
        if i >= #self.text then break end
        i = nextChar(self.text, i)
    end
    self.pos = best
end

--[[ Zdarzenie klawiatury: zwraca "submit" (Enter), "tab", true (zmiana)
     albo nil (nie dotyczy pola). ]]
function Field:event(name, a)
    local s, p = self.text, self.pos
    if name == "char" then
        self.text = s:sub(1, p) .. a .. s:sub(p + 1)
        self.pos = p + #a
        return true
    elseif name == "paste" then
        a = tostring(a):gsub("[\r\n].*", "")
        self.text = s:sub(1, p) .. a .. s:sub(p + 1)
        self.pos = p + #a
        return true
    elseif name == "key" then
        if a == keys.enter or a == keys.numPadEnter then return "submit" end
        if a == keys.tab then return "tab" end
        if a == keys.backspace then
            if p > 0 then
                local q = prevChar(s, p)
                self.text, self.pos = s:sub(1, q) .. s:sub(p + 1), q
            end
            return true
        elseif a == keys.delete then
            if p < #s then self.text = s:sub(1, p) .. s:sub(nextChar(s, p) + 1) end
            return true
        elseif a == keys.left then
            self.pos = prevChar(s, p)
            return true
        elseif a == keys.right then
            self.pos = nextChar(s, p)
            return true
        elseif a == keys.home then
            self.pos = 0
            return true
        elseif a == keys["end"] then
            self.pos = #s
            return true
        end
    end
    return nil
end

-- ---------------------------------------------------------------------
-- Okna modalne (menu, dialog). app: { S = powierzchnia, render() -
-- rysuje tlo (strone) w S, present() - wysyla S na ekran }.
-- ---------------------------------------------------------------------

--[[ Menu podreczne w punkcie (x, y) powierzchni. items: { label = ...,
     disabled = true, checked = true, hint = "Ctrl+S" } albo "-" (separator).
     opts.nav - strzalki lewo/prawo zamykaja menu i zwracaja "prev"/"next"
     (pasek menu); opts.sel - pozycja zaznaczona na starcie.
     Zwraca indeks wybranej pozycji albo nil. ]]
function Kit:menu(app, x, y, items, opts)
    opts = opts or {}
    local th, F, pal = self.th, self.F, self.pal
    local S = app.S
    local ROW, SEP = 15, 7
    local w, h = 60, 8
    local anyCheck, hintW = false, 0
    for _, it in ipairs(items) do
        if it == "-" then
            h = h + SEP
        else
            if it.hint then hintW = max(hintW, F:width(it.hint) + 14) end
            w = max(w, F:width(it.label) + 34)
            h = h + ROW
            if it.checked then anyCheck = true end
        end
    end
    w = w + hintW
    w = min(w, S.w - 4)
    if x + w > S.w - 2 then x = max(2, S.w - 2 - w) end
    if y + h > S.h - 2 then y = max(2, min(S.h - 2 - h, y - h - 16)) end
    local base = S:snapshot()
    local sel = opts.sel
    local rows = {}

    local function selectable(i)
        local it = items[i]
        return it and it ~= "-" and not it.disabled
    end
    local function draw()
        S:restore(base)
        S:shadow(x, y, w, h, 6, pal, 1.3)
        S:box(x, y, w, h, 6, th.menu, th.menuBorder, pal)
        local yy = y + 4
        for i, it in ipairs(items) do
            if it == "-" then
                S:fill(x + 8, yy + 3, w - 16, 1, th.menuSep)
                yy = yy + SEP
            else
                local on = sel == i
                if on then S:rrect(x + 4, yy, w - 8, ROW, 4, th.menuSel, pal) end
                local fg = it.disabled and th.menuDisabled or (on and th.menuSelText or th.menuText)
                if it.checked then S:symbol("check", x + 9, yy + 4, on and th.menuSelText or th.accent) end
                S:text(F, x + (anyCheck and 21 or 12), yy + 4, F:fit(it.label, w - 30 - hintW), fg)
                if it.hint then
                    S:text(F, x + w - 12 - F:width(it.hint), yy + 4, it.hint,
                        it.disabled and th.menuDisabled or (on and th.menuSelText or th.sub))
                end
                rows[i] = { yy, yy + ROW - 1 }
                yy = yy + ROW
            end
        end
        app.present()
    end
    local function itemAt(mx, my)
        if mx < x or mx >= x + w then return nil end
        for i, r in pairs(rows) do
            if my >= r[1] and my <= r[2] then return i end
        end
    end

    draw()
    while true do
        local ev = { os.pullEvent() }
        local name = ev[1]
        if name == "mouse_move" or name == "mouse_drag" then
            local i = itemAt(ev[3], ev[4])
            if not selectable(i) then i = nil end
            if i ~= sel then
                sel = i
                draw()
            end
        elseif name == "mouse_click" then
            local inside = ev[3] >= x and ev[3] < x + w and ev[4] >= y and ev[4] < y + h
            if not inside then
                S:restore(base)
                return nil
            end
            local i = itemAt(ev[3], ev[4])
            if selectable(i) then
                S:restore(base)
                return i
            end
        elseif name == "key" then
            local k = ev[2]
            if k == keys.up or k == keys.down then
                local step = k == keys.up and -1 or 1
                local i = sel or (step == 1 and 0 or #items + 1)
                for _ = 1, #items do
                    i = i + step
                    if i < 1 then i = #items elseif i > #items then i = 1 end
                    if selectable(i) then break end
                end
                if selectable(i) then sel = i end
                draw()
            elseif (k == keys.enter or k == keys.numPadEnter) and sel then
                S:restore(base)
                return sel
            elseif k == keys.backspace or k == keys.tab then
                S:restore(base)
                return nil
            elseif opts.nav and (k == keys.left or k == keys.right) then
                S:restore(base)
                return k == keys.left and "prev" or "next"
            end
        elseif name == "term_resize" or (name == "iskra_focus" and not ev[2]) then
            return nil
        elseif app.onEvent and app.onEvent(ev) then
            app.render()
            base = S:snapshot()
            draw()
        end
    end
end

--[[ Okno dialogowe na srodku (tlo przyciemnione). spec: title, text,
     buttons (lista etykiet, pierwszy - glowny), input (pole tekstowe),
     mask (haslo), default, danger (glowny przycisk czerwony),
     keys ({ [klawisz] = indeks }), timeout (s; po nim wynik
     timeoutButton, domyslnie ostatni przycisk) i tick(zostalo) - nowy
     tekst co sekunde. Zwraca indeks przycisku (albo nil) i wpisany tekst.
     app.onResize() (jesli jest) - po zmianie rozmiaru okna. ]]
function Kit:dialog(app, spec)
    local th, F, pal = self.th, self.F, self.pal
    local S = app.S
    local buttons = spec.buttons or { "OK" }
    local field = spec.input and pui.field { text = spec.default, mask = spec.mask } or nil
    local hover, blink, timer = nil, true, nil
    local left, tick = spec.timeout, nil
    local dimMap = {}
    local base, geo

    local function layout()
        app.render()
        S:map(0, 0, S.w, S.h, dimMap, function(v) return pal:mix(v, 15, 0.38) end)
        base = S:snapshot()
        local w = min(S.w - 16, 230)
        local bw = 0
        for _, b in ipairs(buttons) do bw = bw + F:width(b) + 16 + 6 end
        w = max(min(S.w - 8, bw + 24), w)
        local lines = F:wrap(spec.text or "", w - 28)
        local h = 14 + 7 + 8 + #lines * 10 + (field and 22 or 0) + 8 + 14 + 12
        local maxLines = floor((S.h - 8 - (h - #lines * 10)) / 10)
        while #lines > max(1, maxLines) do table.remove(lines) end
        h = 14 + 7 + 8 + #lines * 10 + (field and 22 or 0) + 8 + 14 + 12
        geo = { x = floor((S.w - w) / 2), y = max(2, floor((S.h - h) / 2)), w = w, h = h, lines = lines }
    end

    local function draw()
        S:restore(base)
        local g = geo
        local x, y, w, h = g.x, g.y, g.w, g.h
        S:shadow(x, y, w, h, 8, pal, 1.6)
        S:box(x, y, w, h, 8, th.dialog or th.card, th.menuBorder, pal)
        local ty = y + 14
        S:text(F, x + 14, ty, F:fit(spec.title or "", w - 28, true), th.text, true)
        ty = ty + 7 + 8
        for _, l in ipairs(g.lines) do
            S:text(F, x + 14, ty, l, th.sub)
            ty = ty + 10
        end
        if field then
            ty = ty + 2
            field:draw(self, S, x + 14, ty, w - 28, true, blink, th.dialog or th.card)
            ty = ty + 20
        end
        local by = y + h - 12 - 14
        local bx = x + w - 14
        g.btns = {}
        for i = #buttons, 1, -1 do
            local label = buttons[i]
            local bw = F:width(label) + 16
            bx = bx - bw
            local style = (i == 1) and (spec.danger and "danger" or "primary") or nil
            self:button(S, bx, by, label, style, bw, hover == i, th.dialog or th.card)
            g.btns[i] = { bx, by, bw, 14 }
            bx = bx - 6
        end
        app.present()
    end

    local function btnAt(mx, my)
        for i, r in pairs(geo.btns or {}) do
            if mx >= r[1] and mx < r[1] + r[3] and my >= r[2] and my < r[2] + r[4] then return i end
        end
    end

    local function finish(i)
        if timer then os.cancelTimer(timer) end
        if tick then os.cancelTimer(tick) end
        app.render()
        app.present()
        return i, field and field.text or nil
    end

    if left and spec.tick then spec.text = spec.tick(left) end
    layout()
    if field then timer = os.startTimer(0.5) end
    if left then tick = os.startTimer(1) end
    draw()
    while true do
        local ev = { os.pullEvent() }
        local name = ev[1]
        if name == "mouse_click" then
            local i = btnAt(ev[3], ev[4])
            if i then return finish(i) end
            if field and field:hit(ev[3], ev[4]) then
                field:click(F, ev[3])
                blink = true
                draw()
            end
        elseif name == "mouse_move" then
            local i = btnAt(ev[3], ev[4])
            if i ~= hover then
                hover = i
                draw()
            end
        elseif name == "timer" and ev[2] == timer then
            blink = not blink
            timer = os.startTimer(0.5)
            draw()
        elseif name == "timer" and ev[2] == tick then
            left = left - 1
            if left <= 0 then return finish(spec.timeoutButton or #buttons) end
            tick = os.startTimer(1)
            if spec.tick then
                spec.text = spec.tick(left)
                layout()
            end
            draw()
        elseif name == "key" and not field then
            if ev[2] == keys.enter or ev[2] == keys.numPadEnter then return finish(1) end
            if spec.keys and spec.keys[ev[2]] then return finish(spec.keys[ev[2]]) end
            if ev[2] == keys.backspace and #buttons > 1 then return finish(#buttons) end
        elseif field and (name == "key" or name == "char" or name == "paste") then
            local r = field:event(name, ev[2])
            if r == "submit" then return finish(1) end
            if r then
                blink = true
                draw()
            end
        elseif name == "term_resize" then
            if app.onResize then app.onResize() end
            dimMap = {}
            layout()
            draw()
        elseif app.onEvent and app.onEvent(ev) then
            dimMap = {}
            layout()
            draw()
        end
    end
end

function Kit:alert(app, title, text)
    self:dialog(app, { title = title, text = text, buttons = { "OK" } })
end

function Kit:confirm(app, title, text, yes, no, danger)
    local r = self:dialog(app, {
        title = title, text = text, buttons = { yes or "Tak", no or "Nie" }, danger = danger,
        keys = { [keys.t] = 1, [keys.y] = 1, [keys.n] = 2 },
    })
    return r == 1
end

-- Zwraca wpisany tekst albo nil (anulowano).
function Kit:prompt(app, title, text, default, mask)
    local r, v = self:dialog(app, {
        title = title, text = text, buttons = { "OK", "Anuluj" }, input = true, default = default, mask = mask,
    })
    if r == 1 then return v end
    return nil
end

return pui
