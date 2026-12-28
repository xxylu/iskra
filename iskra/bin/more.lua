-- NexiOS - more: przegladanie tekstu strona po stronie (to samo co less)
--   more [plik...]      polecenie | more
--   Klawisze: spacja - strona dalej, b - wstecz, strzalki, /tekst - szukaj, q - koniec (jak w less)
local less = iskra and loadfile(fs.combine(iskra.root, "bin/less.lua"), nil, _ENV or getfenv(1))
if not less then printError("Ten program dziala tylko w NexiOS.") return end
return less(...)
