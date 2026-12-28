-- NexiOS - tree: drzewo katalogow
--   tree [-a] [-d] [-L N] [-F] [sciezka...]
--   -a  takze ukryte pliki     -d  tylko katalogi     -L N  najwyzej N poziomow
--   -F  "/" po nazwach katalogow
--   Przyklady: tree   tree -L 2 /iskra   tree -d ~
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { flags = "adF", values = "L", long = { all = "a", classify = "F" } })
if not o then return U.exit() end
local depthMax = math.huge
if o.L then
    depthMax = U.number(o.L, "poziomow")
    if not depthMax or depthMax < 1 then
        U.err("-L: poziom musi byc liczba od 1")
        return U.exit()
    end
end
if #args == 0 then args = { "." } end

local dirs, files = 0, 0
local function walk(path, indent, depth)
    local names = {}
    for _, n in ipairs(fs.list(path)) do
        local p = fs.combine(path, n)
        if (o.a or n:sub(1, 1) ~= ".") and (not o.d or fs.isDir(p)) then names[#names + 1] = n end
    end
    table.sort(names, function(a, b)
        if a:lower() ~= b:lower() then return a:lower() < b:lower() end
        return a < b
    end)
    for k, n in ipairs(names) do
        local p = fs.combine(path, n)
        local last = k == #names
        local isDir = fs.isDir(p)
        write(indent .. (last and "`-- " or "|-- "))
        U.color(isDir and colors.green or nil)
        write(n .. ((o.F and isDir) and "/" or ""))
        U.color()
        print()
        if isDir then
            dirs = dirs + 1
            if depth < depthMax then walk(p, indent .. (last and "    " or "|   "), depth + 1) end
        else
            files = files + 1
        end
    end
end

for k, a in ipairs(args) do
    local p = U.path(a)
    if not fs.isDir(p) then
        U.err(a .. ": " .. (fs.exists(p) and "nie jest katalogiem" or "nie ma takiego katalogu"))
    else
        if k > 1 then print() end
        U.color(colors.green)
        print(a)
        U.color()
        walk(p, "", 1)
    end
end
print()
local summary = dirs .. " " .. U.plural(dirs, "katalog", "katalogi", "katalogow")
if not o.d then summary = summary .. ", " .. files .. " " .. U.plural(files, "plik", "pliki", "plikow") end
print(summary)
U.exit()
