--[[
  Iskra OS - Pliki: wspolna logika menedzera plikow

  Uzywaja jej obie wersje aplikacji Pliki: pikselowa (apps/files/main.lua)
  i tekstowa (apps/files/tui.lua). Tu jest tylko logika - zawartosc
  katalogu i akcje na plikach (otworz, uruchom, edytuj, nowy plik / folder,
  zmien nazwe, kopiuj, do kosza / usun, przywroc z kosza, tapeta, pliki
  przeciagniete na ekran). Okna dialogowe, rysowanie i zdarzenia daje
  wersja aplikacji przez obiekt host.

  Kosz (lib/trash.lua): katalog fileacts.trashDir(); jego zawartosc
  fileacts.list podaje z oryginalnymi nazwami (pole trash - wpis kosza,
  from - folder, z ktorego usunieto element).

  Wczytywac w srodowisku aplikacji (widzi gui, kernel, iskra):
      local ENV = _ENV or getfenv(1)
      local fileacts = assert(loadfile(fs.combine(iskra.root, "lib/fileacts.lua"), nil, ENV))()

  fileacts.list(dir, showHidden) -> elementy, katalog (gdy dir nie da sie
      odczytac - najblizszy katalog wyzej). Element: { name, path, dir,
      size, ro, rom, drive }; foldery najpierw, potem alfabetycznie.

  local act = fileacts.new(host)  - act.newFile(), act.rename(e), ...
  host:
      prompt(title, text, default)           -> tekst albo nil
      alert(title, text)
      confirm(title, text, yes, no, danger)  -> true / false
      say(text, level)                       - krotki komunikat ("ok", "error")
      asRoot(title, reason, fn, ...)         -> true, gdy fn wykonano jako root
                                                (bledy pokazuje sam)
      cwd()                                  -> biezacy katalog (bez "/")
      reload(selectName)                     - wczytuje liste od nowa
      cd(path, selectName)                   - przechodzi do katalogu

  Napisy sa po polsku w UTF-8; okna dialogowe z lib/ui.lua i powiadomienia
  same zamieniaja je na ASCII.
]]

local ROOT = (iskra and iskra.root) or "/iskra"
local util = dofile(fs.combine(ROOT, "lib/util.lua"))
local trash = dofile(fs.combine(ROOT, "lib/trash.lua"))

local fileacts = { util = util, trash = trash }

local function home() return gui.home() end

-- Kosz biezacego uzytkownika (sciezka bez "/" na poczatku, jak cwd).
function fileacts.trashDir() return fs.combine(trash.dir(home()), "") end
function fileacts.inTrash(dir) return fs.combine(dir or "", "") == fileacts.trashDir() end

-- Elementy w koszu (od ostatnio usunietych).
local function trashEntries()
    local out = {}
    for _, it in ipairs(trash.list(home())) do
        out[#out + 1] = {
            name = it.name, path = fs.combine(it.stored, ""), dir = it.isDir, size = it.isDir and 0 or it.size,
            ro = false, trash = it, from = it.path and fs.getDir(it.path) or nil,
        }
    end
    return out
end

-- ---------------------------------------------------------------------
-- Elementy
-- ---------------------------------------------------------------------
-- Rozszerzenie malymi literami ("" - brak).
function fileacts.ext(name) return (select(2, util.splitExt(tostring(name)))) end

local WALLPAPER = { nfp = true, nft = true, bimg = true, iwp = true }

-- Program do uruchomienia: plik bez rozszerzenia albo .lua.
function fileacts.runnable(e)
    if not e or e.dir then return false end
    local x = fileacts.ext(e.name)
    return x == "" or x == "lua"
end

-- Obrazek, ktory moze byc tapeta.
function fileacts.wallpaper(e)
    return (e and not e.dir and WALLPAPER[fileacts.ext(e.name)]) == true
end

-- Elementy, ktorych nie mozna usunac ani zmienic im nazwy ("..", ROM, dyski).
function fileacts.fixed(e)
    return (not e or e.up or e.rom or e.drive) and true or false
end

function fileacts.hasApp(id)
    for _, a in ipairs(gui.apps()) do
        if a.id == id then return true end
    end
    return false
end

local function byName(a, b)
    if a.dir ~= b.dir then return a.dir end
    return a.name:lower() < b.name:lower()
