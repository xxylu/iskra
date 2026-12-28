-- NexiOS - wc: liczba linii, slow i bajtow
--   wc [-l] [-w] [-c] [-m] [-L] [plik...]
--   -l  linie     -w  slowa     -c  bajty     -m  znaki (UTF-8)     -L  najdluzsza linia
--   Bez opcji: linie, slowa i bajty; przy kilku plikach na koncu suma.
--   Przyklady: wc notatki.txt   ls | wc -l   wc -l *.lua
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "lwcmL",
    long = { lines = "l", words = "w", bytes = "c", chars = "m", ["max-line-length"] = "L" },
})
if not o then return U.exit() end
if not (o.l or o.w or o.c or o.m or o.L) then o.l, o.w, o.c = true, true, true end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local function chars(s) return #s - select(2, s:gsub("[\128-\191]", "")) end

local rows, total = {}, { 0, 0, 0, 0, 0 }
for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        local longest = 0
        for _, l in ipairs(U.lines(s)) do longest = math.max(longest, chars(l)) end
        local v = { select(2, s:gsub("\n", "")), select(2, s:gsub("%S+", "")), chars(s), #s, longest }
        for i = 1, 4 do total[i] = total[i] + v[i] end
        total[5] = math.max(total[5], longest)
        rows[#rows + 1] = { v = v, name = not src.stdin and src.name or nil }
    end
end
if #rows > 1 then rows[#rows + 1] = { v = total, name = "razem" } end

local pick = {}
if o.l then pick[#pick + 1] = 1 end
if o.w then pick[#pick + 1] = 2 end
if o.m then pick[#pick + 1] = 3 end
if o.c then pick[#pick + 1] = 4 end
if o.L then pick[#pick + 1] = 5 end
local width = 1
if #pick > 1 or #rows > 1 then
    for _, r in ipairs(rows) do
        for _, i in ipairs(pick) do width = math.max(width, #tostring(r.v[i])) end
    end
end
for _, r in ipairs(rows) do
    local parts = {}
    for _, i in ipairs(pick) do parts[#parts + 1] = ("%" .. width .. "d"):format(r.v[i]) end
    if r.name then parts[#parts + 1] = r.name end
    print(table.concat(parts, " "))
end
U.exit()
