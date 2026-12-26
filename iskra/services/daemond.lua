--[[
  Iskra OS - usluga "daemond": demony, czyli programy dzialajace w tle
  (odpowiednik demonow i systemctl z Linuksa)

  Demon to zwykly program Lua w folderze:
    /iskra/daemons/<nazwa>.lua       - demon systemowy (dziala jako root,
                                       wlaczony startuje razem z systemem)
    ~/.iskra/daemons/<nazwa>.lua     - demon uzytkownika (dziala jako on,
                                       wlaczony startuje po zalogowaniu)

  Demon nie ma okna. To, co wypisze (print, write, printError), trafia do
  dziennika: /iskra/var/log/<nazwa>.log albo ~/.iskra/log/<nazwa>.log.
  Gdy demon zakonczy sie bledem, jest uruchamiany ponownie (najwyzej 5 razy
  na minute - potem stan "awaria").

  Sterowanie: polecenie "daemon" w terminalu (IPC do tej uslugi).
]]

kernel.register("daemond")
kernel.watch()

local users = iskra.users
local ROOT = iskra.root                      -- "/iskra"
local LOG_LINES = 200
local MAX_RESTARTS = 5

local daemons = {}   -- "uzytkownik:nazwa" -> demon
local byPid = {}     -- PID -> demon
local timers = {}    -- id timera -> funkcja

local function key(user, name) return user .. ":" .. name end

local function dirFor(user)
    if user == "root" then return fs.combine(ROOT, "daemons") end
    return fs.combine(users.home(user), ".iskra/daemons")
end

local function cfgFor(user)
    if user == "root" then return fs.combine(ROOT, "etc/daemons") end
    return fs.combine(users.home(user), ".iskra/daemons.cfg")
end

local function logPath(d)
    if d.user == "root" then return fs.combine(ROOT, "var/log/" .. d.name .. ".log") end
    return fs.combine(users.home(d.user), ".iskra/log/" .. d.name .. ".log")
end

local function after(seconds, fn)
    timers[os.startTimer(seconds)] = fn
end

-- Lista wlaczonych demonow (autostart): plik z tabela nazw.
local function readEnabled(user)
    local h = fs.open(cfgFor(user), "r")
    if not h then return {} end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    local set = {}
    if type(data) == "table" then
        for _, name in ipairs(data) do if type(name) == "string" then set[name] = true end end
    end
    return set
end

