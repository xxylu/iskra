--[[
  Iskra OS - menu pulpitu w trybie graficznym (CraftOS-PC)

  Menu Start, menu uzytkownika (sesji) i menu podreczne (prawy przycisk
  myszy) rysowane w pikselach czcionka i kontrolkami lib/pui.lua - tak
  jak aplikacje systemu. Menu lezy nad cala klatka: zaokraglony panel
  z ramka i miekkim cieniem. Brzegi panelu (wygladzone rogi) i cien sa
  mieszane z prawdziwymi pikselami pod spodem (funkcja blend pulpitu),
  wiec menu pasuje do kazdej tapety i kazdego okna.

  Stan menu to tabela menu z gui/wm.lua:
    kind   - "start" | "session" | "context"
    items  - pozycje { label, action, disabled, icon (symbol pui), danger,
             sub (otwiera podmenu), app (aplikacja: ikona), short (krotka
             nazwa), foot (przycisk stopki menu Start), hint } albo "-"
    header - tytul (menu podreczne) albo nazwa uzytkownika (menu sesji)
    sub    - drugi wiersz karty uzytkownika (menu sesji)
    anchor - polozenie: { at = { px, py } } (punkt klikniecia),
             { above = { x1, x2, y }, right = true } (nad przyciskiem
             paska zadan) albo { side = { x, y, x0 } } (podmenu)
    sel    - zaznaczona pozycja, query - szukany tekst (menu Start),
    scroll - przewiniecie listy aplikacji (w wierszach)
  M.build dopisuje do niego P - uklad w pikselach ekranu.
]]

local M = {}

local floor, min, max, sqrt, abs = math.floor, math.min, math.max, math.sqrt, math.abs
local byte, char, concat = string.byte, string.char, table.concat
local unpack = table.unpack or unpack

local ctx, pui, F, pal

-- ---------------------------------------------------------------------
-- Kolory (jak w aplikacjach: lib/pui.lua THEMES)
-- ---------------------------------------------------------------------
local SPEC = {
    light = {
        panel = 0xF7F7FA, border = 0xBDBDC4, text = 0x1C1C1E, sub = 0x75757B, disabled = 0xB3B3B8,
        sep = 0xE0E0E5, sel = 0x0A7AFF, selText = 0xFFFFFF, hover = 0xE3E3E9, danger = 0xE0352B,
        icon = 0x55555B, foot = 0xEDEDF1, footLine = 0xDADADF, footHover = 0xDCDCE2,
        field = 0xFFFFFF, fieldLine = 0xCDCDD3, accent = 0x0A7AFF, avatarText = 0xFFFFFF,
        scroll = 0xC4C4CA,
        lvOk = 0x34C759, lvError = 0xFF3B30, lvWarn = 0xFF9F0A, lvInfo = 0x0A7AFF,
    },
    dark = {
        panel = 0x2C2C2F, border = 0x4C4C51, text = 0xF2F2F7, sub = 0x9D9DA3, disabled = 0x636368,
        sep = 0x404044, sel = 0x0A84FF, selText = 0xFFFFFF, hover = 0x3C3C40, danger = 0xFF5B51,
        icon = 0xC2C2C8, foot = 0x252528, footLine = 0x39393D, footHover = 0x37373B,
        field = 0x1E1E20, fieldLine = 0x4A4A4E, accent = 0x0A84FF, avatarText = 0xFFFFFF,
        scroll = 0x5C5C60,
        lvOk = 0x30D158, lvError = 0xFF453A, lvWarn = 0xFF9F0A, lvInfo = 0x0A84FF,
    },
}
-- kolory awatarow (jak na ekranie logowania)
local AVATAR = { 0x0A84FF, 0xBF5AF2, 0x32ADE6, 0x30D158, 0xFF9F0A, 0xFF453A, 0xFF375F, 0xAC8E68 }
M.AVATAR = AVATAR

local C, CK = nil, nil

local function colors()
    local key = ctx.theme()
    if C and CK == key then return C end
    C = {}
    for k, v in pairs(SPEC[key] or SPEC.light) do C[k] = pal:color(v) end
    CK = key
    return C
end

-- Paleta pulpitu zaczela sie od nowa (zmiana motywu) - kolory tez
-- (RESETS - numer palety: gotowe karty powiadomien rysuje sie od nowa).
local RESETS = 0
function M.reset()
    C = nil
    RESETS = RESETS + 1
