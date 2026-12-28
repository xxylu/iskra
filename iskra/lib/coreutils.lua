--[[
  NexiOS - wspolne funkcje polecen terminala w stylu Linuksa (iskra/bin:
  cat, ls, grep...). Polecenie laduje modul w swoim srodowisku, zeby
  widzial jego shell, print i potok (__pipe - lib/pipeline.lua):

      local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
      if not U then printError("Ten program dziala tylko w NexiOS.") return end
      U = U()

  Opis polecenia to komentarz na poczatku jego pliku: pierwsza linia
  "-- NexiOS - nazwa: opis", dalej uzycie i opcje (pokazuja je --help
  i man). Teksty bez polskich znakow (terminal tekstowy).
]]

local U = {}

local prog = shell.getRunningProgram()
U.name = (fs.getName(prog):gsub("%.lua$", ""))

local PIPE = __pipe
U.pipe = PIPE
-- wyjscie idzie dalej potokiem albo do pliku (nie na ekran)
U.piped = PIPE ~= nil and PIPE.capture == true
U.ok = true

-- ---------------------------------------------------------------------
-- Komunikaty i opcje
-- ---------------------------------------------------------------------
function U.err(msg)
    printError(U.name .. ": " .. msg)
    U.ok = false
end

function U.hint()
    printError("Pomoc: " .. U.name .. " --help")
    U.ok = false
end

-- Koniec polecenia: blad (bez komunikatu), gdy cos sie nie udalo -
-- dla && i || w linii polecen.
function U.exit()
    if not U.ok then error("", 0) end
end

