--[[
  Iskra OS - C/C++: parser (tokeny -> drzewo skladni)

  parser.parse(tokens) -> { items = { funkcje, deklaracje globalne } }
  Wezly maja pole k (rodzaj) i line/col (miejsce w pliku).
  Typy proste to napisy: "void", "bool", "char", "uchar", "short", "ushort",
  "int", "uint", "ll", "ull", "double", "string", "auto".
]]

local parser = {}

local TYPE_WORDS = {
    void = true, bool = true, char = true, short = true, int = true, long = true,
    float = true, double = true, signed = true, unsigned = true, auto = true,
}
local TYPE_NAMES = {
    string = "string", size_t = "ll", ssize_t = "ll", int64_t = "ll", int32_t = "int", int16_t = "short",
    int8_t = "char", uint64_t = "ull", uint32_t = "uint", uint16_t = "ushort", uint8_t = "uchar",
    streamsize = "ll",
}
-- numeric_limits<typ>::max() / min()
local LIMITS = {
    int = { 2147483647, -2147483648 }, uint = { 4294967295, 0 }, short = { 32767, -32768 },
    ushort = { 65535, 0 }, char = { 127, -128 }, uchar = { 255, 0 },
    ll = { 9223372036854775807, -9223372036854775808 }, ull = { 18446744073709551615, 0 },
    double = { 1.7976931348623157e308, 2.2250738585072014e-308 }, bool = { 1, 0 },
}
parser.TYPE_NAMES = TYPE_NAMES
-- rzeczy z poziomu 2 - czytelny komunikat zamiast "nieznana nazwa"
local LEVEL2 = {
    vector = true, map = true, set = true, pair = true, stack = true, queue = true, deque = true,
    priority_queue = true, unordered_map = true, unordered_set = true, list = true, multiset = true,
    multimap = true, array = true, tuple = true, bitset = true,
}

local BINPREC = {
    ["||"] = 1, ["&&"] = 2, ["|"] = 3, ["^"] = 4, ["&"] = 5,
    ["=="] = 6, ["!="] = 6, ["<"] = 7, [">"] = 7, ["<="] = 7, [">="] = 7,
    ["<<"] = 8, [">>"] = 8, ["+"] = 9, ["-"] = 9, ["*"] = 10, ["/"] = 10, ["%"] = 10,
}
local ASSIGN = {
    ["="] = true, ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["%="] = true,
    ["&="] = true, ["|="] = true, ["^="] = true, ["<<="] = true, [">>="] = true,
}

