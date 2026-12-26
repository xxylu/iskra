--[[
  Iskra OS - C/C++: srodowisko uruchomieniowe dla skompilowanych programow

  runtime.new(io) -> rt (tabela funkcji uzywanych przez wygenerowany kod)
    io.write(s)      - wypisanie tekstu
    io.read()        - jedna linia wejscia (bez \n) albo nil (koniec danych)
    io.yield()       - oddanie sterowania systemowi (opcjonalnie)
    io.clock()       - czas w sekundach
    io.color(err)    - true: kolor bledu (cerr), false: zwykly
    io.waitKey()     - czeka na klawisz (system("pause"))
    io.clear()       - czysci ekran (system("cls"))
  Bledy wykonania to zwykle error(...) z komunikatem po polsku; exit(n)
  zglasza { cppExit = n }.
]]

local runtime = {}

local floor, ceil, fmod, huge = math.floor, math.ceil, math.fmod, math.huge
local sbyte, schar, srep, ssub, sfind, sformat = string.byte, string.char, string.rep, string.sub, string.find, string.format
local P32, P31, P16, P8 = 4294967296, 2147483648, 65536, 256
local MAXEXACT = 9007199254740992
local MAX_ELEMS = 4000000

-- ------------------------------------------------------------- liczby
local function W32(x)
    if x >= -2147483648 and x <= 2147483647 then return x end
    if x ~= x or x == huge or x == -huge then return 0 end
    x = x % P32
    if x >= P31 then x = x - P32 end
    return x
end
local function WU32(x)
    if x >= 0 and x < P32 then return x end
    if x ~= x or x == huge or x == -huge then return 0 end
    return x % P32
end
local function W16(x)
    if x >= -32768 and x <= 32767 then return x end
    x = x % P16
    if x >= 32768 then x = x - P16 end
    return x
end
local function WU16(x)
    if x >= 0 and x < P16 then return x end
    return x % P16
end
local function W8(x)
    if x >= -128 and x <= 127 then return x end
    x = x % P8
    if x >= 128 then x = x - P8 end
    return x
end
local function WU8(x)
    if x >= 0 and x < P8 then return x end
    return x % P8
end
local function IMUL(a, b)
    local p = a * b
    if p >= -MAXEXACT and p <= MAXEXACT then return W32(p) end
    local bl = b % P16
    local bh = (b - bl) / P16
    return W32((a * bh % P32) * P16 + a * bl)
end
local function UMUL(a, b)
    local p = a * b
    if p >= 0 and p <= MAXEXACT then return WU32(p) end
    local bl = b % P16
    local bh = (b - bl) / P16
    return ((a * bh % P32) * P16 + a * bl) % P32
end
local function IDIV(a, b)
    if b == 0 then error("dzielenie przez zero", 2) end
    local q = a / b
    if q >= 0 then return floor(q) end
    return ceil(q)
end
local function IMOD(a, b)
    if b == 0 then error("dzielenie przez zero (reszta z dzielenia % 0)", 2) end
    local r = fmod(a, b)
    if r == 0 then return 0 end
    return r
end
local function TRUNC(x)
    if x >= 0 then return floor(x) end
    return ceil(x)
end

-- operacje bitowe (32 bity, bez zaleznosci od bit32)
local band32, bor32, bxor32
if type(bit32) == "table" and bit32.band then
    band32, bor32, bxor32 = bit32.band, bit32.bor, bit32.bxor
else
    local function bitop(a, b, f)
        a, b = a % P32, b % P32
        local r, p = 0, 1
        for _ = 1, 32 do
            local x, y = a % 2, b % 2
            if f(x, y) then r = r + p end
            a, b, p = (a - x) / 2, (b - y) / 2, p * 2
        end
        return r
    end
    band32 = function(a, b) return bitop(a, b, function(x, y) return x == 1 and y == 1 end) end
    bor32 = function(a, b) return bitop(a, b, function(x, y) return x == 1 or y == 1 end) end
    bxor32 = function(a, b) return bitop(a, b, function(x, y) return x ~= y end) end