-- Komentarz z poczatku pliku polecenia (path - inny plik).
function U.header(path)
    local h = fs.open(path or prog, "r")
    if not h then return {} end
    local out = {}
    while true do
        local l = h.readLine()
        if not l or not l:match("^%-%-") or l:match("^%-%-%[%[") then break end
        l = l:gsub("^%-%- ?", "")
        if #out == 0 then l = l:gsub("^NexiOS %- ", "") end
        out[#out + 1] = l
    end
    h.close()
    return out
end

function U.help()
    for _, l in ipairs(U.header()) do print(l) end
end

--[[ Opcje jak w Linuksie: -a -l, razem -la, z wartoscia -n 5 / -n5,
     dlugie --nazwa / --nazwa=wartosc, "--" konczy opcje.
     spec.flags - litery bez wartosci, spec.values - litery z wartoscia,
     spec.long - dlugie nazwy -> litera, spec.digits - "-5" jako o["#"] = 5,
     spec.multi - litery z wartoscia, ktore moga sie powtarzac (lista).
     Zwraca opcje i argumenty albo nil (bledy wypisane; --help - pomoc). ]]
function U.parse(args, spec)
    spec = spec or {}
    local flags, values, long = spec.flags or "", spec.values or "", spec.long or {}
    local multi = spec.multi or ""
    values = values .. multi
    local o, rest = {}, {}
    local function set(k, v)
        if multi:find(k, 1, true) then
            o[k] = o[k] or {}
            table.insert(o[k], v)
        else
            o[k] = v
        end
    end
    local only = false
    local i = 1
    local function needValue(what)
        U.err("opcja " .. what .. " wymaga wartosci")
        U.hint()
    end
    while i <= #args do
        local a = args[i]
        if only or a == "-" or a:sub(1, 1) ~= "-" then
            rest[#rest + 1] = a
        elseif a == "--" then
            only = true
        elseif a:sub(1, 2) == "--" then
            local name, val = a:match("^%-%-([^=]+)=(.*)$")
            name = name or a:sub(3)
            if name == "help" then
                U.help()
                return nil
            end
            local k = long[name]
            if not k then
                U.err("nieznana opcja --" .. name)
                U.hint()
                return nil
            end
            if values:find(k, 1, true) then
                if not val then
                    i = i + 1
                    val = args[i]
                end
                if not val then return needValue("--" .. name) end
                set(k, val)
            else
                o[k] = true
            end
        elseif spec.digits and a:match("^%-%d+$") then
            o["#"] = tonumber(a:sub(2))
        else
            local j = 2
            while j <= #a do
                local c = a:sub(j, j)
                if values:find(c, 1, true) then
                    local val = a:sub(j + 1)
                    if val == "" then
                        i = i + 1
                        val = args[i]
                    end
                    if not val then return needValue("-" .. c) end
                    set(c, val)
                    break
                elseif flags:find(c, 1, true) then
                    o[c] = true
                else
                    U.err("nieznana opcja -" .. c)
                    U.hint()
                    return nil
                end
                j = j + 1
            end
        end
        i = i + 1
    end
    return o, rest
end

-- Liczba z opcji (n - tekst) albo nil i blad.
function U.number(v, what)
    local n = tonumber(v)
    if not n then
        U.err("niepoprawna liczba " .. (what and (what .. " ") or "") .. "'" .. tostring(v) .. "'")
        return nil
    end
    return n
end

-- ---------------------------------------------------------------------
-- Sciezki
-- ---------------------------------------------------------------------
function U.home() return iskra.users.home(iskra.kernel.whoami()) end

-- Sciezka systemu plikow (bez "/" na poczatku): ~, wzgledna, bezwzgledna.
function U.path(a)
    if a == "~" or a:sub(1, 2) == "~/" then a = U.home() .. a:sub(2) end
    return shell.resolve(a)
end

function U.show(p) return "/" .. p end

-- Sciezka do wypisania: wzgledem biezacego katalogu, gdy w nim lezy.
function U.rel(p)
    local d = shell.dir()
    if d == "" then return p end
    if p:sub(1, #d + 1) == d .. "/" then return p:sub(#d + 2) end
    return "/" .. p
end

local function hasGlob(a) return a:find("[%*%?]") ~= nil end
U.hasGlob = hasGlob

--[[ Argumenty-pliki po rozwinieciu * i ? (jak w Linuksie * nie obejmuje
     ukrytych plikow): lista { name = do komunikatow, path, stdin }.
     "-" to wejscie (potok). ]]
function U.expand(list)
    local out = {}
    for _, a in ipairs(list) do
        if a == "-" then
            out[#out + 1] = { name = "-", stdin = true }
        else
            local p = U.path(a)
            local found = hasGlob(a) and fs.find(p) or {}
            local last = a:match("([^/]*)$") or ""
            local any = false
            table.sort(found)
            for _, f in ipairs(found) do
                if last:sub(1, 1) == "." or fs.getName(f):sub(1, 1) ~= "." then
                    out[#out + 1] = { name = a:sub(1, 1) == "/" and "/" .. f or U.rel(f), path = f }
                    any = true
                end
            end
            if not any then out[#out + 1] = { name = a, path = p } end
        end
    end
    return out
end

-- ---------------------------------------------------------------------
-- Wejscie
-- ---------------------------------------------------------------------
-- Czy na wejsciu jest potok albo plik (polecenie | ..., ... < plik)?
function U.hasInput() return PIPE ~= nil and PIPE.stdin ~= nil end

-- Reszta linii wejscia (lista).
function U.inputLines()
    if not U.hasInput() then return {} end
    return PIPE.stdin:rest()
end

function U.why(path, e)
    if not fs.exists(path) then return "nie ma takiego pliku ani katalogu" end
    if fs.isDir(path) then return "jest katalogiem" end
    if e and tostring(e):find("denied") then return "brak dostepu" end
    return tostring(e or "nie mozna otworzyc")
end

-- Komunikat bledu operacji fs.* (bez miejsca w kodzie, po polsku).
function U.fsErr(e)
    e = tostring(e or "blad"):gsub("^[^:]*:%d+: ", "")
    e = e:gsub("Access denied", "brak dostepu"):gsub("No such file", "nie ma takiego pliku")
        :gsub("File exists", "plik juz istnieje"):gsub("Not a directory", "nie jest katalogiem")
    return e
end

-- Zawartosc pliku albo nil i powod.
function U.read(path)
    if not fs.exists(path) or fs.isDir(path) then return nil, U.why(path) end
    local h, e = fs.open(path, "rb")
    if not h then return nil, U.why(path, e) end
    local s = h.readAll() or ""
    h.close()
    return s
end

-- Zapis pliku (append - dopisanie); true albo nil i powod.
function U.write(path, text, append)
    if fs.isDir(path) then return nil, "jest katalogiem" end
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.isDir(dir) then return nil, "nie ma takiego katalogu" end
    local h, e = fs.open(path, append and "ab" or "wb")
    if not h then return nil, U.why(path, e) end
    h.write(text)
    h.close()
    return true
end

-- Tekst -> linie (bez znakow konca linii).
function U.lines(s)
    local t = {}
    for l in s:gmatch("([^\n]*)\n") do t[#t + 1] = (l:gsub("\r$", "")) end
    local tail = s:match("([^\n]*)$")
    if tail ~= "" then t[#t + 1] = (tail:gsub("\r$", "")) end
    return t
end

--[[ Zrodla danych polecenia: pliki z argumentow albo wejscie (potok).
     Bez plikow i bez potoku - blad (zwraca nil). ]]
function U.sources(list)
    if #list == 0 then
        if U.hasInput() then return { { name = "-", stdin = true } } end
        U.err("brak pliku (albo danych z potoku, np. ls | " .. U.name .. ")")
        U.hint()
        return nil
    end
    return U.expand(list)
end

-- Tekst zrodla (plik albo wejscie) albo nil (blad wypisany).
function U.content(src)
    if src.stdin then
        local l = U.inputLines()
        return #l > 0 and (table.concat(l, "\n") .. "\n") or ""
    end
    local s, e = U.read(src.path)
    if not s then U.err(src.name .. ": " .. e) end
    return s
end

-- ---------------------------------------------------------------------
-- Wyjscie
-- ---------------------------------------------------------------------
local FG = term.getTextColor()

-- Kolor tekstu (tylko na ekranie).
function U.color(c)
    if not U.piped and term.isColor() then term.setTextColor(c or FG) end
end

-- Rozmiar w bajtach; human - jak ls -h (1.5K, 12M).
function U.size(n, human)
    if not human or n < 1024 then return tostring(n) end
    local units = { "K", "M", "G", "T" }
    local v, i = n / 1024, 1
    while v >= 1024 and i < #units do
        v = v / 1024
        i = i + 1
    end
    if v < 10 then return ("%.1f%s"):format(math.ceil(v * 10) / 10, units[i]) end
    return ("%d%s"):format(math.ceil(v), units[i])
end

-- Czas zmiany pliku (ms od 1970) albo nil.
function U.mtime(path)
    local ok, a = pcall(fs.attributes, path)
    if ok and type(a) == "table" then
        local t = a.modified or a.modification
        if type(t) == "number" and t > 0 then return t, a end
        return nil, a
    end
end

function U.date(ms)
    if not ms then return "-" end
    return os.date("%Y-%m-%d %H:%M", math.floor(ms / 1000))
end

-- Polska odmiana: 1 plik, 2 pliki, 5 plikow.
function U.plural(n, one, few, many)
    if n == 1 then return one end
    local d, h = n % 10, n % 100
    if d >= 2 and d <= 4 and (h < 12 or h > 14) then return few end
    return many
end

--[[ Nazwy w kolumnach (z gory na dol, jak ls). colorOf(i) - kolor i-tej
     nazwy. W potoku - jedna nazwa na linie. ]]
function U.columns(items, colorOf)
    if #items == 0 then return end
    if U.piped then
        for _, s in ipairs(items) do print(s) end
        return
    end
    local w = term.getSize()
    local maxw = 0
    for _, s in ipairs(items) do maxw = math.max(maxw, #s) end
    local colw = maxw + 2
    local ncol = math.max(1, math.floor((w + 2) / colw))
    local nrow = math.ceil(#items / ncol)
    ncol = math.ceil(#items / nrow)
    for r = 1, nrow do
        for c = 1, ncol do
            local k = (c - 1) * nrow + r
            local s = items[k]
            if s then
                U.color(colorOf and colorOf(k))
                local lastCol = c == ncol or not items[c * nrow + r]
                write(lastCol and s or (s .. (" "):rep(colw - #s)))
            end
        end
        print()
    end
    U.color()
end

-- Kolumny tabeli wyrownane do najszerszej (right[i] - do prawej).
function U.table(rows, right, gap)
    local widths = {}
    for _, r in ipairs(rows) do
        for i, c in ipairs(r) do widths[i] = math.max(widths[i] or 0, #c) end
    end
    local sep = (" "):rep(gap or 2)
    for _, r in ipairs(rows) do
        local parts = {}
        for i, c in ipairs(r) do
            local pad = (" "):rep(widths[i] - #c)
            if i == #r and not (right and right[i]) then
                parts[i] = c
            else
                parts[i] = (right and right[i]) and (pad .. c) or (c .. pad)
            end
        end
        print(table.concat(parts, sep))
    end
end

-- Zmienne linii polecen ($HOME...) i nazwa komputera (lib/pipeline.lua).
local PL
local function pipeline()
    PL = PL or dofile("/" .. fs.combine(iskra.root, "lib/pipeline.lua"))
    return PL
end
function U.vars() return pipeline().vars(shell) end
function U.hostname() return pipeline().hostname() end

return U
