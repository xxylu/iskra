--[[
  Iskra OS - uaktualnienia systemu z repozytorium na GitHubie

  Plik .version (w katalogu glownym komputera i w repozytorium):

      1.2.10 Nazwa wydania          <- numer wersji, nazwa opcjonalna
                                    
      Pierwszy punkt listy zmian.   <- punkty listy oddziela pusta linia
      Moze miec kilka linii.
                                    
      Drugi punkt.

  Siec dziala bez blokowania programu: update.task(fn) uruchamia fn
  w korutynie, ktora czeka na zdarzenia http_success / http_failure;
  program przekazuje jej kazde zdarzenie przez task:event(ev) (albo
  update.wait(task) w programach tekstowych).

      local t = update.task(update.check)      -- t.result: { remote, current, newer }
      local t = update.task(update.download, t.result)  -- t.result: paczka plikow
      update.install(paczka)                   -- zapis plikow (jako root)

  Instalacja pomija dane uzytkownikow (home/, root/, iskra/etc/ - konta,
  ustawienia ekranu), pliki tymczasowe, instalator i aplikacje
  odinstalowane w Ustawieniach (lib/appman.lua - iskra/etc/apps).

  Dla instalatora i menedzera aplikacji: update.ref(t) - commit galezi,
  update.tree(t, repo, ref) - sciezki plikow, update.fetchFiles(t, repo,
  ref, paths) - zawartosc plikow (t.count / t.total - postep).
]]

local update = {}

update.REPO = "xxylu/iskra"
update.BRANCH = "main"
update.FILE = ".version"
-- tych sciezek instalacja nie nadpisuje (dane uzytkownikow i komputera)
update.KEEP = { "home/", "root/", "tmp/", "iskra/etc/", ".settings", ".git/", ".github/",
    "install.lua", "installer/", ".gitignore", "README.md", "startup/" }   -- startup: autostart ustawia uzytkownik
-- odinstalowane aplikacje (zapisuje lib/appman.lua): { removed = { id = { name } } }
update.APPS_STATE = "iskra/etc/apps"

local API = "https://api.github.com/repos/"
local RAW = "https://raw.githubusercontent.com/"
local PARALLEL = 6     -- ile plikow pobierac naraz
local TIMEOUT = 20     -- s na jedno zapytanie

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Repozytorium i galaz (mozna zmienic: set iskra.update.repo uzytkownik/repo).
function update.source()
    local repo, branch = update.REPO, update.BRANCH
    if settings then
        repo = settings.get("iskra.update.repo") or repo
        branch = settings.get("iskra.update.branch") or branch
    end
    return repo, branch
end

-- ---------------------------------------------------------------------
-- Plik .version
-- ---------------------------------------------------------------------
--[[ Zwraca { version = "1.2.10", name = "Nazwa" | nil, notes = { punkt, ... } }
     albo nil i opis bledu. Punkty moga miec kilka linii ("\n"). ]]
function update.parse(text)
    if type(text) ~= "string" then return nil, "Pusty plik wersji" end
    text = text:gsub("^\239\187\191", ""):gsub("\r\n?", "\n")
    local lines = {}
    for l in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    local i = 1
    while lines[i] and trim(lines[i]) == "" do i = i + 1 end
    local head = lines[i] and trim(lines[i]) or ""
    head = head:gsub("^%[(.-)%]$", "%1")
    local ver, name = head:match("^[vV]?(%d+[%d%.]*)(.*)$")
    if not ver then return nil, "Niepoprawny numer wersji: " .. head end
    ver = ver:gsub("%.+$", "")
    name = trim(name):gsub("^%((.-)%)$", "%1"):gsub("^[%-:]%s*", ""):gsub("^\226\128[\147\148]%s*", "")
    name = trim((name:gsub("^[\"'](.*)[\"']$", "%1")))
    local notes, cur = {}, nil
    for j = i + 1, #lines do
        local l = lines[j]:gsub("%s+$", "")
        if trim(l) == "" then
            cur = nil
        else
            if not cur then
                l = trim(l):gsub("^[%-%*]%s+", ""):gsub("^\226\128\162%s*", "")
                cur = #notes + 1
                notes[cur] = l
            else
                notes[cur] = notes[cur] .. "\n" .. trim(l)
            end
        end
    end
    return { version = ver, name = name ~= "" and name or nil, notes = notes }
