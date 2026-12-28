--[[
  NexiOS - ramki okien w trybie graficznym (CraftOS-PC)

  Pasek tytulu, ramka i cien okna rysowane w pikselach czcionka
  i ksztaltami lib/pui.lua - jak menu pulpitu (gui/menus.lua):
  zaokraglone rogi, przyciski okna jak w macOS po lewej stronie
  (zamknij - czerwony, minimalizuj - zolty, maksymalizuj - zielony),
  tytul na srodku paska i miekki cien.

  Uklad okna w komorkach ekranu: pasek tytulu w wierszu win.y, tresc
  w wierszach win.y + 1 .. win.y + win.h - 1, ramka w polowkach komorek
  wokol tresci (kolumny win.x - 1 i win.x + win.w, wiersz win.y + win.h).
  Okno z ramka zajmuje wiec komorki win.x - 1 .. win.x + win.w,
  win.y .. win.y + win.h, czyli (win.w + 2) * 6 x (win.h + 1) * 9 pikseli.
  Ramka to zewnetrzne 3 piksele (1 piksel obwodki + 2 w kolorze paska);
  wewnetrzne polowki komorek ramki pokazuja tresc okna.

  Menedzer okien (gui/wm.lua) przy skladaniu klatki zapisuje w kazdej
  komorce warstwe ramki (albo liste warstw od dolu), a F.composite naklada
  je na gotowe piksele wiersza ekranu. Rogi i cien sa polprzezroczyste:
  mieszane z tym, co lezy pod spodem (funkcja blend pulpitu).

  Warstwa ramki okna (F.get) to tabela K (w komorce: sama K albo lista):
    x0, y0     - lewy gorny piksel okna z ramka na ekranie (ustawia wm)
    ow, oh     - rozmiar okna z ramka w pikselach
    top, topCov - pasek tytulu (powierzchnia pui ow x 9) i pokrycie pikseli
    bot, botCov - dolny pas ramki (ostatnie wiersze okna, z rogami)
    sideL, sideR - kolory 3 pikseli ramki z lewej i z prawej
    shadow     - sila cienia (albo nil), fillL/fillR - kolor wnetrza dolnych
                 rogow okna tekstowego (ustawia wm), sig - podpis warstwy
  Pokrycie piksela: 16 (albo brak) - kolor ramki, 1-15 - wygladzony brzeg,
  0 - poza oknem (tylko cien), -1 - tresc okna (zostaje, co jest pod spodem).
]]

local F = {}

local floor, min, max, sqrt, abs = math.floor, math.min, math.max, math.sqrt, math.abs
local char, byte, concat = string.char, string.byte, table.concat
local unpack = table.unpack or unpack

local ctx, pui, font, pal

local FW, FH = 6, 9
local R = 5                         -- promien rogow okna
local EDGE = 3                      -- ramka z bokow i od dolu (piksele)
local BB = R                        -- dolny pas ramki: ostatnie wiersze okna (z rogami)
local D, GAP, LX, LY = 7, 4, 6, 1   -- przyciski: srednica, odstep, polozenie pierwszego
local TY = 1                        -- gora wielkich liter tytulu
local BLUR, SOFF = 5, 2             -- cien: rozmycie i przesuniecie w dol
F.LIGHTS_W = 3 * D + 2 * GAP        -- szerokosc grupy przyciskow

