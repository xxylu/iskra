--[[
  Iskra OS - Pliki: menedzer plikow (wersja tekstowa - bez trybu graficznego)
  Uzycie: files [katalog]   (domyslnie katalog domowy)

  Podwojne klikniecie / Enter - otworz (folder; plik - aplikacja skojarzona
                               z rozszerzeniem, patrz "Otworz za pomoca")
  Prawy przycisk             - menu (otworz za pomoca, uruchom, edytuj,
                               zmien nazwe, kopiuj, usun...)
  Backspace                  - folder wyzej, Delete - usun
  Operacje bez uprawnien mozna powtorzyc jako root (haslo roota).
  Pliki przeciagniete na ekran komputera trafiaja do biezacego folderu.
]]

local args = { ... }
local home = gui.home()
local cwd = fs.combine(args[1] or home, "")
if not fs.isDir(cwd) then cwd = fs.combine(home, "") end
local showHidden = false
local entries = {}
local hb = ui.hitbox()
local lastClick = { index = nil, time = 0 }
local W, H = term.getSize()
local th = ui.theme

local function quote(s) return '"' .. s .. '"' end

local function ext(name)
    local e = name:match("^.+%.([%w_]+)$")
    return e and e:lower() or ""
end

local function hasApp(id)
    for _, a in ipairs(gui.apps()) do
        if a.id == id then return true end
    end
    return false
end

local function iconColor(e)
    if e.up then return colors.lightGray end
    if e.dir then
        if e.drive then return e.rom and colors.orange or colors.cyan end
        return colors.yellow
    end
    local x = ext(e.name)
    if x == "" or x == "lua" then return colors.blue end
    if x == "cpp" or x == "cc" or x == "c" or x == "h" then return colors.red end
    if x == "nfp" or x == "nft" or x == "bimg" or x == "iwp" or x == "png" then return colors.magenta end
    if x == "txt" or x == "md" then return colors.white end
    return colors.lightGray
end

local list = ui.list {
    render = function(e, _, selected, w)
        local size
        if e.up then
            size = ""
        elseif e.dir then
            size = e.drive and (e.rom and "ROM" or "dysk") or "<DIR>"
        else
            size = ui.formatSize(e.size)
        end
        local nameW = w - 5 - #size - 1
        local name = ui.pad(e.name .. ((e.dir and not e.up) and "/" or ""), nameW)
        -- druga kolumna to kolorowy kwadracik - "ikona" typu pliku
        local text = " \143 " .. name .. " " .. size .. "  "
        local bg = ui.th(selected and "select" or "bg")
        local fg = (e.ro and not e.up) and ui.th("mutedText") or ui.th(selected and "selectText" or "fg")
        local n = #text
        return text, fg .. ui.hex(iconColor(e)) .. string.rep(fg, n - 2), string.rep(bg, n)
    end,
}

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
    if cwd ~= "" then
        table.insert(entries, 1, { name = "..", path = fs.getDir(cwd), dir = true, up = true })
    end
    list:setItems(entries)
    if selectName then
        for i, e in ipairs(entries) do
            if e.name == selectName then
                list.sel = i
                list:ensureVisible()
            end
        end
    end
    gui.setTitle("Pliki - /" .. cwd)
end

local function selected() return entries[list.sel] end

local function cd(path, selectName)
    cwd = fs.combine(path, "")
    lastClick.index = nil
    load(selectName)
end

local function goUp()
    if cwd ~= "" then cd(fs.getDir(cwd), fs.getName(cwd)) end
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
        if ui.confirm(title, "Brak uprawnien: " .. err .. ". Sprobowac jako root?", "Jako root", "Anuluj") then
            local args = table.pack(...)
            local res, done, serr = pcall(gui.sudo, "Operacja wymaga hasla roota.", fn, table.unpack(args, 1, args.n))
            if res and done then return true end
            if not res then
                ui.alert(title, short(done))
            elseif serr ~= "Anulowano" then
                ui.alert(title, tostring(serr))
            end
            return false
        end
        return false
    end
    ui.alert(title, err)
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
        if e.up then goUp() else cd(e.path) end
        return
    end
    gui.openFile("/" .. e.path)
