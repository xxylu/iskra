--[[
  Iskra OS - ekran logowania, wersja tekstowa (komputery bez trybu
  graficznego, np. CC w Minecrafcie; uruchamia ja system/login.lua)

  Uruchamiany przez pulpit na calym ekranie, gdy nikt nie jest zalogowany,
  po zablokowaniu ekranu albo przy przelaczaniu uzytkownika.
  Argumenty: tryb ("login" | "lock" | "switch"), wybrany uzytkownik.

  Gdy w systemie nie ma jeszcze zadnego konta (np. pliki skopiowano
  recznie zamiast uzyc instalatora), pokazuje formularz pierwszego
  uruchomienia: konto uzytkownika + haslo roota.
]]

local mode, preselect = ...
local th = ui.theme
local hb = ui.hitbox()
local W, H = term.getSize()

-- kolory ekranu logowania (niezalezne od motywu uzytkownika)
local C = {
    text = colors.white, muted = colors.lightGray, dark = colors.black,
    card = colors.white, cardText = colors.black, cardMuted = colors.gray,
    field = colors.white, fieldText = colors.black, accent = colors.blue,
    chip = colors.gray, chipText = colors.white, sel = colors.white, selText = colors.black,
    glass = colors.black,
    err = colors.red, ok = colors.green, info = colors.gray,
}
local AVATAR = { colors.blue, colors.purple, colors.cyan, colors.green, colors.orange, colors.red,
    colors.magenta, colors.brown }

local wp = dofile(fs.combine(iskra.root, "lib/wallpaper.lua"))
local HEXC = {}
for i = 0, 15 do HEXC[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1) end
local function hx(c) return HEXC[c] or "f" end

-- przyciemnienie tla (jak w macOS: napisy sa czytelne na kazdej tapecie)
local DIM = {
    ["0"] = "8", ["1"] = "c", ["2"] = "a", ["3"] = "9", ["4"] = "1", ["5"] = "d", ["6"] = "a", ["7"] = "7",
    ["8"] = "7", ["9"] = "b", ["a"] = "a", ["b"] = "b", ["c"] = "c", ["d"] = "d", ["e"] = "e", ["f"] = "f",
}

local accounts, sel, scroll = {}, 1, 0
local message, messageColor = nil, C.err
local setup = not sys.hasAccounts()
local form
local layoutInfo = {}

local function loadAccounts()
    accounts = sys.accounts()
    sel = 1
    for i, a in ipairs(accounts) do
        if a.name == preselect then sel = i end
    end
end