end
local function split64(x)
    local lo = x % P32
    return (x - lo) / P32, lo
end
local function op64(f)
    return function(a, b)
        local ah, al = split64(a)
        local bh, bl = split64(b)
        return W32(f(ah, bh)) * P32 + f(al, bl)
    end
end

function runtime.new(io)
    local rt = { G = {} }
    rt.W32, rt.WU32, rt.W16, rt.WU16, rt.W8, rt.WU8 = W32, WU32, W16, WU16, W8, WU8
    rt.IMUL, rt.UMUL, rt.IDIV, rt.IMOD, rt.TRUNC = IMUL, UMUL, IDIV, IMOD, TRUNC
    rt.BAND, rt.BOR, rt.BXOR = band32, bor32, bxor32
    rt.BAND64, rt.BOR64, rt.BXOR64 = op64(band32), op64(bor32), op64(bxor32)
    function rt.WU64(x)
        if x >= 0 then return x end
        return x + 18446744073709551616
    end
    function rt.SHL32(a, n)
        if n < 0 or n >= 32 then return 0 end
        a = a % P32
        return (a % 2 ^ (32 - n)) * 2 ^ n
    end

    local clock = io.clock or os.clock
    local startClock = clock()

    -- -------------------------------------------------------- wyjscie
    local outbuf, outn = {}, 0
    local function flush()
        if outn > 0 then
            local s = table.concat(outbuf, "", 1, outn)
            outbuf, outn = {}, 0
            io.write(s)
        end
    end
    rt.flush = flush
    local function put(s)
        outn = outn + 1
        outbuf[outn] = s
        if outn >= 256 then flush() end
    end

    local fmt = { prec = 6, mode = "default", width = 0, fill = " ", align = "right", boolalpha = false,
        showpoint = false }
    local function pad(s)
        local w = fmt.width
        if w > 0 then
            fmt.width = 0
            if #s < w then
                local p = srep(fmt.fill, w - #s)
                if fmt.align == "left" then return s .. p end
                return p .. s
            end
        end
        return s
    end
    local function itos(n)
        if n == 0 then return "0" end
        if n ~= n then return "nan" end
        if n == huge then return "inf" end
        if n == -huge then return "-inf" end
        return sformat("%.0f", n)
    end
    local function ftos(x)
        local p = fmt.prec
        if fmt.mode == "fixed" then return sformat("%." .. p .. "f", x) end
        if fmt.mode == "scientific" then return sformat("%." .. p .. "e", x) end
        if p < 1 then p = 1 end
        local s = sformat((fmt.showpoint and "%#." or "%.") .. p .. "g", x)
        return s
    end
    rt.itos = itos
    function rt.dtos(x) return sformat("%f", x) end
    local function CH(c) return schar(c % 256) end
    rt.CH = CH
    rt.OUTS = function(s) put(pad(s)) end
    rt.OUTC = function(c) put(pad(CH(c))) end
    rt.OUTI = function(n) put(pad(itos(n))) end
    rt.OUTF = function(x) put(pad(ftos(x))) end
    rt.OUTB = function(b)
        if fmt.boolalpha then put(pad(b and "true" or "false")) else put(pad(b and "1" or "0")) end
    end
    function rt.endl()
        put("\n")
        flush()
    end
    function rt.setprecision(p) fmt.prec = math.max(0, p) end
    function rt.setw(w) fmt.width = math.max(0, w) end
    function rt.setfill(c) fmt.fill = CH(c) end
    function rt.floatmode(m) fmt.mode = (m == "defaultfloat") and "default" or m end
    function rt.boolalpha(b) fmt.boolalpha = b end
    function rt.align(a) fmt.align = a end
    function rt.showpoint(b) fmt.showpoint = b end
    function rt.cerr(on)
        flush()
        if io.color then io.color(on) end
    end

    -- --------------------------------------------------------- wejscie
    local inbuf, inpos = "", 1
    local eof, good = false, true
    local function fill()
        if eof then return false end
        flush()
        local line = io.read()
        if line == nil then
            eof = true
            return false
        end
        inbuf = ssub(inbuf, inpos) .. line .. "\n"
        inpos = 1
        return true
    end
    local function skipWs()
        while true do
            local s = sfind(inbuf, "[^ \t\r\n\v\f]", inpos)
            if s then
                inpos = s
                return true
            end
            inbuf, inpos = "", 1
            if not fill() then return false end
        end
    end
    local function matchNumber(allowFloat)
        local tok = inbuf:match("^[+-]?%d+", inpos)
        if allowFloat then
            local f = inbuf:match("^[+-]?%d*%.?%d*", inpos)
            if f and f:find("%d") then
                local e = inbuf:match("^[eE][+-]?%d+", inpos + #f)
                tok = f .. (e or "")
            elseif not tok then
                local special = inbuf:match("^[+-]?[iI][nN][fF]", inpos) or inbuf:match("^[nN][aA][nN]", inpos)
                if special then
                    inpos = inpos + #special
                    local neg = special:sub(1, 1) == "-"
                    if special:lower():find("nan") then return 0 / 0 end
                    return neg and -huge or huge
                end
            end
        end
        if not tok then return nil end
        inpos = inpos + #tok
        return tonumber(tok)
    end
    function rt.CINOK() return good end
    function rt.cinclear() good = true end
    function rt.eof() return eof and inpos > #inbuf end
    function rt.inInt()
        if not good or not skipWs() then
            good = false
            return nil
        end
        local v = matchNumber(false)
        if not v then good = false end
        return v
    end
    function rt.inNum()
        if not good or not skipWs() then
            good = false
            return nil
        end
        local v = matchNumber(true)
        if not v then good = false end
        return v
    end
    function rt.inWord()
        if not good or not skipWs() then
            good = false
            return nil
        end
        local w = inbuf:match("^%S+", inpos)
        inpos = inpos + #w
        return w
    end
    function rt.inChar()
        if not good or not skipWs() then
            good = false
            return nil
        end
        local c = sbyte(inbuf, inpos)
        inpos = inpos + 1
        return W8(c)
    end
    function rt.getline(delim)
        if not good then return nil end
        delim = schar(delim % 256)
        if inpos > #inbuf and not fill() then
            good = false
            return nil
        end
        local parts = {}
        while true do
            local e = sfind(inbuf, delim, inpos, true)
            if e then
                parts[#parts + 1] = ssub(inbuf, inpos, e - 1)
                inpos = e + 1
                return table.concat(parts)
            end
            parts[#parts + 1] = ssub(inbuf, inpos)
            inbuf, inpos = "", 1
            if not fill() then
                local s = table.concat(parts)
                if s == "" then good = false return nil end
                return s
            end
        end
    end
    function rt.ignore(n, delim)
        for _ = 1, n do
            if inpos > #inbuf and not fill() then return end
            local c = sbyte(inbuf, inpos)
            inpos = inpos + 1
            if delim and c == delim % 256 then return end
        end
    end
    function rt.getchar()
        if inpos > #inbuf then
            inbuf, inpos = "", 1
            if not fill() then return -1 end
        end
        local c = sbyte(inbuf, inpos)
        inpos = inpos + 1
        return c
    end

    -- ------------------------------------------------------------ C stdio
    local function cstr(v)
        if type(v) ~= "table" then return v == nil and "(null)" or tostring(v) end
        local parts = {}
        for i = 0, v.n - 1 do
            local c = v[i]
            if c == 0 then break end
            parts[#parts + 1] = schar(c % 256)
        end
        return table.concat(parts)
    end
    rt.cstr = cstr

    function rt.printf(f, ...)
        f = cstr(f)
        local args = { ... }
        local ai = 0
        local function nextArg()
            ai = ai + 1
            if ai > #args then error("printf: za malo argumentow do formatu", 3) end
            return args[ai]
        end
        local res = {}
        local i = 1
        while i <= #f do
            local p = sfind(f, "%", i, true)
            if not p then
                res[#res + 1] = ssub(f, i)
                break
            end
            res[#res + 1] = ssub(f, i, p - 1)
            local flags, width, dot, prec, len, conv = f:match("^%%([-+ #0]*)(%*?%d*)(%.?)(%*?%d*)([hlLqjzt]*)(.)", p)
            if not conv then error("printf: niepoprawny format", 2) end
            local spec = "%%" .. flags .. width .. dot .. prec .. len .. conv
            i = p + #flags + #width + #dot + #prec + #len + 2
            if conv == "%" then
                res[#res + 1] = "%"
            else
                if width == "*" then width = tostring(TRUNC(nextArg())) end
                if prec == "*" then prec = tostring(TRUNC(nextArg())) end
                local v = nextArg()
                local fs = "%" .. flags .. width .. dot .. prec
                if conv == "d" or conv == "i" then
                    res[#res + 1] = sformat(fs .. "d", TRUNC(tonumber(v) or 0))
                elseif conv == "u" then
                    local n = TRUNC(tonumber(v) or 0)
                    if n < 0 then n = n + (len:find("l") and 18446744073709551616 or P32) end
                    res[#res + 1] = sformat("%" .. flags .. width .. ".0f", n)
                elseif conv == "x" or conv == "X" or conv == "o" then
                    local n = TRUNC(tonumber(v) or 0)
                    if n < 0 then n = n + P32 end
                    res[#res + 1] = sformat(fs .. conv, n)
                elseif conv:match("[fFeEgG]") then
                    res[#res + 1] = sformat(fs .. (conv == "F" and "f" or conv), tonumber(v) or 0)
                elseif conv == "c" then
                    res[#res + 1] = sformat("%" .. flags .. width .. "s", CH(tonumber(v) or 0))
                elseif conv == "s" then
                    res[#res + 1] = sformat(fs .. "s", cstr(v))
                else
                    error("printf: nieobslugiwany format %" .. conv, 2)
                end
            end
        end
        local s = table.concat(res)
        put(s)
        return #s
    end
    function rt.puts(s)
        put(cstr(s) .. "\n")
        return 1
    end
    function rt.putchar(c)
        put(CH(c))
        return c
    end

    function rt.scanf(f)
        local r = { n = 0 }
        local count, hitEof = 0, false
        local i = 1
        while i <= #f do
            local c = ssub(f, i, i)
            if c:match("%s") then
                if not skipWs() then hitEof = true end
                i = i + 1
            elseif c == "%" then
                local spec = f:match("^%%%*?%d*[hlLqjzt]*[diuoxXfFeEgGaAcs%%]", i)
                    or f:match("^%%%*?%d*%[%^?%]?[^%]]*%]", i)
                i = i + #spec
                local suppress = ssub(spec, 2, 2) == "*"
                local conv = ssub(spec, -1)
                local v
                if conv == "%" then
                    if not skipWs() or ssub(inbuf, inpos, inpos) ~= "%" then break end
                    inpos = inpos + 1
                elseif conv == "c" then
                    if inpos > #inbuf then
                        inbuf, inpos = "", 1
                        if not fill() then hitEof = true break end
                    end
                    v = W8(sbyte(inbuf, inpos))
                    inpos = inpos + 1
                elseif conv == "]" then
                    local set = spec:match("%[(.*)%]$")
                    local neg = ssub(set, 1, 1) == "^"
                    if neg then set = ssub(set, 2) end
                    local cls = "[" .. (neg and "^" or "") .. set:gsub("[%%%]%^%-]", function(m)
                        if m == "-" and #set > 1 then return "-" end
                        return "%" .. m
                    end) .. "]+"
                    if inpos > #inbuf then
                        inbuf, inpos = "", 1
                        if not fill() then hitEof = true break end
                    end
                    v = inbuf:match("^" .. cls, inpos)
                    if not v then break end
                    inpos = inpos + #v
                else
                    if not skipWs() then hitEof = true break end
                    if conv == "s" then
                        v = inbuf:match("^%S+", inpos)
                        inpos = inpos + #v
                    elseif conv:match("[fFeEgGaA]") then
                        v = matchNumber(true)
                    elseif conv == "x" or conv == "X" then
                        local tok = inbuf:match("^[+-]?0[xX]%x+", inpos) or inbuf:match("^[+-]?%x+", inpos)
                        if tok then
                            inpos = inpos + #tok
                            local neg = tok:sub(1, 1) == "-"
                            v = tonumber((tok:gsub("^[+-]", ""):gsub("^0[xX]", "")), 16)
                            if neg then v = -v end
                        end
                    elseif conv == "o" then
                        local tok = inbuf:match("^[0-7]+", inpos)
                        if tok then
                            inpos = inpos + #tok
                            v = tonumber(tok, 8)
                        end
                    else
                        v = matchNumber(false)
                    end
                    if v == nil then break end
                end
                if v ~= nil and not suppress then
                    count = count + 1
                    r[count] = v
                end
            else
                if inpos > #inbuf then
                    inbuf, inpos = "", 1
                    if not fill() then hitEof = true break end
                end
                if ssub(inbuf, inpos, inpos) ~= c then break end
                inpos = inpos + 1
                i = i + 1
            end
        end
        r.n = count
        r.ret = (count == 0 and hitEof) and -1 or count
        return r
    end

    function rt.fgets(arr, n)
        if inpos > #inbuf then
            inbuf, inpos = "", 1
            if not fill() then return false end
        end
        local e = sfind(inbuf, "\n", inpos, true) or #inbuf
        local maxLen = math.min(n - 1, arr.n - 1)
        if e - inpos + 1 > maxLen then e = inpos + maxLen - 1 end
        local s = ssub(inbuf, inpos, e)
        inpos = e + 1
        rt.strcpy(arr, s)
        return true
    end

    -- --------------------------------------------------- napisy i char[]
    function rt.SGET(s, i)
        local b = sbyte(s, i + 1)
        if not b or i < 0 then
            error(("indeks %s poza napisem (dlugosc %d)"):format(itos(i), #s), 2)
        end
        if b > 127 then b = b - 256 end
        return b
    end
    function rt.SSET(s, i, c)
        if i < 0 or i >= #s then
            error(("indeks %s poza napisem (dlugosc %d)"):format(itos(i), #s), 2)
        end
        return ssub(s, 1, i) .. CH(c) .. ssub(s, i + 2)
    end
    local function outOfRange(what, level) error(what, level or 3) end
    function rt.substr(s, pos, len)
        if pos < 0 or pos > #s then outOfRange("substr: pozycja " .. itos(pos) .. " poza napisem (dlugosc " .. #s .. ")") end
        if not len or len < 0 then return ssub(s, pos + 1) end
        return ssub(s, pos + 1, pos + len)
    end
    function rt.find(s, x, pos)
        pos = pos or 0
        if pos < 0 or pos > #s then return -1 end
        local i = sfind(s, x, pos + 1, true)
        return i and (i - 1) or -1
    end
    function rt.rfind(s, x, pos)
        if not pos or pos < 0 or pos > #s - #x then pos = #s - #x end
        for i = pos, 0, -1 do
            if ssub(s, i + 1, i + #x) == x then return i end
        end
        return -1
    end
    function rt.popback(s)
        if #s == 0 then error("pop_back na pustym napisie", 2) end
        return ssub(s, 1, -2)
    end
    function rt.sinsert(s, pos, x)
        if pos < 0 or pos > #s then outOfRange("insert: pozycja poza napisem") end
        return ssub(s, 1, pos) .. x .. ssub(s, pos + 1)
    end
    function rt.serase(s, pos, len)
        if pos < 0 or pos > #s then outOfRange("erase: pozycja poza napisem") end
        if not len or len < 0 then return ssub(s, 1, pos) end
        return ssub(s, 1, pos) .. ssub(s, pos + len + 1)
    end
    function rt.sreplace(s, pos, len, x)
        if pos < 0 or pos > #s then outOfRange("replace: pozycja poza napisem") end
        return ssub(s, 1, pos) .. x .. ssub(s, pos + len + 1)
    end
    function rt.smax(a, b) return a < b and b or a end
    function rt.smin(a, b) return b < a and b or a end

    function rt.strlen(v)
        if type(v) ~= "table" then return #v end
        for i = 0, v.n - 1 do
            if v[i] == 0 then return i end
        end
        return v.n
    end
    function rt.strcmp(a, b)
        a, b = cstr(a), cstr(b)
        if a == b then return 0 end
        return a < b and -1 or 1
    end
    function rt.strcpy(dst, src)
        src = cstr(src)
        if #src + 1 > dst.n then
            error(("napis (%d znakow + \\0) nie miesci sie w tablicy char[%d]"):format(#src, dst.n), 2)
        end
        for i = 1, #src do dst[i - 1] = W8(sbyte(src, i)) end
        dst[#src] = 0
    end
    function rt.strcat(dst, src)
        local cur = cstr(dst)
        rt.strcpy(dst, cur .. cstr(src))
    end
    function rt.strbytes(s)
        local t = {}
        for i = 1, #s do t[i] = W8(sbyte(s, i)) end
        t[#s + 1] = 0
        return t
    end

    -- ------------------------------------------------------------ tablice
    local ARR = {
        __index = function(t, k)
            error(("indeks %s poza tablica (rozmiar %d)"):format(type(k) == "number" and itos(k) or tostring(k),
                rawget(t, "n")), 2)
        end,
        __newindex = function(t, k)
            error(("indeks %s poza tablica (rozmiar %d)"):format(type(k) == "number" and itos(k) or tostring(k),
                rawget(t, "n")), 2)
        end,
    }
    local function checkDims(dims)
        local total = 1
        for _, d in ipairs(dims) do
            if d < 0 then error("ujemny rozmiar tablicy (" .. itos(d) .. ")", 3) end
            total = total * d
        end
        if total > MAX_ELEMS then
            error(("tablica jest za duza (%s elementow, najwyzej %d)"):format(itos(total), MAX_ELEMS), 3)
        end
    end
    local function build(dims, level, def, list)
        local n = dims[level]
        local t = { n = n }
        if level == #dims then
            for i = 0, n - 1 do
                local v = list and list[i + 1]
                if v == nil then v = def end
                t[i] = v
            end
        else
            for i = 0, n - 1 do t[i] = build(dims, level + 1, def, list and list[i + 1]) end
        end
        return setmetatable(t, ARR)
    end
    function rt.newarr(dims, def)
        checkDims(dims)
        return build(dims, 1, def, nil)
    end
    function rt.arrlist(dims, def, list)
        checkDims(dims)
        return build(dims, 1, def, list)
    end
    function rt.arrstr(n, s)
        if n < #s + 1 then error("napis nie miesci sie w tablicy", 2) end
        return build({ n }, 1, 0, rt.strbytes(s))
    end
    local function fillValue(v, base)
        local b = v % 256
        if base == "char" then return W8(b) end
        if base == "uchar" then return b end
        if base == "bool" then return v ~= 0 end
        if base == "string" then error("memset nie dziala dla tablic string", 3) end
        if b == 0 then return 0 end
        if b == 255 and not base:match("^u") then return -1 end
        if base == "double" then return 0 / 0 end
        local width = (base == "short" or base == "ushort") and 2 or ((base == "ll" or base == "ull") and 8 or 4)
        local x = 0
        for _ = 1, width do x = x * 256 + b end
        if base == "int" then return W32(x) end
        if base == "short" then return W16(x) end
        return x
    end
    function rt.memset(t, v, base)
        local fv = fillValue(v, base)
        local function f(a)
            for i = 0, a.n - 1 do
                if type(a[i]) == "table" then f(a[i]) else a[i] = fv end
            end
        end
        f(t)
    end
    local function comparator(cmp)
        if cmp == nil or cmp == "less" then return nil end
        if cmp == "greater" then return function(a, b) return a > b end end
        return function(a, b) return cmp(a, b) == true end
    end
    local function checkRange(t, a, b, name)
        if a < 0 or b > t.n or a > b then
            error(("%s: zakres [%s, %s) poza tablica (rozmiar %d)"):format(name, itos(a), itos(b), t.n), 3)
        end
    end
    function rt.sortarr(t, a, b, cmp)
        checkRange(t, a, b, "sort")
        local tmp = {}
        for i = a, b - 1 do tmp[#tmp + 1] = t[i] end
        table.sort(tmp, comparator(cmp))
        for i = 1, #tmp do t[a + i - 1] = tmp[i] end
    end
    function rt.revarr(t, a, b)
        checkRange(t, a, b, "reverse")
        local i, j = a, b - 1
        while i < j do
            t[i], t[j] = t[j], t[i]
            i, j = i + 1, j - 1
        end
    end
    function rt.sortstr(s, a, b, cmp)
        if a < 0 or b > #s or a > b then error("sort: zakres poza napisem", 2) end
        local tmp = {}
        for i = a + 1, b do tmp[#tmp + 1] = W8(sbyte(s, i)) end
        table.sort(tmp, comparator(cmp))
        for i = 1, #tmp do tmp[i] = CH(tmp[i]) end
        return ssub(s, 1, a) .. table.concat(tmp) .. ssub(s, b + 1)
    end
    function rt.revstr(s, a, b)
        if a < 0 or b > #s or a > b then error("reverse: zakres poza napisem", 2) end
        return ssub(s, 1, a) .. ssub(s, a + 1, b):reverse() .. ssub(s, b + 1)
    end

    -- --------------------------------------------------------- konwersje
    function rt.stoi(s, base, lenient)
        local num = s:match("^%s*([+-]?%w+)")
        local v
        if num then
            if base == 10 then
                local d = num:match("^[+-]?%d+")
                v = d and tonumber(d)
            else
                local sign, digits = num:match("^([+-]?)(%w+)")
                if base == 16 then digits = digits:gsub("^0[xX]", "") end
                local valid = ""
                for ch in digits:gmatch(".") do
                    if tonumber(ch, base) then valid = valid .. ch else break end
                end
                v = valid ~= "" and tonumber(valid, base)
                if v and sign == "-" then v = -v end
            end
        end
        if not v then
            if lenient then return 0 end
            error("stoi: \"" .. s .. "\" to nie liczba", 2)
        end
        return v
    end
    function rt.stod(s, lenient)
        local f = s:match("^%s*([+-]?%d*%.?%d*[eE][+-]?%d+)") or s:match("^%s*([+-]?%d*%.?%d*)")
        local v = f and f:find("%d") and tonumber(f)
        if not v then
            if lenient then return 0 end
            error("stod: \"" .. s .. "\" to nie liczba", 2)
        end
        return v
    end
    local function charTest(pattern)
        return function(c) return c >= 0 and c < 256 and schar(c):match(pattern) ~= nil end
    end
    rt.isdigit, rt.isalpha, rt.isalnum = charTest("%d"), charTest("%a"), charTest("%w")
    rt.isspace, rt.isupper, rt.islower = charTest("%s"), charTest("%u"), charTest("%l")
    rt.ispunct, rt.isxdigit, rt.iscntrl = charTest("%p"), charTest("%x"), charTest("%c")
    rt.isprint = function(c) return c >= 32 and c < 127 end
    function rt.toupper(c)
        if c >= 97 and c <= 122 then return c - 32 end
        return c
    end
    function rt.tolower(c)
        if c >= 65 and c <= 90 then return c + 32 end
        return c
    end

    -- --------------------------------------------------------- matematyka
    function rt.round(x)
        if x >= 0 then return floor(x + 0.5) end
        return ceil(x - 0.5)
    end
    rt.log10 = math.log10 or function(x) return math.log(x, 10) end
    function rt.log2(x) return math.log(x) / math.log(2) end
    function rt.cbrt(x)
        if x < 0 then return -((-x) ^ (1 / 3)) end
        return x ^ (1 / 3)
    end
    function rt.hypot(a, b) return math.sqrt(a * a + b * b) end
    rt.atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
    function rt.sinh(x) return (math.exp(x) - math.exp(-x)) / 2 end
    function rt.cosh(x) return (math.exp(x) + math.exp(-x)) / 2 end
    function rt.tanh(x)
        local a, b = math.exp(x), math.exp(-x)
        return (a - b) / (a + b)
    end
    function rt.gcd(a, b)
        a, b = math.abs(a), math.abs(b)
        while b ~= 0 do a, b = b, fmod(a, b) end
        return a
    end
    -- rand(): generator LCG z przykladu w normie ANSI C (RAND_MAX jak w
    -- glibc); powtarzalny po srand i niezalezny od math.random
    local seed = 1
    function rt.srand(s) seed = WU32(TRUNC(s)) % P31 end
    function rt.rand()
        seed = (UMUL(seed, 1103515245) + 12345) % P31
        return seed
    end
    function rt.time()
        if os.epoch then return floor(os.epoch("utc") / 1000) end
        return os.time()
    end
    function rt.clock() return floor((clock() - startClock) * 1000) end

    -- ---------------------------------------------------------- sterowanie
    function rt.exit(code)
        flush()
        error({ cppExit = code }, 0)
    end
    function rt.noreturn(name)
        error("funkcja " .. name .. "() skonczyla sie bez return (a powinna zwrocic wartosc)", 2)
    end
    function rt.system(cmd)
        cmd = cstr(cmd)
        flush()
        if cmd == "pause" then
            io.write("Nacisnij dowolny klawisz, aby kontynuowac . . . ")
            if io.waitKey then io.waitKey() end
            io.write("\n")
            return 0
        elseif cmd == "cls" or cmd == "clear" then
            if io.clear then io.clear() end
            return 0
        end
        if io.color then io.color(true) end
        io.write("[system(\"" .. cmd .. "\") nie jest obslugiwane]\n")
        if io.color then io.color(false) end
        return -1
    end

    -- Wywolanie f(...) w nowej korutynie (swiezy stos - gleboka rekurencja).
    -- Gdy f czeka na zdarzenie (os.pullEvent w read/tick), przekazujemy
    -- oczekiwanie wyzej i oddajemy f otrzymane zdarzenie - jak API parallel.
    local unpack_ = table.unpack or unpack
    local function pack(...) return { n = select("#", ...), ... } end
    local depth = 0
    function rt.deep(f, ...)
        if depth >= 150 then error("przepelnienie stosu - za gleboka rekurencja (brak warunku konca?)", 0) end
        depth = depth + 1
        local co = coroutine.create(f)
        local res = pack(coroutine.resume(co, ...))
        while true do
            if not res[1] then
                depth = depth - 1
                error(res[2], 0)
            end
            if coroutine.status(co) == "dead" then
                depth = depth - 1
                return res[2]
            end
            res = pack(coroutine.resume(co, coroutine.yield(unpack_(res, 2, res.n))))
        end
    end

    local lastYield = clock()
    function rt.tick()
        local now = clock()
        if now - lastYield >= 0.1 then
            flush()
            if io.yield then io.yield() end
            lastYield = clock()
        end
    end
    return rt
end

return runtime
