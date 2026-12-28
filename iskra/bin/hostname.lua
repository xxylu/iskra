-- NexiOS - hostname: nazwa komputera (etykieta CraftOS)
--   hostname           wypisuje nazwe
--   hostname NAZWA     zmienia nazwe (tylko root: sudo hostname NAZWA)
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
local name = args[1]
if not name then
    print(U.hostname())
    return
end
if iskra.kernel.whoami() ~= "root" then
    U.err("tylko root moze zmienic nazwe komputera (uzyj: sudo hostname " .. name .. ")")
    return U.exit()
end
local ok, e = pcall(os.setComputerLabel, name)
if not ok then U.err(U.fsErr(e)) end
U.exit()
