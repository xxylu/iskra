--[[
  Iskra OS - Pliki: menedzer plikow (wersja tekstowa - bez trybu graficznego)
  Uzycie: files [katalog]   (domyslnie katalog domowy)

  Podwojne klikniecie / Enter - otworz (folder; plik - aplikacja skojarzona
                               z rozszerzeniem, patrz "Otworz za pomoca")
  Prawy przycisk             - menu (otworz za pomoca, uruchom, edytuj,
                               zmien nazwe, kopiuj, usun...)
  Backspace                  - folder wyzej, Delete - do kosza
  Menu "+" > Kosz            - przywracanie, usuwanie na zawsze, oproznianie
  Operacje bez uprawnien mozna powtorzyc jako root (haslo roota).
  Pliki przeciagniete na ekran komputera trafiaja do biezacego folderu.
]]

local args = { ... }
local ENV = _ENV or getfenv(1)
local fileacts = assert(loadfile(fs.combine(iskra.root, "lib/fileacts.lua"), nil, ENV))()
local util = fileacts.util
local ext = fileacts.ext
local home = gui.home()
local cwd = fs.combine(args[1] or home, "")
if not fs.isDir(cwd) then cwd = fs.combine(home, "") end
local showHidden = false
local entries = {}
local hb = ui.hitbox()
local lastClick = { index = nil, time = 0 }
local W, H = term.getSize()
local th = ui.theme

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
    entries, cwd = fileacts.list(cwd, showHidden)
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
    gui.setTitle(fileacts.inTrash(cwd) and "Pliki - Kosz" or ("Pliki - /" .. cwd))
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
-- Okna dialogowe, komunikaty i katalog dla wspolnych akcji (lib/fileacts.lua).
-- Dialogi z lib/ui.lua i powiadomienia same zamieniaja polskie litery na ASCII.
local act = fileacts.new {
    prompt = function(title, text, default) return ui.prompt(title, text, default) end,
    alert = function(title, text) return ui.alert(title, text) end,
    confirm = function(title, text, yes, no) return ui.confirm(title, text, yes, no) end,
    say = function(text, level) gui.notify(text, level or "ok") end,
    asRoot = function(title, reason, fn, ...)
        local res, done, err = pcall(gui.sudo, reason, fn, ...)
        if res and done then return true end
        if not res then
            ui.alert(title, util.errmsg(done))
        elseif err ~= "Anulowano" then
            ui.alert(title, tostring(err))
        end
        return false
    end,
    cwd = function() return cwd end,
    reload = function(selectName) load(selectName) end,
    cd = function(path, selectName) cd(path, selectName) end,
}
local open, delete = act.open, act.delete

local function placesMenu(x, y)
    local items = {
        { label = "Nowy plik" }, { label = "Nowy folder" }, "-",
        { label = "Katalog domowy" }, { label = "Pulpit" }, { label = "Kosz" }, { label = "Katalog glowny" }, "-",
        { label = (showHidden and "Ukryj" or "Pokaz") .. " ukryte" }, { label = "Odswiez" },
    }
    local c = ui.menu(x, y, items)
    if c == 1 then act.newFile()
    elseif c == 2 then act.newFolder()
    elseif c == 4 then cd(home)
    elseif c == 5 then cd(gui.desktop() or home)
    elseif c == 6 then cd(fileacts.trashDir())
    elseif c == 7 then cd("")
    elseif c == 9 then showHidden = not showHidden; load()
    elseif c == 10 then load()
    end
end

local function trashMenu(e, x, y)
    local item = e and not e.up and e or nil
    local items = {
        { label = "Przywroc", disabled = not (item and item.trash) },
        { label = "Otworz", disabled = not e },
        { label = "Usun na zawsze", disabled = not item },
        "-",
        { label = "Oproznij kosz" },
        { label = "Odswiez" },
    }
    local c = ui.menu(x, y, items)
    if c == 1 then act.restore(item)
    elseif c == 2 then open(e)
    elseif c == 3 then delete(item)
    elseif c == 5 then act.emptyTrash()
    elseif c == 6 then load()
    end
end

local function contextMenu(e, x, y)
    if fileacts.inTrash(cwd) then return trashMenu(e, x, y) end
    local isFile = e and not e.dir
    local fixed = fileacts.fixed(e)
    local items = {
        { label = "Otworz", disabled = not e },
        { label = "Otworz za pomoca...", disabled = not isFile },
        { label = "Uruchom", disabled = not fileacts.runnable(e) },
        { label = "Edytuj", disabled = not isFile },
        { label = "Ustaw jako tapete", disabled = not fileacts.wallpaper(e) },
        "-",
        { label = "Zmien nazwe", disabled = fixed },
        { label = "Kopiuj", disabled = not e or e.up },
        { label = "Do kosza", disabled = fixed },
        "-",
        { label = "Nowy plik" },
        { label = "Nowy folder" },
        { label = "Odswiez" },
    }
    local choice = ui.menu(x, y, items)
    if choice == 1 then open(e)
    elseif choice == 2 then act.openWith(e)
    elseif choice == 3 then act.run(e)
    elseif choice == 4 then act.edit(e)
    elseif choice == 5 then act.setWallpaper(e)
    elseif choice == 7 then act.rename(e)
    elseif choice == 8 then act.copy(e)
    elseif choice == 9 then delete(e)
    elseif choice == 11 then act.newFile()
    elseif choice == 12 then act.newFolder()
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
        act.import(ev[2])
    elseif name == "iskra_focus" and ev[2] then
        load(selected() and selected().name) -- pliki mogly sie zmienic
    end
end
