--[[
  Iskra OS - ekran logowania (proces systemowy, dziala jako root)

  Uruchamiany przez pulpit na calym ekranie, gdy nikt nie jest zalogowany,
  po zablokowaniu ekranu albo przy przelaczaniu uzytkownika.
  Argumenty: tryb ("login" | "lock" | "switch"), wybrany uzytkownik.

  Wersja graficzna (CraftOS-PC, tryb 256 kolorow): tapeta konta
  w pelnej rozdzielczosci (przyciemniona), duzy wygladzony zegar z data,
  okragly awatar, polprzezroczyste pole hasla, lista kont w lewym dolnym
  rogu i przyciski zasilania w prawym. Bez trybu graficznego dziala
  system/login_tui.lua (tekstowy).

  Gdy w systemie nie ma jeszcze zadnego konta (np. pliki skopiowano
  recznie zamiast uzyc instalatora), pokazuje formularz pierwszego
  uruchomienia: konto uzytkownika + haslo roota.
]]

local mode, preselect = ...
local ENV = _ENV or getfenv(1)

if not (term.setGraphicsMode and sys.pixel and sys.pixel() and sys.wallpaperRows) then
    local fn = assert(loadfile(fs.combine(iskra.root, "system/login_tui.lua"), nil, ENV))
    return fn(mode, preselect)
end

local ROOT = iskra.root
local pui = dofile(fs.combine(ROOT, "lib/pui.lua"))
local F = pui.font(dofile(fs.combine(ROOT, "lib/font.lua")))
local floor, min, max, sqrt, abs = math.floor, math.min, math.max, math.sqrt, math.abs
local byte = string.byte

local out = term.current()
out.setGraphicsMode(2)
local PW, PH = out.getSize(true)
local S = pui.surface(PW, PH, 15)
local pal = pui.palette(16, 205, function(i, hex) out.setPaletteColor(i, hex) end)
local hb = pui.hitbox()

local function clamp(v, lo, hi)
    if hi < lo then return lo end
    return v < lo and lo or (v > hi and hi or v)
end

-- ---------------------------------------------------------------------
-- Stan
-- ---------------------------------------------------------------------
local accounts, sel, listTop = {}, 1, 1
local message, messageKind = nil, "err"
local setup = not sys.hasAccounts()
local fields, focus = {}, 1
local hover = nil
local blink = true

local function loadAccounts()
    accounts = sys.accounts()
    sel = 1
    for i, a in ipairs(accounts) do
        if a.name == preselect then sel = i end
    end
end

local function newFields()
    if setup then
        fields = {
            { id = "user", label = "Nazwa konta", f = pui.field {} },
            { id = "pw", label = "Hasło", f = pui.field { mask = true } },
            { id = "pw2", label = "Powtórz hasło", f = pui.field { mask = true } },
            { id = "root", label = "Hasło roota", f = pui.field { mask = true } },
            { id = "root2", label = "Powtórz", f = pui.field { mask = true } },
        }
    else
        fields = { { id = "pw", label = "Hasło", f = pui.field { mask = true } } }
    end
    focus = 1
end

local function value(id)
    for _, fl in ipairs(fields) do
        if fl.id == id then return fl.f.text end
    end
    return ""
end

local function setValue(id, v)
    for i, fl in ipairs(fields) do
        if fl.id == id then
            fl.f:set(v)
            return i
        end
    end
end

-- ---------------------------------------------------------------------
-- Kolory: tapeta i warstwy nad nia (kazdy kolor tapety ma swoja jasniejsza
-- / ciemniejsza wersje - polprzezroczyste elementy bez mieszania pikseli)
-- ---------------------------------------------------------------------
local C = {}
local DIM, SHADE, GLASS_A, WHITE1, WHITE2
local src = {}           -- kolory tapety (0-15) kazdego piksela ekranu
local srcKey = nil

local function rgb(hex) return pui.split(hex) end
local function pack(r, g, b)
    return clamp(floor(r + 0.5), 0, 255) * 65536 + clamp(floor(g + 0.5), 0, 255) * 256 + clamp(floor(b + 0.5), 0, 255)
