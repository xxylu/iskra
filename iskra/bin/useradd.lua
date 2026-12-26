-- Iskra OS - useradd: nowe konto (tylko root, np. sudo useradd ola)
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local kernel, users = iskra.kernel, iskra.users
local name = ...
if not name then
    print("Uzycie: useradd <nazwa>   (jako root: sudo useradd <nazwa>)")
    return
end
if kernel.whoami() ~= "root" then
    printError("Tylko root moze dodawac konta (uzyj: sudo useradd " .. name .. ")")
    return
end
local ok, err = users.validName(name)
if not ok then
    printError(err)
    return
end
if users.exists(name) then
    printError("Konto " .. name .. " juz istnieje")
    return
end

term.setTextColor(colors.yellow)
write("Haslo dla " .. name .. ": ")
term.setTextColor(colors.white)
local pw = read("*")
term.setTextColor(colors.yellow)
write("Powtorz haslo: ")
term.setTextColor(colors.white)
if read("*") ~= pw then
    printError("Hasla sie roznia")
    return
end
ok, err = users.add(name, pw)
if ok then
    print("Dodano konto " .. name .. " (katalog " .. users.home(name) .. ")")
else
    printError(err)
end
