--[[
  Iskra OS - C/C++: kompilator (drzewo skladni -> kod Lua)

  compiler.compile(ast) -> zrodlo Lua, mapa linii (linia Lua -> linia C),
                           informacje o main
  Sprawdza typy (bledy jak w kompilatorze C++) i tlumaczy program na kod
  Lua, ktory korzysta z funkcji pomocniczych z runtime.lua.

  Odwzorowanie:
    zmienne lokalne   -> lokalne Lua (L_nazwa), globalne -> G.nazwa
    int/char/short    -> liczby z "zawijaniem" jak w C (W32, W8...)
    long long         -> liczby Lua (dokladne do 2^53)
    bool              -> true/false, string -> napis Lua (kopiowany jak w C++)
    tablice           -> tabele Lua od indeksu 0 (pole n = rozmiar)
    wyrazenia z efektami ubocznymi (i++, a = b...) wewnatrz innych wyrazen
    sa rozbijane na instrukcje poprzedzajace i zmienne tymczasowe (T1...).
]]

local compiler = {}

local INT = {
    char = { 8, true }, uchar = { 8, false }, short = { 16, true }, ushort = { 16, false },
    int = { 32, true }, uint = { 32, false }, ll = { 64, true }, ull = { 64, false },
}
local WRAP = { char = "W8", uchar = "WU8", short = "W16", ushort = "WU16", int = "W32", uint = "WU32" }
local TNAME = {
    char = "char", uchar = "unsigned char", short = "short", ushort = "unsigned short", int = "int",
    uint = "unsigned int", ll = "long long", ull = "unsigned long long", double = "double", bool = "bool",
    string = "string", cstr = "const char*", void = "void", ostream = "ostream", istream = "istream",
}
local SIZE = { char = 1, uchar = 1, bool = 1, short = 2, ushort = 2, int = 4, uint = 4, ll = 8, ull = 8,
    double = 8, string = 32 }
local LUA_KW = {}
for w in ([[and break do else elseif end false for function goto if in local nil not or repeat return
    then true until while]]):gmatch("%S+") do LUA_KW[w] = true end

-- stale z bibliotek: nazwa -> { kod, typ }
local CONST = {
    INT_MAX = { "2147483647", "int" }, INT_MIN = { "(-2147483648)", "int" }, UINT_MAX = { "4294967295", "uint" },
    LLONG_MAX = { "9223372036854775807", "ll" }, LLONG_MIN = { "(-9223372036854775808)", "ll" },
    LONG_MAX = { "9223372036854775807", "ll" }, LONG_MIN = { "(-9223372036854775808)", "ll" },
    ULLONG_MAX = { "18446744073709551615", "ull" }, SHRT_MAX = { "32767", "short" }, SHRT_MIN = { "(-32768)", "short" },
    CHAR_MAX = { "127", "char" }, CHAR_MIN = { "(-128)", "char" }, UCHAR_MAX = { "255", "int" },
    RAND_MAX = { "2147483647", "int" }, EOF = { "(-1)", "int" }, NULL = { "0", "int" }, npos = { "(-1)", "ll" },
    M_PI = { "3.141592653589793", "double" }, M_E = { "2.718281828459045", "double" },
    INFINITY = { "(1/0)", "double" }, DBL_MAX = { "1.7976931348623157e308", "double" },
    CLOCKS_PER_SEC = { "1000", "ll" }, EXIT_SUCCESS = { "0", "int" }, EXIT_FAILURE = { "1", "int" },
}
local CONST_VAL = { INT_MAX = 2147483647, INT_MIN = -2147483648, UINT_MAX = 4294967295, SHRT_MAX = 32767,
    CHAR_MAX = 127, RAND_MAX = 2147483647, NULL = 0, EOF = -1 }

local STREAMS = { cout = "out", cerr = "err", clog = "err", cin = "in" }
local MANIP = { endl = true, fixed = true, scientific = true, defaultfloat = true, boolalpha = true,
    noboolalpha = true, left = true, right = true, flush = true, ends = true, showpoint = true }

local function isArr(t) return type(t) == "table" end
local function isInt(t) return INT[t] ~= nil end
local function isNum(t) return INT[t] ~= nil or t == "double" or t == "bool" end
local function isStr(t) return t == "string" or t == "cstr" end
local function isCharArr(t) return isArr(t) and (t.of == "char" or t.of == "uchar") end
local function tname(t)
    if isArr(t) then return tname(t.of) .. "[" .. (t.n and tostring(t.n) or "") .. "]" end
    return TNAME[t] or tostring(t)
end
local function sameArr(a, b)
    if isArr(a) ~= isArr(b) then return false end
    if not isArr(a) then return a == b end
    return sameArr(a.of, b.of)
end

local function numLit(v)
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return string.format("%d", v) end
    if v ~= v then return "(0/0)" end
    if v == math.huge then return "(1/0)" end
    return string.format("%.17g", v)
end

local function luaStr(s)
    return '"' .. s:gsub('[%c"\\\128-\255]', function(c) return ("\\%03d"):format(c:byte()) end) .. '"'
end

local function promote(t)
    if t == "bool" or t == "char" or t == "uchar" or t == "short" or t == "ushort" then return "int" end
    return t
end

local function common(a, b)
    if a == "double" or b == "double" then return "double" end
    a, b = promote(a), promote(b)
    if a == "ull" or b == "ull" then return "ull" end
    if a == "ll" or b == "ll" then return "ll" end
    if a == "uint" or b == "uint" then return "uint" end
    return "int"
end

-- Czy wyrazenie nie ma efektow ubocznych (mozna je policzyc dwa razy)?
local function pure(n)
    local k = n.k
    if k == "num" or k == "char" or k == "str" or k == "bool" or k == "id" then return true end
    if k == "bin" then return pure(n.a) and pure(n.b) end
    if k == "un" then return n.op ~= "&" and n.op ~= "*" and pure(n.a) end
    if k == "cast" then return pure(n.e) end
    if k == "index" then return pure(n.a) and pure(n.i) end
    if k == "cond" then return pure(n.c) and pure(n.a) and pure(n.b) end
    return false
end

-- Czy w petli (bez zagniezdzonych petli) jest continue / break?
local LOOPS = { ["while"] = true, dowhile = true, ["for"] = true, foreach = true }
local function contains(n, what, inSwitch)
    if type(n) ~= "table" then return false end
    if n.k == what and not (what == "break" and inSwitch) then return true end
    if LOOPS[n.k] then return false end
    local sw = inSwitch or n.k == "switch"
    for key, v in pairs(n) do
        if type(v) == "table" and key ~= "e" and key ~= "cond" then
            if v.k then
                if contains(v, what, sw) then return true end
            else
                for _, c in ipairs(v) do
                    if contains(c, what, sw) then return true end
                end
            end
        end
    end
    return false
end

