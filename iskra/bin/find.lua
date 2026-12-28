-- NexiOS - find: szuka plikow i katalogow
--   find [sciezka...] [-name WZORZEC] [-iname WZORZEC] [-type f|d] [-maxdepth N] [-mindepth N] [-empty]
--   -name   nazwa pasujaca do wzorca (* ? [abc]); -iname - bez rozrozniania wielkosci liter
--   -path   cala sciezka pasujaca do wzorca      -type f - tylko pliki, d - tylko katalogi
--   -empty  puste pliki i katalogi               -maxdepth N / -mindepth N - glebokosc (0 - sama sciezka)
--   Bez sciezki - biezacy katalog. Wzorzec w cudzyslowie, np. -name "*.lua".
--   Przyklady: find . -name "*.lua"   find ~ -type d   find / -iname "*notat*"   find . -empty
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local args = { ... }
local starts, tests = {}, {}
local mindepth, maxdepth = 0, math.huge
local i = 1
while i <= #args and args[i]:sub(1, 1) ~= "-" do
    starts[#starts + 1] = args[i]
    i = i + 1
end

-- wzorzec powloki (* ? [abc] [!abc]) -> wzorzec Lua
local function glob(p, lower)
    local out = { "^" }
    local k = 1
    while k <= #p do
        local c = p:sub(k, k)
        if c == "*" then
            out[#out + 1] = ".*"
        elseif c == "?" then
            out[#out + 1] = "."
        elseif c == "[" and p:find("]", k + 2, true) then
            local j = p:find("]", k + 2, true)
            local body = p:sub(k + 1, j - 1):gsub("^!", "^"):gsub("%%", "%%%%")
            out[#out + 1] = "[" .. (lower and body:lower() or body) .. "]"
            k = j
        else
            if lower then c = c:lower() end
            out[#out + 1] = c:match("%p") and ("%" .. c) or c
        end
        k = k + 1
    end
    out[#out + 1] = "$"
    return table.concat(out)
end

while i <= #args do
    local a, v = args[i], args[i + 1]
    local function need()
        if v == nil then
            U.err("brak wartosci po " .. a)
            return false
        end
        i = i + 1
        return true
    end
    if a == "--help" or a == "-help" then
        return U.help()
    elseif a == "-name" or a == "-iname" then
        if not need() then return U.exit() end
        local pat, low = glob(v, a == "-iname"), a == "-iname"
        tests[#tests + 1] = function(e) return (low and e.name:lower() or e.name):find(pat) ~= nil end
    elseif a == "-path" or a == "-ipath" then
        if not need() then return U.exit() end
        local pat, low = glob(v, a == "-ipath"), a == "-ipath"
        tests[#tests + 1] = function(e) return (low and e.shown:lower() or e.shown):find(pat) ~= nil end
    elseif a == "-type" then
        if not need() then return U.exit() end
        if v ~= "f" and v ~= "d" then
            U.err("-type: dozwolone f (plik) albo d (katalog)")
            return U.exit()
        end
        tests[#tests + 1] = function(e) return e.dir == (v == "d") end
    elseif a == "-maxdepth" or a == "-mindepth" then
        if not need() then return U.exit() end
        local n = tonumber(v)
        if not n or n < 0 then
            U.err(a .. ": niepoprawna liczba '" .. v .. "'")
            return U.exit()
        end
        if a == "-maxdepth" then maxdepth = n else mindepth = n end
    elseif a == "-empty" then
        tests[#tests + 1] = function(e)
            if e.dir then return #fs.list(e.path) == 0 end
            return fs.getSize(e.path) == 0
        end
    elseif a == "-print" then
        -- domyslnie
    else
        U.err("nieznany warunek " .. a)
        U.hint()
        return U.exit()
    end
    i = i + 1
end
if #starts == 0 then starts = { "." } end

local function walk(path, shown, depth)
    local e = { path = path, shown = shown, dir = fs.isDir(path) }
    e.name = depth == 0 and (shown:match("([^/]+)/*$") or shown) or fs.getName(path)
    if depth >= mindepth then
        local ok = true
        for _, t in ipairs(tests) do
            if not t(e) then
                ok = false
                break
            end
        end
        if ok then print(shown) end
    end
    if e.dir and depth < maxdepth then
        local names = fs.list(path)
        table.sort(names)
        local base = shown:sub(-1) == "/" and shown or (shown .. "/")
        for _, n in ipairs(names) do walk(fs.combine(path, n), base .. n, depth + 1) end
    end
end

for _, s in ipairs(starts) do
    local p = U.path(s)
    if not fs.exists(p) then
        U.err("'" .. s .. "': nie ma takiego pliku ani katalogu")
    else
        walk(p, s, 0)
    end
end
U.exit()
