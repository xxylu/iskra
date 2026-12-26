-- Iskra OS - userdel: usuwa konto (tylko root)
--   userdel [-r] <nazwa>    -r usuwa tez katalog domowy
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local kernel, users = iskra.kernel, iskra.users
local args = { ... }
local wipe = false
if args[1] == "-r" then
    wipe = true
    table.remove(args, 1)
end
local name = args[1]
if not name then
    print("Uzycie: userdel [-r] <nazwa>")
    return
end
if kernel.whoami() ~= "root" then
    printError("Tylko root moze usuwac konta (uzyj: sudo userdel " .. name .. ")")
    return
end
for _, s in ipairs(iskra.gui.sessions()) do
    if s.user == name then
        printError(name .. " jest zalogowany")
        return
    end
end
local ok, err = users.remove(name)
if not ok then
    printError(err)
    return
end
if wipe then users.removeHome(name) end
print("Usunieto konto " .. name .. (wipe and " razem z plikami" or ""))
