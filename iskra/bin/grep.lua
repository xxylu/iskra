-- NexiOS - grep: linie pasujace do wzorca
--   grep [opcje] wzorzec [plik...]        grep [opcje] -e wzorzec [-e wzorzec...] [plik...]
--   -i  bez rozrozniania wielkosci liter    -v  linie, ktore NIE pasuja
--   -n  numery linii       -c  liczba pasujacych linii      -o  tylko pasujace fragmenty
--   -l  nazwy plikow z dopasowaniem         -L  nazwy plikow bez dopasowania
--   -w  cale slowa         -x  cale linie                   -q  nic nie wypisuje
--   -r  przeszukuje katalogi (bez pliku - biezacy katalog)
--   -H / -h  z nazwami plikow / bez nich    -s  bez bledow o brakujacych plikach
--   -F  wzorzec to zwykly tekst             -E  rozszerzone wyrazenia (jak egrep)
--   Wzorce: . [abc] [a-z] [^a] [[:digit:]] * ^ $ \< \> \d \w \s
--   oraz z -E: + ? | ( ) {n,m}  (bez -E: \+ \? \| \( \) \{n,m\}).
--   Wynik: sukces, gdy cos znaleziono.
--   Przyklady: grep -in blad log.txt   ls | grep lua   grep -rn "TODO" ~/projekt   grep -E "kot|pies" a.txt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "ivncolLwxqrRHhsFEG", multi = "e",
    long = {
        ["ignore-case"] = "i", ["invert-match"] = "v", ["line-number"] = "n", count = "c",
        ["only-matching"] = "o", ["files-with-matches"] = "l", ["files-without-match"] = "L",
        ["word-regexp"] = "w", ["line-regexp"] = "x", quiet = "q", silent = "q",
        recursive = "r", ["with-filename"] = "H", ["no-filename"] = "h", ["no-messages"] = "s",
        ["fixed-strings"] = "F", ["extended-regexp"] = "E", regexp = "e",
    },
})
if not o then return U.exit() end
local patterns = o.e
if not patterns then
    if #args == 0 then
        U.err("brak wzorca")
        U.hint()
        return U.exit()
    end
    patterns = { table.remove(args, 1) }
end
local icase, ext = o.i, o.E

-- ---------------------------------------------------------------------
-- Wyrazenie regularne -> lista wzorcow Lua (alternatywy)
-- ---------------------------------------------------------------------
local MAGIC = "^$()%.[]*+-?"
local function esc(c) return MAGIC:find(c, 1, true) and ("%" .. c) or c end
local function low(c) return icase and c:lower() or c end
local POSIX = {
    alpha = "%a", digit = "%d", alnum = "%w", space = "%s", upper = "%u", lower = "%l",
    punct = "%p", xdigit = "%x", cntrl = "%c", blank = " \t", print = "\32-\126", graph = "\33-\126",
}
local LIMIT = 256

