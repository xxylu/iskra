-- NexiOS - dirname: katalog, w ktorym lezy plik
--   dirname sciezka...
--   Przyklad: dirname /home/jan/notatki.txt   ->   /home/jan
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
if #args == 0 then
    U.err("brak sciezki")
    U.hint()
    return U.exit()
end
for _, p in ipairs(args) do
    local s = p:gsub("/+$", "")
    local d
    if s == "" then
        d = p:sub(1, 1) == "/" and "/" or "."
    elseif not s:find("/", 1, true) then
        d = "."
    else
        d = s:gsub("/[^/]*$", ""):gsub("/+$", "")
        if d == "" then d = "/" end
    end
    print(d)
end
U.exit()
