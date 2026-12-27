--[[
  Iskra OS - proces init (PID 1)

  Pierwszy proces systemu:
    1. pokazuje ekran startowy z dziennikiem uruchamiania,
    2. przygotowuje katalogi (/tmp, /home) i sprawdza konta uzytkownikow,
    3. uruchamia uslugi w tle (lista ponizej),
    4. uruchamia pulpit (menedzer okien z ekranem logowania),
    5. pilnuje pulpitu: jesli sie wysypie albo zostanie zabity, uruchamia
       go ponownie (3 awarie w ciagu 30 s = panika jadra).
]]

-- Uslugi uruchamiane przy starcie (sciezki wzgledem katalogu systemu).
local SERVICES = {
    { name = "devmon", path = "services/devmon.lua" },
    { name = "daemond", path = "services/daemond.lua" }, -- demony (polecenie "daemon")
}

return function(ctx)
    local kernel, wm = ctx.kernel, ctx.wm
    local w, h = term.getSize()

    term.setBackgroundColor(colors.black)
    term.setCursorBlink(false)
    term.clear()

    local function center(y, text, color)
        term.setCursorPos(math.max(1, math.floor((w - #text) / 2) + 1), y)
        term.setTextColor(color)
        term.write(text)
    end
    local top = math.max(1, math.floor(h / 2) - 5)
    center(top, "\\ | /", colors.orange)
    center(top + 1, "-- \4 --", colors.yellow)
    center(top + 2, "/ | \\", colors.orange)
    center(top + 4, "Iskra OS " .. ctx.version, colors.white)

    local y = top + 6
    local x = math.max(1, math.floor((w - 30) / 2))
    local function status(ok, msg)
        if y > h then return end
        term.setCursorPos(x, y)
        if ok == "info" then
            term.setTextColor(colors.yellow)
            term.write("[INFO] ")
        else
            term.setTextColor(ok and colors.lime or colors.red)
            term.write(ok and "[ OK ] " or "[BLAD] ")
        end
        term.setTextColor(colors.lightGray)
        term.write(msg:sub(1, w - x - 7))
        y = y + 1
        sleep(0.1)
    end

    status(true, "Jadro " .. kernel.version .. " uruchomione")
    for _, dir in ipairs { "tmp", "home" } do
        if not fs.isDir(dir) then fs.makeDir(dir) end
    end
    local accounts = #ctx.users.list()
    if accounts > 0 then
        status(true, "Konta uzytkownikow: " .. accounts)
    else
        status("info", "Brak kont - pierwsze uruchomienie")
    end
    for _, svc in ipairs(SERVICES) do
        local pid, err = kernel.spawn {
            path = fs.combine(ctx.root, svc.path), name = svc.name, service = true,
            env = { kernel = kernel, gui = wm.api },
        }
        if pid then
            status(true, "Usluga " .. svc.name .. " (PID " .. pid .. ")")
        else
            status(false, svc.name .. ": " .. tostring(err))
        end
    end

    local function startDesktop()
        return kernel.spawn { fn = wm.run, name = "pulpit", critical = true }
    end
    status(true, "Uruchamianie pulpitu...")
    sleep(0.5) -- chwila na przeczytanie dziennika startu
    local desktop = startDesktop()

    -- Nadzor nad pulpitem.
    local crashes = {}
    while true do
        local ev, pid, ok, err = os.pullEventRaw()
        if ev == "process_exit" and pid == desktop and kernel.isRunning() then
            if not ok then -- awaria (a nie zwykle zabicie przez uzytkownika)
                local t = os.clock()
                crashes[#crashes + 1] = t
                while crashes[1] and t - crashes[1] > 30 do table.remove(crashes, 1) end
                if #crashes >= 3 then
                    kernel.panic("Pulpit ulegl awarii 3 razy w ciagu 30 sekund", err)
                    return
                end
            end
            kernel.log("warn", "Pulpit zakonczyl dzialanie (%s) - restart", tostring(err or "zabity"))
            desktop = startDesktop()
            wm.notify(ok and "Pulpit został uruchomiony ponownie" or ("Pulpit uległ awarii i został uruchomiony ponownie: " .. tostring(err)), "warn")
        end
    end
end
