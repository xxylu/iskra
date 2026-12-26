-- Iskra OS - cpp: uruchamia programy w C i C++ (poziom 1)
--   cpp plik.cpp [argumenty programu]
--   cpp -i dane.txt plik.cpp     wejscie (cin/scanf) z pliku zamiast klawiatury
--   cpp -c plik.cpp              tylko sprawdz bledy (bez uruchamiania)
--   cpp -lua wynik.lua plik.cpp  zapisz kod Lua, na ktory przetlumaczono program
--   cpp -q plik.cpp              bez podsumowania na koncu
--   cpp -h                       co jest obslugiwane
-- Ctrl+T przerywa dzialajacy program.

local args = { ... }

local function color(c)
    if term.isColor() then term.setTextColor(c) end
end

local function usage()
    color(colors.yellow)
    print("Uzycie: cpp [opcje] plik.cpp [argumenty]")
    color(colors.white)
    print("  -i plik    wejscie z pliku zamiast klawiatury")
    print("  -c         tylko sprawdz bledy")
    print("  -lua plik  zapisz przetlumaczony kod Lua")
    print("  -q         bez podsumowania")
    print("  -h         co jest obslugiwane")
    print("Ctrl+T przerywa program.")
end

local function help()
    local text = [[
C/C++ w Iskra OS - poziom 1
Typy: int, long long, unsigned, short, char, bool,
  float/double, string, auto, const, typedef/using
Instrukcje: if/else, while, do-while, for, for (x : t),
  switch/case, break, continue, return
Funkcje (z rekurencja), tablice (takze 2D i o rozmiarze
  ze zmiennej), zmienne globalne, #define, #include
Wyjscie: cout << ... (endl, setw, setprecision, fixed),
  printf, puts, putchar
Wejscie: cin >> ..., getline, scanf, getchar, fgets
Biblioteki: cmath (sqrt, pow, abs...), max, min, swap,
  sort/reverse (t, t + n), string (size, substr, find,
  insert, erase, push_back...), to_string, stoi, stod,
  isdigit/toupper..., strlen/strcmp/strcpy, memset,
  rand/srand/time
Jeszcze nie (poziom 2): wskazniki, referencje &, struct,
  class, vector, map, przeciazanie funkcji, szablony.]]
    color(colors.white)
    textutils.pagedPrint(text)
end

