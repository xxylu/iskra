--[[
  Iskra OS - obsluga "polecenie &" w terminalu.
  Opakowuje funkcje read() shella CraftOS: linia zakonczona znakiem "&"
  zamieniana jest na "bgrun polecenie", ktore uruchamia je w tle.
]]
return function(read)
    return function(...)
        local line = read(...)
        if type(line) == "string" then
            local cmd = line:match("^(.-)%s*&%s*$")
            if cmd and cmd:match("%S") and not cmd:match("&$") then
                return "bgrun " .. cmd
            end
        end
        return line
    end
end
