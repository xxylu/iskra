-- NexiOS - mkdir: tworzy katalogi
--   mkdir [-p] [-v] katalog...
--   -p  tworzy tez brakujace katalogi nadrzedne; bez bledu, gdy katalog juz jest
--   -v  wypisuje utworzone katalogi
--   Przyklady: mkdir projekt   mkdir -p a/b/c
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
for _, a in ipairs(args) do
    local p = U.path(a)
    local parent = fs.getDir(p)
    if fs.exists(p) then
        if not (o.p and fs.isDir(p)) then U.err("nie mozna utworzyc katalogu '" .. a .. "': plik juz istnieje") end
    elseif not o.p and parent ~= "" and not fs.isDir(parent) then
        U.err("nie mozna utworzyc katalogu '" .. a .. "': nie ma takiego katalogu nadrzednego")
    else
        local ok, e = pcall(fs.makeDir, p)
        if not ok then
            U.err("nie mozna utworzyc katalogu '" .. a .. "': " .. U.fsErr(e))
        elseif o.v then
            print("utworzono katalog '" .. a .. "'")
        end
    end
end
U.exit()