end

local function writable(dir)
    if fs.isReadOnly(dir) then
        ui.alert("Pliki", "Nie masz prawa zapisu w /" .. dir .. ".")
        return false
    end
    return true
end

local function newFile()
    if not writable(cwd) then return end
    local name = ui.prompt("Nowy plik", "Nazwa pliku (z rozszerzeniem):", "nowy.txt")
    if not name or name == "" then return end
    local path = fs.combine(cwd, name)
    if fs.exists(path) then return ui.alert("Nowy plik", "Taki plik juz istnieje.") end
    if try("Nowy plik", function()
        local h, err = fs.open(path, "w")
        if not h then error(err or "Nie mozna utworzyc pliku", 0) end
        h.close()
    end) then
        load(fs.getName(path))
        edit({ path = path })
    end
end

local function newFolder()
    if not writable(cwd) then return end
    local name = ui.prompt("Nowy folder", "Nazwa folderu:", "nowy folder")
    if not name or name == "" then return end
    local path = fs.combine(cwd, name)
    if try("Nowy folder", fs.makeDir, path) then load(fs.getName(path)) end
end

local function rename(e)
    local name = ui.prompt("Zmien nazwe", "Nowa nazwa dla " .. e.name .. ":", e.name)
    if not name or name == "" or name == e.name then return end
    local dest = fs.combine(cwd, name)
    if try("Zmien nazwe", fs.move, e.path, dest) then load(fs.getName(dest)) end
end

local function copy(e)
    local base, x = e.name:match("^(.-)(%.[^.]*)$")
    if not base or base == "" then base, x = e.name, "" end
    local name = ui.prompt("Kopiuj", "Nazwa kopii (lub sciezka):", base .. "_kopia" .. x)
    if not name or name == "" then return end
    local dest = name:sub(1, 1) == "/" and fs.combine(name, "") or fs.combine(cwd, name)
    if try("Kopiuj", fs.copy, e.path, dest) then load(fs.getName(dest)) end
end

local function delete(e)
    if not e or e.up then return end
    if e.rom or e.drive then return ui.alert("Usun", "Tego elementu nie mozna usunac.") end
    local what = e.dir and ("folder " .. e.name .. " z cala zawartoscia") or ("plik " .. e.name)
    if ui.confirm("Usun", "Na pewno usunac " .. what .. "?", "Usun", "Anuluj") then
        if try("Usun", fs.delete, e.path) then load() end
    end
end

local function import(transfer)
    if not writable(cwd) then return end
    local saved = 0
    for _, file in ipairs(transfer.getFiles()) do
        local name = file.getName()
        local path = fs.combine(cwd, name)
        if not fs.exists(path) or ui.confirm("Plik istnieje", "Nadpisac " .. name .. "?") then
            if try("Import", function()
                local h = assert(fs.open(path, "wb"))
                h.write(file.readAll() or "")
                h.close()
            end) then saved = saved + 1 end
        end
    end
    gui.notify("Zapisano plikow: " .. saved .. " w /" .. cwd, "ok")
    load()
end

local function placesMenu(x, y)
    local items = {
        { label = "Nowy plik" }, { label = "Nowy folder" }, "-",
        { label = "Katalog domowy" }, { label = "Pulpit" }, { label = "Katalog glowny" }, "-",
        { label = (showHidden and "Ukryj" or "Pokaz") .. " ukryte" }, { label = "Odswiez" },
    }
    local c = ui.menu(x, y, items)
    if c == 1 then newFile()
    elseif c == 2 then newFolder()
    elseif c == 4 then cd(home)
    elseif c == 5 then cd(gui.desktop() or home)
    elseif c == 6 then cd("")
    elseif c == 8 then showHidden = not showHidden; load()
    elseif c == 9 then load()
    end
end