end

-- "1.2.10 Nazwa" / "1.2.10"
function update.label(info)
    if not info then return "?" end
    return info.version .. (info.name and (" " .. info.name) or "")
end

-- Porownuje numery wersji: -1 (a starsza), 0, 1 (a nowsza).
function update.compare(a, b)
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

-- Zainstalowana wersja (plik /.version); bez pliku - fallback.
function update.current(dir, fallback)
    local path = "/" .. fs.combine(dir or "", update.FILE)
    if fs.exists(path) then
        local h = fs.open(path, "rb")
        if h then
            local text = h.readAll()
            h.close()
            local info = update.parse(text)
            if info then return info end
        end
    end
    return { version = fallback or (_G.iskra and _G.iskra.version) or "0", notes = {} }
end

-- ---------------------------------------------------------------------
-- Zadania w tle (korutyny czekajace na zdarzenia HTTP)
-- ---------------------------------------------------------------------
local Task = {}
Task.__index = Task

local WAKE = { http_success = true, http_failure = true }

local function cleanError(e)
    return (tostring(e):gsub("^.-:%d+: ", ""))
end

--[[ Uruchamia fn(task, ...) w korutynie. Pola: done, ok, result, err,
     status (tekst), count / total (postep). ]]
function update.task(fn, ...)
    local t = setmetatable({ done = false, status = "", count = 0, total = 0 }, Task)
    local args = table.pack(...)
    t.co = coroutine.create(function() return fn(t, table.unpack(args, 1, args.n)) end)
    t:resume()
    return t
end

function Task:resume(...)
    if self.done then return end
    local res = table.pack(coroutine.resume(self.co, ...))
    if coroutine.status(self.co) == "dead" then
        self.done = true
        if res[1] then
            self.ok, self.result = true, res[2]
        else
            self.ok, self.err = false, cleanError(res[2])
        end
    end
end

-- Przekazuje zdarzenie; true, gdy zadanie moglo sie zmienic (przerysuj).
function Task:event(ev)
    if self.done or not WAKE[ev[1]] then return false end
    self:resume(table.unpack(ev, 1, ev.n))
    return true
end

function Task:cancel()
    if self.done then return end
    self.done, self.ok, self.err, self.cancelled = true, false, "Anulowano", true
end

-- Dla programow tekstowych: czeka na koniec zadania; onStep() po kazdej zmianie.
function update.wait(t, onStep)
    while not t.done do
        local ev = table.pack(os.pullEvent())
        if t:event(ev) and onStep then onStep(t) end
    end
    return t.ok, t.ok and t.result or t.err
end

-- ---------------------------------------------------------------------
-- HTTP
-- ---------------------------------------------------------------------
local HEADERS = { ["User-Agent"] = "Iskra-OS-Updater" }

local function netError(err, code)
    if code == 404 then return "Nie znaleziono (404)" end
    if code == 403 or code == 429 then return "Serwer odmówił (limit zapytań GitHuba, spróbuj później)" end
    if code then return "Błąd serwera (HTTP " .. code .. ")" end
    err = tostring(err or "")
    if err:find("[Dd]omain not permitted") or err:find("blocked") then
        return "Adres zablokowany w ustawieniach HTTP CraftOS-PC"
    end
    if err:find("[Tt]imed? ?out") then return "Przekroczono czas oczekiwania" end
    return err ~= "" and ("Brak połączenia: " .. err) or "Brak połączenia z internetem"
end
update.netError = netError

local function needHttp()
    if not http or not http.request then
        error("Internet (HTTP) jest wyłączony w ustawieniach komputera", 0)
    end
end

--[[ Pobiera kilka adresow naraz (maks. PARALLEL). urls - lista; zwraca
     tabele url -> { body } albo { err, code }. onDone(url, res) po kazdym. ]]