end

function M.setup(c)
    ctx, pui, F, pal = c, c.pui, c.font, c.pal
end

function M.avatarHex(name)
    local n = 0
    for i = 1, #name do n = n + byte(name, i) end
    return AVATAR[n % #AVATAR + 1]
end

local function clamp(v, lo, hi)
    if hi < lo then return lo end
    return v < lo and lo or (v > hi and hi or v)
end

-- ---------------------------------------------------------------------
-- Ksztalt panelu: pokrycie pikseli (wygladzone rogi) i cien
-- ---------------------------------------------------------------------
local R = 7                          -- promien rogow panelu
local ML, MR, MT, MB = 5, 5, 3, 8    -- margines powierzchni na cien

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

-- P.cov[k] - pokrycie piksela panelem (1-16, brak = poza panelem),
-- P.shd[k] - sila cienia (0-1) pod pikselem.
local function shape(P, shadow)
    local sw, sh, w, h = P.sw, P.sh, P.w, P.h
    local cov, shd = {}, {}
    local cc = cornerCov(R)
    local BLUR = 6
    local hw, hh = w / 2, h / 2
    for j = 0, sh - 1 do
        local py = j - MT
        for i = 0, sw - 1 do
            local px = i - ML
            local k = j * sw + i + 1
            local c = 0
            if px >= 0 and px < w and py >= 0 and py < h then
                local cx = (px < R and px) or (px >= w - R and w - 1 - px) or nil
                local cy = (py < R and py) or (py >= h - R and h - 1 - py) or nil
                if cx and cy then c = cc[cy][cx] else c = 16 end
            end
            if c > 0 then cov[k] = c end
            if c < 16 and shadow then
                -- odleglosc od panelu przesunietego o 2 px w dol (zaokraglony prostokat)
                local qx = abs(px + 0.5 - hw) - (hw - R)
                local qy = abs(py + 0.5 - 2 - hh) - (hh - R)
                local ox, oy = max(qx, 0), max(qy, 0)
                local d = sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0) - R
                if d < BLUR then
                    local f = 1 - max(d, 0) / BLUR
                    local a = floor(shadow * f * f * 16 + 0.5) / 16
                    if a > 0 then shd[k] = a end
                end
            end
        end
    end
    P.cov, P.shd = cov, shd
end

