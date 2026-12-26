-- Iskra OS - jobs: zadania uruchomione w tle z tego terminala (polecenie &)
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end
local k = iskra.kernel
local me = k.getpid()
local n = 0
for _, p in ipairs(k.list()) do
    if p.parent == me and not p.windowed then
        n = n + 1
        print(("[%d] %-8s %s"):format(p.pid, p.statusLabel, p.name))
    end
end
if n == 0 then print("Brak zadan w tle (uruchom: polecenie &)") end
