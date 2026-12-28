-- NexiOS - uptime: jak dlugo dziala system
--   uptime [-p] [-s]
--   -p  tylko czas dzialania      -s  od kiedy system dziala (data i godzina)
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o = U.parse({ ... }, { flags = "ps", long = { pretty = "p", since = "s" } })
if not o then return U.exit() end
local up = math.floor(iskra.kernel.uptime and iskra.kernel.uptime() or os.clock())
if o.s then
    print(os.date("%Y-%m-%d %H:%M:%S", math.floor(os.epoch("utc") / 1000) - up))
    return
end
local d, h, m = math.floor(up / 86400), math.floor(up % 86400 / 3600), math.floor(up % 3600 / 60)
local parts = {}
if d > 0 then parts[#parts + 1] = d .. " " .. (d == 1 and "dzien" or "dni") end
if h > 0 then parts[#parts + 1] = h .. " godz." end
if m > 0 or #parts == 0 then
    parts[#parts + 1] = (up < 60 and #parts == 0) and (up .. " s") or (m .. " min")
end
local span = table.concat(parts, " ")
if o.p then
    print("dziala " .. span)
    return
end
local users = #iskra.gui.sessions()
local procs = #iskra.kernel.list()
print(os.date("%H:%M:%S") .. "  dziala " .. span .. ",  " .. users .. " "
    .. U.plural(users, "uzytkownik", "uzytkownicy", "uzytkownikow") .. ",  " .. procs .. " "
    .. U.plural(procs, "proces", "procesy", "procesow"))
