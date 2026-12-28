-- NexiOS - tee: kopiuje dane z potoku na ekran i do plikow
--   polecenie | tee [-a] plik...
--   -a  dopisuje na koncu plikow (zamiast nadpisywac)
--   Przyklady: ls -l | tee lista.txt   ps | tee -a log.txt | grep shell
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, { flags = "a", long = { append = "a" } })
if not o then return U.exit() end
if not U.hasInput() then
    U.err("brak danych z potoku (np. ls | tee lista.txt)")
    U.hint()
    return U.exit()
end
local lines = U.inputLines()
local text = #lines > 0 and (table.concat(lines, "\n") .. "\n") or ""
for _, f in ipairs(files) do
    local ok, e = U.write(U.path(f), text, o.a)
    if not ok then U.err(f .. ": " .. e) end
end
for _, l in ipairs(lines) do print(l) end
U.exit()
