--[[
  Iskra OS - menedzer aplikacji (Ustawienia > Aplikacje)

  Aplikacje systemu sa w /iskra/apps/<id>, aplikacje uzytkownika
  w ~/.iskra/apps/<id>. Katalog aplikacji z repozytorium: lib/catalog.lua.

      local appman = dofile(fs.combine(iskra.root, "lib/appman.lua"))
      appman.list(home)  -> { { id, name, desc, system, installed, external,
                              user, dir, color }, ... }
      appman.uninstall(id, home)             -- /iskra/apps: jako root
      local t = appman.update.task(appman.download, id)   -- w tle
      appman.install(t.result)               -- zapis plikow (jako root)

  Odinstalowane aplikacje z repozytorium sa zapisane w iskra/etc/apps
  (uaktualnienia systemu ich nie przywracaja; ponowna instalacja zdejmuje
  wpis). Aplikacji systemowych (system = true w katalogu) nie mozna
  odinstalowac, a aplikacji zewnetrznych (spoza katalogu) - zainstalowac
  ponownie.
]]

local ROOT = (iskra and iskra.root) or "/iskra"
local update = dofile(fs.combine(ROOT, "lib/update.lua"))
local registry = dofile(fs.combine(ROOT, "lib/apps.lua"))

local appman = { update = update, registry = registry }

local SYS_DIR = "/" .. fs.combine(ROOT, "apps")
local BASE = fs.getDir(ROOT)                      -- katalog, w ktorym jest iskra/
local STATE = "/" .. fs.combine(BASE, update.APPS_STATE)

-- ---------------------------------------------------------------------
-- Katalog
-- ---------------------------------------------------------------------
local catalog, byId = nil, nil
function appman.catalog()
    if not catalog then
        local ok, list = pcall(dofile, fs.combine(ROOT, "lib/catalog.lua"))
        catalog = (ok and type(list) == "table") and list or {}
        byId = {}
        for i, e in ipairs(catalog) do
            e.order = i
            byId[e.id] = e
        end
    end
    return catalog, byId
end

function appman.isSystem(id)
    local _, by = appman.catalog()
    return by[id] ~= nil and by[id].system == true
end

-- ---------------------------------------------------------------------
-- Stan: odinstalowane aplikacje
-- ---------------------------------------------------------------------
local function loadState()
    if not fs.exists(STATE) then return { removed = {} } end
    local h = fs.open(STATE, "r")
    if not h then return { removed = {} } end
    local t = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(t) ~= "table" then t = {} end
    if type(t.removed) ~= "table" then t.removed = {} end
    return t
end

local function saveState(t)
    local dir = fs.getDir(STATE)
    if not fs.isDir(dir) then fs.makeDir(dir) end
    local h, err = fs.open(STATE, "w")
    if not h then error(err or ("Nie można zapisać " .. STATE), 0) end
    h.write(textutils.serialize(t))
    h.close()
end

function appman.removed() return loadState().removed end

-- ---------------------------------------------------------------------
-- Lista
-- ---------------------------------------------------------------------
local function scan(base, user, out, seen)
    if not fs.isDir(base) then return end
    for _, name in ipairs(fs.list(base)) do
        local dir = fs.combine(base, name)
        if not seen[name] and fs.isDir(dir) and fs.exists(fs.combine(dir, "app.lua")) then
            local m = registry.loadApp(dir)
            seen[name] = true
            out[#out + 1] = {
                id = name, name = m and m.name or name, color = m and m.color, dir = "/" .. dir,
                installed = true, user = user, order = m and m.order or 50,
            }
        end
    end
end

--[[ Wszystkie aplikacje: z katalogu (zainstalowane albo nie) i zewnetrzne
     (zainstalowane, spoza katalogu; user - w ~/.iskra/apps). Kolejnosc:
     systemowe, z repozytorium, zewnetrzne. ]]
