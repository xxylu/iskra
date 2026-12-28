-- NexiOS - sudo: wykonuje polecenie z uprawnieniami roota
--   sudo <polecenie> [argumenty]   np. sudo edit /startup.lua
-- Haslo roota jest pamietane przez 5 minut (dla tego uzytkownika).
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w NexiOS.")
    return
end

local args = { ... }
if #args == 0 then
    print("Uzycie: sudo <polecenie> [argumenty]")
    print("Wykonuje polecenie jako root (po podaniu hasla roota).")
    return
end

local kernel = iskra.kernel
-- w potoku (lib/pipeline.lua): pytanie o haslo na ekranie, a polecenie
-- dostaje to samo wejscie i wyjscie co sudo
local pipe = __pipe
local password
if not kernel.sudoValid() then
    local prev = pipe and pipe.tty and term.redirect(pipe.tty)
    term.setTextColor(colors.yellow)
    if prev then term.write("[sudo] haslo roota: ") else write("[sudo] haslo roota: ") end
    term.setTextColor(colors.white)
    password = ((pipe and pipe.read) or read)("*")
    if prev then term.redirect(prev) end
end

local ok, res = kernel.sudo(password, function()
    if pipe and pipe.exec then return pipe.exec(args) == true end
    return shell.run(table.unpack(args))
end)
if ok == nil then
    printError(res)
elseif res == false then
    -- shell juz wypisal blad programu
end
