--[[
  Iskra OS - Zrzuty ekranu: robienie zrzutow i przegladarka PNG
  Uzycie: zrzuty [plik.png | folder]

  Lista (tryb tekstowy):
    "Zrob zrzut"  - chowa okno, po opoznieniu robi zrzut calego ekranu
                    (CraftOS-PC zapisuje go jako PNG w swoim folderze
                    "screenshots") i wraca; klikniecie opoznienia je zmienia
    Enter / podwojne klikniecie - podglad, Delete - usun (jesli mozna)
    "Folder"      - zrzuty CraftOS-PC, pulpit, inny folder...

  Podglad (tryb graficzny, 256 kolorow):
    < >, PageUp/PageDown       - poprzedni / nastepny obraz
    kolko myszy, + / -         - przyblizanie (wokol kursora)
    0 - dopasuj do okna, 1 - 100%
    przeciaganie, strzalki     - przesuwanie powiekszonego obrazu
                                 (gdy obraz sie miesci: strzalki = < >)
    Backspace / Enter          - powrot do listy

  Folder "screenshots" CraftOS-PC lezy poza dyskiem komputera - aplikacja
  montuje go (tylko do odczytu) jako /zrzuty przez API mounter. CraftOS-PC
  moze zapytac o zgode w osobnym okienku. Sciezke folderu na komputerze
  (hoscie) mozna zmienic w menu "Folder".
  Ustawienia: ~/.iskra/zrzuty.cfg
]]

local args = { ... }
local th = ui.theme
local APP_DIR = app and app.dir or fs.combine(iskra.root, "apps/zrzuty")
local png = dofile(fs.combine(APP_DIR, "png.lua"))
local FONT = dofile(fs.combine(iskra.root, "lib/font.lua"))

local MOUNT = "zrzuty"                    -- punkt montowania folderu zrzutow
local HOST_DEFAULT = "/Users/oliwierpachulski/Library/Application Support/CraftOS-PC/screenshots"
local DELAYS = { 0, 3, 5, 10 }
local MAX_FILE = 16 * 1024 * 1024         -- wiekszych plikow nie wczytujemy
local FW, FH = 6, 9                       -- znak w pikselach (tryb graficzny)
local PAL0 = 16                           -- pierwszy kolor palety obrazu (0-15 = systemowe)
local MAXC = 240                          -- ile kolorow na obraz (16..255)

-- ---------------------------------------------------------------------
-- Ustawienia (~/.iskra/zrzuty.cfg)
-- ---------------------------------------------------------------------
local CFG_PATH = fs.combine(gui.home(), ".iskra/zrzuty.cfg")
local DEFAULTS = {
    folder = "/" .. MOUNT,   -- folder z obrazami pokazywany na liscie
    host = HOST_DEFAULT,     -- folder "screenshots" CraftOS-PC na komputerze (hoscie)
    delay = 3,               -- opoznienie zrzutu w sekundach
}
local cfg = {}

local function loadCfg()
    for k, v in pairs(DEFAULTS) do cfg[k] = v end
    local h = fs.open(CFG_PATH, "r")
    if not h then return end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(data) ~= "table" then return end
    for k, v in pairs(data) do
        if DEFAULTS[k] ~= nil and type(v) == type(DEFAULTS[k]) then cfg[k] = v end
    end
end

local function saveCfg()
    pcall(function()
        local dir = fs.getDir(CFG_PATH)
        if not fs.isDir(dir) then fs.makeDir(dir) end
        local h = fs.open(CFG_PATH, "w")
        h.write("-- Ustawienia aplikacji Zrzuty ekranu (Iskra OS)\n" .. textutils.serialize(cfg) .. "\n")
        h.close()
    end)
end

loadCfg()

-- ---------------------------------------------------------------------
-- Folder zrzutow CraftOS-PC (montowany z komputera-hosta)
-- ---------------------------------------------------------------------
local function isMounted()
    if type(mounter) ~= "table" or type(mounter.list) ~= "function" then return fs.isDir(MOUNT) end
    local ok, list = pcall(mounter.list)
    return ok and type(list) == "table" and list[MOUNT] ~= nil and fs.isDir(MOUNT)
end

local function mountShots()
    if isMounted() then return true end
    if type(mounter) ~= "table" or type(mounter.mount) ~= "function" then
        return false, "Brak API mounter (to nie CraftOS-PC albo montowanie jest wylaczone)."
    end
    if fs.exists(MOUNT) then
        return false, "/" .. MOUNT .. " juz istnieje na dysku - nie mozna tam zamontowac folderu zrzutow."
    end
    local ok, res = pcall(mounter.mount, MOUNT, cfg.host, true)
    if ok and res then return true end
    return false, ok and ("Nie udalo sie zamontowac " .. cfg.host
        .. " (folder nie istnieje albo CraftOS-PC nie pozwolil).") or tostring(res)
