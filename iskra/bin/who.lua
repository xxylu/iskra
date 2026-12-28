-- NexiOS - who: zalogowani uzytkownicy
--   who       (wszystkie konta: users, ty: whoami)
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o = U.parse({ ... }, {})
if not o then return U.exit() end
local rows = {}
for _, s in ipairs(iskra.gui.sessions()) do
    rows[#rows + 1] = { s.user, "pulpit", s.active and "(aktywna sesja)" or "(w tle)" }
end
if #rows == 0 then
    print("Nikt nie jest zalogowany")
else
    U.table(rows)
end