function appman.list(home)
    local cat, by = appman.catalog()
    local found, seen = {}, {}
    scan(SYS_DIR, false, found, seen)
    if home then scan(fs.combine(home, ".iskra/apps"), true, found, seen) end
    local inst = {}
    for _, a in ipairs(found) do inst[a.id] = a end
    local out = {}
    for _, e in ipairs(cat) do
        local a = inst[e.id]
        out[#out + 1] = {
            id = e.id, name = e.name or (a and a.name) or e.id, desc = e.desc, system = e.system == true,
            installed = a ~= nil, user = a and a.user or false, dir = a and a.dir, color = a and a.color,
            group = e.system and 1 or 2, order = e.order,
        }
    end
    for _, a in ipairs(found) do
        if not by[a.id] then
            a.external, a.group = true, 3
            a.desc = a.user and "Aplikacja zewnętrzna (Twoja)" or "Aplikacja zewnętrzna"
            out[#out + 1] = a
        end
    end
    table.sort(out, function(a, b)
        if a.group ~= b.group then return a.group < b.group end
        if a.group < 3 then return a.order < b.order end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

function appman.find(id, home)
    for _, a in ipairs(appman.list(home)) do
        if a.id == id then return a end
    end
end

-- Czy usuniecie wymaga uprawnien roota (aplikacja w /iskra/apps)?
function appman.needsRoot(a) return a and a.installed and not a.user end

-- ---------------------------------------------------------------------
-- Odinstalowanie i instalacja
-- ---------------------------------------------------------------------
--[[ Usuwa aplikacje. Aplikacji systemowych nie mozna. Aplikacja z /iskra/apps
     wymaga uprawnien roota (wolaj przez kernel.sudo). Zwraca true albo nil i blad. ]]
function appman.uninstall(id, home)
    local a = appman.find(id, home)
    if not a or not a.installed then return nil, "Ta aplikacja nie jest zainstalowana" end
    if a.system then return nil, "Aplikacji systemowej nie można odinstalować" end
    local ok, err = pcall(fs.delete, a.dir)
    if not ok then return nil, (tostring(err):gsub("^.-:%d+: ", "")) end
    if not a.external then
        local st = loadState()
        st.removed[id] = { name = a.name }
        local sok, serr = pcall(saveState, st)
        if not sok then return nil, tostring(serr) end
    end
    return true
end

--[[ Zadanie (appman.update.task): pobiera pliki aplikacji id z repozytorium.
     Wynik - paczka { id, files } dla appman.install. ]]
function appman.download(t, id)
    local _, by = appman.catalog()
    if not by[id] then error("Aplikacji " .. tostring(id) .. " nie ma w repozytorium", 0) end
    local repo, branch = update.source()
    t.status = "Łączenie z repozytorium..."
    local ref = update.ref(t, repo, branch)
    local prefix = "iskra/apps/" .. id .. "/"
    local paths = {}
    for _, p in ipairs(update.tree(t, repo, ref)) do
        if p:sub(1, #prefix) == prefix and update.wanted(p) then paths[#paths + 1] = p end
    end
    if #paths == 0 then error("Aplikacji " .. id .. " nie ma w repozytorium " .. repo, 0) end
    local files = update.fetchFiles(t, repo, ref, paths)
    return { id = id, files = files }
end

-- Zapisuje pobrana aplikacje (jako root). Zwraca liczbe plikow albo nil i blad.
function appman.install(pkg)
    local dir = "/" .. fs.combine(SYS_DIR, pkg.id)
    -- czysta instalacja: bez plikow po starej wersji
    if fs.exists(dir) then
        local ok, err = pcall(fs.delete, dir)
        if not ok then return nil, tostring(err) end
    end
    local n, err = update.install(pkg, BASE)
    if not n then return nil, err end
    local st = loadState()
    if st.removed[pkg.id] then
        st.removed[pkg.id] = nil
        pcall(saveState, st)
    end
    return n
end

return appman
