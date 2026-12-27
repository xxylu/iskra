--[[
  Iskra OS - kosz (kazdy uzytkownik ma wlasny: ~/.kosz)

  Usuniety plik albo folder jest przenoszony do ~/.kosz pod niepowtarzalna
  nazwa; spis (~/.kosz/.spis, textutils.serialize) pamieta, skad pochodzi
  i kiedy go usunieto - mozna go przywrocic albo usunac na zawsze.

      local trash = dofile(fs.combine(iskra.root, "lib/trash.lua"))
      trash.put(home, "/home/ala/Pulpit/notatki.txt")  -> nazwa w koszu
      trash.list(home)      -> { { id, name, path, time, isDir, size }, ... }
      trash.restore(home, id) / trash.remove(home, id) / trash.empty(home)

  Pliki z dyskow zewnetrznych i z ROM nie trafiaja do kosza (trash.put
  zwraca nil, "external") - program pyta wtedy o usuniecie na zawsze.
  Funkcje dzialaja z prawami biezacego uzytkownika (fs ze straznikiem).
]]

local trash = {}

trash.DIR = ".kosz"
local INDEX = ".spis"

local function norm(path) return "/" .. fs.combine(path or "", "") end

function trash.dir(home) return norm(fs.combine(home, trash.DIR)) end

-- Czy sciezka to kosz (albo cos w nim) uzytkownika z katalogiem home?
function trash.inside(home, path)
    local d, p = trash.dir(home), norm(path)
    return p == d or p:sub(1, #d + 1) == d .. "/"
end

local function loadIndex(dir)
    local path = fs.combine(dir, INDEX)
    if not fs.exists(path) then return {} end
    local h = fs.open(path, "r")
    if not h then return {} end
    local t = textutils.unserialize(h.readAll() or "")
    h.close()
    return type(t) == "table" and t or {}
end

local function saveIndex(dir, idx)
    local h, err = fs.open(fs.combine(dir, INDEX), "w")
    if not h then return nil, err end
    h.write(textutils.serialize(idx))
    h.close()
    return true
end

-- Wolna nazwa w folderze dir: "a.txt", "a (2).txt", "a (3).txt"...
local function freeName(dir, name)
    if not fs.exists(fs.combine(dir, name)) then return name end
    local base, ext = name:match("^(.+)(%.[^.]+)$")
    if not base then base, ext = name, "" end
    local n = 2
    while fs.exists(fs.combine(dir, base .. " (" .. n .. ")" .. ext)) do n = n + 1 end
    return base .. " (" .. n .. ")" .. ext
end
trash.freeName = freeName

local function short(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

-- Czy path lezy na innym dysku niz katalog domowy (dysk zewnetrzny, ROM)?
function trash.external(home, path)
    local drive, hd = fs.getDrive(norm(path)), fs.getDrive(norm(home))
    return drive == "rom" or (drive ~= nil and hd ~= nil and drive ~= hd)
end

--[[ Przenosi path do kosza. Zwraca nazwe w koszu albo nil i blad
     ("external" - dysk zewnetrzny / ROM, wtedy tylko usuniecie na zawsze). ]]
function trash.put(home, path)
    path = norm(path)
    if path == "/" or not fs.exists(path) then return nil, "Nie ma " .. path end
    if trash.inside(home, path) then return nil, "Ten element już jest w koszu" end
    if trash.external(home, path) then return nil, "external" end
    local dir = trash.dir(home)
    if not fs.isDir(dir) then
        local ok, err = pcall(fs.makeDir, dir)
        if not ok then return nil, short(err) end
    end
    local id = freeName(dir, fs.getName(path))
    if id == INDEX then id = freeName(dir, id .. "_") end
    local ok, err = pcall(fs.move, path, fs.combine(dir, id))
    if not ok then return nil, short(err) end
    local idx = loadIndex(dir)
    idx[id] = { path = path, time = os.epoch and os.epoch("utc") or 0 }
    saveIndex(dir, idx)
    return id
end

-- Liczba elementow w koszu (szybko - bez czytania spisu).
function trash.count(home)
    local dir = trash.dir(home)
    if not fs.isDir(dir) then return 0 end
    local n = 0
    for _, name in ipairs(fs.list(dir)) do
        if name ~= INDEX then n = n + 1 end
    end
    return n
end

local function sizeOf(path)
    if not fs.isDir(path) then return fs.getSize(path) end
    local total = 0
    for _, name in ipairs(fs.list(path)) do total = total + sizeOf(fs.combine(path, name)) end
    return total
end

--[[ Zawartosc kosza, od ostatnio usunietych: id (nazwa w koszu), name
     (oryginalna nazwa), path (skad usunieto; nil - nieznane), time (ms),
     isDir, size (bajty), stored (sciezka w koszu). ]]
function trash.list(home)
    local dir = trash.dir(home)
    if not fs.isDir(dir) then return {} end
    local idx, out = loadIndex(dir), {}
    for _, id in ipairs(fs.list(dir)) do
        if id ~= INDEX then
            local stored = fs.combine(dir, id)
            local info = idx[id] or {}
            local isDir = fs.isDir(stored)
            local ok, size = pcall(sizeOf, stored)
            out[#out + 1] = {
                id = id, name = info.path and fs.getName(info.path) or id, path = info.path,
                time = info.time or 0, isDir = isDir, size = ok and size or 0, stored = norm(stored),
            }
        end
    end
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

--[[ Przywraca element na dawne miejsce (gdy tam cos juz jest - z dopiskiem
     " (2)"; brakujace foldery sa tworzone). Zwraca nowa sciezke albo nil i blad. ]]
function trash.restore(home, id)
    local dir = trash.dir(home)
    local stored = fs.combine(dir, id)
    if not fs.exists(stored) or id == INDEX then return nil, "Nie ma tego elementu w koszu" end
    local idx = loadIndex(dir)
    local orig = idx[id] and idx[id].path or norm(fs.combine(home, id))
    local parent = fs.getDir(orig)
    if parent ~= "" and not fs.isDir(parent) then
        local ok, err = pcall(fs.makeDir, parent)
        if not ok then return nil, short(err) end
    end
    local name = freeName(parent, fs.getName(orig))
    local dest = norm(fs.combine(parent, name))
    local ok, err = pcall(fs.move, stored, dest)
    if not ok then return nil, short(err) end
    idx[id] = nil
    saveIndex(dir, idx)
    return dest
end

-- Usuwa element z kosza na zawsze.
function trash.remove(home, id)
    local dir = trash.dir(home)
    if id == INDEX then return nil, "Nie ma tego elementu w koszu" end
    local ok, err = pcall(fs.delete, fs.combine(dir, id))
    if not ok then return nil, short(err) end
    local idx = loadIndex(dir)
    idx[id] = nil
    saveIndex(dir, idx)
    return true
end

-- Oproznia kosz; zwraca liczbe usunietych elementow.
function trash.empty(home)
    local dir = trash.dir(home)
    if not fs.isDir(dir) then return 0 end
    local n = 0
    for _, id in ipairs(fs.list(dir)) do
        if id ~= INDEX and pcall(fs.delete, fs.combine(dir, id)) then n = n + 1 end
    end
    saveIndex(dir, {})
    return n
end

return trash
