--[[
  NexiOS - jadro (kernel)

  Jadro odpowiada za "backend" systemu:
    * procesy      - kazdy program to korutyna z wlasnym PID, nazwa, terminalem
                     i kolejka zdarzen,
    * planista     - wspolbiezne (cooperative) przelaczanie procesow: proces
                     oddaje sterowanie, gdy czeka na zdarzenie (os.pullEvent),
    * routing      - timery i alarmy trafiaja tylko do procesu, ktory je
                     utworzyl; wejscie (mysz/klawiatura) do serwera wejscia
                     (menedzera okien); reszta zdarzen jest rozglaszana,
    * IPC          - wiadomosci miedzy procesami i rejestr nazwanych uslug,
    * dziennik     - bufor logow systemowych,
    * sygnaly      - terminate / kill / wstrzymanie i wznowienie procesu,
    * panika       - jesli samo jadro sie wysypie, pokazuje ekran bledu
                     i bezpiecznie wraca do CraftOS,
    * uzytkownicy  - kazdy proces ma wlasciciela; dostep do plikow sprawdza
                     polityka uprawnien (lib/users.lua), a kernel.sudo pozwala
                     po podaniu hasla roota wykonac cos z jego uprawnieniami.

  Jadro nic nie wie o oknach. Warstwa graficzna (gui/wm.lua) jest zwyklym
  procesem, ktory rejestruje sie jako serwer wejscia i wyswietlania.

  Uwaga: wywolania systemowe to zwykle funkcje (kernel.spawn, kernel.send...),
  a nie coroutine.yield z magicznym argumentem - dzieki temu dzialaja tez
  z wnetrza API "parallel", ktore przechwytuje yieldy swoich korutyn.
]]

local kernel = {}
kernel.version = "2.0"

-- ---------------------------------------------------------------------
-- Stale
-- ---------------------------------------------------------------------
local QUEUE_MAX = 256    -- maks. dlugosc kolejki zdarzen jednego procesu
local ROUND_BUDGET = 500 -- maks. liczba wznowien w jednej rundzie planisty
local LOG_MAX = 300      -- ile wpisow trzyma dziennik

-- Zdarzenia wejscia - trafiaja do serwera wejscia, a nie do wszystkich.
local INPUT_EVENTS = {
    key = true, key_up = true, char = true, paste = true,
    mouse_click = true, mouse_up = true, mouse_drag = true, mouse_scroll = true,
    mouse_move = true, mouse_move_relative = true, -- CraftOS-PC
    terminate = true, term_resize = true, file_transfer = true,
}

-- ---------------------------------------------------------------------
-- Stan jadra
-- ---------------------------------------------------------------------
local procs = {}       -- pid -> proces
local pidList = {}     -- kolejnosc planowania (rosnace PID)
local nextPid = 1
local current = nil    -- proces, ktory wlasnie sie wykonuje
local services = {}    -- nazwa uslugi -> pid
local timerOwner = {}  -- id timera -> pid
local alarmOwner = {}  -- id alarmu -> pid
local watchers = {}    -- pid -> true: procesy powiadamiane o kazdym zakonczeniu
local waiters = {}     -- pid -> { pid czekajacego = true } (kernel.wait)
local logBuf = {}
local running = false
local exitMode = "exit"
local panicMsg, panicTrace = nil, nil
local inputServer, displayServer = nil, nil
local displayDirty = false
local yieldPending = false
local bootClock = 0
local consoleTerm = nil -- terminal, na ktorym wystartowalo jadro
local saved = {}        -- oryginalne funkcje os.* (przywracane przy wyjsciu)
local exitHooks = {}    -- funkcje wywolywane przy zamykaniu systemu
local authFn = nil      -- funkcja(nazwa, haslo) -> bool (sprawdzanie hasla roota)
local fsPolicy = nil    -- funkcja(uzytkownik, sciezka, "read"|"write") -> bool
local sudoCache = {}    -- uzytkownik -> czas ostatniego udanego sudo
local SUDO_TIMEOUT = 300
local stats = { events = 0, switches = 0, spawned = 0 }

-- ---------------------------------------------------------------------
-- Narzedzia
-- ---------------------------------------------------------------------
local function now() return os.epoch("utc") end

-- Zegar do mierzenia czasu procesow (ms, ulamkowy): w CraftOS-PC
-- os.epoch("nano") (dokladnosc do mikrosekund), w CC zwykle milisekundy.
local cpuClock = now
if pcall(os.epoch, "nano") then
    cpuClock = function() return os.epoch("nano") / 1e6 end
end
local nestedCpu = 0     -- czas procesow wznowionych w trakcie innego wznowienia
local LOAD_STEP, LOAD_SAMPLES = 1000, 4   -- probki obciazenia: co 1 s, okno ~3 s
local loadAt = nil

local function log(level, msg, ...)
    if select("#", ...) > 0 then msg = string.format(msg, ...) end
    logBuf[#logBuf + 1] = {
        time = os.clock() - bootClock,
        level = level,
        pid = current and current.pid or 0,
        msg = tostring(msg),
    }
    if #logBuf > LOG_MAX then table.remove(logBuf, 1) end
end

-- Uzytkownik biezacego procesu (kod jadra poza procesami dziala jako root).
local function whoami() return current and current.user or "root" end

local function isRoot() return whoami() == "root" end

-- Czy biezacy proces moze sterowac procesem p (sygnaly, zdarzenia)?
local function canControl(p)
    return isRoot() or p.user == whoami()
end

local function argCheck(n, value, ...)
    local t = type(value)
    for i = 1, select("#", ...) do
        if t == select(i, ...) then return value end
    end
    error(("bad argument #%d (expected %s, got %s)"):format(n, table.concat({ ... }, " or "), t), 3)
end