local function fetchAll(t, urls, headers, onDone)
    needHttp()
    local out, pending, nextI, active = {}, {}, 1, 0
    local h = {}
    for k, v in pairs(HEADERS) do h[k] = v end
    for k, v in pairs(headers or {}) do h[k] = v end
    local function start()
        while active < PARALLEL and nextI <= #urls do
            local url = urls[nextI]
            nextI = nextI + 1
            local ok, r1, r2 = pcall(http.request, { url = url, headers = h, binary = true, timeout = TIMEOUT })
            if ok and r1 ~= false then
                pending[url] = true
                active = active + 1
            else
                out[url] = { err = (ok and r2 or r1) or "Niepoprawny adres" }
                if onDone then onDone(url, out[url]) end
            end
        end
    end
    start()
    while active > 0 do
        local ev = table.pack(coroutine.yield())
        local url = ev[2]
        if (ev[1] == "http_success" or ev[1] == "http_failure") and pending[url] then
            pending[url] = nil
            active = active - 1
            local res
            if ev[1] == "http_success" then
                local r = ev[3]
                res = { body = r.readAll() or "", code = r.getResponseCode and r.getResponseCode() }
                r.close()
            else
                local code
                local r = ev[4]
                if r then
                    code = r.getResponseCode and r.getResponseCode()
                    r.close()
                end
                res = { err = ev[3], code = code }
            end
            out[url] = res
            if onDone then onDone(url, res) end
            start()
        end
    end
    return out
end

local function fetch(t, url, headers)
    local r = fetchAll(t, { url }, headers)[url]
    return r.body, r.err, r.code
end

-- ---------------------------------------------------------------------
-- Repozytorium: commit, lista plikow, pobieranie
-- ---------------------------------------------------------------------
--[[ Biezacy commit galezi (raw.githubusercontent trzyma pliki galezi
     w pamieci podrecznej kilka minut, a plik z konkretnego commitu - nie).
     Bez dostepu do API - nazwa galezi. ]]
