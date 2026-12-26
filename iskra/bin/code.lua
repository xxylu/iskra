-- Iskra OS - code: otwiera plik albo folder w edytorze Code
--   code [plik | folder]
if not (iskra and iskra.gui) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end
local path = ...
if path then path = "/" .. shell.resolve(path) end
local pid = iskra.gui.open("code", path)
if not pid then printError("Brak aplikacji Code (zainstaluj ja instalatorem)") end
