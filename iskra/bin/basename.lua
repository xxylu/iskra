-- NexiOS - basename: nazwa pliku bez katalogow (i bez podanego zakonczenia)
--   basename sciezka [zakonczenie]      basename -a sciezka...      -s ZAK  usuwa zakonczenie ZAK
--   Przyklad: basename /home/jan/notatki.txt .txt   ->   notatki
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "a", values = "s", long = { multiple = "a", suffix = "s" } })
if not o then return U.exit() end
if #args == 0 then
    U.err("brak sciezki")
    U.hint()
    return U.exit()
end
local suffix = o.s
local names = args
if not (o.a or o.s) then
    if #args > 2 then
        U.err("za duzo argumentow (kilka sciezek: basename -a)")
        return U.exit()
    end
    suffix = args[2]
    names = { args[1] }
end
for _, p in ipairs(names) do
    local s = p:gsub("/+$", "")
    local name
    if s == "" then
        name = p:sub(1, 1) == "/" and "/" or ""
    else
        name = s:match("([^/]*)$")
        if suffix and suffix ~= "" and name ~= suffix and name:sub(-#suffix) == suffix then
            name = name:sub(1, -#suffix - 1)
        end
    end
    print(name)
end
U.exit()