local function writeEnabled(user)
    local list = {}
    for _, d in pairs(daemons) do
        if d.user == user and d.enabled then list[#list + 1] = d.name end
    end
    table.sort(list)
    local path = cfgFor(user)
    if not fs.isDir(fs.getDir(path)) then fs.makeDir(fs.getDir(path)) end
    local h = fs.open(path, "w")
    h.write(textutils.serialize(list))
    h.close()
end

-- Odswieza liste demonow uzytkownika na podstawie plikow w jego folderze.
local function scan(user)
    local dir = dirFor(user)
    local enabled = readEnabled(user)
    local seen = {}
    if fs.isDir(dir) then
        for _, file in ipairs(fs.list(dir)) do
            local name = file:match("^(.+)%.lua$")
            local path = fs.combine(dir, file)
            if name and not fs.isDir(path) then
                local k = key(user, name)
                local d = daemons[k]
                if not d then
                    d = { name = name, user = user, state = "zatrzymany", log = {}, restarts = {} }
                    daemons[k] = d
                end
                d.path = path
                d.enabled = enabled[name] == true
                seen[k] = true
            end
        end
    end
    for k, d in pairs(daemons) do
        if d.user == user and not seen[k] and not d.pid then daemons[k] = nil end
    end
end

local function addLog(d, text)
    for line in (tostring(text) .. "\n"):gmatch("(.-)\n") do
        d.log[#d.log + 1] = os.date("%H:%M:%S ") .. line
    end
    while #d.log > LOG_LINES do table.remove(d.log, 1) end
    d.dirty = true
end

local function flushLogs()
    for _, d in pairs(daemons) do
        if d.dirty then
            d.dirty = false
            pcall(function()
                local path = logPath(d)
                if not fs.isDir(fs.getDir(path)) then fs.makeDir(fs.getDir(path)) end
                local h = fs.open(path, "w")
                h.write(table.concat(d.log, "\n") .. "\n")
                h.close()
            end)
        end
    end
end

local function start(d)
    if d.pid and kernel.exists(d.pid) then return false, "Demon " .. d.name .. " juz dziala" end
    if not fs.exists(d.path) then return false, "Brak pliku " .. d.path end
    -- wyjscie programu trafia do dziennika (IPC z procesu demona do tej uslugi)
    local function out(prefix, ...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        kernel.send("daemond", "log", prefix .. table.concat(parts, "\t"))
    end
    local env = {
        print = function(...) out("", ...) end,
        write = function(s) out("", s) end,
        printError = function(...) out("BLAD: ", ...) end,
        daemon = { name = d.name, log = function(...) out("", ...) end },
    }
    local pid, err = kernel.spawn {
        path = "/" .. d.path, name = d.name, user = d.user, env = env, service = true, parent = kernel.getpid(),
    }
    if not pid then
        d.state = "awaria"
        addLog(d, "nie mozna uruchomic: " .. tostring(err))
        return false, err
    end
    d.pid, d.wanted, d.state, d.started = pid, true, "dziala", os.clock()
    byPid[pid] = d
    addLog(d, "uruchomiono (PID " .. pid .. ")")
    return true
end

local function stop(d)
    d.wanted = false
    if not (d.pid and kernel.exists(d.pid)) then
        d.state = "zatrzymany"
        return true
    end
    local pid = d.pid
    kernel.kill(pid)                       -- "terminate": demon moze posprzatac
    after(3, function()
        if kernel.exists(pid) then kernel.kill(pid, true) end
    end)
    return true
end

local function onExit(pid, ok, err)
    local d = byPid[pid]
    if not d then return end
    byPid[pid] = nil
    d.pid = nil
    if ok or not d.wanted then
        addLog(d, d.wanted and "zakonczyl dzialanie" or "zatrzymano")
        d.state = "zatrzymany"
        d.wanted = false
        return
    end
    addLog(d, "blad: " .. tostring(err))
    local now = os.clock()
    local recent = {}
    for _, t in ipairs(d.restarts) do if now - t < 60 then recent[#recent + 1] = t end end
    recent[#recent + 1] = now
    d.restarts = recent
    if #recent > MAX_RESTARTS then
        d.state, d.wanted = "awaria", false
        addLog(d, "zbyt wiele awarii - demon zatrzymany")
        return
    end
    d.state = "restart"
    after(2, function()
        if d.wanted and not d.pid then start(d) end
    end)
end

local function startEnabled(user)
    scan(user)
    for _, d in pairs(daemons) do
        if d.user == user and d.enabled and not d.pid then start(d) end
    end
end

local function info(d, system)
    return {
        name = d.name, user = d.user, state = d.state, pid = d.pid, enabled = d.enabled,
        system = system, uptime = d.pid and (os.clock() - d.started) or nil, path = d.path,
    }
end

-- Zadania od polecenia "daemon". Wlasciciel demona = uzytkownik nadawcy
-- (root - demony systemowe, np. przez "sudo daemon ...").
local function handle(from, id, cmd, name)
    local p = kernel.info(from)
    if not p then return end
    local owner = p.user
    local function reply(ok, data) kernel.send(from, "daemond", id, ok, data) end

    if cmd == "list" then
        scan(owner)
        if owner ~= "root" then scan("root") end
        local out = {}
        for _, d in pairs(daemons) do
            if d.user == owner or d.user == "root" then out[#out + 1] = info(d, d.user ~= owner) end
        end
        table.sort(out, function(a, b)
            if a.system ~= b.system then return not a.system end
            return a.name < b.name
        end)
        return reply(true, out)
    end
    if type(name) ~= "string" or name == "" then return reply(false, "Podaj nazwe demona") end
    scan(owner)
    local d = daemons[key(owner, name)]
    if not d then
        if owner ~= "root" and daemons[key("root", name)] then
            return reply(false, name .. " to demon systemowy - uzyj: sudo daemon " .. cmd .. " " .. name)
        end
        return reply(false, "Nie ma demona " .. name .. " (" .. dirFor(owner) .. "/" .. name .. ".lua)")
    end
    if cmd == "start" then
        local ok, err = start(d)
        return reply(ok, err)
    elseif cmd == "stop" then
        return reply(stop(d))
    elseif cmd == "restart" then
        stop(d)
        after(0.5, function() start(d) end)
        return reply(true)
    elseif cmd == "enable" or cmd == "disable" then
        d.enabled = cmd == "enable"
        local ok, err = pcall(writeEnabled, owner)
        return reply(ok, not ok and tostring(err) or nil)
    elseif cmd == "status" then
        local i = info(d, false)
        local tail = {}
        for k = math.max(1, #d.log - 7), #d.log do tail[#tail + 1] = d.log[k] end
        i.log = tail
        return reply(true, i)
    elseif cmd == "log" then
        return reply(true, d.log)
    end
    return reply(false, "Nieznane polecenie: " .. tostring(cmd))
end

-- start systemu: wlaczone demony systemowe
startEnabled("root")
local flushTimer = os.startTimer(2)

while true do
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if name == "ipc" then
        local from, kind = ev[2], ev[3]
        if kind == "req" then
            handle(from, ev[4], ev[5], ev[6])
        elseif kind == "log" then
            local d = byPid[from]
            if d then addLog(d, ev[4]) end
        end
    elseif name == "iskra_session" then
        -- logowanie / wylogowanie (zdarzenie od pulpitu - zwykly uzytkownik
        -- nie moze wyslac zdarzenia procesowi roota)
        local kind, user = ev[2], ev[3]
        if type(user) == "string" then
            if kind == "login" then
                startEnabled(user)
            elseif kind == "logout" then
                for _, d in pairs(daemons) do
                    if d.user == user then stop(d) end
                end
            end
        end
    elseif name == "process_exit" then
        onExit(ev[2], ev[3], ev[4])
    elseif name == "timer" then
        if ev[2] == flushTimer then
            flushTimer = os.startTimer(2)
            flushLogs()
        elseif timers[ev[2]] then
            local fn = timers[ev[2]]
            timers[ev[2]] = nil
            fn()
        end
    end
end
