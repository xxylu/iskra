-- NexiOS - sleep: czeka podany czas
--   sleep CZAS...     CZAS: liczba sekund albo z jednostka s, m, h (np. 2, 0.5, 1m)
--   Przyklady: sleep 2   sleep 1m && echo minela minuta
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
if #args == 0 then
    U.err("brak czasu")
    U.hint()
    return U.exit()
end
local total = 0
local MUL = { [""] = 1, s = 1, m = 60, h = 3600, d = 86400 }
for _, a in ipairs(args) do
    local n, unit = a:match("^(%d*%.?%d+)([smhd]?)$")
    if not n then
        U.err("niepoprawny czas '" .. a .. "'")
        return U.exit()
    end
    total = total + tonumber(n) * MUL[unit]
end
os.sleep(total)
