--[[
  NexiOS - uaktualnienia systemu z repozytorium na GitHubie

  Plik .version (w katalogu glownym komputera i w repozytorium):

      1.2.10 Nazwa wydania          <- numer wersji, nazwa opcjonalna
                                    
      Pierwszy punkt listy zmian.   <- punkty listy oddziela pusta linia
      Moze miec kilka linii.
                                    
      Drugi punkt.

  Wersja beta ma przyrostek: 1.2.0-beta.1 (tez -alpha.N, -rc.N). Jest
  starsza od 1.2.0, a nowsza od 1.1.x i od 1.2.0-beta.0.

  Kanaly: "stable" - galaz main, "beta" - galaz test (update.CHANNELS).
  Kanal jest w /.settings (iskra.update.channel; zmiana jako root), a
  iskra.update.branch ustawia galaz recznie (ma pierwszenstwo przed kanalem).

  Po instalacji systemu plik iskra/etc/update zapamietuje galaz, commit,
  wersje i liste zapisanych plikow. Przy nastepnej instalacji pliki z tej
  listy, ktorych nie ma w nowej wersji, sa usuwane - np. po powrocie
  z bety do wersji stabilnej nie zostaja pliki z bety.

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
update.CHANNELS = { stable = "main", beta = "test" }
update.CHANNEL_KEY = "iskra.update.channel"
update.FILE = ".version"
update.STATE = "iskra/etc/update"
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
local PRE = { alpha = true, beta = true, rc = true }   -- przyrostki wersji przedpremierowych

-- Kanal uaktualnien: "stable" albo "beta".
function update.channel()
    local c = settings and settings.get(update.CHANNEL_KEY)
    return c == "beta" and "beta" or "stable"
end

-- Zmienia kanal (zapis /.settings - wolaj jako root). true albo nil i blad.
function update.setChannel(c)
    if not update.CHANNELS[c] then return nil, "Nieznany kanał: " .. tostring(c) end
    if not settings then return nil, "Brak ustawień komputera" end
    if c == "stable" then settings.unset(update.CHANNEL_KEY) else settings.set(update.CHANNEL_KEY, c) end
    if not settings.save() then return nil, "Nie udało się zapisać ustawień" end
    return true
end

--[[ Repozytorium, galaz, kanal i czy galaz ustawiono recznie (set
     iskra.update.repo uzytkownik/repo, set iskra.update.branch galaz). ]]
function update.source()
    local repo, branch = update.REPO, nil
    if settings then
        repo = settings.get("iskra.update.repo") or repo
        branch = settings.get("iskra.update.branch")
    end
    local channel = update.channel()
    return repo, branch or update.CHANNELS[channel] or update.BRANCH, channel, branch ~= nil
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
    -- wersja przedpremierowa: 1.2.0-beta.1, 1.2.0-beta2, 1.2.0-rc.1
    local pre, preN, rest = name:match("^%-(%a+)%.?(%d*)(.*)$")
    if pre and PRE[pre:lower()] then
        pre = pre:lower()
        ver = ver .. "-" .. pre .. (preN ~= "" and ("." .. preN) or "")
        name = rest
    else
        pre = nil
    end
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
    return { version = ver, name = name ~= "" and name or nil, notes = notes, pre = pre }
end

-- "1.2.10 Nazwa" / "1.2.10"
function update.label(info)
    if not info then return "?" end
    return info.version .. (info.name and (" " .. info.name) or "")
end

-- numery wersji (1.2.0 -> { 1, 2, 0 }), przyrostek ("beta") i jego numery
local function splitVersion(v)
    local core, pre = tostring(v):match("^([^%-]*)%-?(.*)$")
    local nums, pnums = {}, {}
    for n in core:gmatch("%d+") do nums[#nums + 1] = tonumber(n) end
    for n in pre:gmatch("%d+") do pnums[#pnums + 1] = tonumber(n) end
    return nums, pre:match("^%a*"):lower(), pnums, pre ~= ""
end

local function compareNums(pa, pb)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

--[[ Porownuje numery wersji: -1 (a starsza), 0, 1 (a nowsza). Wersja
     przedpremierowa jest starsza od wydania o tym samym numerze
     (1.2.0-beta.3 < 1.2.0); alpha < beta < rc. ]]
function update.compare(a, b)
    local na, wa, pa, hasA = splitVersion(a)
    local nb, wb, pb, hasB = splitVersion(b)
    local c = compareNums(na, nb)
    if c ~= 0 or (not hasA and not hasB) then return c end
    if not hasA then return 1 end
    if not hasB then return -1 end
    if wa ~= wb then return wa < wb and -1 or 1 end
    return compareNums(pa, pb)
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

-- Stan ostatniej instalacji systemu (plik iskra/etc/update): { branch, ref,
-- version, files = { sciezka, ... } } albo {} (system sprzed tej funkcji).
function update.installed(dir)
    local path = "/" .. fs.combine(dir or "", update.STATE)
    if not fs.exists(path) or fs.isDir(path) then return {} end
    local h = fs.open(path, "r")
    if not h then return {} end
    local t = textutils.unserialize(h.readAll() or "")
    h.close()
    return type(t) == "table" and t or {}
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
local HEADERS = { ["User-Agent"] = "NexiOS-Updater" }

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
     newer, back, repo, ref, branch, channel } (ref - commit, z ktorego
     pochodzi plik). back - powrot do wersji stabilnej: kanal stabilny,
     a zainstalowana jest beta albo wersja z innej galezi (wolno ja
     zainstalowac, choc nie jest nowsza). ]]
function update.check(t)
    t.status = "Sprawdzanie..."
    local repo, branch, channel = update.source()
    local ref = update.ref(t, repo, branch)
    local body, err, code = update.fetchFile(t, repo, ref, update.FILE)
    if not body then
        if code == 404 then
            if branch == update.CHANNELS.beta and branch ~= update.CHANNELS.stable then
                error("Na kanale beta nie ma teraz żadnej wersji (brak gałęzi " .. branch .. " w repozytorium "
                    .. repo .. ")", 0)
            end
            error("W repozytorium " .. repo .. " (gałąź " .. branch .. ") nie ma pliku " .. update.FILE, 0)
        end
        error(netError(err, code), 0)
    end
    local remote, perr = update.parse(body)
    if not remote then error("Plik " .. update.FILE .. " w repozytorium: " .. perr, 0) end
    local current = update.current()
    local newer = update.compare(remote.version, current.version) > 0
    local from = update.installed().branch
    local back = not newer and channel == "stable"
        and (current.pre ~= nil or (type(from) == "string" and from ~= branch))
    return {
        remote = remote, current = current, repo = repo, ref = ref, branch = branch, channel = channel,
        newer = newer, back = back,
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
    return { info = info.remote, ref = info.ref, branch = info.branch, files = files, system = true }
end

--[[ Usuwa pliki systemu z poprzedniej instalacji (old - lista sciezek),
     ktorych nie ma w nowej (keep - sciezka -> true), i katalogi, ktore po
     nich zostaly puste. Tylko pliki systemu (update.wanted). ]]
local function removeObsolete(base, old, keep)
    if type(old) ~= "table" then return 0 end
    local top = fs.combine(base, "")
    local n = 0
    for _, p in ipairs(old) do
        if type(p) == "string" and not keep[p] and not p:find("%.%.") and update.wanted(p) then
            local path = fs.combine(base, p)
            if fs.exists(path) and not fs.isDir(path) and pcall(fs.delete, path) then
                n = n + 1
                local d = fs.getDir(path)
                while d ~= "" and d ~= top and fs.isDir(d) and #fs.list(d) == 0 do
                    if not pcall(fs.delete, d) then break end
                    d = fs.getDir(d)
                end
            end
        end
    end
    return n
end

local function saveState(base, pkg)
    local paths = {}
    for _, f in ipairs(pkg.files) do paths[#paths + 1] = f.path end
    table.sort(paths)
    local path = fs.combine(base, update.STATE)
    local parent = fs.getDir(path)
    if parent ~= "" and not fs.isDir(parent) then fs.makeDir(parent) end
    local h = fs.open(path, "w")
    if not h then return end
    h.write(textutils.serialize({ branch = pkg.branch, ref = pkg.ref, version = pkg.info and pkg.info.version,
        files = paths }))
    h.close()
end

--[[ Zapisuje pobrane pliki (wymaga uprawnien do katalogu systemu - wolaj
     jako root). Plik .version na koncu: jest znakiem udanej instalacji.
     Paczka systemu (pkg.system, z update.download): przed .version usuwa
     pliki poprzedniej wersji, ktorych nie ma w nowej, i zapisuje stan
     (update.installed). onFile(i, n) - postep (opcjonalnie). Zwraca liczbe
     plikow albo nil i blad. ]]
function update.install(pkg, dir, onFile)
    local base = "/" .. (dir or "")
    local list, version = {}, nil
    for _, f in ipairs(pkg.files) do
        if f.path == update.FILE then version = f else list[#list + 1] = f end
    end
    local old = pkg.system and update.installed(dir).files
    local total = #list + (version and 1 or 0)
    local function write(i, f)
        local path = fs.combine(base, f.path)
        local parent = fs.getDir(path)
        if parent ~= "" and not fs.isDir(parent) then fs.makeDir(parent) end
        local h, err = fs.open(path, "wb")
        if not h then return nil, "/" .. path .. ": " .. tostring(err) end
        h.write(f.data)
        h.close()
        if onFile then onFile(i, total) end
        return true
    end
    for i, f in ipairs(list) do
        local ok, err = write(i, f)
        if not ok then return nil, err end
    end
    if pkg.system then
        local keep = {}
        for _, f in ipairs(pkg.files) do keep[f.path] = true end
        removeObsolete(base, old, keep)
        saveState(base, pkg)
    end
    if version then
        local ok, err = write(total, version)
        if not ok then return nil, err end
    end
    return total
end

return update
