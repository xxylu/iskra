-- NexiOS - sort: sortuje linie
--   sort [-r] [-n] [-u] [-f] [-b] [-k N[,M]] [-t ZNAK] [-o PLIK] [plik...]
--   -r  odwrotnie            -n  liczbowo             -u  bez powtorzen
--   -f  bez rozrozniania wielkosci liter              -b  pomija spacje na poczatku
--   -k N    wedlug pola N (az do konca linii), -k N,M - pol od N do M
--   -t ZNAK separator pol (domyslnie spacje)          -o PLIK  wynik do pliku
--   Przyklady: sort imiona.txt   sort -rn wyniki.txt   ls -l | sort -k2 -n   sort -t, -k2 dane.csv
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "rnufbs", values = "kto",
    long = {
        reverse = "r", ["numeric-sort"] = "n", unique = "u", ["ignore-case"] = "f",
        ["ignore-leading-blanks"] = "b", key = "k", ["field-separator"] = "t", output = "o", stable = "s",
    },
})
if not o then return U.exit() end
local k1, k2
if o.k then
    local a, b = o.k:match("^(%d+)[%a]*,?(%d*)")
    k1, k2 = tonumber(a), tonumber(b)
    if not k1 or k1 < 1 then
        U.err("niepoprawne pole '" .. o.k .. "'")
        return U.exit()
    end
end
if o.t and #o.t ~= 1 then
    U.err("separator musi byc jednym znakiem")
    return U.exit()
end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local lines = {}
for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then for _, l in ipairs(U.lines(s)) do lines[#lines + 1] = l end end
end

-- pola linii (separator albo ciagi spacji)
local function fields(l)
    local t = {}
    if o.t then
        for f in (l .. o.t):gmatch("(.-)" .. o.t:gsub("%p", "%%%0")) do t[#t + 1] = f end
    else
        for f in l:gmatch("%S+") do t[#t + 1] = f end
    end
    return t
end
local function key(l)
    local s = l
    if k1 then
        local f = fields(l)
        local last = k2 or #f
        local part = {}
        for i = k1, math.min(last, #f) do part[#part + 1] = f[i] end
        s = table.concat(part, o.t or " ")
    end
    if o.b then s = s:gsub("^%s+", "") end
    if o.f then s = s:lower() end
    return s
end
local function num(s) return tonumber(s:match("^%s*([%-+]?%d*%.?%d+)")) or 0 end

local items = {}
for i, l in ipairs(lines) do
    local k = key(l)
    items[i] = { line = l, key = k, num = o.n and num(k) or 0, i = i }
end
table.sort(items, function(a, b)
    local less, more
    if o.n and a.num ~= b.num then
        less = a.num < b.num
    elseif a.key ~= b.key then
        less = a.key < b.key
    elseif not o.s and not o.u and a.line ~= b.line then
        less = a.line < b.line
    else
        return a.i < b.i
    end
    more = not less
    if o.r then return more end
    return less
end)

local out = {}
local prev
for _, it in ipairs(items) do
    local same = prev ~= nil and ((o.n and it.num == prev.num) or (not o.n and it.key == prev.key))
    if not (o.u and same) then out[#out + 1] = it.line end
    prev = it
end
if o.o then
    local ok, e = U.write(U.path(o.o), #out > 0 and (table.concat(out, "\n") .. "\n") or "")
    if not ok then U.err(o.o .. ": " .. e) end
else
    for _, l in ipairs(out) do print(l) end
end
U.exit()
