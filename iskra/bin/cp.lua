-- NexiOS - cp: kopiuje pliki i katalogi
--   cp [-r] [-n] [-v] zrodlo cel           cp [-r] [-n] [-v] zrodlo... katalog
--   -r, -R  kopiuje katalogi z cala zawartoscia
--   -n      nie nadpisuje istniejacych plikow      -v  wypisuje, co kopiuje
--   -f, -a  dla zgodnosci (-a dziala jak -r)
--   Istniejacy plik docelowy jest nadpisywany. Program CraftOS: copy.
--   Przyklady: cp a.txt b.txt   cp -r projekt kopia   cp *.lua ~/Pulpit
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "rRnvfai",
    long = { recursive = "r", ["no-clobber"] = "n", verbose = "v", force = "f", archive = "a" },
})
if not o then return U.exit() end
local rec = o.r or o.R or o.a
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

local function copyTree(src, dst)
    if fs.isDir(src) then
        if fs.exists(dst) and not fs.isDir(dst) then
            U.err("nie mozna nadpisac pliku '/" .. dst .. "' katalogiem")
            return
        end
        if not fs.exists(dst) then fs.makeDir(dst) end
        local names = fs.list(src)
        table.sort(names)
        for _, n in ipairs(names) do copyTree(fs.combine(src, n), fs.combine(dst, n)) end
    else
        if fs.exists(dst) then
            if fs.isDir(dst) then
                U.err("nie mozna nadpisac katalogu '/" .. dst .. "' plikiem")
                return
            end
            if o.n then return end
            fs.delete(dst)
        end
        fs.copy(src, dst)
        if o.v then print("'/" .. src .. "' -> '/" .. dst .. "'") end
    end
end

for _, s in ipairs(srcs) do
    if not fs.exists(s.path) then
        U.err("'" .. s.name .. "': nie ma takiego pliku ani katalogu")
    else
        local target = intoDir and fs.combine(dest, fs.getName(s.path)) or dest
        if fs.isDir(s.path) and not rec then
            U.err("pomijam katalog '" .. s.name .. "' (kopiowanie katalogu: cp -r)")
        elseif target == s.path then
            U.err("'" .. s.name .. "' i '" .. destArg .. "' to ten sam plik")
        elseif fs.isDir(s.path) and under(target, s.path) then
            U.err("nie mozna skopiowac katalogu '" .. s.name .. "' do niego samego")
        else
            local ok, e = pcall(copyTree, s.path, target)
            if not ok then U.err(U.fsErr(e)) end
        end
    end
end
U.exit()
