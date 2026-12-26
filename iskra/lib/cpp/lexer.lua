--[[
  Iskra OS - C/C++: lekser i preprocesor

  lexer.tokenize(src) -> lista tokenow { k = rodzaj, v = wartosc, line, col }
    k: "id", "kw", "num" (v = liczba, t = typ), "char" (v = kod), "str",
       "op", "eof"
  Preprocesor: #include (pomijane - biblioteki sa wbudowane), #define
  (stale i makra z parametrami), #undef, #ifdef/#ifndef/#if 0/1/#else/
  #endif, #pragma (pomijane). Bledy: error({ line, col, msg }, 0).
]]

local lexer = {}

local KEYWORDS = {}
for w in ([[auto bool break case char const continue default do double else enum extern false float for
    goto if inline int long namespace new delete nullptr register return short signed sizeof static
    static_cast struct switch template this true typedef typename union unsigned using void volatile
    while class public private protected virtual operator try catch throw const_cast constexpr]]):gmatch("%S+") do
    KEYWORDS[w] = true
end
lexer.KEYWORDS = KEYWORDS

-- operatory od najdluzszych
local OPS = {
    "<<=", ">>=", "...", "->", "++", "--", "<<", ">>", "<=", ">=", "==", "!=", "&&", "||",
    "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "::",
    "+", "-", "*", "/", "%", "<", ">", "=", "!", "~", "&", "|", "^", "?", ":", ";", ",",
    ".", "(", ")", "[", "]", "{", "}", "#",
}

local function fail(line, col, msg) error({ line = line, col = col, msg = msg }, 0) end

local ESC = { n = 10, t = 9, r = 13, ["0"] = 0, a = 7, b = 8, f = 12, v = 11,
    ["\\"] = 92, ["'"] = 39, ['"'] = 34, ["?"] = 63 }

-- Znak (z sekwencja \...) od pozycji i. Zwraca kod i nowa pozycje.
local function readChar(src, i, line, col)
    local c = src:sub(i, i)
    if c ~= "\\" then return src:byte(i), i + 1 end
    local e = src:sub(i + 1, i + 1)
    if e == "x" then
        local hex = src:match("^%x+", i + 2)
        if not hex then fail(line, col, "zla sekwencja \\x") end
        return tonumber(hex, 16) % 256, i + 2 + #hex
    end
    local oct = src:match("^[0-7][0-7]?[0-7]?", i + 1)
    if oct then return tonumber(oct, 8) % 256, i + 1 + #oct end
    if ESC[e] then return ESC[e], i + 2 end
    fail(line, col, "nieznana sekwencja \\" .. e)
end