-- Terminal-atrapa: nic nie wyswietla i zawsze udaje tryb tekstowy. Sluzy
-- jako "rodzic" buforow poza ekranem (okna CraftOS-PC pytaja rodzica
-- o tryb graficzny i palete - nie moze to byc prawdziwy ekran).
local function nullTerm()
    local nat = saved.termNative and saved.termNative() or term.native()
    local t = {}
    for k, v in pairs(nat) do
        if type(v) == "function" then t[k] = function() end end
    end
    t.isColor = function() return true end
    t.isColour = t.isColor
    t.getSize = function() return consoleTerm and consoleTerm.getSize() or 51, 19 end
    t.getCursorPos = function() return 1, 1 end
    t.getCursorBlink = function() return false end
    t.getTextColor = function() return colors.white end
    t.getTextColour = t.getTextColor
    t.getBackgroundColor = function() return colors.black end
    t.getBackgroundColour = t.getBackgroundColor
    t.getGraphicsMode = function() return false end
    local native = term.nativePaletteColour or term.nativePaletteColor
    t.getPaletteColor = function(c)
        if native then return native(c) end
        return 0, 0, 0
    end
    t.getPaletteColour = t.getPaletteColor
    return t
end

-- Bufor poza ekranem (niewidoczne okno API "window") o rozmiarze w x h.
function kernel.offscreen(w, h)
    return window.create(nullTerm(), 1, 1, w, h, false)
end

-- Ukryty bufor - terminal dla procesow bez okna (uslugi). Wszystko, co
-- wypisza, laduje w buforze i nie psuje ekranu.
local function hiddenTerm()
    local w, h = consoleTerm.getSize()
    return kernel.offscreen(w, h)
end

