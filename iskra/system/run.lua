--[[
  Iskra OS - okno "Uruchom" (wersja graficzna)

  Jedno pole z podpowiedziami (jak Spotlight): pisanie od razu pokazuje,
  co sie uruchomi:
    - aplikacje - po id albo nazwie ("files", "Pliki", "menedzer");
      "editor notatki.txt" otwiera aplikacje z argumentem,
    - pliki i foldery - sciezka ("/rom", "~/Pulpit", "notatki.txt"
      wzgledem katalogu domowego), Tab uzupelnia nazwy,
    - polecenia shella w Terminalu ("ls rom", "edit notatki.txt"),
    - ostatnio uruchamiane polecenia (~/.iskra/run_history).

  Enter - uruchamia zaznaczona podpowiedz (pierwsza: to, co wpisano),
  strzalki - wybor, Tab - uzupelnienie, Esc - zamkniecie.
  Bez trybu graficznego - wersja tekstowa z system/run_tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then
    return papp.fallback(fs.combine(iskra.root, "system/run_tui.lua"), ENV, table.unpack(args))
end

local pui = papp.pui
local floor, max, min = math.floor, math.max, math.min

local A = papp.new()
local field = pui.field { placeholder = "np. files, ls rom, ~/Pulpit" }
local rows, sel, top, visible = {}, 1, 0, 1
local follow = true                       -- przewin liste do zaznaczenia
local blink, blinkTimer = true, nil
local ROW, FY, MAX_ROWS = 15, 10, 12
local HISTORY = fs.combine(gui.home(), ".iskra/run_history")
local HIST_MAX = 20

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
-- porownywanie bez wielkosci liter i polskich znakow ("Menedżer" = "menedzer")
local function fold(s) return pui.ascii(tostring(s or "")):lower() end
local function starts(s, p) return s:sub(1, #p) == p end

-- ---------------------------------------------------------------------
-- Aplikacje i historia
-- ---------------------------------------------------------------------
local apps, terminal = {}, nil
for _, a in ipairs(gui.apps()) do
    apps[#apps + 1] = a
    if a.id == "terminal" then terminal = a end
end

local history = {}
do
    local h = fs.exists(HISTORY) and fs.open(HISTORY, "r")
    if h then
        for line in (h.readAll() or ""):gmatch("[^\n]+") do
            if #history < HIST_MAX then history[#history + 1] = line end
        end
        h.close()
    end
end

local function remember(cmd)
    for i = #history, 1, -1 do
        if history[i] == cmd then table.remove(history, i) end
    end
    table.insert(history, 1, cmd)
    while #history > HIST_MAX do table.remove(history) end
    pcall(function()
        local dir = fs.getDir(HISTORY)
        if not fs.isDir(dir) then fs.makeDir(dir) end
        local h = fs.open(HISTORY, "w")
        if h then
            h.write(table.concat(history, "\n"))
            h.close()
        end
    end)
end

-- ---------------------------------------------------------------------
-- Podpowiedzi. Wiersz: kind ("app" | "file" | "cmd"), label, detail,
-- cmd (tekst do historii i uzupelniania) oraz app / arg albo path / dir.
-- ---------------------------------------------------------------------
-- Sciezka wpisana przez uzytkownika: "/..." - od korzenia, "~" - katalog
-- domowy, reszta - wzgledem katalogu domowego.
local function expand(p)
    if p == "~" then return fs.combine(gui.home(), "") end
    if p:sub(1, 2) == "~/" then return fs.combine(gui.home(), p:sub(3)) end
    if p:sub(1, 1) == "/" then return fs.combine(p, "") end
    return fs.combine(gui.home(), p)
end

local function fileRow(p, label, cmd)
    local dir = fs.isDir(p)
    return {
        kind = "file", path = "/" .. p, dir = dir, cmd = cmd,
        label = label or (p == "" and "/" or fs.getName(p)),
        detail = dir and "folder" or "plik",
    }
end

local function appRow(a, arg, cmd)
    return {
        kind = "app", app = a, arg = arg, cmd = cmd or a.id,
        label = a.name .. (arg and (" " .. arg) or ""), detail = "aplikacja",
    }
end

-- Co uruchomi tekst t (dokladnie to, co wpisano).
local function interpret(t)
    local word, rest = t:match("^(%S+)%s*(.*)$")
    if not word then return nil end
    local ft, fw = fold(t), fold(word)
    for _, a in ipairs(apps) do
        if fold(a.name) == ft or (a.label and fold(a.label) == ft) then return appRow(a, nil, t) end
    end
    for _, a in ipairs(apps) do
        if a.id == fw then return appRow(a, rest ~= "" and rest or nil, t) end
    end
    local p = expand(t)
    if fs.exists(p) then return fileRow(p, nil, t) end
    local known = true
    if shell and shell.resolveProgram then known = shell.resolveProgram(word) ~= nil end
    return { kind = "cmd", cmd = t, label = t, detail = known and "polecenie" or "nieznane polecenie", known = known }
end

local function rebuild()
    local t = trim(field.text)
    rows, sel, top, follow = {}, 1, 0, true
    local seen = {}
    local function add(r)
        if not r or #rows >= MAX_ROWS then return end
        local key = r.kind == "app" and ("app|" .. r.app.id .. "|" .. (r.arg or ""))
            or (r.kind == "file" and ("file|" .. r.path) or ("cmd|" .. r.cmd))
        if seen[key] then return end
        seen[key] = true
        rows[#rows + 1] = r
    end
    local function recent(c)
        local r = interpret(c)
        if r then
            r.detail = "ostatnio"
            r.cmd = c
        end
        return r
    end

    if t == "" then
        for _, c in ipairs(history) do add(recent(c)) end
        return
    end

    -- aplikacje: najpierw pasujace poczatkiem id albo nazwy, potem reszta
    local ft = fold(t)
    local found = {}
    for _, a in ipairs(apps) do
        local n, l = fold(a.name), fold(a.label or "")
        local score = nil
        if starts(a.id, ft) or starts(n, ft) or (l ~= "" and starts(l, ft)) then
            score = 1
        elseif n:find(ft, 1, true) or a.id:find(ft, 1, true) or l:find(ft, 1, true) then
            score = 2
        end
        if score then found[#found + 1] = { a = a, s = score, n = n } end
    end
    table.sort(found, function(x, y)
        if x.s ~= y.s then return x.s < y.s end
        return x.n < y.n
    end)

    -- to, co wpisano, na poczatku - chyba ze to nieznane polecenie: wtedy
    -- na koncu, za aplikacjami i plikami ("pa" -> Paint, "~/Pu" -> Pulpit)
    local primary = interpret(t)
    local later = primary and primary.kind == "cmd" and not primary.known
    if not later then add(primary) end
    for _, f in ipairs(found) do add(appRow(f.a)) end

    -- pliki w wpisywanej sciezce (do uzupelniania Tabem)
    if not t:find("%s") and (t:find("/", 1, true) or t:sub(1, 1) == "~") then
        local dirPart, namePart = t:match("^(.*/)([^/]*)$")
        if not dirPart then dirPart, namePart = "~/", "" end
        local d = expand(dirPart)
        local ok, list = pcall(fs.list, d)
        if ok and fs.isDir(d) then
            table.sort(list, function(a, b) return a:lower() < b:lower() end)
            local fn = fold(namePart)
            for _, name in ipairs(list) do
                if (name:sub(1, 1) ~= "." or namePart:sub(1, 1) == ".") and starts(fold(name), fn) and name ~= namePart then
                    local p = fs.combine(d, name)
                    add(fileRow(p, name, dirPart .. name .. (fs.isDir(p) and "/" or "")))
                end
            end
        end
    end

    -- ostatnie polecenia z wpisanym tekstem
    for _, c in ipairs(history) do
        if c ~= t and fold(c):find(ft, 1, true) then add(recent(c)) end
    end
    if later then
        if #rows >= MAX_ROWS then rows[#rows] = nil end
        add(primary)
    end
end

-- ---------------------------------------------------------------------
-- Uruchamianie
-- ---------------------------------------------------------------------
local function launch(r)
    if not r then return false end
    if r.kind == "app" then
        if r.arg then gui.open(r.app.id, r.arg) else gui.open(r.app.id) end
    elseif r.kind == "file" then
        gui.openFile(r.path)
    else
        gui.run(r.cmd, true)
    end
    remember(r.cmd)
    return true
end

local function complete()
    local r = rows[sel]
    if not r or r.cmd == field.text then return false end
    field:set(r.cmd)
    rebuild()
    return true
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local function iconFor(r)
    if r.kind == "app" then
        return A:appIcon(r.app.dir, true) or A:fileIcon("x.lua", false, true)
    elseif r.kind == "file" then
        return A:fileIcon(fs.getName(r.path), r.dir, true)
    end
    return (terminal and A:appIcon(terminal.dir, true)) or A:fileIcon("x", false, true)
end

function A:draw()
    local S, TH, pal, W, H = self.S, self.TH, self.pal, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    local x0, fw = 10, W - 20
    -- pole i okragly przycisk "uruchom" obok
    local bw = 16
    local iw = fw - bw - 6
    field:draw(self.kit, S, x0, FY, iw, self.focused, blink, TH.page)
    self.hb:add("field", x0, FY, iw, 16)
    local bx = x0 + fw - bw
    if rows[sel] then
        local fill = self.hover == "go" and pal:mix(TH.accent, TH.text, 0.18) or TH.accent
        S:rrect(bx, FY, bw, 16, 8, fill, pal, TH.page)
        S:symbol("arrowR", bx + 4, FY + 4, TH.accentText)
        self.hb:add("go", bx, FY, bw, 16)
    else
        S:rrect(bx, FY, bw, 16, 8, TH.btn, pal, TH.page)
        S:symbol("arrowR", bx + 4, FY + 4, TH.menuDisabled)
    end

    -- lista podpowiedzi na karcie
    local ly = FY + 16 + 7
    local lh = H - ly - 8
    if lh < ROW + 4 then return end
    S:rrect(x0, ly, fw, lh, 6, TH.card, pal, TH.page)
    visible = max(1, floor((lh - 4) / ROW))
    if #rows == 0 then
        local msg = trim(field.text) == "" and "Wpisz nazwę aplikacji, ścieżkę pliku albo polecenie shella."
            or "Nic nie pasuje"
        local lines = self.F:wrap(msg, fw - 24)
        local ty = ly + floor((lh - #lines * 10) / 2) + 2
        for i, l in ipairs(lines) do self:center(x0, fw, ty + (i - 1) * 10, l, TH.sub) end
        return
    end
    if follow then
        if sel > top + visible then top = sel - visible end
        if sel <= top then top = sel - 1 end
        follow = false
    end
    top = max(0, min(top, #rows - visible))
    local more = #rows > visible
    for i = top + 1, min(#rows, top + visible) do
        local r = rows[i]
        local ry = ly + 2 + (i - top - 1) * ROW
        local on = i == sel
        local rx, rw = x0 + 2, fw - 4 - (more and 5 or 0)
        if on then
            S:rrect(rx, ry, rw, ROW, 4, self.focused and TH.sel or TH.selDim, pal, TH.card)
        elseif self.hover == "row:" .. i then
            S:rrect(rx, ry, rw, ROW, 4, TH.hover, pal, TH.card)
        end
        local fg = on and (self.focused and TH.selText or TH.selDimText) or TH.text
        local sub = on and (self.focused and TH.selSub or TH.selDimText) or TH.sub
        if r.kind == "cmd" and not r.known and not on then sub = TH.warn end
        local ic = iconFor(r)
        if ic then S:image(ic, rx + 6, ry + 1) end
        local dw = self:width(r.detail)
        self:text(rx + rw - 8 - dw, ry + 4, r.detail, sub)
        self:text(rx + 24, ry + 4, self:fit(r.label, rw - 24 - dw - 16), fg)
        self.hb:add("row", rx, ry, rw, ROW, i, "row:" .. i)
    end
    self:scrollbar("scroll", x0 + fw - 6, ly + 3, lh - 6, #rows * ROW, visible * ROW, top * ROW)
end

-- ---------------------------------------------------------------------
-- Petla
-- ---------------------------------------------------------------------
local function resetBlink()
    blink = true
    if blinkTimer then os.cancelTimer(blinkTimer) end
    blinkTimer = os.startTimer(0.5)
end

local function move(d)
    if #rows == 0 then return end
    sel = max(1, min(#rows, sel + d))
    follow = true
end

rebuild()
resetBlink()
A:run(function(ev)
    local name = ev[1]
    if name == "timer" and ev[2] == blinkTimer then
        blink = not blink
        blinkTimer = os.startTimer(0.5)
        return true
    elseif name == "char" or name == "paste" then
        local before = field.text
        if field:event(name, ev[2]) then
            if field.text ~= before then rebuild() end
            resetBlink()
            return true
        end
    elseif name == "key" then
        local k = ev[2]
        if k == (keys.escape or 1) then return "quit" end   -- Esc (kod 1 jak w LWJGL)
        if k == keys.up then move(-1)
        elseif k == keys.down then move(1)
        elseif k == keys.pageUp then move(-visible)
        elseif k == keys.pageDown then move(visible)
        elseif k == keys.tab then complete()
        elseif k == keys.enter or k == keys.numPadEnter then
            if launch(rows[sel]) then return "quit" end
        else
            local before = field.text
            if not field:event("key", k) then return nil end
            if field.text ~= before then rebuild() end
        end
        resetBlink()
        return true
    elseif name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        if not z then return nil end
        if z.id == "field" then
            field:click(A.F, ev[3])
            resetBlink()
        elseif z.id == "go" then
            if launch(rows[sel]) then return "quit" end
        elseif z.id == "row" then
            sel = z.data
            if ev[2] == 1 and launch(rows[sel]) then return "quit" end
        elseif z.id == "scroll" then
            top = floor(A:scrollTo(z, ev[4]) / ROW + 0.5)
        end
        return true
    elseif name == "mouse_scroll" then
        top = max(0, min(top + ev[2], #rows - visible))
        return true
    end
end)