function update.ref(t, repo, branch)
    if not repo then repo, branch = update.source() end
    local sha = fetch(t, API .. repo .. "/commits/" .. branch, { Accept = "application/vnd.github.sha" })
    -- SHA-1 (40 znakow) albo SHA-256 (64 znaki - repozytoria w formacie sha256)
    sha = sha and sha:match("^%s*(%x+)%s*$")
    if sha and (#sha == 40 or #sha == 64) then return sha end
    return branch
end

-- Adres pliku z repozytorium w danym commicie.
function update.rawUrl(repo, ref, path)
    return RAW .. repo .. "/" .. ref .. "/" .. path:gsub("[^%w%-%._~/]", function(c)
        return ("%%%02X"):format(c:byte())
    end)
end

-- Pobiera jeden plik z repozytorium: tresc albo nil, blad, kod HTTP.
function update.fetchFile(t, repo, ref, path)
    return fetch(t, update.rawUrl(repo, ref, path))
end

-- Zadanie: wszystkie pliki (sciezki) w commicie ref, posortowane, i ich
-- rozmiary (tabela sciezka -> bajty).
function update.tree(t, repo, ref)
    t.status = "Pobieranie listy plików..."
    local body, err, code = fetch(t, API .. repo .. "/git/trees/" .. ref .. "?recursive=1",
        { Accept = "application/vnd.github+json" })
    if not body then error("Lista plików: " .. netError(err, code), 0) end
    local tree = textutils.unserializeJSON(body)
    if type(tree) ~= "table" or type(tree.tree) ~= "table" then error("Niepoprawna odpowiedź GitHuba", 0) end
    if tree.truncated then error("Repozytorium ma za dużo plików", 0) end
    local paths, sizes = {}, {}
    for _, e in ipairs(tree.tree) do
        if e.type == "blob" and type(e.path) == "string" then
            paths[#paths + 1] = e.path
            sizes[e.path] = tonumber(e.size) or 0
        end
    end
    table.sort(paths)
    return paths, sizes
end

--[[ Zadanie: pobiera pliki (PARALLEL naraz). Zwraca { { path, data }, ... }
     w kolejnosci paths; przy bledzie - error. t.count / t.total - postep. ]]
function update.fetchFiles(t, repo, ref, paths)
    local urls, byUrl = {}, {}
    for _, p in ipairs(paths) do
        local url = update.rawUrl(repo, ref, p)
        urls[#urls + 1] = url
        byUrl[url] = p
    end
    t.total, t.count = #urls, 0
    t.status = "Pobieranie plików..."
    local failed = nil
    local res = fetchAll(t, urls, nil, function(url, r)
        t.count = t.count + 1
        if not r.body and not failed then failed = byUrl[url] .. ": " .. netError(r.err, r.code) end
    end)
    if failed then error(failed, 0) end
    local files = {}
    for _, url in ipairs(urls) do files[#files + 1] = { path = byUrl[url], data = res[url].body } end
    return files
end

-- ---------------------------------------------------------------------
-- Sprawdzanie i pobieranie
-- ---------------------------------------------------------------------
--[[ Zadanie: sprawdza wersje w repozytorium. Wynik: { remote, current,
     newer, repo, ref } (ref - commit, z ktorego pochodzi plik). ]]
function update.check(t)
    t.status = "Sprawdzanie..."
    local repo, branch = update.source()
    local ref = update.ref(t, repo, branch)
    local body, err, code = update.fetchFile(t, repo, ref, update.FILE)
    if not body then
        if code == 404 then error("W repozytorium " .. repo .. " nie ma pliku " .. update.FILE, 0) end
        error(netError(err, code), 0)
    end
    local remote, perr = update.parse(body)
    if not remote then error("Plik " .. update.FILE .. " w repozytorium: " .. perr, 0) end
    local current = update.current()
    return {
        remote = remote, current = current, repo = repo, ref = ref,
        newer = update.compare(remote.version, current.version) > 0,
    }
end

-- Aplikacje odinstalowane w Ustawieniach (id -> { name }); dir - katalog systemu.
function update.removedApps(dir)
    local path = "/" .. fs.combine(dir or "", update.APPS_STATE)
    if not fs.exists(path) then return {} end
    local h = fs.open(path, "r")
    if not h then return {} end
    local t = textutils.unserialize(h.readAll() or "")
    h.close()
    return type(t) == "table" and type(t.removed) == "table" and t.removed or {}
end

--[[ Czy plik z repozytorium nalezy do systemu (a nie do danych uzytkownikow,
     instalatora albo odinstalowanej aplikacji)? removed - z removedApps. ]]
function update.wanted(path, removed)
    for _, p in ipairs(update.KEEP) do
        if path == p or path:sub(1, #p) == p or (p:sub(-1) == "/" and path == p:sub(1, -2)) then return false end
    end
    local name = path:match("[^/]+$") or path
    if name == ".DS_Store" or path:find("^%.idea/") or path:find("/%.idea/") then return false end
    local app = path:match("^iskra/apps/([^/]+)/")
    if app and removed and removed[app] then return false end
    return true
end

--[[ Zadanie: pobiera pliki systemu z commitu info.ref. Wynik - paczka
     { info = remote, files = { { path, data }, ... } } (bez zapisu). ]]
function update.download(t, info)
    local paths = {}
    local removed = update.removedApps()
    for _, p in ipairs(update.tree(t, info.repo, info.ref)) do
        if update.wanted(p, removed) then paths[#paths + 1] = p end
    end
    local files = update.fetchFiles(t, info.repo, info.ref, paths)
    t.status = "Pobrano"
    return { info = info.remote, ref = info.ref, files = files }
end

--[[ Zapisuje pobrane pliki (wymaga uprawnien do katalogu systemu - wolaj
     jako root). Plik .version na koncu: jest znakiem udanej instalacji.
     onFile(i, n) - postep (opcjonalnie). Zwraca liczbe plikow albo nil i blad. ]]
function update.install(pkg, dir, onFile)
    local base = "/" .. (dir or "")
    local list, version = {}, nil
    for _, f in ipairs(pkg.files) do
        if f.path == update.FILE then version = f else list[#list + 1] = f end
    end
    list[#list + 1] = version
    for i, f in ipairs(list) do
        local path = fs.combine(base, f.path)
        local parent = fs.getDir(path)
        if parent ~= "" and not fs.isDir(parent) then fs.makeDir(parent) end
        local h, err = fs.open(path, "wb")
        if not h then return nil, "/" .. path .. ": " .. tostring(err) end
        h.write(f.data)
        h.close()
        if onFile then onFile(i, #list) end
    end
    return #list
end

return update