-- ---------------------------------------------------------------------
-- Kolejki zdarzen
-- ---------------------------------------------------------------------
-- Wstawia zdarzenie do kolejki procesu. Zwraca false, jesli proces nie istnieje.
local function post(pid, ...)
    local p = procs[pid]
    if not p or p.status == "dead" then return false end
    local name = ...
    local q = p.queue
    -- Zdarzenie, ktorego proces i tak by nie przyjal (zly filtr), mozna
    -- wyrzucic od razu - ale tylko gdy kolejka jest pusta i proces akurat
    -- sie nie wykonuje, bo inaczej filtr moze sie jeszcze zmienic.
    if p.filter ~= nil and name ~= p.filter and name ~= "terminate"
        and p.status ~= "running" and (#q == 0 or p.suspended) then
        return true
    end
    if #q >= QUEUE_MAX then
        table.remove(q, 1)
        p.dropped = p.dropped + 1
    end
    q[#q + 1] = table.pack(...)
    return true
end

local function broadcast(ev)
    for i = 1, #pidList do
        post(pidList[i], table.unpack(ev, 1, ev.n))
    end
end

-- ---------------------------------------------------------------------
-- Cykl zycia procesu
-- ---------------------------------------------------------------------
local function removePid(pid)
    for i = #pidList, 1, -1 do
        if pidList[i] == pid then table.remove(pidList, i) end
    end
end

-- Konczy proces: sprzata zasoby i powiadamia rodzica oraz obserwatorow.
-- reason: "exit" | "error" | "terminated" | "killed"
local function finish(p, reason, err)
    if p.status == "dead" then return end
    p.status = "dead"
    p.reason = reason
    p.err = err and tostring(err) or nil
    if reason == "error" and debug and debug.traceback then
        local ok, tb = pcall(debug.traceback, p.co, p.err)
        if ok then p.traceback = tb end
    end

    for id, owner in pairs(timerOwner) do
        if owner == p.pid then timerOwner[id] = nil end
    end
    for id, owner in pairs(alarmOwner) do
        if owner == p.pid then alarmOwner[id] = nil end
    end
    for name, spid in pairs(services) do
        if spid == p.pid then services[name] = nil end
    end
    watchers[p.pid] = nil
    if inputServer == p.pid then inputServer = nil end
    if displayServer == p.pid then displayServer = nil end

    procs[p.pid] = nil
    removePid(p.pid)

    -- Sieroty przejmuje init (PID 1), jak w Uniksie.
    for _, q in pairs(procs) do
        if q.parent == p.pid then q.parent = 1 end
    end

    if reason == "error" then
        log("error", "Proces %d (%s) zakonczony bledem: %s", p.pid, p.name, p.err)
    else
        log("info", "Proces %d (%s) zakonczony (%s)", p.pid, p.name, reason)
    end

    local told = {}
    local function tell(pid)
        if pid and not told[pid] and procs[pid] then
            told[pid] = true
            post(pid, "process_exit", p.pid, reason ~= "error", p.err, p.name, p.traceback)
        end
    end
    tell(p.parent)
    for wpid in pairs(watchers) do tell(wpid) end
    for wpid in pairs(waiters[p.pid] or {}) do tell(wpid) end
    waiters[p.pid] = nil

    if p.pid == 1 and running then
        panicMsg = "Proces init zakonczyl dzialanie (" .. reason .. ")"
        panicTrace = p.traceback or p.err
        running = false
    end
end

-- Wznawia proces jednym zdarzeniem.
local function resumeProc(p, ev)
    local prevTerm = term.redirect(p.term)
    local prev = current
    current = p
    p.status = "running"
    -- czas wlasny procesu: bez procesow uruchomionych w srodku
    -- (kernel.spawn{immediate}), ktore licza sie osobno
    local outer = nestedCpu
    nestedCpu = 0
    local t0 = cpuClock()
    local ok, res = coroutine.resume(p.co, table.unpack(ev, 1, ev.n))
    local spent = math.max(0, cpuClock() - t0)
    local own = math.max(0, spent - nestedCpu)
    nestedCpu = outer + spent
    p.cpu = p.cpu + own
    if own > p.peak then p.peak = own end
    p.events = p.events + 1
    stats.switches = stats.switches + 1
    current = prev

    if p.status == "dead" then -- proces zabil sam siebie w trakcie dzialania
        term.redirect(prevTerm)
        return
    end
    p.term = term.current() -- program mogl zrobic wlasne term.redirect
    term.redirect(prevTerm)

    if not ok then
        if res == "Terminated" then
            finish(p, "terminated")
        else
            finish(p, "error", res)
        end
    elseif coroutine.status(p.co) == "dead" then
        finish(p, "exit")
    else
        p.filter = res
        p.status = p.suspended and "suspended" or "waiting"
    end
    if p.window then displayDirty = true end
end

-- Jedna runda planisty: kazdy proces dostaje po jednym zdarzeniu ze swojej
-- kolejki, az kolejki opustoszeja (albo skonczy sie budzet rundy).
local function runRound()
    local budget = ROUND_BUDGET
    local again = true
    while again and budget > 0 do
        again = false
        local list = {}
        for i = 1, #pidList do list[i] = pidList[i] end
        for i = 1, #list do
            local p = procs[list[i]]
            if p and not p.suspended and #p.queue > 0 then
                local ev = table.remove(p.queue, 1)
                if p.filter == nil or ev[1] == p.filter or ev[1] == "terminate" then
                    resumeProc(p, ev)
                    budget = budget - 1
                end
                again = true
            end
        end
    end
end

local function hasWork()
    for i = 1, #pidList do
        local p = procs[pidList[i]]
        if p and not p.suspended and #p.queue > 0 then return true end
    end
    return false
end

-- Rozdziela zdarzenie z CraftOS do procesow.
local function route(ev)
    local name = ev[1]
    stats.events = stats.events + 1
    if name == "iskra_yield" then
        yieldPending = false
        return
    elseif name == "timer" then
        local owner = timerOwner[ev[2]]
        if owner then
            timerOwner[ev[2]] = nil
            post(owner, table.unpack(ev, 1, ev.n))
            return
        end
    elseif name == "alarm" then
        local owner = alarmOwner[ev[2]]
        if owner then
            alarmOwner[ev[2]] = nil
            post(owner, table.unpack(ev, 1, ev.n))
            return
        end
    elseif INPUT_EVENTS[name] then
        if inputServer and procs[inputServer] then
            post(inputServer, table.unpack(ev, 1, ev.n))
        end
        return
    end
    broadcast(ev)
end

--[[ Obciazenie procesow: co sekunde probka (czas CPU, liczba zdarzen)
     kazdego procesu. Z ostatnich ~3 s: load - procent czasu, ktory proces
     zajmowal procesor, lat - opoznienie, czyli sredni czas obslugi jednego
     zdarzenia (ms). Planista jest kooperacyjny, wiec tyle czekaja w tym
     czasie wszystkie inne procesy. ]]
local function sampleLoad()
    local t = now()
    if loadAt and t - loadAt < LOAD_STEP then return end
    loadAt = t
    for i = 1, #pidList do
        local p = procs[pidList[i]]
        if p then
            local h = p.samples
            h[#h + 1] = { t = t, cpu = p.cpu, events = p.events }
            if #h > LOAD_SAMPLES then table.remove(h, 1) end
            local o = h[1]
            if #h >= 2 and t > o.t then
                local dc, de = p.cpu - o.cpu, p.events - o.events
                p.load = dc / (t - o.t) * 100
                p.lat = de > 0 and dc / de or nil
            end
        end
    end
end

local function mainLoop()
    while running do
        sampleLoad()
        -- Najpierw obsluz wszystko, co czeka w kolejkach, potem popros
        -- serwer wyswietlania o przerysowanie (najwyzej kilka razy).
        for _ = 1, 4 do
            runRound()
            if displayDirty and displayServer and procs[displayServer] then
                displayDirty = false
                post(displayServer, "redraw")
            else
                break
            end
        end
        if not running then break end
        -- Jesli zostala praca, oddaj na chwile sterowanie CraftOS-owi
        -- (unikamy bledu "Too long without yielding").
        if hasWork() and not yieldPending then
            yieldPending = true
            os.queueEvent("iskra_yield")
        end
        route(table.pack(os.pullEventRaw()))
        -- Zdarzenia, ktore juz czekaja w kolejce CraftOS (np. seria ruchow
        -- myszy przy przeciaganiu okna), tez rozdziel przed przerysowaniem:
        -- jedna klatka na cala serie zamiast klatki na kazdy ruch (inaczej
        -- przy szybkim ruchu klatki sie spoznialy i obraz sie zacinal).
        -- Znacznik trafia na koniec kolejki - konczy serie.
        if running then
            os.queueEvent("iskra_drain")
            while true do
                local ev = table.pack(os.pullEventRaw())
                if ev[1] == "iskra_drain" then break end
                route(ev)
                if not running then break end
            end
        end
    end
end


-- ---------------------------------------------------------------------
-- Piaskownica procesow zwyklych uzytkownikow
--
-- W CC wszystkie programy dziela jedna tablice _G. Gdyby zwykly
-- uzytkownik mogl podmienic np. fs.open albo funkcje modulow systemu,
-- jego kod wykonalby sie z uprawnieniami roota (w procesie pulpitu).
-- Dlatego procesy uzytkownikow dostaja wlasne "_G": tablice API (fs, os,
-- term, string...) sa tylko do odczytu, load/loadfile/dofile/os.run
-- laduja kod w tej piaskownicy, a biblioteka debug jest okrojona.
-- ---------------------------------------------------------------------
local realG = _G
local roCache = setmetatable({}, { __mode = "k" })
local isProxy = setmetatable({}, { __mode = "k" })  -- wszystkie widoki tylko do odczytu

local function roError(_, k)
    error("Tabela systemowa jest tylko do odczytu (" .. tostring(k) .. ")", 2)
end

-- Widok tylko do odczytu tablicy t (overrides - podmienione pola).
local function readonly(t, overrides)
    if not overrides and roCache[t] then return roCache[t] end
    local p = setmetatable({}, {
        __index = overrides and function(_, k)
            local v = overrides[k]
            if v ~= nil then return v end
            return t[k]
        end or t,
        __newindex = roError,
        __pairs = function()
            return function(_, k)
                local nk, nv = next(t, k)
                if nk ~= nil and overrides and overrides[nk] ~= nil then nv = overrides[nk] end
                return nk, nv
            end, t, nil
        end,
        __ipairs = function()
            return function(_, i)
                i = i + 1
                local v = t[i]
                if v ~= nil then return i, v end
            end, t, 0
        end,
        __len = function() return #t end,
        __metatable = false,
    })
    if not overrides then roCache[t] = p end
    isProxy[p] = true
    return p
end
kernel.readonly = readonly

-- Widok tylko do odczytu "w glab" (zagniezdzone tablice tez chronione).
local deepCache = setmetatable({}, { __mode = "k" })
local function deepReadonly(t)
    if deepCache[t] then return deepCache[t] end
    local p = setmetatable({}, {
        __index = function(_, k)
            local v = t[k]
            if type(v) == "table" then return deepReadonly(v) end
            return v
        end,
        __newindex = roError,
        __pairs = function()
            return function(_, k)
                local nk, nv = next(t, k)
                if type(nv) == "table" then nv = deepReadonly(nv) end
                return nk, nv
            end, t, nil
        end,
        __len = function() return #t end,
        __metatable = false,
    })
    deepCache[t] = p
    isProxy[p] = true
    return p
end

local sandboxes = {}

local function makeSandbox(user)
    local SG = {}
    local cache = {}
    local userMeta = setmetatable({}, { __mode = "k" }) -- metatablice utworzone w piaskownicy
    local registry = { _LOADED = {} }                   -- zastepczy rejestr (cc.require, wyjatki)

    local function sbLoad(chunk, name, mode, env)
        if env == nil then env = SG end
        return load(chunk, name, mode, env)
    end
    local function sbLoadfile(path, mode, env)
        if type(mode) == "table" and env == nil then mode, env = nil, mode end
        return realG.loadfile(path, mode, env or SG)
    end
    local function sbDofile(path)
        local fn, err = sbLoadfile(path, nil, SG)
        if not fn then error(err, 2) end
        return fn()
    end
    local function sbRun(env, path, ...)
        if type(env) ~= "table" then error("bad argument #1 (table expected, got " .. type(env) .. ")", 2) end
        if type(path) ~= "string" then error("bad argument #2 (string expected, got " .. type(path) .. ")", 2) end
        setmetatable(env, { __index = SG })
        local fn, err = sbLoadfile(path, nil, env)
        if fn then
            local ok, perr = pcall(fn, ...)
            if not ok then
                if perr and perr ~= "" then realG.printError(perr) end
                return false
            end
            return true
        end
        if err and err ~= "" then realG.printError(err) end
        return false
    end
    local loading = {}
    local function sbLoadAPI(path)
        local name = fs.getName(path):gsub("%.lua$", "")
        if loading[name] then return false end
        loading[name] = true
        local env = setmetatable({}, { __index = SG })
        local fn, err = sbLoadfile(path, nil, env)
        if not fn then
            loading[name] = nil
            return error("Failed to load API " .. name .. " due to " .. tostring(err), 1)
        end
        local ok, perr = pcall(fn)
        loading[name] = nil
        if not ok then return error("Failed to load API " .. name .. " due to " .. tostring(perr), 1) end
        local api = {}
        for k, v in pairs(env) do if k ~= "_ENV" then api[k] = v end end
        rawset(SG, name, api)
        return true
    end
    local function sbGetmetatable(v)
        local mt = getmetatable(v)
        if type(mt) == "table" and not userMeta[mt] then return deepReadonly(mt) end
        return mt
    end
    local function sbSetmetatable(t, mt)
        if type(mt) == "table" then userMeta[mt] = true end
        return setmetatable(t, mt)
    end
    local realDebug = realG.debug or {}
    -- getlocal zwraca tylko nazwe zmiennej: wartosci z ramek funkcji jadra
    -- (np. rekord procesu w kernel.spawn/runAs) pozwolilyby zmienic
    -- wlasciciela procesu. Wyjatek: bariera wyjatkow cc.internal.exception.
    local function sbGetlocal(a, b, c)
        local getlocal, getinfo = realDebug.getlocal, realDebug.getinfo
        if type(a) == "thread" then
            local name, value = getlocal(a, b, c)
            if type(b) == "number" and registry.cc_try_barrier then
                local info = getinfo(a, b, "f")
                if info and info.func == registry.cc_try_barrier then return name, value end
            end
            return name
        end
        if type(a) == "number" then
            local name, value = getlocal(a + 1, b) -- +1: pomijamy te funkcje
            local info = getinfo(a + 1, "f")
            if info and registry.cc_try_barrier and info.func == registry.cc_try_barrier then
                return name, value
            end
            return name
        end
        return (getlocal(a, b))
    end
    local dbg = {
        traceback = realDebug.traceback,
        getinfo = realDebug.getinfo,
        getlocal = realDebug.getlocal and sbGetlocal,
        getmetatable = sbGetmetatable,
        setmetatable = sbSetmetatable,
        getregistry = function() return registry end,
        -- tylko nazwa zmiennej (wartosci z cudzych funkcji moglyby zdradzic stan systemu)
        getupvalue = realDebug.getupvalue and function(f, i)
            local name = realDebug.getupvalue(f, i)
            return name
        end,
    }

    -- rawset na widoku tylko do odczytu ominalby __newindex
    local function sbRawset(t, k, v)
        if isProxy[t] then roError(t, k) end
        return rawset(t, k, v)
    end
    local overrides = {
        _G = SG, load = sbLoad, loadfile = sbLoadfile, dofile = sbDofile,
        getmetatable = sbGetmetatable, setmetatable = sbSetmetatable, rawset = sbRawset,
        debug = readonly(dbg),
        os = readonly(realG.os, {
            run = sbRun, loadAPI = sbLoadAPI,
            unloadAPI = function(name) if type(name) == "string" then rawset(SG, name, nil) end end,
        }),
    }
    for k, v in pairs(overrides) do cache[k] = v end
    setmetatable(cache, {
        __index = function(_, k)
            local v = realG[k]
            if type(v) == "table" then v = readonly(v) end
            if v ~= nil then rawset(cache, k, v) end
            return v
        end,
    })
    setmetatable(SG, {
        __index = cache,
        -- pairs(_G): najpierw wlasne zmienne, potem globalne systemu
        __pairs = function()
            local own = true
            return function(_, k)
                local nk, nv
                if own then
                    nk, nv = next(SG, k)
                    if nk ~= nil then return nk, nv end
                    own, k = false, nil
                end
                repeat
                    nk = next(realG, k)
                    k = nk
                until nk == nil or rawget(SG, nk) == nil
                if nk ~= nil then return nk, SG[nk] end
            end, SG, nil
        end,
        __metatable = false,
    })
    return SG
end

--[[ Srodowisko globalne dla procesow uzytkownika (root dostaje prawdziwe
     _G). Proces moze pobrac piaskownice tylko swojego uzytkownika. ]]
local function envFor(user)
    if user == "root" then return realG end
    local sb = sandboxes[user]
    if not sb then
        sb = makeSandbox(user)
        sandboxes[user] = sb
    end
    return sb
end

function kernel.envFor(user)
    user = user or whoami()
    if user ~= whoami() and not isRoot() then return nil, "Brak uprawnien" end
    return envFor(user)
end

-- ---------------------------------------------------------------------
-- API: procesy
-- ---------------------------------------------------------------------

--[[ Uruchamia nowy proces. Pola opts:
  fn      - funkcja do wykonania, albo
  path    - sciezka do programu Lua
  args    - tabela argumentow
  name    - nazwa widoczna w menedzerze zadan
  env     - srodowisko programu (dla path); __index = _G dodawany automatycznie
  term    - terminal procesu (domyslnie ukryty bufor); term.native()
            wywolane przez ten proces zwraca wlasnie ten terminal
  window  - uchwyt okna (ustawia menedzer okien)
  service - true dla uslug dzialajacych w tle
  parent  - PID rodzica (domyslnie biezacy proces)
  immediate - true: uruchom program od razu (do pierwszego czekania na
            zdarzenie), zanim spawn wroci - tak dziala multishell.launch
  onCreate  - funkcja(pid) wywolywana zaraz po utworzeniu procesu
  Zwraca PID albo nil i komunikat bledu. ]]
function kernel.spawn(opts)
    argCheck(1, opts, "table")
    local fn = opts.fn
    if opts.user and opts.user ~= whoami() and not isRoot() then
        return nil, "Tylko root moze uruchamiac procesy jako inny uzytkownik"
    end
    local user = opts.user or whoami()
    if fn == nil then
        local path = argCheck(1, opts.path, "string")
        if not fs.exists(path) or fs.isDir(path) then
            return nil, "Nie znaleziono programu: " .. path
        end
        local env = opts.env or {}
        if getmetatable(env) == nil then setmetatable(env, { __index = envFor(user) }) end
        local f, err = loadfile(path, nil, env)
        if not f then return nil, err end
        fn = f
    end
    local args = opts.args or {}
    local pid = nextPid
    nextPid = nextPid + 1
    local name = opts.name
    if not name and opts.path then name = fs.getName(opts.path):gsub("%.lua$", "") end

    local p = {
        pid = pid,
        name = name or ("proces" .. pid),
        parent = opts.parent or (current and current.pid) or 0,
        co = coroutine.create(function()
            return fn(table.unpack(args, 1, args.n or #args))
        end),
        queue = { table.pack() }, -- pierwsze, puste zdarzenie uruchamia program
        filter = nil,
        status = "waiting",
        term = opts.term or hiddenTerm(),
        native = opts.native,
        user = user,
        window = opts.window,
        service = opts.service and true or false,
        critical = opts.critical and true or false,
        started = os.clock() - bootClock,
        cpu = 0, peak = 0, events = 0, dropped = 0, samples = {},
    }
    p.native = p.native or p.term
    procs[pid] = p
    pidList[#pidList + 1] = pid
    stats.spawned = stats.spawned + 1
    log("info", "Uruchomiono proces %d (%s) jako %s", pid, p.name, p.user)
    if opts.onCreate then opts.onCreate(pid) end
    if opts.immediate then
        resumeProc(p, table.remove(p.queue, 1))
    end
    return pid
end

-- Wysyla "terminate" (lagodnie) albo natychmiast usuwa proces (force).
function kernel.kill(pid, force)
    local p = procs[pid]
    if not p then return false, "Nie ma procesu " .. tostring(pid) end
    if pid == 1 then return false, "Nie mozna zakonczyc procesu init" end
    if not canControl(p) then return false, "Brak uprawnien (proces uzytkownika " .. p.user .. ")" end
    if not force then
        post(pid, "terminate")
        return true
    end
    finish(p, "killed")
    return true
end

function kernel.suspend(pid)
    local p = procs[pid]
    if not p then return false, "Nie ma procesu " .. tostring(pid) end
    if p.critical or pid == inputServer then
        return false, "Tego procesu nie mozna wstrzymac"
    end
    if not canControl(p) then return false, "Brak uprawnien" end
    p.suspended = true
    if p.status ~= "running" then p.status = "suspended" end
    log("info", "Wstrzymano proces %d (%s)", pid, p.name)
    return true
end

function kernel.resume(pid)
    local p = procs[pid]
    if not p then return false, "Nie ma procesu " .. tostring(pid) end
    if not canControl(p) then return false, "Brak uprawnien" end
    p.suspended = false
    if p.status == "suspended" then p.status = "waiting" end
    log("info", "Wznowiono proces %d (%s)", pid, p.name)
    return true
end

function kernel.getpid() return current and current.pid end

function kernel.exists(pid) return procs[pid] ~= nil end

function kernel.setName(pid, name)
    local p = procs[pid or (current and current.pid)]
    if p and canControl(p) then p.name = tostring(name) end
end

function kernel.whoami() return whoami() end

local STATUS_LABEL = {
    running = "dziala", waiting = "czeka", suspended = "wstrzym.", dead = "martwy",
}

local function info(p)
    local load, lat = p.load, p.lat
    if load == nil then
        -- brak probek (proces dopiero ruszyl) - srednia od startu
        local age = (os.clock() - bootClock - p.started) * 1000
        load = age > 0 and math.min(100, p.cpu / age * 100) or 0
        lat = p.events > 0 and p.cpu / p.events or nil
    end
    return {
        load = load, lat = lat, peak = p.peak,
        pid = p.pid, name = p.name, parent = p.parent,
        status = p.status, statusLabel = STATUS_LABEL[p.status] or p.status,
        filter = p.filter, cpu = p.cpu, events = p.events, queued = #p.queue,
        dropped = p.dropped, started = p.started, service = p.service,
        critical = p.critical, windowed = p.window ~= nil, user = p.user,
    }
end

function kernel.info(pid)
    local p = procs[pid]
    return p and info(p) or nil
end

function kernel.list()
    local out = {}
    for i = 1, #pidList do
        local p = procs[pidList[i]]
        if p then out[#out + 1] = info(p) end
    end
    return out
end

-- ---------------------------------------------------------------------
-- API: zdarzenia, IPC, uslugi
-- ---------------------------------------------------------------------

-- Wstawia dowolne zdarzenie do kolejki wybranego procesu.
function kernel.post(pid, event, ...)
    argCheck(2, event, "string")
    local p = procs[pid]
    if p and not canControl(p) then return false end
    return post(pid, event, ...)
end

-- Wiadomosc do procesu: odbiorca dostaje zdarzenie
--   "ipc", pidNadawcy, ...
function kernel.send(target, ...)
    local pid = target
    if type(target) == "string" then pid = services[target] end
    if not pid then return false, "Nie ma uslugi " .. tostring(target) end
    return post(pid, "ipc", current and current.pid or 0, ...)
end

-- Czeka na wiadomosc IPC (opcjonalnie z limitem czasu w sekundach).
-- Zwraca: pidNadawcy, ... albo nil po przekroczeniu czasu.
-- Uwaga: inne zdarzenia odebrane w trakcie czekania sa pomijane.
function kernel.receive(timeout)
    local timer = timeout and os.startTimer(timeout)
    while true do
        local ev = table.pack(os.pullEvent())
        if ev[1] == "ipc" then
            if timer then os.cancelTimer(timer) end
            return table.unpack(ev, 2, ev.n)
        elseif ev[1] == "timer" and ev[2] == timer then
            return nil
        end
    end
end

function kernel.register(name)
    argCheck(1, name, "string")
    local owner = services[name]
    if owner and procs[owner] and owner ~= kernel.getpid() then
        return false, "Usluga " .. name .. " jest juz zarejestrowana"
    end
    services[name] = kernel.getpid()
    log("info", "Usluga '%s' -> proces %s", name, tostring(services[name]))
    return true
end

function kernel.lookup(name) return services[name] end

function kernel.services()
    local out = {}
    for k, v in pairs(services) do out[k] = v end
    return out
end

-- Biezacy proces bedzie dostawal "process_exit" o kazdym zakonczonym procesie.
function kernel.watch()
    if current then watchers[current.pid] = true end
end

-- Czeka na zakonczenie procesu (jak waitpid). Zwraca: ok, blad.
-- Przyklad: local ok, err = kernel.wait(kernel.spawn{ path = "/prog.lua" })
function kernel.wait(pid)
    if not procs[pid] then return nil, "Nie ma procesu " .. tostring(pid) end
    local me = current and current.pid
    if not me then error("kernel.wait wymaga procesu", 2) end
    waiters[pid] = waiters[pid] or {}
    waiters[pid][me] = true
    while true do
        local _, epid, ok, err = os.pullEvent("process_exit")
        if epid == pid then return ok, err end
    end
end

-- ---------------------------------------------------------------------
-- API: serwery wejscia/wyswietlania (dla menedzera okien)
-- ---------------------------------------------------------------------
function kernel.setInputServer() if isRoot() then inputServer = kernel.getpid() end end
function kernel.setDisplayServer() if isRoot() then displayServer = kernel.getpid() end end
function kernel.invalidate() displayDirty = true end
-- Prawdziwy ekran (tylko root - zwykly program moglby udawac np. ekran logowania).
function kernel.console()
    if not isRoot() then return nil end
    return consoleTerm
end

-- Rozmiar ekranu i to, czy obsluguje tryb graficzny CraftOS-PC.
function kernel.screen()
    local w, h = consoleTerm.getSize()
    return { w = w, h = h, graphics = consoleTerm.setGraphicsMode ~= nil }
end

-- ---------------------------------------------------------------------
-- API: dziennik i statystyki
-- ---------------------------------------------------------------------
function kernel.log(level, msg, ...)
    log(level or "info", msg, ...)
end

function kernel.getLog()
    local out = {}
    for i = 1, #logBuf do out[i] = logBuf[i] end
    return out
end

function kernel.uptime() return os.clock() - bootClock end

function kernel.stats()
    return {
        processes = #pidList, events = stats.events, switches = stats.switches,
        spawned = stats.spawned, uptime = kernel.uptime(),
    }
end

--[[ Zajetosc dysku komputera (bez /rom i podlaczonych dyskow):
     { used = zajete bajty, limit = pojemnosc albo nil, free = wolne albo nil }.
     W CC limit to fs.getCapacity("/"), a zajete = limit - wolne.
     CraftOS-PC nie ogranicza miejsca (poza trybem standardsMode), a
     fs.getFreeSpace zwraca wolne miejsce dysku komputera-hosta - wtedy
     sumujemy rozmiary plikow (bez kontroli uprawnien, wychodzi tylko suma),
     a limit bierzemy z ustawienia computerSpaceLimit. Wynik pamietany
     przez 10 s; force - policz od nowa (najwyzej raz na sekunde). ]]
local diskInfo, diskAt = nil, nil
local function dirSize(list, path)
    local total = 0
    for _, name in ipairs(list(path)) do
        local p = fs.combine(path, name)
        if fs.getDrive(p) == "hdd" then
            if fs.isDir(p) then
                total = total + dirSize(list, p)
            else
                total = total + (fs.getSize(p) or 0)
            end
        end
    end
    return total
end

function kernel.disk(force)
    local t = os.clock()
    local age = diskAt and t - diskAt or math.huge
    if not diskInfo or age > 10 or (force and age > 1) then
        local cfg = type(config) == "table" and type(config.get) == "function" and config or nil
        local limit, standards = nil, false
        if cfg then
            local ok, v = pcall(cfg.get, "computerSpaceLimit")
            limit = ok and tonumber(v) or nil
            local ok2, s = pcall(cfg.get, "standardsMode")
            standards = ok2 and s == true
        end
        local okF, free = pcall(fs.getFreeSpace, "/")
        free = okF and tonumber(free) or nil
        local info
        if cfg and not standards then
            local ok, used = pcall(dirSize, (saved.fs and saved.fs.list) or fs.list, "")
            info = { used = ok and used or nil, limit = limit }
            if ok and limit then info.free = math.max(0, limit - used) end
        else
            local okC, cap = pcall(fs.getCapacity or function() return nil end, "/")
            cap = okC and tonumber(cap) or nil
            info = { used = (cap and free) and math.max(0, cap - free) or nil, limit = cap, free = free }
        end
        diskInfo, diskAt = info, t
    end
    return { used = diskInfo.used, limit = diskInfo.limit, free = diskInfo.free }
end

-- ---------------------------------------------------------------------
-- Start i zatrzymanie jadra
-- ---------------------------------------------------------------------

-- mode: "exit" (powrot do CraftOS), "reboot", "shutdown"
function kernel.shutdown(mode)
    mode = mode or "exit"
    if mode ~= "reboot" and mode ~= "shutdown" and not isRoot() then
        return false, "Wyjscie do CraftOS wymaga uprawnien roota"
    end
    exitMode = mode
    log("info", "Zamykanie systemu (%s)", exitMode)
    running = false
end

function kernel.panic(msg, trace)
    if not isRoot() then return false end
    panicMsg = tostring(msg)
    panicTrace = trace
    running = false
end

function kernel.isRunning() return running end

-- ---------------------------------------------------------------------
-- API: sudo
-- ---------------------------------------------------------------------

-- Czy biezacy uzytkownik podal niedawno haslo roota (5 minut)?
function kernel.sudoValid()
    if isRoot() then return true end
    local t = sudoCache[whoami()]
    return t ~= nil and os.clock() - t < SUDO_TIMEOUT
end

--[[ Wykonuje fn(...) z uprawnieniami roota, jesli haslo roota jest poprawne
     (albo podano je niedawno - wtedy password moze byc nil). Zwraca true
     i wyniki fn, albo nil i komunikat. Bledy fn sa przekazywane dalej. ]]
function kernel.sudo(password, fn, ...)
    argCheck(2, fn, "function")
    if not current then return true, fn(...) end
    local user = whoami()
    if user ~= "root" and not kernel.sudoValid() then
        if not (authFn and password and authFn("root", password)) then
            log("warn", "Nieudane sudo uzytkownika %s (proces %d)", user, current.pid)
            return nil, "Nieprawidlowe haslo roota"
        end
        sudoCache[user] = os.clock()
        log("info", "sudo: %s (proces %d)", user, current.pid)
    end
    local p = current
    local old = p.user
    p.user = "root"
    local res = table.pack(pcall(fn, ...))
    p.user = old
    if not res[1] then error(res[2], 0) end
    return true, table.unpack(res, 2, res.n)
end

--[[ Wykonuje fn(...) jako inny uzytkownik (jak "su"). Root nie podaje
     hasla; pozostali musza znac haslo docelowego konta. ]]
function kernel.runAs(user, password, fn, ...)
    argCheck(1, user, "string")
    argCheck(3, fn, "function")
    if user == "root" then return kernel.sudo(password, fn, ...) end
    if not current then return true, fn(...) end
    if not isRoot() and not (authFn and password and authFn(user, password)) then
        log("warn", "Nieudane su %s -> %s (proces %d)", whoami(), user, current.pid)
        return nil, "Nieprawidlowe haslo"
    end
    local p = current
    local old = p.user
    p.user = user
    local res = table.pack(pcall(fn, ...))
    p.user = old
    if not res[1] then error(res[2], 0) end
    return true, table.unpack(res, 2, res.n)
end

-- Zapomina haslo podane do sudo (np. przy wylogowaniu).
function kernel.sudoForget(user)
    sudoCache[user or whoami()] = nil
end

-- Rejestruje funkcje wywolywana przy zamykaniu systemu (przed panika
-- i przed oddaniem ekranu CraftOS-owi), np. przywrocenie trybu tekstowego.
function kernel.atExit(fn)
    argCheck(1, fn, "function")
    if not isRoot() then return false end
    exitHooks[#exitHooks + 1] = fn
end

-- Straznik systemu plikow: kazda operacja sprawdzana jest polityka
-- uprawnien dla uzytkownika biezacego procesu.
local function installFsGuard()
    if not fsPolicy then return end
    local raw = {}
    for _, k in ipairs { "open", "delete", "move", "copy", "makeDir", "list", "isReadOnly", "find" } do
        raw[k] = fs[k]
    end
    saved.fs = raw
    local function allowed(path, op)
        if type(path) ~= "string" then return true end -- blad zglosi oryginalna funkcja
        local user = whoami()
        if user == "root" then return true end
        return fsPolicy(user, fs.combine(path, ""), op)
    end
    local function denied(path) return "/" .. fs.combine(path, "") .. ": Access denied" end
    fs.open = function(path, mode)
        local op = (type(mode) == "string" and mode:find("[wa+]")) and "write" or "read"
        if not allowed(path, op) then return nil, denied(path) end
        return raw.open(path, mode)
    end
    fs.delete = function(path)
        if not allowed(path, "write") then error(denied(path), 2) end
        return raw.delete(path)
    end
    fs.makeDir = function(path)
        if not allowed(path, "write") then error(denied(path), 2) end
        return raw.makeDir(path)
    end
    fs.move = function(a, b)
        if not allowed(a, "write") then error(denied(a), 2) end
        if not allowed(b, "write") then error(denied(b), 2) end
        return raw.move(a, b)
    end
    fs.copy = function(a, b)
        if not allowed(a, "read") then error(denied(a), 2) end
        if not allowed(b, "write") then error(denied(b), 2) end
        return raw.copy(a, b)
    end
    -- katalog bez prawa odczytu wyglada na pusty (nie wywraca np. podpowiedzi shella)
    fs.list = function(path)
        if not allowed(path, "read") then return {} end
        return raw.list(path)
    end
    fs.isReadOnly = function(path)
        if not allowed(path, "write") then return true end
        return raw.isReadOnly(path)
    end
    fs.find = function(pattern)
        local out = {}
        for _, p in ipairs(raw.find(pattern)) do
            if allowed(p, "read") then out[#out + 1] = p end
        end
        return out
    end
end

local function removeFsGuard()
    if not saved.fs then return end
    for k, f in pairs(saved.fs) do fs[k] = f end
    saved.fs = nil
end

local function installHooks()
    -- term.native() zwraca terminal procesu (np. jego okno), a nie caly
    -- ekran - programy, ktore robia term.redirect(term.native()), zostaja
    -- w swoim oknie zamiast rysowac po pulpicie.
    saved.termNative = term.native
    term.native = function()
        if current and current.native then return current.native end
        return saved.termNative()
    end
    saved.startTimer, saved.cancelTimer = os.startTimer, os.cancelTimer
    saved.setAlarm, saved.cancelAlarm = os.setAlarm, os.cancelAlarm
    -- Timer "nalezy" do procesu, ktory go utworzyl - tylko on dostanie zdarzenie.
    os.startTimer = function(t)
        local id = saved.startTimer(t)
        if current then timerOwner[id] = current.pid end
        return id
    end
    os.cancelTimer = function(id)
        timerOwner[id] = nil
        return saved.cancelTimer(id)
    end
    os.setAlarm = function(t)
        local id = saved.setAlarm(t)
        if current then alarmOwner[id] = current.pid end
        return id
    end
    os.cancelAlarm = function(id)
        alarmOwner[id] = nil
        return saved.cancelAlarm(id)
    end
    -- Zdarzenia z os.queueEvent od zwyklego uzytkownika trafiaja tylko do
    -- jego wlasnych procesow (nie da sie podrobic klawiatury, IPC itp.
    -- dla pulpitu ani dla procesow innych uzytkownikow).
    saved.queueEvent = os.queueEvent
    os.queueEvent = function(name, ...)
        if current and current.user ~= "root" then
            if type(name) ~= "string" then error("bad argument #1 (string expected)", 2) end
            local user = current.user
            for i = 1, #pidList do
                local p = procs[pidList[i]]
                if p and p.user == user then post(p.pid, name, ...) end
            end
            return
        end
        return saved.queueEvent(name, ...)
    end
    -- metatablica napisow tylko do odczytu (inaczej przez
    -- getmetatable("").__index dalo sie podmienic funkcje string dla roota)
    local smt = getmetatable("")
    if type(smt) == "table" and rawget(smt, "__metatable") == nil then
        saved.stringMeta = smt
        smt.__metatable = false
    end
    installFsGuard()
end

local function removeHooks()
    removeFsGuard()
    if saved.stringMeta then
        saved.stringMeta.__metatable = nil
        saved.stringMeta = nil
    end
    os.queueEvent = saved.queueEvent
    term.native = saved.termNative
    os.startTimer, os.cancelTimer = saved.startTimer, saved.cancelTimer
    os.setAlarm, os.cancelAlarm = saved.setAlarm, saved.cancelAlarm
end

local function panicScreen()
    local t = consoleTerm
    local w, h = t.getSize()
    t.setBackgroundColor(colors.blue)
    t.setTextColor(colors.white)
    t.clear()
    t.setCursorBlink(false)
    local y = 2
    local function line(s, color)
        t.setTextColor(color or colors.white)
        s = tostring(s)
        repeat
            t.setCursorPos(2, y)
            t.write(s:sub(1, w - 2))
            s = s:sub(w - 1)
            y = y + 1
        until s == "" or y > h - 2
    end
    t.setBackgroundColor(colors.white)
    t.setTextColor(colors.blue)
    t.setCursorPos(2, y)
    t.write(" NexiOS - blad krytyczny ")
    t.setBackgroundColor(colors.blue)
    y = y + 2
    line(panicMsg, colors.yellow)
    y = y + 1
    if panicTrace and panicTrace ~= panicMsg then
        for l in tostring(panicTrace):gmatch("[^\n]+") do
            if y > h - 2 then break end
            line(l:gsub("\t", " "), colors.lightGray)
        end
    end
    t.setCursorPos(2, h)
    t.setTextColor(colors.white)
    t.write("Nacisnij dowolny klawisz, aby kontynuowac")
    -- tylko klawiatura: przypadkowe klikniecie nie zamknie ekranu bledu
    while true do
        local ev = os.pullEventRaw()
        if ev == "key" or ev == "terminate" then break end
    end
end

--[[ Uruchamia jadro. Funkcja wraca dopiero po zamknieciu systemu.
  opts.init     - funkcja procesu init (PID 1)
  opts.term     - terminal, ktory przejmuje system (domyslnie term.current())
  opts.auth     - funkcja(nazwa, haslo) -> bool do sprawdzania hasel (sudo)
  opts.fsPolicy - funkcja(uzytkownik, sciezka, op) -> bool (uprawnienia plikow) ]]
function kernel.boot(opts)
    argCheck(1, opts, "table")
    argCheck(1, opts.init, "function")
    if running then error("Jadro juz dziala", 2) end

    consoleTerm = opts.term or term.current()
    authFn, fsPolicy = opts.auth, opts.fsPolicy
    sudoCache = {}
    bootClock = os.clock()
    running = true
    exitMode = "exit"
    panicMsg, panicTrace = nil, nil
    installHooks()
    log("info", "NexiOS, jadro %s - start", kernel.version)

    kernel.spawn { fn = opts.init, name = "init", term = consoleTerm, critical = true, parent = 0, user = "root" }

    -- Petla jadra dziala we wlasnej korutynie, zeby w razie bledu miec
    -- pelny slad stosu do ekranu paniki.
    local co = coroutine.create(mainLoop)
    local res = table.pack(coroutine.resume(co))
    while coroutine.status(co) ~= "dead" do
        local ev = table.pack(coroutine.yield(res[2]))
        res = table.pack(coroutine.resume(co, table.unpack(ev, 1, ev.n)))
    end
    if not res[1] then
        panicMsg = "Blad jadra: " .. tostring(res[2])
        panicTrace = debug and debug.traceback and debug.traceback(co, tostring(res[2])) or nil
    end
    running = false

    -- Sprzatanie: daj procesom szanse na zamkniecie, potem usun reszte.
    for i = 1, #pidList do
        local p = procs[pidList[i]]
        if p and p.pid ~= 1 then post(p.pid, "terminate") end
    end
    pcall(runRound)
    for i = #pidList, 1, -1 do
        local p = procs[pidList[i]]
        if p then p.status = "dead" end
    end
    procs, pidList, services, timerOwner, alarmOwner, watchers, waiters = {}, {}, {}, {}, {}, {}, {}
    inputServer, displayServer, current = nil, nil, nil
    for i = #exitHooks, 1, -1 do pcall(exitHooks[i]) end
    exitHooks = {}
    removeHooks()

    term.redirect(consoleTerm)
    if panicMsg then panicScreen() end
    consoleTerm.setBackgroundColor(colors.black)
    consoleTerm.setTextColor(colors.white)
    consoleTerm.setCursorBlink(true)
    consoleTerm.clear()
    consoleTerm.setCursorPos(1, 1)
    return exitMode, panicMsg
end

return kernel
