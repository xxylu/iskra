--[[
  NexiOS - linia polecen terminala: "polecenie &", potoki i przekierowania.
  Opakowuje funkcje read() shella CraftOS:
    * linia zakonczona znakiem "&" - zamieniana na "bgrun polecenie",
      ktore uruchamia je w tle,
    * linia z |, >, <, &&, ;, ~, $... (lib/pipeline.lua) - zamieniana na
      wywolanie system/shline.lua, ktore ja wykona.
  W historii (strzalka w gore) zostaje linia wpisana przez uzytkownika.

  Uzycie: local withJobs = dofile(".../lib/jobs.lua")
          read = withJobs(read)            -- read dla shella CraftOS
          cmd = withJobs.rewrite(linia)    -- linia dla shell.run
          env = withJobs.env(env, read)    -- srodowisko dla rom/programs/shell.lua:
              read jak wyzej, komunikaty shella po polsku i kod wyjscia
              poprzedniej linii ($? w nastepnej linii)
]]
local P

local function rewrite(line)
    if type(line) ~= "string" then return line end
    local out, bg = line, false
    local cmd = line:match("^(.-)%s*&%s*$")
    if cmd and cmd:match("%S") and not cmd:match("&$") then out, bg = cmd, true end
    if not P and iskra and iskra.root then
        local ok, lib = pcall(dofile, "/" .. fs.combine(iskra.root, "lib/pipeline.lua"))
        P = ok and lib or false
    end
    if P and P.needs(out) then out = P.command(out) end
    if bg then out = "bgrun " .. out end
    return out
end

local function wrapRead(read, onLine, onStart)
    local orig = {}   -- linia dla shella -> linia wpisana
    -- shell dopisuje do historii to, co zwrocil read - podmieniamy z powrotem
    local function fixHistory(hist)
        if type(hist) ~= "table" or not next(orig) then return end
        local i = 1
        while i <= #hist do
            local o = orig[hist[i]]
            if o then hist[i] = o end
            if i > 1 and hist[i] == hist[i - 1] then
                table.remove(hist, i)
            else
                i = i + 1
            end
        end
    end
    return function(...)
        fixHistory((select(2, ...)))
        if onStart then onStart() end
        local line = read(...)
        if onLine then onLine(line) end
        local out = rewrite(line)
        if out ~= line then orig[out] = line end
        return out
    end
end

--[[ Srodowisko shella CraftOS (rom/programs/shell.lua). Shell laduje
     programy przez load i wypisuje bledy przez printError ze swojego
     srodowiska - tu je podmieniamy:
       * kod wyjscia linii: 0 - sukces, 1 - blad, 127 - nie ma polecenia,
         130 - przerwano (Ctrl+T); program linii dostaje kod poprzedniej
         w shell.__status (lib/pipeline.lua: $?),
       * "No such program" i "Terminated" po polsku. ]]
local function shellEnv(env, read)
    env = env or {}
    -- armed: linia wpisana, jej program jeszcze nie zaladowany (pierwszy load
    -- po read to program linii - zadania w tle laduja swoje pozniej)
    local st = { code = 0, cur = 0, armed = false, word = nil, reading = false }
    env.read = wrapRead(read, function(line)
        st.code, st.cur, st.armed, st.reading = st.cur, 0, true, false
        st.word = type(line) == "string" and line:match("^%s*(%S+)") or nil
    end, function()
        st.reading, st.armed = true, false
    end)
    env.load = function(chunk, name, mode, penv)
        local fn, err = load(chunk, name, mode, penv)
        if not st.armed then return fn, err end
        st.armed = false
        if not fn then
            st.cur = 1   -- blad skladni programu
            return fn, err
        end
        return function(...)
            local sh = type(penv) == "table" and rawget(penv, "shell")
            if type(sh) == "table" then rawset(sh, "__status", st.code) end
            st.cur = 1
            local res = table.pack(fn(...))
            st.cur = 0
            return table.unpack(res, 1, res.n)
        end
    end
    env.printError = function(msg, ...)
        if msg == "Terminated" then
            -- przerwany program linii (komunikaty zadan w tle, gdy shell
            -- czeka na polecenie, nie zmieniaja kodu wyjscia)
            if not st.reading then st.cur = 130 end
            msg = "Przerwano"
        elseif msg == "No such program" then
            if st.armed then
                st.cur = 127
                msg = (st.word and (st.word .. ": ") or "") .. "nie ma takiego polecenia"
            else
                msg = "Nie ma takiego polecenia"
            end
        end
        return printError(msg, ...)
    end
    return env
end

return setmetatable({ rewrite = rewrite, env = shellEnv }, {
    __call = function(_, read) return wrapRead(read) end,
})