end

-- tabela: kolor tapety -> kolor palety po przeksztalceniu fn(r, g, b)
local function tone(fn)
    return setmetatable({}, { __index = function(t, v)
        local r, g, b = rgb(pui.SYSTEM[v] or 0)
        local c = pal:color(pack(fn(r, g, b)))
        t[v] = c
        return c
    end })
end

local function dimRGB(r, g, b) return r * 0.6, g * 0.6, b * 0.64 end
local function toward(r, g, b, R, G, B, t) return r + (R - r) * t, g + (G - g) * t, b + (B - b) * t end

local function resetColors()
    pal:reset()
    DIM = tone(dimRGB)
    SHADE = tone(function(r, g, b) r, g, b = dimRGB(r, g, b) return r * 0.55, g * 0.55, b * 0.58 end)
    GLASS_A = tone(function(r, g, b) r, g, b = dimRGB(r, g, b) return toward(r, g, b, 12, 12, 16, 0.28) end)
    WHITE1 = tone(function(r, g, b) r, g, b = dimRGB(r, g, b) return toward(r, g, b, 255, 255, 255, 0.36) end)
    WHITE2 = tone(function(r, g, b) r, g, b = dimRGB(r, g, b) return toward(r, g, b, 255, 255, 255, 0.7) end)
    C.text = pal:color(0xFFFFFF)
    C.sub = pal:color(0xE2E2E8)
    C.muted = pal:color(0xB9B9C2)
    C.accent = pal:color(0x0A84FF)
    C.accentHi = pal:color(0x3D9DFF)
    C.danger = pal:color(0xFF453A)
    C.ok = pal:color(0x30D158)
    C.dark = pal:color(0x1C1C1E)
end

-- Tapeta wybranego konta (wiersze z pulpitu) -> src.
local function loadBackground()
    local a = accounts[sel]
    local name = (not setup and a) and a.name or ""
    local key = name .. "|" .. PW .. "x" .. PH
    if key == srcKey then return end
    srcKey = key
    resetColors()
    local rows = sys.wallpaperRows(name) or {}
    src = {}
    local k = 0
    for y = 1, PH do
        local row = rows[y] or ""
        for x = 1, PW do
            k = k + 1
            local v = byte(row, x) or 15
            src[k] = v < 16 and v or 15
        end
    end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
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

-- Polprzezroczysty prostokat z zaokraglonymi rogami: piksele tapety pod
-- spodem w wersji map (brzeg rogu - amap). r = h/2 -> pigulka / kolo.
local function layer(x, y, w, h, r, map, amap)
    r = max(0, min(r, floor(h / 2), floor(w / 2)))
    local cc = r > 0 and cornerCov(r)
    local px = S.px
    for j = 0, h - 1 do
        local yy = y + j
        if yy >= 0 and yy < PH then
            local cy = r > 0 and ((j < r and j) or (j >= h - r and h - 1 - j)) or nil
            local b = yy * PW + 1
            for i = 0, w - 1 do
                local xx = x + i
                if xx >= 0 and xx < PW then
                    local c = 16
                    if cy then
                        local cx = (i < r and i) or (i >= w - r and w - 1 - i) or nil
                        if cx then c = cc[cy][cx] end
                    end
                    local k = b + xx
                    if c >= 11 then
                        px[k] = map[src[k]]
                    elseif c >= 5 then
                        px[k] = amap[src[k]]
                    end
                end
            end
        end
    end
end

