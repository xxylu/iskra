-- NexiOS - which: gdzie jest program polecenia
--   which polecenie...
--   Przyklad: which ls   ->   /iskra/bin/ls.lua
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "a" })
if not o then return U.exit() end
if #args == 0 then
    U.err("brak nazwy polecenia")
    U.hint()
    return U.exit()
end
local aliases = shell.aliases()
for _, a in ipairs(args) do
    local path = shell.resolveProgram(a)
    if aliases[a] then print(a .. ": alias do " .. aliases[a]) end
    if path then
        print("/" .. path)
    else
        U.ok = false
        printError(a .. ": nie znaleziono")
    end
end
U.exit()
