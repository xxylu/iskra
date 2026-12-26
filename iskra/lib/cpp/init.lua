--[[
  Iskra OS - C/C++ (poziom 1): kompilacja do Lua i uruchamianie

  local cpp = loadfile("/iskra/lib/cpp/init.lua")("/iskra/lib/cpp")
  cpp.compile(zrodlo) -> { ok = true, lua = kod, map = linie, main = info }
                       | { ok = false, line, col, msg }
  cpp.run(wynik, io, argv) -> kod wyjscia | nil, { line, msg }
    io - jak w runtime.lua (write, read, yield, clock, color...)
]]

local dir = ...
local function load_(name)
    local fn, err = loadfile(dir .. "/" .. name .. ".lua")
    if not fn then error(err, 0) end
    return fn()
end

local lexer = load_("lexer")
local parser = load_("parser")
local compiler = load_("compiler")
local runtime = load_("runtime")

local cpp = { version = "1.0" }

function cpp.compile(src)
    local ok, res = pcall(function()
        local toks = lexer.tokenize(src)
        local ast = parser.parse(toks)
        local lua, map, main = compiler.compile(ast)
        return { ok = true, lua = lua, map = map, main = main }
    end)
    if ok then
        local fn, lerr = load(res.lua, "=cpp", "t", {})
        if not fn then
            return { ok = false, line = 0, msg = "blad wewnetrzny kompilatora: " .. tostring(lerr), internal = true }
        end
        return res
    end
    if type(res) == "table" and res.msg then
        return { ok = false, line = res.line or 0, col = res.col, msg = res.msg }
    end
    return { ok = false, line = 0, msg = "blad wewnetrzny kompilatora: " .. tostring(res), internal = true }
end

local LUA_MSG = {
    { "stack overflow", "przepelnienie stosu - za gleboka rekurencja (brak warunku konca?)" },
    { "not enough memory", "brak pamieci" },
    { "attempt to perform arithmetic", "dzialanie na nieprawidlowej wartosci" },
    { "attempt to compare", "porownanie nieprawidlowych wartosci" },
    { "attempt to index", "odwolanie do nieistniejacego elementu" },
    { "attempt to call", "wywolanie nieistniejacej funkcji" },
    { "invalid order function", "funkcja porownujaca w sort jest niespojna" },
}

-- Komunikat bledu wykonania -> { line = linia C, msg }
local function runtimeError(e, map)
    if type(e) == "table" then return { line = 0, msg = tostring(e.msg or e) } end
    e = tostring(e)
    local line, msg = e:match("^cpp:(%d+): (.*)$")
    local cline = 0
    if line then
        line = tonumber(line)
        while line > 0 and (map[line] or 0) == 0 do line = line - 1 end
        cline = map[line] or 0
    else
        msg = e:gsub("^[^:]*:%d+: ", "")
    end
    for _, m in ipairs(LUA_MSG) do
        if msg:find(m[1], 1, true) then
            msg = m[2]
            break
        end
    end
    return { line = cline, msg = msg }
end

function cpp.run(compiled, io, argv)
    local env = {
        string = string, math = math, table = table, error = error, tostring = tostring,
        tonumber = tonumber, type = type, setmetatable = setmetatable, rawget = rawget,
    }
    local fn = load(compiled.lua, "=cpp", "t", env)
    local rt = runtime.new(io)
    local ok, res = pcall(function()
        local main = fn(rt)
        if compiled.main.params == 2 then
            local args = { n = #argv }
            for i = 0, #argv - 1 do args[i] = argv[i + 1] end
            return main(#argv, args)
        end
        return main()
    end)
    pcall(rt.flush)
    if ok then
        if compiled.main.ret == "void" then return 0 end
        return rt.W32(tonumber(res) or 0)
    end
    if type(res) == "table" and res.cppExit then return rt.W32(res.cppExit) end
    if type(res) == "table" and res.cppTerminate then return nil, { line = 0, msg = "przerwano (Ctrl+T)" } end
    if res == "Terminated" then return nil, { line = 0, msg = "przerwano (Ctrl+T)" } end
    return nil, runtimeError(res, compiled.map)
end

return cpp