function parser.parse(toks)
    local pos = 1
    local typedefs = {}

    local function peek(o) return toks[pos + (o or 0)] or toks[#toks] end
    local function fail(msg, t)
        t = t or peek()
        error({ line = t.line, col = t.col, msg = msg }, 0)
    end
    local function isOp(v, o)
        local t = peek(o)
        return t.k == "op" and t.v == v
    end
    local function isKw(v, o)
        local t = peek(o)
        return t.k == "kw" and t.v == v
    end
    local function accept(v)
        local t = peek()
        if (t.k == "op" or t.k == "kw") and t.v == v then
            pos = pos + 1
            return t
        end
    end
    local function describe(t)
        if t.k == "eof" then return "koniec pliku" end
        if t.k == "str" then return "napis" end
        if t.k == "char" then return "znak" end
        return "'" .. tostring(t.text or t.v) .. "'"
    end
    local function expect(v, what)
        local t = accept(v)
        if t then return t end
        local p = peek()
        -- brak srednika: wskazujemy koniec poprzedniego tokenu
        if v == ";" and pos > 1 then
            local prev = toks[pos - 1]
            if prev.line < p.line then
                fail("brakuje ';' na koncu linii", { line = prev.line, col = prev.col + #tostring(prev.text or prev.v) })
            end
        end
        fail("oczekiwano '" .. v .. "'" .. (what and (" " .. what) or "") .. ", jest " .. describe(p))
    end
    local function expectId(what)
        local t = peek()
        if t.k ~= "id" then
            if t.k == "kw" then fail("'" .. t.v .. "' to slowo kluczowe - nie moze byc nazwa " .. (what or "")) end
            fail("oczekiwano nazwy" .. (what and (" " .. what) or "") .. ", jest " .. describe(t))
        end
        pos = pos + 1
        return t
    end
    local function node(k, t, fields)
        fields = fields or {}
        fields.k, fields.line, fields.col = k, t.line, t.col
        return fields
    end

    -- ------------------------------------------------------------- typy
    local function namedType(o)
        local t = peek(o)
        if t.k ~= "id" then return nil end
        if t.v == "std" and isOp("::", o + 1) then
            local n = peek(o + 2)
            if n.k == "id" and TYPE_NAMES[n.v] then return TYPE_NAMES[n.v], 3 end
            return nil
        end
        if typedefs[t.v] then return typedefs[t.v], 1 end
        if TYPE_NAMES[t.v] and not isOp("::", o + 1) then return TYPE_NAMES[t.v], 1 end
        return nil
    end

    local function isTypeStart(o)
        o = o or 0
        local t = peek(o)
        if t.k == "kw" then
            return TYPE_WORDS[t.v] or t.v == "const" or t.v == "static" or t.v == "constexpr"
                or t.v == "inline" or t.v == "register" or t.v == "volatile" or t.v == "unsigned"
                or t.v == "struct" or t.v == "class" or t.v == "enum" or t.v == "union"
        end
        if t.k == "id" then
            if namedType(o) then return true end
            -- vector<int> v; itp. (poziom 2)
            if LEVEL2[t.v] and isOp("<", o + 1) then return true end
            if t.v == "std" and isOp("::", o + 1) and LEVEL2[peek(o + 2).v] then return true end
        end
        return false
    end

    -- Zwraca { base = typ, const = bool }.
    local function parseType()
        local start = peek()
        local words, named = {}, nil
        local q = { const = false }
        while true do
            local t = peek()
            if t.k == "kw" and (t.v == "const" or t.v == "constexpr") then
                q.const = true
                pos = pos + 1
            elseif t.k == "kw" and (t.v == "static" or t.v == "inline" or t.v == "register"
                    or t.v == "volatile" or t.v == "extern") then
                pos = pos + 1
            elseif t.k == "kw" and (t.v == "struct" or t.v == "class" or t.v == "union" or t.v == "enum") then
                fail("'" .. t.v .. "' nie jest jeszcze obslugiwane (to poziom 2)")
            elseif t.k == "kw" and TYPE_WORDS[t.v] then
                if named then fail("niepoprawny typ") end
                words[#words + 1] = t.v
                pos = pos + 1
            elseif t.k == "id" and #words == 0 and not named and namedType(0) then
                local ty, n = namedType(0)
                named = ty
                pos = pos + n
            elseif t.k == "id" and #words == 0 and not named
                    and (LEVEL2[t.v] or (t.v == "std" and isOp("::", 1) and LEVEL2[peek(2).v])) then
                local name = t.v == "std" and peek(2).v or t.v
                fail("'" .. name .. "' nie jest jeszcze obslugiwane (to poziom 2)")
            else
                break
            end
        end
        if named then
            q.base = named
            return q
        end
        if #words == 0 then fail("oczekiwano typu, jest " .. describe(peek()), start) end
        local has, longs = {}, 0
        for _, w in ipairs(words) do
            if w == "long" then longs = longs + 1 else has[w] = (has[w] or 0) + 1 end
        end
        local unsigned = has.unsigned
        local base
        if has.auto then base = "auto"
        elseif has.void then base = "void"
        elseif has.bool then base = "bool"
        elseif has.char then base = unsigned and "uchar" or "char"
        elseif has.short then base = unsigned and "ushort" or "short"
        elseif has.double or has.float then base = "double"
        elseif longs > 0 then base = unsigned and "ull" or "ll"
        else base = unsigned and "uint" or "int" end
        q.base = base
        return q
    end

    -- ---------------------------------------------------------- wyrazenia
    local parseExpr, parseAssign, parseUnary

    local function parseInitList()
        local t = expect("{")
        local items = {}
        while not isOp("}") do
            if isOp("{") then items[#items + 1] = parseInitList() else items[#items + 1] = parseAssign() end
            if not accept(",") then break end
        end
        expect("}", "na koncu listy inicjalizacyjnej")
        return node("initlist", t, { items = items })
    end

    local function parseArgs()
        local args = {}
        if not isOp(")") then
            repeat args[#args + 1] = parseAssign() until not accept(",")
        end
        expect(")", "po argumentach")
        return args
    end

    local function parsePrimary()
        local t = peek()
        if t.k == "num" then
            pos = pos + 1
            return node("num", t, { v = t.v, t = t.t })
        elseif t.k == "char" then
            pos = pos + 1
            return node("char", t, { v = t.v })
        elseif t.k == "str" then
            local parts = {}
            while peek().k == "str" do
                parts[#parts + 1] = peek().v
                pos = pos + 1
            end
            return node("str", t, { v = table.concat(parts) })
        elseif t.k == "kw" and (t.v == "true" or t.v == "false") then
            pos = pos + 1
            return node("bool", t, { v = t.v == "true" })
        elseif t.k == "kw" and t.v == "nullptr" then
            pos = pos + 1
            return node("num", t, { v = 0, t = "int" })
        elseif t.k == "kw" and t.v == "static_cast" then
            pos = pos + 1
            expect("<")
            local ty = parseType()
            expect(">")
            expect("(")
            local e = parseExpr()
            expect(")")
            return node("cast", t, { t = ty.base, e = e })
        elseif t.k == "kw" and TYPE_WORDS[t.v] and t.v ~= "auto" then
            -- rzutowanie funkcyjne: int(x), double(x)
            local ty = parseType()
            expect("(", "po nazwie typu")
            local args = parseArgs()
            if #args ~= 1 then fail("rzutowanie " .. ty.base .. "(...) wymaga jednego argumentu", t) end
            return node("cast", t, { t = ty.base, e = args[1] })
        elseif t.k == "id" then
            pos = pos + 1
            local name = t.v
            if name == "std" and isOp("::") and peek(1).k == "id" and peek(1).v == "numeric_limits" then
                pos = pos + 1
                t = peek()
                pos = pos + 1
                name = "numeric_limits"
            end
            if name == "numeric_limits" and isOp("<") then
                pos = pos + 1
                local ty = parseType()
                expect(">")
                expect("::")
                local which = expectId("(max albo min)")
                expect("(")
                expect(")")
                local lim = LIMITS[ty.base]
                if not lim or (which.v ~= "max" and which.v ~= "min" and which.v ~= "lowest") then
                    fail("nieobslugiwane numeric_limits", t)
                end
                local v = which.v == "max" and lim[1] or (which.v == "lowest" and ty.base == "double" and -lim[1] or lim[2])
                local nt = ty.base
                if nt == "char" or nt == "uchar" or nt == "short" or nt == "ushort" or nt == "bool" then nt = "int" end
                return node("num", t, { v = v, t = nt })
            end
            -- nazwy kwalifikowane: std::cout, string::npos, std::string::npos
            while isOp("::") do
                pos = pos + 1
                local n = expectId("po ::")
                if name == "std" or name == "ios" or name == "ios_base" then
                    name = n.v
                elseif (name == "string" or name == "std::string") and n.v == "npos" then
                    name = "npos"
                else
                    fail("nieznana nazwa " .. name .. "::" .. n.v, t)
                end
            end
            -- porownania do sort: greater<int>(), less<int>()
            if (name == "greater" or name == "less") and isOp("<") then
                pos = pos + 1
                parseType()
                expect(">")
                expect("(")
                expect(")")
                return node("cmp", t, { name = name })
            end
            if LEVEL2[name] then fail("'" .. name .. "' nie jest jeszcze obslugiwane (to poziom 2)", t) end
            return node("id", t, { name = name })
        elseif t.k == "op" and t.v == "(" then
            pos = pos + 1
            local e = parseExpr()
            expect(")")
            return e
        elseif t.k == "op" and t.v == "{" then
            return parseInitList()
        end
        fail("oczekiwano wyrazenia, jest " .. describe(t))
    end

    local function parsePostfix()
        local e = parsePrimary()
        while true do
            local t = peek()
            if t.k == "op" and t.v == "(" then
                pos = pos + 1
                e = node("call", t, { f = e, args = parseArgs() })
            elseif t.k == "op" and t.v == "[" then
                pos = pos + 1
                local i = parseExpr()
                expect("]")
                e = node("index", t, { a = e, i = i })
            elseif t.k == "op" and t.v == "." then
                pos = pos + 1
                local n = expectId("po kropce")
                e = node("member", n, { a = e, name = n.v })
            elseif t.k == "op" and t.v == "->" then
                fail("'->' (wskazniki) nie jest jeszcze obslugiwane (to poziom 2)")
            elseif t.k == "op" and (t.v == "++" or t.v == "--") then
                pos = pos + 1
                e = node("post", t, { op = t.v, a = e })
            else
                break
            end
        end
        return e
    end

    function parseUnary()
        local t = peek()
        if t.k == "op" and (t.v == "!" or t.v == "~" or t.v == "-" or t.v == "+" or t.v == "&" or t.v == "*") then
            pos = pos + 1
            return node("un", t, { op = t.v, a = parseUnary() })
        elseif t.k == "op" and (t.v == "++" or t.v == "--") then
            pos = pos + 1
            return node("pre", t, { op = t.v, a = parseUnary() })
        elseif t.k == "kw" and t.v == "sizeof" then
            pos = pos + 1
            if isOp("(") and isTypeStart(1) then
                pos = pos + 1
                local ty = parseType()
                local dims = {}
                while accept("[") do
                    dims[#dims + 1] = parseExpr()
                    expect("]")
                end
                expect(")")
                return node("sizeof", t, { t = ty.base, dims = dims })
            end
            return node("sizeof", t, { e = parseUnary() })
        elseif t.k == "op" and t.v == "(" and isTypeStart(1) then
            -- (typ) wyrazenie - ale (string("a") < b) to zwykle nawiasy
            local save = pos
            pos = pos + 1
            local ty = parseType()
            if isOp("*") then fail("wskazniki nie sa jeszcze obslugiwane (to poziom 2)") end
            if accept(")") then
                return node("cast", t, { t = ty.base, e = parseUnary() })
            end
            pos = save
        end
        return parsePostfix()
    end

    local function parseBinary(minPrec)
        local left = parseUnary()
        while true do
            local t = peek()
            local prec = t.k == "op" and BINPREC[t.v]
            if not prec or prec < minPrec then break end
            pos = pos + 1
            local right = parseBinary(prec + 1)
            left = node("bin", t, { op = t.v, a = left, b = right })
        end
        return left
    end

    local function parseCond()
        local c = parseBinary(1)
        local t = peek()
        if t.k == "op" and t.v == "?" then
            pos = pos + 1
            local a = parseExpr()
            expect(":", "w wyrazeniu ?:")
            local b = parseAssign()
            return node("cond", t, { c = c, a = a, b = b })
        end
        return c
    end

    function parseAssign()
        local left = parseCond()
        local t = peek()
        if t.k == "op" and ASSIGN[t.v] then
            pos = pos + 1
            local right = isOp("{") and parseInitList() or parseAssign()
            return node("assign", t, { op = t.v, a = left, b = right })
        end
        return left
    end

    function parseExpr()
        local e = parseAssign()
        while isOp(",") do
            local t = peek()
            pos = pos + 1
            e = node("comma", t, { a = e, b = parseAssign() })
        end
        return e
    end

    -- ------------------------------------------------------- deklaracje
    -- Jedna zmienna: [&] nazwa [wymiary] [= init | {init} | (argumenty)]
    local function parseDeclarator(ctorOk)
        local ref = accept("&") ~= nil
        if isOp("*") then fail("wskazniki nie sa jeszcze obslugiwane (to poziom 2)") end
        if isOp("&&") then fail("referencje && nie sa obslugiwane") end
        local nameTok = expectId("zmiennej")
        local d = node("var", nameTok, { name = nameTok.v, dims = {}, ref = ref })
        while accept("[") do
            if accept("]") then
                d.dims[#d.dims + 1] = false
            else
                d.dims[#d.dims + 1] = parseExpr()
                expect("]")
            end
        end
        if accept("=") then
            d.init = isOp("{") and parseInitList() or parseAssign()
        elseif isOp("{") then
            d.init = parseInitList()
            d.brace = true
        elseif ctorOk and isOp("(") then
            pos = pos + 1
            d.ctor = parseArgs()
        end
        return d
    end

    local function parseDeclRest(ty, first, ctorOk)
        local vars = { first }
        while accept(",") do vars[#vars + 1] = parseDeclarator(ctorOk) end
        expect(";", "po deklaracji")
        return vars
    end

    local parseStatement, parseBlock

    function parseBlock()
        local t = expect("{")
        local body = {}
        while not isOp("}") do
            if peek().k == "eof" then fail("brakuje '}' (blok otwarty w linii " .. t.line .. ")") end
            body[#body + 1] = parseStatement()
        end
        pos = pos + 1
        return node("block", t, { body = body })
    end

    local function parseLocalDecl()
        local t = peek()
        local ty = parseType()
        local first = parseDeclarator(true)
        return node("decl", t, { t = ty.base, const = ty.const, vars = parseDeclRest(ty, first, true) })
    end

    local function parseTypedef()
        local t = peek()
        pos = pos + 1
        local ty = parseType()
        if isOp("*") then fail("wskazniki nie sa jeszcze obslugiwane (to poziom 2)") end
        local n = expectId("typu")
        if isOp("[") then fail("typedef tablic nie jest obslugiwany") end
        expect(";")
        typedefs[n.v] = ty.base
        return node("empty", t)
    end

    local function parseUsing()
        local t = peek()
        pos = pos + 1
        if accept("namespace") then
            expectId("przestrzeni nazw")
            expect(";")
            return node("empty", t)
        end
        local n = expectId()
        if accept("=") then
            local ty = parseType()
            expect(";")
            typedefs[n.v] = ty.base
            return node("empty", t)
        end
        -- using std::cout; itp.
        while accept("::") do expectId() end
        expect(";")
        return node("empty", t)
    end

    function parseStatement()
        local t = peek()
        if t.k == "op" then
            if t.v == "{" then return parseBlock() end
            if t.v == ";" then
                pos = pos + 1
                return node("empty", t)
            end
        elseif t.k == "kw" then
            local v = t.v
            if v == "if" then
                pos = pos + 1
                expect("(", "po if")
                local c = parseExpr()
                expect(")", "po warunku if")
                local th = parseStatement()
                local el
                if accept("else") then el = parseStatement() end
                return node("if", t, { cond = c, th = th, el = el })
            elseif v == "while" then
                pos = pos + 1
                expect("(", "po while")
                local c = parseExpr()
                expect(")", "po warunku while")
                return node("while", t, { cond = c, body = parseStatement() })
            elseif v == "do" then
                pos = pos + 1
                local body = parseStatement()
                expect("while", "po bloku do")
                expect("(")
                local c = parseExpr()
                expect(")")
                expect(";", "po do-while")
                return node("dowhile", t, { cond = c, body = body })
            elseif v == "for" then
                pos = pos + 1
                expect("(", "po for")
                local init
                if isTypeStart() then
                    local dt = peek()
                    local ty = parseType()
                    local first = parseDeclarator(false)
                    if accept(":") then
                        -- for (typ x : kolekcja)
                        local coll = parseExpr()
                        expect(")")
                        return node("foreach", t, { vt = ty.base, const = ty.const, var = first, coll = coll,
                            body = parseStatement() })
                    end
                    init = node("decl", dt, { t = ty.base, const = ty.const, vars = parseDeclRest(ty, first, false) })
                elseif accept(";") then
                    init = nil
                else
                    local et = peek()
                    init = node("expr", et, { e = parseExpr() })
                    expect(";", "w for")
                end
                local c, step
                if not isOp(";") then c = parseExpr() end
                expect(";", "w for")
                if not isOp(")") then step = parseExpr() end
                expect(")", "po for (...)")
                return node("for", t, { init = init, cond = c, step = step, body = parseStatement() })
            elseif v == "switch" then
                pos = pos + 1
                expect("(", "po switch")
                local e = parseExpr()
                expect(")")
                if not isOp("{") then fail("oczekiwano '{' po switch (...)") end
                return node("switch", t, { e = e, body = parseBlock() })
            elseif v == "case" then
                pos = pos + 1
                local e = parseCond()
                expect(":", "po case")
                return node("case", t, { e = e })
            elseif v == "default" then
                pos = pos + 1
                expect(":", "po default")
                return node("default", t)
            elseif v == "break" or v == "continue" then
                pos = pos + 1
                expect(";", "po " .. v)
                return node(v, t)
            elseif v == "return" then
                pos = pos + 1
                local e
                if not isOp(";") then e = parseExpr() end
                expect(";", "po return")
                return node("return", t, { e = e })
            elseif v == "typedef" then
                return parseTypedef()
            elseif v == "using" then
                return parseUsing()
            elseif v == "goto" then
                fail("goto nie jest obslugiwane")
            elseif v == "try" or v == "throw" then
                fail("wyjatki nie sa obslugiwane")
            end
        end
        if isTypeStart() then return parseLocalDecl() end
        local e = parseExpr()
        expect(";", "po wyrazeniu")
        return node("expr", t, { e = e })
    end

    -- -------------------------------------------------------- caly plik
    local items = {}
    while peek().k ~= "eof" do
        local t = peek()
        if t.k == "op" and t.v == ";" then
            pos = pos + 1
        elseif t.k == "kw" and t.v == "using" then
            parseUsing()
        elseif t.k == "kw" and t.v == "typedef" then
            parseTypedef()
        elseif t.k == "kw" and (t.v == "template" or t.v == "namespace") then
            fail("'" .. t.v .. "' nie jest obslugiwane")
        else
            local ty = parseType()
            if isOp("*") then fail("wskazniki nie sa jeszcze obslugiwane (to poziom 2)") end
            local nameTok = peek()
            if nameTok.k == "id" and isOp("(", 1) then
                pos = pos + 2
                -- funkcja
                local params = {}
                if isKw("void") and isOp(")", 1) then pos = pos + 1 end
                while not isOp(")") do
                    local pt = peek()
                    local pty = parseType()
                    local stars = 0
                    while accept("*") do stars = stars + 1 end
                    local p = node("param", pt, { t = pty.base, const = pty.const, stars = stars, dims = {} })
                    if accept("&") then p.ref = true end
                    if peek().k == "id" then p.name = expectId().v end
                    while accept("[") do
                        if accept("]") then p.dims[#p.dims + 1] = false
                        else
                            p.dims[#p.dims + 1] = parseExpr()
                            expect("]")
                        end
                    end
                    if isOp("=") then fail("domyslne wartosci parametrow nie sa obslugiwane") end
                    params[#params + 1] = p
                    if not accept(",") then break end
                end
                expect(")", "po parametrach funkcji")
                local f = node("func", nameTok, { name = nameTok.v, ret = ty.base, params = params })
                if accept(";") then
                    f.proto = true
                else
                    if not isOp("{") then fail("oczekiwano '{' (tresc funkcji " .. nameTok.v .. ")") end
                    f.body = parseBlock()
                end
                items[#items + 1] = f
            else
                local first = parseDeclarator(false)
                items[#items + 1] = node("decl", t, { t = ty.base, const = ty.const, global = true,
                    vars = parseDeclRest(ty, first, false) })
            end
        end
    end
    return { items = items }
end

return parser
