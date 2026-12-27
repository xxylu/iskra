--[[
  Iskra OS - Paint (wersja graficzna): rysunki .nfp
  Uzycie: paint [plik.nfp]   - bez argumentu: nowy rysunek 24 x 12

  Piksel rysunku .nfp to jedna komorka ekranu tekstowego (6 x 9 pikseli),
  wiec plotno pokazuje go jako prostokat 2:3 - tak, jak bedzie wygladal na
  ekranie. 100% = prawdziwa wielkosc. Przezroczyste piksele - szachownica.

  Narzedzia: olowek (P), linia (L), prostokat (R), wypelnianie (F),
  gumka (E), pipeta (I). Lewy przycisk myszy rysuje kolorem glownym,
  prawy - drugim kolorem (X zamienia kolory). Kolko myszy przewija,
  Ctrl+kolko i +/- zmieniaja powiekszenie.
  Ctrl+N nowy, Ctrl+O otworz, Ctrl+S zapisz, Ctrl+Z cofnij, Ctrl+Y ponow.
  Bez trybu graficznego - paint z CraftOS (tui.lua).
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local pui = papp.pui
local SYSTEM = pui.SYSTEM

local A = papp.new { colors = {
    light = { chk1 = 0xFFFFFF, chk2 = 0xDCDCE0 },
    dark = { chk1 = 0x4A4A4E, chk2 = 0x3A3A3E },
} }
local TBH, BBH = 24, 22
local MAXW, MAXH = 200, 200
local NONE = -1                              -- przezroczysty piksel
local HEX = "0123456789abcdef"
-- kolejnosc kolorow w palecie (jasne -> ciemne, potem wedlug barwy)
local ORDER = { 0, 8, 7, 15, 12, 14, 1, 4, 5, 13, 9, 3, 11, 10, 2, 6 }
-- powiekszenia: szerokosc piksela rysunku (wysokosc = 1,5 x); 6 = 100%
local ZOOM = { 2, 4, 6, 8, 10, 12, 16, 20, 24 }

local TOOLS = {
    { id = "pencil", sym = "pencil", name = "Ołówek", key = "p" },
    { id = "line", sym = "line", name = "Linia", key = "l" },
    { id = "rect", sym = "rect", name = "Prostokąt", key = "r" },
    { id = "fill", sym = "bucket", name = "Wypełnianie", key = "f" },
    { id = "eraser", sym = "eraser", name = "Gumka", key = "e" },
    { id = "picker", sym = "picker", name = "Pipeta", key = "i" },
}
local TOOL_BY = {}
for _, t in ipairs(TOOLS) do TOOL_BY[t.id] = t end

-- ---------------------------------------------------------------------
-- Stan
-- ---------------------------------------------------------------------
local img = nil                              -- { w, h, px = { [y] = { [x] = kolor } } }
local doc = { path = nil, dirty = false }
local tool, lastTool = "pencil", "pencil"
local primary, secondary = 15, NONE
local zoom = 3
local sx, sy = 0, 0                          -- przewiniecie plotna (piksele)
local undoStack, redoStack = {}, {}
local stroke = nil                           -- rysowanie myszka w toku
local preview = nil                          -- podglad linii / prostokata: [y * 4096 + x] = kolor
local hover = nil                            -- piksel rysunku pod kursorem { x, y }
local G = { x0 = 0, y0 = 0, pw = 6, ph = 9 } -- geometria plotna z ostatniego rysowania
local area = { x = 0, y = 0, w = 1, h = 1 }
local mods = { ctrl = false, shift = false }
local hdrag = nil

local function short(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

local function blank(w, h)
    local px = {}
    for y = 1, h do
        local row = {}
        for x = 1, w do row[x] = NONE end
        px[y] = row
    end
    return { w = w, h = h, px = px }
end

local function copyImage(src)
    local px = {}
    for y = 1, src.h do
        local r, s = {}, src.px[y]
        for x = 1, src.w do r[x] = s[x] end
        px[y] = r
    end
    return { w = src.w, h = src.h, px = px }
end

local function docName() return doc.path and fs.getName(doc.path) or "Bez tytułu" end

local lastTitle
local function updateTitle()
    local t = "Paint - " .. pui.ascii(docName()) .. (doc.dirty and " *" or "")
    if t ~= lastTitle then
        gui.setTitle(t)
        lastTitle = t
    end
end

-- ---------------------------------------------------------------------
-- Pliki .nfp
-- ---------------------------------------------------------------------
local function parse(data)
    local lines = {}
    data = data:gsub("\r", "")
    for line in (data .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    while #lines > 0 and not lines[#lines]:find("%S") do lines[#lines] = nil end
    local w = 1
    for _, l in ipairs(lines) do w = max(w, #l) end
    local h = max(1, #lines)
    w, h = min(w, MAXW), min(h, MAXH)
    local out = blank(w, h)
    for y = 1, min(h, #lines) do
        local l, row = lines[y]:lower(), out.px[y]
        for x = 1, min(w, #l) do
            local c = HEX:find(l:sub(x, x), 1, true)
            row[x] = c and (c - 1) or NONE
        end
    end
    return out
end

local function serialize(im)
    local out = {}
    for y = 1, im.h do
        local row, t = im.px[y], {}
        for x = 1, im.w do
            local c = row[x]
            t[x] = c == NONE and " " or HEX:sub(c + 1, c + 1)
        end
        out[y] = table.concat(t)
    end
    return table.concat(out, "\n") .. "\n"
end

local function fitZoom()
    local aw, ah = max(40, area.w - 16), max(30, area.h - 12)
    local z = 1
    for i, pw in ipairs(ZOOM) do
        if img.w * pw <= aw and img.h * pw * 1.5 <= ah then z = i end
    end
    zoom = min(z, 6)
    sx, sy = 0, 0
end

local function setImage(im, path)
    img = im
    doc.path, doc.dirty = path, false
    undoStack, redoStack = {}, {}
    stroke, preview = nil, nil
    fitZoom()
end

local function loadFile(path)
    local h = fs.open(path, "r")
    if not h then return nil, "Nie można otworzyć pliku " .. path end
    local data = h.readAll() or ""
    h.close()
    setImage(parse(data), path)
    return true
end

local function writeFile(path, data)
    local h, err = fs.open(path, "w")
    if not h then error(err or ("Nie można zapisać " .. path), 0) end
    h.write(data)
    h.close()
end

local function saveAs(path)
    local data = serialize(img)
    local ok, err = pcall(writeFile, path, data)
    if not ok then
        err = short(err)
        if err:find("Access denied", 1, true) or err:find("Brak uprawnien", 1, true) then
            if not A:asRoot("Zapis w " .. path .. " wymaga hasła roota.", writeFile, path, data) then return false end
        else
            A:alert("Zapisz", err)
            return false
        end
    end
    doc.path, doc.dirty = path, false
    A:say("Zapisano " .. fs.getName(path))
    return true
end

local function askPath(title, default)
    local p = A:prompt(title, "Ścieżka do rysunku:", default)
    if not p or p == "" then return nil end
    if p:sub(1, 1) ~= "/" then p = "/" .. fs.combine(gui.home(), p) end
    return p
end

local function defaultDir() return "/" .. fs.combine(gui.desktop and gui.desktop() or gui.home(), "") end

local function save(as)
    local path = doc.path
    if as or not path then
        path = askPath(as and "Zapisz jako" or "Zapisz", doc.path or fs.combine(defaultDir(), "rysunek.nfp"))
        if not path then return false end
        if not path:lower():match("%.nfp$") then path = path .. ".nfp" end
        if path:sub(1, 1) ~= "/" then path = "/" .. path end
        if fs.isDir(path) then
            A:alert("Zapisz", path .. " to folder.")
            return false
        end
        if path ~= doc.path and fs.exists(path) and not A:confirm("Zapisz", "Plik " .. fs.getName(path) .. " już istnieje. Zastąpić go?", "Zastąp", "Anuluj", true) then
            return false
        end
    end
    return saveAs(path)
end

local function confirmDiscard()
    if not doc.dirty then return true end
    local r = A:dialog {
        title = "Zapisać zmiany?",
        text = "Rysunek " .. docName() .. " ma niezapisane zmiany. Jeśli go nie zapiszesz, zostaną utracone.",
        buttons = { "Zapisz", "Nie zapisuj", "Anuluj" },
    }
    if r == 1 then return save() end
    return r == 2
end

-- "24x12" -> 24, 12
local function parseSize(s)
    local w, h = tostring(s or ""):match("^%s*(%d+)%s*[xX%*,; ]%s*(%d+)%s*$")
    w, h = tonumber(w), tonumber(h)
    if not w or w < 1 or h < 1 or w > MAXW or h > MAXH then return nil end
    return w, h
end

local function askSize(title, w, h)
    while true do
        local s = A:prompt(title, ("Rozmiar w pikselach (szerokość x wysokość, najwyżej %d x %d):"):format(MAXW, MAXH), w .. " x " .. h)
        if not s then return nil end
        local nw, nh = parseSize(s)
        if nw then return nw, nh end
        A:alert(title, "Wpisz rozmiar w postaci 24 x 12.")
    end
end

local function newImage()
    if not confirmDiscard() then return end
    local w, h = askSize("Nowy rysunek", img and img.w or 24, img and img.h or 12)
    if not w then return end
    setImage(blank(w, h), nil)
end

local function openImage()
    if not confirmDiscard() then return end
    local dir = doc.path and ("/" .. fs.getDir(doc.path)) or defaultDir()
    local p = askPath("Otwórz", fs.combine(dir, "") == "" and "/" or ("/" .. fs.combine(dir, "") .. "/"))
    if not p then return end
    if fs.isDir(p) then return A:alert("Otwórz", p .. " to folder.") end
    if not fs.exists(p) then
        if not A:confirm("Otwórz", "Plik " .. p .. " nie istnieje. Utworzyć nowy rysunek?", "Utwórz", "Anuluj") then return end
        setImage(blank(24, 12), p)
        return
    end
    local ok, err = loadFile(p)
    if not ok then A:alert("Otwórz", err) end
end

-- ---------------------------------------------------------------------
-- Edycja
-- ---------------------------------------------------------------------
local function checkpoint()
    undoStack[#undoStack + 1] = copyImage(img)
    if #undoStack > 60 then table.remove(undoStack, 1) end
    redoStack = {}
end

local function changed() doc.dirty = true end

local function undo()
    local st = table.remove(undoStack)
    if not st then return end
    redoStack[#redoStack + 1] = img
    img = st
    changed()
end
local function redo()
    local st = table.remove(redoStack)
    if not st then return end
    undoStack[#undoStack + 1] = img
    img = st
    changed()
end

local function plot(x, y, c, target)
    if x >= 1 and y >= 1 and x <= img.w and y <= img.h then
        if target then target[y * 4096 + x] = c else img.px[y][x] = c end
    end
end

local function line(x1, y1, x2, y2, c, target)
    local dx, dy = abs(x2 - x1), -abs(y2 - y1)
    local stx, sty = x1 < x2 and 1 or -1, y1 < y2 and 1 or -1
    local err = dx + dy
    while true do
        plot(x1, y1, c, target)
        if x1 == x2 and y1 == y2 then break end
        local e2 = 2 * err
        if e2 >= dy then err = err + dy x1 = x1 + stx end
        if e2 <= dx then err = err + dx y1 = y1 + sty end
    end
end

local function rect(x1, y1, x2, y2, c, target)
    if x1 > x2 then x1, x2 = x2, x1 end
    if y1 > y2 then y1, y2 = y2, y1 end
    for x = x1, x2 do plot(x, y1, c, target) plot(x, y2, c, target) end
    for y = y1, y2 do plot(x1, y, c, target) plot(x2, y, c, target) end
end

local function flood(x, y, c)
    local px = img.px
    local target = px[y][x]
    if target == c then return false end
    local w, h = img.w, img.h
    local stack = { y * 4096 + x }
    while #stack > 0 do
        local k = table.remove(stack)
        local yy = floor(k / 4096)
        local xx = k - yy * 4096
        if xx >= 1 and yy >= 1 and xx <= w and yy <= h and px[yy][xx] == target then
            px[yy][xx] = c
            stack[#stack + 1] = k + 1
            stack[#stack + 1] = k - 1
            stack[#stack + 1] = k + 4096
            stack[#stack + 1] = k - 4096
        end
    end
    return true
end

local function resizeImage(w, h)
    local out = blank(w, h)
    for y = 1, min(h, img.h) do
        for x = 1, min(w, img.w) do out.px[y][x] = img.px[y][x] end
    end
    checkpoint()
    img = out
    changed()
end

local function setTool(id)
    if id ~= "picker" then lastTool = id end
    tool = id
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local function colorIdx(c) return A.pal:color(SYSTEM[c]) end

-- jasny kolor? (do wyboru koloru obwodki)
local function light(c)
    local v = SYSTEM[c]
    local r, g, b = floor(v / 65536) % 256, floor(v / 256) % 256, v % 256
    return r * 0.3 + g * 0.59 + b * 0.11 > 140
end

-- szachownica (przezroczystosc) w prostokacie; kratki 4 px od (ox, oy)
local function checker(x, y, w, h, ox, oy)
    local S, c1, c2 = A.S, A.TH.chk1, A.TH.chk2
    local cs = 4
    local yy = y
    while yy < y + h do
        local by = floor((yy - oy) / cs)
        local ye = min(y + h, oy + (by + 1) * cs)
        local xx = x
        while xx < x + w do
            local bx = floor((xx - ox) / cs)
            local xe = min(x + w, ox + (bx + 1) * cs)
            S:fill(xx, yy, xe - xx, ye - yy, (bx + by) % 2 == 0 and c1 or c2)
            xx = xe
        end
        yy = ye
    end
end

local function outline(x, y, w, h, c)
    local S = A.S
    S:fill(x, y, w, 1, c)
    S:fill(x, y + h - 1, w, 1, c)
    S:fill(x, y, 1, h, c)
    S:fill(x + w - 1, y, 1, h, c)
end

local function drawToolbar()
    local W = A.W
    A:bar(0, TBH)
    local x = 6
    x = x + A:tool("menu", x, 4, "menu") + 4
    x = x + A:tool("undo", x, 4, "undo", nil, { disabled = #undoStack == 0 }) + 2
    x = x + A:tool("redo", x, 4, "redo", nil, { disabled = #redoStack == 0 }) + 8
    for _, t in ipairs(TOOLS) do
        x = x + A:tool("tool", x, 4, t.sym, nil, { on = tool == t.id, data = t.id, key = "t_" .. t.id }) + 2
    end
    -- powiekszenie
    local label = floor(ZOOM[zoom] * 100 / 6 + 0.5) .. "%"
    local pw = A:toolWidth("plus")
    local rx = W - 6 - pw
    A:tool("zoomin", rx, 4, "plus", nil, { disabled = zoom >= #ZOOM })
    local lw = 28
    if rx - lw - pw - 2 > x then
        A:center(rx - lw, lw, 9, label, A.TH.sub)
        A.hb:add("zoomfit", rx - lw, 4, lw, 16)
        A:tool("zoomout", rx - lw - pw, 4, "minus", nil, { disabled = zoom <= 1 })
    end
end

local function drawCanvas()
    local S, TH, pal, W, H = A.S, A.TH, A.pal, A.W, A.H
    local ax, ay, aw, ah = 0, TBH, W, H - TBH - BBH
    area.x, area.y, area.w, area.h = ax, ay, aw, ah
    S:fill(ax, ay, aw, ah, TH.page)
    local pw = ZOOM[zoom]
    local ph = floor(pw * 1.5)
    local iw, ih = img.w * pw, img.h * ph
    local x0, y0
    if iw <= aw - 16 then
        sx = 0
        x0 = ax + floor((aw - iw) / 2)
    else
        sx = max(0, min(sx, iw - aw + 16))
        x0 = ax + 8 - sx
    end
    if ih <= ah - 12 then
        sy = 0
        y0 = ay + floor((ah - ih) / 2)
    else
        sy = max(0, min(sy, ih - ah + 12))
        y0 = ay + 6 - sy
    end
    G.x0, G.y0, G.pw, G.ph = x0, y0, pw, ph
    local old = S:clip(ax, ay, aw, ah)
    S:shadow(x0, y0, iw, ih, 0, pal, 1.2)
    local idx = {}
    for c = 0, 15 do idx[c] = colorIdx(c) end
    local pv = preview
    for y = 1, img.h do
        local py = y0 + (y - 1) * ph
        if py + ph > ay and py < ay + ah then
            local row = img.px[y]
            for x = 1, img.w do
                local px = x0 + (x - 1) * pw
                if px + pw > ax and px < ax + aw then
                    local c = row[x]
                    if pv then
                        local p = pv[y * 4096 + x]
                        if p then c = p end
                    end
                    if c == NONE then
                        checker(px, py, pw, ph, x0, y0)
                    else
                        S:fill(px, py, pw, ph, idx[c])
                    end
                end
            end
        end
    end
    -- piksel pod kursorem
    if hover and pw >= 4 and not stroke then
        local c = img.px[hover.y][hover.x]
        local oc = (c == NONE) and TH.text or (light(c) and idx[15] or idx[0])
        outline(x0 + (hover.x - 1) * pw, y0 + (hover.y - 1) * ph, pw, ph, oc)
    end
    S:unclip(old)
    A.hb:add("canvas", ax, ay, aw, ah)
    -- paski przewijania (nad plotnem)
    A:scrollbar("vscroll", W - 5, ay, ah, ih + 12, ah, sy)
    local totalW = iw + 16
    if totalW > aw then
        local th = max(12, floor(aw * aw / totalW))
        local maxOff = totalW - aw
        local tx = ax + floor((aw - th) * min(1, sx / maxOff) + 0.5)
        S:rrect(tx + 1, ay + ah - 4, th - 2, 3, 1, TH.scroll, pal)
        A.hb:add("hscroll", ax, ay + ah - 7, aw - 8, 8, { x = ax, w = aw, th = th, max = maxOff })
    end
end

-- kolorowy kwadrat (probka koloru) z obwodka
local function swatch(x, y, s, c)
    local S, TH, pal = A.S, A.TH, A.pal
    S:rrect(x - 1, y - 1, s + 2, s + 2, 4, TH.side, pal, TH.side)
    if c == NONE then
        checker(x, y, s, s, x, y)
        S:roundCorners(x, y, s, s, 3, TH.side, pal)
    else
        S:rrect(x, y, s, s, 3, pal:mix(colorIdx(c), TH.text, 0.22), pal, TH.side)
        S:rrect(x + 1, y + 1, s - 2, s - 2, 2, colorIdx(c), pal)
    end
end

local function drawPalette()
    local S, TH, pal, W, H = A.S, A.TH, A.pal, A.W, A.H
    local by = H - BBH
    A:bar(by, BBH, true)
    -- kolor glowny i drugi (klikniecie zamienia)
    local qx, qy = 8, by + 3
    swatch(qx + 7, qy + 6, 10, secondary)
    swatch(qx, qy, 11, primary)
    A.hb:add("swap", qx, qy, 18, 17)
    -- kolka palety; po prawej rozmiar rysunku (i piksel pod kursorem, gdy
    -- jest miejsce - rozstaw kolek od niego nie zalezy)
    local x = qx + 18 + 10
    local slots = #ORDER + 1
    local free = W - x - 8
    local info = img.w .. " x " .. img.h
    local iw = A:width(info)
    local step = max(11, min(15, floor((free - iw - 10) / slots)))
    local room = free - step * slots - 6
    if iw > room then
        info, iw = nil, 0
    elseif hover then
        local full = hover.x .. ", " .. hover.y .. "   " .. info
        if A:width(full) <= room then info, iw = full, A:width(full) end
    end
    local d = step - 3
    local dy = by + 1 + floor((BBH - 1 - d) / 2)
    local function ring(cx, c)
        S:disc(cx - 2, dy - 2, d + 4, c, pal, TH.side)
        S:disc(cx - 1, dy - 1, d + 2, TH.side, pal, c)
    end
    for i = 1, slots do
        local c = ORDER[i] or NONE
        local cx = x + (i - 1) * step
        if c == primary then
            ring(cx, TH.accent)
        elseif c == secondary then
            ring(cx, TH.sub)
        elseif A.hover == "col" .. c then
            ring(cx, TH.toolHover)
        end
        if c == NONE then
            S:disc(cx, dy, d, pal:mix(TH.chk1, TH.text, 0.25), pal, TH.side)
            S:disc(cx + 1, dy + 1, d - 2, TH.chk1, pal, TH.side)
            for k = 2, d - 3 do S:set(cx + d - 1 - k, dy + k, TH.danger) end
        else
            local ci = colorIdx(c)
            S:disc(cx, dy, d, pal:mix(ci, TH.text, 0.25), pal, TH.side)
            S:disc(cx + 1, dy + 1, d - 2, ci, pal, pal:mix(ci, TH.text, 0.25))
        end
        A.hb:add("col", cx - 1, by + 1, step, BBH - 1, c, "col" .. c)
    end
    if info then A:text(W - 8 - iw, by + 8, info, TH.sub) end
end

function A:draw()
    self.toastLift = BBH
    drawToolbar()
    drawCanvas()
    drawPalette()
    updateTitle()
end

-- ---------------------------------------------------------------------
-- Mysz na plotnie
-- ---------------------------------------------------------------------
local function cellAt(mx, my)
    return floor((mx - G.x0) / G.pw) + 1, floor((my - G.y0) / G.ph) + 1
end
local function inside(x, y) return x >= 1 and y >= 1 and x <= img.w and y <= img.h end
local function clampCell(x, y) return max(1, min(img.w, x)), max(1, min(img.h, y)) end

local function strokeColor(btn)
    if tool == "eraser" then return NONE end
    return btn == 2 and secondary or primary
end

local function startStroke(btn, mx, my)
    local x, y = cellAt(mx, my)
    if not inside(x, y) then return false end
    if tool == "picker" then
        local c = img.px[y][x]
        if btn == 2 then secondary = c else primary = c end
        setTool(lastTool)
        return true
    elseif tool == "fill" then
        checkpoint()
        if flood(x, y, strokeColor(btn)) then changed() else table.remove(undoStack) end
        return true
    end
    stroke = { btn = btn, c = strokeColor(btn), x1 = x, y1 = y, x = x, y = y }
    if tool == "pencil" or tool == "eraser" then
        checkpoint()
        plot(x, y, stroke.c)
        changed()
    else
        preview = {}
        plot(x, y, stroke.c, preview)
    end
    return true
end

local function dragStroke(mx, my)
    if not stroke then return false end
    local x, y = cellAt(mx, my)
    if tool == "pencil" or tool == "eraser" then
        if x == stroke.x and y == stroke.y then return false end
        line(stroke.x, stroke.y, x, y, stroke.c)
        stroke.x, stroke.y = x, y
    else
        x, y = clampCell(x, y)
        if x == stroke.x and y == stroke.y then return false end
        stroke.x, stroke.y = x, y
        preview = {}
        local f = tool == "line" and line or rect
        f(stroke.x1, stroke.y1, x, y, stroke.c, preview)
    end
    return true
end

local function endStroke()
    if not stroke then return false end
    if tool == "line" or tool == "rect" then
        checkpoint()
        local f = tool == "line" and line or rect
        f(stroke.x1, stroke.y1, stroke.x, stroke.y, stroke.c)
        changed()
    end
    stroke, preview = nil, nil
    return true
end

local function setZoom(z, mx, my)
    z = max(1, min(#ZOOM, z))
    if z == zoom then return end
    mx = mx or (area.x + area.w / 2)
    my = my or (area.y + area.h / 2)
    -- punkt rysunku pod (mx, my) zostaje na miejscu
    local fx, fy = (mx - G.x0) / G.pw, (my - G.y0) / G.ph
    zoom = z
    local pw = ZOOM[z]
    local ph = floor(pw * 1.5)
    sx = floor(fx * pw - (mx - area.x) + 8 + 0.5)
    sy = floor(fy * ph - (my - area.y) + 6 + 0.5)
end

-- ---------------------------------------------------------------------
-- Menu
-- ---------------------------------------------------------------------
local function fileMenu(x, y)
    local c = A:menu(x, y, {
        { label = "Nowy rysunek...", hint = "Ctrl+N" },
        { label = "Otwórz...", hint = "Ctrl+O" },
        { label = "Zapisz", hint = "Ctrl+S" },
        { label = "Zapisz jako..." },
        "-",
        { label = "Rozmiar rysunku..." },
        { label = "Wyczyść rysunek" },
        "-",
        { label = "Ustaw jako tapetę", disabled = not gui.setWallpaperImage },
    })
    if c == 1 then newImage()
    elseif c == 2 then openImage()
    elseif c == 3 then save()
    elseif c == 4 then save(true)
    elseif c == 6 then
        local w, h = askSize("Rozmiar rysunku", img.w, img.h)
        if w and (w ~= img.w or h ~= img.h) then resizeImage(w, h) end
    elseif c == 7 then
        checkpoint()
        img = blank(img.w, img.h)
        changed()
    elseif c == 9 then
        if (doc.dirty or not doc.path) and not save() then return end
        local ok, err = gui.setWallpaperImage(doc.path)
        if ok == false then A:say(err or "Nie udało się ustawić tapety", "error") else A:say("Ustawiono tapetę") end
    end
end

-- ---------------------------------------------------------------------
-- Start i petla
-- ---------------------------------------------------------------------
-- obszar plotna przed pierwszym rysowaniem (do dopasowania powiekszenia)
area.x, area.y, area.w, area.h = 0, TBH, A.W, A.H - TBH - BBH
if args[1] then
    local p = args[1]
    if p:sub(1, 1) ~= "/" then p = "/" .. fs.combine(shell and shell.dir() or "", p) end
    if fs.isDir(p) then
        setImage(blank(24, 12), nil)
        A:say(p .. " to folder", "error")
    elseif fs.exists(p) then
        local ok, err = loadFile(p)
        if not ok then
            setImage(blank(24, 12), nil)
            A:say(err, "error")
        end
    else
        setImage(blank(24, 12), p)   -- nowy plik (zapis go utworzy)
    end
else
    setImage(blank(24, 12), nil)
end

function A:onTerminate()
    return confirmDiscard()
end

local function onKey(k)
    if k == keys.leftCtrl or k == keys.rightCtrl then mods.ctrl = true return false end
    if k == keys.leftShift or k == keys.rightShift then mods.shift = true return false end
    if not mods.ctrl then return false end
    if k == keys.s then save(mods.shift)
    elseif k == keys.o then openImage()
    elseif k == keys.n then newImage()
    elseif k == keys.z then undo()
    elseif k == keys.y then redo()
    else return false end
    return true
end

local CHAR_TOOL = {}
for _, t in ipairs(TOOLS) do CHAR_TOOL[t.key] = t.id end

A:run(function(ev)
    local name = ev[1]
    if name == "key" then
        return onKey(ev[2])
    elseif name == "key_up" then
        local k = ev[2]
        if k == keys.leftCtrl or k == keys.rightCtrl then mods.ctrl = false end
        if k == keys.leftShift or k == keys.rightShift then mods.shift = false end
    elseif name == "char" then
        if mods.ctrl then return end
        local ch = ev[2]:lower()
        if CHAR_TOOL[ch] then setTool(CHAR_TOOL[ch]) return true end
        if ch == "x" then primary, secondary = secondary, primary return true end
        if ch == "+" or ch == "=" then setZoom(zoom + 1) return true end
        if ch == "-" then setZoom(zoom - 1) return true end
        if ch == "0" then fitZoom() return true end
    elseif name == "mouse_click" then
        local btn, x, y = ev[2], ev[3], ev[4]
        local z = A.hb:test(x, y)
        local id = z and z.id
        hdrag = nil
        if id == "menu" then
            fileMenu(z.x, z.y + z.h + 2)
        elseif id == "undo" then undo()
        elseif id == "redo" then redo()
        elseif id == "tool" then setTool(z.data)
        elseif id == "zoomin" then setZoom(zoom + 1)
        elseif id == "zoomout" then setZoom(zoom - 1)
        elseif id == "zoomfit" then fitZoom()
        elseif id == "swap" then primary, secondary = secondary, primary
        elseif id == "col" then
            if btn == 2 then secondary = z.data else primary = z.data end
            if tool == "eraser" or tool == "picker" then setTool("pencil") end
        elseif id == "vscroll" then
            hdrag = "v"
            sy = A:scrollTo(z, y)
        elseif id == "hscroll" then
            hdrag = z.data
            local g = z.data
            sx = floor(max(0, min(1, (x - g.x - g.th / 2) / max(1, g.w - g.th))) * g.max + 0.5)
        elseif id == "canvas" then
            startStroke(btn, x, y)
        end
        return true
    elseif name == "mouse_drag" then
        local x, y = ev[3], ev[4]
        if hdrag == "v" then
            local z = A.hb:test(A.W - 4, y)
            if z and z.id == "vscroll" then sy = A:scrollTo(z, y) end
            return true
        elseif hdrag then
            local g = hdrag
            sx = floor(max(0, min(1, (x - g.x - g.th / 2) / max(1, g.w - g.th))) * g.max + 0.5)
            return true
        end
        local cx, cy = cellAt(x, y)
        hover = inside(cx, cy) and { x = cx, y = cy } or nil
        return dragStroke(x, y)
    elseif name == "mouse_up" then
        hdrag = nil
        return endStroke()
    elseif name == "mouse_move" then
        local x, y = ev[3], ev[4]
        local h = nil
        if x and y >= area.y and y < area.y + area.h then
            local cx, cy = cellAt(x, y)
            if inside(cx, cy) then h = { x = cx, y = cy } end
        end
        local changedHover = (h == nil) ~= (hover == nil) or (h and (h.x ~= hover.x or h.y ~= hover.y))
        hover = h
        return changedHover and true or nil
    elseif name == "mouse_scroll" then
        local dir, x, y = ev[2], ev[3], ev[4]
        if mods.ctrl then
            setZoom(zoom - dir, x, y)
        elseif mods.shift then
            sx = sx + dir * 24
        else
            sy = sy + dir * 18
        end
        return true
    elseif name == "iskra_focus" then
        mods.ctrl, mods.shift = false, false
        if not ev[2] then hover = nil end
        return true
    end
end)
