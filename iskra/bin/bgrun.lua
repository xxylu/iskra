-- NexiOS - bgrun: uruchamia polecenie w tle (jak "polecenie &" w Linuksie)
--   bgrun <polecenie> [argumenty]   albo krocej:  polecenie argumenty &
-- Program dziala bez wlasnego okna; to, co wypisze, pojawia sie w tym
-- terminalu. Lista zadan: jobs, zatrzymanie: kill <pid>.
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w NexiOS.")
    return
end
local args = { ... }
if #args == 0 then
    print("Uzycie: bgrun <polecenie> [argumenty]  albo  polecenie &")
    return
end
local path = shell.resolveProgram(args[1])
if not path then
    printError("Nie ma programu: " .. args[1])
    return
end
local sh = shell
local name = fs.getName(path):gsub("%.lua$", "")
-- linia z potokiem (system/shline.lua): nazwa zadania - pierwsze polecenie
if name == "shline" and args[2] then
    local okP, P = pcall(dofile, "/" .. fs.combine(iskra.root, "lib/pipeline.lua"))
    if okP then name = P.label(P.decode(args[2])) end
end
local pid
pid = iskra.kernel.spawn {
    name = name, term = term.current(),
    fn = function()
        local ok = sh.execute(table.unpack(args))
        local old = term.getTextColor()
        term.setTextColor(colors.gray)
        print(("[%d] %s: %s"):format(pid, ok and "zakonczono" or "blad", name))
        term.setTextColor(old)
    end,
}
if pid then
    term.setTextColor(colors.gray)
    print(("[%d] %s"):format(pid, name))
    term.setTextColor(colors.white)
end