local function compile(re)
    local i, n = 1, #re
    local parseAlt
    local function fail(msg) error({ msg = msg }, 0) end

    -- [...] -> klasa Lua
    local function bracket()
        local out = { "[" }
        i = i + 1
        if re:sub(i, i) == "^" then
            out[#out + 1] = "^"
            i = i + 1
        end
        local first = true
        while true do
            if i > n then fail("brak zamykajacego ]") end
            local c = re:sub(i, i)
            if c == "]" and not first then
                i = i + 1
                break
            end
            local cls = c == "[" and re:match("^%[:(%a+):%]", i)
            if cls then
                if not POSIX[cls] then fail("nieznana klasa [:" .. cls .. ":]") end
                out[#out + 1] = POSIX[cls]
                i = i + #cls + 4
            else
                if c == "%" or c == "]" or c == "[" then
                    out[#out + 1] = "%" .. c
                else
                    out[#out + 1] = low(c)
                end
                i = i + 1
            end
            first = false
        end
        out[#out + 1] = "]"
        return { k = "set", s = table.concat(out) }
    end

    local function atom()
        local c = re:sub(i, i)
        if c == "." then
            i = i + 1
            return { k = "set", s = "." }
        elseif c == "[" then
            return bracket()
        elseif c == "^" then
            i = i + 1
            return { k = "bol" }
        elseif c == "$" then
            i = i + 1
            return { k = "eol" }
        elseif c == "\\" then
            local d = re:sub(i + 1, i + 1)
            if d == "" then fail("wzorzec konczy sie znakiem \\") end
            i = i + 2
            if d == "d" then return { k = "set", s = "%d" } end
            if d == "D" then return { k = "set", s = "%D" } end
            if d == "w" then return { k = "set", s = "[%w_]" } end
            if d == "W" then return { k = "set", s = "[^%w_]" } end
            if d == "s" then return { k = "set", s = "%s" } end
            if d == "S" then return { k = "set", s = "%S" } end
            if d == "<" then return { k = "set", s = "%f[%w_]", zero = true } end
            if d == ">" then return { k = "set", s = "%f[^%w_]", zero = true } end
            if d == "b" then
                local nx = re:sub(i, i)
                return { k = "set", s = nx:match("[%w_]") and "%f[%w_]" or "%f[^%w_]", zero = true }
            end
            if not ext and d == "(" then return { k = "open" } end
            return { k = "lit", c = d }
        end
        i = i + 1
        if ext and c == "(" then return { k = "open" } end
        return { k = "lit", c = c }
    end

    -- kwantyfikator po elemencie: min, max (nil - bez ograniczenia)
    local function quant()
        local c = re:sub(i, i)
        local two = re:sub(i, i + 1)
        if c == "*" then
            i = i + 1
            return 0, nil
        end
        if (ext and c == "+") or (not ext and two == "\\+") then
            i = i + (ext and 1 or 2)
            return 1, nil
        end
        if (ext and c == "?") or (not ext and two == "\\?") then
            i = i + (ext and 1 or 2)
            return 0, 1
        end
        local open = ext and "{" or "\\{"
        if re:sub(i, i + #open - 1) == open then
            local close = ext and "}" or "\\}"
            local body, after = re:match("^([%d,]+)" .. (ext and "}" or "\\}") .. "()", i + #open)
            if not body then
                if ext then return nil end
                fail("niepoprawne " .. open .. close)
            end
            local a, comma, b = body:match("^(%d*)(,?)(%d*)$")
            if not a then fail("niepoprawne {" .. body .. "}") end
            local lo = tonumber(a) or 0
            local hi = comma == "" and lo or tonumber(b)
            i = after
            return lo, hi
        end
        return nil
    end

    local function isEnd()
        if i > n then return true end
        if ext then
            local c = re:sub(i, i)
            return c == "|" or c == ")"
        end
        local two = re:sub(i, i + 1)
        return two == "\\|" or two == "\\)"
    end

    local function seq()
        local items = {}
        while not isEnd() do
            local start = #items == 0
            local c = re:sub(i, i)
            local a
            if start and c == "*" then
                i = i + 1
                a = { k = "lit", c = "*" }
            else
                a = atom()
            end
            if a.k == "open" then
                local alt = parseAlt()
                local close = ext and ")" or "\\)"
                if re:sub(i, i + #close - 1) ~= close then fail("brak zamykajacego " .. close) end
                i = i + #close
                a = { k = "grp", alt = alt }
            end
            local lo, hi = quant()
            a.lo, a.hi = lo or 1, (lo == nil) and 1 or hi
            items[#items + 1] = a
        end
        return items
    end

    function parseAlt()
        local alts = { seq() }
        while i <= n do
            if ext and re:sub(i, i) == "|" then
                i = i + 1
            elseif not ext and re:sub(i, i + 1) == "\\|" then
                i = i + 2
            else
                break
            end
            alts[#alts + 1] = seq()
        end
        return alts
    end

    -- rozwiniecie do napisow (^ i $ jako znaczniki \2 i \1)
    local expandAlt
    local function cross(a, b)
        local out = {}
        for _, x in ipairs(a) do
            for _, y in ipairs(b) do
                out[#out + 1] = x .. y
                if #out > LIMIT then fail("wzorzec jest zbyt zlozony") end
            end
        end
        return out
    end
    local function render(it)
        if it.k == "bol" then return { "\2" } end
        if it.k == "eol" then return { "\1" } end
        if it.k == "grp" then
            local opts = expandAlt(it.alt)
            if it.lo == 1 and it.hi == 1 then return opts end
            if it.hi == nil then fail("powtarzanie grupy (...)*, (...)+ nie jest obslugiwane") end
            local all, cur = {}, { "" }
            for k = 0, it.hi do
                if k >= it.lo then for _, s in ipairs(cur) do all[#all + 1] = s end end
                if k < it.hi then cur = cross(cur, opts) end
            end
            return all
        end
        local base = it.k == "lit" and esc(low(it.c)) or it.s
        if it.zero then return { base } end
        if it.lo == 1 and it.hi == 1 then return { base } end
        if it.lo == 0 and it.hi == nil then return { base .. "*" } end
        if it.lo == 1 and it.hi == nil then return { base .. "+" } end
        if it.lo == 0 and it.hi == 1 then return { base .. "?" } end
        local s = base:rep(it.lo)
        if it.hi == nil then return { s .. base .. "*" } end
        return { s .. (base .. "?"):rep(it.hi - it.lo) }
    end
    function expandAlt(alts)
        local out = {}
        for _, items in ipairs(alts) do
            local cur = { "" }
            for _, it in ipairs(items) do cur = cross(cur, render(it)) end
            for _, s in ipairs(cur) do out[#out + 1] = s end
        end
        return out
    end

    local alts = parseAlt()
    if i <= n then fail("niepasujacy nawias") end
    local out = {}
    for _, s in ipairs(expandAlt(alts)) do
        -- ^ tylko na poczatku, $ tylko na koncu (inaczej nic nie pasuje)
        local body = s
        local bol = body:sub(1, 1) == "\2"
        if bol then body = body:sub(2) end
        local eol = body:sub(-1) == "\1"
        if eol then body = body:sub(1, -2) end
        if not body:find("[\1\2]") then
            out[#out + 1] = (bol and "^" or "") .. body .. (eol and "$" or "")
        end
    end
    return out
end

local function fixed(p)
    return (low(p):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

local pats = {}
for _, p in ipairs(patterns) do
    if o.F then
        for part in (p .. "\n"):gmatch("([^\n]*)\n") do pats[#pats + 1] = fixed(part) end
    else
        local ok, res = pcall(compile, p)
        if not ok then
            U.err("niepoprawny wzorzec '" .. p .. "': " .. (type(res) == "table" and res.msg or tostring(res)))
            return U.exit()
        end
        for _, s in ipairs(res) do pats[#pats + 1] = s end
    end
end
if o.x then
    for k, p in ipairs(pats) do
        pats[k] = (p:sub(1, 1) == "^" and "" or "^") .. p .. ((p:sub(-1) == "$" and p:sub(-2) ~= "%$") and "" or "$")
    end
end
for _, p in ipairs(pats) do
    local ok, e = pcall(string.find, "", p)
    if not ok then
        U.err("niepoprawny wzorzec: " .. tostring(e):gsub("^[^:]*:%d+: ", ""))
        return U.exit()
    end
end

-- najblizsze dopasowanie w linii od pozycji init (najdluzsze z rownych)
local function isWord(c) return c ~= "" and c:match("[%w_]") ~= nil end
local function match(line, init)
    local bs, be
    for _, p in ipairs(pats) do
        local from = init
        while from <= #line + 1 do
            local s, e = line:find(p, from)
            if not s then break end
            if not o.w or (not isWord(line:sub(s - 1, s - 1)) and not isWord(line:sub(e + 1, e + 1)) and e >= s) then
                if not bs or s < bs or (s == bs and e > be) then bs, be = s, e end
                break
            end
            from = s + 1
        end
    end
    return bs, be
end

-- ---------------------------------------------------------------------
-- Przeszukiwanie
-- ---------------------------------------------------------------------
local srcs
if #args == 0 and o.r then
    srcs = { { name = ".", path = shell.dir() } }
else
    srcs = U.sources(args)
    if not srcs then return U.exit() end
end
local rec = o.r or o.R
local files = {}
local function add(src)
    if src.stdin then
        files[#files + 1] = src
    elseif fs.isDir(src.path) then
        if not rec then
            if not o.s then U.err(src.name .. ": jest katalogiem (przeszukanie katalogu: grep -r)") end
            return
        end
        local names = fs.list(src.path)
        table.sort(names)
        for _, nm in ipairs(names) do
            local shown = (src.name == "." and "" or (src.name:gsub("/$", "") .. "/")) .. nm
            add({ name = src.name == "." and nm or shown, path = fs.combine(src.path, nm) })
        end
    else
        files[#files + 1] = src
    end
end
for _, s in ipairs(srcs) do add(s) end
local names = o.H or ((#files > 1 or rec) and not o.h)

local found = false
local function prefix(name, num)
    if names then
        U.color(colors.magenta)
        write(name)
        U.color(colors.cyan)
        write(":")
    end
    if num then
        U.color(colors.lime)
        write(tostring(num))
        U.color(colors.cyan)
        write(":")
    end
    U.color()
end

for _, src in ipairs(files) do
    local s
    if src.stdin then
        s = U.content(src)
    else
        local e
        s, e = U.read(src.path)
        if not s and not o.s then U.err(src.name .. ": " .. e) end
    end
    if s then
        local name = src.stdin and "(potok)" or src.name
        local binary = s:find("\0", 1, true) ~= nil
        local count = 0
        for num, line in ipairs(U.lines(s)) do
            local hay = icase and line:lower() or line
            local ms, me = match(hay, 1)
            local hit = (ms ~= nil) ~= (o.v == true)
            if hit then
                count = count + 1
                found = true
                if o.q then return end
                if not (o.c or o.l or o.L or binary) then
                    if o.o and not o.v then
                        while ms do
                            if me >= ms then
                                prefix(name, o.n and num)
                                U.color(colors.red)
                                write(line:sub(ms, me))
                                U.color()
                                print()
                            end
                            ms, me = match(hay, math.max(me + 1, ms + 1))
                        end
                    else
                        prefix(name, o.n and num)
                        if o.v or U.piped or not term.isColor() then
                            print(line)
                        else
                            local pos = 1
                            while ms do
                                write(line:sub(pos, ms - 1))
                                U.color(colors.red)
                                write(line:sub(ms, me))
                                U.color()
                                pos = math.max(me + 1, ms)
                                if pos > #line then break end
                                ms, me = match(hay, me >= ms and me + 1 or ms + 1)
                            end
                            print(line:sub(pos))
                        end
                    end
                end
            end
        end
        if o.c then
            if names then print(name .. ":" .. count) else print(count) end
        elseif o.l and count > 0 then
            print(name)
        elseif o.L and count == 0 then
            print(name)
        elseif binary and count > 0 and not o.l then
            print("plik binarny " .. name .. " pasuje")
        end
    end
end
if not found then U.ok = false end
U.exit()
