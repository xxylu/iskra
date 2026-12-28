-- NexiOS - realpath: pelna sciezka (bez . i ..)
--   realpath [-e] sciezka...
--   -e  sciezka musi istniec
--   Przyklad: realpath ../Pulpit   ->   /home/jan/Pulpit
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "em", long = { ["canonicalize-existing"] = "e" } })
if not o then return U.exit() end
if #args == 0 then args = { "." } end
for _, a in ipairs(args) do
    local p = U.path(a)
    if o.e and not fs.exists(p) then
        U.err(a .. ": nie ma takiego pliku ani katalogu")
    else
        print("/" .. p)
    end
end
U.exit()