--[[ Surowe tokeny (z dyrektywami preprocesora jako { k = "pp", v = tekst }). ]]
local function rawTokens(src)
    local toks = {}
    local i, n = 1, #src
    local line, lineStart = 1, 1
    local atLineStart = true
    local function push(k, v, col, extra)
        local t = { k = k, v = v, line = line, col = col }
        if extra then for a, b in pairs(extra) do t[a] = b end end
        toks[#toks + 1] = t
        atLineStart = false
        return t
    end
    while i <= n do
        local c = src:sub(i, i)
        local col = i - lineStart + 1
        if c == "\n" then
            line, lineStart, atLineStart = line + 1, i + 1, true
            i = i + 1
        elseif c == " " or c == "\t" or c == "\r" or c == "\f" or c == "\v" then
            i = i + 1
        elseif c == "\\" and src:sub(i + 1, i + 1) == "\n" then
            i = i + 2
            line, lineStart = line + 1, i
        elseif src:sub(i, i + 1) == "//" then
            local e = src:find("\n", i, true) or n + 1
            i = e
        elseif src:sub(i, i + 1) == "/*" then
            local e = src:find("*/", i + 2, true)
            if not e then fail(line, col, "niezamkniety komentarz /*") end
            for p = i, e do
                if src:byte(p) == 10 then line, lineStart = line + 1, p + 1 end
            end
            i = e + 2
        elseif c == "#" and atLineStart then
            -- dyrektywa do konca linii (z kontynuacja \)
            local j, text = i + 1, {}
            local startLine = line
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" and src:sub(j + 1, j + 1) == "\n" then
                    j = j + 2
                    line, lineStart = line + 1, j
                elseif d == "\n" then
                    break
                elseif src:sub(j, j + 1) == "//" then
                    while j <= n and src:sub(j, j) ~= "\n" do j = j + 1 end
                elseif src:sub(j, j + 1) == "/*" then
                    local e = src:find("*/", j + 2, true) or n
                    text[#text + 1] = " "
                    j = e + 2
                else
                    text[#text + 1] = d
                    j = j + 1
                end
            end
            toks[#toks + 1] = { k = "pp", v = table.concat(text), line = startLine, col = col }
            i = j
        elseif c:match("[%a_]") then
            local word = src:match("^[%w_]+", i)
            push(KEYWORDS[word] and "kw" or "id", word, col)
            i = i + #word
        elseif c:match("%d") or (c == "." and src:sub(i + 1, i + 1):match("%d")) then
            local text = src:match("^0[xX][%x']+", i) or src:match("^0[bB][01']+", i)
            local isFloat = false
            if not text then
                text = src:match("^[%d']*%.?[%d']*", i)
                if text:find(".", 1, true) then isFloat = true end
                local ex = src:match("^[eE][+-]?%d+", i + #text)
                if ex then
                    text = text .. ex
                    isFloat = true
                end
            end
            local suffix = src:match("^[uUlLfF]*", i + #text)
            local clean = text:gsub("'", "")
            local value
            if clean:match("^0[xX]") then
                value = tonumber(clean:sub(3), 16)
            elseif clean:match("^0[bB]") then
                value = tonumber(clean:sub(3), 2)
            elseif not isFloat and #clean > 1 and clean:sub(1, 1) == "0" then
                value = tonumber(clean, 8)
                if not value then fail(line, col, "zla liczba osemkowa " .. text) end
            else
                value = tonumber(clean)
            end
            if not value then fail(line, col, "zla liczba " .. text) end
            local sl = suffix:lower()
            local t
            if isFloat or (sl:find("f", 1, true) and not clean:match("^0[xX]")) then
                t = "double"
            else
                local unsigned = sl:find("u", 1, true) ~= nil
                local long = sl:find("l", 1, true) ~= nil
                if long or value > (unsigned and 4294967295 or 2147483647) then
                    t = unsigned and "ull" or "ll"
                else
                    t = unsigned and "uint" or "int"
                end
            end
            push("num", value, col, { t = t, text = text .. suffix })
            i = i + #text + #suffix
        elseif c == "'" then
            if src:sub(i + 1, i + 1) == "'" then fail(line, col, "pusty znak ''") end
            local code, j = readChar(src, i + 1, line, col)
            if src:sub(j, j) ~= "'" then fail(line, col, "niezamkniety znak (brak ')") end
            push("char", code, col)
            i = j + 1
        elseif c == '"' then
            local parts, j = {}, i + 1
            while true do
                local d = src:sub(j, j)
                if d == "" or d == "\n" then fail(line, col, "niezamkniety napis (brak \")") end
                if d == '"' then break end
                local code
                code, j = readChar(src, j, line, col)
                parts[#parts + 1] = string.char(code)
            end
            push("str", table.concat(parts), col)
            i = j + 1
        else
            local op
            for _, o in ipairs(OPS) do
                if src:sub(i, i + #o - 1) == o then op = o break end
            end
            if not op then fail(line, col, "nieoczekiwany znak '" .. c .. "'") end
            push("op", op, col)
            i = i + #op
        end
    end
    return toks
end

-- ---------------------------------------------------------------------
-- Preprocesor
-- ---------------------------------------------------------------------
local function copyTok(t, line, col)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    c.line, c.col = line, col
    return c
end

function lexer.tokenize(src)
    local raw = rawTokens(src)
    local macros = {}
    local out = {}
    local includes = {}

    local function expand(tokens, hide)
        local res = {}
        local i = 1
        while i <= #tokens do
            local t = tokens[i]
            local m = t.k == "id" and macros[t.v]
            if m and not hide[t.v] then
                local h = {}
                for k in pairs(hide) do h[k] = true end
                h[t.v] = true
                if m.params then
                    local nx = tokens[i + 1]
                    if nx and nx.k == "op" and nx.v == "(" then
                        -- argumenty rozdzielone przecinkami na glebokosci 0
                        local args, cur, depth, j = {}, {}, 0, i + 2
                        while true do
                            local a = tokens[j]
                            if not a then fail(t.line, t.col, "niezamkniete wywolanie makra " .. t.v) end
                            if a.k == "op" and (a.v == "(" or a.v == "[" or a.v == "{") then depth = depth + 1 end
                            if a.k == "op" and (a.v == ")" or a.v == "]" or a.v == "}") then
                                if depth == 0 and a.v == ")" then break end
                                depth = depth - 1
                            end
                            if a.k == "op" and a.v == "," and depth == 0 then
                                args[#args + 1] = cur
                                cur = {}
                            else
                                cur[#cur + 1] = a
                            end
                            j = j + 1
                        end
                        if #cur > 0 or #args > 0 then args[#args + 1] = cur end
                        if #args ~= #m.params then
                            fail(t.line, t.col, ("makro %s oczekuje %d argumentow, podano %d"):format(t.v, #m.params, #args))
                        end
                        local body = {}
                        for _, b in ipairs(m.body) do
                            local pi = b.k == "id" and m.index[b.v]
                            if pi then
                                for _, a in ipairs(expand(args[pi], hide)) do body[#body + 1] = copyTok(a, t.line, t.col) end
                            else
                                body[#body + 1] = copyTok(b, t.line, t.col)
                            end
                        end
                        for _, b in ipairs(expand(body, h)) do res[#res + 1] = b end
                        i = j + 1
                    else
                        res[#res + 1] = t
                        i = i + 1
                    end
                else
                    local body = {}
                    for _, b in ipairs(m.body) do body[#body + 1] = copyTok(b, t.line, t.col) end
                    for _, b in ipairs(expand(body, h)) do res[#res + 1] = b end
                    i = i + 1
                end
            else
                res[#res + 1] = t
                i = i + 1
            end
        end
        return res
    end

    local cond = {}       -- stos { active, taken, parentActive }
    local function active() return #cond == 0 or cond[#cond].active end
    local segment = {}
    local function flush()
        if #segment > 0 then
            for _, t in ipairs(expand(segment, {})) do out[#out + 1] = t end
            segment = {}
        end
    end

    for _, t in ipairs(raw) do
        if t.k == "pp" then
            local name, rest = t.v:match("^%s*(%a*)%s*(.-)%s*$")
            if name == "ifdef" or name == "ifndef" then
                local id = rest:match("^[%a_][%w_]*")
                local def = id and macros[id] ~= nil
                local on = (name == "ifdef") == def
                cond[#cond + 1] = { active = active() and on, taken = on, parent = active() }
            elseif name == "if" then
                local on
                local d = rest:match("^defined%s*%(?%s*([%a_][%w_]*)%s*%)?$")
                local nd = rest:match("^!%s*defined%s*%(?%s*([%a_][%w_]*)%s*%)?$")
                if d then on = macros[d] ~= nil
                elseif nd then on = macros[nd] == nil
                elseif rest:match("^%d+$") then on = tonumber(rest) ~= 0
                elseif macros[rest] and #macros[rest].body == 1 and macros[rest].body[1].k == "num" then
                    on = macros[rest].body[1].v ~= 0
                else
                    if active() then fail(t.line, t.col, "#if obsluguje tylko liczby i defined(...)") end
                    on = false
                end
                cond[#cond + 1] = { active = active() and on, taken = on, parent = active() }
            elseif name == "elif" then
                local c = cond[#cond]
                if not c then fail(t.line, t.col, "#elif bez #if") end
                local on = false
                local d = rest:match("^defined%s*%(?%s*([%a_][%w_]*)%s*%)?$")
                if d then on = macros[d] ~= nil elseif rest:match("^%d+$") then on = tonumber(rest) ~= 0 end
                c.active = c.parent and not c.taken and on
                c.taken = c.taken or on
            elseif name == "else" then
                local c = cond[#cond]
                if not c then fail(t.line, t.col, "#else bez #if") end
                c.active = c.parent and not c.taken
                c.taken = true
            elseif name == "endif" then
                if #cond == 0 then fail(t.line, t.col, "#endif bez #if") end
                cond[#cond] = nil
            elseif active() then
                flush()
                if name == "include" then
                    includes[#includes + 1] = rest:match("^[<\"]([^>\"]+)") or rest
                elseif name == "define" then
                    local id, after = rest:match("^([%a_][%w_]*)(.*)$")
                    if not id then fail(t.line, t.col, "#define bez nazwy") end
                    local m = { body = {} }
                    local params, body = after:match("^%(([^)]*)%)(.*)$")
                    if params then
                        m.params, m.index = {}, {}
                        for raw in params:gmatch("[^,]+") do
                            local p = raw:match("^%s*(.-)%s*$")
                            if p == "..." then fail(t.line, t.col, "makra ze zmienna liczba argumentow nie sa obslugiwane") end
                            m.params[#m.params + 1] = p
                            m.index[p] = #m.params
                        end
                        after = body
                    end
                    if after:find("#", 1, true) then fail(t.line, t.col, "operatory # i ## w makrach nie sa obslugiwane") end
                    for _, b in ipairs(rawTokens(after)) do
                        b.line, b.col = t.line, t.col
                        m.body[#m.body + 1] = b
                    end
                    macros[id] = m
                elseif name == "undef" then
                    macros[rest:match("^[%a_][%w_]*") or ""] = nil
                elseif name == "pragma" or name == "" or name == "line" then
                    -- pomijamy
                elseif name == "error" then
                    fail(t.line, t.col, "#error " .. rest)
                else
                    fail(t.line, t.col, "nieznana dyrektywa #" .. name)
                end
            end
        elseif active() then
            segment[#segment + 1] = t
        end
    end
    flush()
    if #cond > 0 then fail(raw[#raw] and raw[#raw].line or 1, 1, "brak #endif") end
    local last = out[#out]
    out[#out + 1] = { k = "eof", v = "koniec pliku", line = last and last.line or 1, col = last and (last.col + 1) or 1 }
    return out, includes
end

return lexer
