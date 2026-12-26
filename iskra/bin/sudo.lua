-- Iskra OS - sudo: wykonuje polecenie z uprawnieniami roota
--   sudo <polecenie> [argumenty]   np. sudo edit /startup.lua
-- Haslo roota jest pamietane przez 5 minut (dla tego uzytkownika).
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local args = { ... }
if #args == 0 then
    print("Uzycie: sudo <polecenie> [argumenty]")
    print("Wykonuje polecenie jako root (po podaniu hasla roota).")
    return
end

local kernel = iskra.kernel
local password
if not kernel.sudoValid() then
    term.setTextColor(colors.yellow)
    write("[sudo] haslo roota: ")
    term.setTextColor(colors.white)
    password = read("*")
end

local ok, res = kernel.sudo(password, function()
    return shell.run(table.unpack(args))
end)
if ok == nil then
    printError(res)
elseif res == false then
    -- shell juz wypisal blad programu
end
