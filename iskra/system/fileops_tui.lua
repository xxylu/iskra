--[[
  Iskra OS - male okienka operacji na plikach (uzywane przez pulpit)
  (wersja tekstowa dla komputerow bez trybu graficznego; uruchamia ja
  system/fileops.lua)
  Uzycie: fileops <akcja> <sciezka>
    newfile <folder>  - nowy plik z wybranym rozszerzeniem
    newdir <folder>   - nowy folder
    rename <plik>     - zmiana nazwy
    delete <plik>     - usuniecie na zawsze (z potwierdzeniem)
    emptytrash        - oproznienie kosza (z potwierdzeniem)

  Program dziala z uprawnieniami zalogowanego uzytkownika, wiec obowiazuja
  go zwykle prawa dostepu do plikow.
]]

local action, target = ...
local th = ui.theme
target = fs.combine(target or "", "")

local util = dofile(fs.combine(iskra.root, "lib/util.lua"))
local short = util.errmsg

-- Czy nazwa pliku jest poprawna (bez ukosnikow i znakow specjalnych)?
local function checkName(name)
    local e = util.badName(name)
    if e then return false, ui.ascii((e:gsub("%.$", ""))) end
    return true
end

local function background()
    local w, h = term.getSize()
    ui.fill(1, 1, w, h, th.bg)
end

-- ---------------------------------------------------------------------
-- Nowy plik: nazwa + rozszerzenie (z szybkim wyborem)
-- ---------------------------------------------------------------------
local EXTS = { "txt", "lua", "nfp", "md" }

local function newFile()
    gui.setTitle("Nowy plik")
    local hb = ui.hitbox()
    local form = ui.form {
        x = 2, y = 2, labelW = 7, gap = 2,
        fields = { { id = "name", label = "Nazwa", default = "nowy plik" }, { id = "ext", label = "Rozsz.", default = "txt" } },
    }
    local message
    local function draw()
        local w, h = term.getSize()
        hb:clear()
        background()
        form:layout(2, 2, w - 2)
        local x = 9
        ui.write(2, 6, "Typ:", th.mutedText, th.bg)
        local cur = form.fields[2].tf and "" or form.fields[2].value
        for _, e in ipairs(EXTS) do
            if x + #e + 2 > w then break end
            x = x + ui.button(hb, "ext:" .. e, x - 2, 6, "." .. e, cur == e and "primary" or "normal") + 1
        end
        if x + 6 <= w then ui.button(hb, "ext:", x - 2, 6, "brak", cur == "" and "primary" or "normal") end
        if message then ui.write(2, h - 1, ui.trunc(message, w - 20), th.error, th.bg) end
        local bx = w - 18
        bx = bx + ui.button(hb, "ok", bx, h - 1, "Utworz", "primary") + 1
        ui.button(hb, "cancel", bx, h - 1, "Anuluj")
        form:draw()
    end
    local function create()
        local v = form:values()
        local name = v.name:gsub("^%s+", ""):gsub("%s+$", "")
        local ext = v.ext:gsub("^%.", ""):gsub("%s", "")
        local ok, err = checkName(name)
        if ok and ext ~= "" and not ext:match("^[%w_]+$") then
            ok, err = false, "Rozszerzenie: tylko litery i cyfry"
        end
        if not ok then
            message = err
            form:focus(1)
            return false
        end
        local full = ext ~= "" and (name .. "." .. ext) or name
        local path = fs.combine(target, full)
        if fs.exists(path) then
            message = "Plik " .. full .. " juz istnieje"
            form:focus(1)
            return false
        end
        local h, herr = fs.open(path, "w")
        if not h then
            message = short(herr or "Nie mozna utworzyc pliku")
            form:focus(1)
            return false
        end
        h.close()
        gui.notify("Utworzono plik " .. full, "ok")
        return true
    end
    draw()
    while true do
        local ev = table.pack(os.pullEvent())
        local name = ev[1]
        if name == "mouse_click" then
            local id = hb:test(ev[3], ev[4])
            if id == "ok" then
                if create() then return end
                draw()
            elseif id == "cancel" then
                return
            elseif id and id:sub(1, 4) == "ext:" then
                form:set("ext", id:sub(5))
                draw()
            elseif form:event(table.unpack(ev, 1, ev.n)) == "focus" then
                draw()
            end
        elseif name == "key" or name == "char" or name == "paste" or name == "key_up" then
            if form:event(table.unpack(ev, 1, ev.n)) == "submit" then
                if create() then return end
                draw()
            end
        elseif name == "term_resize" or name == "iskra_theme" then
            draw()
        end
    end
end

-- ---------------------------------------------------------------------
-- Pozostale akcje (zwykle dialogi na cale okno - ramke i tytul ma okno)
-- ---------------------------------------------------------------------
local EMB = { embedded = true }
-- ---------------------------------------------------------------------
local function ask(title, text, default)
    while true do
        background()
        local name = ui.prompt(title, text, default, EMB)
        if not name then return nil end
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        local ok, err = checkName(name)
        if ok then return name end
        background()
        ui.alert(title, err, EMB)
        default = name
    end
end

local function try(title, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        background()
        ui.alert(title, short(err), EMB)
    end
    return ok
end

if action == "newfile" then
    newFile()
elseif action == "newdir" then
    gui.setTitle("Nowy folder")
    local name = ask("Nowy folder", "Nazwa folderu:", "nowy folder")
    if name then
        local path = fs.combine(target, name)
        if fs.exists(path) then
            background()
            ui.alert("Nowy folder", "Taki element juz istnieje.", EMB)
        elseif try("Nowy folder", fs.makeDir, path) then
            gui.notify("Utworzono folder " .. name, "ok")
        end
    end
elseif action == "rename" then
    gui.setTitle("Zmien nazwe")
    local old = fs.getName(target)
    local name = ask("Zmien nazwe", "Nowa nazwa dla " .. old .. ":", old)
    if name and name ~= old then
        local dest = fs.combine(fs.getDir(target), name)
        if fs.exists(dest) then
            background()
            ui.alert("Zmien nazwe", "Element " .. name .. " juz istnieje.", EMB)
        else
            try("Zmien nazwe", fs.move, target, dest)
        end
    end
elseif action == "delete" then
    gui.setTitle("Usun")
    background()
    local what = fs.isDir(target) and ("folder " .. fs.getName(target) .. " z cala zawartoscia")
        or ("plik " .. fs.getName(target))
    if ui.confirm("Usun", "Na pewno usunac " .. what .. "?", "Usun", "Anuluj", EMB) then
        try("Usun", fs.delete, target)
    end
elseif action == "emptytrash" then
    gui.setTitle("Kosz")
    background()
    local trash = dofile(fs.combine(iskra.root, "lib/trash.lua"))
    local n = trash.count(gui.home())
    if n == 0 then
        ui.alert("Kosz", "Kosz jest pusty.", EMB)
    elseif ui.confirm("Kosz", "Wszystkie elementy w koszu (" .. n
        .. ") zostana usuniete na zawsze.", "Oproznij", "Anuluj", EMB) then
        trash.empty(gui.home())
        gui.notify("Kosz jest pusty", "ok")
    end
else
    ui.alert("Operacje na plikach", "Nieznana akcja: " .. tostring(action), EMB)
end