end

-- ---------------------------------------------------------------------
-- Pliki
-- ---------------------------------------------------------------------
local folder = cfg.folder
local files = {}
local message, messageLevel = nil, nil
local cache = {}             -- ostatnio wczytane obrazy: { path, mtime, img }

local function setMessage(text, level) message, messageLevel = text, level end

local function ext(name)
    local e = name:match("^.+%.([%w_]+)$")
    return e and e:lower() or ""
end

local function refreshFiles()
    files = {}
    if fs.isDir(folder) then
        for _, name in ipairs(fs.list(folder)) do
            local path = "/" .. fs.combine(folder, name)
            if ext(name) == "png" and not fs.isDir(path) then
                local ok, attr = pcall(fs.attributes, path)
                attr = ok and attr or {}
                files[#files + 1] = { name = name, path = path, size = attr.size or fs.getSize(path),
                    modified = attr.modified or attr.modification or 0 }
            end
        end
    end
    table.sort(files, function(a, b)
        if a.modified ~= b.modified then return a.modified > b.modified end
        return a.name > b.name
    end)
end

local function indexOf(path)
    for i, f in ipairs(files) do if f.path == path then return i end end
end

local function fmtDate(ms)
    if not ms or ms <= 0 then return "" end
    return os.date("%Y-%m-%d %H:%M", math.floor(ms / 1000))
end

-- ---------------------------------------------------------------------
-- Tryb graficzny: tekst czcionka CC (6x9) jako piksele
-- ---------------------------------------------------------------------
local fontBits = {}
do
    local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local lookup = {}
    for i = 1, #ALPHA do lookup[ALPHA:byte(i)] = i - 1 end
    for i = 1, #FONT do fontBits[i - 1] = lookup[FONT:byte(i)] or 0 end
end

local glyphCache = {}
local function glyph(c, fg, bg)
    local key = c * 65536 + fg * 256 + bg
    local g = glyphCache[key]
    if g then return g end
    g = {}
    local fgc, bgc = string.char(fg), string.char(bg)
    for r = 0, FH - 1 do
        local v = fontBits[c * FH + r] or 0
        local px = {}
        for col = 0, FW - 1 do
            local bit = 2 ^ (FW - 1 - col)
            px[col + 1] = (v % (bit * 2) >= bit) and fgc or bgc
        end
        g[r + 1] = table.concat(px)
    end
    glyphCache[key] = g
    return g
end

-- indeks koloru w trybie 256 kolorow (colors.white -> 0, colors.black -> 15)
local function I(c) return math.floor(math.log(c) / math.log(2) + 0.5) end

-- Tekst w komorkach (x, y od 1), jak term.write w trybie tekstowym.
local function gwrite(x, y, s, fg, bg)
    if #s == 0 then return end
    fg, bg = I(fg), I(bg)
    local rows = {}
    for r = 1, FH do rows[r] = {} end
    for i = 1, #s do
        local g = glyph(s:byte(i), fg, bg)
        for r = 1, FH do rows[r][i] = g[r] end
    end
    for r = 1, FH do rows[r] = table.concat(rows[r]) end
    term.drawPixels((x - 1) * FW, (y - 1) * FH, rows)
end

local function gfill(x, y, w, h, bg)
    if w <= 0 or h <= 0 then return end
    term.drawPixels((x - 1) * FW, (y - 1) * FH, I(bg), w * FW, h * FH)
end