-- Szklo: zaokraglony prostokat w usrednionym kolorze tapety pod spodem
-- (jak mocno rozmyte szklo), rozjasnionym ("frost", "frostHi") albo
-- przyciemnionym ("glass"). Zwraca kolor.
local GLASS = { frost = { 255, 0.24 }, frostHi = { 255, 0.36 }, glass = { 14, 0.5 } }
local function quant(v) return floor(v / 6 + 0.5) * 6 end
local function glass(x, y, w, h, r, kind)
    local sr, sg, sb, n = 0, 0, 0, 0
    for yy = max(0, y), min(PH - 1, y + h - 1), 2 do
        local base = yy * PW + 1
        for xx = max(0, x), min(PW - 1, x + w - 1), 2 do
            local cr, cg, cb = rgb(pui.SYSTEM[src[base + xx]] or 0)
            sr, sg, sb, n = sr + cr, sg + cg, sb + cb, n + 1
        end
    end
    if n > 0 then sr, sg, sb = dimRGB(sr / n, sg / n, sb / n) end
    local g = GLASS[kind] or GLASS.frost
    local cr, cg, cb = toward(sr, sg, sb, g[1], g[1], g[1] + (kind == "glass" and 4 or 0), g[2])
    local c = pal:color(pack(quant(cr), quant(cg), quant(cb)))
    S:rrect(x, y, w, h, r, c, pal)
    return c
end

-- Napis z cieniem (czytelny na kazdej tapecie).
local function text(x, y, s, c, bold)
    local gl = F:each(s)
    local px = S.px
    local cx = x
    for n = 1, #gl do
        local pts = gl[n].pts
        for p = 1, #pts, 2 do
            for d = 0, bold and 1 or 0 do
                local xx, yy = cx + pts[p] + 1 + d, y + pts[p + 1] + 1
                if xx >= 0 and xx < PW and yy >= 0 and yy < PH then
                    local k = yy * PW + xx + 1
                    px[k] = SHADE[src[k]]
                end
            end
        end
        cx = cx + gl[n].w + 1 + (bold and 1 or 0)
    end
    return S:text(F, x, y, s, c, bold)
end

local function center(y, s, c, bold)
    return text(floor((PW - F:width(s, bold)) / 2), y, s, c, bold)
end

-- Znak czcionki powiekszony k razy (litera na awatarze).
local function bigChar(ch, x, y, k, c)
    local gl = F:each(ch)
    local g = gl[1]
    if not g then return end
    local pts = g.pts
    for p = 1, #pts, 2 do S:fill(x + pts[p] * k, y + pts[p + 1] * k, k, k, c) end
end

