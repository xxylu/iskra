-- NexiOS - date: data i godzina
--   date [-u] [+FORMAT]
--   -u  czas UTC
--   +FORMAT  wlasny format: %Y rok, %m miesiac, %d dzien, %H godzina, %M minuta, %S sekunda,
--            %A dzien tygodnia, %B miesiac (slownie), %j dzien roku, %s sekundy od 1970
--   Przyklady: date   date +%H:%M   date "+%Y-%m-%d"
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local args = { ... }
local utc, fmt = false, nil
for _, a in ipairs(args) do
    if a == "-u" or a == "--utc" then
        utc = true
    elseif a == "--help" then
        return U.help()
    elseif a:sub(1, 1) == "+" then
        fmt = a:sub(2)
    else
        U.err("nieznany argument '" .. a .. "' (format: date +FORMAT)")
        return U.exit()
    end
end
local DAYS = { "niedziela", "poniedzialek", "wtorek", "sroda", "czwartek", "piatek", "sobota" }
local MONTHS = { "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
    "wrzesnia", "pazdziernika", "listopada", "grudnia" }
local now = math.floor(os.epoch("utc") / 1000)
local pre = utc and "!" or ""
local t = os.date(pre .. "*t", now)
if not fmt then
    print(("%s, %d %s %d, %s%s"):format(DAYS[t.wday], t.day, MONTHS[t.month], t.year,
        os.date(pre .. "%H:%M:%S", now), utc and " UTC" or ""))
    return
end
fmt = fmt:gsub("%%([AaBbs%%])", function(c)
    if c == "A" then return DAYS[t.wday] end
    if c == "a" then return DAYS[t.wday]:sub(1, 3) end
    if c == "B" then return MONTHS[t.month] end
    if c == "b" then return MONTHS[t.month]:sub(1, 3) end
    if c == "s" then return tostring(now) end
    return "%%"
end)
print(os.date(pre .. fmt, now))
