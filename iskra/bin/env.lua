-- NexiOS - env: zmienne linii polecen (to samo co printenv)
--   env      wszystkie zmienne (NAZWA=wartosc)
local f = iskra and loadfile(fs.combine(iskra.root, "bin/printenv.lua"), nil, _ENV or getfenv(1))
if not f then printError("Ten program dziala tylko w NexiOS.") return end
return f(...)