-- ---------------------------------------------------------------------
-- Kolory. Paleta pulpitu (pasek zadan, menu, ramki) ma tylko ~100 miejsc,
-- wiec ramki biora w wiekszosci kolory paska zadan i menu (gui/menus.lua),
-- a kolory posrednie (wygladzone brzegi) w ogole nie zajmuja miejsc - patrz
-- vpal ponizej. Symbole na przyciskach - dopiero po najechaniu (lazy).
-- ---------------------------------------------------------------------
local SPEC = {
    light = {
        title = 0xE3E3E9, titleOff = 0xEDEDF1, hi = 0xF7F7FA, hiOff = 0xFBFBFD,
        line = 0xB2B2BA, lineOff = 0xC4C4CA, text = 0x55555C, textOff = 0xB3B3B8,
        close = 0xFF3B30, min = 0xFEBC2E, max = 0x34C759, off = 0xCDCDD3,
    },
    dark = {
        title = 0x3A3A3F, titleOff = 0x2C2C2F, hi = 0x4C4C51, hiOff = 0x39393D,
        line = 0x050506, lineOff = 0x050506, text = 0xF2F2F7, textOff = 0x7C7C82,
        close = 0xFF453A, min = 0xFEBC2E, max = 0x30D158, off = 0x5C5C60,
    },
}
local SYMC = { close = 0x7A1A14, min = 0x8F5A00, max = 0x0D5E1B }
local SHADOW = { light = 0.30, dark = 0.55 }   -- sila cienia aktywnego okna

-- przyciski od lewej i ich symbole (piksele w kole 7 x 7, po najechaniu)
local LIGHTS = { { part = "close" }, { part = "min" }, { part = "max" } }
local SYM = {
    close = { 2, 2, 4, 2, 3, 3, 2, 4, 4, 4 },
    min = { 2, 3, 3, 3, 4, 3 },
    max = { 3, 2, 2, 3, 3, 3, 4, 3, 3, 4 },
    restore = { 2, 2, 3, 2, 4, 2, 2, 3, 4, 3, 2, 4, 3, 4, 4, 4 },
}

local C, CK = nil, nil
local GEN, SEQ = 0, 0

--[[ Kolory posrednie bez miejsc w palecie: powierzchnie ramek rysujemy
     z "paleta" vpal, ktora zamiast nowego koloru zwraca indeks MIX + n
     ({ a, b, t } w mixes), a F.composite miesza go z prawdziwymi kolorami
     ekranu (blend - najblizszy kolor prawdziwej palety). ]]