-- ---------------------------------------------------------------------
-- Elementy
-- ---------------------------------------------------------------------
local function addZone(P, i, x, y, w, h)
    P.zones[#P.zones + 1] = { x1 = P.x + x, y1 = P.y + y, x2 = P.x + x + w - 1, y2 = P.y + y + h - 1, i = i }
end

local function symbol(S, name, x, y, w, h, c)
    local s = pui.SYMBOLS[name]
    if not s then return end
    S:symbol(name, x + floor((w - s.w) / 2), y + floor((h - s.h) / 2), c)
end

-- mala ikona aplikacji (12 x 13) albo kwadrat w jej kolorze z litera
local function appIcon(S, x, y, app, col, under)
    local img = ctx.appIcon(app)
    if img then
        S:image(img, x, y)
        return
    end
    S:rrect(x, y, 12, 12, 3, ctx.colorIndex(app.color) or 8, pal, under)
    local letter = (app.name or "?"):sub(1, 1):upper()
    S:text(F, x + floor((12 - F:width(letter, true)) / 2), y + 3, letter, 0, true)
end

local function avatar(S, x, y, d, name, under)
    local col = colors()
    S:disc(x, y, d, pal:color(M.avatarHex(name)), pal, under)
    local ch = (name:sub(1, 1) or "?"):upper()
    S:text(F, x + floor((d - F:width(ch, true)) / 2), y + floor((d - 7) / 2), ch, col.avatarText, true)
end
M.drawAvatar = avatar

-- ---------------------------------------------------------------------
-- Menu-lista (podreczne, sesja)
-- ---------------------------------------------------------------------
local function listSize(m, rowH, sepH)
    local hasIcon, hintW, w = false, 0, 96
    for _, it in ipairs(m.items) do
        if it ~= "-" and (it.icon or it.app) then hasIcon = true end
    end
    local textX = hasIcon and 26 or 12
    local h = 8
    for _, it in ipairs(m.items) do
        if it == "-" then
            h = h + sepH
        else
            h = h + rowH
            if it.hint then hintW = max(hintW, F:width(it.hint) + 12) end
            w = max(w, textX + F:width(it.label) + 14 + (it.sub and 12 or 0))
        end
    end
    w = w + hintW
    local headH = 0
    if m.kind == "session" then
        headH = 42
        w = max(w, 46 + max(F:width(m.header or "", true), F:width(m.sub or "")) + 12)
    elseif m.header then
        headH = rowH + 3
        w = max(w, 24 + F:width(m.header, true))
    end
    return min(w, 230), h + headH, textX, hintW, headH
end

-- Ile pozycji (od poczatku) zmiesci sie w wysokosci maxH razem z pozycja
-- "Wiecej"; nil - mieszcza sie wszystkie.
function M.fitCount(m, maxH)
    local _, h = listSize(m, 13, 5)
    if h <= maxH then return nil end
    local all = m.items
    for k = #all - 1, 1, -1 do
        local part = {}
        for i = 1, k do part[i] = all[i] end
        part[#part + 1] = { label = "x" }
        local _, hh = listSize({ kind = m.kind, items = part, header = m.header, sub = m.sub }, 13, 5)
        if hh <= maxH then return k end
    end
    return 1
end

local function drawList(m, S, col)
    local P = m.P
    local w = P.w
    local rowH, sepH, textX, hintW = P.rowH, P.sepH, P.textX, P.hintW
    local y = 4
    if m.kind == "session" then
        -- karta konta: awatar, nazwa, rodzaj konta
        local d = 26
        avatar(S, ML + 10, MT + 8, d, m.header or "?", col.panel)
        local tx = 10 + d + 9
        S:text(F, ML + tx, MT + 11, F:fit(m.header or "", w - tx - 10, true), col.text, true)
        S:text(F, ML + tx, MT + 22, F:fit(m.sub or "", w - tx - 10), col.sub)
        y = P.headH
        S:fill(ML + 8, MT + y - 4, w - 16, 1, col.sep)
    elseif m.header then
        S:text(F, ML + 12, MT + y + floor((rowH - 7) / 2), F:fit(m.header, w - 24, true), col.text, true)
        y = y + rowH
        S:fill(ML + 8, MT + y, w - 16, 1, col.sep)
        y = y + 3
    end
    for i, it in ipairs(m.items) do
        if it == "-" then
            S:fill(ML + 8, MT + y + floor(sepH / 2), w - 16, 1, col.sep)
            y = y + sepH
        else
            local on = m.sel == i and not it.disabled
            local ty = y + floor((rowH - 7) / 2)
            if on then S:rrect(ML + 4, MT + y, w - 8, rowH, 4, it.danger and col.danger or col.sel, pal, col.panel) end
            local fg, ic
            if it.disabled then
                fg, ic = col.disabled, col.disabled
            elseif on then
                fg, ic = col.selText, col.selText
            elseif it.danger then
                fg, ic = col.danger, col.danger
            else
                fg, ic = col.text, col.icon
            end
            if it.icon then
                symbol(S, it.icon, ML + 8, MT + ty, 13, 7, ic)
            elseif it.app then
                appIcon(S, ML + 8, MT + y + floor((rowH - 13) / 2), it.app, col, on and col.sel or col.panel)
            end
            local room = w - textX - 12 - hintW - (it.sub and 12 or 0)
            S:text(F, ML + textX, MT + ty, F:fit(it.label, room), fg)
            if it.hint then
                S:text(F, ML + w - 12 - F:width(it.hint), MT + ty, it.hint, on and col.selText or col.sub)
            end
            if it.sub then S:symbol("chevR", ML + w - 14, MT + ty + 1, ic) end
            if not it.disabled then addZone(P, i, 4, y, w - 8, rowH) end
            y = y + rowH
        end
    end
end

-- ---------------------------------------------------------------------
-- Menu Start: pole szukania, siatka aplikacji, stopka (konto, zasilanie)
-- ---------------------------------------------------------------------
local RH, FOOT, FIELD_Y, GRID_Y = 17, 26, 8, 30

local FOLD = {
    ["\196\133"] = "a", ["\196\135"] = "c", ["\196\153"] = "e", ["\197\130"] = "l", ["\197\132"] = "n",
    ["\195\179"] = "o", ["\197\155"] = "s", ["\197\186"] = "z", ["\197\188"] = "z",
    ["\196\132"] = "a", ["\196\134"] = "c", ["\196\152"] = "e", ["\197\129"] = "l", ["\197\131"] = "n",
    ["\195\147"] = "o", ["\197\154"] = "s", ["\197\185"] = "z", ["\197\187"] = "z",
}
local function fold(s) return (tostring(s):gsub("[\195-\197][\128-\191]", FOLD):lower()) end

-- pozycje aplikacji pasujace do szukanego tekstu (indeksy w m.items)
local function startView(m)
    local q = fold(m.query or "")
    local out = {}
    for i, it in ipairs(m.items) do
        if it.app then
            if q == "" or fold(it.label):find(q, 1, true) or fold(it.short or ""):find(q, 1, true)
                or fold(it.app.id or ""):find(q, 1, true) then
                out[#out + 1] = i
            end
        end
    end
    return out
end

local function startSize(m, scr)
    local n = 0
    for _, it in ipairs(m.items) do if it.app then n = n + 1 end end
    local maxH = scr.top - 7
    local base = GRID_Y + 4 + FOOT
    local rowsFit = max(1, floor((maxH - base) / RH))
    local avail = min(scr.w - 8, 276) - 16
    local colsMax = max(1, floor(avail / 80))
    local cols = math.min(2, colsMax)
    while math.ceil(n / cols) > rowsFit and cols < colsMax do cols = cols + 1 end
    local colW = clamp(floor(avail / cols), 70, 120)
    local rows = clamp(math.ceil(max(n, 1) / cols), 1, rowsFit)
    local P = m.P
    P.cols, P.rows, P.colW = cols, rows, colW
    return cols * colW + 16, base + rows * RH
end

local function drawStart(m, S, col)
    local P = m.P
    local w, h = P.w, P.h
    -- pole szukania (pisanie od razu szuka)
    local fx, fw = 8, w - 16
    S:box(ML + fx, MT + FIELD_Y, fw, 16, 5, col.field, col.fieldLine, pal, col.panel)
    S:symbol("search", ML + fx + 6, MT + FIELD_Y + 4, col.sub)
    local q = m.query or ""
    if q == "" then
        S:text(F, ML + fx + 18, MT + FIELD_Y + 5, F:fit("Szukaj aplikacji", fw - 26), col.sub)
    else
        local shown = q
        while F:width(shown) > fw - 28 and #shown > 1 do shown = shown:sub(2) end
        local ex = S:text(F, ML + fx + 18, MT + FIELD_Y + 5, shown, col.text)
        S:fill(ex, MT + FIELD_Y + 3, 1, 10, col.accent)
    end
    -- aplikacje
    local view = startView(m)
    P.view = view
    local cols, rows = P.cols, P.rows
    local maxScroll = max(0, math.ceil(#view / cols) - rows)
    m.scroll = clamp(m.scroll or 0, 0, maxScroll)
    if #view == 0 then
        local t = "Brak aplikacji"
        S:text(F, ML + floor((w - F:width(t)) / 2), MT + GRID_Y + floor((rows * RH - 7) / 2), t, col.sub)
    end
    for n = 1, rows * cols do
        local idx = view[n + m.scroll * cols]
        if not idx then break end
        local r, c = floor((n - 1) / cols), (n - 1) % cols
        local x, y = 8 + c * P.colW, GRID_Y + r * RH
        local it = m.items[idx]
        local on = m.sel == idx
        local cw = P.colW - 4
        if on then S:rrect(ML + x, MT + y, cw, RH - 1, 5, col.hover, pal, col.panel) end
        appIcon(S, ML + x + 4, MT + y + 2, it.app, col, on and col.hover or col.panel)
        local room = cw - 26
        local label = it.label
        if F:width(label) > room and it.short and F:width(it.short) <= room then label = it.short end
        S:text(F, ML + x + 21, MT + y + 5, F:fit(label, room), col.text)
        addZone(P, idx, x, y, cw, RH - 1)
    end
    if maxScroll > 0 then
        -- pasek przewijania listy
        local th = rows * RH - 4
        local bh = max(8, floor(th * rows / (rows + maxScroll)))
        local by = floor((th - bh) * m.scroll / maxScroll)
        S:rrect(ML + w - 6, MT + GRID_Y + 2 + by, 3, bh, 1, col.scroll, pal, col.panel)
    end
    -- stopka: konto po lewej, przyciski po prawej
    local fy = h - FOOT
    S:rrect(ML + 1, MT + fy, w - 2, FOOT - 1, R - 1, col.foot, pal, col.border)
    S:fill(ML + 1, MT + fy, w - 2, R, col.foot)
    S:fill(ML + 1, MT + fy, w - 2, 1, col.footLine)
    local bx = w - 8
    local tip = nil
    for i = #m.items, 1, -1 do
        local it = m.items[i]
        if it.foot and it.foot ~= "user" then
            local bw = 20
            bx = bx - bw
            local on = m.sel == i
            if on then
                S:rrect(ML + bx, MT + fy + 4, bw, 18, 5, col.footHover, pal, col.foot)
                tip = it.label
            end
            symbol(S, it.icon, ML + bx, MT + fy + 4, bw, 18, on and col.text or col.icon)
            addZone(P, i, bx, fy + 4, bw, 18)
            bx = bx - 2
        end
    end
    for i, it in ipairs(m.items) do
        if it.foot == "user" then
            local name = it.label
            local nw = min(F:width(name, true), max(20, bx - 50))
            local uw = 6 + 16 + 6 + nw + 8
            local on = m.sel == i
            if on then S:rrect(ML + 6, MT + fy + 4, uw, 18, 5, col.footHover, pal, col.foot) end
            avatar(S, ML + 10, MT + fy + 5, 16, name, on and col.footHover or col.foot)
            S:text(F, ML + 32, MT + fy + 10, F:fit(name, nw, true), col.text, true)
            addZone(P, i, 6, fy + 4, uw, 18)
            if on then tip = it.hint end
            P.userEnd = 6 + uw
        end
    end
    if tip and P.userEnd then
        local tw = F:width(tip)
        local tx = bx - 4 - tw
        if tx > P.userEnd + 4 then S:text(F, ML + tx, MT + fy + 10, tip, col.sub) end
    end
end

-- ---------------------------------------------------------------------
-- Budowa, rysowanie, sklad z klatka
-- ---------------------------------------------------------------------
--[[ Uklad menu w pikselach ekranu. scr: w (szerokosc ekranu), top (gora
     paska zadan), shadow (sila cienia albo nil - bez cienia). ]]
function M.build(m, scr)
    local P = { zones = {} }
    m.P = P
    local w, h
    if m.kind == "start" then
        w, h = startSize(m, scr)
    else
        local rowH, sepH = 15, 7
        local tw, th, textX, hintW, headH = listSize(m, rowH, sepH)
        if th > scr.top - 6 then
            rowH, sepH = 13, 5
            tw, th, textX, hintW, headH = listSize(m, rowH, sepH)
        end
        w, h = tw, th
        P.rowH, P.sepH, P.textX, P.hintW, P.headH = rowH, sepH, textX, hintW, headH
    end
    local a = m.anchor or {}
    local x, y
    if a.above then
        x = a.right and (a.above.x2 - w + 1) or a.above.x1
        y = a.above.y - 4 - h
    elseif a.side then
        x, y = a.side.x, a.side.y
        if x + w > scr.w - 2 and a.side.x0 then x = a.side.x0 - w end
    else
        -- w miejscu klikniecia; gdy brak miejsca - po drugiej stronie kursora,
        -- a gdy i tam sie nie miesci - przesuniete tylko tyle, ile trzeba
        local at = a.at or { 0, 0 }
        x, y = at[1] + 1, at[2] + 1
        if x + w > scr.w - 2 and at[1] - w >= 2 then x = at[1] - w end
        if y + h > scr.top - 4 and at[2] - h >= 2 then y = at[2] - h end
    end
    x = clamp(x, 2, scr.w - w - 2)
    y = clamp(y, 2, scr.top - h - 4)
    P.x, P.y, P.w, P.h = x, y, w, h
    P.sx, P.sy = x - ML, y - MT
    P.sw, P.sh = w + ML + MR, h + MT + MB
    P.surf = pui.surface(P.sw, P.sh, 255)
    shape(P, scr.shadow)
    P.sig = nil
    return P
end

-- Rysuje zawartosc (tylko gdy sie zmienila). Zwraca podpis stanu.
function M.render(m)
    local P = m.P
    local col = colors()
    local sig = concat({ CK, tostring(m.sel), m.query or "", tostring(m.scroll or 0) }, "|")
    if P.sig == sig then return sig end
    P.sig = sig
    P.zones = {}
    local S = P.surf
    S:fill(0, 0, P.sw, P.sh, 255)
    S:fill(ML, MT, P.w, P.h, col.border)
    S:rrect(ML + 1, MT + 1, P.w - 2, P.h - 2, R - 1, col.panel, pal, col.border)
    if m.kind == "start" then drawStart(m, S, col) else drawList(m, S, col) end
    return sig
end

-- Wiersze ekranu (komorki, od 1) przykryte menu razem z cieniem.
function M.rows(m, FH)
    local P = m.P
    return floor(P.sy / FH) + 1, floor((P.sy + P.sh - 1) / FH) + 1
end

--[[ Naklada menu na gotowe piksele wiersza ekranu y (out - FH napisow
     bajtow w kolorach prawdziwej palety). lut - logiczne kolory pulpitu ->
     prawdziwa paleta, blend(pod, 0xRRGGBB, t) - kolor posredni. ]]
function M.composite(m, out, y, FH, scrW, lut, blend)
    local P = m.P
    local spx, cov, shd = P.surf.px, P.cov, P.shd
    local sw = P.sw
    local x0, x1 = max(0, P.sx), min(scrW - 1, P.sx + sw - 1)
    if x1 < x0 then return end
    local rgb = pal.rgb
    for r = 1, FH do
        local j = (y - 1) * FH + r - 1 - P.sy
        if j >= 0 and j < P.sh then
            local line = out[r]
            local px = { byte(line, x0 + 1, x1 + 1) }
            local base = j * sw - P.sx + 1
            for xx = x0, x1 do
                local k = base + xx
                local c = cov[k]
                local n = xx - x0 + 1
                if c == 16 then
                    local v = spx[k]
                    px[n] = lut[v] or v
                else
                    local s, u = shd[k], px[n]
                    if s then u = blend(u, 0, s) end
                    if c then u = blend(u, rgb[spx[k]] or 0, c / 16) end
                    px[n] = u
                end
            end
            out[r] = line:sub(1, x0) .. char(unpack(px)) .. line:sub(x1 + 2)
        end
    end
end

-- ---------------------------------------------------------------------
-- Powiadomienia
-- ---------------------------------------------------------------------
-- poziom -> symbol na kolku i jego kolor
local LEVEL = {
    ok = { "check", "lvOk" }, error = { "close", "lvError" },
    warn = { "bang", "lvWarn" }, info = { "letterI", "lvInfo" },
}
local TOAST_GAP, TOAST_MARGIN = 6, 8

-- Karta jednego powiadomienia (uklad i powierzchnia). Polozenie - osobno.
local function toastPanel(t, maxW, shadow)
    local col = colors()
    local textW = maxW - 46               -- 34 px na kolko z lewej, 12 px z prawej
    local lines = F:wrap(t.text, textW)
    if #lines > 3 then lines = { lines[1], lines[2], F:fit(lines[3] .. " ...", textW) } end
    local tw = 0
    for _, l in ipairs(lines) do tw = max(tw, F:width(l)) end
    local w = clamp(tw + 46, 120, maxW)
    local h = 16 + #lines * 10
    local P = { zones = {}, w = w, h = h, sw = w + ML + MR, sh = h + MT + MB }
    P.surf = pui.surface(P.sw, P.sh, 255)
    shape(P, shadow)
    local S = P.surf
    S:fill(ML, MT, w, h, col.border)
    S:rrect(ML + 1, MT + 1, w - 2, h - 2, R - 1, col.panel, pal, col.border)
    local lv = LEVEL[t.level] or LEVEL.info
    local d = 16
    local dy = MT + floor((h - d) / 2)
    S:disc(ML + 10, dy, d, col[lv[2]], pal, col.panel)
    symbol(S, lv[1], ML + 10, dy, d, d, col.avatarText)
    local ty = MT + floor((h - #lines * 10) / 2) + 2
    for i, l in ipairs(lines) do S:text(F, ML + 34, ty + (i - 1) * 10, l, col.text) end
    return P
end

--[[ Uklada powiadomienia (lista z wm: { text, level }) w prawym dolnym
     rogu nad paskiem zadan, najnowsze na dole. Kazde dostaje t.P (karta
     jak menu - dla M.composite i M.rows) albo nil, gdy nie ma miejsca.
     scr: w (szerokosc ekranu), top (gora paska zadan), shadow. Karta jest
     rysowana raz (dopoki nie zmieni sie motyw, paleta albo cien). ]]
function M.toasts(list, scr)
    colors()
    local maxW = min(180, scr.w - 2 * TOAST_MARGIN)
    local key = concat({ CK, maxW, tostring(scr.shadow), RESETS }, "|")
    local bottom = scr.top - TOAST_GAP
    for i = #list, 1, -1 do
        local t = list[i]
        if not t.P or t.P.key ~= key then
            t.P = toastPanel(t, maxW, scr.shadow)
            t.P.key = key
        end
        local P = t.P
        P.x, P.y = scr.w - TOAST_MARGIN - P.w, bottom - P.h
        if P.y < 2 then
            t.P = nil
        else
            P.sx, P.sy = P.x - ML, P.y - MT
            P.sig = P.x .. "," .. P.y
            bottom = P.y - TOAST_GAP
        end
    end
end

-- Pozycja pod punktem ekranu: indeks (albo nil) i czy punkt jest w menu.
function M.hit(m, px, py)
    local P = m.P
    local inside = px >= P.x and px < P.x + P.w and py >= P.y and py < P.y + P.h
    if not inside then return nil, false end
    for _, z in ipairs(P.zones) do
        if px >= z.x1 and px <= z.x2 and py >= z.y1 and py <= z.y2 then return z.i, true end
    end
    return nil, true
end

function M.zoneOf(m, i)
    for _, z in ipairs(m.P.zones) do
        if z.i == i then return z end
    end
end

function M.scroll(m, dir)
    if m.kind ~= "start" then return false end
    m.scroll = (m.scroll or 0) + dir
    return true
end

local function selectable(it) return it and it ~= "-" and not it.disabled end

--[[ Klawisz w otwartym menu. Zwraca "activate", indeks | "close" |
     true (zmiana zaznaczenia) | nil. ]]
function M.key(m, k)
    local items = m.items
    if m.kind == "start" then
        local view = m.P.view or {}
        local cols = m.P.cols or 1
        local pos
        for n, idx in ipairs(view) do if idx == m.sel then pos = n end end
        local function go(n)
            n = clamp(n, 1, #view)
            if view[n] then
                m.sel = view[n]
                local row = floor((n - 1) / cols)
                if row < (m.scroll or 0) then m.scroll = row end
                if row >= (m.scroll or 0) + m.P.rows then m.scroll = row - m.P.rows + 1 end
            end
            return true
        end
        if k == keys.down then return go(pos and pos + cols or 1)
        elseif k == keys.up then
            if pos and pos <= cols then m.sel = nil return true end
            return go(pos and pos - cols or 1)
        elseif k == keys.right then return go(pos and pos + 1 or 1)
        elseif k == keys.left then return go(pos and pos - 1 or 1)
        elseif k == keys.enter or k == keys.numPadEnter then
            local i = m.sel or view[1]
            if i then return "activate", i end
            return nil
        elseif k == keys.backspace then
            local q = m.query or ""
            if q == "" then return "close" end
            local cut = #q
            while cut > 1 and (byte(q, cut) or 0) >= 0x80 and (byte(q, cut) or 0) < 0xC0 do cut = cut - 1 end
            m.query = q:sub(1, cut - 1)
            m.sel = startView(m)[1]
            m.scroll = 0
            return true
        elseif k == keys.tab then
            return "close"
        end
        return nil
    end
    if k == keys.up or k == keys.down then
        local step = k == keys.up and -1 or 1
        local i = m.sel or (step == 1 and 0 or #items + 1)
        for _ = 1, #items do
            i = (i + step - 1) % #items + 1
            if selectable(items[i]) then break end
        end
        if selectable(items[i]) then m.sel = i end
        return true
    elseif (k == keys.enter or k == keys.numPadEnter) and m.sel then
        return "activate", m.sel
    elseif k == keys.right and m.sel and items[m.sel] and items[m.sel].sub then
        return "activate", m.sel
    elseif k == keys.backspace or k == keys.tab or k == keys.left then
        return "close"
    end
    return nil
end

-- Wpisany znak (menu Start: szukanie).
function M.char(m, ch)
    if m.kind ~= "start" then return false end
    m.query = (m.query or "") .. ch
    if #m.query > 40 then m.query = m.query:sub(1, 40) end
    m.sel = startView(m)[1]
    m.scroll = 0
    return true
end

return M
