-- NexiOS - uniq: pomija powtarzajace sie kolejne linie (zwykle po sort)
--   uniq [-c] [-d] [-u] [-i] [plik...]
--   -c  liczba powtorzen przed kazda linia      -d  tylko linie, ktore sie powtarzaja
--   -u  tylko linie, ktore sie nie powtarzaja   -i  bez rozrozniania wielkosci liter
--   Przyklady: sort slowa.txt | uniq   sort slowa.txt | uniq -c | sort -rn
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "cdui",
    long = { count = "c", repeated = "d", unique = "u", ["ignore-case"] = "i" },
})
if not o then return U.exit() end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local lines = {}
for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then for _, l in ipairs(U.lines(s)) do lines[#lines + 1] = l end end
end

local function same(a, b)
    if o.i then return a:lower() == b:lower() end
    return a == b
end
local function emit(line, n)
    if (o.d and n < 2) or (o.u and n > 1) then return end
    if o.c then print(("%7d %s"):format(n, line)) else print(line) end
end
local cur, n = nil, 0
for _, l in ipairs(lines) do
    if cur ~= nil and same(cur, l) then
        n = n + 1
    else
        if cur ~= nil then emit(cur, n) end
        cur, n = l, 1
    end
end
if cur ~= nil then emit(cur, n) end
U.exit()