-- opcje
local inputFile, luaOut, checkOnly, quiet
local file
local progArgs = {}
local i = 1
while i <= #args do
    local a = args[i]
    if file then
        progArgs[#progArgs + 1] = a
    elseif a == "-h" or a == "--help" or a == "-help" then
        help()
        return
    elseif a == "-i" then
        inputFile = args[i + 1]
        i = i + 1
    elseif a == "-lua" or a == "--lua" then
        luaOut = args[i + 1]
        i = i + 1
    elseif a == "-c" then
        checkOnly = true
    elseif a == "-q" then
        quiet = true
    elseif a:sub(1, 1) == "-" then
        printError("Nieznana opcja " .. a)
        usage()
        return
    else
        file = a
    end
    i = i + 1
end
if not file then
    usage()
    return
end

local path = shell.resolve(file)
if not fs.exists(path) then
    -- "cpp program" zamiast "cpp program.cpp"
    for _, e in ipairs { ".cpp", ".c", ".cc" } do
        if fs.exists(path .. e) then
            path = path .. e
            break
        end
    end
end
if not fs.exists(path) or fs.isDir(path) then
    printError("Nie ma pliku " .. file)
    return
end
local h = fs.open(path, "r")
local src = h.readAll() or ""
h.close()
local name = fs.getName(path)

local root = (iskra and iskra.root) or "/iskra"
local libDir = "/" .. fs.combine(root, "lib/cpp")
local loader, lerr = loadfile(fs.combine(libDir, "init.lua"))
if not loader then
    printError("Brak biblioteki C++ w " .. libDir .. ": " .. tostring(lerr))
    return
end
local cpp = loader(libDir)

-- wiersz kodu zrodlowego z zaznaczeniem miejsca bledu
local function showSource(line, col)
    local n = 0
    for l in (src .. "\n"):gmatch("(.-)\r?\n") do
        n = n + 1
        if n == line then
            local w = term.getSize()
            local prefix = ("%4d | "):format(line)
            local text = l:gsub("\t", "    ")
            local shift = 0
            if col and #prefix + col > w - 1 then
                shift = col - math.floor((w - #prefix) / 2)
                text = ".." .. text:sub(shift + 3)
            end
            color(colors.gray)
            write(prefix)
            color(colors.white)
            print(text:sub(1, w - #prefix - 1))
            if col then
                local tabs = select(2, l:sub(1, col - 1):gsub("\t", ""))
                color(colors.gray)
                write("     | ")
                color(colors.red)
                print(string.rep(" ", col - 1 + tabs * 3 - shift) .. "^")
            end
            break
        end
    end
    color(colors.white)
end

local function report(kind, e)
    color(colors.white)
    write(name .. (e.line and e.line > 0 and (":" .. e.line .. (e.col and (":" .. e.col) or "")) or "") .. ": ")
    color(colors.red)
    write(kind .. ": ")
    color(colors.white)
    print(e.msg)
    if e.line and e.line > 0 then showSource(e.line, e.col) end
end

local compiled = cpp.compile(src)
if not compiled.ok then
    report("blad", compiled)
    return
end

if luaOut then
    local out = fs.open(shell.resolve(luaOut), "w")
    if out then
        out.write(compiled.lua)
        out.close()
        color(colors.gray)
        print("Zapisano kod Lua: " .. luaOut)
        color(colors.white)
    else
        printError("Nie mozna zapisac " .. luaOut)
    end
end
if checkOnly then
    color(colors.lime)
    print(name .. ": brak bledow")
    color(colors.white)
    return
end

-- wejscie z pliku
local inputLines
if inputFile then
    local ip = shell.resolve(inputFile)
    local ih = fs.open(ip, "r")
    if not ih then
        printError("Nie ma pliku wejscia " .. inputFile)
        return
    end
    inputLines = {}
    for l in ((ih.readAll() or "") .. "\n"):gmatch("(.-)\r?\n") do inputLines[#inputLines + 1] = l end
    ih.close()
    -- ostatnia pusta linia po \n na koncu pliku to nie dane
    if inputLines[#inputLines] == "" then inputLines[#inputLines] = nil end
end

-- wypisywanie z tabulatorami (CC ich nie obsluguje)
local function out(s)
    s = s:gsub("\r", "")
    if s:find("\t", 1, true) then
        local x = term.getCursorPos()
        local col = x - 1
        s = s:gsub("[^\n\t]*[\n\t]?", function(piece)
            if piece:sub(-1) == "\t" then
                local text = piece:sub(1, -2)
                col = col + #text
                local spaces = 8 - col % 8
                col = col + spaces
                return text .. string.rep(" ", spaces)
            elseif piece:sub(-1) == "\n" then
                col = 0
            else
                col = col + #piece
            end
            return piece
        end)
    end
    write(s)
end

local yieldId = 0
local io_ = {
    write = out,
    read = function()
        if inputLines then return table.remove(inputLines, 1) end
        color(colors.lightBlue)
        local l = read()
        color(colors.white)
        return l
    end,
    yield = function()
        yieldId = yieldId + 1
        os.queueEvent("cpp_yield", yieldId)
        while true do
            local ev, p = os.pullEventRaw()
            if ev == "terminate" then error({ cppTerminate = true }, 0) end
            if ev == "cpp_yield" and p == yieldId then return end
        end
    end,
    clock = os.clock,
    color = function(on) color(on and colors.red or colors.white) end,
    waitKey = function() os.pullEvent("key") end,
    clear = function()
        term.clear()
        term.setCursorPos(1, 1)
    end,
}

color(colors.white)
local argv = { name }
for _, a in ipairs(progArgs) do argv[#argv + 1] = a end
local start = os.clock()
local code, rerr = cpp.run(compiled, io_, argv)
local elapsed = os.clock() - start
color(colors.white)
local x = term.getCursorPos()
if x > 1 then print() end
if rerr then
    report("blad wykonania", rerr)
    return
end
if not quiet then
    color(code == 0 and colors.gray or colors.orange)
    print(("[koniec: kod %d, %.2f s]"):format(code, elapsed))
    color(colors.white)
end
