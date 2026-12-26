-- Iskra OS - daemon: zarzadzanie demonami (programami w tle), jak systemctl
--   daemon [list]                lista demonow i ich stan
--   daemon start|stop|restart <nazwa>
--   daemon enable|disable <nazwa>   autostart (systemowe: przy starcie
--                                   systemu, uzytkownika: po zalogowaniu)
--   daemon status <nazwa>        stan i ostatnie wpisy dziennika
--   daemon log <nazwa>           caly dziennik
-- Demony systemowe (/iskra/daemons) wymagaja sudo: sudo daemon start ...
-- Wlasne demony: ~/.iskra/daemons/<nazwa>.lua (bez roota).
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end
local kernel = iskra.kernel
local args = { ... }
local cmd, name = args[1] or "list", args[2]

local function call(c, n)
    local id = math.random(1, 2 ^ 30)
    if not kernel.send("daemond", "req", id, c, n) then
        return false, "Usluga daemond nie dziala"
    end
    local deadline = os.clock() + 5
    while os.clock() < deadline do
        local from, kind, rid, ok, data = kernel.receive(deadline - os.clock())
        if not from then break end
        if kind == "daemond" and rid == id then return ok, data end
    end
    return false, "Brak odpowiedzi od daemond"
end

local function fmtTime(sec)
    sec = math.floor(sec or 0)
    if sec < 60 then return sec .. " s" end
    if sec < 3600 then return math.floor(sec / 60) .. " min" end
    return ("%d h %d min"):format(math.floor(sec / 3600), math.floor(sec / 60) % 60)
end

local COLORS = { dziala = colors.lime, awaria = colors.red, restart = colors.orange }

local function stateColor(state) return COLORS[state] or colors.lightGray end

if cmd == "list" then
    local ok, list = call("list")
    if not ok then printError(list) return end
    if #list == 0 then
        print("Brak demonow. Wlasny: ~/.iskra/daemons/<nazwa>.lua")
        return
    end
    for _, d in ipairs(list) do
        term.setTextColor(d.system and colors.lightBlue or colors.white)
        write(("%-16s"):format(d.name:sub(1, 16)))
        term.setTextColor(stateColor(d.state))
        write(("%-11s"):format(d.state .. (d.pid and (" " .. d.pid) or "")))
        term.setTextColor(colors.gray)
        print((d.enabled and "auto " or "") .. (d.system and "system" or ""))
    end
    term.setTextColor(colors.white)
elseif cmd == "status" or cmd == "log" then
    local ok, data = call(cmd, name)
    if not ok then printError(data) return end
    if cmd == "log" then
        for _, l in ipairs(data) do print(l) end
        return
    end
    term.setTextColor(colors.white)
    write(data.name .. ": ")
    term.setTextColor(stateColor(data.state))
    print(data.state .. (data.pid and (" (PID " .. data.pid .. ", " .. fmtTime(data.uptime) .. ")") or ""))
    term.setTextColor(colors.lightGray)
    print("plik: /" .. data.path .. (data.enabled and ", autostart" or ""))
    for _, l in ipairs(data.log) do print(l) end
    term.setTextColor(colors.white)
elseif cmd == "start" or cmd == "stop" or cmd == "restart" or cmd == "enable" or cmd == "disable" then
    local ok, err = call(cmd, name)
    if ok then
        local done = { start = "uruchomiony", stop = "zatrzymany", restart = "uruchomiony ponownie",
            enable = "wlaczony do autostartu", disable = "wylaczony z autostartu" }
        print("Demon " .. tostring(name) .. ": " .. done[cmd])
    else
        printError(err)
    end
else
    print("Uzycie: daemon [list|start|stop|restart|enable|disable|status|log] [nazwa]")
end