local function contextMenu(e, x, y)
    local isFile = e and not e.dir
    local x0 = isFile and ext(e.name) or nil
    local fixed = not e or e.up or e.rom or e.drive
    local items = {
        { label = "Otworz", disabled = not e },
        { label = "Otworz za pomoca...", disabled = not isFile },
        { label = "Uruchom", disabled = not (isFile and (x0 == "" or x0 == "lua")) },
        { label = "Edytuj", disabled = not isFile },
        { label = "Ustaw jako tapete", disabled = not (isFile and (x0 == "nfp" or x0 == "nft" or x0 == "bimg" or x0 == "iwp")) },
        "-",
        { label = "Zmien nazwe", disabled = fixed },
        { label = "Kopiuj", disabled = not e or e.up },
        { label = "Usun", disabled = fixed },
        "-",
        { label = "Nowy plik" },
        { label = "Nowy folder" },
        { label = "Odswiez" },
    }
    local choice = ui.menu(x, y, items)
    if choice == 1 then open(e)
    elseif choice == 2 then gui.openWith("/" .. e.path)
    elseif choice == 3 then run(e)
    elseif choice == 4 then edit(e)
    elseif choice == 5 then
        local ok, err = gui.setWallpaperImage("/" .. e.path)
        if ok then
            gui.notify("Tapeta: " .. e.name, "ok")
        else
            ui.alert("Tapeta", tostring(err))
        end
    elseif choice == 7 then rename(e)
    elseif choice == 8 then copy(e)
    elseif choice == 9 then delete(e)
    elseif choice == 11 then newFile()
    elseif choice == 12 then newFolder()
    elseif choice == 13 then load()
    end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local function draw()
    W, H = term.getSize()
    hb:clear()
    -- pasek narzedzi
    ui.fill(1, 1, W, 1, th.panel)
    ui.button(hb, "up", 1, 1, "\24", "flat", cwd == "")
    ui.button(hb, "home", 4, 1, "~", "flat", cwd == fs.combine(home, ""))
    ui.write(7, 1, ui.trunc("/" .. cwd, W - 11), th.panelText, th.panel)
    ui.button(hb, "menu", W - 2, 1, "+", "primary")
    -- lista
    list.x, list.y, list.w, list.h = 1, 2, W, math.max(1, H - 2)
    list:clamp()
    list:draw()
    -- pasek stanu
    local e = selected()
    local left
    if e and not e.up and not e.dir then
        left = e.name .. " (" .. ui.formatSize(e.size) .. ")"
    else
        local n = #entries - ((cwd ~= "") and 1 or 0)
        left = n .. " elem."
    end
    local right
    if fs.getDrive(cwd) == "rom" then
        right = "tylko odczyt"
    elseif fs.isReadOnly(cwd) then
        right = "brak zapisu"
    else
        right = ui.formatSpace(cwd)
    end
    ui.fill(1, H, W, 1, th.status)
    ui.write(2, H, ui.trunc(left, W - #right - 3), th.statusText, th.status)
    ui.write(W - #right, H, right, th.statusText, th.status)
    term.setCursorBlink(false)
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
load()
while true do
    draw()
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if name == "mouse_click" then
        local button, x, y = ev[2], ev[3], ev[4]
        local id = hb:test(x, y)
        if id == "up" then
            goUp()
        elseif id == "home" then
            cd(home)
        elseif id == "menu" then
            placesMenu(W - 16, 2)
        elseif y >= list.y and y < list.y + list.h then
            local i = list:click(x, y)
            if button == 2 then
                draw()
                contextMenu(i and entries[i] or nil, x, y)
            elseif i then
                local t = os.epoch("utc")
                if lastClick.index == i and t - lastClick.time < 500 then
                    lastClick.index = nil
                    open(entries[i])
                else
                    lastClick.index, lastClick.time = i, t
                end
            end
        end
    elseif name == "mouse_scroll" then
        list:scrollBy(ev[2])
    elseif name == "key" then
        local k = ev[2]
        if list:key(k) then
            lastClick.index = nil
        elseif k == keys.enter or k == keys.numPadEnter then
            open(selected())
        elseif k == keys.backspace then
            goUp()
        elseif k == keys.delete then
            delete(selected())
        end
    elseif name == "file_transfer" then
        import(ev[2])
    elseif name == "iskra_focus" and ev[2] then
        load(selected() and selected().name) -- pliki mogly sie zmienic
    end
end
