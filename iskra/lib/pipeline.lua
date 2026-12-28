--[[
  NexiOS - linia polecen jak w Linuksie: potoki, przekierowania, && i ;

  Shell CraftOS dzieli linie tylko na slowa (z cudzyslowami "..."). Terminal
  (lib/jobs.lua) zamienia linie, ktora uzywa ponizszych znakow, na
  wywolanie system/shline.lua, a ten wykonuje ja przez P.exec:

    a | b            wyjscie a trafia na wejscie b
    a > plik         wyjscie do pliku (>> - dopisanie na koncu)
    a < plik         wejscie z pliku
    a 2> plik        bledy do pliku (2>> - dopisanie), 2>&1 - bledy razem
                     z wyjsciem; /dev/null - nigdzie (albo puste wejscie)
    a ; b            po kolei, a && b - b tylko po sukcesie a,
                     a || b - b tylko po bledzie a
    'tekst'          doslownie, "tekst" - ze zmiennymi, \x - znak x doslownie
    ~  ~/x  ~jan     katalog domowy
    $HOME $USER $PWD $HOSTNAME $PATH $SHELL $? ${NAZWA}

  Wyjscie polecenia w potoku jest zbierane (print, write, io.write i tekst
  na ekranie), a wejscie podawane przez read() i io.read (nil - koniec).
  Polecenia z iskra/bin czytaja je przez __pipe.stdin (lib/coreutils.lua).
  Bledy (printError) ida na ekran, chyba ze przekierowano je 2>.
]]

local P = {}

local concat, unpack = table.concat, table.unpack or unpack

-- ---------------------------------------------------------------------
-- Czy linia potrzebuje tej obslugi (inaczej wykonuje ja shell CraftOS)
-- ---------------------------------------------------------------------
function P.needs(line)
    local i, n = 1, #line
    local inQ, start = false, true
    while i <= n do
        local c = line:sub(i, i)
        local d = line:sub(i + 1, i + 1)
        local var = c == "$" and d:match("^[%a_{?]") ~= nil
        if inQ then
            if c == '"' then
                inQ = false
            elseif var or (c == "\\" and d:match('^["\\$]')) then
                return true
            end
            start = false
        elseif c == " " or c == "\t" then
            start = true
        else
            if c == '"' then
                inQ = true
            elseif c == "'" or c == "|" or c == ";" or c == "&" or c == "<" or c == ">" or var then
                return true
            elseif c == "\\" and d:match("^[%s\"'|;&<>$\\~]") then
                return true
            elseif c == "~" and start then
                return true
            end
            start = false
        end
        i = i + 1
    end
    return false
end

-- Linia w postaci jednego slowa bez spacji i cudzyslowow (dla shella CraftOS).
function P.encode(s)
    return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end))
end

function P.decode(h)
    return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end

-- Polecenie shella CraftOS, ktore wykona linie (system/shline.lua).
function P.command(line)
    return "/" .. fs.combine(iskra.root, "system/shline.lua") .. " " .. P.encode(line)
end

function P.hostname()
    return os.getComputerLabel() or "nexios"
end

-- Zmienne linii polecen (sh - shell, status - wynik poprzedniego polecenia).
-- Kod wyjscia: true - 0, false - 1, liczba - ta liczba.
local function code(status)
    if status == true or status == nil then return 0 end
    if status == false then return 1 end
    return tonumber(status) or 1
end

function P.vars(sh, status)
    local user = iskra.kernel.whoami()
    return {
        HOME = iskra.users.home(user), USER = user, LOGNAME = user,
        PWD = "/" .. sh.dir(), HOSTNAME = P.hostname(), PATH = sh.path(),
        SHELL = "/rom/programs/shell.lua", ["?"] = tostring(code(status)),
    }
end

-- ---------------------------------------------------------------------
-- Podzial linii na slowa i operatory
-- ---------------------------------------------------------------------
--[[ Tokeny: { w = slowo } albo { op = "|" }. Slowo to lista odcinkow
     { text, q }: q = "u" - bez cudzyslowu, "d" - w "...", "s" - doslownie
     ('...' i znaki po \). ]]
