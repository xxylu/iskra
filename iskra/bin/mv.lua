-- NexiOS - mv: przenosi pliki i katalogi albo zmienia ich nazwe
--   mv [-n] [-v] zrodlo cel           mv [-n] [-v] zrodlo... katalog
--   -n  nie nadpisuje istniejacych plikow     -v  wypisuje, co przenosi     -f  dla zgodnosci
--   Istniejacy plik docelowy jest nadpisywany, a pusty katalog - zastepowany.
--   Program CraftOS: move.   Przyklady: mv stary.txt nowy.txt   mv *.txt dokumenty/
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "nvfi",
    long = { ["no-clobber"] = "n", verbose = "v", force = "f" },
})
if not o then return U.exit() end
if #args < 2 then
    U.err(#args == 0 and "brak plikow" or ("brak celu po '" .. args[1] .. "'"))
    U.hint()
    return U.exit()
end
local destArg = table.remove(args)
local dest = U.path(destArg)
local srcs = U.expand(args)
local intoDir = fs.isDir(dest)
if #srcs > 1 and not intoDir then
    U.err("cel '" .. destArg .. "' nie jest katalogiem")
    return U.exit()
end

local function under(p, root) return root == "" or p == root or p:sub(1, #root + 1) == root .. "/" end

for _, s in ipairs(srcs) do
    local src = s.path
    if not fs.exists(src) then
        U.err("'" .. s.name .. "': nie ma takiego pliku ani katalogu")
    else
        local target = intoDir and fs.combine(dest, fs.getName(src)) or dest
        local srcDir = fs.isDir(src)
        local skip = false
        if target == src then
            U.err("'" .. s.name .. "' i '" .. destArg .. "' to ten sam plik")
            skip = true
        elseif srcDir and under(target, src) then
            U.err("nie mozna przeniesc katalogu '" .. s.name .. "' do niego samego")
            skip = true
        elseif fs.exists(target) then
            if fs.isDir(target) then
                if not srcDir then
                    U.err("nie mozna nadpisac katalogu '/" .. target .. "' plikiem")
                    skip = true
                elseif #fs.list(target) > 0 then
                    U.err("nie mozna przeniesc '" .. s.name .. "': katalog '/" .. target .. "' nie jest pusty")
                    skip = true
                end
            elseif srcDir then
                U.err("nie mozna nadpisac pliku '/" .. target .. "' katalogiem")
                skip = true
            elseif o.n then
                skip = true
            end
            if not skip then
                local ok, e = pcall(fs.delete, target)
                if not ok then
                    U.err(U.fsErr(e))
                    skip = true
                end
            end
        end
        if not skip then
            local ok, e = pcall(fs.move, src, target)
            if not ok then
                U.err(U.fsErr(e))
            elseif o.v then
                print("przeniesiono '/" .. src .. "' -> '/" .. target .. "'")
            end
        end
    end
end
U.exit()
