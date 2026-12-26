-- Iskra OS - kill: konczy procesy (wywolanie: kill [-9] <pid> [pid...])
--   bez -9: wysyla "terminate" (program moze posprzatac)
--   z -9:   natychmiast usuwa proces
-- Procesy innych uzytkownikow moze konczyc tylko root (sudo kill ...).
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local args = { ... }
local force = false
local pids = {}
for _, a in ipairs(args) do
    if a == "-9" or a == "-f" then
        force = true
    elseif tonumber(a) then
        pids[#pids + 1] = tonumber(a)
    else
        printError("Nieznany argument: " .. a)
        return
    end
end
if #pids == 0 then
    print("Uzycie: kill [-9] <pid> [pid...]")
    print("Lista procesow: ps")
    return
end

for _, pid in ipairs(pids) do
    local info = iskra.kernel.info(pid)
    local ok, err = iskra.kernel.kill(pid, force)
    if ok then
        print((force and "Zabito " or "Wyslano terminate do ") .. pid .. (info and (" (" .. info.name .. ")") or ""))
    else
        printError(err)
    end
end