local function lex(line)
    local toks, word = {}, nil
    local i, n = 1, #line
    local function add(text, q)
        word = word or {}
        local last = word[#word]
        if last and last.q == q then
            last.text = last.text .. text
        else
            word[#word + 1] = { text = text, q = q }
        end
    end
    local function flush()
        if word then toks[#toks + 1] = { w = word } end
        word = nil
    end
    local function op(v)
        flush()
        toks[#toks + 1] = { op = v }
    end
    while i <= n do
        local c = line:sub(i, i)
        local d = line:sub(i + 1, i + 1)
        if c == " " or c == "\t" then
            flush()
            i = i + 1
        elseif c == "'" then
            local j = line:find("'", i + 1, true)
            if not j then return nil, "brak zamykajacego znaku '" end
            add(line:sub(i + 1, j - 1), "s")
            i = j + 1
        elseif c == '"' then
            add("", "d")
            i = i + 1
            while true do
                if i > n then return nil, 'brak zamykajacego znaku "' end
                local e = line:sub(i, i)
                local f = line:sub(i + 1, i + 1)
                if e == '"' then
                    i = i + 1
                    break
                elseif e == "\\" and f:match('^["\\$]') then
                    add(f, "s")
                    i = i + 2
                else
                    add(e, "d")
                    i = i + 1
                end
            end
        elseif c == "\\" and d:match("^[%s\"'|;&<>$\\~]") then
            add(d, "s")
            i = i + 2
        elseif c == "|" then
            if d == "|" then op("||") i = i + 2 else op("|") i = i + 1 end
        elseif c == "&" then
            if d == "&" then op("&&") i = i + 2 else op("&") i = i + 1 end
        elseif c == ";" then
            op(";")
            i = i + 1
        elseif c == ">" then
            if d == ">" then op(">>") i = i + 2 else op(">") i = i + 1 end
        elseif c == "<" then
            op("<")
            i = i + 1
        elseif c == "2" and not word and d == ">" then
            if line:sub(i + 2, i + 3) == "&1" then
                op("2>&1")
                i = i + 4
            elseif line:sub(i + 2, i + 2) == ">" then
                op("2>>")
                i = i + 3
            else
                op("2>")
                i = i + 2
            end
        else
            local j = line:find("[%s'\"\\|;&<>]", i + 1) or (n + 1)
            add(line:sub(i, j - 1), "u")
            i = j
        end
    end
    flush()
    return toks
end

--[[ Lista potokow: { op = nil | ";" | "&&" | "||", pipe = { polecenie... } },
     polecenie: { words, inp, out = { w, append }, err = "stdout" | { w, append } } ]]
local REDIR = { [">"] = true, [">>"] = true, ["<"] = true, ["2>"] = true, ["2>>"] = true }
local function parse(toks)
    local list, pipe, op = {}, {}, nil
    local cmd = { words = {} }
    local function empty() return #cmd.words == 0 and not cmd.out and not cmd.inp and not cmd.err end
    local i = 1
    while i <= #toks do
        local t = toks[i]
        if t.w then
            cmd.words[#cmd.words + 1] = t.w
        elseif REDIR[t.op] then
            local nt = toks[i + 1]
            if not (nt and nt.w) then return nil, "brak nazwy pliku po " .. t.op end
            if t.op == "<" then
                cmd.inp = nt.w
            elseif t.op == ">" or t.op == ">>" then
                cmd.out = { w = nt.w, append = t.op == ">>" }
            else
                cmd.err = { w = nt.w, append = t.op == "2>>" }
            end
            i = i + 1
        elseif t.op == "2>&1" then
            cmd.err = "stdout"
        elseif t.op == "|" then
            if empty() then return nil, "brak polecenia przed |" end
            pipe[#pipe + 1] = cmd
            cmd = { words = {} }
        elseif t.op == ";" or t.op == "&&" or t.op == "||" then
            if empty() then
                if #pipe > 0 then return nil, "brak polecenia po |" end
                return nil, "brak polecenia przed " .. t.op
            end
            pipe[#pipe + 1] = cmd
            list[#list + 1] = { op = op, pipe = pipe }
            pipe, op, cmd = {}, t.op, { words = {} }
        else
            return nil, "znak & dziala tylko na koncu linii (polecenie w tle)"
        end
        i = i + 1
    end
    if empty() then
        if #pipe > 0 then return nil, "brak polecenia po |" end
        if op and op ~= ";" then return nil, "brak polecenia po " .. op end
    else
        pipe[#pipe + 1] = cmd
        list[#list + 1] = { op = op, pipe = pipe }
    end
    return list
end

-- $NAZWA, ${NAZWA} i $? w tekscie t
local function subst(t, V)
    if not t:find("$", 1, true) then return t end
    local out, i = {}, 1
    while true do
        local j = t:find("$", i, true)
        if not j then
            out[#out + 1] = t:sub(i)
            break
        end
        out[#out + 1] = t:sub(i, j - 1)
        local name, k = t:match("^{([%a_][%w_]*)}()", j + 1)
        if not name then name, k = t:match("^([%a_][%w_]*)()", j + 1) end
        if not name and t:sub(j + 1, j + 1) == "?" then name, k = "?", j + 2 end
        if name then
            out[#out + 1] = V[name] or ""
            i = k
        else
            out[#out + 1] = "$"
            i = j + 1
        end
    end
    return concat(out)
end

-- Tekst slowa po rozwinieciu ~ i zmiennych; drugi wynik - slowo znika
-- (bez cudzyslowow i puste po rozwinieciu, jak "$NIC" bez cudzyslowow).
local function expand(segs, V)
    local out, plain = {}, true
    for k, s in ipairs(segs) do
        local t = s.text
        if s.q == "u" and k == 1 then
            local name, rest = t:match("^~([%w_]*)(.*)$")
            if name and (rest:sub(1, 1) == "/" or (rest == "" and #segs == 1)) then
                local home = name == "" and V.HOME or (iskra.users.exists(name) and iskra.users.home(name))
                if home then t = home .. rest end
            end
        end
        if s.q ~= "s" then t = subst(t, V) end
        if s.q ~= "u" then plain = false end
        out[#out + 1] = t
    end
    local r = concat(out)
    return r, plain and r == ""
end

-- ---------------------------------------------------------------------
-- Wejscie, wyjscie i bledy polecenia
-- ---------------------------------------------------------------------
local function splitLines(s)
    local t = {}
    for l in s:gmatch("([^\n]*)\n") do t[#t + 1] = (l:gsub("\r$", "")) end
    local tail = s:match("([^\n]*)$")
    if tail ~= "" then t[#t + 1] = (tail:gsub("\r$", "")) end
    return t
end
P.splitLines = splitLines

local function newInput(lines)
    local I = { lines = lines, i = 0 }
    function I:next()
        if self.i >= #self.lines then return nil end
        self.i = self.i + 1
        return self.lines[self.i]
    end
    function I:rest()
        local r = {}
        for k = self.i + 1, #self.lines do r[#r + 1] = self.lines[k] end
        self.i = #self.lines
        return r
    end
    return I
end

local function denied(e)
    return (e and tostring(e):find("denied")) and "brak dostepu" or tostring(e or "nie mozna otworzyc")
end

local function readInput(sh, name)
    if name == "/dev/null" then return {} end
    local p = sh.resolve(name)
    if not fs.exists(p) then return nil, "nie ma takiego pliku" end
    if fs.isDir(p) then return nil, "jest katalogiem" end
    local h, e = fs.open(p, "rb")
    if not h then return nil, denied(e) end
    local s = h.readAll() or ""
    h.close()
    return splitLines(s)
end

local function writeFile(sh, name, text, append)
    if name == "/dev/null" then return true end
    local p = sh.resolve(name)
    if fs.isDir(p) then return false, "jest katalogiem" end
    local dir = fs.getDir(p)
    if dir ~= "" and not fs.isDir(dir) then return false, "nie ma takiego katalogu" end
    local h, e = fs.open(p, append and "ab" or "wb")
    if not h then return false, denied(e) end
    h.write(text)
    h.close()
    return true
end

local BIG = 10000   -- wysokosc ekranu z wyjsciem (bez przewijania i stron)

--[[ Zbieranie wyjscia: C.raw(tekst) dopisuje tekst (bez zawijania), a
     C.term to ekran dla term.redirect - tekst pisany po ekranie (np. przez
     textutils) trafia do tych samych linii. ]]
local function newCapture(tty)
    local C = { lines = {}, x = 1, y = 1, maxY = 0 }
    local w = tty.getSize()
    local function put(s)
        local x, y = C.x, C.y
        if y < 1 or y > BIG then return end
        if x < 1 then
            s = s:sub(2 - x)
            x = 1
        end
        local cur = C.lines[y] or ""
        if #cur < x - 1 then cur = cur .. (" "):rep(x - 1 - #cur) end
        C.lines[y] = cur:sub(1, x - 1) .. s .. cur:sub(x + #s)
        C.x = x + #s
        if y > C.maxY then C.maxY = y end
    end
    function C.raw(s)
        local i = 1
        while true do
            local j = s:find("\n", i, true)
            if not j then
                if i <= #s then put(s:sub(i)) end
                return
            end
            put(s:sub(i, j - 1))
            C.x, C.y = 1, C.y + 1
            i = j + 1
        end
    end
    function C.list()
        local t = {}
        for y = 1, C.maxY do t[y] = C.lines[y] or "" end
        return t
    end
    function C.text()
        local t = C.list()
        if #t == 0 then return "" end
        return concat(t, "\n") .. (C.y > C.maxY and "\n" or "")
    end
    local fg, bg, blink = colors.white, colors.black, false
    local T = {}
    T.write = function(s) put(tostring(s)) end
    T.blit = function(s) put(tostring(s)) end
    T.clear = function() end
    T.clearLine = function() end
    T.scroll = function() end
    T.getCursorPos = function() return C.x, C.y end
    T.setCursorPos = function(x, y) C.x, C.y = math.floor(x), math.floor(y) end
    T.getCursorBlink = function() return blink end
    T.setCursorBlink = function(b) blink = b end
    T.getSize = function() return w, BIG end
    T.isColor = function() return tty.isColor() end
    T.getTextColor = function() return fg end
    T.setTextColor = function(c) fg = c end
    T.getBackgroundColor = function() return bg end
    T.setBackgroundColor = function(c) bg = c end
    T.getPaletteColor = function(c) return tty.getPaletteColor(c) end
    T.setPaletteColor = function() end
    T.isColour, T.getTextColour, T.setTextColour = T.isColor, T.getTextColor, T.setTextColor
    T.getBackgroundColour, T.setBackgroundColour = T.getBackgroundColor, T.setBackgroundColor
    T.getPaletteColour, T.setPaletteColour = T.getPaletteColor, T.setPaletteColor
    C.term = T
    return C
end

local function joinArgs(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    return concat(t, "\t")
end

-- io dla programu: wejscie z potoku i/albo wyjscie do potoku
local function makeIo(inp, cap)
    if not inp and not cap then return nil end
    local o = setmetatable({}, { __index = io })
    if inp then
        local function rd(fmt)
            fmt = type(fmt) == "string" and fmt:gsub("^%*", "") or fmt or "l"
            if fmt == "a" then
                local r = inp:rest()
                return #r > 0 and (concat(r, "\n") .. "\n") or ""
            end
            local l = inp:next()
            if fmt == "L" then return l and (l .. "\n") end
            if fmt == "n" then return l and tonumber(l:match("^%s*(%S+)")) end
            return l
        end
        o.read = function(...)
            local n = select("#", ...)
            if n == 0 then return rd() end
            local r = {}
            for i = 1, n do r[i] = rd((select(i, ...))) end
            return unpack(r, 1, n)
        end
        o.lines = function(f, ...)
            if f == nil then return function() return inp:next() end end
            return io.lines(f, ...)
        end
        o.stdin = { read = function(_, ...) return o.read(...) end, lines = function() return o.lines() end, close = function() end }
        o.input = function(f) if f == nil then return o.stdin end return io.input(f) end
    end
    if cap then
        local function wr(...)
            for i = 1, select("#", ...) do cap.raw(tostring((select(i, ...)))) end
        end
        o.stdout = {
            write = function(self, ...) wr(...) return self end,
            flush = function() end, close = function() end, setvbuf = function() end,
        }
        o.write = function(...) wr(...) return o.stdout end
        o.output = function(f) if f == nil then return o.stdout end return io.output(f) end
    end
    return o
end

-- ---------------------------------------------------------------------
-- Wykonanie
-- ---------------------------------------------------------------------
local REQ

local function setTitle(ctx, path)
    local ms = ctx.multishell
    if ms and ms.setTitle and ms.getCurrent then
        pcall(ms.setTitle, ms.getCurrent(), (fs.getName(path):gsub("%.lua$", "")))
    end
end

--[[ Polecenie argv z wejsciem inp (newInput albo nil), wyjsciem cap
     (newCapture albo nil - ekran) i bledami E (albo nil - ekran). Zwraca
     true (sukces), false albo kod bledu (127 - nie ma polecenia) albo
     "stop" (przerwano - Ctrl+T). ]]
local function runStage(ctx, argv, inp, cap, E)
    if #argv == 0 then return true end
    local sh, tty = ctx.shell, ctx.tty
    local function perr(...)
        if E then return E.add(joinArgs(...)) end
        if cap then
            local cur = term.redirect(tty)
            printError(...)
            term.redirect(cur)
            return
        end
        printError(...)
    end
    local name = argv[1]
    local path = sh.resolveProgram(name)
    if not path then
        perr(name .. ": nie ma takiego polecenia")
        return 127
    end
    setTitle(ctx, path)
    if not inp and not cap and not E then
        return sh.execute(unpack(argv)) and true or false
    end

    local env = {
        shell = setmetatable({ getRunningProgram = function() return path end }, { __index = sh }),
        multishell = ctx.multishell,
        arg = { [0] = name, unpack(argv, 2) },
        printError = perr,
    }
    REQ = REQ or dofile("rom/modules/main/cc/require.lua").make
    env.require, env.package = REQ(env, "/" .. fs.getDir(path))
    local pipe = { stdin = inp, capture = cap ~= nil, tty = tty, read = read }
    pipe.exec = function(a) return runStage(ctx, a, inp, cap, E) end
    env.__pipe = pipe
    if inp then
        env.read = function() return inp:next() end
    elseif cap then
        env.read = function(...)
            local cur = term.redirect(tty)
            local r = read(...)
            term.redirect(cur)
            return r
        end
    end
    if cap then
        env.print = function(...)
            cap.raw(joinArgs(...) .. "\n")
            return 1
        end
        env.write = function(s)
            cap.raw(tostring(s))
            return 1
        end
    end
    env.io = makeIo(inp, cap)
    setmetatable(env, { __index = _G })

    local fn, err = loadfile(path, nil, env)
    if not fn then
        perr(err)
        return false
    end
    local prev = cap and term.redirect(cap.term)
    local res = table.pack(pcall(fn, unpack(argv, 2)))
    if prev then term.redirect(prev) end
    if not res[1] then
        local m = res[2]
        if m == "Terminated" then return "stop" end
        if m ~= nil and m ~= "" then perr(tostring(m)) end
        return false
    end
    return true
end

-- Bledy polecenia: spec = "stdout" (2>&1) albo { path, append } (2> plik).
local function makeErr(spec, cap, V, sh)
    if not spec then return nil end
    if spec == "stdout" then
        if not cap then return nil end
        return { add = function(s) cap.raw(s .. "\n") end }
    end
    local E = { lines = {}, path = expand(spec.w, V), append = spec.append }
    E.add = function(s) E.lines[#E.lines + 1] = s end
    E.flush = function()
        local text = #E.lines > 0 and (concat(E.lines, "\n") .. "\n") or ""
        local ok, e = writeFile(sh, E.path, text, E.append)
        if not ok then printError("sh: " .. E.path .. ": " .. e) end
    end
    return E
end

local function runPipe(ctx, pipe)
    local sh = ctx.shell
    local input
    local ok = true
    for k, cmd in ipairs(pipe) do
        local last = k == #pipe
        local V = P.vars(sh, ctx.status)
        local argv = {}
        for _, w in ipairs(cmd.words) do
            local s, drop = expand(w, V)
            if not drop then argv[#argv + 1] = s end
        end
        if cmd.inp then
            local name = expand(cmd.inp, V)
            local lines, e = readInput(sh, name)
            if not lines then
                printError("sh: " .. name .. ": " .. e)
                return false
            end
            input = lines
        end
        local outName = cmd.out and expand(cmd.out.w, V)
        local cap = (not last or outName) and newCapture(ctx.tty) or nil
        local E = makeErr(cmd.err, cap, V, sh)
        local res = runStage(ctx, argv, input and newInput(input), cap, E)
        if E and E.flush then E.flush() end
        if res == "stop" then return "stop" end
        ok = res
        if outName then
            local w, e = writeFile(sh, outName, cap.text(), cmd.out.append)
            if not w then
                printError("sh: " .. outName .. ": " .. e)
                ok = false
            end
        end
        input = nil
        if not last then input = outName and {} or cap.list() end
    end
    return ok
end

--[[ Wykonuje linie polecen. ctx: shell, multishell (programu, ktory wola),
     status - kod poprzedniej linii ($?). Zwraca true (sukces), false albo
     kod bledu, "stop" - przerwano (Ctrl+T). ]]
function P.exec(line, ctx)
    local toks, err = lex(line)
    local list
    if toks then list, err = parse(toks) end
    if not list then
        printError("sh: " .. err)
        return false
    end
    ctx.tty = term.current()
    if ctx.status == nil then ctx.status = true end
    local status = ctx.status
    for _, item in ipairs(list) do
        local good = code(status) == 0
        if item.op == nil or item.op == ";" or (item.op == "&&" and good) or (item.op == "||" and not good) then
            status = runPipe(ctx, item.pipe)
            if status == "stop" then return "stop" end
            ctx.status = status
        end
    end
    return code(status) == 0 or status
end

-- Pierwsze slowo linii (np. nazwa zadania w tle).
function P.label(line)
    local toks = lex(line)
    local t = toks and toks[1]
    if t and t.w then return (expand(t.w, {})) end
    return "sh"
end

return P