local MIX = 1000
local mixes, mixKey = {}, {}
local vpal = {}
local function mixBase(v, k) return v >= MIX and mixes[v - MIX][k] or v end
function vpal:mix(a, b, t)
    a, b = mixBase(a, 1), mixBase(b, 2)
    local key = (a * 256 + b) * 64 + floor(t * 63 + 0.5)
    local i = mixKey[key]
    if not i then
        mixes[#mixes + 1] = { a, b, t }
        i = MIX + #mixes
        mixKey[key] = i
    end
    return i
end

-- Kolo przycisku (srednica D) w kolorze c na tle bg: brzeg wygladzony
-- jednym kolorem posrednim (prawdziwe miejsce palety - czysty kolor,
-- najblizszy z ekranu bywa brudny; przyciskow jest tylko kilka).
local DISC = nil
local function disc(S, x, y, c, bg)
    if not DISC then
        DISC = {}
        local rr = D / 2
        for j = 0, D - 1 do
            for i = 0, D - 1 do
                local n = 0
                for sy = 0, 3 do
                    for sx = 0, 3 do
                        local dx, dy = i + (sx + 0.5) / 4 - rr, j + (sy + 0.5) / 4 - rr
                        if dx * dx + dy * dy <= rr * rr then n = n + 1 end
                    end
                end
                DISC[j * D + i + 1] = n
            end
        end
    end
    local edge = nil
    for j = 0, D - 1 do
        for i = 0, D - 1 do
            local n = DISC[j * D + i + 1]
            if n >= 13 then
                S:set(x + i, y + j, c)
            elseif n >= 5 then
                edge = edge or pal:mix(bg, c, 0.5)
                S:set(x + i, y + j, edge)
            end
        end
    end
end

-- 0xRRGGBB koloru posredniego
local function mixHex(m)
    if m[4] then return m[4] end
    local x, y, t = pal:hex(m[1]), pal:hex(m[2]), m[3]
    local v = 0
    for _, d in ipairs({ 65536, 256, 1 }) do
        local p, q = floor(x / d) % 256, floor(y / d) % 256
        v = v + floor(p + (q - p) * t + 0.5) * d
    end
    m[4] = v
    return v
end

local function colors()
    local key = ctx.theme()
    if C and CK == key then return C end
    C = {}
    for k, v in pairs(SPEC[key] or SPEC.light) do C[k] = pal:color(v) end
    CK = key
    return C
end

-- Paleta pulpitu zaczela sie od nowa (zmiana motywu): kolory i ramki tez.
function F.reset()
    C = nil
    GEN = GEN + 1
    mixes, mixKey = {}, {}
end

--[[ c: pui, font (czcionka pui), pal (paleta pulpitu), theme() - "light"
     albo "dark". ]]
function F.setup(c)
    ctx, pui, font, pal = c, c.pui, c.font, c.pal
end

-- Przycisk okna pod pikselem (ox, oy) okna z ramka (od lewego gornego
-- rogu): "close", "min", "max" albo nil.
function F.lightAt(ox, oy)
    if oy < 0 or oy >= FH then return nil end
    for i, l in ipairs(LIGHTS) do
        local a = LX + (i - 1) * (D + GAP)
        if ox >= a - 2 and ox <= a + D + 1 then return l.part end
    end
end

-- ---------------------------------------------------------------------
-- Rysowanie warstwy ramki okna
-- ---------------------------------------------------------------------
local function surface(K, name, w, h, c)
    local S = K[name]
    if not S then
        S = pui.surface(w, h, c)
        K[name] = S
        return S
    end
    S:resize(w, h, c)
    S:unclip()
    S:fill(0, 0, w, h, c)
    return S
end

-- pokrycie rogow o promieniu R w wierszach j (od gory pasa) jako tablica k -> n
local function corners(cov, w, rows, fromBottom)
    local cc = pui.cornerCov(R)
    for j = 0, R - 1 do
        local row = fromBottom and (rows - 1 - j) or j
        for i = 0, R - 1 do
            local n = cc[j][i]
            if n < 16 then
                cov[row * w + i + 1] = n
                cov[row * w + w - i] = n
            end
        end
    end
end

--[[ Odcinki wiersza pasa ramki (pokrycie cov od indeksu base + 1, szerokosc
     w): lista { i1, i2, rodzaj } od lewej. Rodzaj 1 - kolor ramki (gotowe
     piksele wklejane calym odcinkiem), 0 - tresc okna (zostaje to, co pod
     spodem), 2 - wygladzony brzeg albo rog (liczony po pikselu). ]]
local function segments(cov, base, w)
    local segs, cur = {}, nil
    for i = 0, w - 1 do
        local c = cov[base + i + 1]
        local kind = (c == nil or c == 16) and 1 or (c == -1 and 0 or 2)
        if cur and cur[3] == kind then
            cur[2] = i
        else
            cur = { i, i, kind }
            segs[#segs + 1] = cur
        end
    end
    return segs
end

--[[ Warstwa ramki okna win (x, y, w, h w komorkach, title, maximized).
     st: active - okno aktywne, hover - przycisk pod kursorem ("close" /
     "min" / "max" / nil), shadow - rysowac cien. Gotowa warstwa jest
     zapamietana w win.chrome i rysowana od nowa tylko po zmianie. ]]
function F.get(win, st)
    local col = colors()
    local maxd = win.maximized and true or false
    local ow = (win.w + (maxd and 0 or 2)) * FW
    local oh = maxd and FH or (win.h + 1) * FH
    local act = st.active and true or false
    local hov = st.hover
    local key = concat({ GEN, CK, ow, oh, maxd and "m" or "", act and "a" or "", hov or "",
        st.shadow and "s" or "", win.title or "" }, "|")
    local K = win.chrome
    if K and K.key == key then return K end
    K = K or {}
    win.chrome = K
    SEQ = SEQ + 1
    K.key, K.tok = key, "k" .. SEQ
    K.ow, K.oh, K.max = ow, oh, maxd
    K.smemo = {}
    K.hwKey = nil
    local bg = act and col.title or col.titleOff
    local line = act and col.line or col.lineOff
    local hi = act and col.hi or col.hiOff

    -- pasek tytulu: zaokraglone gorne rogi, jasniejszy gorny wiersz
    local S = surface(K, "top", ow, FH, maxd and bg or line)
    local cov = {}
    if maxd then
        S:fill(0, 0, ow, 1, hi)
    else
        S:rrect(1, 0, ow - 2, FH * 3, R - 1, { hi, bg }, vpal, line)
        corners(cov, ow, FH, false)
    end
    K.topCov = cov
    K.segTop = {}
    for j = 0, FH - 1 do K.segTop[j] = segments(cov, j * ow, ow) end

    -- przyciski: kolorowe w aktywnym oknie albo pod kursorem, symbole akcji
    -- po najechaniu na ktorykolwiek z nich (jak w macOS)
    local group = hov == "close" or hov == "min" or hov == "max"
    for i, l in ipairs(LIGHTS) do
        local x = LX + (i - 1) * (D + GAP)
        disc(S, x, LY, (act or group) and col[l.part] or col.off, bg)
        if group then
            local sym = (l.part == "max" and maxd) and SYM.restore or SYM[l.part]
            local sc = pal:color(SYMC[l.part])
            for p = 1, #sym, 2 do S:set(x + sym[p], LY + sym[p + 1], sc) end
        end
    end

    -- tytul na srodku paska (za przyciskami, gdy brakuje miejsca)
    local t = win.title or ""
    local left = LX + F.LIGHTS_W + 6
    local right = ow - (maxd and 6 or 9)
    if right - left >= 8 and t ~= "" then
        local tw = font:width(t)
        local tx = max(left, floor((ow - tw) / 2))
        if tx + tw > right then
            t = font:fit(t, right - left)
            tx = max(left, min(tx, right - font:width(t)))
        end
        S:text(font, tx, TY, t, act and col.text or col.textOff)
    end

    -- dolny pas ramki: obwodka, pasek w kolorze tytulu, zaokraglone rogi
    if not maxd then
        local B = surface(K, "bot", ow, BB, line)
        B:rrect(1, -FH * 3, ow - 2, FH * 3 + BB - 1, R - 1, bg, vpal, line)
        local bc = {}
        for b = 0, BB - EDGE - 1 do
            for i = EDGE, ow - EDGE - 1 do bc[b * ow + i + 1] = -1 end
        end
        corners(bc, ow, BB, true)
        K.botCov = bc
        K.segBot = {}
        for b = 0, BB - 1 do K.segBot[b] = segments(bc, b * ow, ow) end
        K.sideL, K.sideR = { line, bg, bg }, { bg, bg, line }
        K.segMid = { { 0, EDGE - 1, 1 }, { EDGE, ow - EDGE - 1, 0 }, { ow - EDGE, ow - 1, 1 } }
    else
        K.bot, K.botCov, K.sideL, K.sideR = nil, nil, nil, nil
        K.segBot, K.segMid = nil, nil
    end
    K.shadow = (not maxd and st.shadow) and SHADOW[CK] * (act and 1 or 0.6) or nil
    return K
end

-- ---------------------------------------------------------------------
-- Skladanie z pikselami ekranu
-- ---------------------------------------------------------------------
-- Sila cienia pod pikselem (i, j) okna (poza oknem albo w wycietym rogu).
local function shadowAt(K, i, j)
    local s = K.shadow
    if not s then return nil end
    local ow, oh = K.ow, K.oh
    -- na prostych bokach cien zalezy tylko od odleglosci od boku
    if i >= R and i < ow - R then i = R end
    if j - SOFF >= R and j - SOFF < oh - R then j = R + SOFF end
    local row = K.smemo[j]
    if not row then
        row = {}
        K.smemo[j] = row
    end
    local v = row[i]
    if v == nil then
        local hw, hh = ow / 2, oh / 2
        local qx = abs(i + 0.5 - hw) - (hw - R)
        local qy = abs(j + 0.5 - SOFF - hh) - (hh - R)
        local ox, oy = max(qx, 0), max(qy, 0)
        local d = sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0) - R
        v = false
        if d < BLUR then
            local f = 1 - max(d, 0) / BLUR
            local a = floor(s * f * f * 16 + 0.5) / 16
            if a > 0 then v = a end
        end
        row[i] = v
    end
    return v or nil
end

--[[ Piksel ekranu u przyciemniony cieniem okna K w pikselu (i, j). Gotowe
     wyniki dla kazdej sily cienia (SHT[sila][u]) - wazne do zmiany palety
     ekranu (F.composite czysci je, gdy zmieni sie key). ]]
local SHT, SHK = {}, nil
local function shade(K, i, j, u, blend)
    local s = shadowAt(K, i, j)
    if not s then return u end
    local T = SHT[s]
    if not T then
        T = {}
        SHT[s] = T
    end
    local v = T[u]
    if not v then
        v = blend(u, 0, s)
        T[u] = v
    end
    return v
end

-- Kolor (logiczny) i pokrycie piksela (i, j) okna z ramka.
local function sample(K, i, j)
    local ow, oh = K.ow, K.oh
    if i < 0 or i >= ow or j < 0 or j >= oh then return nil, 0 end
    if j < FH then
        local k = j * ow + i + 1
        return K.top.px[k], K.topCov[k] or 16
    end
    local b = j - (oh - BB)
    if b >= 0 then
        local k = b * ow + i + 1
        return K.bot.px[k], K.botCov[k] or 16
    end
    if i < EDGE then return K.sideL[i + 1], 16 end
    if i >= ow - EDGE then return K.sideR[i - ow + EDGE + 1], 16 end
    return nil, -1
end

local function toString(t, n)
    if n <= 200 then return char(unpack(t, 1, n)) end
    local parts = {}
    for i = 1, n, 200 do parts[#parts + 1] = char(unpack(t, i, min(n, i + 199))) end
    return concat(parts)
end

-- Nowa wartosc piksela ekranu u pod pikselem (i, j) okna z ramka K (po
-- pikselu: brzegi, rogi, cien, wnetrze dolnych rogow okna tekstowego).
-- own - piksel tresci okna K w tym miejscu (wnetrze rogu okna graficznego
-- nad inna ramka), inaczej nil: wnetrze zostaje takie, jak pod spodem.
local function pixelAt(K, i, j, u, lut, blend, rgb, own)
    local v, cov = sample(K, i, j)
    local m = v and v >= MIX and mixes[v - MIX]
    if cov == 16 then
        if m then return blend(lut[m[1]] or m[1], rgb[m[2]] or 0, m[3]) end
        return lut[v] or v
    elseif cov >= 0 then
        u = shade(K, i, j, u, blend)
        if cov > 0 then u = blend(u, m and mixHex(m) or rgb[v] or 0, cov / 16) end
        return u
    elseif own then
        return own
    elseif j >= K.oh - FH then
        -- wnetrze dolnego rogu okna tekstowego (rog lezy na tym, co pod oknem)
        if K.fillL and i < FW then return K.fillL end
        if K.fillR and i >= K.ow - FW then return K.fillR end
    end
    return u
end

--[[ Gotowe piksele pasow ramki w kolorach prawdziwej palety: { t = tablica,
     s = napis } dla kazdego wiersza paska tytulu (hwTop), dolnego pasa
     (hwBot) i bokow (hwMid). Piksele odcinkow innych niz rodzaj 1 - zera.
     Liczone od nowa po przebudowie warstwy (F.get) albo zmianie palety
     ekranu (key). ]]
local function hwRow(px, cov, base, ow, lut, blend, rgb)
    local t = {}
    for i = 1, ow do
        local c = cov[base + i]
        local v = px[base + i]
        if (c == nil or c == 16) and v then
            local m = v >= MIX and mixes[v - MIX]
            if m then t[i] = blend(lut[m[1]] or m[1], rgb[m[2]] or 0, m[3])
            else t[i] = lut[v] or v end
        else
            t[i] = 0
        end
    end
    return { t = t, s = toString(t, ow) }
end

local function prepare(K, lut, blend, key, rgb)
    if key ~= nil and K.hwKey == key then return end
    K.hwKey = key
    local ow = K.ow
    K.hwTop = {}
    for j = 0, FH - 1 do K.hwTop[j] = hwRow(K.top.px, K.topCov, j * ow, ow, lut, blend, rgb) end
    if K.max then return end
    K.hwBot = {}
    for b = 0, BB - 1 do K.hwBot[b] = hwRow(K.bot.px, K.botCov, b * ow, ow, lut, blend, rgb) end
    local t = {}
    for i = 1, ow do t[i] = 0 end
    for i = 1, EDGE do
        t[i] = lut[K.sideL[i]] or K.sideL[i]
        t[ow - EDGE + i] = lut[K.sideR[i]] or K.sideR[i]
    end
    K.hwMid = { t = t, s = toString(t, ow) }
end

-- gotowe piksele i odcinki wiersza j okna z ramka (0 <= j < oh)
local function rowOf(K, j)
    if j < FH then return K.hwTop[j], K.segTop[j] end
    local b = j - (K.oh - BB)
    if b >= 0 then return K.hwBot[b], K.segBot[b] end
    return K.hwMid, K.segMid
end

-- Napis z pikselami a..b (wspolrzedne okna) wiersza j okna K liczonymi po
-- pikselu nad pikselami ekranu line (poza oknem - tylko cien).
local function slow(K, j, a, b, line, lut, blend, rgb)
    local off = K.x0 + 1
    local px = { byte(line, a + off, b + off) }
    local ow, oh = K.ow, K.oh
    local inside = j >= 0 and j < oh
    for i = a, b do
        local k = i - a + 1
        if inside and i >= 0 and i < ow then
            px[k] = pixelAt(K, i, j, px[k], lut, blend, rgb)
        else
            px[k] = shade(K, i, j, px[k], blend)
        end
    end
    return toString(px, b - a + 1)
end

-- Kawalek s w miejscu bajtow ba..bb wiersza line (P - kawalki wiersza
-- ekranu od lewej, P.pos - pierwszy bajt line jeszcze nieprzepisany).
local function emit(P, line, ba, bb, s)
    if ba > P.pos then
        P.n = P.n + 1
        P[P.n] = line:sub(P.pos, ba - 1)
    end
    P.n = P.n + 1
    P[P.n] = s
    P.pos = bb + 1
end

--[[ Wiersz pikseli j okna K w kolumnach pikseli a..b okna (komorki z sama
     warstwa K): odcinki koloru ramki - gotowe piksele, tresc okna - bez
     zmian, rogi, brzegi i cien - po pikselu. ]]
local function runRow(K, j, a, b, line, P, lut, blend, rgb)
    local ow, oh, off = K.ow, K.oh, K.x0 + 1
    if j < 0 or j >= oh then
        if K.shadow and j < oh + SOFF + BLUR then
            emit(P, line, a + off, b + off, slow(K, j, a, b, line, lut, blend, rgb))
        end
        return
    end
    if a < 0 then
        local e = min(b, -1)
        emit(P, line, a + off, e + off, slow(K, j, a, e, line, lut, blend, rgb))
        a = 0
    end
    local hw, segs = rowOf(K, j)
    local fill = (K.fillL or K.fillR) and j >= oh - FH
    local hi = min(b, ow - 1)
    for _, s in ipairs(segs) do
        local p, q = max(s[1], a), min(s[2], hi)
        if p <= q then
            local kind = s[3]
            if kind == 1 then
                emit(P, line, p + off, q + off, hw.s:sub(p + 1, q + 1))
            elseif kind == 2 then
                emit(P, line, p + off, q + off, slow(K, j, p, q, line, lut, blend, rgb))
            elseif fill then
                -- wnetrze dolnych rogow okna tekstowego
                local e = min(q, FW - 1)
                if p <= e then emit(P, line, p + off, e + off, slow(K, j, p, e, line, lut, blend, rgb)) end
                e = max(p, ow - FW)
                if e <= q then emit(P, line, e + off, q + off, slow(K, j, e, q, line, lut, blend, rgb)) end
            end
        end
        if s[2] >= hi then break end
    end
    if b >= ow then
        local s0 = max(a, ow)
        emit(P, line, s0 + off, b + off, slow(K, j, s0, b, line, lut, blend, rgb))
    end
end

--[[ Naklada ramki na gotowe piksele wiersza ekranu y (out - 9 napisow
     bajtow w kolorach prawdziwej palety). xs - kolumny z ramkami (rosnaco),
     layers[x] - warstwa komorki x: tabela warstwy K (komorka tylko z ta
     ramka) albo lista warstw od dolu. lut - logiczne kolory pulpitu ->
     prawdziwa paleta, blend(pod, 0xRRGGBB, t) - kolor posredni, key - stan
     palety ekranu (gotowe piksele pasow). Sasiednie komorki z ta sama
     warstwa sa skladane razem, a kazdy wiersz pikseli sklejany raz. ]]
function F.composite(out, y, xs, layers, lut, blend, key)
    local rgb = pal.rgb
    if key == nil or key ~= SHK then
        SHT, SHK = {}, key
    end
    local py = (y - 1) * FH
    local acc = {}
    for r = 1, FH do acc[r] = { n = 0, pos = 1 } end
    local n, i = #xs, 1
    while i <= n do
        local x = xs[i]
        local l = layers[x]
        if l.ow then
            local e = i
            while e < n and xs[e + 1] == xs[e] + 1 and layers[xs[e + 1]] == l do e = e + 1 end
            prepare(l, lut, blend, key, rgb)
            local a, b = (x - 1) * FW - l.x0, xs[e] * FW - 1 - l.x0
            for r = 1, FH do runRow(l, py + r - 1 - l.y0, a, b, out[r], acc[r], lut, blend, rgb) end
            i = e + 1
        else
            -- kilka warstw (rog albo cien nad inna ramka): po pikselu, od dolu.
            -- l.content - warstwa okna graficznego, ktorego tresc jest w tej
            -- komorce (dolny rog): piksele plotna sa juz w out (wpisane przed
            -- ramkami), wiec wnetrze rogu bierze je sprzed ramek pod spodem -
            -- inaczej przykrylby je np. pasek tytulu okna nizej
            local sa, sz = (x - 1) * FW + 1, x * FW
            local own = l.content
            for r = 1, FH do
                local line = out[r]
                local px = { byte(line, sa, sz) }
                local base = own and { unpack(px, 1, FW) }
                for _, K in ipairs(l) do
                    local j, i0 = py + r - 1 - K.y0, sa - 1 - K.x0
                    if K == own then
                        for c = 1, FW do px[c] = pixelAt(K, i0 + c - 1, j, px[c], lut, blend, rgb, base[c]) end
                    else
                        for c = 1, FW do px[c] = pixelAt(K, i0 + c - 1, j, px[c], lut, blend, rgb) end
                    end
                end
                emit(acc[r], line, sa, sz, char(unpack(px, 1, FW)))
            end
            i = i + 1
        end
    end
    for r = 1, FH do
        local P = acc[r]
        if P.n > 0 then
            local line = out[r]
            if P.pos <= #line then
                P.n = P.n + 1
                P[P.n] = line:sub(P.pos)
            end
            out[r] = concat(P, "", 1, P.n)
        end
    end
end

return F
