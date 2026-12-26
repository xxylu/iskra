-- Iskra OS - passwd: zmiana hasla
--   passwd            - wlasne haslo (trzeba podac obecne)
--   passwd <konto>    - haslo innego konta (tylko root, np. sudo passwd jan)
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end

local kernel, users = iskra.kernel, iskra.users
local me = kernel.whoami()
local target = ... or me
if not users.exists(target) then
    printError("Nie ma konta " .. target)
    return
end
if target ~= me and me ~= "root" then
    printError("Tylko root moze zmieniac hasla innych kont (uzyj: sudo passwd " .. target .. ")")
    return
end

local function ask(prompt)
    term.setTextColor(colors.yellow)
    write(prompt)
    term.setTextColor(colors.white)
    return read("*")
end

local old
if me ~= "root" then old = ask("Obecne haslo: ") end
local new = ask("Nowe haslo: ")
if new == "" then
    printError("Haslo nie moze byc puste")
    return
end
if ask("Powtorz nowe haslo: ") ~= new then
    printError("Hasla sie roznia")
    return
end
local ok, err = users.setPassword(target, new, old)
if ok then
    print("Haslo konta " .. target .. " zostalo zmienione.")
else
    printError(err)
end