-- ---------------------------------------------------------------------
-- Zegar: cyfry z linii i lukow (wygladzone), w polu 10 x 16 jednostek
-- ---------------------------------------------------------------------
local function arc(pts, cx, cy, rx, ry, a0, a1, n)
    for i = 0, n do
        local a = math.rad(a0 + (a1 - a0) * i / n)
        pts[#pts + 1] = { cx + rx * math.cos(a), cy + ry * math.sin(a) }
    end
    return pts
end
local function poly(...)
    local t, a = {}, { ... }
    for i = 1, #a, 2 do t[#t + 1] = { a[i], a[i + 1] } end
    return t
end
local function join(a, b)
    for _, p in ipairs(b) do a[#a + 1] = p end
    return a
end

local GLYPH = {
    ["0"] = { arc({}, 5, 8, 4, 7, 0, 360, 36) },
    ["1"] = { poly(2.4, 3.9, 5.8, 1, 5.8, 15) },
    ["2"] = { join(arc({}, 5, 4.9, 3.9, 3.9, 192, 385, 18), poly(1.1, 15, 9.1, 15)) },
    ["3"] = { arc({}, 4.9, 4.4, 3.7, 3.4, 205, 450, 18), arc({}, 4.9, 11.3, 4.1, 3.7, 270, 515, 20) },
    ["4"] = { poly(7.2, 15, 7.2, 1, 1, 10.6, 9.4, 10.6) },
    ["5"] = { poly(8.6, 1, 2.3, 1, 1.9, 7.5), arc({}, 5, 10.6, 4, 4.4, 222, 515, 20) },
    ["6"] = { arc({}, 5, 10.7, 4, 4.3, 0, 360, 30), arc({}, 7.2, 10.5, 6.2, 9.5, 180, 258, 14) },
    ["7"] = { poly(1, 1, 9, 1, 3.8, 15) },
    ["8"] = { arc({}, 5, 4.3, 3.4, 3.3, 0, 360, 26), arc({}, 5, 11.1, 4, 3.9, 0, 360, 30) },
    ["9"] = { arc({}, 5, 5.3, 4, 4.3, 0, 360, 30), arc({}, 2.8, 5.5, 6.2, 9.5, 0, 78, 14) },
    [":"] = { { { 2, 5.6 } }, { { 2, 11.4 } } },
}
local ADV = { [":"] = 4.2 }       -- szerokosc znaku (reszta: 10)
local GAP = 1.6                    -- odstep miedzy znakami

local function segDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = 0
    if l2 > 0 then t = clamp(((px - ax) * dx + (py - ay) * dy) / l2, 0, 1) end
    local ex, ey = px - (ax + dx * t), py - (ay + dy * t)
    return sqrt(ex * ex + ey * ey)
end

-- pokrycie pikseli znaku przy skali k (piksele na jednostke): 0-3
local glyphCache = {}
local function glyphCov(ch, k)
    local key = ch .. "@" .. k
    local g = glyphCache[key]
    if g then return g end
    local strokes = GLYPH[ch]
    local adv = ADV[ch] or 10
    local hw = ch == ":" and 1.35 or 1.0     -- polowa grubosci kreski
    local w, h = math.ceil((adv + 1) * k), math.ceil(17 * k)
    local cov = {}
    for j = 0, h - 1 do
        for i = 0, w - 1 do
            local ux, uy = (i + 0.5) / k - 0.5, (j + 0.5) / k - 0.5
            local d = math.huge
            for _, pl in ipairs(strokes) do
                if #pl == 1 then
                    local dx, dy = ux - pl[1][1], uy - pl[1][2]
                    d = min(d, sqrt(dx * dx + dy * dy))
                else
                    for p = 1, #pl - 1 do
                        local a, b = pl[p], pl[p + 1]
                        d = min(d, segDist(ux, uy, a[1], a[2], b[1], b[2]))
                    end
                end
            end
            local c = clamp((hw - d) * k + 0.5, 0, 1)
            local lv = c >= 0.8 and 3 or (c >= 0.5 and 2 or (c >= 0.2 and 1 or 0))
            if lv > 0 then cov[j * w + i + 1] = lv end
        end
    end
    g = { w = w, h = h, cov = cov }
    glyphCache[key] = g
    return g
end

local function clockWidth(s, k)
    local w = 0
    for i = 1, #s do w = w + ((ADV[s:sub(i, i)] or 10) + GAP) * k end
    return floor(w - GAP * k)
end

-- Napis zegara (cyfry i dwukropek) od (x, y), wysokosc 16 * k pikseli.
local function clock(s, x, y, k)
    local px = S.px
    local cx = x
    for n = 1, #s do
        local ch = s:sub(n, n)
        local g = glyphCov(ch, k)
        local ox = floor(cx + 0.5)
        -- cien (przesuniety o 1-2 px), potem znak
        for pass = 1, 2 do
            local dx, dy = pass == 1 and 1 or 0, pass == 1 and 2 or 0
            for j = 0, g.h - 1 do
                local yy = y + j + dy
                if yy >= 0 and yy < PH then
                    for i = 0, g.w - 1 do
                        local lv = g.cov[j * g.w + i + 1]
                        local xx = ox + i + dx
                        if lv and xx >= 0 and xx < PW then
                            local kk = yy * PW + xx + 1
                            if pass == 1 then
                                if lv >= 2 then px[kk] = SHADE[src[kk]] end
                            elseif lv == 3 then
                                px[kk] = C.text
                            elseif lv == 2 then
                                px[kk] = WHITE2[src[kk]]
                            else
                                px[kk] = WHITE1[src[kk]]
                            end
                        end
                    end
                end
            end
        end
        cx = cx + ((ADV[ch] or 10) + GAP) * k
    end
end

-- ---------------------------------------------------------------------
-- Elementy ekranu
-- ---------------------------------------------------------------------
local DAYS = { "niedziela", "poniedziałek", "wtorek", "środa", "czwartek", "piątek", "sobota" }
local MONTHS = { "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
    "września", "października", "listopada", "grudnia" }
local AVATAR = { 0x0A84FF, 0xBF5AF2, 0x32ADE6, 0x30D158, 0xFF9F0A, 0xFF453A, 0xFF375F, 0xAC8E68 }

local function avatarColor(name)
    local n = 0
    for i = 1, #name do n = n + byte(name, i) end
    return pal:color(AVATAR[n % #AVATAR + 1])
end

local function avatar(x, y, d, name)
    -- cien pod kolem, kolo, inicjal
    layer(x + 1, y + 2, d, d, floor(d / 2), SHADE, GLASS_A)
    S:disc(x, y, d, avatarColor(name), pal)
    local ch = (name:sub(1, 1) or "?"):upper()
    local k = d >= 30 and 2 or 1
    local g = F:each(ch)[1]
    local cw = g and g.w or 5
    if k == 1 then
        S:text(F, x + floor((d - F:width(ch, true)) / 2), y + floor((d - 7) / 2), ch, C.text, true)
    else
        bigChar(ch, x + floor((d - cw * k) / 2), y + floor((d - 7 * k) / 2), k, C.text)
    end
end

-- Pole tekstowe (polprzezroczysta pigulka). arrow - przycisk "zaloguj" w polu.
local function field(fl, x, y, w, h, focused, placeholder, arrow)
    local f = fl.f
    local fc = glass(x, y, w, h, floor(h / 2), focused and "frostHi" or "frost")
    local tx0 = x + 9
    local inner = w - 18 - (arrow and h - 2 or 0)
    local cx = f:caretX(F, f.pos)
    if cx - f.off > inner then f.off = cx - inner end
    if cx - f.off < 0 then f.off = cx end
    local full = f:caretX(F, #f.text)
    if full - f.off < inner then f.off = max(0, full - inner) end
    local old = S:clip(x + 5, y, inner + 6, h)
    local tx = tx0 - f.off
    local ty = y + floor((h - 7) / 2)
    if f.text == "" and placeholder then
        S:text(F, tx0 + (focused and 3 or 0), ty, placeholder, C.muted)
    elseif f.mask then
        local n = #F:each(f.text)
        for i = 0, n - 1 do S:symbol("dot", tx + i * 6, y + floor((h - 4) / 2), C.text) end
    else
        S:text(F, tx, ty, f.text, C.text)
    end
    if focused and blink then S:fill(tx + cx - (f.mask and 1 or 0), y + 4, 1, h - 8, C.text) end
    S:unclip(old)
    -- Field:click liczy od self.x + 6
    f.x, f.y, f.w, f.h = tx0 - 6, y, w, h
    hb:add("field", x, y, w - (arrow and h or 0), h, fl)
    if arrow then
        local d = h - 4
        local ax, ay = x + w - d - 2, y + 2
        local on = hover == "go"
        S:disc(ax, ay, d, (f.text ~= "" or on) and (on and C.accentHi or C.accent) or pal:mix(fc, C.text, 0.22), pal)
        local sym = pui.SYMBOLS.arrowR
        S:symbol("arrowR", ax + floor((d - sym.w) / 2), ay + floor((d - sym.h) / 2), C.text)
        hb:add("go", ax - 1, ay - 1, d + 2, d + 2)
    end
end

-- Przycisk okragly z symbolem (zasilanie).
local function roundButton(id, x, y, d, sym, tip)
    local on = hover == id
    glass(x, y, d, d, floor(d / 2), on and "frostHi" or "frost")
    local s = pui.SYMBOLS[sym]
    S:symbol(sym, x + floor((d - s.w) / 2), y + floor((d - s.h) / 2), C.text)
    hb:add(id, x, y, d, d)
    return on and tip
end

local function messageLine(y, maxW)
    if message then
        local m = F:fit(message, max(20, maxW - 16))
        local w = F:width(m) + 16
        local x = floor((PW - w) / 2)
        if messageKind == "info" then
            glass(x, y - 4, w, 15, 7, "glass")
        else
            S:rrect(x, y - 4, w, 15, 7, messageKind == "ok" and C.ok or C.danger, pal)
        end
        S:text(F, x + 8, y, m, C.text)
    end
end

local function dateText()
    local t = os.date("*t")
    return DAYS[t.wday] .. ", " .. t.day .. " " .. MONTHS[t.month]
end

-- Konta: lista w lewym dolnym rogu (wybrane - podswietlone).
local function drawAccounts(maxW)
    if setup or #accounts < 2 then return 0 end
    local rowH = 18
    local fit = max(1, floor((PH * 0.45) / rowH))
    local n = min(#accounts, fit)
    if sel < listTop then listTop = sel end
    if sel > listTop + n - 1 then listTop = sel - n + 1 end
    listTop = clamp(listTop, 1, #accounts - n + 1)
    local w = 0
    for i = listTop, listTop + n - 1 do
        w = max(w, F:width(accounts[i].name) + (accounts[i].loggedIn and 10 or 0))
    end
    w = min(maxW, w + 14 + 8 + 12)
    local y = PH - 8 - n * rowH
    for i = listTop, listTop + n - 1 do
        local a = accounts[i]
        local on = i == sel
        local key = "acc" .. i
        if on then
            glass(6, y, w, rowH - 2, 8, "frostHi")
        elseif hover == key then
            glass(6, y, w, rowH - 2, 8, "frost")
        end
        S:disc(10, y + 2, 12, avatarColor(a.name), pal)
        local ch = a.name:sub(1, 1):upper()
        S:text(F, 10 + floor((12 - F:width(ch)) / 2), y + 5, ch, C.text)
        local nx = text(28, y + 5, F:fit(a.name, w - 34 - (a.loggedIn and 10 or 0)), C.text)
        if a.loggedIn then S:disc(nx + 3, y + 6, 5, C.ok, pal) end
        hb:add("user", 6, y, w, rowH - 2, i, key)
        y = y + rowH
    end
    return w + 6
end

-- Czy prostokaty sie przecinaja (a - {x, y, w, h}).
local function overlaps(a, x, y, w, h)
    return a and x < a.x + a.w and x + w > a.x and y < a.y + a.h and y + h > a.y
end

-- Rozmiar i polozenie przyciskow zasilania: na waskim ekranie w dwoch
-- dolnych rogach, na szerokim - obok siebie po prawej.
local function powerLayout(narrow)
    local d = narrow and 16 or 18
    local y = PH - 8 - d
    if narrow then return d, y, 8, PW - 8 - d end
    return d, y, PW - 8 - 2 * d - 6, PW - 8 - d
end

-- card - prostokat karty (pierwsze uruchomienie), ktorego nie zaslaniamy.
local function drawCorners(card, narrow)
    -- u gory po prawej: numer i etykieta komputera
    local label = os.getComputerLabel()
    local id = "#" .. os.getComputerID() .. (label and (" " .. label) or "")
    local iw = F:width(id)
    if not overlaps(card, PW - iw - 8, 6, iw, 8) then text(PW - iw - 8, 6, id, C.muted) end
    -- zasilanie
    local d, y, rx, sx = powerLayout(narrow)
    if overlaps(card, min(rx, sx), y, max(rx, sx) + d - min(rx, sx), d) then return end
    local tip = roundButton("reboot", rx, y, d, "refresh", "Uruchom ponownie")
    tip = roundButton("shutdown", sx, y, d, "power", "Wyłącz") or tip
    if tip and not narrow then text(rx - 8 - F:width(tip), y + floor((d - 7) / 2), tip, C.sub) end
end

local function drawLogin(left, narrow)
    local a = accounts[sel]
    -- zegar i data u gory
    local k = clamp(floor(PH * 0.2 / 16 * 4 + 0.5) / 4, 1.25, 4)
    local dateY = clamp(floor(PH * 0.07), 6, 30)
    local date = dateText()
    if F:width(date, true) > PW - 16 then
        local t = os.date("*t")
        date = DAYS[t.wday]:sub(1, 3) .. ", " .. t.day .. "." .. ("%02d"):format(t.month)
    end
    center(dateY, date, C.sub, true)
    local now = os.date("%H:%M")
    local clockY = dateY + 12
    clock(now, floor((PW - clockWidth(now, k)) / 2), clockY, k)
    local clockBottom = clockY + floor(16 * k) + 4
    -- konto, pole hasla, podpowiedz - w dolnej czesci ekranu
    local d = PH >= 150 and 34 or 24
    local fh = 18
    local blockH = d + 6 + 8 + 6 + fh + 9 + 8
    local y = PH - blockH - clamp(floor(PH * 0.08), 6, 40)
    if y < clockBottom then y = max(clockBottom, PH - blockH - 4) end
    if not a then
        center(y + floor(d / 2), "Brak kont", C.text, true)
        return
    end
    local ax = floor((PW - d) / 2)
    avatar(ax, y, d, a.name)
    -- waski ekran: zmiana konta strzalkami obok awatara
    if left == 0 and #accounts > 1 then
        local cy = y + floor((d - 9) / 2)
        if sel > 1 then
            glass(ax - 24, cy - 3, 15, 15, 7, hover == "prev" and "frostHi" or "frost")
            S:symbol("chevL", ax - 24 + 5, cy + 2, C.text)
            hb:add("prev", ax - 26, cy - 5, 19, 19)
        end
        if sel < #accounts then
            glass(ax + d + 9, cy - 3, 15, 15, 7, hover == "next" and "frostHi" or "frost")
            S:symbol("chevR", ax + d + 9 + 6, cy + 2, C.text)
            hb:add("next", ax + d + 7, cy - 5, 19, 19)
        end
    end
    y = y + d + 6
    center(y, F:fit(a.name, PW - 40, true), C.text, true)
    y = y + 8 + 6
    local fw = clamp(floor(PW * 0.42), 110, 190)
    local fx = floor((PW - fw) / 2)
    field(fields[1], fx, y, fw, fh, true, "Hasło", true)
    y = y + fh + 9
    -- tekst pod polem nie wchodzi na liste kont ani przyciski zasilania
    local pd, py, prx = powerLayout(narrow)
    local side = 8
    if y + 8 > py - 2 then side = narrow and (prx + pd + 6) or (PW - prx + 6) end
    side = max(side, left + 8)
    if message then
        messageLine(y, PW - 2 * side)
    else
        local hint
        if mode == "lock" and a.name == preselect then
            hint = "Ekran zablokowany"
        elseif a.loggedIn then
            hint = "Zalogowano - Enter wraca do sesji"
        else
            hint = "Enter - zaloguj"
        end
        center(y, F:fit(hint, PW - 2 * side), C.muted)
    end
end

local function drawSetup()
    local rowH = PH >= 190 and 22 or 19
    local cw = min(PW - 12, 260)
    local labelW = 80
    local ch = 8 + 10 + 12 + #fields * rowH + 4 + 16 + 10
    local cx = floor((PW - cw) / 2)
    local cy = max(4, floor((PH - ch) / 2))
    glass(cx, cy, cw, ch, 10, "glass")
    local y = cy + 9
    S:text(F, cx + 12, y, "Witaj w Iskra OS", C.text, true)
    y = y + 11
    S:text(F, cx + 12, y, F:fit("Utwórz konto i ustaw hasło roota", cw - 24), C.muted)
    y = y + 15
    for i, fl in ipairs(fields) do
        S:text(F, cx + 12, y + 5, F:fit(fl.label, labelW - 6), C.sub)
        field(fl, cx + 12 + labelW, y, cw - 24 - labelW, 16, focus == i)
        y = y + rowH
    end
    y = y + 2
    -- komunikat po lewej, przycisk po prawej
    local label = "Utwórz konto"
    local bw = F:width(label) + 20
    local bx = cx + cw - 12 - bw
    local on = hover == "go"
    S:rrect(bx, y, bw, 16, 8, on and C.accentHi or C.accent, pal)
    S:text(F, bx + 10, y + 5, label, C.text)
    hb:add("go", bx, y, bw, 16)
    if message then
        S:text(F, cx + 12, y + 5, F:fit(message, bx - cx - 20),
            messageKind == "ok" and C.ok or (messageKind == "info" and C.muted or C.danger))
    end
    return { x = cx, y = cy, w = cw, h = ch }
end

local function draw()
    loadBackground()
    hb:clear()
    local px, n = S.px, PW * PH
    for k = 1, n do px[k] = DIM[src[k]] end
    local narrow = PW < 250
    local left, card = 0, nil
    if not narrow then left = drawAccounts(floor(PW * 0.3)) end
    if setup then card = drawSetup() else drawLogin(left, narrow) end
    drawCorners(card, narrow)
    S:present(out)
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function fail(msg)
    message, messageKind = msg, "err"
end

local function submit()
    if setup then
        local user, pw, pw2, rpw, rpw2 = value("user"), value("pw"), value("pw2"), value("root"), value("root2")
        if user == "" then
            focus = 1
            return fail("Podaj nazwę konta")
        end
        if pw == "" or rpw == "" then return fail("Hasła nie mogą być puste") end
        if pw ~= pw2 then
            focus = setValue("pw2", "")
            return fail("Hasła konta się różnią")
        end
        if rpw ~= rpw2 then
            focus = setValue("root2", "")
            return fail("Hasła roota się różnią")
        end
        local ok, err = sys.setup(user, pw, rpw)
        if not ok then return fail(err) end
        setup = false
        preselect = user
        srcKey = nil
        loadAccounts()
        newFields()
        message, messageKind = "Konto utworzone - zaloguj się", "ok"
        return
    end
    local a = accounts[sel]
    if not a then return fail("Wybierz konto") end
    message, messageKind = "Sprawdzanie...", "info"
    draw()
    local ok, err = sys.login(a.name, value("pw"))
    if ok then return true end
    setValue("pw", "")
    sleep(0.8) -- utrudnia zgadywanie hasel
    fail(err == "Nieprawidlowe haslo" and "Nieprawidłowe hasło" or (err or "Nieprawidłowe hasło"))
end

local function selectUser(i)
    if i and accounts[i] and i ~= sel then
        sel = i
        setValue("pw", "")
        message = nil
    end
    focus = 1
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
loadAccounts()
newFields()
draw()
local timer = os.startTimer(0.5)
while true do
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    local redraw = false
    if name == "mouse_click" then
        local z = hb:test(ev[3], ev[4])
        local id = z and z.id
        if id == "go" then
            if submit() then return end
        elseif id == "user" then
            selectUser(z.data)
        elseif id == "prev" or id == "next" then
            selectUser(clamp(sel + (id == "prev" and -1 or 1), 1, #accounts))
        elseif id == "reboot" or id == "shutdown" then
            sys.power(id)
        elseif id == "field" then
            for i, fl in ipairs(fields) do
                if fl == z.data then focus = i end
            end
            z.data.f:click(F, ev[3])
        end
        blink = true
        redraw = true
    elseif name == "mouse_move" then
        local z = hb:test(ev[3], ev[4])
        local key = z and z.key
        if key == "field" then key = nil end
        if key ~= hover then
            hover = key
            redraw = true
        end
    elseif name == "mouse_scroll" and not setup then
        selectUser(clamp(sel + ev[2], 1, #accounts))
        redraw = true
    elseif name == "key" and not setup and (ev[2] == keys.up or ev[2] == keys.down) then
        selectUser(clamp(sel + (ev[2] == keys.up and -1 or 1), 1, #accounts))
        redraw = true
    elseif name == "key" or name == "char" or name == "paste" then
        local fl = fields[focus]
        local r = fl and fl.f:event(name, ev[2])
        if r == "submit" then
            if setup and focus < #fields then
                focus = focus + 1
            elseif submit() then
                return
            end
        elseif r == "tab" then
            focus = focus % #fields + 1
        end
        if r then
            blink = true
            redraw = true
        end
    elseif name == "timer" and ev[2] == timer then
        timer = os.startTimer(0.5)
        blink = not blink
        redraw = true
    elseif name == "term_resize" or name == "iskra_accounts" then
        if name == "iskra_accounts" then
            local keep = accounts[sel] and accounts[sel].name
            preselect = keep or preselect
            loadAccounts()
            srcKey = nil
        else
            PW, PH = out.getSize(true)
            S:resize(PW, PH, 15)
            S:invalidate()
            srcKey = nil
        end
        redraw = true
    end
    if redraw then draw() end
end
