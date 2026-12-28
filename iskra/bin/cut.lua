-- NexiOS - cut: wybrane pola albo znaki z kazdej linii
--   cut -f LISTA [-d ZNAK] [-s] [plik...]     pola (domyslnie oddzielone tabulatorem)
--   cut -c LISTA [plik...]                    znaki (-b - bajty)
--   LISTA: 1,3  2-4  3- (do konca)  -2 (od poczatku)
--   -d ZNAK  separator pol     -s  pomija linie bez separatora
--   --output-delimiter=TEKST   separator w wyniku
--   Przyklady: echo a,b,c | cut -d, -f2   ls -l | cut -c1-3   cut -d" " -f1,3 dane.txt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "s", values = "fcbdO",
    long = {
        fields = "f", characters = "c", bytes = "b", delimiter = "d",
        ["only-delimited"] = "s", ["output-delimiter"] = "O",
    },
})
if not o then return U.exit() end
local list = o.f or o.c or o.b
if not list then
    U.err("podaj pola (-f) albo znaki (-c)")
    U.hint()
    return U.exit()
end
local ranges = {}
for part in list:gmatch("[^,]+") do
    local a, dash, b = part:match("^(%d*)(%-?)(%d*)$")
    if not a or (a == "" and b == "") then
        U.err("niepoprawna lista '" .. list .. "'")
        return U.exit()
    end
    local lo = tonumber(a) or 1
    local hi = dash == "" and lo or (tonumber(b) or math.huge)
    ranges[#ranges + 1] = { lo, hi }
end
local function wanted(i)
    for _, r in ipairs(ranges) do
        if i >= r[1] and i <= r[2] then return true end
    end
    return false
end
local delim = o.d or "\t"
if o.f and #delim ~= 1 then
    U.err("separator musi byc jednym znakiem")
    return U.exit()
end
local outDelim = o.O or delim
local srcs = U.sources(files)
if not srcs then return U.exit() end

for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        for _, l in ipairs(U.lines(s)) do
            if o.f then
                if not l:find(delim, 1, true) then
                    if not o.s then print(l) end
                else
                    local out, i = {}, 0
                    for f in (l .. delim):gmatch("(.-)" .. delim:gsub("%p", "%%%0")) do
                        i = i + 1
                        if wanted(i) then out[#out + 1] = f end
                    end
                    print(table.concat(out, outDelim))
                end
            else
                local out = {}
                for i = 1, #l do
                    if wanted(i) then out[#out + 1] = l:sub(i, i) end
                end
                print(table.concat(out))
            end
        end
    end
end
U.exit()
