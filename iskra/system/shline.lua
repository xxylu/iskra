--[[
  NexiOS - wykonanie linii polecen z potokami i przekierowaniami
  (lib/pipeline.lua). Terminal (lib/jobs.lua) zamienia na nie linie
  z |, >, <, &&, ;, ~, $... - argument to linia zakodowana P.encode.
]]
if not (iskra and iskra.root) then
    printError("Ten program dziala tylko w NexiOS.")
    return
end
local P = dofile("/" .. fs.combine(iskra.root, "lib/pipeline.lua"))
-- kod wyjscia poprzedniej linii ($?) - zapisany przez terminal (lib/jobs.lua)
local prev, sh = nil, shell
while type(sh) == "table" and prev == nil do
    prev = rawget(sh, "__status")
    local mt = getmetatable(sh)
    sh = mt and type(mt.__index) == "table" and mt.__index or nil
end
local res = P.exec(P.decode(... or ""), { shell = shell, multishell = multishell, status = tonumber(prev) or true })
if res == "stop" then error("Terminated", 0) end
if res ~= true then error("", 0) end
