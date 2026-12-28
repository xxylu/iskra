-- NexiOS - rmdir: usuwa puste katalogi
--   rmdir [-p] [-v] katalog...
--   -p  usuwa tez katalogi nadrzedne, jesli zostaja puste     -v  wypisuje usuniete
--   Katalog z zawartoscia usuwa: rm -r katalog
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "pv", long = { parents = "p", verbose = "v" } })
if not o then return U.exit() end
if #args == 0 then
    U.err("brak nazwy katalogu")
    U.hint()
    return U.exit()
end
local function remove(p, shown)
    if not fs.exists(p) then
        U.err("nie mozna usunac '" .. shown .. "': nie ma takiego katalogu")
    elseif not fs.isDir(p) then
        U.err("nie mozna usunac '" .. shown .. "': nie jest katalogiem")
    elseif #fs.list(p) > 0 then
        U.err("nie mozna usunac '" .. shown .. "': katalog nie jest pusty")
    else
        local ok, e = pcall(fs.delete, p)
        if not ok then
            U.err("nie mozna usunac '" .. shown .. "': " .. U.fsErr(e))
            return false
        end
        if o.v then print("usunieto katalog '" .. shown .. "'") end
        return true
    end
    return false
end
for _, a in ipairs(args) do
    local p = U.path(a)
    if remove(p, a) and o.p then
        local parent = fs.getDir(p)
        while parent ~= "" and fs.isDir(parent) and #fs.list(parent) == 0 do
            if not remove(parent, "/" .. parent) then break end
            parent = fs.getDir(parent)
        end
    end
end
U.exit()