end

function fileacts.list(dir, showHidden)
    -- zajetosc dysku na pasku stanu - swieza po kopiowaniu, usuwaniu itp.
    if kernel and kernel.disk then kernel.disk(true) end
    dir = fs.combine(dir or "", "")
    if dir == fileacts.trashDir() then return trashEntries(), dir end
    local ok, names = pcall(fs.list, dir)
    while not ok and dir ~= "" do
        dir = fs.getDir(dir)
        if dir == ".." then dir = "" end
        ok, names = pcall(fs.list, dir)
    end
    if not ok then names = {} end
    local entries = {}
    for _, name in ipairs(names) do
        if showHidden or name:sub(1, 1) ~= "." then
            local path = fs.combine(dir, name)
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
    table.sort(entries, byName)
    return entries, dir
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
function fileacts.new(host)
    local act = {}

    -- Wykonuje operacje; przy braku uprawnien proponuje powtorzenie jako root.
    function act.try(title, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then return true end
        err = util.errmsg(err)
        if err:find("Access denied", 1, true) or err:find("Brak uprawnien", 1, true) then
            if host.confirm(title, "Brak uprawnień: " .. err .. ". Spróbować jako root?", "Jako root", "Anuluj") then
                return host.asRoot(title, "Ta operacja wymaga hasła roota.", fn, ...) and true or false
            end
            return false
        end
        host.alert(title, err)
        return false
    end
    local try = act.try

    -- Czy w katalogu mozna zapisywac (jesli nie - mowi o tym).
    function act.writable(dir)
        if fs.isReadOnly(dir) then
            host.alert("Pliki", "Nie masz prawa zapisu w /" .. dir .. ".")
            return false
        end
        return true
    end

    -- Nazwa wpisana w oknie albo nil (anulowano / bledna - wtedy z komunikatem).
    local function askName(title, text, default)
        local name = host.prompt(title, text, default)
        if not name or name == "" then return nil end
        local bad = util.badName(name)
        if bad then
            host.alert(title, bad)
            return nil
        end
        return name
    end

    function act.run(e) gui.run(util.quote("/" .. e.path), true) end

    function act.edit(e)
        local path = "/" .. e.path
        if fileacts.hasApp("code") then
            gui.open("code", path)
        elseif fileacts.hasApp("editor") then
            gui.open("editor", path)
        else
            gui.run("edit " .. util.quote(path))
        end
    end

    -- Folder - wejdz (".." - wyzej); plik - aplikacja skojarzona z rozszerzeniem.
    function act.open(e)
        if not e then return end
        if e.dir then
            return host.cd(e.path, e.up and fs.getName(host.cwd()) or nil)
        end
        gui.openFile("/" .. e.path)
    end

    function act.openWith(e) gui.openWith("/" .. e.path) end

    function act.setWallpaper(e)
        local ok, err = gui.setWallpaperImage("/" .. e.path)
        if ok then host.say("Tapeta: " .. e.name, "ok") else host.alert("Tapeta", tostring(err)) end
    end

    function act.newFile()
        local cwd = host.cwd()
        if not act.writable(cwd) then return end
        local name = askName("Nowy plik", "Nazwa pliku (z rozszerzeniem):", "nowy.txt")
        if not name then return end
        local path = fs.combine(cwd, name)
        if fs.exists(path) then return host.alert("Nowy plik", "Taki plik już istnieje.") end
        if try("Nowy plik", function()
            local h, err = fs.open(path, "w")
            if not h then error(err or "Nie można utworzyć pliku", 0) end
            h.close()
        end) then
            host.reload(fs.getName(path))
            act.edit({ path = path })
        end
    end

    function act.newFolder()
        local cwd = host.cwd()
        if not act.writable(cwd) then return end
        local name = askName("Nowy folder", "Nazwa folderu:", "nowy folder")
        if not name then return end
        local path = fs.combine(cwd, name)
        if fs.exists(path) then return host.alert("Nowy folder", "Taki element już istnieje.") end
        if try("Nowy folder", fs.makeDir, path) then host.reload(fs.getName(path)) end
    end

    function act.rename(e)
        if fileacts.fixed(e) or e.trash then return end
        local name = host.prompt("Zmień nazwę", "Nowa nazwa dla " .. e.name .. ":", e.name)
        if not name or name == "" or name == e.name then return end
        local bad = util.badName(name)
        if bad then return host.alert("Zmień nazwę", bad) end
        local dest = fs.combine(fs.getDir(e.path), name)
        if fs.exists(dest) then return host.alert("Zmień nazwę", "Element o nazwie " .. name .. " już istnieje.") end
        if try("Zmień nazwę", fs.move, e.path, dest) then host.reload(fs.getName(dest)) end
    end

    -- Nazwa kopii albo sciezka (bezwzgledna lub wzgledem biezacego folderu).
    function act.copy(e)
        if not e or e.up or e.trash then return end
        local name = host.prompt("Kopiuj", "Nazwa kopii (albo ścieżka):", util.copyName(e.name))
        if not name or name == "" then return end
        local dest = util.resolve(host.cwd(), name)
        if fs.exists(dest) then return host.alert("Kopiuj", "/" .. dest .. " już istnieje.") end
        if try("Kopiuj", fs.copy, e.path, dest) then host.reload(fs.getName(dest)) end
    end

    --[[ Do kosza; forever (albo element juz w koszu, albo z innego dysku)
         - usuniecie na zawsze, z potwierdzeniem. ]]
    function act.delete(e, forever)
        if not e or e.up then return end
        if e.rom or e.drive then return host.alert("Usuń", "Tego elementu nie można usunąć.") end
        local path = "/" .. e.path
        local inside = trash.inside(home(), path)
        local external = trash.external(home(), path)
        if not forever and not inside and not external then
            if try("Przenieś do kosza", function()
                local id, err = trash.put(home(), path)
                if not id then error(err, 0) end
            end) then
                host.reload()
                host.say("Przeniesiono do kosza: " .. e.name, "ok")
            end
            return
        end
        local what = e.dir and ("folder " .. e.name .. " z całą zawartością") or ("plik " .. e.name)
        local note = (external and not inside) and " Elementy z innych dysków nie trafiają do kosza." or ""
        if host.confirm("Usuń na zawsze", "Na pewno usunąć " .. what .. "? Tej operacji nie można cofnąć." .. note,
            "Usuń", "Anuluj", true) then
            local ok
            if e.trash then
                ok = try("Usuń", function()
                    local done, err = trash.remove(home(), e.trash.id)
                    if not done then error(err, 0) end
                end)
            else
                ok = try("Usuń", fs.delete, e.path)
            end
            if ok then
                host.reload()
                host.say("Usunięto " .. e.name, "ok")
            end
        end
    end

    -- Element z kosza na dawne miejsce.
    function act.restore(e)
        if not (e and e.trash) then return end
        local dest
        if try("Przywróć", function()
            local d, err = trash.restore(home(), e.trash.id)
            if not d then error(err, 0) end
            dest = d
        end) then
            host.reload()
            host.say("Przywrócono do " .. (fs.getDir(dest) == "" and "/" or ("/" .. fs.getDir(dest))), "ok")
        end
    end

    function act.emptyTrash()
        local n = trash.count(home())
        if n == 0 then return host.say("Kosz jest pusty", "ok") end
        if host.confirm("Opróżnij kosz", "Wszystkie elementy w koszu (" .. n .. ") zostaną usunięte na zawsze."
            .. " Tej operacji nie można cofnąć.", "Opróżnij", "Anuluj", true) then
            trash.empty(home())
            host.reload()
            host.say("Kosz jest pusty", "ok")
        end
    end

    -- Pliki przeciagniete na ekran komputera (zdarzenie file_transfer).
    function act.import(transfer)
        local cwd = host.cwd()
        if not act.writable(cwd) then return end
        local saved = 0
        for _, file in ipairs(transfer.getFiles()) do
            local name = file.getName()
            local path = fs.combine(cwd, name)
            if not fs.exists(path) or host.confirm("Plik istnieje", "Nadpisać " .. name .. "?", "Nadpisz", "Pomiń") then
                if try("Import", function()
                    local h = assert(fs.open(path, "wb"))
                    h.write(file.readAll() or "")
                    h.close()
                end) then saved = saved + 1 end
            end
        end
        host.reload()
        host.say("Zapisano " .. util.plural(saved, "plik", "pliki", "plików") .. " w /" .. cwd, "ok")
    end

    return act
end

return fileacts
