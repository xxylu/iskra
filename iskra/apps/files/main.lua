--[[
  Iskra OS - Pliki (wersja graficzna)
  Uzycie: files [katalog]   (domyslnie katalog domowy)

  Jak Finder w macOS: pasek narzedzi (wstecz / dalej / wyzej, nazwa
  folderu, widok listy albo ikon, "+" - nowy plik / folder), po lewej
  miejsca (katalog domowy, pulpit, katalog glowny, dyski), w srodku pliki
  z ikonami, na dole sciezka i liczba elementow.

  Podwojne klikniecie / Enter - otworz (folder; plik - aplikacja skojarzona
  z rozszerzeniem). Prawy przycisk - menu (otworz za pomoca, uruchom,
  edytuj, ustaw jako tapete, zmien nazwe, kopiuj, usun...).
  Backspace - folder wyzej, Delete - usun, F2 - zmien nazwe.
  Operacje bez uprawnien mozna powtorzyc jako root (haslo roota).
  Pliki przeciagniete na ekran komputera trafiaja do biezacego folderu.
  Bez trybu graficznego - wersja tekstowa z tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end

local floor, max, min = math.floor, math.max, math.min

local A = papp.new()
local TBH, STH, ROW, HDR, SBW = 24, 16, 14, 15, 92
local GRID_W, GRID_H = 62, 50

local home = fs.combine(gui.home(), "")
local cwd = fs.combine(args[1] or home, "")
if not fs.isDir(cwd) then cwd = home end
local showHidden = false
local viewMode = "list"
local entries, sel = {}, nil
local back, fwd = {}, {}
local scroll = 0
local area = { x = 0, y = 0, w = 0, h = 0 }   -- obszar plikow (z draw)
local contentH = 0

local function quote(s) return '"' .. s .. '"' end
local ext = papp.ext

local function hasApp(id)
    for _, a in ipairs(gui.apps()) do
        if a.id == id then return true end
    end
    return false
end

local KIND_LABEL = {
    dir = "Folder", lua = "Program Lua", program = "Program", text = "Tekst", image = "Obrazek",
    cpp = "Kod C++", c = "Kod C",
}
local function kindLabel(e)
    if e.up then return "" end
    if e.drive then return e.rom and "ROM" or "Dysk" end
    local k = papp.kind(e.name, e.dir)
    if KIND_LABEL[k] then return KIND_LABEL[k] end
    local x = ext(e.name)
    return x ~= "" and ("Plik " .. x:upper()) or "Plik"
end

local function folderName(path)
    path = fs.combine(path, "")
    if path == "" then return "Komputer" end
    if path == home then return "Dom" end
    return fs.getName(path)
end

-- ---------------------------------------------------------------------
-- Dane
-- ---------------------------------------------------------------------
local function load(selectName)
    -- zajetosc dysku na pasku stanu - swieza po kopiowaniu, usuwaniu itp.
    if kernel and kernel.disk then kernel.disk(true) end
    local ok, names = pcall(fs.list, cwd)
    if not ok then
        cwd = fs.getDir(cwd)
        if cwd == ".." then cwd = "" end
        return load()
    end
    local keep = selectName or (sel and entries[sel] and entries[sel].name)
    entries = {}
    for _, name in ipairs(names) do
        if showHidden or name:sub(1, 1) ~= "." then
            local path = fs.combine(cwd, name)
            local isDir = fs.isDir(path)
            entries[#entries + 1] = {
                name = name, path = path, dir = isDir,
                size = isDir and 0 or fs.getSize(path),
                ro = fs.isReadOnly(path),
                rom = fs.getDrive(path) == "rom",
                drive = isDir and fs.isDriveRoot and fs.isDriveRoot(path),
            }
        end
    end
    table.sort(entries, function(a, b)
        if a.dir ~= b.dir then return a.dir end
        return a.name:lower() < b.name:lower()
    end)
    sel = nil
    if keep then
        for i, e in ipairs(entries) do
            if e.name == keep then sel = i end
        end
    end
    gui.setTitle("Pliki - /" .. cwd)
end

local function selected() return sel and entries[sel] or nil end

local function cd(path, selectName, noHistory)
    path = fs.combine(path, "")
    if path ~= cwd and not noHistory then
        back[#back + 1] = cwd
        fwd = {}
    end
    cwd = path
    scroll = 0
    sel = nil
    load(selectName)
end

local function goUp()
    if cwd ~= "" then cd(fs.getDir(cwd), fs.getName(cwd)) end
end

local function goBack()
    local p = table.remove(back)
    if p then
        fwd[#fwd + 1] = cwd
        cd(p, fs.getName(cwd), true)
    end
end

local function goForward()
    local p = table.remove(fwd)
    if p then
        back[#back + 1] = cwd
        cd(p, nil, true)
    end
end

-- Miejsca w pasku bocznym: katalog domowy, pulpit, katalog glowny i dyski.
local function places()
    local list = {
        { label = "Dom", path = home, sym = "home" },
    }
    local desk = gui.desktop and gui.desktop()
    if desk and fs.isDir(desk) then list[#list + 1] = { label = "Pulpit", path = fs.combine(desk, ""), sym = "monitor" } end
    list[#list + 1] = { label = "Komputer", path = "", sym = "drive" }
    local drives = {}
    local ok, names = pcall(fs.list, "")
    if ok then
        table.sort(names)
        for _, n in ipairs(names) do
            if fs.isDir(n) and fs.isDriveRoot and fs.isDriveRoot(n) then
                drives[#drives + 1] = { label = n == "rom" and "ROM" or n, path = n, sym = n == "rom" and "lock" or "drive" }
            end
        end
    end
    return list, drives
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function short(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

-- Wykonuje operacje; przy braku uprawnien proponuje powtorzenie jako root.
local function try(title, fn, ...)
    local ok, err = pcall(fn, ...)
    if ok then return true end
    err = short(err)
    if err:find("Access denied", 1, true) or err:find("Brak uprawnien", 1, true) then
        if A:confirm(title, "Brak uprawnień: " .. err .. ". Spróbować jako root?", "Jako root", "Anuluj") then
            return A:asRoot("Ta operacja wymaga hasła roota.", fn, ...) and true or false
        end
        return false
    end
    A:alert(title, err)
    return false
end

local function run(e) gui.run(quote("/" .. e.path), true) end
local function edit(e)
    if hasApp("code") then
        gui.open("code", "/" .. e.path)
    elseif hasApp("editor") then
        gui.open("editor", "/" .. e.path)
    else
        gui.run("edit " .. quote("/" .. e.path))
    end
end

local function open(e)
    if not e then return end
    if e.dir then
        cd(e.path)
        return
    end
    gui.openFile("/" .. e.path)
end

local function writable(dir)
    if fs.isReadOnly(dir) then
        A:alert("Pliki", "Nie masz prawa zapisu w /" .. dir .. ".")
        return false
    end
    return true
end

local function newFile()
    if not writable(cwd) then return end
    local name = A:prompt("Nowy plik", "Nazwa pliku (z rozszerzeniem):", "nowy.txt")
    if not name or name == "" then return end
    local path = fs.combine(cwd, name)
    if fs.exists(path) then return A:alert("Nowy plik", "Taki plik już istnieje.") end
    if try("Nowy plik", function()
        local h, err = fs.open(path, "w")
        if not h then error(err or "Nie można utworzyć pliku", 0) end
        h.close()
    end) then
        load(fs.getName(path))
        edit({ path = path })
    end
end

local function newFolder()
    if not writable(cwd) then return end
    local name = A:prompt("Nowy folder", "Nazwa folderu:", "nowy folder")
    if not name or name == "" then return end
    local path = fs.combine(cwd, name)
    if fs.exists(path) then return A:alert("Nowy folder", "Taki element już istnieje.") end
    if try("Nowy folder", fs.makeDir, path) then load(fs.getName(path)) end
end

local function rename(e)
    if not e or e.rom or e.drive then return end
    local name = A:prompt("Zmień nazwę", "Nowa nazwa dla " .. e.name .. ":", e.name)
    if not name or name == "" or name == e.name then return end
    local dest = fs.combine(cwd, name)
    if fs.exists(dest) then return A:alert("Zmień nazwę", "Element o nazwie " .. name .. " już istnieje.") end
    if try("Zmień nazwę", fs.move, e.path, dest) then load(fs.getName(dest)) end
end

local function copy(e)
    local base, x = e.name:match("^(.-)(%.[^.]*)$")
    if not base or base == "" then base, x = e.name, "" end
    local name = A:prompt("Kopiuj", "Nazwa kopii (albo ścieżka):", base .. "_kopia" .. x)
    if not name or name == "" then return end
    local dest = name:sub(1, 1) == "/" and fs.combine(name, "") or fs.combine(cwd, name)
    if fs.exists(dest) then return A:alert("Kopiuj", "/" .. dest .. " już istnieje.") end
    if try("Kopiuj", fs.copy, e.path, dest) then load(fs.getName(dest)) end
end

local function delete(e)
    if not e then return end
    if e.rom or e.drive then return A:alert("Usuń", "Tego elementu nie można usunąć.") end
    local what = e.dir and ("folder " .. e.name .. " z całą zawartością") or ("plik " .. e.name)
    if A:confirm("Usuń", "Na pewno usunąć " .. what .. "?", "Usuń", "Anuluj", true) then
        if try("Usuń", fs.delete, e.path) then
            load()
            A:say("Usunięto " .. e.name)
        end
    end
end

local function setWallpaper(e)
    local ok, err = gui.setWallpaperImage("/" .. e.path)
    if ok then A:say("Tapeta: " .. e.name) else A:alert("Tapeta", tostring(err)) end
end

local function import(transfer)
    if not writable(cwd) then return end
    local saved = 0
    for _, file in ipairs(transfer.getFiles()) do
        local name = file.getName()
        local path = fs.combine(cwd, name)
        if not fs.exists(path) or A:confirm("Plik istnieje", "Nadpisać " .. name .. "?", "Nadpisz", "Pomiń") then
            if try("Import", function()
                local h = assert(fs.open(path, "wb"))
                h.write(file.readAll() or "")
                h.close()
            end) then saved = saved + 1 end
        end
    end
    load()
    A:say("Zapisano plików: " .. saved)
end

local WALL = { nfp = true, nft = true, bimg = true, iwp = true }

local function contextMenu(e, x, y)
    local isFile = e and not e.dir
    local x0 = isFile and ext(e.name) or nil
    local fixed = not e or e.rom or e.drive
    local items, acts = {}, {}
    local function add(label, fn, disabled, hint)
        items[#items + 1] = { label = label, disabled = disabled, hint = hint }
        acts[#items] = fn
    end
    if e then
        add("Otwórz", function() open(e) end, false, "Enter")
        add("Otwórz za pomocą...", function() gui.openWith("/" .. e.path) end, not isFile)
        add("Uruchom", function() run(e) end, not (isFile and (x0 == "" or x0 == "lua")))
        add("Edytuj", function() edit(e) end, not isFile)
        if isFile and WALL[x0] then add("Ustaw jako tapetę", function() setWallpaper(e) end) end
        items[#items + 1] = "-"
        add("Zmień nazwę...", function() rename(e) end, fixed, "F2")
        add("Kopiuj...", function() copy(e) end)
        add("Usuń", function() delete(e) end, fixed, "Delete")
        items[#items + 1] = "-"
    end
    add("Nowy plik...", newFile)
    add("Nowy folder...", newFolder)
    items[#items + 1] = "-"
    add(showHidden and "Ukryj ukryte pliki" or "Pokaż ukryte pliki", function()
        showHidden = not showHidden
        load()
    end)
    add("Odśwież", function() load() end)
    local c = A:menu(x, y, items)
    if c and acts[c] then acts[c]() end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local function drawToolbar(wide)
    local S, TH, W = A.S, A.TH, A.W
    A:bar(0, TBH)
    local x = 6
    x = x + A:tool("back", x, 4, "chevL", nil, { disabled = #back == 0, w = 16 }) + 1
    x = x + A:tool("fwd", x, 4, "chevR", nil, { disabled = #fwd == 0, w = 16 }) + 1
    x = x + A:tool("up", x, 4, "arrowU", nil, { disabled = cwd == "", w = 18 }) + 6
    -- po prawej: widok i "+"
    local rx = W - 6
    rx = rx - 18
    A:tool("more", rx, 4, "more", nil, { w = 18 })
    rx = rx - 18 - 2
    A:tool("plus", rx, 4, "plus", nil, { w = 18, disabled = fs.isReadOnly(cwd) })
    rx = rx - 8 - 18
    A:tool("view:icons", rx, 4, "grid", nil, { w = 18, on = viewMode == "icons" })
    rx = rx - 18
    A:tool("view:list", rx, 4, "list", nil, { w = 18, on = viewMode == "list" })
    -- nazwa folderu
    local title = folderName(cwd)
    local tw = rx - 8 - x
    if tw > 20 then A:text(x, 9, A:fit(title, tw, true), TH.text, true) end
end

local function drawSidebar()
    local S, TH, pal, H = A.S, A.TH, A.pal, A.H
    S:fill(0, TBH, SBW, H - TBH, TH.side)
    S:fill(SBW - 1, TBH, 1, H - TBH, TH.sideLine)
    local list, drives = places()
    local y = TBH + 6
    local function section(title, items)
        A:text(10, y + 1, papp.pui.upper(title), TH.head)
        y = y + 11
        for _, p in ipairs(items) do
            local key = "place:" .. p.path
            local on = cwd == fs.combine(p.path, "")
            if on or A.hover == key then
                S:rrect(5, y, SBW - 11, 15, 5, on and TH.toolOn or TH.sideHover, pal, TH.side)
            end
            S:symbol(p.sym, 11, y + 4, TH.accent)
            A:text(23, y + 4, A:fit(p.label, SBW - 30), TH.text, on)
            A.hb:add("place", 0, y, SBW, 15, p, key)
            y = y + 15
        end
        y = y + 6
    end
    section("Miejsca", list)
    if #drives > 0 then section("Dyski", drives) end
end

local function drawList(x0, y0, w, h)
    local S, TH, pal = A.S, A.TH, A.pal
    local showKind = w >= 250
    local sizeW, kindW = 44, showKind and 64 or 0
    local nameW = w - 16 - 24 - sizeW - (showKind and (kindW + 8) or 0)
    -- naglowek
    S:fill(x0, y0, w, HDR, TH.card)
    S:fill(x0, y0 + HDR - 1, w, 1, TH.sep)
    A:text(x0 + 26, y0 + 4, "Nazwa", TH.head)
    local sx = x0 + 26 + nameW + 8
    A:text(sx + sizeW - A:width("Rozmiar"), y0 + 4, "Rozmiar", TH.head)
    S:fill(sx - 4, y0 + 3, 1, HDR - 6, TH.sep)
    if showKind then
        A:text(sx + sizeW + 8, y0 + 4, "Rodzaj", TH.head)
        S:fill(sx + sizeW + 4, y0 + 3, 1, HDR - 6, TH.sep)
    end
    local ly, lh = y0 + HDR, h - HDR
    area.x, area.y, area.w, area.h = x0, ly, w, lh
    contentH = #entries * ROW
    scroll = max(0, min(scroll, max(0, contentH - lh)))
    S:fill(x0, ly, w, lh, TH.card)
    local old = S:clip(x0, ly, w, lh)
    for i, e in ipairs(entries) do
        local ry = ly + (i - 1) * ROW - scroll
        if ry + ROW > ly and ry < ly + lh then
            local on = i == sel
            local bg = on and (A.focused and TH.sel or TH.selDim) or (i % 2 == 0 and TH.alt or TH.card)
            S:fill(x0, ry, w, ROW, bg)
            local fg = on and (A.focused and TH.selText or TH.selDimText) or ((e.ro and not e.dir) and TH.sub or TH.text)
            local sub = on and fg or TH.sub
            local ic = A:fileIcon(e.name, e.dir, true)
            if ic then S:image(ic, x0 + 8, ry + 1) end
            A:text(x0 + 26, ry + 4, A:fit(e.name, nameW), fg)
            local size = e.dir and (e.drive and (e.rom and "ROM" or "dysk") or "--") or papp.size(e.size)
            A:text(sx + sizeW - A:width(size), ry + 4, size, sub)
            if showKind then A:text(sx + sizeW + 8, ry + 4, A:fit(kindLabel(e), kindW), sub) end
            A.hb:add("item", x0, max(ry, ly), w - 6, ROW, i, "item:" .. i)
        end
    end
    if #entries == 0 then A:center(x0, w, ly + 12, "Folder jest pusty", TH.sub) end
    S:unclip(old)
    A:scrollbar("scroll", x0 + w - 5, ly, lh, contentH, lh, scroll)
end

local function drawIcons(x0, y0, w, h)
    local S, TH, pal, F = A.S, A.TH, A.pal, A.F
    area.x, area.y, area.w, area.h = x0, y0, w, h
    local per = max(1, floor((w - 8) / GRID_W))
    local gx = x0 + floor((w - per * GRID_W) / 2)
    contentH = math.ceil(#entries / per) * GRID_H + 8
    scroll = max(0, min(scroll, max(0, contentH - h)))
    S:fill(x0, y0, w, h, TH.card)
    local old = S:clip(x0, y0, w, h)
    for i, e in ipairs(entries) do
        local r, c = floor((i - 1) / per), (i - 1) % per
        local cx, cy = gx + c * GRID_W, y0 + 6 + r * GRID_H - scroll
        if cy + GRID_H > y0 and cy < y0 + h then
            local on = i == sel
            local ic = A:fileIcon(e.name, e.dir, false)
            local ix = cx + floor((GRID_W - 24) / 2)
            if on or A.hover == "item:" .. i then
                S:rrect(ix - 4, cy - 2, 32, 31, 5, on and TH.selDim or TH.hover, pal, TH.card)
            end
            if ic then S:image(ic, ix, cy) end
            local lines = F:wrap(e.name, GRID_W - 6)
            if #lines > 2 then lines = { lines[1], F:fit(table.concat(lines, " ", 2), GRID_W - 6) } end
            for k, l in ipairs(lines) do
                local lw = F:width(l)
                local lx = cx + floor((GRID_W - lw) / 2)
                local ly = cy + 30 + (k - 1) * 9
                if on then
                    S:rrect(lx - 3, ly - 1, lw + 6, 9, 3, A.focused and TH.sel or TH.selDim, pal, TH.card)
                end
                A:text(lx, ly, l, on and (A.focused and TH.selText or TH.selDimText) or TH.text)
            end
            A.hb:add("item", cx, max(cy - 2, y0), GRID_W, GRID_H, i, "item:" .. i)
        end
    end
    if #entries == 0 then A:center(x0, w, y0 + 12, "Folder jest pusty", TH.sub) end
    S:unclip(old)
    A:scrollbar("scroll", x0 + w - 5, y0, h, contentH, h, scroll)
end

local function drawStatus(x0, w)
    local TH, H = A.TH, A.H
    local S = A.S
    S:fill(x0, H - STH, w, STH, TH.side)
    S:fill(x0, H - STH, w, 1, TH.sideLine)
    local e = selected()
    local right
    if fs.getDrive(cwd) == "rom" then
        right = "tylko do odczytu"
    elseif fs.isReadOnly(cwd) then
        right = "brak zapisu"
    else
        right = papp.space(cwd)
    end
    local left
    if e then
        left = e.name .. (e.dir and "" or (" - " .. papp.size(e.size)))
    else
        local n = #entries
        left = n .. (n == 1 and " element" or ((n % 10 >= 2 and n % 10 <= 4 and (n % 100 < 10 or n % 100 >= 20)) and " elementy" or " elementów"))
    end
    local rw = A:width(right)
    A:text(x0 + w - 8 - rw, H - STH + 5, right, TH.sub)
    A:text(x0 + 8, H - STH + 5, A:fit(left, w - rw - 24), TH.sub)
end

function A:draw()
    local S, TH, W, H = self.S, self.TH, self.W, self.H
    S:fill(0, 0, W, H, TH.page)
    local wide = W >= 230
    local sbw = wide and SBW or 0
    self.toastX, self.toastW, self.toastLift = sbw, W - sbw, STH
    drawToolbar(wide)
    if wide then drawSidebar() end
    local cy, ch = TBH, H - TBH - STH
    if viewMode == "icons" then drawIcons(sbw, cy, W - sbw, ch) else drawList(sbw, cy, W - sbw, ch) end
    drawStatus(sbw, W - sbw)
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
local function perRow()
    if viewMode ~= "icons" then return 1 end
    return max(1, floor((area.w - 8) / GRID_W))
end

local function ensureVisible()
    if not sel then return end
    local top, bottom
    if viewMode == "icons" then
        local r = floor((sel - 1) / perRow())
        top, bottom = 6 + r * GRID_H, 6 + (r + 1) * GRID_H
    else
        top, bottom = (sel - 1) * ROW, sel * ROW
    end
    if top < scroll then scroll = top end
    if bottom > scroll + area.h then scroll = bottom - area.h end
end

local drag = nil
load()
A:run(function(ev)
    local name = ev[1]
    if name == "mouse_click" then
        local btn, x, y = ev[2], ev[3], ev[4]
        local z = A.hb:test(x, y)
        drag = nil
        local id = z and z.id
        if id == "back" then goBack()
        elseif id == "fwd" then goForward()
        elseif id == "up" then goUp()
        elseif id == "view:list" or id == "view:icons" then
            viewMode = id:sub(6)
            ensureVisible()
        elseif id == "plus" then
            local c = A:menu(z.x, z.y + z.h + 2, { { label = "Nowy plik..." }, { label = "Nowy folder..." } })
            if c == 1 then newFile() elseif c == 2 then newFolder() end
        elseif id == "more" then
            local c = A:menu(z.x, z.y + z.h + 2, {
                { label = "Pokaż ukryte pliki", checked = showHidden },
                { label = "Odśwież" }, "-",
                { label = "Otwórz terminal tutaj" },
            })
            if c == 1 then
                showHidden = not showHidden
                load()
            elseif c == 2 then
                load()
            elseif c == 4 then
                gui.open("terminal", "/" .. cwd)
            end
        elseif id == "place" then
            cd(z.data.path)
        elseif id == "item" then
            sel = z.data
            if btn == 2 then
                A:refresh()
                contextMenu(entries[sel], x, y)
            elseif A:double("item:" .. sel) then
                open(entries[sel])
            end
        elseif id == "scroll" then
            drag = z
            scroll = A:scrollTo(z, y)
        elseif x >= area.x and y >= area.y and y < area.y + area.h then
            sel = nil
            if btn == 2 then
                A:refresh()
                contextMenu(nil, x, y)
            end
        end
        return true
    elseif name == "mouse_drag" and drag then
        scroll = A:scrollTo(drag, ev[4])
        return true
    elseif name == "mouse_up" then
        drag = nil
    elseif name == "mouse_scroll" then
        scroll = max(0, scroll + ev[2] * (viewMode == "icons" and GRID_H or ROW * 2))
        return true
    elseif name == "key" then
        local k = ev[2]
        local n = #entries
        local step = perRow()
        if k == keys.up or k == keys.down or (viewMode == "icons" and (k == keys.left or k == keys.right)) then
            local d = (k == keys.up and -step) or (k == keys.down and step) or (k == keys.left and -1) or 1
            sel = sel and max(1, min(n, sel + d)) or (n > 0 and 1 or nil)
            ensureVisible()
        elseif k == keys.home then
            sel = n > 0 and 1 or nil
            ensureVisible()
        elseif k == keys["end"] then
            sel = n > 0 and n or nil
            ensureVisible()
        elseif k == keys.enter or k == keys.numPadEnter then
            open(selected())
        elseif k == keys.backspace then
            goUp()
        elseif k == keys.delete then
            delete(selected())
        elseif k == keys.f2 then
            rename(selected())
        elseif k == keys.f5 then
            load()
        else
            return nil
        end
        return true
    elseif name == "file_transfer" then
        import(ev[2])
        return true
    elseif name == "iskra_focus" and ev[2] then
        load()   -- pliki mogly sie zmienic
        return true
    end
end)
