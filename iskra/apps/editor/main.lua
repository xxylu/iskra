--[[
  Iskra OS - Edytor (wersja graficzna)
  Uzycie: editor [plik]   - bez argumentu: nowy dokument

  Prosty edytor tekstu jak TextEdit: czcionka proporcjonalna z polskimi
  literami (pliki w UTF-8), zawijanie wierszy do szerokosci okna,
  zaznaczanie myszka i Shift+strzalki, schowek systemu, cofanie.

  Klawisze: Ctrl+N nowy, Ctrl+O otworz, Ctrl+S zapisz, Ctrl+Z cofnij,
  Ctrl+Y ponow, Ctrl+A zaznacz wszystko, Ctrl+C/X/V kopiuj/wytnij/wklej,
  Ctrl+F szukaj (Enter - nastepne). Prawy przycisk - menu edycji.
  Zamkniecie okna z niezapisanymi zmianami pyta o zapis.
  Bez trybu graficznego - edit z CraftOS (tui.lua).
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end

local floor, max, min = math.floor, math.max, math.min
local byte, char = string.byte, string.char
local pui = papp.pui

local A = papp.new { colors = {
    light = { textSel = 0xB3D7FF, found = 0xFFE08A },
    dark = { textSel = 0x3F638B, found = 0x7A6420 },
} }
local F = A.F
local TBH, STH, FBH, LH, PAD = 24, 16, 22, 11, 10

-- ---------------------------------------------------------------------
-- Dokument
-- ---------------------------------------------------------------------
local doc = { path = nil, lines = { "" }, dirty = false, crlf = false }
local cur = { l = 1, c = 0 }       -- kursor: linia i bajt w linii (0 = przed pierwszym znakiem)
local anchor = nil                 -- poczatek zaznaczenia (albo nil)
local wantX = nil                  -- zapamietana kolumna (piksele) dla strzalek gora/dol
local scroll = 0
local undoStack, redoStack = {}, {}
local lastKind, lastTime = nil, 0
local mods = { ctrl = false, shift = false }
local find = nil                   -- pasek szukania: { field, focus }
local blink, blinkTimer = true, nil
local area = { x = 0, y = 0, w = 0, h = 0 }
local words = nil

local function short(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

local function docName() return doc.path and fs.getName(doc.path) or "Bez tytułu" end

local lastTitle = nil
local function updateTitle()
    local t = "Edytor - " .. pui.ascii(docName()) .. (doc.dirty and " *" or "")
    if t ~= lastTitle then
        gui.setTitle(t)
        lastTitle = t
    end
end

-- znaki Latin-1 z klawiatury CC (jeden bajt >= 0x80) -> UTF-8
local function toUtf8(s)
    return (s:gsub("[\128-\255]", function(c)
        local b = byte(c)
        return char(0xC0 + floor(b / 64), 0x80 + b % 64)
    end))
end

local function splitLines(data)
    local lines = {}
    doc.crlf = data:find("\r\n", 1, true) ~= nil
    data = data:gsub("\r\n", "\n")
    for line in (data .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    if #lines == 0 then lines[1] = "" end
    return lines
end

local cache = {}                   -- uklad linii (zawijanie)
local function invalidate() cache = {} words = nil end

local function loadFile(path)
    local h = fs.open(path, "rb") or fs.open(path, "r")
    if not h then return nil, "Nie można otworzyć pliku " .. path end
    local data = h.readAll() or ""
    h.close()
    doc.lines = splitLines(data)
    doc.path = path
    doc.dirty = false
    cur.l, cur.c, anchor, scroll = 1, 0, nil, 0
    undoStack, redoStack = {}, {}
    invalidate()
    return true
end

local function writeFile(path, data)
    local h, err = fs.open(path, "wb")
    if not h then error(err or ("Nie można zapisać " .. path), 0) end
    h.write(data)
    h.close()
end

-- ---------------------------------------------------------------------
-- Uklad: zawijanie linii do szerokosci obszaru
-- ---------------------------------------------------------------------
local layoutW = 100

local function layoutLine(i)
    local s = doc.lines[i] or ""
    local c = cache[i]
    if c and c.text == s and c.w == layoutW then return c end
    local gl, pos = F:each(s)
    local n = #gl
    local X, x = {}, 0
    for k = 1, n do
        X[k] = x
        x = x + gl[k].w + 1
    end
    X[n + 1] = x
    local segs = {}
    if n == 0 then
        segs[1] = { 1, 0 }
    else
        local k1 = 1
        while k1 <= n do
            local k2, lastSpace = k1, nil
            while k2 <= n and X[k2 + 1] - X[k1] - 1 <= layoutW do
                if byte(s, pos[k2]) == 32 then lastSpace = k2 end
                k2 = k2 + 1
            end
            if k2 > n then
                segs[#segs + 1] = { k1, n }
                break
            end
            local cut = lastSpace or (k2 - 1)
            if cut < k1 then cut = k1 end
            segs[#segs + 1] = { k1, cut }
            k1 = cut + 1
        end
    end
    c = { text = s, w = layoutW, pos = pos, X = X, n = n, segs = segs }
    cache[i] = c
    return c
end

-- bajt -> indeks znaku (n + 1 = koniec linii)
local function charIndex(c, b)
    local pos = c.pos
    local lo, hi = 1, c.n
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        local p = pos[mid] - 1
        if p == b then return mid end
        if p < b then lo = mid + 1 else hi = mid - 1 end
    end
    return min(lo, c.n + 1)
end
local function byteOf(c, k)
    if k > c.n then return #c.text end
    return c.pos[k] - 1
end

-- segment linii, w ktorym jest znak k (na granicy zawiniecia - nastepny)
local function segOf(c, k)
    for j, sg in ipairs(c.segs) do
        if k <= sg[2] or j == #c.segs then return j, sg end
    end
end

-- pierwszy wiersz ekranowy kazdej linii i liczba wszystkich wierszy
local function rowStarts()
    local starts, r = {}, 0
    for i = 1, #doc.lines do
        starts[i] = r
        r = r + #layoutLine(i).segs
    end
    return starts, r
end

-- pozycja kursora (wiersz ekranowy, x w pikselach)
local function visualPos(p, starts)
    local c = layoutLine(p.l)
    local k = charIndex(c, p.c)
    local j, sg = segOf(c, k)
    return starts[p.l] + j - 1, c.X[k] - c.X[sg[1]]
end

-- miejsce w tekscie dla wiersza ekranowego row i x w pikselach
local function posAt(row, x, starts)
    local lines = #doc.lines
    local lo, hi = 1, lines
    while lo < hi do
        local mid = floor((lo + hi + 1) / 2)
        if starts[mid] <= row then lo = mid else hi = mid - 1 end
    end
    local l = lo
    local c = layoutLine(l)
    local j = max(1, min(#c.segs, row - starts[l] + 1))
    local sg = c.segs[j]
    local base = c.X[sg[1]]
    local last = (j == #c.segs) and (sg[2] + 1) or sg[2]
    local best, bd = sg[1], math.huge
    for k = sg[1], max(sg[1], last) do
        local d = math.abs(c.X[k] - base - x)
        if d < bd then best, bd = k, d end
    end
    return { l = l, c = byteOf(c, best) }
end

-- ---------------------------------------------------------------------
-- Zaznaczenie i edycja
-- ---------------------------------------------------------------------
local function before(a, b) return a.l < b.l or (a.l == b.l and a.c < b.c) end

local function selRange()
    if not anchor or (anchor.l == cur.l and anchor.c == cur.c) then return nil end
    if before(anchor, cur) then return anchor, cur end
    return cur, anchor
end

local function textRange(a, b)
    if a.l == b.l then return doc.lines[a.l]:sub(a.c + 1, b.c) end
    local out = { doc.lines[a.l]:sub(a.c + 1) }
    for i = a.l + 1, b.l - 1 do out[#out + 1] = doc.lines[i] end
    out[#out + 1] = doc.lines[b.l]:sub(1, b.c)
    return table.concat(out, "\n")
end

local function snapshot()
    local t = {}
    for i, l in ipairs(doc.lines) do t[i] = l end
    return { lines = t, l = cur.l, c = cur.c }
end

-- Stan do cofania; kolejne podobne zmiany (pisanie) laczone w jedna.
local function checkpoint(kind)
    local now = os.epoch("utc")
    if kind and kind == lastKind and now - lastTime < 1500 then
        lastTime = now
        return
    end
    undoStack[#undoStack + 1] = snapshot()
    if #undoStack > 100 then table.remove(undoStack, 1) end
    redoStack = {}
    lastKind, lastTime = kind, now
end

local function changed()
    doc.dirty = true
    words = nil
    wantX = nil
end

local function deleteRange(a, b)
    local first, last = doc.lines[a.l], doc.lines[b.l]
    doc.lines[a.l] = first:sub(1, a.c) .. last:sub(b.c + 1)
    for _ = a.l + 1, b.l do table.remove(doc.lines, a.l + 1) end
    cur.l, cur.c = a.l, a.c
    anchor = nil
    changed()
end

local function deleteSelection()
    local a, b = selRange()
    if not a then
        anchor = nil
        return false
    end
    deleteRange({ l = a.l, c = a.c }, { l = b.l, c = b.c })
    return true
end

local function insertText(text)
    deleteSelection()
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\t", "    ")
    local line = doc.lines[cur.l]
    local head, tail = line:sub(1, cur.c), line:sub(cur.c + 1)
    local parts = {}
    for p in (text .. "\n"):gmatch("([^\n]*)\n") do parts[#parts + 1] = p end
    if #parts == 1 then
        doc.lines[cur.l] = head .. parts[1] .. tail
        cur.c = cur.c + #parts[1]
    else
        doc.lines[cur.l] = head .. parts[1]
        for i = 2, #parts - 1 do table.insert(doc.lines, cur.l + i - 1, parts[i]) end
        table.insert(doc.lines, cur.l + #parts - 1, parts[#parts] .. tail)
        cur.l = cur.l + #parts - 1
        cur.c = #parts[#parts]
    end
    changed()
end

-- poprzednia / nastepna granica znaku w linii
local function prevPos(p)
    if p.c > 0 then
        local c = layoutLine(p.l)
        return { l = p.l, c = byteOf(c, charIndex(c, p.c) - 1) }
    elseif p.l > 1 then
        return { l = p.l - 1, c = #doc.lines[p.l - 1] }
    end
    return { l = p.l, c = p.c }
end
local function nextPos(p)
    local s = doc.lines[p.l]
    if p.c < #s then
        local c = layoutLine(p.l)
        return { l = p.l, c = byteOf(c, charIndex(c, p.c) + 1) }
    elseif p.l < #doc.lines then
        return { l = p.l + 1, c = 0 }
    end
    return { l = p.l, c = p.c }
end

local function isWordByte(b) return b and (b >= 0x80 or (char(b):match("[%w_]") ~= nil)) end

local function selectWord(p)
    local s = doc.lines[p.l]
    local a, b = p.c, p.c
    while a > 0 and isWordByte(byte(s, a)) do a = a - 1 end
    while b < #s and isWordByte(byte(s, b + 1)) do b = b + 1 end
    anchor = { l = p.l, c = a }
    cur.l, cur.c = p.l, b
end

local function undo()
    local st = table.remove(undoStack)
    if not st then return end
    redoStack[#redoStack + 1] = snapshot()
    doc.lines, cur.l, cur.c = st.lines, st.l, st.c
    anchor = nil
    lastKind = nil
    changed()
end
local function redo()
    local st = table.remove(redoStack)
    if not st then return end
    undoStack[#undoStack + 1] = snapshot()
    doc.lines, cur.l, cur.c = st.lines, st.l, st.c
    anchor = nil
    lastKind = nil
    changed()
end

local function copy(cut)
    local a, b = selRange()
    if not a then return end
    gui.setClipboard(textRange(a, b))
    if cut then
        checkpoint()
        deleteSelection()
    end
end

local function paste(text)
    text = text or gui.clipboard() or ""
    if text == "" then return end
    checkpoint()
    insertText(text)
end

local function countWords()
    if words then return words end
    local n = 0
    for _, l in ipairs(doc.lines) do
        for _ in l:gmatch("%S+") do n = n + 1 end
    end
    words = n
    return n
end

-- ---------------------------------------------------------------------
-- Pliki
-- ---------------------------------------------------------------------
local function saveAs(path)
    local data = table.concat(doc.lines, doc.crlf and "\r\n" or "\n")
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
    doc.path = path
    doc.dirty = false
    A:say("Zapisano " .. fs.getName(path))
    return true
end

local function askPath(title, default)
    local p = A:prompt(title, "Ścieżka do pliku:", default)
    if not p or p == "" then return nil end
    if p:sub(1, 1) ~= "/" then p = "/" .. fs.combine(gui.home(), p) end
    return p
end

local function save(as)
    local path = doc.path
    if as or not path then
        path = askPath(as and "Zapisz jako" or "Zapisz", doc.path or ("/" .. fs.combine(gui.home(), "notatki.txt")))
        if not path then return false end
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

-- Niezapisane zmiany: zapisac? Zwraca false, gdy anulowano.
local function confirmDiscard()
    if not doc.dirty then return true end
    local r = A:dialog {
        title = "Zapisać zmiany?",
        text = "Dokument " .. docName() .. " ma niezapisane zmiany. Jeśli go nie zapiszesz, zostaną utracone.",
        buttons = { "Zapisz", "Nie zapisuj", "Anuluj" },
    }
    if r == 1 then return save() end
    return r == 2
end

local function newDoc()
    if not confirmDiscard() then return end
    doc.path, doc.lines, doc.dirty, doc.crlf = nil, { "" }, false, false
    cur.l, cur.c, anchor, scroll = 1, 0, nil, 0
    undoStack, redoStack = {}, {}
    invalidate()
end

local function openDoc()
    if not confirmDiscard() then return end
    local dir = doc.path and fs.getDir(doc.path) or fs.combine(gui.home(), "")
    local p = askPath("Otwórz", "/" .. fs.combine(dir, "") .. "/")
    if not p then return end
    if fs.isDir(p) then return A:alert("Otwórz", p .. " to folder.") end
    if not fs.exists(p) then
        if not A:confirm("Otwórz", "Plik " .. p .. " nie istnieje. Utworzyć nowy?", "Utwórz", "Anuluj") then return end
        doc.path, doc.lines, doc.dirty = p, { "" }, false
        cur.l, cur.c, anchor, scroll = 1, 0, nil, 0
        invalidate()
        return
    end
    local ok, err = loadFile(p)
    if not ok then A:alert("Otwórz", err) end
end

-- ---------------------------------------------------------------------
-- Szukanie
-- ---------------------------------------------------------------------
local function findNext(dir)
    local q = find and find.field.text or ""
    if q == "" then return end
    local ql = q:lower()
    local n = #doc.lines
    local startL, startC = cur.l, cur.c
    if dir < 0 then
        local a = selRange()
        if a then startL, startC = a.l, a.c end
    end
    for step = 0, n do
        local i
        if dir > 0 then i = (startL - 1 + step) % n + 1 else i = (startL - 1 - step) % n + 1 end
        local s = doc.lines[i]:lower()
        local hit
        if dir > 0 then
            hit = s:find(ql, (step == 0) and (startC + 1) or 1, true)
        else
            local limit = (step == 0) and startC or #s + 1
            local p = 1
            while true do
                local f = s:find(ql, p, true)
                if not f or f > limit - #ql then break end
                if f - 1 + #ql <= limit then hit = f end
                p = f + 1
            end
        end
        if hit then
            anchor = { l = i, c = hit - 1 }
            cur.l, cur.c = i, hit - 1 + #q
            return true
        end
    end
    A:say("Nie znaleziono: " .. q, "warn")
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local function ensureVisible()
    local starts = rowStarts()
    local row = visualPos(cur, starts)
    local y = row * LH
    if y < scroll then scroll = y end
    if y + LH > scroll + area.h - 8 then scroll = y + LH - area.h + 8 end
    scroll = max(0, scroll)
end

local function drawToolbar()
    local W, TH = A.W, A.TH
    A:bar(0, TBH)
    local labels = W >= 300
    local x = 6
    local function t(id, sym, label, opts)
        x = x + A:tool(id, x, 4, sym, labels and label or nil, opts) + 2
    end
    t("new", "file", "Nowy")
    t("open", "folder", "Otwórz")
    t("save", "save", "Zapisz")
    x = x + 6
    t("undo", "undo", nil, { disabled = #undoStack == 0 })
    t("redo", "redo", nil, { disabled = #redoStack == 0 })
    A:tool("find", W - 6 - 18, 4, "search", nil, { w = 18, on = find ~= nil })
    -- nazwa dokumentu (gdy jest miejsce)
    local name = docName() .. (doc.dirty and " - zmieniony" or "")
    local nx = x + 8
    local nw = W - 6 - 18 - 8 - nx
    if A:width(name) <= nw then
        A:text(nx + floor((nw - A:width(name)) / 2), 9, name, doc.dirty and TH.text or TH.sub)
    end
end

local function drawFind(y)
    local S, TH, W = A.S, A.TH, A.W
    S:fill(0, y, W, FBH, TH.side)
    S:fill(0, y + FBH - 1, W, 1, TH.sideLine)
    local fw = max(60, W - 8 - 2 * 20 - 24 - 8)
    find.field:draw(A.kit, S, 8, y + 3, fw, find.focus, blink, TH.side)
    A.hb:add("findfield", 8, y + 3, fw, 16)
    local x = 8 + fw + 4
    x = x + A:tool("findprev", x, y + 3, "chevU", nil, { w = 18 }) + 2
    x = x + A:tool("findnext", x, y + 3, "chevD", nil, { w = 18 }) + 2
    A:tool("findclose", W - 8 - 18, y + 3, "close", nil, { w = 18 })
end

local function drawText()
    local S, TH, pal, W, H = A.S, A.TH, A.pal, A.W, A.H
    local top = TBH + (find and FBH or 0)
    local ax, ay, aw, ah = 0, top, W, H - top - STH
    area.x, area.y, area.w, area.h = ax, ay, aw, ah
    S:fill(ax, ay, aw, ah, TH.card)
    local newW = max(20, aw - 2 * PAD - 6)
    if newW ~= layoutW then
        layoutW = newW
        cache = {}
    end
    local starts, total = rowStarts()
    local contentH = total * LH + 12
    scroll = max(0, min(scroll, max(0, contentH - ah)))
    local a, b = selRange()
    local old = S:clip(ax, ay, aw, ah)
    local x0, y0 = ax + PAD, ay + 6 - scroll
    local firstRow = floor(scroll / LH)
    -- pierwsza widoczna linia
    local lo, hi = 1, #doc.lines
    while lo < hi do
        local mid = floor((lo + hi + 1) / 2)
        if starts[mid] <= firstRow then lo = mid else hi = mid - 1 end
    end
    local selC = TH.textSel
    for i = lo, #doc.lines do
        local c = layoutLine(i)
        local rowY = y0 + starts[i] * LH
        if rowY > ay + ah then break end
        local s = c.text
        -- zaznaczenie w tej linii: znaki ka..kb-1 (kb = n+2: az do konca wiersza)
        local ka, kb
        if a and i >= a.l and i <= b.l then
            ka = (i == a.l) and charIndex(c, a.c) or 1
            kb = (i == b.l) and charIndex(c, b.c) or (c.n + 2)
        end
        for j, sg in ipairs(c.segs) do
            local ry = rowY + (j - 1) * LH
            if ry + LH > ay and ry < ay + ah then
                local base = c.X[sg[1]]
                if ka then
                    local s1, s2 = max(ka, sg[1]), min(kb, sg[2] + 1)
                    if j == #c.segs and kb == c.n + 2 then s2 = c.n + 2 end
                    if s2 > s1 then
                        local xa = c.X[s1] - base
                        local xb = (s2 > c.n + 1) and (c.X[c.n + 1] - base + 4) or (c.X[s2] - base)
                        S:fill(x0 + xa, ry, max(1, xb - xa), LH, selC)
                    end
                end
                if sg[2] >= sg[1] then
                    local p1 = c.pos[sg[1]]
                    local p2 = (sg[2] < c.n) and (c.pos[sg[2] + 1] - 1) or #s
                    S:text(F, x0, ry + 2, s:sub(p1, p2), TH.text)
                end
            end
        end
    end
    -- kursor
    if A.focused and blink and not (find and find.focus) then
        local row, cx = visualPos(cur, starts)
        S:fill(x0 + cx - 1, y0 + row * LH, 1, LH, TH.accent)
    end
    S:unclip(old)
    A:scrollbar("scroll", W - 5, ay, ah, contentH, ah, scroll)
    A.hb:add("text", ax, ay, aw - 6, ah)
    return starts
end

local function drawStatus()
    local S, TH, W, H = A.S, A.TH, A.W, A.H
    A:bar(H - STH, STH, true)
    local c = layoutLine(cur.l)
    local col = charIndex(c, cur.c)
    local left = ("Wiersz %d, kolumna %d"):format(cur.l, col)
    local n = countWords()
    local wtxt = n .. (n == 1 and " słowo" or ((n % 10 >= 2 and n % 10 <= 4 and (n % 100 < 10 or n % 100 >= 20)) and " słowa" or " słów"))
    local right = wtxt
    if doc.path and fs.isReadOnly(doc.path) then right = "tylko do odczytu   " .. right end
    local rw = A:width(right)
    A:text(W - 8 - rw, H - STH + 5, right, TH.sub)
    A:text(8, H - STH + 5, A:fit(left, W - rw - 24), TH.sub)
end

function A:draw()
    self.S:fill(0, 0, self.W, self.H, self.TH.page)
    self.toastLift = STH
    drawToolbar()
    if find then drawFind(TBH) end
    drawText()
    drawStatus()
    updateTitle()
end

-- ---------------------------------------------------------------------
-- Menu edycji (prawy przycisk)
-- ---------------------------------------------------------------------
local function editMenu(x, y)
    local a = selRange()
    local items = {
        { label = "Cofnij", hint = "Ctrl+Z", disabled = #undoStack == 0 },
        { label = "Ponów", hint = "Ctrl+Y", disabled = #redoStack == 0 },
        "-",
        { label = "Wytnij", hint = "Ctrl+X", disabled = not a },
        { label = "Kopiuj", hint = "Ctrl+C", disabled = not a },
        { label = "Wklej", hint = "Ctrl+V", disabled = (gui.clipboard() or "") == "" },
        "-",
        { label = "Zaznacz wszystko", hint = "Ctrl+A" },
        { label = "Szukaj...", hint = "Ctrl+F" },
    }
    local c = A:menu(x, y, items)
    if c == 1 then undo()
    elseif c == 2 then redo()
    elseif c == 4 then copy(true)
    elseif c == 5 then copy(false)
    elseif c == 6 then paste()
    elseif c == 8 then
        anchor = { l = 1, c = 0 }
        cur.l, cur.c = #doc.lines, #doc.lines[#doc.lines]
    elseif c == 9 then
        find = find or { field = pui.field { placeholder = "Szukaj" } }
        find.focus = true
    end
end

-- ---------------------------------------------------------------------
-- Klawiatura
-- ---------------------------------------------------------------------
local function startBlink()
    blink = true
    if blinkTimer then os.cancelTimer(blinkTimer) end
    blinkTimer = os.startTimer(0.5)
end

local function moveTo(p, extend)
    if extend then
        anchor = anchor or { l = cur.l, c = cur.c }
    else
        anchor = nil
    end
    cur.l, cur.c = p.l, p.c
end

local function vertical(dir, rowsN)
    local starts, total = rowStarts()
    local row, x = visualPos(cur, starts)
    wantX = wantX or x
    local target = max(0, min(total - 1, row + dir * (rowsN or 1)))
    local keep = wantX
    moveTo(posAt(target, keep, starts), mods.shift)
    wantX = keep
end

local function onKey(k)
    if k == keys.leftCtrl or k == keys.rightCtrl then mods.ctrl = true return false end
    if k == keys.leftShift or k == keys.rightShift then mods.shift = true return false end
    if find and find.focus and not mods.ctrl then
        local r = find.field:event("key", k)
        if r == "submit" then findNext(mods.shift and -1 or 1) return true end
        if r == "tab" then find.focus = false return true end
        if r then return true end
        if k == keys.up then findNext(-1) return true end
        if k == keys.down then findNext(1) return true end
        return false
    end
    if mods.ctrl then
        if k == keys.s then save(mods.shift)
        elseif k == keys.o then openDoc()
        elseif k == keys.n then newDoc()
        elseif k == keys.z then undo()
        elseif k == keys.y then redo()
        elseif k == keys.a then
            anchor = { l = 1, c = 0 }
            cur.l, cur.c = #doc.lines, #doc.lines[#doc.lines]
        elseif k == keys.c then copy(false)
        elseif k == keys.x then copy(true)
        elseif k == keys.v then paste()
        elseif k == keys.f then
            find = find or { field = pui.field { placeholder = "Szukaj" } }
            find.focus = true
        elseif k == keys.home then moveTo({ l = 1, c = 0 }, mods.shift)
        elseif k == keys["end"] then moveTo({ l = #doc.lines, c = #doc.lines[#doc.lines] }, mods.shift)
        else return false end
        ensureVisible()
        return true
    end
    local line = doc.lines[cur.l]
    if k == keys.left then
        local a = selRange()
        if a and not mods.shift then moveTo(a) else moveTo(prevPos(cur), mods.shift) end
        wantX = nil
    elseif k == keys.right then
        local _, b = selRange()
        if b and not mods.shift then moveTo(b) else moveTo(nextPos(cur), mods.shift) end
        wantX = nil
    elseif k == keys.up then vertical(-1)
    elseif k == keys.down then vertical(1)
    elseif k == keys.pageUp then vertical(-1, max(1, floor(area.h / LH) - 1))
    elseif k == keys.pageDown then vertical(1, max(1, floor(area.h / LH) - 1))
    elseif k == keys.home then
        -- poczatek wiersza ekranowego
        local starts = rowStarts()
        local row = visualPos(cur, starts)
        moveTo(posAt(row, 0, starts), mods.shift)
        wantX = nil
    elseif k == keys["end"] then
        local starts = rowStarts()
        local row = visualPos(cur, starts)
        moveTo(posAt(row, 1e6, starts), mods.shift)
        wantX = nil
    elseif k == keys.enter or k == keys.numPadEnter then
        checkpoint("enter")
        -- nowa linia z takim samym wcieciem
        local indent = line:match("^[ ]*")
        if #indent > cur.c then indent = indent:sub(1, cur.c) end
        insertText("\n" .. indent)
    elseif k == keys.backspace then
        checkpoint("delete")
        if not deleteSelection() then
            local p = prevPos(cur)
            if p.l ~= cur.l or p.c ~= cur.c then deleteRange(p, { l = cur.l, c = cur.c }) end
        end
    elseif k == keys.delete then
        checkpoint("delete")
        if not deleteSelection() then
            local p = nextPos(cur)
            if p.l ~= cur.l or p.c ~= cur.c then deleteRange({ l = cur.l, c = cur.c }, p) end
        end
    elseif k == keys.tab then
        checkpoint("type")
        insertText("    ")
    else
        return false
    end
    ensureVisible()
    return true
end

-- ---------------------------------------------------------------------
-- Start i petla
-- ---------------------------------------------------------------------
if args[1] then
    local p = args[1]
    if p:sub(1, 1) ~= "/" then p = "/" .. fs.combine(shell and shell.dir() or "", p) end
    if fs.isDir(p) then
        A:say(p .. " to folder", "error")
    elseif fs.exists(p) then
        local ok, err = loadFile(p)
        if not ok then A:say(err, "error") end
    else
        doc.path = p   -- nowy plik (zapis go utworzy)
    end
end

function A:onTerminate()
    if confirmDiscard() then return true end
    return false
end

local drag = nil
startBlink()
A:run(function(ev)
    local name = ev[1]
    if name == "timer" and ev[2] == blinkTimer then
        blink = not blink
        blinkTimer = os.startTimer(0.5)
        return true
    elseif name == "key" then
        local r = onKey(ev[2])
        if r then startBlink() end
        return r
    elseif name == "key_up" then
        local k = ev[2]
        if k == keys.leftCtrl or k == keys.rightCtrl then mods.ctrl = false end
        if k == keys.leftShift or k == keys.rightShift then mods.shift = false end
    elseif name == "char" then
        if mods.ctrl then return end
        if find and find.focus then
            find.field:event("char", toUtf8(ev[2]))
            return true
        end
        checkpoint(ev[2] == " " and "space" or "type")
        insertText(toUtf8(ev[2]))
        ensureVisible()
        startBlink()
        return true
    elseif name == "paste" then
        if find and find.focus then
            find.field:event("paste", toUtf8(ev[2]))
            return true
        end
        paste(toUtf8(ev[2]))
        ensureVisible()
        return true
    elseif name == "mouse_click" then
        local btn, x, y = ev[2], ev[3], ev[4]
        local z = A.hb:test(x, y)
        drag = nil
        local id = z and z.id
        if find then find.focus = id == "findfield" end
        if id == "new" then newDoc()
        elseif id == "open" then openDoc()
        elseif id == "save" then save()
        elseif id == "undo" then undo()
        elseif id == "redo" then redo()
        elseif id == "find" then
            if find then find = nil else
                find = { field = pui.field { placeholder = "Szukaj" }, focus = true }
            end
        elseif id == "findfield" then
            find.field:click(F, x)
        elseif id == "findnext" then findNext(1)
        elseif id == "findprev" then findNext(-1)
        elseif id == "findclose" then find = nil
        elseif id == "scroll" then
            drag = "scroll"
            scroll = A:scrollTo(z, y)
        elseif id == "text" then
            local starts = rowStarts()
            local row = floor((y - area.y - 6 + scroll) / LH)
            local p = posAt(max(0, row), x - area.x - PAD, starts)
            if btn == 2 then
                local a, b = selRange()
                local inside = a and not before(p, a) and before(p, b)
                if not inside then moveTo(p, false) end
                A:refresh()
                editMenu(x, y)
            elseif A:double("text") then
                selectWord(p)
            else
                moveTo(p, mods.shift)
                drag = "text"
            end
            wantX = nil
        end
        startBlink()
        return true
    elseif name == "mouse_drag" and drag then
        local x, y = ev[3], ev[4]
        if drag == "scroll" then
            local z = A.hb:test(A.W - 4, y)
            if z and z.id == "scroll" then scroll = A:scrollTo(z, y) end
        else
            local starts = rowStarts()
            if y < area.y then scroll = max(0, scroll - LH) elseif y >= area.y + area.h then scroll = scroll + LH end
            local row = floor((y - area.y - 6 + scroll) / LH)
            anchor = anchor or { l = cur.l, c = cur.c }
            local p = posAt(max(0, row), x - area.x - PAD, starts)
            cur.l, cur.c = p.l, p.c
        end
        return true
    elseif name == "mouse_up" then
        drag = nil
        if anchor and anchor.l == cur.l and anchor.c == cur.c then anchor = nil end
        return true
    elseif name == "mouse_scroll" then
        scroll = max(0, scroll + ev[2] * LH * 3)
        return true
    elseif name == "term_resize" then
        cache = {}
        return true
    elseif name == "iskra_focus" then
        mods.ctrl, mods.shift = false, false
        return true
    end
end)