local function newForm()
    local fields
    if setup then
        fields = {
            { id = "user", label = "Nazwa konta" },
            { id = "pw", label = "Haslo", mask = "*" },
            { id = "pw2", label = "Powtorz", mask = "*" },
            { id = "root", label = "Haslo roota", mask = "*" },
            { id = "root2", label = "Powtorz", mask = "*" },
        }
    else
        fields = { { id = "pw", label = "", mask = "\7" } }
    end
    -- pola z odstepem, jesli ekran jest dosc wysoki (czytelniej)
    local _, h = term.getSize()
    local gap = (setup and h - 2 >= 3 + #fields * 2 - 1 + 2 + 3) and 2 or 1
    form = ui.form { fields = fields, labelW = setup and 13 or 0, bg = C.card, gap = gap }
end

-- Pola formularza rysowane w kolorach ekranu logowania (motyw systemu
-- zostaje bez zmian - przywracamy go zaraz po rysowaniu).
local function themed(fn, ...)
    local keep = { th.fg, th.field, th.fieldText }
    -- na bialej karcie (pierwsze uruchomienie) pola sa szare, zeby je bylo widac
    th.fg, th.field, th.fieldText = setup and C.cardText or C.text, setup and colors.lightGray or C.field, C.fieldText
    local r = table.pack(pcall(fn, ...))
    th.fg, th.field, th.fieldText = keep[1], keep[2], keep[3]
    if not r[1] then error(r[2], 0) end
    return table.unpack(r, 2, r.n)
end

-- ---------------------------------------------------------------------
-- Plotno: tlo (tapeta konta, przyciemniona) + elementy skladane piksel po
-- pikselu (duzy zegar, okragly awatar, zaokraglone pole hasla)
-- ---------------------------------------------------------------------
local bgCache = { key = nil, lines = nil }
local T, F, B = {}, {}, {}
-- Tryb graficzny: tapete w pelnej rozdzielczosci rysuje pulpit, a M[y][x]
-- mowi, ktore komorki ja pokazuja: 0 = sama tapeta, true = litera na
-- tapecie, 1-62 = maska subpikseli ksztaltu, 63 = komorka nieprzezroczysta.
local PIXEL = sys.pixel and sys.pixel() and sys.setBackdrop ~= nil
local M = {}

local function background()
    local a = accounts[sel]
    local name = (not setup and a) and a.name or ""
    local key = name .. "|" .. W .. "x" .. H
    if bgCache.key == key then return bgCache.lines end
    local lines, base = nil, "b"
    if name ~= "" then lines, base = sys.background(name, W, H) end
    if not lines then
        -- konto bez obrazka: wbudowana tapeta "gory"
        local path = fs.combine(iskra.root, "wallpapers/gory.bimg")
        local h = fs.open(path, "rb")
        if h then
            local img = wp.parse(h.readAll() or "", "bimg")
            h.close()
            if img then lines = wp.render(img, "fill", W, H, base or "b") end
        end
    end
    if not lines then
        lines = {}
        for y = 1, H do lines[y] = { (" "):rep(W), (base or "b"):rep(W), (base or "b"):rep(W) } end
    end
    bgCache.key, bgCache.lines = key, lines
    return lines
end

local function resetCanvas()
    local lines = background()
    for y = 1, H do
        local l = lines[y]
        local t, f, b, m = {}, {}, {}, {}
        for x = 1, W do
            t[x] = l[1]:sub(x, x)
            f[x] = DIM[l[2]:sub(x, x)] or "f"
            b[x] = DIM[l[3]:sub(x, x)] or "f"
            if PIXEL then
                -- tlo komorki = przewazajacy kolor tapety (do wyboru koloru napisow)
                local px = wp.decodeCell(t[x], f[x], b[x])
                local count, best, bn = {}, b[x], -1
                for i = 1, 6 do
                    count[px[i]] = (count[px[i]] or 0) + 1
                    if count[px[i]] > bn then best, bn = px[i], count[px[i]] end
                end
                t[x], f[x], b[x], m[x] = " ", best, best, 0
            end
        end
        T[y], F[y], B[y], M[y] = t, f, b, m
    end
end

local function put(x, y, ch, f, b, glyph)
    if x < 1 or x > W or y < 1 or y > H then return end
    T[y][x], F[y][x], B[y][x] = ch, f, b
    if PIXEL then M[y][x] = glyph and true or 63 end
end

-- Napis; bez koloru tla - na tle pod spodem (z czytelnym kolorem tekstu).
local function text(x, y, s, fg, bg)
    for i = 1, #s do
        local cx = x + i - 1
        if cx >= 1 and cx <= W and y >= 1 and y <= H then
            local b = bg and hx(bg) or B[y][cx]
            local f = fg and hx(fg) or wp.textOn(b)
            if f == b or (not bg and f == "8" and (b == "8" or b == "0")) then f = wp.textOn(b) end
            -- bez tla w trybie graficznym: litera prosto na tapecie
            local m = PIXEL and M[y][cx]
            put(cx, y, s:sub(i, i), f, b, not bg and (m == 0 or m == true))
        end
    end
end

local function centerText(y, s, fg, bg)
    text(math.floor((W - #s) / 2) + 1, y, s, fg, bg)
end

-- Ksztalt w rozdzielczosci "polowek": fn(px, py) -> kolor (hex) albo nil
-- dla pikseli w prostokacie komorek (x, y, w, h). Kolor ksztaltu zostaje
-- dokladnie, a tlo komorki upraszcza sie do jednego koloru.
local function shape(x, y, w, h, fn)
    for cy = y, y + h - 1 do
        for cx = x, x + w - 1 do
            if cx >= 1 and cx <= W and cy >= 1 and cy <= H then
                local px = wp.decodeCell(T[cy][cx], F[cy][cx], B[cy][cx])
                local painted = {}
                for i = 1, 6 do
                    local sx = (cx - x) * 2 + (i - 1) % 2
                    local sy = (cy - y) * 3 + math.floor((i - 1) / 2)
                    local c = fn(sx, sy)
                    if c then px[i], painted[i] = c, true end
                end
                if next(painted) then
                    -- najwyzej 2 kolory: kolor ksztaltu + najczestszy z tla
                    local shapeColor
                    for i = 1, 6 do if painted[i] then shapeColor = px[i] break end end
                    local count, other, best = {}, nil, -1
                    for i = 1, 6 do
                        if px[i] ~= shapeColor then count[px[i]] = (count[px[i]] or 0) + 1 end
                    end
                    for c, n in pairs(count) do if n > best then other, best = c, n end end
                    for i = 1, 6 do
                        if px[i] ~= shapeColor and px[i] ~= other then px[i] = other end
                    end
                    local ch, f, b = wp.encodeCell(px)
                    local old = M[cy] and M[cy][cx]
                    put(cx, cy, ch, f, b)
                    if PIXEL then
                        -- nieprzezroczyste sa tylko subpiksele ksztaltu (reszta: tapeta)
                        local bits = 0
                        for i = 1, 6 do
                            local was = type(old) == "number" and math.floor(old / 2 ^ (i - 1)) % 2 == 1
                            if painted[i] or was then bits = bits + 2 ^ (i - 1) end
                        end
                        M[cy][cx] = bits
                    end
                end
            end
        end
    end
end

local function flush()
    for y = 1, H do
        term.setCursorPos(1, y)
        term.blit(table.concat(T[y]), table.concat(F[y]), table.concat(B[y]))
    end
    if PIXEL then
        local a = accounts[sel]
        sys.setBackdrop((not setup and a) and a.name or "", M, DIM)
    end
end

-- Duze cyfry zegara (5x7 pikseli "polowek")
local FONT = {
    ["0"] = { "01110", "10001", "10011", "10101", "11001", "10001", "01110" },
    ["1"] = { "00100", "01100", "00100", "00100", "00100", "00100", "01110" },
    ["2"] = { "01110", "10001", "00001", "00010", "00100", "01000", "11111" },
    ["3"] = { "11111", "00010", "00100", "00010", "00001", "10001", "01110" },
    ["4"] = { "00010", "00110", "01010", "10010", "11111", "00010", "00010" },
    ["5"] = { "11111", "10000", "11110", "00001", "00001", "10001", "01110" },
    ["6"] = { "00110", "01000", "10000", "11110", "10001", "10001", "01110" },
    ["7"] = { "11111", "00001", "00010", "00100", "01000", "01000", "01000" },
    ["8"] = { "01110", "10001", "10001", "01110", "10001", "10001", "01110" },
    ["9"] = { "01110", "10001", "10001", "01111", "00001", "00010", "01100" },
    [":"] = { "00", "11", "11", "00", "11", "11", "00" },
}

-- Rysuje duzy napis wysrodkowany w wierszu y (zajmuje 3*scale wierszy).
local function bigText(y, s, color, scale)
    scale = scale or 1
    local widths, total = {}, 0
    for i = 1, #s do
        local g = FONT[s:sub(i, i)]
        widths[i] = g and (#g[1] + 1) or 4
        total = total + widths[i] * scale
    end
    total = total - scale
    local cells = math.ceil(total / 2)
    local x0 = math.floor((W - cells) / 2) + 1
    local offX = math.floor((cells * 2 - total) / 2)
    local hex = hx(color)
    shape(x0, y, cells, 3 * scale, function(px, py)
        local gy = math.floor(py / scale) - 1           -- 1 piksel odstepu u gory
        if gy < 0 or gy > 6 then return nil end
        local gx = math.floor((px - offX) / scale)
        if px - offX < 0 then return nil end
        for i = 1, #s do
            local w = widths[i]
            if gx < w then
                local g = FONT[s:sub(i, i)]
                if g and gx < #g[1] and g[gy + 1]:sub(gx + 1, gx + 1) == "1" then return hex end
                return nil
            end
            gx = gx - w
        end
        return nil
    end)
end

-- Kolo (awatar) o srodku w komorce srodkowej; w x h komorek.
local function circle(x, y, w, h, color)
    local hex = hx(color)
    local cx, cy = w, h * 1.5           -- srodek w pikselach
    local r = math.min(w, h * 1.5) - 0.2
    shape(x, y, w, h, function(px, py)
        local dx, dy = px + 0.5 - cx, py + 0.5 - cy
        if dx * dx + dy * dy <= r * r then return hex end
    end)
end

-- Prostokat z zaokraglonymi rogami (rog = jeden piksel "polowki").
local function rounded(x, y, w, h, color)
    local hex = hx(color)
    local pw, ph = w * 2, h * 3
    shape(x, y, w, h, function(px, py)
        local corner = (px == 0 or px == pw - 1) and (py == 0 or py == ph - 1)
        if not corner then return hex end
    end)
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local DAYS = { "niedziela", "poniedzialek", "wtorek", "sroda", "czwartek", "piatek", "sobota" }
local MONTHS = { "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
    "wrzesnia", "pazdziernika", "listopada", "grudnia" }

local function clockText() return os.date("%H:%M") end
local function dateText(maxW)
    local t = os.date("*t")
    local long = DAYS[t.wday] .. ", " .. t.day .. " " .. MONTHS[t.month]
    if not maxW or #long <= maxW then return long end
    -- waski ekran (np. komputer kieszonkowy): "pon, 27.10"
    return DAYS[t.wday]:sub(1, 3) .. ", " .. t.day .. "." .. ("%02d"):format(t.month)
end

local function initials(name)
    return (name:sub(1, 1) or "?"):upper()
end

local function avatarColor(name)
    local n = 0
    for i = 1, #name do n = n + name:byte(i) end
    return AVATAR[n % #AVATAR + 1]
end

local function chip(x, y, label, fg, bg, id, data)
    text(x, y, label, fg, bg)
    if id then hb:add(id, x, y, #label, 1, data) end
    return #label
end

local function drawBottom()
    local narrow = W < 40
    local labels = narrow and { { "reboot", " Restart " }, { "shutdown", " Wylacz " } }
        or { { "reboot", " Uruchom ponownie " }, { "shutdown", " Wylacz " } }
    -- zasilanie: na dole po prawej; na waskim ekranie u gory (na dole konta)
    local py = narrow and 1 or H
    local x = W
    for i = #labels, 1, -1 do
        x = x - #labels[i][2]
        chip(x, py, labels[i][2], C.chipText, C.glass, labels[i][1])
        x = x - 1
    end
    -- u gory po prawej: numer i etykieta komputera (bez logo systemu)
    local label = os.getComputerLabel()
    local id = "#" .. os.getComputerID() .. (label and (" " .. label) or "")
    if narrow then return W - 1 end
    text(W - #id, 1, id, C.muted)
    return x   -- miejsce na konta: kolumny 2 .. x-1
end

-- Konta jako przyciski w dolnym wierszu (od lewej); te, ktore sie nie
-- mieszcza, przewija kolko myszy albo strzalki gora/dol.
local function accountLabel(a)
    return " \2 " .. ui.trunc(a.name, 12) .. (a.loggedIn and " \7" or "") .. " "
end

-- Ktore konta mieszcza sie przy przewinieciu sc: { {i, x} ... } oraz czy
-- trzeba strzalki w prawo. Ta sama logika do przewijania i do rysowania.
local function chipLayout(sc, maxX)
    local out = {}
    local x = 2 + (sc > 0 and 2 or 0)
    for i = sc + 1, #accounts do
        local w = #accountLabel(accounts[i])
        local reserve = (i < #accounts) and 2 or 0     -- miejsce na strzalke
        if x + w - 1 > maxX - reserve then return out, true end
        out[#out + 1] = { i = i, x = x }
        x = x + w + 1
    end
    return out, false
end

local function drawAccounts(maxX)
    if setup or #accounts < 2 then return end
    if sel <= scroll then scroll = sel - 1 end
    while scroll < sel - 1 do
        local list = chipLayout(scroll, maxX)
        if #list > 0 and list[#list].i >= sel then break end
        scroll = scroll + 1
    end
    local list, more = chipLayout(scroll, maxX)
    if #list == 0 then return end
    if scroll > 0 then chip(2, H, "\27", C.muted, C.glass, "accprev") end
    local x = 2
    for _, e in ipairs(list) do
        local a = accounts[e.i]
        local on = e.i == sel
        x = e.x + chip(e.x, H, accountLabel(a), on and C.selText or C.chipText, on and C.sel or C.glass, "user", e.i) + 1
    end
    if more then chip(x, H, "\26", C.muted, C.glass, "accnext") end
end

local function drawLogin()
    local a = accounts[sel]
    local compact = W < 24 or H < 17
    local scale = (W >= 70 and H >= 30) and 2 or 1
    local clockH = compact and 1 or 3 * scale
    local cardInner = (compact and 0 or 4) + 2 + 1 + 1   -- awatar, nazwa+stan, pole, komunikat
    local cardH = cardInner + 2
    local total = clockH + 1 + 1 + cardH
    local y = math.max(2, math.floor((H - 2 - total) / 2) + 1)

    -- zegar i data nad karta (na tapecie)
    if compact then
        centerText(y, clockText(), C.text)
    else
        bigText(y, clockText(), C.text, scale)
    end
    y = y + clockH
    local date = " " .. dateText(W - 6) .. " "
    local dw = #date + 2
    local dx = math.floor((W - dw) / 2) + 1
    rounded(dx, y, dw, 1, C.glass)
    text(dx + 1, y, date, C.text, C.glass)
    y = y + 2

    -- karta logowania
    local cw = math.min(W - 2, 30)
    local cx = math.floor((W - cw) / 2) + 1
    rounded(cx, y, cw, cardH, C.glass)
    local cy = y + 1
    if a then
        if not compact then
            local aw = 5
            local ax = math.floor((W - aw) / 2) + 1
            local col = avatarColor(a.name)
            circle(ax, cy, aw, 3, col)
            text(ax + 2, cy + 1, initials(a.name), C.text, col)
            cy = cy + 4
        end
        local name = ui.trunc(a.name, cw - 4)
        local state = (mode == "lock") and "zablokowany" or (a.loggedIn and "zalogowany" or "")
        local line = name .. (state ~= "" and ("  " .. state) or "")
        local lx = math.floor((W - #line) / 2) + 1
        text(lx, cy, name, C.text, C.glass)
        if state ~= "" then text(lx + #name + 2, cy, state, C.muted, C.glass) end
        cy = cy + 2
    end
    -- pole hasla: zaokraglone, ze strzalka (przycisk) na koncu
    local pw = cw - 4
    local px = cx + 2
    rounded(px, cy, pw - 3, 1, C.field)
    rounded(px + pw - 4, cy, 4, 1, C.accent)
    put(px + pw - 4, cy, " ", hx(C.accent), hx(C.accent))   -- prosty styk pola i przycisku
    put(px + pw - 5, cy, " ", hx(C.field), hx(C.field))
    text(px + pw - 3, cy, "\26", C.text, C.accent)
    hb:add("go", px + pw - 4, cy, 4, 1)
    layoutInfo.field = { x = px + 1, y = cy, w = pw - 6 }
    cy = cy + 1
    if message then
        local bg = messageColor == C.ok and C.ok or (messageColor == C.err and C.err or C.glass)
        local m = " " .. ui.trunc(message, cw - 4) .. " "
        text(math.floor((W - #m) / 2) + 1, cy, m, C.text, bg)
    else
        local hint = ui.trunc("Enter - zaloguj", cw - 4)
        text(math.floor((W - #hint) / 2) + 1, cy, hint, colors.gray, C.glass)
    end
end

local function drawSetup()
    local pw = math.min(W - 2, 36)
    local inner = 3 + (#form.fields - 1) * form.gap + 1 + 2
    local ph = inner + 2
    local px = math.floor((W - pw) / 2) + 1
    local py = math.max(2, math.floor((H - 1 - ph) / 2) + 1)
    rounded(px, py, pw, ph, C.card)
    local y = py + 1
    text(px + 2, y, "Witaj w Iskra OS", C.cardText, C.card)
    text(px + 2, y + 1, ui.trunc("Utworz konto i ustaw haslo roota", pw - 4), C.cardMuted, C.card)
    y = y + 3
    layoutInfo.setup = { x = px + 2, y = y, w = pw - 4 }
    y = y + (#form.fields - 1) * form.gap + 1
    if message then
        text(px + 2, y, ui.trunc(message, pw - 4), messageColor, C.card)
    end
    local label = " Utworz konto "
    chip(px + pw - #label - 2, y + 1, label, C.text, C.accent, "go")
end

local function draw()
    W, H = term.getSize()
    hb:clear()
    resetCanvas()
    if setup then drawSetup() else drawLogin() end
    drawAccounts(drawBottom() - 1)
    flush()
    -- pola formularza na koncu (kursor zostaje w aktywnym polu)
    if setup then
        local l = layoutInfo.setup
        form:layout(l.x, l.y, l.w)
        -- etykiety pol na karcie
        themed(function() form:draw() end)
    else
        local l = layoutInfo.field
        form:layout(l.x, l.y, l.w)
        themed(function() form:draw() end)
    end
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function fail(msg)
    message, messageColor = msg, C.err
end

local function submit()
    local v = form:values()
    if setup then
        if v.user == "" then return fail("Podaj nazwe konta"), themed(form.focus, form, "user") end
        if v.pw == "" or v.root == "" then return fail("Hasla nie moga byc puste") end
        if v.pw ~= v.pw2 then
            themed(form.set, form, "pw2", "")
            return fail("Hasla konta sie roznia"), themed(form.focus, form, "pw2")
        end
        if v.root ~= v.root2 then
            themed(form.set, form, "root2", "")
            return fail("Hasla roota sie roznia"), themed(form.focus, form, "root2")
        end
        local ok, err = sys.setup(v.user, v.pw, v.root)
        if not ok then return fail(err) end
        setup = false
        preselect = v.user
        loadAccounts()
        newForm()
        message, messageColor = "Konto utworzone - zaloguj sie", C.ok
        return
    end
    local a = accounts[sel]
    if not a then return fail("Wybierz konto") end
    message, messageColor = "Sprawdzanie...", C.muted
    draw()
    local ok, err = sys.login(a.name, v.pw)
    if ok then
        return true
    end
    themed(form.set, form, "pw", "")
    sleep(0.8) -- utrudnia zgadywanie hasel
    fail(err or "Nieprawidlowe haslo")
    themed(form.focus, form, "pw")
end

local function selectUser(i)
    if i and accounts[i] and i ~= sel then
        sel = i
        themed(form.set, form, "pw", "")
        message = nil
    end
    themed(form.focus, form, "pw")
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
loadAccounts()
newForm()
draw()
local timer = os.startTimer(5)
while true do
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    local redraw = false
    if name == "mouse_click" then
        local id, data = hb:test(ev[3], ev[4])
        if id == "go" then
            if submit() then return end
            redraw = true
        elseif id == "user" then
            selectUser(data)
            redraw = true
        elseif id == "accprev" or id == "accnext" then
            selectUser(math.max(1, math.min(#accounts, sel + (id == "accprev" and -1 or 1))))
            redraw = true
        elseif id == "reboot" or id == "shutdown" then
            sys.power(id)
        else
            local r = themed(form.event, form, table.unpack(ev, 1, ev.n))
            if r == "focus" then redraw = true end
        end
    elseif name == "mouse_scroll" and not setup then
        selectUser(math.max(1, math.min(#accounts, sel + ev[2])))
        redraw = true
    elseif name == "key" and not setup and (ev[2] == keys.up or ev[2] == keys.down) then
        selectUser(math.max(1, math.min(#accounts, sel + (ev[2] == keys.up and -1 or 1))))
        redraw = true
    elseif name == "key" or name == "char" or name == "paste" or name == "key_up" then
        if themed(form.event, form, table.unpack(ev, 1, ev.n)) == "submit" then
            if submit() then return end
            redraw = true
        end
    elseif name == "timer" and ev[2] == timer then
        timer = os.startTimer(5)
        redraw = true
    elseif name == "term_resize" or name == "iskra_accounts" then
        if name == "iskra_accounts" then
            local keep = accounts[sel] and accounts[sel].name
            preselect = keep or preselect
            loadAccounts()
        end
        redraw = true
    end
    if redraw then draw() end
end