local function gbutton(hb, id, x, y, label, style, disabled)
    local bg, fg = th.button, th.buttonText
    if style == "primary" then bg, fg = th.primary, th.primaryText
    elseif style == "flat" then bg, fg = th.panel, th.panelText end
    if disabled then fg = th.mutedText end
    local text = " " .. label .. " "
    gwrite(x, y, text, fg, bg)
    if hb and not disabled then hb:add(id, x, y, #text, 1) end
    return #text
end

-- ---------------------------------------------------------------------
-- Kwantyzacja: najwyzej 240 kolorow na widok (kolory 16-255)
-- ---------------------------------------------------------------------
local floor = math.floor

local function key15(c)
    return floor(c / 524288) * 1024 + floor(c / 2048) % 32 * 32 + floor(c / 8) % 32
end

-- Median cut na kubelkach 5-bitowych; zwraca palete i mape klucz -> indeks.
local function medianCut(entries)
    local function stats(b)
        local r1, r2, g1, g2, b1, b2, cnt = 255, 0, 255, 0, 255, 0, 0
        for i = b.lo, b.hi do
            local e = entries[i]
            if e[1] < r1 then r1 = e[1] end
            if e[1] > r2 then r2 = e[1] end
            if e[2] < g1 then g1 = e[2] end
            if e[2] > g2 then g2 = e[2] end
            if e[3] < b1 then b1 = e[3] end
            if e[3] > b2 then b2 = e[3] end
            cnt = cnt + e[4]
        end
        local dr, dg, db = (r2 - r1) * 1.0, (g2 - g1) * 1.2, (b2 - b1) * 0.8
        b.cnt = cnt
        b.ch = (dr >= dg and dr >= db) and 1 or (dg >= db and 2 or 3)
        b.range = math.max(dr, dg, db)
        b.score = b.range * math.sqrt(cnt)
    end
    local boxes = { { lo = 1, hi = #entries } }
    stats(boxes[1])
    while #boxes < MAXC do
        local bi, best = nil, 0
        for i, b in ipairs(boxes) do
            if b.hi > b.lo and b.score > best then bi, best = i, b.score end
        end
        if not bi then break end
        local b = boxes[bi]
        local ch = b.ch
        local tmp = {}
        for i = b.lo, b.hi do tmp[#tmp + 1] = entries[i] end
        table.sort(tmp, function(p, q) return p[ch] < q[ch] end)
        for i = 1, #tmp do entries[b.lo + i - 1] = tmp[i] end
        local half, acc, m = b.cnt / 2, 0, b.lo
        for i = b.lo, b.hi do
            acc = acc + entries[i][4]
            if acc >= half then m = i break end
        end
        if m >= b.hi then m = b.hi - 1 end
        local nb = { lo = m + 1, hi = b.hi }
        b.hi = m
        stats(b)
        stats(nb)
        boxes[#boxes + 1] = nb
    end
    local pal, map = {}, {}
    for i, b in ipairs(boxes) do
        local sr, sg, sb, n = 0, 0, 0, 0
        for j = b.lo, b.hi do
            local e = entries[j]
            sr, sg, sb, n = sr + e[1] * e[4], sg + e[2] * e[4], sb + e[3] * e[4], n + e[4]
            map[e[5]] = PAL0 + i - 1
        end
        pal[i] = floor(sr / n + 0.5) * 65536 + floor(sg / n + 0.5) * 256 + floor(sb / n + 0.5)
    end
    return pal, map
end

-- hist: kolor -> liczba pikseli. Zwraca palete i funkcje kolor -> indeks.
local function quantize(hist, unique)
    if unique <= MAXC then
        local pal, map = {}, {}
        for c in pairs(hist) do
            pal[#pal + 1] = c
            map[c] = PAL0 + #pal - 1
        end
        return pal, function(c) return map[c] end
    end
    local buckets = {}
    for c, n in pairs(hist) do
        local k = key15(c)
        local e = buckets[k]
        if not e then
            e = { 0, 0, 0, 0, k }
            buckets[k] = e
        end
        e[1] = e[1] + floor(c / 65536) * n
        e[2] = e[2] + floor(c / 256) % 256 * n
        e[3] = e[3] + c % 256 * n
        e[4] = e[4] + n
    end
    local entries = {}
    for _, e in pairs(buckets) do
        e[1], e[2], e[3] = e[1] / e[4], e[2] / e[4], e[3] / e[4]
        entries[#entries + 1] = e
    end
    local pal, map = medianCut(entries)
    return pal, function(c) return map[key15(c)] end
end

-- ---------------------------------------------------------------------
-- Podglad
-- ---------------------------------------------------------------------
local mode = "list"          -- "list" albo "view"
local view = { index = nil, img = nil, err = nil, scale = 1, cx = 0, cy = 0, fit = true }
local vhb = ui.hitbox()
local renderTimer = nil

local function backdrop() return ui.themeName == "dark" and colors.black or colors.lightGray end

-- Obszar obrazu w pikselach plotna: miedzy paskiem narzedzi a paskiem stanu.
local function area()
    local pw, ph = term.getSize(true)
    return 0, FH, pw, math.max(0, ph - 2 * FH)
end

local function fitScale()
    local img = view.img
    local _, _, aw, ah = area()
    if aw < 1 or ah < 1 then return 1 end
    return math.min(aw / img.w, ah / img.h, img.scale * 4)
end

local function clampView()
    local img = view.img
    local _, _, aw, ah = area()
    local s = view.scale
    local hw, hh = aw / 2 / s, ah / 2 / s
    if img.w <= 2 * hw then view.cx = img.w / 2 else view.cx = math.max(hw, math.min(img.w - hw, view.cx)) end
    if img.h <= 2 * hh then view.cy = img.h / 2 else view.cy = math.max(hh, math.min(img.h - hh, view.cy)) end
end

-- Zakresy pikseli obrazu (od 1) dla kazdej kolumny/wiersza ekranu (albo false).
local function spans(n, origin, s, size)
    local first, last = {}, {}
    for d = 0, n - 1 do
        local i1, i2
        if s >= 1 then
            i1 = floor(origin + (d + 0.5) / s)
            i2 = i1
        else
            i1 = floor(origin + d / s + 1e-9)
            i2 = math.ceil(origin + (d + 1) / s - 1e-9) - 1
            if i2 < i1 then i2 = i1 end
        end
        if i2 < 0 or i1 >= size then
            first[d] = false
        else
            first[d] = math.max(i1, 0) + 1
            last[d] = math.min(i2, size - 1) + 1
        end
    end
    return first, last
end

local function renderImage()
    local img = view.img
    local ax, ay, aw, ah = area()
    if not img or aw < 1 or ah < 1 then return end
    clampView()
    local s = view.scale
    local cs, ce = spans(aw, view.cx - aw / 2 / s, s, img.w)
    local rs, re = spans(ah, view.cy - ah / 2 / s, s, img.h)
    local rows = img.rows

    -- kolory pikseli widoku (srednia z pikseli obrazu pod pikselem ekranu)
    local out, hist, unique = {}, {}, 0
    for dy = 0, ah - 1 do
        local line = {}
        local y1 = rs[dy]
        if y1 then
            local y2 = re[dy]
            for dx = 0, aw - 1 do
                local x1 = cs[dx]
                if x1 then
                    local x2 = ce[dx]
                    local c
                    if x1 == x2 and y1 == y2 then
                        c = rows[y1][x1]
                    else
                        local sr, sg, sb, n = 0, 0, 0, 0
                        for y = y1, y2 do
                            local row = rows[y]
                            for x = x1, x2 do
                                local v = row[x]
                                sr = sr + floor(v / 65536)
                                sg = sg + floor(v / 256) % 256
                                sb = sb + v % 256
                            end
                            n = n + (x2 - x1 + 1)
                        end
                        c = floor(sr / n + 0.5) * 65536 + floor(sg / n + 0.5) * 256 + floor(sb / n + 0.5)
                    end
                    line[dx + 1] = c
                    local h = hist[c]
                    if h then hist[c] = h + 1 else hist[c] = 1; unique = unique + 1 end
                else
                    line[dx + 1] = false
                end
            end
        end
        out[dy + 1] = line
    end

    local pal, mapf = quantize(hist, unique)
    for i, c in ipairs(pal) do term.setPaletteColor(PAL0 + i - 1, c) end
    local back = I(backdrop())
    local pixels = {}
    for dy = 1, ah do
        local line, t = out[dy], {}
        for dx = 1, aw do
            local c = line[dx]
            t[dx] = c and mapf(c) or back
        end
        pixels[dy] = string.char(table.unpack(t))
    end
    term.drawPixels(ax, ay, pixels)
end

local function drawToolbar()
    local cw = math.floor(term.getSize(true) / FW)
    vhb:clear()
    gfill(1, 1, cw, 1, th.panel)
    local n = #files
    local x = 1
    x = x + gbutton(vhb, "back", x, 1, "\171 Lista", "flat")
    x = x + gbutton(vhb, "prev", x, 1, "<", "flat", not view.index or view.index <= 1)
    x = x + gbutton(vhb, "next", x, 1, ">", "flat", not view.index or view.index >= n)
    if view.img then
        x = x + gbutton(vhb, "out", x, 1, "-", "flat")
        x = x + gbutton(vhb, "in", x, 1, "+", "flat")
        if cw >= x + 15 then x = x + gbutton(vhb, "fit", x, 1, "Dopasuj", "flat") end
        if cw >= x + 10 then x = x + gbutton(vhb, "one", x, 1, "1:1", "flat") end
    end
    local label = "Zrzut"
    if cw >= x + #label + 2 then gbutton(vhb, "shot", cw - #label - 1, 1, label, "primary") end
end

local function statusText()
    local f = files[view.index]
    local name = f and f.name or "?"
    if view.err then return name .. " - " .. view.err end
    local img = view.img
    if not img then return name end
    local pct = math.floor(view.scale / img.scale * 100 + 0.5)
    return ("%d/%d  %s  %dx%d  %d%%"):format(view.index or 0, #files, name, img.srcW, img.srcH, pct)
end

local function drawStatus(text, level)
    local pw, ph = term.getSize(true)
    local cw, ch = math.floor(pw / FW), math.floor(ph / FH)
    if ch < 2 then return end
    local fg = level == "error" and th.error or th.statusText
    gfill(1, ch, cw, 1, th.status)
    gwrite(2, ch, ui.trunc(text, cw - 2), fg, th.status)
end

local function drawView()
    drawToolbar()
    local ax, ay, aw, ah = area()
    if view.img then
        renderImage()
    else
        term.drawPixels(ax, ay, I(backdrop()), aw, ah)
        if view.err then
            local cw = math.floor(aw / FW)
            local lines = ui.wrap(view.err, math.max(10, cw - 4))
            local y0 = math.floor((ah / FH - #lines) / 2) + 2
            for i, l in ipairs(lines) do
                gwrite(math.max(1, math.floor((cw - #l) / 2) + 1), y0 + i - 1, l, th.error, backdrop())
            end
        end
    end
    drawStatus(statusText(), view.err and "error")
end

local function scheduleRender()
    if not renderTimer then renderTimer = os.startTimer(0.05) end
end

-- Pasek postepu wczytywania (w trybie graficznym)
local function drawProgress(name, f)
    local ax, ay, aw, ah = area()
    local bw = math.min(aw - 20, 200)
    if bw > 10 and ah > 12 then
        local bx, by = ax + math.floor((aw - bw) / 2), ay + math.floor(ah / 2) - 2
        term.drawPixels(bx, by, I(th.scroll), bw, 5)
        term.drawPixels(bx, by, I(th.accent), math.floor(bw * f), 5)
    end
    drawStatus(("Wczytywanie %s... %d%%"):format(name, math.floor(f * 100)))
end

local yieldId = 0
local function yieldNow()
    -- oddaje sterowanie systemowi (inne okna dzialaja dalej)
    yieldId = yieldId + 1
    os.queueEvent("zrzuty_yield", yieldId)
    repeat
        local _, id = os.pullEvent("zrzuty_yield")
    until id == yieldId
end

local function loadImage(f)
    local ok, attr = pcall(fs.attributes, f.path)
    local mtime = ok and attr and attr.modified or 0
    for i, c in ipairs(cache) do
        if c.path == f.path and c.mtime == mtime then
            table.remove(cache, i)
            table.insert(cache, 1, c)
            return c.img
        end
    end
    local size = fs.getSize(f.path)
    if size > MAX_FILE then return nil, "Plik jest za duzy (" .. ui.formatSize(size) .. ")" end
    local h = fs.open(f.path, "rb")
    if not h then return nil, "Nie mozna otworzyc pliku" end
    local data = h.readAll() or ""
    h.close()
    local img, err = png.decode(data, {
        maxW = 1024, maxH = 1024, background = 0x333333,
        progress = function(p)
            drawProgress(f.name, p)
            yieldNow()
        end,
    })
    data = nil
    if not img then return nil, err end
    table.insert(cache, 1, { path = f.path, mtime = mtime, img = img })
    while #cache > 3 do table.remove(cache) end
    return img
end

local function openIndex(i)
    local f = files[i]
    if not f then return end
    view.index, view.img, view.err = i, nil, nil
    gui.setTitle("Zrzuty ekranu - " .. f.name)
    if mode ~= "view" then
        mode = "view"
        term.setGraphicsMode(2)
    end
    drawToolbar()
    local ax, ay, aw, ah = area()
    term.drawPixels(ax, ay, I(backdrop()), aw, ah)
    drawProgress(f.name, 0)
    local ok, img, err = pcall(loadImage, f)
    if not ok then img, err = nil, img end
    if mode ~= "view" or view.index ~= i then return end
    if img then
        view.img = img
        view.fit = true
        view.scale = fitScale()
        view.cx, view.cy = img.w / 2, img.h / 2
    else
        view.err = tostring(err)
    end
    drawView()
end

local function setScale(s, px, py)
    local img = view.img
    if not img then return end
    local ax, ay, aw, ah = area()
    local fit = fitScale()
    s = math.max(math.min(fit, img.scale) / 2, math.min(img.scale * 8, s))
    px, py = px or (ax + aw / 2), py or (ay + ah / 2)
    -- punkt obrazu pod kursorem zostaje pod kursorem
    local ix = view.cx + (px - ax - aw / 2) / view.scale
    local iy = view.cy + (py - ay - ah / 2) / view.scale
    view.scale = s
    view.fit = math.abs(s - fit) < 1e-9
    view.cx = ix - (px - ax - aw / 2) / s
    view.cy = iy - (py - ay - ah / 2) / s
    drawView()
end

-- Kolejny stopien przyblizenia (x1.25), z zatrzymaniem na 100% i "dopasuj".
local function zoomStep(dir, px, py)
    local img = view.img
    if not img then return end
    local s = view.scale
    local ns = dir > 0 and s * 1.25 or s / 1.25
    for _, stop in ipairs { img.scale, fitScale() } do
        if (s < stop and ns > stop) or (s > stop and ns < stop) then ns = stop end
    end
    setScale(ns, px, py)
end

local function pan(dx, dy)
    local img = view.img
    if not img then return end
    view.cx = view.cx + dx / view.scale
    view.cy = view.cy + dy / view.scale
    drawView()
end

local function zoomedIn()
    local img = view.img
    if not img then return false end
    local _, _, aw, ah = area()
    return img.w * view.scale > aw + 0.5 or img.h * view.scale > ah + 0.5
end

local function closeView()
    if mode ~= "view" then return end
    mode = "list"
    term.setGraphicsMode(0)
    gui.setTitle("Zrzuty ekranu")
end

-- ---------------------------------------------------------------------
-- Zrzut ekranu
-- ---------------------------------------------------------------------
local function takeScreenshot()
    if type(gui.screenshot) ~= "function" or type(gui.minimize) ~= "function" then
        if mode == "view" then closeView() end
        ui.alert("Zrzut ekranu", "Ta wersja pulpitu nie umie robic zrzutow. Uruchom ponownie Iskra OS.")
        return
    end
    local before = {}
    if fs.isDir(folder) then
        for _, name in ipairs(fs.list(folder)) do before[name] = true end
    end
    gui.minimize()
    -- czas na przerysowanie ekranu bez naszego okna
    sleep(math.max(cfg.delay, 0.4))
    local ok, err = gui.screenshot()
    sleep(0.3)
    gui.focus()
    if not ok then
        gui.notify("Zrzut ekranu: " .. tostring(err), "error")
        return
    end
    -- CraftOS-PC zapisuje plik w tle - czekamy, az pojawi sie w folderze
    local newPath
    if isMounted() and fs.combine(folder, "") == MOUNT then
        for _ = 1, 12 do
            for _, name in ipairs(fs.list(folder)) do
                if not before[name] and ext(name) == "png" then newPath = "/" .. fs.combine(folder, name) end
            end
            if newPath then break end
            sleep(0.25)
        end
    end
    refreshFiles()
    if newPath then
        gui.notify("Zapisano zrzut: " .. fs.getName(newPath), "info")
        return indexOf(newPath)
    end
    gui.notify("Zrobiono zrzut (folder screenshots CraftOS-PC)", "info")
end

-- ---------------------------------------------------------------------
-- Lista (tryb tekstowy)
-- ---------------------------------------------------------------------
local hb = ui.hitbox()
local lastClick = { i = nil, t = 0 }

local list = ui.list {
    render = function(f, _, selected, w)
        local fg = ui.th(selected and "selectText" or "fg")
        local muted = selected and fg or ui.th("mutedText")
        local bg = ui.th(selected and "select" or "bg")
        local size = ui.formatSize(f.size or 0)
        local date = w >= 40 and fmtDate(f.modified) or ""
        local right = ui.pad(size, 9, "right") .. (date ~= "" and ("  " .. date) or "") .. " "
        local nameW = math.max(4, w - #right - 3)
        local text = " \7 " .. ui.pad(ui.trunc(f.name, nameW), nameW) .. right
        local fgs = fg .. ui.hex(colors.magenta) .. fg .. string.rep(fg, nameW) .. string.rep(muted, #right)
        return text, fgs, string.rep(bg, #text)
    end,
}

local function folderLabel()
    if fs.combine(folder, "") == MOUNT then return "Zrzuty CraftOS-PC" end
    return folder
end

local function drawList()
    local w, h = term.getSize()
    hb:clear()
    ui.fill(1, 1, w, h, th.bg)
    -- pasek narzedzi
    ui.fill(1, 1, w, 1, th.panel)
    local x = 1
    x = x + ui.button(hb, "shot", x, 1, "Zrob zrzut", "primary") + 1
    local delay = cfg.delay == 0 and "od razu" or ("za " .. cfg.delay .. " s")
    x = x + ui.button(hb, "delay", x, 1, delay, "flat")
    if w >= x + 9 then x = x + ui.button(hb, "folder", x, 1, "Folder", "flat") end
    -- lista
    list.x, list.y, list.w, list.h = 1, 2, w, math.max(1, h - 3)
    list:setItems(files, true)
    list:clamp()
    if #files == 0 then
        local text = fs.isDir(folder) and "Brak plikow PNG w tym folderze." or "Folder nie istnieje."
        if message and messageLevel == "error" then text = message end
        local lines = ui.wrap(text, w - 4)
        for i, l in ipairs(lines) do
            if 2 + i > h - 2 then break end
            ui.write(3, 2 + i, l, th.mutedText, th.bg)
        end
    else
        list:draw()
    end
    -- przyciski
    local f = files[list.sel]
    local bx = 2
    bx = bx + ui.button(hb, "open", bx, h - 1, "Pokaz", "normal", not f) + 1
    local canDelete = f and not fs.isReadOnly(f.path)
    bx = bx + ui.button(hb, "delete", bx, h - 1, "Usun", "danger", not canDelete) + 1
    -- pasek stanu
    ui.fill(1, h, w, 1, th.status)
    local info = message or (folderLabel() .. " - " .. #files .. " " .. (#files == 1 and "plik" or "plikow"))
    ui.write(2, h, ui.trunc(info, w - 2), messageLevel == "error" and th.error or th.statusText, th.status)
end

local function deleteSelected()
    local f = files[list.sel]
    if not f or fs.isReadOnly(f.path) then return end
    if not ui.confirm("Usun", "Usunac plik " .. f.name .. "?") then return end
    local ok, err = pcall(fs.delete, f.path)
    if not ok then gui.notify(tostring(err), "error") end
    for i = #cache, 1, -1 do if cache[i].path == f.path then table.remove(cache, i) end end
    refreshFiles()
end

local function setFolder(path)
    folder = "/" .. fs.combine(path, "")
    cfg.folder = folder
    saveCfg()
    setMessage(nil)
    if fs.combine(folder, "") == MOUNT and not isMounted() then
        local ok, err = mountShots()
        if not ok then setMessage(err, "error") end
    end
    refreshFiles()
    list.sel, list.scroll = 1, 0
end

local function folderMenu(mx, my)
    local items = {
        "Zrzuty CraftOS-PC",
        "Pulpit",
        "Katalog domowy",
        "Inny folder...",
        "-",
        "Folder zrzutow na hoscie...",
    }
    local i = ui.menu(mx, my + 1, items)
    if i == 1 then
        setFolder(MOUNT)
    elseif i == 2 then
        setFolder(gui.desktop() or gui.home())
    elseif i == 3 then
        setFolder(gui.home())
    elseif i == 4 then
        local p = ui.prompt("Folder", "Folder z obrazami PNG:", folder)
        if p and p ~= "" then
            if fs.isDir(p) then setFolder(p) else ui.alert("Folder", p .. " nie jest folderem.") end
        end
    elseif i == 6 then
        local p = ui.prompt("Folder zrzutow", "Folder \"screenshots\" CraftOS-PC na komputerze (hoscie):", cfg.host)
        if p and p ~= "" then
            cfg.host = p
            saveCfg()
            if isMounted() and type(mounter) == "table" then pcall(mounter.unmount, MOUNT) end
            setFolder(MOUNT)
        end
    end
end

-- ---------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------
gui.setTitle("Zrzuty ekranu")
if not (gui.graphics and gui.graphics()) or not term.setGraphicsMode then
    term.setBackgroundColor(th.bg)
    term.clear()
    ui.alert("Zrzuty ekranu", "Ta aplikacja wymaga CraftOS-PC z trybem graficznym.")
    return
end

local startFile
if args[1] then
    local p = "/" .. fs.combine(shell.dir(), args[1])
    if args[1]:sub(1, 1) == "/" then p = "/" .. fs.combine(args[1], "") end
    if fs.isDir(p) then
        folder = p
    elseif fs.exists(p) then
        folder, startFile = "/" .. fs.getDir(p), p
    end
end
if fs.combine(folder, "") == MOUNT and not isMounted() then
    term.setBackgroundColor(th.bg)
    term.clear()
    ui.center(math.floor(select(2, term.getSize()) / 2), "Montowanie folderu zrzutow...", th.mutedText, th.bg)
    local ok, err = mountShots()
    if not ok then setMessage(err, "error") end
end
refreshFiles()
if startFile then
    local i = indexOf(startFile)
    if i then
        list.sel = i
        openIndex(i)
    end
end

local dragStart = nil

local function cellOf(px, py) return math.floor(px / FW) + 1, math.floor(py / FH) + 1 end

local function viewAction(id)
    if id == "back" then
        closeView()
    elseif id == "prev" and view.index and view.index > 1 then
        list.sel = view.index - 1
        openIndex(view.index - 1)
    elseif id == "next" and view.index and view.index < #files then
        list.sel = view.index + 1
        openIndex(view.index + 1)
    elseif id == "in" then
        zoomStep(1)
    elseif id == "out" then
        zoomStep(-1)
    elseif id == "fit" and view.img then
        setScale(fitScale())
    elseif id == "one" and view.img then
        setScale(view.img.scale)
    elseif id == "shot" then
        local i = takeScreenshot()
        if mode == "view" then
            if i then
                list.sel = i
                openIndex(i)
            else
                drawView()
            end
        end
    end
end

while true do
    if mode == "list" then drawList() end
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if mode == "view" then
        if name == "mouse_click" then
            local cx, cy = cellOf(ev[3], ev[4])
            local id = vhb:test(cx, cy)
            if id then
                viewAction(id)
            elseif ev[2] == 1 then
                dragStart = { x = ev[3], y = ev[4], cx = view.cx, cy = view.cy }
            elseif ev[2] == 2 then
                closeView()
            end
        elseif name == "mouse_drag" and dragStart and view.img then
            view.cx = dragStart.cx - (ev[3] - dragStart.x) / view.scale
            view.cy = dragStart.cy - (ev[4] - dragStart.y) / view.scale
            scheduleRender()
        elseif name == "mouse_up" then
            dragStart = nil
        elseif name == "mouse_scroll" then
            zoomStep(-ev[2], ev[3], ev[4])
        elseif name == "timer" and ev[2] == renderTimer then
            renderTimer = nil
            drawView()
        elseif name == "key" then
            local k = ev[2]
            local _, _, aw, ah = area()
            if k == keys.backspace or k == keys.enter or k == keys.numPadEnter then
                closeView()
            elseif k == keys.pageUp then
                viewAction("prev")
            elseif k == keys.pageDown then
                viewAction("next")
            elseif k == keys.left or k == keys.right then
                if zoomedIn() then pan((k == keys.left and -1 or 1) * aw / 4, 0)
                else viewAction(k == keys.left and "prev" or "next") end
            elseif k == keys.up or k == keys.down then
                if zoomedIn() then pan(0, (k == keys.up and -1 or 1) * ah / 4) end
            end
        elseif name == "char" then
            -- znaki (a nie klawisze): "+" bywa na roznych klawiszach
            local c = ev[2]
            if c == "+" or c == "=" then viewAction("in")
            elseif c == "-" then viewAction("out")
            elseif c == "0" then viewAction("fit")
            elseif c == "1" then viewAction("one") end
        elseif name == "term_resize" then
            if view.img and view.fit then view.scale = fitScale() end
            drawView()
        elseif name == "iskra_theme" then
            drawView()
        end
    else
        if name == "mouse_click" then
            local id = hb:test(ev[3], ev[4])
            if id == "shot" then
                local i = takeScreenshot()
                if i then list.sel = i; list:ensureVisible() end
            elseif id == "delay" then
                local idx = 1
                for j, d in ipairs(DELAYS) do if d == cfg.delay then idx = j end end
                cfg.delay = DELAYS[idx % #DELAYS + 1]
                saveCfg()
            elseif id == "folder" then
                folderMenu(ev[3], ev[4])
            elseif id == "open" then
                openIndex(list.sel)
            elseif id == "delete" then
                deleteSelected()
            else
                local i = list:click(ev[3], ev[4])
                if i then
                    local t = os.epoch("utc")
                    if lastClick.i == i and t - lastClick.t < 500 then
                        lastClick.i = nil
                        openIndex(i)
                    else
                        lastClick.i, lastClick.t = i, t
                    end
                end
            end
        elseif name == "mouse_scroll" then
            list:scrollBy(ev[2])
        elseif name == "key" then
            local k = ev[2]
            if not list:key(k) then
                if k == keys.enter or k == keys.numPadEnter then
                    openIndex(list.sel)
                elseif k == keys.delete then
                    deleteSelected()
                elseif k == keys.f5 then
                    setMessage(nil)
                    refreshFiles()
                end
            end
        elseif name == "iskra_focus" and ev[2] then
            refreshFiles()
        end
    end
end
