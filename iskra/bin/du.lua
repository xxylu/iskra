-- NexiOS - du: miejsce zajete przez pliki i katalogi
--   du [-s] [-h] [-a] [-c] [-b] [-d N] [sciezka...]
--   -s  tylko suma dla kazdej sciezki       -a  takze pojedyncze pliki
--   -h  rozmiary jak 1.5K, 12M              -b  w bajtach (domyslnie w KiB)
--   -c  na koncu suma wszystkiego           -d N  podkatalogi najwyzej N poziomow nizej
--   Przyklady: du -sh ~   du -h -d 1 /iskra   du -a projekt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "shacbk", values = "d",
    long = { summarize = "s", ["human-readable"] = "h", all = "a", total = "c", bytes = "b", ["max-depth"] = "d" },
})
if not o then return U.exit() end
local maxd = math.huge
if o.s then maxd = 0 end
if o.d then
    maxd = U.number(o.d, "poziomow")
    if not maxd then return U.exit() end
end
if #args == 0 then args = { "." } end

local function fmt(n)
    if o.b then return tostring(n) end
    if o.h then return U.size(n, true) end
    return tostring(math.ceil(n / 1024))
end
local function out(n, shown) print(fmt(n) .. "\t" .. shown) end

local function walk(path, shown, depth)
    if not fs.isDir(path) then
        local ok, s = pcall(fs.getSize, path)
        s = ok and s or 0
        if o.a and depth <= maxd and depth > 0 then out(s, shown) end
        return s
    end
    local total = 0
    local names = fs.list(path)
    table.sort(names)
    local base = shown:sub(-1) == "/" and shown or (shown .. "/")
    for _, n in ipairs(names) do total = total + walk(fs.combine(path, n), base .. n, depth + 1) end
    if depth <= maxd then out(total, shown) end
    return total
end

local all = 0
for _, s in ipairs(U.expand(args)) do
    if not fs.exists(s.path) then
        U.err("'" .. s.name .. "': nie ma takiego pliku ani katalogu")
    else
        local n = walk(s.path, s.name, 0)
        if not fs.isDir(s.path) then out(n, s.name) end
        all = all + n
    end
end
if o.c then out(all, "razem") end
U.exit()
