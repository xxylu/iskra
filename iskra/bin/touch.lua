-- NexiOS - touch: tworzy puste pliki albo odswieza date zmiany istniejacych
--   touch [-c] plik...
--   -c  nie tworzy brakujacych plikow
--   Przyklady: touch notatka.txt   touch a.txt b.txt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "cam", long = { ["no-create"] = "c" } })
if not o then return U.exit() end
if #args == 0 then
    U.err("brak nazwy pliku")
    U.hint()
    return U.exit()
end
for _, a in ipairs(args) do
    local p = U.path(a)
    if fs.isDir(p) then
        -- katalog: nic do zrobienia (CraftOS nie zmienia jego daty)
    elseif fs.exists(p) then
        -- nowa data zmiany: zapis tej samej zawartosci
        local s = U.read(p)
        if s and #s <= 1048576 then
            local ok, e = U.write(p, s)
            if not ok then U.err("nie mozna zmienic '" .. a .. "': " .. e) end
        end
    elseif not o.c then
        local ok, e = U.write(p, "")
        if not ok then U.err("nie mozna utworzyc '" .. a .. "': " .. e) end
    end
end
U.exit()