function compiler.compile(ast)
    local out = {}
    local curLine = 0
    local tempN = 0
    local scopes, globals, funcs = {}, {}, {}
    local ctx = {}          -- petle i switch (dla break / continue)
    local curFunc = nil
    local ex, lv, stmt, discard, typeOf, call

    local function emit(s) out[#out + 1] = { s, curLine } end
    local function capture(fn)
        local saved = out
        out = {}
        local a, b = fn()
        local buf = out
        out = saved
        return buf, a, b
    end
    local function append(buf) for _, l in ipairs(buf) do out[#out + 1] = l end end
    local function hasLocals(buf)
        for _, l in ipairs(buf) do
            if l[1]:match("^local ") then return true end
        end
        return false
    end
    local function err(n, msg)
        error({ line = n and n.line or curLine, col = n and n.col, msg = msg }, 0)
    end
    local function temp()
        tempN = tempN + 1
        return "T" .. tempN
    end
    local function gname(name)
        if LUA_KW[name] then return 'G["' .. name .. '"]' end
        return "G." .. name
    end

    local function pushScope() scopes[#scopes + 1] = {} end
    local function popScope() scopes[#scopes] = nil end
    local function lookup(name)
        for i = #scopes, 1, -1 do
            local s = scopes[i][name]
            if s then return s end
        end
        return globals[name]
    end

    -- ---------------------------------------------------------- konwersje
    local function toBool(code, t, n)
        if t == "bool" then return code end
        if isNum(t) then return "(" .. code .. " ~= 0)" end
        err(n, "typ " .. tname(t) .. " nie moze byc warunkiem")
    end

    local function wrapTo(t, code)
        local w = WRAP[t]
        if w then return w .. "(" .. code .. ")" end
        return "(" .. code .. ")"
    end

    -- Konwersja wartosci z typu from do to (jak niejawne konwersje C++).
    local function conv(code, from, to, n, allowCharStr)
        if from == to and not isArr(to) then return code end
        if to == "void" then return code end
        if isArr(to) or isArr(from) then
            if isArr(to) and isArr(from) and sameArr(to, from) then return code end
            if to == "string" and isCharArr(from) then return "rt.cstr(" .. code .. ")" end
            err(n, "nie mozna zamienic " .. tname(from) .. " na " .. tname(to))
        end
        if from == "void" then err(n, "wyrazenie nie ma wartosci (funkcja void)") end
        if to == "bool" then
            if not isNum(from) then err(n, "nie mozna zamienic " .. tname(from) .. " na bool") end
            return "(" .. code .. " ~= 0)"
        end
        if to == "string" or to == "cstr" then
            if isStr(from) then return code end
            if allowCharStr and (from == "char" or from == "uchar") then return "CH(" .. code .. ")" end
            if isNum(from) then
                err(n, "nie mozna zamienic liczby (" .. tname(from) .. ") na string - uzyj to_string(...)")
            end
            err(n, "nie mozna zamienic " .. tname(from) .. " na " .. tname(to))
        end
        if not isNum(to) or not isNum(from) then
            if isStr(from) and isNum(to) then
                err(n, "nie mozna zamienic napisu na liczbe - uzyj stoi(...) albo stod(...)")
            end
            err(n, "nie mozna zamienic " .. tname(from) .. " na " .. tname(to))
        end
        if from == "bool" then
            code = "(" .. code .. " and 1 or 0)"
            from = "int"
            if from == to then return code end
        end
        if to == "double" then return code end
        -- to: typ calkowity
        if from == "double" then
            code = "TRUNC(" .. code .. ")"
            from = "ll"
        end
        local fi, ti = INT[from], INT[to]
        if ti[1] == 64 then
            if to == "ull" and fi[2] then return "rt.WU64(" .. code .. ")" end
            return code
        end
        if fi[1] < ti[1] and (fi[2] == ti[2] or not fi[2]) then return code end
        return WRAP[to] .. "(" .. code .. ")"
    end

    local function defaultValue(t)
        if t == "bool" then return "false" end
        if isStr(t) then return '""' end
        return "0"
    end

    -- --------------------------------------------------- stale (rozmiary)
    local function constEval(n)
        local k = n.k
        if k == "num" or k == "char" then return n.v end
        if k == "bool" then return n.v and 1 or 0 end
        if k == "id" then
            local s = lookup(n.name)
            if s then return s.cval end
            return CONST_VAL[n.name]
        end
        if k == "un" and (n.op == "-" or n.op == "+") then
            local v = constEval(n.a)
            return v and (n.op == "-" and -v or v)
        end
        if k == "cast" then
            local v = constEval(n.e)
            if v and isInt(n.t) then v = v >= 0 and math.floor(v) or math.ceil(v) end
            return v
        end
        if k == "bin" then
            local a, b = constEval(n.a), constEval(n.b)
            if not a or not b then return nil end
            local op = n.op
            if op == "+" then return a + b end
            if op == "-" then return a - b end
            if op == "*" then return a * b end
            if op == "/" and b ~= 0 then
                local q = a / b
                if a == math.floor(a) and b == math.floor(b) then q = q >= 0 and math.floor(q) or math.ceil(q) end
                return q
            end
            if op == "%" and b ~= 0 then return math.fmod(a, b) end
            if op == "<<" then return a * 2 ^ b end
            if op == ">>" then return math.floor(a / 2 ^ b) end
        end
        if k == "sizeof" then
            local ok, v = pcall(function()
                local _, c = capture(function() return ex(n) end)
                return tonumber(c)
            end)
            return ok and v or nil
        end
        return nil
    end

    -- ---------------------------------------------------------- wyrazenia
    function typeOf(n)
        local _, _, t = capture(function() return ex(n) end)
        return t
    end

    local function streamBase(n)
        while n.k == "bin" and (n.op == "<<" or n.op == ">>") do n = n.a end
        if n.k == "id" and STREAMS[n.name] and not lookup(n.name) then return n end
        return nil
    end

    -- wartosc pod indeksem / zmienna, ktorej mozna przypisac
    function lv(n)
        if n.k == "id" then
            local s = lookup(n.name)
            if not s then
                if funcs[n.name] then err(n, "'" .. n.name .. "' to funkcja, a nie zmienna") end
                err(n, "nieznana zmienna '" .. n.name .. "'")
            end
            if s.alias then return s.alias end
            local code = s.lua
            return { get = code, t = s.t, const = s.const, name = n.name,
                set = function(v) emit(code .. " = " .. v) end }
        elseif n.k == "index" then
            local bt = typeOf(n.a)
            local ic, it = ex(n.i)
            if not (isInt(it) or it == "bool") then err(n.i, "indeks musi byc liczba calkowita, a nie " .. tname(it)) end
            ic = conv(ic, it, "ll", n.i)
            if not pure(n.i) then
                local t = temp()
                emit("local " .. t .. " = " .. ic)
                ic = t
            end
            if bt == "string" then
                local base = lv(n.a)
                return { get = "SGET(" .. base.get .. ", " .. ic .. ")", t = "char", const = base.const,
                    set = function(v) base.set("SSET(" .. base.get .. ", " .. ic .. ", " .. v .. ")") end }
            elseif isArr(bt) then
                local bc = ex(n.a)
                if not pure(n.a) then
                    local t = temp()
                    emit("local " .. t .. " = " .. bc)
                    bc = t
                end
                local code = bc .. "[" .. ic .. "]"
                local root = n.a
                while root.k == "index" do root = root.a end
                local rs = root.k == "id" and lookup(root.name)
                return { get = code, t = bt.of, const = rs and rs.const,
                    set = function(v) emit(code .. " = " .. v) end }
            end
            err(n, "indeksowac [] mozna tylko tablice i napisy, a nie " .. tname(bt))
        end
        err(n, "tu potrzebna jest zmienna (np. x albo t[i])")
    end

    local function checkWritable(l, n)
        if l.const then err(n, "nie mozna zmienic stalej" .. (l.name and (" '" .. l.name .. "'") or "")) end
        if isArr(l.t) then err(n, "nie mozna przypisac calej tablicy - kopiuj element po elemencie") end
    end

    local function strPart(code, t, n)
        if isStr(t) then return code end
        if t == "char" or t == "uchar" then return "CH(" .. code .. ")" end
        if isCharArr(t) then return "rt.cstr(" .. code .. ")" end
        if isNum(t) then err(n, "nie mozna dodac liczby do napisu - uzyj to_string(...)") end
        err(n, "nie mozna dodac " .. tname(t) .. " do napisu")
    end

    -- operator dwuargumentowy na gotowych kodach
    local function arith(op, ca, ta, cb, tb, n)
        if isArr(ta) or isArr(tb) then
            err(n, "operator " .. op .. " nie dziala dla tablic")
        end
        if op == "+" and (isStr(ta) or isStr(tb)) then
            if ta == "cstr" and tb == "cstr" then
                err(n, "nie mozna dodac dwoch napisow w cudzyslowie - uzyj string(\"...\") + \"...\"")
            end
            return "(" .. strPart(ca, ta, n) .. " .. " .. strPart(cb, tb, n) .. ")", "string"
        end
        local cmp = op == "==" or op == "!=" or op == "<" or op == ">" or op == "<=" or op == ">="
        if cmp then
            local lop = op == "!=" and "~=" or op
            if isStr(ta) or isStr(tb) then
                if not (isStr(ta) and isStr(tb)) then
                    if (ta == "char" or tb == "char") then
                        err(n, "nie mozna porownac napisu ze znakiem - uzyj \"x\" zamiast 'x' albo s[i]")
                    end
                    err(n, "nie mozna porownac " .. tname(ta) .. " z " .. tname(tb))
                end
                if ta == "cstr" and tb == "cstr" then
                    err(n, "porownanie dwoch napisow w cudzyslowie - uzyj string albo strcmp")
                end
                return "(" .. ca .. " " .. lop .. " " .. cb .. ")", "bool"
            end
            if not isNum(ta) or not isNum(tb) then err(n, "nie mozna porownac " .. tname(ta) .. " z " .. tname(tb)) end
            if ta == "bool" and tb == "bool" and (op == "==" or op == "!=") then
                return "(" .. ca .. " " .. lop .. " " .. cb .. ")", "bool"
            end
            local ct = common(ta, tb)
            return "(" .. conv(ca, ta, ct, n) .. " " .. lop .. " " .. conv(cb, tb, ct, n) .. ")", "bool"
        end
        if not isNum(ta) or not isNum(tb) then
            err(n, "operator " .. op .. " nie dziala dla typow " .. tname(ta) .. " i " .. tname(tb))
        end
        if op == "<<" or op == ">>" then
            local lt = promote(ta)
            if lt == "double" or tb == "double" then err(n, "przesuniecia bitowe wymagaja liczb calkowitych") end
            local a, b = conv(ca, ta, lt, n), conv(cb, tb, "int", n)
            if op == "<<" then
                if lt == "int" or lt == "uint" then return wrapTo(lt, "rt.SHL32(" .. a .. ", " .. b .. ")"), lt end
                return "(" .. a .. " * 2 ^ " .. b .. ")", lt
            end
            return "floor(" .. a .. " / 2 ^ " .. b .. ")", lt
        end
        local ct = common(ta, tb)
        local a, b = conv(ca, ta, ct, n), conv(cb, tb, ct, n)
        if op == "&" or op == "|" or op == "^" then
            if ct == "double" then err(n, "operator " .. op .. " wymaga liczb calkowitych") end
            local fn = op == "&" and "BAND" or (op == "|" and "BOR" or "BXOR")
            if ct == "ll" or ct == "ull" then return "rt." .. fn .. "64(" .. a .. ", " .. b .. ")", ct end
            return wrapTo(ct, "rt." .. fn .. "(" .. a .. ", " .. b .. ")"), ct
        end
        if ct == "double" then
            if op == "%" then err(n, "operator % wymaga liczb calkowitych (dla double uzyj fmod)") end
            return "(" .. a .. " " .. op .. " " .. b .. ")", "double"
        end
        if op == "/" then return "IDIV(" .. a .. ", " .. b .. ")", ct end
        if op == "%" then return "IMOD(" .. a .. ", " .. b .. ")", ct end
        if op == "*" then
            if ct == "int" then return "IMUL(" .. a .. ", " .. b .. ")", ct end
            if ct == "uint" then return "UMUL(" .. a .. ", " .. b .. ")", ct end
            return "(" .. a .. " * " .. b .. ")", ct
        end
        if op == "+" or op == "-" then
            return wrapTo(ct, a .. " " .. op .. " " .. b), ct
        end
        err(n, "nieznany operator " .. op)
    end

    -- ------------------------------------------------------- strumienie
    local function outItem(item)
        if item.k == "id" and MANIP[item.name] and not lookup(item.name) then
            local m = item.name
            if m == "endl" then emit("rt.endl()")
            elseif m == "ends" then emit('OUTS("\\000")')
            elseif m == "flush" then emit("rt.flush()")
            elseif m == "fixed" or m == "scientific" or m == "defaultfloat" then emit('rt.floatmode("' .. m .. '")')
            elseif m == "boolalpha" or m == "noboolalpha" then emit("rt.boolalpha(" .. tostring(m == "boolalpha") .. ")")
            elseif m == "left" or m == "right" then emit('rt.align("' .. m .. '")')
            elseif m == "showpoint" then emit("rt.showpoint(true)") end
            return
        end
        if item.k == "call" and item.f.k == "id" and not lookup(item.f.name) then
            local m = item.f.name
            if m == "setprecision" or m == "setw" or m == "setfill" then
                if #item.args ~= 1 then err(item, m .. " wymaga jednego argumentu") end
                local c, t = ex(item.args[1])
                emit("rt." .. m .. "(" .. conv(c, t, m == "setfill" and "char" or "int", item) .. ")")
                return
            end
        end
        local c, t = ex(item)
        if isStr(t) then emit("OUTS(" .. c .. ")")
        elseif t == "char" or t == "uchar" then emit("OUTC(" .. c .. ")")
        elseif t == "bool" then emit("OUTB(" .. c .. ")")
        elseif isInt(t) then emit("OUTI(" .. c .. ")")
        elseif t == "double" then emit("OUTF(" .. c .. ")")
        elseif isCharArr(t) then emit("OUTS(rt.cstr(" .. c .. "))")
        elseif isArr(t) then err(item, "nie mozna wypisac calej tablicy - wypisz elementy w petli")
        elseif t == "void" then err(item, "nie mozna wypisac wyniku funkcji void")
        else err(item, "nie mozna wypisac wartosci typu " .. tname(t)) end
    end

    local function inItem(item)
        local l = lv(item)
        checkWritable(l, item)
        local t = l.t
        local reader
        if isInt(t) then reader = "rt.inInt()"
        elseif t == "double" then reader = "rt.inNum()"
        elseif t == "bool" then reader = "rt.inInt()"
        elseif t == "string" then reader = "rt.inWord()"
        else err(item, "nie mozna wczytac wartosci typu " .. tname(t)) end
        if t == "char" or t == "uchar" then reader = "rt.inChar()" end
        local v = temp()
        emit("local " .. v .. " = " .. reader)
        emit("if " .. v .. " ~= nil then")
        local src = (t == "string") and "string" or ((t == "char" or t == "uchar") and "char"
            or (t == "double" and "double" or "ll"))
        l.set(conv(v, src, t, item))
        emit("end")
    end

    local function stream(n, base)
        local kind = STREAMS[base.name]
        local items = {}
        local x = n
        while x ~= base do
            local wantOp = kind == "in" and ">>" or "<<"
            if x.op ~= wantOp then
                err(x, kind == "in" and "cin uzywa operatora >>" or base.name .. " uzywa operatora <<")
            end
            table.insert(items, 1, x.b)
            x = x.a
        end
        if kind == "in" then
            for _, it in ipairs(items) do inItem(it) end
            return "CINOK()", "bool"
        end
        if kind == "err" then emit("rt.cerr(true)") end
        for _, it in ipairs(items) do outItem(it) end
        if kind == "err" then emit("rt.cerr(false)") end
        return "nil", "ostream"
    end

    -- ------------------------------------------------------ inkrementacja
    local function incdec(n, wantValue)
        local l = lv(n.a)
        checkWritable(l, n)
        if not isNum(l.t) or l.t == "bool" then err(n, "operator " .. n.op .. " nie dziala dla " .. tname(l.t)) end
        local d = n.op == "++" and " + 1" or " - 1"
        local t = l.t
        local function step(code)
            if t == "double" then return "(" .. code .. d .. ")" end
            return wrapTo(t, code .. d)
        end
        if not wantValue then
            l.set(step(l.get))
            return
        end
        if n.k == "pre" then
            l.set(step(l.get))
            return l.get, t
        end
        local tv = temp()
        emit("local " .. tv .. " = " .. l.get)
        l.set(step(tv))
        return tv, t
    end

    local function assign(n, wantValue)
        if n.b.k == "initlist" then err(n.b, "lista {...} mozna uzyc tylko przy deklaracji tablicy") end
        local l = lv(n.a)
        checkWritable(l, n)
        local c, t = ex(n.b)
        local v
        if n.op == "=" then
            v = conv(c, t, l.t, n.b, true)
        else
            local op = n.op:sub(1, -2)
            if l.t == "string" then
                if op ~= "+" then err(n, "operator " .. n.op .. " nie dziala dla string") end
                v = "(" .. l.get .. " .. " .. strPart(c, t, n.b) .. ")"
            else
                local rc, rtp = arith(op, l.get, l.t, c, t, n)
                v = conv(rc, rtp, l.t, n)
            end
        end
        l.set(v)
        if wantValue then return l.get, l.t end
    end

    -- -------------------------------------------------- funkcje wbudowane
    local B = {}           -- nazwa -> function(n, args) -> kod, typ
    local function argc(n, args, lo, hi, name)
        if #args < lo or #args > (hi or lo) then
            local want = (hi and hi ~= lo) and (lo .. "-" .. hi) or tostring(lo)
            err(n, (name or n.f.name) .. " wymaga " .. want .. " argumentow, podano " .. #args)
        end
    end
    local function argAs(a, t, n)
        local c, at = ex(a)
        return conv(c, at, t, a)
    end
    local function argNum(a)
        local c, t = ex(a)
        if not isNum(t) then err(a, "oczekiwano liczby, a jest " .. tname(t)) end
        return conv(c, t, "double", a), t
    end

    local MATH1 = {
        sqrt = "math.sqrt", sin = "math.sin", cos = "math.cos", tan = "math.tan", asin = "math.asin",
        acos = "math.acos", atan = "math.atan", exp = "math.exp", log = "math.log", floor = "math.floor",
        ceil = "math.ceil", fabs = "math.abs", log10 = "rt.log10", log2 = "rt.log2", round = "rt.round",
        trunc = "TRUNC", cbrt = "rt.cbrt", sinh = "rt.sinh", cosh = "rt.cosh", tanh = "rt.tanh",
    }
    for name, fn in pairs(MATH1) do
        B[name] = function(n, args)
            argc(n, args, 1)
            local c = argNum(args[1])
            return fn .. "(" .. c .. ")", "double"
        end
    end
    B.pow = function(n, args)
        argc(n, args, 2)
        return "(" .. argNum(args[1]) .. " ^ " .. argNum(args[2]) .. ")", "double"
    end
    B.atan2 = function(n, args)
        argc(n, args, 2)
        return "rt.atan2(" .. argNum(args[1]) .. ", " .. argNum(args[2]) .. ")", "double"
    end
    B.fmod = function(n, args)
        argc(n, args, 2)
        return "math.fmod(" .. argNum(args[1]) .. ", " .. argNum(args[2]) .. ")", "double"
    end
    B.hypot = function(n, args)
        argc(n, args, 2)
        return "rt.hypot(" .. argNum(args[1]) .. ", " .. argNum(args[2]) .. ")", "double"
    end
    local function absFn(n, args)
        argc(n, args, 1)
        local c, t = ex(args[1])
        if not isNum(t) then err(args[1], "abs wymaga liczby") end
        if t == "double" then return "math.abs(" .. c .. ")", "double" end
        local pt = promote(t)
        return wrapTo(pt, "math.abs(" .. conv(c, t, pt, n) .. ")"), pt
    end
    B.abs, B.labs, B.llabs = absFn, absFn, absFn
    local function minmax(fn)
        return function(n, args)
            argc(n, args, 2)
            local ca, ta = ex(args[1])
            local cb, tb = ex(args[2])
            if isStr(ta) and isStr(tb) then
                return "rt.s" .. fn .. "(" .. ca .. ", " .. cb .. ")", "string"
            end
            if not isNum(ta) or not isNum(tb) then err(n, fn .. " wymaga dwoch liczb albo dwoch napisow") end
            local ct = (ta == tb) and ta or common(ta, tb)
            if ct == "bool" then ct = "int" end
            return "math." .. fn .. "(" .. conv(ca, ta, ct, n) .. ", " .. conv(cb, tb, ct, n) .. ")", ct
        end
    end
    B.max, B.min = minmax("max"), minmax("min")
    B.swap = function(n, args)
        argc(n, args, 2)
        local a, b = lv(args[1]), lv(args[2])
        checkWritable(a, args[1])
        checkWritable(b, args[2])
        if not sameArr(a.t, b.t) and not (isNum(a.t) and isNum(b.t)) then
            err(n, "swap: rozne typy " .. tname(a.t) .. " i " .. tname(b.t))
        end
        local t = temp()
        emit("local " .. t .. " = " .. a.get)
        a.set(conv(b.get, b.t, a.t, n))
        b.set(conv(t, a.t, b.t, n))
        return "", "void"
    end
    B.gcd = function(n, args)
        argc(n, args, 2)
        local ca, ta = ex(args[1])
        local cb, tb = ex(args[2])
        local ct = common(ta, tb)
        return "rt.gcd(" .. conv(ca, ta, ct, n) .. ", " .. conv(cb, tb, ct, n) .. ")", ct
    end
    B.__gcd = B.gcd

    -- napisy
    B.to_string = function(n, args)
        argc(n, args, 1)
        local c, t = ex(args[1])
        if t == "double" then return "rt.dtos(" .. c .. ")", "string" end
        if not isNum(t) then err(args[1], "to_string wymaga liczby") end
        return "rt.itos(" .. conv(c, t, "ll", n) .. ")", "string"
    end
    for _, name in ipairs { "stoi", "stol", "stoll", "atoi", "atol", "atoll" } do
        B[name] = function(n, args)
            argc(n, args, 1, 2)
            local c, t = ex(args[1])
            if isCharArr(t) then c = "rt.cstr(" .. c .. ")" elseif not isStr(t) then err(args[1], name .. " wymaga napisu") end
            local base = args[2] and argAs(args[2], "int", n) or "10"
            local rtp = (name == "stoi" or name == "atoi") and "int" or "ll"
            return "rt.stoi(" .. c .. ", " .. base .. ", " .. tostring(name:sub(1, 1) == "a") .. ")", rtp
        end
    end
    for _, name in ipairs { "stod", "stof", "stold", "atof" } do
        B[name] = function(n, args)
            argc(n, args, 1)
            local c, t = ex(args[1])
            if isCharArr(t) then c = "rt.cstr(" .. c .. ")" elseif not isStr(t) then err(args[1], name .. " wymaga napisu") end
            return "rt.stod(" .. c .. ", " .. tostring(name == "atof") .. ")", "double"
        end
    end
    B.string = function(n, args)
        if #args == 0 then return '""', "string" end
        if #args == 1 then
            local c, t = ex(args[1])
            if isCharArr(t) then return "rt.cstr(" .. c .. ")", "string" end
            if not isStr(t) then err(args[1], "string(...) wymaga napisu") end
            return c, "string"
        end
        argc(n, args, 2, 2, "string")
        return "string.rep(CH(" .. argAs(args[2], "char", n) .. "), " .. argAs(args[1], "ll", n) .. ")", "string"
    end
    for _, name in ipairs { "isdigit", "isalpha", "isalnum", "isspace", "isupper", "islower", "ispunct",
        "isxdigit", "isprint", "iscntrl" } do
        B[name] = function(n, args)
            argc(n, args, 1)
            return "rt." .. name .. "(" .. argAs(args[1], "int", n) .. ")", "bool"
        end
    end
    B.toupper = function(n, args)
        argc(n, args, 1)
        return "rt.toupper(" .. argAs(args[1], "int", n) .. ")", "int"
    end
    B.tolower = function(n, args)
        argc(n, args, 1)
        return "rt.tolower(" .. argAs(args[1], "int", n) .. ")", "int"
    end

    -- C: tablice znakow
    local function strArg(a)
        local c, t = ex(a)
        if isStr(t) or isCharArr(t) then return c end
        err(a, "oczekiwano napisu albo tablicy char[]")
    end
    B.strlen = function(n, args)
        argc(n, args, 1)
        return "rt.strlen(" .. strArg(args[1]) .. ")", "ll"
    end
    B.strcmp = function(n, args)
        argc(n, args, 2)
        return "rt.strcmp(" .. strArg(args[1]) .. ", " .. strArg(args[2]) .. ")", "int"
    end
    local function charArrTarget(a, name)
        local c, t = ex(a)
        if not isCharArr(t) then err(a, name .. ": pierwszy argument musi byc tablica char[]") end
        return c
    end
    B.strcpy = function(n, args)
        argc(n, args, 2)
        emit("rt.strcpy(" .. charArrTarget(args[1], "strcpy") .. ", " .. strArg(args[2]) .. ")")
        return "", "void"
    end
    B.strcat = function(n, args)
        argc(n, args, 2)
        emit("rt.strcat(" .. charArrTarget(args[1], "strcat") .. ", " .. strArg(args[2]) .. ")")
        return "", "void"
    end
    B.memset = function(n, args)
        argc(n, args, 3)
        local c, t = ex(args[1])
        if not isArr(t) then err(args[1], "memset dziala tylko na tablicach") end
        local base = t
        while isArr(base) do base = base.of end
        ex(args[3])
        emit("rt.memset(" .. c .. ", " .. argAs(args[2], "int", n) .. ", " .. luaStr(base) .. ")")
        return "", "void"
    end

    -- wejscie / wyjscie C
    B.printf = function(n, args)
        if #args < 1 then err(n, "printf wymaga formatu") end
        local parts = {}
        for i, a in ipairs(args) do
            local c, t = ex(a)
            if i == 1 and not (isStr(t) or isCharArr(t)) then err(a, "pierwszy argument printf to napis z formatem") end
            if t == "bool" then c = "(" .. c .. " and 1 or 0)" end
            if t == "void" then err(a, "funkcja void nie ma wartosci") end
            parts[#parts + 1] = c
        end
        return "rt.printf(" .. table.concat(parts, ", ") .. ")", "int"
    end
    B.puts = function(n, args)
        argc(n, args, 1)
        return "rt.puts(" .. strArg(args[1]) .. ")", "int"
    end
    B.putchar = function(n, args)
        argc(n, args, 1)
        return "rt.putchar(" .. argAs(args[1], "int", n) .. ")", "int"
    end
    B.getchar = function(n, args)
        argc(n, args, 0)
        return "rt.getchar()", "int"
    end
    B.fgets = function(n, args)
        argc(n, args, 3)
        local target = charArrTarget(args[1], "fgets")
        local size = argAs(args[2], "int", n)
        if not (args[3].k == "id" and args[3].name == "stdin") then err(args[3], "fgets czyta tylko z stdin") end
        return "rt.fgets(" .. target .. ", " .. size .. ")", "bool"
    end
    B.scanf = function(n, args)
        if #args < 1 or args[1].k ~= "str" then err(n, "pierwszy argument scanf musi byc napisem w cudzyslowie") end
        local fmt = args[1].v
        -- typy kolejnych pol formatu
        local specs = {}
        local i = 1
        while i <= #fmt do
            local c = fmt:sub(i, i)
            if c == "%" then
                local spec = fmt:match("^%%%*?%d*[hlLqjzt]*[diuoxXfFeEgGaAcs%%]", i) or fmt:match("^%%%*?%d*%[%^?%]?[^%]]*%]", i)
                if not spec then err(args[1], "nieobslugiwany format scanf przy: " .. fmt:sub(i, i + 4)) end
                local conv_ = spec:sub(-1)
                if spec:sub(2, 2) ~= "*" and conv_ ~= "%" then
                    local kind
                    if conv_:match("[diuoxX]") then kind = "ll"
                    elseif conv_:match("[fFeEgGaA]") then kind = "double"
                    elseif conv_ == "c" then kind = "char"
                    else kind = "string" end
                    specs[#specs + 1] = kind
                end
                i = i + #spec
            else
                i = i + 1
            end
        end
        if #specs ~= #args - 1 then
            err(n, ("scanf: format ma %d pol, a podano %d zmiennych"):format(#specs, #args - 1))
        end
        local r = temp()
        emit("local " .. r .. " = rt.scanf(" .. luaStr(fmt) .. ")")
        for k = 2, #args do
            local a = args[k]
            local kind = specs[k - 1]
            if a.k == "un" and a.op == "&" then
                local l = lv(a.a)
                checkWritable(l, a)
                emit("if " .. r .. ".n >= " .. (k - 1) .. " then")
                if kind == "string" and l.t ~= "string" then err(a, "%s wymaga tablicy char[] albo string") end
                l.set(conv(r .. "[" .. (k - 1) .. "]", kind, l.t, a))
                emit("end")
            else
                local c, t = ex(a)
                if not isCharArr(t) then err(a, "scanf potrzebuje adresu zmiennej, np. &x") end
                if kind ~= "string" then err(a, "tablica char[] pasuje tylko do %s") end
                emit("if " .. r .. ".n >= " .. (k - 1) .. " then rt.strcpy(" .. c .. ", " .. r .. "[" .. (k - 1) .. "]) end")
            end
        end
        return r .. ".ret", "int"
    end
    B.getline = function(n, args)
        argc(n, args, 2, 3)
        if not (args[1].k == "id" and args[1].name == "cin") then err(args[1], "getline czyta tylko z cin") end
        local l = lv(args[2])
        if l.t ~= "string" then err(args[2], "getline wymaga zmiennej typu string") end
        local delim = args[3] and argAs(args[3], "char", n) or "10"
        local v = temp()
        emit("local " .. v .. " = rt.getline(" .. delim .. ")")
        emit("if " .. v .. " ~= nil then")
        l.set(v)
        emit("end")
        return "CINOK()", "bool"
    end

    -- inne
    B.rand = function(n, args)
        argc(n, args, 0)
        return "rt.rand()", "int"
    end
    B.srand = function(n, args)
        argc(n, args, 1)
        emit("rt.srand(" .. argAs(args[1], "ll", n) .. ")")
        return "", "void"
    end
    B.time = function(n, args)
        argc(n, args, 0, 1)
        if args[1] then ex(args[1]) end
        return "rt.time()", "ll"
    end
    B.clock = function(n, args)
        argc(n, args, 0)
        return "rt.clock()", "ll"
    end
    B.exit = function(n, args)
        argc(n, args, 1)
        emit("rt.exit(" .. argAs(args[1], "int", n) .. ")")
        return "", "void"
    end
    B.system = function(n, args)
        argc(n, args, 1)
        return "rt.system(" .. strArg(args[1]) .. ")", "int"
    end
    B.sync_with_stdio = function() return "", "void" end

    -- sort / reverse: tablice (a, a + n) i napisy (s.begin(), s.end())
    local function rangeEnd(a)
        -- zwraca { arr = kod, off = kod } albo { str = lvalue, off = kod }
        if a.k == "member" or (a.k == "call" and a.f.k == "member") then
            local m = a.k == "call" and a.f or a
            if m.name == "begin" or m.name == "end" then
                local l = lv(m.a)
                if l.t ~= "string" then err(a, "begin()/end() dziala tylko dla string") end
                return { str = l, off = m.name == "begin" and "0" or ("#" .. l.get) }
            end
        end
        if a.k == "bin" and (a.op == "+" or a.op == "-") then
            local r = rangeEnd(a.a)
            if r then
                local c = argAs(a.b, "ll", a)
                r.off = "(" .. r.off .. " " .. a.op .. " " .. c .. ")"
                return r
            end
        end
        local ok, t2 = pcall(typeOf, a)
        if ok and isArr(t2) then return { arr = ex(a), off = "0", t = t2 } end
        return nil
    end
    local function rangeArgs(n, args, name)
        local r1, r2 = rangeEnd(args[1]), rangeEnd(args[2])
        if not r1 or not r2 then err(n, name .. " obsluguje (tablica, tablica + n) albo (s.begin(), s.end())") end
        return r1, r2
    end
    B.sort = function(n, args)
        argc(n, args, 2, 3)
        local r1, r2 = rangeArgs(n, args, "sort")
        local cmp = "nil"
        if args[3] then
            local a = args[3]
            if a.k == "cmp" then cmp = luaStr(a.name)
            elseif a.k == "id" and funcs[a.name] then
                local f = funcs[a.name]
                if f.ret ~= "bool" or #f.params ~= 2 then
                    err(a, "funkcja porownujaca dla sort musi miec 2 parametry i zwracac bool")
                end
                cmp = gname(a.name)
            else err(a, "trzecim argumentem sort moze byc greater<typ>() albo nazwa funkcji") end
        end
        if r1.str then
            r1.str.set("rt.sortstr(" .. r1.str.get .. ", " .. r1.off .. ", " .. r2.off .. ", " .. cmp .. ")")
        else
            emit("rt.sortarr(" .. r1.arr .. ", " .. r1.off .. ", " .. r2.off .. ", " .. cmp .. ")")
        end
        return "", "void"
    end
    B.reverse = function(n, args)
        argc(n, args, 2)
        local r1, r2 = rangeArgs(n, args, "reverse")
        if r1.str then
            r1.str.set("rt.revstr(" .. r1.str.get .. ", " .. r1.off .. ", " .. r2.off .. ")")
        else
            emit("rt.revarr(" .. r1.arr .. ", " .. r1.off .. ", " .. r2.off .. ")")
        end
        return "", "void"
    end

    -- metody: napisy i strumienie
    local function method(n, m)
        local obj, name, args = m.a, m.name, n.args
        if obj.k == "id" and STREAMS[obj.name] and not lookup(obj.name) then
            local s = obj.name
            if s == "cin" then
                if name == "ignore" then
                    local cnt = args[1] and argAs(args[1], "ll", n) or "1"
                    local delim = args[2] and argAs(args[2], "int", n) or "nil"
                    emit("rt.ignore(" .. cnt .. ", " .. delim .. ")")
                    return "", "void"
                elseif name == "get" then
                    if #args == 0 then return "rt.getchar()", "int" end
                    local l = lv(args[1])
                    local v = temp()
                    emit("local " .. v .. " = rt.getchar()")
                    emit("if " .. v .. " >= 0 then")
                    l.set(conv(v, "int", l.t, n))
                    emit("end")
                    return "CINOK()", "bool"
                elseif name == "eof" then return "rt.eof()", "bool"
                elseif name == "fail" then return "(not CINOK())", "bool"
                elseif name == "good" then return "CINOK()", "bool"
                elseif name == "clear" then
                    emit("rt.cinclear()")
                    return "", "void"
                elseif name == "tie" then return "", "void"
                end
            else
                if name == "precision" then
                    emit("rt.setprecision(" .. argAs(args[1], "int", n) .. ")")
                    return "", "void"
                elseif name == "flush" then
                    emit("rt.flush()")
                    return "", "void"
                elseif name == "tie" or name == "sync_with_stdio" then
                    return "", "void"
                elseif name == "setf" then
                    if args[1] and args[1].k == "id" and MANIP[args[1].name] then outItem(args[1]) end
                    return "", "void"
                end
            end
            err(n, s .. "." .. name .. "() nie jest obslugiwane")
        end
        local t = typeOf(obj)
        if isArr(t) then err(n, "tablice w C++ nie maja metod (." .. name .. ") - rozmiar trzeba pamietac samemu") end
        if t ~= "string" then err(n, "typ " .. tname(t) .. " nie ma metody ." .. name .. "()") end
        local function S() return ex(obj) end
        if name == "size" or name == "length" then
            argc(n, args, 0, 0, name)
            return "#" .. S(), "ll"
        elseif name == "empty" then
            return "(#" .. S() .. " == 0)", "bool"
        elseif name == "substr" then
            argc(n, args, 1, 2, "substr")
            local s = S()
            return "rt.substr(" .. s .. ", " .. argAs(args[1], "ll", n) .. ", "
                .. (args[2] and argAs(args[2], "ll", n) or "nil") .. ")", "string"
        elseif name == "find" or name == "rfind" then
            argc(n, args, 1, 2, name)
            local s = S()
            local c, at = ex(args[1])
            return "rt." .. name .. "(" .. s .. ", " .. strPart(c, at, args[1]) .. ", "
                .. (args[2] and argAs(args[2], "ll", n) or "nil") .. ")", "ll"
        elseif name == "at" then
            argc(n, args, 1, 1, "at")
            return "SGET(" .. S() .. ", " .. argAs(args[1], "ll", n) .. ")", "char"
        elseif name == "back" then
            local s = S()
            return "SGET(" .. s .. ", #" .. s .. " - 1)", "char"
        elseif name == "front" then
            return "SGET(" .. S() .. ", 0)", "char"
        elseif name == "c_str" or name == "data" then
            return S(), "cstr"
        elseif name == "compare" then
            argc(n, args, 1, 1, "compare")
            return "rt.strcmp(" .. S() .. ", " .. strArg(args[1]) .. ")", "int"
        end
        -- metody zmieniajace napis
        local l = lv(obj)
        checkWritable(l, n)
        if name == "push_back" then
            argc(n, args, 1, 1, name)
            l.set("(" .. l.get .. " .. CH(" .. argAs(args[1], "char", n) .. "))")
        elseif name == "pop_back" then
            l.set("rt.popback(" .. l.get .. ")")
        elseif name == "append" then
            argc(n, args, 1, 1, name)
            local c, at = ex(args[1])
            l.set("(" .. l.get .. " .. " .. strPart(c, at, args[1]) .. ")")
        elseif name == "clear" then
            l.set('""')
        elseif name == "insert" then
            argc(n, args, 2, 2, name)
            local p = argAs(args[1], "ll", n)
            local c, at = ex(args[2])
            l.set("rt.sinsert(" .. l.get .. ", " .. p .. ", " .. strPart(c, at, args[2]) .. ")")
        elseif name == "erase" then
            argc(n, args, 0, 2, name)
            l.set("rt.serase(" .. l.get .. ", " .. (args[1] and argAs(args[1], "ll", n) or "0") .. ", "
                .. (args[2] and argAs(args[2], "ll", n) or "nil") .. ")")
        elseif name == "replace" then
            argc(n, args, 3, 3, name)
            local p, len = argAs(args[1], "ll", n), argAs(args[2], "ll", n)
            local c, at = ex(args[3])
            l.set("rt.sreplace(" .. l.get .. ", " .. p .. ", " .. len .. ", " .. strPart(c, at, args[3]) .. ")")
        else
            err(n, "string nie ma metody ." .. name .. "() (albo nie jest jeszcze obslugiwana)")
        end
        return "", "void"
    end

    local function userCall(n, f)
        local args = n.args
        if not f.defined then err(n, "funkcja '" .. f.name .. "' jest zadeklarowana, ale nigdzie nie ma jej tresci") end
        if #args ~= #f.params then
            err(n, ("funkcja %s wymaga %d argumentow, podano %d"):format(f.name, #f.params, #args))
        end
        local parts = {}
        for i, a in ipairs(args) do
            local c, t = ex(a)
            local pt = f.params[i].t
            if isArr(pt) and not isArr(t) then
                err(a, "argument " .. i .. " funkcji " .. f.name .. " musi byc tablica " .. tname(pt))
            end
            parts[i] = conv(c, t, pt, a)
        end
        return gname(f.name) .. "(" .. table.concat(parts, ", ") .. ")", f.ret
    end

    function call(n)
        local f = n.f
        if f.k == "member" then return method(n, f) end
        if f.k ~= "id" then err(n, "to nie jest funkcja") end
        local name = f.name
        if lookup(name) then err(n, "'" .. name .. "' to zmienna, a nie funkcja") end
        if funcs[name] then return userCall(n, funcs[name]) end
        if B[name] then return B[name](n, n.args) end
        if name == "setprecision" or name == "setw" or name == "setfill" then
            err(n, name .. " mozna uzyc tylko w cout << ...")
        end
        err(n, "nieznana funkcja '" .. name .. "'")
    end

    local function sizeofType(t, dims, n)
        local s = SIZE[t]
        if not s then err(n, "nieznany rozmiar typu " .. tname(t)) end
        for _, d in ipairs(dims or {}) do
            local v = constEval(d)
            if not v then err(d, "rozmiar tablicy w sizeof musi byc stala") end
            s = s * v
        end
        return s
    end
    local function sizeofValue(t, n)
        if isArr(t) then
            if not t.n then err(n, "sizeof tablicy o nieznanym (zmiennym) rozmiarze") end
            return t.n * sizeofValue(t.of, n)
        end
        return sizeofType(t, nil, n)
    end

    function ex(n)
        local k = n.k
        if k == "num" then return numLit(n.v), n.t end
        if k == "char" then return tostring(n.v), "char" end
        if k == "str" then return luaStr(n.v), "cstr" end
        if k == "bool" then return tostring(n.v), "bool" end
        if k == "id" then
            local s = lookup(n.name)
            if s then
                if s.alias then return s.alias.get, s.alias.t end
                return s.lua, s.t
            end
            local c = CONST[n.name]
            if c then return c[1], c[2] end
            if funcs[n.name] or B[n.name] then err(n, "funkcje '" .. n.name .. "' trzeba wywolac z nawiasami: " .. n.name .. "(...)") end
            if STREAMS[n.name] then err(n, n.name .. " mozna uzyc tylko z operatorem " .. (n.name == "cin" and ">>" or "<<")) end
            if MANIP[n.name] then err(n, n.name .. " mozna uzyc tylko w cout << ...") end
            if n.name == "stdin" or n.name == "stdout" then err(n, n.name .. " mozna uzyc tylko w fgets") end
            err(n, "nieznana nazwa '" .. n.name .. "' (brak deklaracji?)")
        end
        if k == "bin" then
            local op = n.op
            if op == "<<" or op == ">>" then
                local base = streamBase(n)
                if base then return stream(n, base) end
            end
            if op == "&&" or op == "||" then
                local ca, ta = ex(n.a)
                ca = toBool(ca, ta, n.a)
                local buf, cb, tb = capture(function() return ex(n.b) end)
                cb = toBool(cb, tb, n.b)
                local lop = op == "&&" and " and " or " or "
                if #buf == 0 then return "(" .. ca .. lop .. cb .. ")", "bool" end
                local t = temp()
                emit("local " .. t .. " = " .. ca)
                emit((op == "&&" and "if " or "if not ") .. t .. " then")
                append(buf)
                emit(t .. " = " .. cb)
                emit("end")
                return t, "bool"
            end
            local ca, ta = ex(n.a)
            local cb, tb = ex(n.b)
            return arith(op, ca, ta, cb, tb, n)
        end
        if k == "un" then
            local op = n.op
            if op == "&" then err(n, "operator & (adres zmiennej) jest obslugiwany tylko w scanf") end
            if op == "*" then err(n, "wskazniki (*) nie sa jeszcze obslugiwane (to poziom 2)") end
            if op == "-" and n.a.k == "num" then return "(-" .. numLit(n.a.v) .. ")", n.a.t end
            local c, t = ex(n.a)
            if op == "!" then return "(not " .. toBool(c, t, n.a) .. ")", "bool" end
            if not isNum(t) then err(n, "operator " .. op .. " nie dziala dla " .. tname(t)) end
            local pt = promote(t)
            c = conv(c, t, pt, n)
            if op == "+" then return c, pt end
            if op == "-" then
                if pt == "double" or pt == "ll" then return "(-" .. c .. ")", pt end
                return wrapTo(pt, "-" .. c), pt
            end
            if op == "~" then
                if pt == "double" then err(n, "operator ~ wymaga liczby calkowitej") end
                if pt == "uint" then return "(4294967295 - " .. c .. ")", pt end
                return "(-" .. c .. " - 1)", pt
            end
        end
        if k == "pre" or k == "post" then return incdec(n, true) end
        if k == "assign" then return assign(n, true) end
        if k == "comma" then
            discard(n.a)
            return ex(n.b)
        end
        if k == "cond" then
            local cc, ct = ex(n.c)
            cc = toBool(cc, ct, n.c)
            local bufA, ca, ta = capture(function() return ex(n.a) end)
            local bufB, cb, tb = capture(function() return ex(n.b) end)
            local rtp
            if isStr(ta) and isStr(tb) then
                rtp = (ta == "cstr" and tb == "cstr") and "cstr" or "string"
            elseif isNum(ta) and isNum(tb) then
                rtp = (ta == tb) and ta or common(ta, tb)
            elseif ta == "void" and tb == "void" then
                rtp = "void"
            else
                err(n, "?: - rozne typy " .. tname(ta) .. " i " .. tname(tb))
            end
            if rtp == "void" then err(n, "?: z funkcjami void mozna uzyc tylko jako osobnej instrukcji") end
            ca, cb = conv(ca, ta, rtp, n.a), conv(cb, tb, rtp, n.b)
            if #bufA == 0 and #bufB == 0 and rtp ~= "bool" then
                return "(" .. cc .. " and " .. ca .. " or " .. cb .. ")", rtp
            end
            local t = temp()
            emit("local " .. t)
            emit("if " .. cc .. " then")
            append(bufA)
            emit(t .. " = " .. ca)
            emit("else")
            append(bufB)
            emit(t .. " = " .. cb)
            emit("end")
            return t, rtp
        end
        if k == "call" then return call(n) end
        if k == "index" then
            local bt = typeOf(n.a)
            if isArr(bt) or bt == "string" then
                local l = lv(n)
                return l.get, l.t
            end
            if bt == "cstr" then
                local c = ex(n.a)
                return "SGET(" .. c .. ", " .. argAs(n.i, "ll", n) .. ")", "char"
            end
            err(n, "indeksowac [] mozna tylko tablice i napisy, a nie " .. tname(bt))
        end
        if k == "member" then
            err(n, "brakuje nawiasow: ." .. n.name .. "()")
        end
        if k == "cast" then
            local c, t = ex(n.e)
            if n.t == "string" and (isStr(t) or isCharArr(t)) then return conv(c, t, "string", n), "string" end
            if not isNum(t) then err(n, "nie mozna rzutowac " .. tname(t) .. " na " .. tname(n.t)) end
            return conv(c, t, n.t, n), n.t
        end
        if k == "sizeof" then
            if n.t then return tostring(sizeofType(n.t, n.dims, n)), "ll" end
            local t = typeOf(n.e)
            return tostring(sizeofValue(t, n)), "ll"
        end
        if k == "initlist" then err(n, "lista {...} mozna uzyc tylko przy deklaracji") end
        if k == "cmp" then err(n, n.name .. "<...>() mozna uzyc tylko w sort") end
        err(n, "nieobslugiwane wyrazenie (" .. tostring(k) .. ")")
    end

    -- wyrazenie jako instrukcja (wynik pomijany)
    function discard(n)
        local k = n.k
        if k == "assign" then return assign(n, false) end
        if k == "pre" or k == "post" then return incdec(n, false) end
        if k == "comma" then
            discard(n.a)
            return discard(n.b)
        end
        if k == "cond" then
            local cc, ct = ex(n.c)
            emit("if " .. toBool(cc, ct, n.c) .. " then")
            discard(n.a)
            emit("else")
            discard(n.b)
            emit("end")
            return
        end
        local c, t = ex(n)
        if c == "" or c == "nil" or t == "ostream" then return end
        if c:match("^[%w_%.%[%]\"]+%b()$") and not c:match("^CINOK") then
            emit(c)
        elseif k ~= "bin" or not streamBase(n) then
            emit("local _ = " .. c)
        end
    end

    -- ---------------------------------------------------------- deklaracje
    local function arrayType(base, dims, n)
        local t = base
        for i = #dims, 1, -1 do
            local d = dims[i]
            local cv = d and constEval(d)
            if cv and cv <= 0 then err(d, "rozmiar tablicy musi byc dodatni") end
            t = { k = "array", of = t, n = cv }
        end
        return t
    end

    -- kod inicjalizacji listy {..} dla tablicy typu t
    local function initListCode(list, t, n)
        local parts = {}
        if t.n and #list.items > t.n then err(list, "za duzo elementow w liscie (tablica ma " .. t.n .. ")") end
        for i, item in ipairs(list.items) do
            if isArr(t.of) then
                if item.k == "initlist" then
                    parts[i] = initListCode(item, t.of, n)
                elseif item.k == "str" and isCharArr(t.of) then
                    parts[i] = "rt.strbytes(" .. luaStr(item.v) .. ")"
                else
                    err(item, "oczekiwano listy {...} dla wiersza tablicy")
                end
            else
                if item.k == "initlist" then err(item, "za duzo nawiasow {} w liscie") end
                local c, it = ex(item)
                parts[i] = conv(c, it, t.of, item)
            end
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end

    -- deklaracja jednej zmiennej; zwraca kod nazwy (lokalnej albo G.x)
    local function declVar(d, base, isConst, isGlobal)
        local name = d.name
        if d.ref then err(d, "referencje (&) nie sa jeszcze obslugiwane (to poziom 2)") end
        if isGlobal then
            if globals[name] or funcs[name] then err(d, "'" .. name .. "' jest juz zadeklarowane") end
        else
            local sc = scopes[#scopes]
            if sc[name] then err(d, "zmienna '" .. name .. "' jest juz zadeklarowana w tym bloku") end
            if sc.__conflict and sc.__conflict[name] then
                err(d, "zmienna '" .. name .. "' jest juz zadeklarowana w naglowku petli for")
            end
        end
        if base == "void" then err(d, "zmienna nie moze miec typu void") end
        local lua = isGlobal and gname(name) or ("L_" .. name)
        local sym = { lua = lua, const = isConst }
        local codeInit
        local buf = capture(function()
            if #d.dims > 0 then
                if base == "auto" then err(d, "tablica nie moze miec typu auto") end
                local dims = {}
                for i, dd in ipairs(d.dims) do dims[i] = dd end
                -- pierwszy wymiar z listy / napisu
                if dims[1] == false then
                    if d.init and d.init.k == "initlist" then
                        dims[1] = { k = "num", v = #d.init.items, t = "int", line = d.line, col = d.col }
                    elseif d.init and d.init.k == "str" and #dims == 1 then
                        dims[1] = { k = "num", v = #d.init.v + 1, t = "int", line = d.line, col = d.col }
                    else
                        err(d, "tablica bez rozmiaru wymaga listy {...}")
                    end
                end
                for i = 2, #dims do
                    if dims[i] == false then err(d, "tylko pierwszy wymiar tablicy moze byc pusty") end
                end
                local t = arrayType(base, dims, d)
                sym.t = t
                local sizes = {}
                for i, dd in ipairs(dims) do sizes[i] = argAs(dd, "ll", dd) end
                local sizeCode = "{" .. table.concat(sizes, ", ") .. "}"
                local def = defaultValue(base)
                if not d.init then
                    codeInit = "rt.newarr(" .. sizeCode .. ", " .. def .. ")"
                elseif d.init.k == "str" then
                    if not isCharArr(t) or #dims ~= 1 then err(d.init, "napisem mozna zainicjowac tylko tablice char[]") end
                    if t.n and #d.init.v + 1 > t.n then err(d.init, "napis jest dluzszy niz tablica") end
                    codeInit = "rt.arrstr(" .. sizes[1] .. ", " .. luaStr(d.init.v) .. ")"
                elseif d.init.k == "initlist" then
                    codeInit = "rt.arrlist(" .. sizeCode .. ", " .. def .. ", " .. initListCode(d.init, t, d) .. ")"
                else
                    err(d.init, "tablice inicjalizuje sie lista {...}")
                end
                return
            end
            local t = base
            local init = d.init
            if d.ctor then
                if t == "string" then
                    codeInit = B.string(d, d.ctor)
                    sym.t = t
                    return
                end
                if #d.ctor ~= 1 then err(d, "zmienna " .. tname(t) .. " przyjmuje jedna wartosc") end
                init = d.ctor[1]
            end
            if init and init.k == "initlist" then
                if #init.items > 1 then err(init, "za duzo wartosci w {...} dla zmiennej") end
                init = init.items[1]
                if not init then
                    if t == "auto" then err(d, "auto wymaga wartosci poczatkowej") end
                    sym.t = t
                    codeInit = defaultValue(t)
                    return
                end
            end
            if t == "auto" then
                if not init then err(d, "auto wymaga wartosci poczatkowej") end
                local c, it = ex(init)
                if it == "void" or it == "ostream" then err(init, "auto: wyrazenie nie ma wartosci") end
                if isArr(it) then err(init, "auto nie moze byc tablica") end
                if it == "cstr" then it = "cstr" end
                sym.t = it
                codeInit = c
                return
            end
            sym.t = t
            if init then
                local c, it = ex(init)
                codeInit = conv(c, it, t, init)
                if isConst then sym.cval = constEval(init) end
            else
                codeInit = defaultValue(t)
            end
        end)
        if isGlobal then
            globals[name] = sym
            if #buf == 0 then
                emit(lua .. " = " .. codeInit)
            else
                emit("do")
                append(buf)
                emit(lua .. " = " .. codeInit)
                emit("end")
            end
        else
            if #buf == 0 then
                emit("local " .. lua .. " = " .. codeInit)
            else
                emit("local " .. lua)
                emit("do")
                append(buf)
                emit(lua .. " = " .. codeInit)
                emit("end")
            end
            scopes[#scopes][name] = sym
        end
    end

    -- ---------------------------------------------------------- instrukcje
    local function yieldCheck() emit("YC = YC + 1 if YC > 4000 then Y() end") end

    local function condition(n)
        local buf, c, t = capture(function()
            local c, t = ex(n)
            return toBool(c, t, n), t
        end)
        return buf, c
    end

    local function scoped(n, conflict)
        pushScope()
        -- tresc for: nazwy z init (for (int i...)) nie moga byc zadeklarowane ponownie
        scopes[#scopes].__conflict = conflict
        if n.k == "block" then
            for _, s in ipairs(n.body) do stmt(s) end
        else
            stmt(n)
        end
        popScope()
    end

    -- tresc petli (z obsluga continue/break bez goto)
    local function loopBody(body, conflict)
        local wrapped = contains(body, "continue", false)
        local brk = wrapped and contains(body, "break", false) and temp() or nil
        local c = { kind = "loop", wrapped = wrapped, brk = brk }
        ctx[#ctx + 1] = c
        if wrapped then
            if brk then emit("local " .. brk .. " = false") end
            emit("repeat")
            scoped(body, conflict)
            emit("until true")
            if brk then emit("if " .. brk .. " then break end") end
        else
            -- osobny blok: zmienne z tresci petli nie moga zaslonic licznika
            -- (krok for) ani warunku do-while
            emit("do")
            scoped(body, conflict)
            emit("end")
        end
        ctx[#ctx] = nil
    end

    local function emitContinue(level, n)
        local c = ctx[level]
        if not c then err(n, "continue poza petla") end
        if c.kind == "loop" then
            emit("do break end")
        else
            c.cont = c.cont or temp()
            emit(c.cont .. " = true")
            emit("do break end")
        end
    end

    local S = {}
    function stmt(n)
        curLine = n.line
        local f = S[n.k]
        if not f then err(n, "nieobslugiwana instrukcja (" .. tostring(n.k) .. ")") end
        f(n)
    end

    S.empty = function() end
    S.block = function(n)
        emit("do")
        scoped(n)
        emit("end")
    end
    S.decl = function(n)
        for _, d in ipairs(n.vars) do
            curLine = d.line
            declVar(d, n.t, n.const, false)
        end
    end
    S.expr = function(n)
        local buf = capture(function() discard(n.e) end)
        if hasLocals(buf) then
            emit("do")
            append(buf)
            emit("end")
        else
            append(buf)
        end
    end
    S["if"] = function(n)
        local buf, c = condition(n.cond)
        local wrap = #buf > 0
        if wrap then
            emit("do")
            append(buf)
        end
        emit("if " .. c .. " then")
        scoped(n.th)
        local el = n.el
        while el and el.k == "if" do
            local buf2, c2 = condition(el.cond)
            if #buf2 > 0 then break end
            curLine = el.line
            emit("elseif " .. c2 .. " then")
            scoped(el.th)
            el = el.el
        end
        if el then
            emit("else")
            scoped(el)
        end
        emit("end")
        if wrap then emit("end") end
    end
    S["while"] = function(n)
        local buf, c = condition(n.cond)
        if #buf == 0 then
            emit("while " .. c .. " do")
        else
            emit("while true do")
            append(buf)
            emit("if not " .. c .. " then break end")
        end
        yieldCheck()
        loopBody(n.body)
        emit("end")
    end
    S.dowhile = function(n)
        emit("repeat")
        yieldCheck()
        loopBody(n.body)
        curLine = n.cond.line
        local buf, c = condition(n.cond)
        append(buf)
        emit("until not " .. c)
    end
    S["for"] = function(n)
        emit("do")
        pushScope()
        if n.init then stmt(n.init) end
        curLine = n.line
        if n.cond then
            local buf, c = condition(n.cond)
            if #buf == 0 then
                emit("while " .. c .. " do")
            else
                emit("while true do")
                append(buf)
                emit("if not " .. c .. " then break end")
            end
        else
            emit("while true do")
        end
        yieldCheck()
        loopBody(n.body, scopes[#scopes])
        if n.step then
            curLine = n.step.line
            local buf = capture(function() discard(n.step) end)
            if hasLocals(buf) then
                emit("do")
                append(buf)
                emit("end")
            else
                append(buf)
            end
        end
        emit("end")
        popScope()
        emit("end")
    end
    S.foreach = function(n)
        local buf, c, t = capture(function() return ex(n.coll) end)
        local var = n.var
        if #var.dims > 0 or var.init then err(var, "niepoprawna zmienna w petli for (x : ...)") end
        local coll, idx = temp(), temp()
        emit("do")
        append(buf)
        emit("local " .. coll .. " = " .. c)
        pushScope()
        local et
        if isArr(t) then
            et = t.of
            emit("for " .. idx .. " = 0, " .. coll .. ".n - 1 do")
        elseif isStr(t) then
            et = "char"
            if var.ref then
                -- for (char &c : s): zmiany c trafiaja do napisu s
                if t ~= "string" then err(n.coll, "for (char &c : ...) wymaga zmiennej typu string") end
                local l = lv(n.coll)
                if n.const then l = { get = l.get, const = true } end
                emit("for " .. idx .. " = 0, #" .. coll .. " - 1 do")
                if n.vt ~= "auto" and n.vt ~= "char" then err(var, "typ referencji musi byc char") end
                local get = "SGET(" .. l.get .. ", " .. idx .. ")"
                scopes[#scopes][var.name] = { t = "char", lua = get, alias = { get = get, t = "char",
                    const = l.const, name = var.name,
                    set = function(v) l.set("SSET(" .. l.get .. ", " .. idx .. ", " .. v .. ")") end } }
                yieldCheck()
                loopBody(n.body, scopes[#scopes])
                popScope()
                emit("end")
                emit("end")
                return
            end
            emit("for " .. idx .. " = 0, #" .. coll .. " - 1 do")
        else
            err(n.coll, "petla for (x : ...) dziala dla tablic i napisow, a nie " .. tname(t))
        end
        local vt = n.vt == "auto" and et or n.vt
        if isArr(vt) and not var.ref then err(var, "uzyj auto& dla wierszy tablicy") end
        local sym = { t = vt, const = n.const }
        if var.ref then
            if not sameArr(vt, et) then err(var, "typ referencji musi byc taki jak elementy (" .. tname(et) .. ")") end
            local code = coll .. "[" .. idx .. "]"
            sym.alias = { get = code, t = et, const = n.const, name = var.name,
                set = function(v) emit(code .. " = " .. v) end }
            sym.lua = code
        else
            sym.lua = "L_" .. var.name
            local get = isArr(t) and (coll .. "[" .. idx .. "]") or ("SGET(" .. coll .. ", " .. idx .. ")")
            emit("local " .. sym.lua .. " = " .. conv(get, et, vt, var))
        end
        scopes[#scopes][var.name] = sym
        yieldCheck()
        loopBody(n.body, scopes[#scopes])
        popScope()
        emit("end")
        emit("end")
    end
    S.switch = function(n)
        local ebuf, c, t = capture(function() return ex(n.e) end)
        if not isNum(t) then err(n.e, "switch dziala tylko dla liczb i znakow (nie dla " .. tname(t) .. ")") end
        local sw, ft = temp(), temp()
        -- podzial na segmenty: etykiety + instrukcje
        local segs, cur = {}, nil
        local allValues = {}
        local seen = {}
        for _, s in ipairs(n.body.body) do
            if s.k == "case" or s.k == "default" then
                if not cur or #cur.stmts > 0 then
                    cur = { labels = {}, stmts = {} }
                    segs[#segs + 1] = cur
                end
                if s.k == "case" then
                    local v = constEval(s.e)
                    if not v then err(s, "wartosc case musi byc stala") end
                    if seen[v] then err(s, "powtorzona wartosc case " .. tostring(v)) end
                    seen[v] = true
                    cur.labels[#cur.labels + 1] = numLit(v)
                    allValues[#allValues + 1] = numLit(v)
                else
                    if seen.default then err(s, "powtorzone default") end
                    seen.default = true
                    cur.default = true
                end
            else
                if not cur then
                    cur = { labels = {}, stmts = {} }
                    segs[#segs + 1] = cur
                end
                cur.stmts[#cur.stmts + 1] = s
            end
        end
        local sc = { kind = "switch" }
        ctx[#ctx + 1] = sc
        local body = capture(function()
            pushScope()
            for _, seg in ipairs(segs) do
                local conds = { ft }
                for _, v in ipairs(seg.labels) do conds[#conds + 1] = sw .. " == " .. v end
                if seg.default then
                    if #allValues == 0 then
                        conds[#conds + 1] = "true"
                    else
                        local any = {}
                        for _, v in ipairs(allValues) do any[#any + 1] = sw .. " == " .. v end
                        conds[#conds + 1] = "not (" .. table.concat(any, " or ") .. ")"
                    end
                end
                emit("if " .. table.concat(conds, " or ") .. " then")
                emit(ft .. " = true")
                for _, s in ipairs(seg.stmts) do stmt(s) end
                emit("end")
            end
            popScope()
        end)
        ctx[#ctx] = nil
        emit("do")
        append(ebuf)
        emit("local " .. sw .. " = " .. conv(c, t, promote(t), n.e))
        emit("local " .. ft .. " = false")
        if sc.cont then emit("local " .. sc.cont .. " = false") end
        emit("repeat")
        append(body)
        emit("until true")
        if sc.cont then
            emit("if " .. sc.cont .. " then")
            emitContinue(#ctx, n)
            emit("end")
        end
        emit("end")
    end
    S["break"] = function(n)
        local c = ctx[#ctx]
        if not c then err(n, "break poza petla i switch") end
        if c.kind == "loop" and c.brk then emit(c.brk .. " = true") end
        emit("do break end")
    end
    S["continue"] = function(n)
        -- continue w switch przechodzi przez switch do najblizszej petli
        local hasLoop = false
        for i = 1, #ctx do if ctx[i].kind == "loop" then hasLoop = true end end
        if not hasLoop then err(n, "continue poza petla") end
        emitContinue(#ctx, n)
    end
    S["return"] = function(n)
        local ret = curFunc.ret
        if n.e then
            if ret == "void" then
                local buf, c, t = capture(function() return ex(n.e) end)
                if t ~= "void" then err(n, "funkcja void nie moze zwracac wartosci") end
                emit("do")
                append(buf)
                if c ~= "" and c ~= "nil" then emit(c) end
                emit("D = D - __FS__ return")
                emit("end")
                return
            end
            local buf, c = capture(function()
                local c, t = ex(n.e)
                return conv(c, t, ret, n.e)
            end)
            emit("do")
            append(buf)
            -- przez zmienna R: bez wywolania ogonowego (rekurencja bez konca
            -- ma przepelnic stos jak w C++, a nie krecic sie w nieskonczonosc)
            emit("local R = " .. c)
            emit("D = D - __FS__ return R")
            emit("end")
        else
            if ret ~= "void" and curFunc.name ~= "main" then err(n, "brakuje wartosci po return (funkcja zwraca " .. tname(ret) .. ")") end
            emit("do D = D - __FS__ return " .. (curFunc.name == "main" and "0" or "") .. " end")
        end
    end
    S.case = function(n) err(n, "case poza switch") end
    S.default = function(n) err(n, "default poza switch") end

    -- ---------------------------------------------------------- funkcje
    local function paramType(p, fname, index, nparams)
        if p.stars > 0 or (p.t == "char" and #p.dims > 0 and fname == "main") then
            if fname == "main" and index == 2 and p.t == "char" and (p.stars + #p.dims) == 2 then
                return { k = "array", of = "cstr" }
            end
            err(p, "wskazniki (*) nie sa jeszcze obslugiwane (to poziom 2) - uzyj tablicy, np. int t[]")
        end
        if p.ref then err(p, "referencje (&) nie sa jeszcze obslugiwane (to poziom 2)") end
        if p.t == "void" or p.t == "auto" then err(p, "parametr nie moze miec typu " .. p.t) end
        if #p.dims > 0 then
            for i = 2, #p.dims do
                if p.dims[i] == false then err(p, "tylko pierwszy wymiar parametru-tablicy moze byc pusty") end
            end
            return arrayType(p.t, p.dims, p)
        end
        return p.t
    end

    local funcOut, globOut = {}, {}

    -- naglowki (pozwalamy wywolywac funkcje zdefiniowane nizej)
    for _, item in ipairs(ast.items) do
        if item.k == "func" then
            -- wlasna funkcja o nazwie wbudowanej (np. max) ma pierwszenstwo
            local params = {}
            for i, p in ipairs(item.params) do params[i] = { t = paramType(p, item.name, i, #item.params), name = p.name } end
            local old = funcs[item.name]
            if old then
                local same = #old.params == #params and old.ret == item.ret
                if same then
                    for i = 1, #params do if not sameArr(old.params[i].t, params[i].t) then same = false end end
                end
                if not same then err(item, "funkcja '" .. item.name .. "' zadeklarowana wczesniej inaczej (przeciazanie bedzie w poziomie 2)") end
                if old.defined and item.body then err(item, "funkcja '" .. item.name .. "' zdefiniowana drugi raz") end
                old.defined = old.defined or item.body ~= nil
            else
                funcs[item.name] = { name = item.name, ret = item.ret, params = params, defined = item.body ~= nil, node = item }
            end
        end
    end
    if not funcs.main or not funcs.main.defined then
        error({ line = 1, col = 1, msg = "brak funkcji main()" }, 0)
    end

    for _, item in ipairs(ast.items) do
        curLine = item.line
        if item.k == "func" and item.body then
            out = funcOut
            local f = funcs[item.name]
            curFunc = f
            tempN = 0
            local names = {}
            pushScope()
            for i, p in ipairs(f.params) do
                local pname = p.name or ("_p" .. i)
                if scopes[#scopes][pname] then err(item, "powtorzona nazwa parametru " .. pname) end
                names[i] = "L_" .. pname
                scopes[#scopes][pname] = { t = p.t, lua = names[i] }
            end
            local first = #out + 1
            local fname = gname(item.name)
            local args = table.concat(names, ", ")
            emit(fname .. " = function(" .. args .. ")")
            -- stos LuaJIT jest maly (ok. 65 tys. slotow): gdy glebokosc
            -- rekurencji sie zbliza do limitu, dalsze wywolanie idzie w nowej
            -- korutynie (DEEP) ze swiezym stosem
            emit("D = D + __FS__ if D > DMAX then D = D - __FS__ return DEEP(" .. fname
                .. (args ~= "" and (", " .. args) or "") .. ") end")
            yieldCheck()
            for _, s in ipairs(item.body.body) do stmt(s) end
            curLine = item.body.line
            if f.ret ~= "void" then
                if item.name == "main" then
                    emit("do D = D - __FS__ return 0 end")
                else
                    emit('rt.noreturn("' .. item.name .. '")')
                end
            else
                emit("D = D - __FS__")
            end
            popScope()
            emit("end")
            -- szacowany rozmiar ramki: zmienne lokalne + tymczasowe + zapas
            local locals = #names
            for k = first, #out do
                for _ in out[k][1]:gmatch("local ") do locals = locals + 1 end
            end
            local fs = tostring(math.min(250, locals + 12))
            for k = first, #out do out[k][1] = out[k][1]:gsub("__FS__", fs) end
            curFunc = nil
        elseif item.k == "decl" then
            out = globOut
            for _, d in ipairs(item.vars) do
                curLine = d.line
                declVar(d, item.t, item.const, true)
            end
        end
    end

    -- skladanie programu
    local header = {
        "local rt = ...",
        "local G = rt.G",
        "local W32, WU32, W16, WU16, W8, WU8 = rt.W32, rt.WU32, rt.W16, rt.WU16, rt.W8, rt.WU8",
        "local IMUL, UMUL, IDIV, IMOD, TRUNC = rt.IMUL, rt.UMUL, rt.IDIV, rt.IMOD, rt.TRUNC",
        "local SGET, SSET, CH, CINOK = rt.SGET, rt.SSET, rt.CH, rt.CINOK",
        "local OUTS, OUTI, OUTF, OUTC, OUTB = rt.OUTS, rt.OUTI, rt.OUTF, rt.OUTC, rt.OUTB",
        "local floor = math.floor",
        "local YC = 0",
        "local function Y() YC = 0 rt.tick() end",
        "local D, DMAX = 0, 24000",
        "local function DEEP(f, ...) local old = DMAX DMAX = D + 24000 local r = rt.deep(f, ...) DMAX = old return r end",
    }
    local lines, map = {}, {}
    for _, h in ipairs(header) do
        lines[#lines + 1] = h
        map[#lines] = 0
    end
    local depth = 0
    local function add(l)
        local s = l[1]
        if s:match("^end") or s:match("^until") or s:match("^else") then depth = math.max(0, depth - 1) end
        lines[#lines + 1] = string.rep("  ", depth) .. s
        map[#lines] = l[2]
        if s == "do" or s:match(" do$") or s:match("then$") or s == "repeat" or s == "else"
            or s:match("function%(.*%)$") then
            depth = depth + 1
        end
    end
    for _, l in ipairs(funcOut) do add(l) end
    for _, l in ipairs(globOut) do add(l) end
    lines[#lines + 1] = "return G.main"
    map[#lines] = 0
    local mainInfo = { params = #funcs.main.params, ret = funcs.main.ret }
    return table.concat(lines, "\n"), map, mainInfo
end

return compiler
