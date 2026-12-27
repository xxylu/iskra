--[[
  Iskra OS - male okienka operacji na plikach (uzywane przez pulpit),
  wersja graficzna.
  Uzycie: fileops <akcja> <sciezka>
    newfile <folder>  - nowy plik (nazwa z rozszerzeniem, szybki wybor typu)
    newdir <folder>   - nowy folder
    rename <plik>     - zmiana nazwy
    delete <plik>     - usuniecie na zawsze (z potwierdzeniem)
    emptytrash        - oproznienie kosza (lib/trash.lua, z potwierdzeniem)

  Program dziala z uprawnieniami zalogowanego uzytkownika, wiec obowiazuja
  go zwykle prawa dostepu do plikow. Bez trybu graficznego - wersja
  tekstowa z system/fileops_tui.lua.
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then
    return papp.fallback(fs.combine(iskra.root, "system/fileops_tui.lua"), ENV, table.unpack(args))
end

local action, target = args[1], fs.combine(args[2] or "", "")
local A = papp.new()

-- tekst, nazwy plikow, komunikaty bledow (lib/util.lua)
local util = dofile(fs.combine(iskra.root, "lib/util.lua"))
local trim, badName, short, splitExt = util.trim, util.badName, util.errmsg, util.splitExt

-- Nazwa folderu do tekstu ("Pulpit", "/" dla korzenia).
local function place(path)
    if path == "" then return "/" end
    return fs.getName(path)
end

-- Pozycja kursora przed rozszerzeniem ("notatki|.txt").
local function beforeExt(name)
    local base = name:match("^(.+)%.[%w_]+$")
    return base and #base or #name
end

-- ---------------------------------------------------------------------
-- Nowy plik: nazwa z rozszerzeniem; chipy zmieniaja rozszerzenie
-- ---------------------------------------------------------------------
local EXTS = { "txt", "lua", "nfp", "md" }


local function newFile()
    local chips = {}
    for _, e in ipairs(EXTS) do chips[#chips + 1] = { id = e, label = "." .. e } end
    chips[#chips + 1] = { id = "", label = "bez rozszerzenia" }
    local start = "nowy plik.txt"
    A:page {
        icon = "newfile", title = "Nowy plik",
        text = "W folderze " .. place(target),
        input = { text = start, pos = beforeExt(start) },
        chips = chips,
        chipOn = function(id, field)
            local _, ext = splitExt(trim(field.text))
            return ext == id
        end,
        onChip = function(id, field)
            local base = splitExt(trim(field.text))
            field:set(id ~= "" and (base .. "." .. id) or base)
            field.pos = #base
        end,
        buttons = { "Utwórz", "Anuluj" },
        submit = function(i, text)
            if i ~= 1 then return nil end
            local name = trim(text)
            local e = badName(name)
            if e then return e end
            local path = fs.combine(target, name)
            if fs.exists(path) then return "Element " .. name .. " już istnieje." end
            local h, herr = fs.open(path, "w")
            if not h then return short(herr or "Nie można utworzyć pliku.") end
            h.close()
            gui.notify("Utworzono plik " .. name, "ok")
        end,
    }
end

-- ---------------------------------------------------------------------
-- Nowy folder, zmiana nazwy, usuniecie
-- ---------------------------------------------------------------------
local function newDir()
    A:page {
        icon = "newdir", title = "Nowy folder",
        text = "W folderze " .. place(target),
        input = { text = "nowy folder" },
        buttons = { "Utwórz", "Anuluj" },
        submit = function(i, text)
            if i ~= 1 then return nil end
            local name = trim(text)
            local e = badName(name)
            if e then return e end
            local path = fs.combine(target, name)
            if fs.exists(path) then return "Element " .. name .. " już istnieje." end
            local ok, err = pcall(fs.makeDir, path)
            if not ok then return short(err) end
            gui.notify("Utworzono folder " .. name, "ok")
        end,
    }
end

local function rename()
    local old = fs.getName(target)
    A:page {
        icon = "pencil", title = "Zmień nazwę",
        text = (fs.isDir(target) and "Folder" or "Plik") .. " w folderze " .. place(fs.getDir(target)),
        input = { text = old, pos = fs.isDir(target) and #old or beforeExt(old) },
        buttons = { "Zmień", "Anuluj" },
        submit = function(i, text)
            if i ~= 1 then return nil end
            local name = trim(text)
            if name == old then return nil end
            local e = badName(name)
            if e then return e end
            local dest = fs.combine(fs.getDir(target), name)
            -- sama zmiana wielkosci liter ("a.txt" -> "A.txt") to ten sam plik
            if fs.exists(dest) and name:lower() ~= old:lower() then return "Element " .. name .. " już istnieje." end
            local ok, err = pcall(fs.move, target, dest)
            if not ok then return short(err) end
        end,
    }
end

local function delete()
    local name = fs.getName(target)
    local dir = fs.isDir(target)
    A:page {
        icon = "trash", tone = "danger",
        title = "Usunąć " .. name .. "?",
        text = (dir and "Folder zostanie usunięty razem z zawartością. " or "")
            .. "Tej operacji nie można cofnąć.",
        buttons = { "Usuń", "Anuluj" }, danger = true,
        submit = function(i)
            if i ~= 1 then return nil end
            local ok, err = pcall(fs.delete, target)
            if not ok then return short(err) end
        end,
    }
end

local function emptyTrash()
    local trash = dofile(fs.combine(iskra.root, "lib/trash.lua"))
    local home = gui.home()
    local n = trash.count(home)
    A:page {
        icon = "trash", tone = "danger",
        title = "Opróżnić kosz?",
        text = n == 0 and "Kosz jest pusty." or ("Wszystkie elementy w koszu (" .. n .. ") zostaną usunięte na zawsze."
            .. " Tej operacji nie można cofnąć."),
        buttons = n == 0 and { "OK" } or { "Opróżnij", "Anuluj" }, danger = n > 0,
        submit = function(i)
            if i ~= 1 or n == 0 then return nil end
            trash.empty(home)
            gui.notify("Kosz jest pusty", "ok")
        end,
    }
end

if action == "newfile" then
    newFile()
elseif action == "newdir" then
    newDir()
elseif action == "rename" then
    rename()
elseif action == "delete" then
    delete()
elseif action == "emptytrash" then
    emptyTrash()
else
    A:page { icon = "xmark", tone = "danger", title = "Operacje na plikach", text = "Nieznana akcja: " .. tostring(action) }
end
