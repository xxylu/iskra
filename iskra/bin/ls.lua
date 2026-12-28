-- NexiOS - ls: zawartosc katalogow
--   ls [-a] [-l] [-h] [-1] [-R] [-d] [-F] [-t] [-S] [-r] [sciezka...]
--   -a, -A  takze ukryte pliki (z kropka na poczatku)
--   -l  szczegoly: rodzaj i prawa (d - katalog, r - odczyt, w - zapis), rozmiar, data zmiany
--   -h  rozmiary jak 1.5K, 12M      -1  jedna nazwa na linie      -R  takze podkatalogi
--   -d  sam katalog, bez zawartosci      -F  "/" po nazwach katalogow
--   -t  od najnowszych    -S  od najwiekszych    -r  w odwrotnej kolejnosci
--   Katalogi sa zielone. Program CraftOS: list.
--   Przyklady: ls   ls -la   ls -lh ~/Pulpit   ls *.lua   ls -R /iskra/bin
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "aAlh1RdFtSrC",
    long = {
        all = "a", ["almost-all"] = "A", ["human-readable"] = "h", recursive = "R",
        directory = "d", classify = "F", reverse = "r",
    },
})
if not o then return U.exit() end
local hidden = o.a or o.A or settings.get("list.show_hidden")
local detail = o.l or o.t or o.S

local function entry(name, path)
    local e = { name = name, path = path, dir = fs.isDir(path) }
    if detail then
        e.size = 0
        if not e.dir then
            local ok, s = pcall(fs.getSize, path)
            e.size = ok and s or 0
        end
        e.mtime = U.mtime(path)
        e.ro = fs.isReadOnly(path)
    end
    return e
end

local function sorted(list)
    table.sort(list, function(a, b)
        if o.t and (a.mtime or 0) ~= (b.mtime or 0) then return (a.mtime or 0) > (b.mtime or 0) end
        if o.S and a.size ~= b.size then return a.size > b.size end
        local x, y = a.name:lower(), b.name:lower()
        if x ~= y then return x < y end
        return a.name < b.name
    end)
    if o.r then
        local n = #list
        for i = 1, math.floor(n / 2) do list[i], list[n + 1 - i] = list[n + 1 - i], list[i] end
    end
    return list
end

local function label(e) return e.name .. ((o.F and e.dir) and "/" or "") end

local function show(list)
    if #list == 0 then return end
    if o.l then
        local rows, w = {}, { 0, 0, 0 }
        for _, e in ipairs(list) do
            local r = {
                (e.dir and "d" or "-") .. "r" .. (e.ro and "-" or "w"),
                e.dir and "-" or U.size(e.size, o.h),
                U.date(e.mtime),
            }
            for i = 1, 3 do w[i] = math.max(w[i], #r[i]) end
            rows[#rows + 1] = r
        end
        for k, e in ipairs(list) do
            local r = rows[k]
            write(r[1] .. (" "):rep(w[1] - #r[1] + 1) .. (" "):rep(w[2] - #r[2]) .. r[2] .. " "
                .. r[3] .. (" "):rep(w[3] - #r[3] + 1))
            U.color(e.dir and colors.green or nil)
            write(label(e))
            U.color()
            print()
        end
    elseif o["1"] or U.piped then
        for _, e in ipairs(list) do
            U.color(e.dir and colors.green or nil)
            write(label(e))
            U.color()
            print()
        end
    else
        local names = {}
        for i, e in ipairs(list) do names[i] = label(e) end
        U.columns(names, function(i) return list[i].dir and colors.green or nil end)
    end
end

local function contents(t)
    local ok, names = pcall(fs.list, t.path)
    if not ok then
        U.err("nie mozna otworzyc katalogu '" .. t.name .. "': " .. U.fsErr(names))
        return {}
    end
    local list = {}
    for _, n in ipairs(names) do
        if hidden or n:sub(1, 1) ~= "." then list[#list + 1] = entry(n, fs.combine(t.path, n)) end
    end
    return sorted(list)
end

local targets = #args == 0 and { { name = ".", path = shell.dir() } } or U.expand(args)
local files, dirs = {}, {}
for _, t in ipairs(targets) do
    if not fs.exists(t.path) then
        U.err("nie ma dostepu do '" .. t.name .. "': nie ma takiego pliku ani katalogu")
    elseif fs.isDir(t.path) and not o.d then
        dirs[#dirs + 1] = t
    else
        files[#files + 1] = entry(t.name, t.path)
    end
end

show(sorted(files))
local headers = #files + #dirs > 1 or o.R
local first = #files == 0
local function listDir(t)
    if headers then
        if not first then print() end
        U.color(colors.yellow)
        print(t.name .. ":")
        U.color()
    end
    first = false
    local list = contents(t)
    show(list)
    if o.R then
        for _, e in ipairs(list) do
            if e.dir then
                local base = t.name:gsub("/+$", "")
                listDir({ name = (base == "" and "/" or (base .. "/")) .. e.name, path = e.path })
            end
        end
    end
end
table.sort(dirs, function(a, b) return a.name:lower() < b.name:lower() end)
for _, t in ipairs(dirs) do listDir(t) end
U.exit()
