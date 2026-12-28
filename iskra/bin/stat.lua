-- NexiOS - stat: szczegoly pliku albo katalogu
--   stat sciezka...
--   Rodzaj, rozmiar, prawa (odczyt/zapis dla ciebie), naped, daty utworzenia i zmiany.
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
if #args == 0 then
    U.err("brak pliku")
    U.hint()
    return U.exit()
end
local function when(ms)
    if type(ms) ~= "number" or ms <= 0 then return "-" end
    return os.date("%Y-%m-%d %H:%M:%S", math.floor(ms / 1000))
end
for k, s in ipairs(U.expand(args)) do
    if not fs.exists(s.path) then
        U.err("'" .. s.name .. "': nie ma takiego pliku ani katalogu")
    else
        if k > 1 then print() end
        local ok, a = pcall(fs.attributes, s.path)
        a = ok and type(a) == "table" and a or {}
        local isDir = fs.isDir(s.path)
        local size = isDir and 0 or (fs.getSize(s.path) or 0)
        local items = 0
        if isDir then items = #fs.list(s.path) end
        print("     Plik: /" .. s.path)
        print("   Rodzaj: " .. (isDir and ("katalog (" .. items .. " " .. U.plural(items, "element", "elementy", "elementow") .. ")") or "zwykly plik"))
        if not isDir then print("  Rozmiar: " .. size .. " B" .. (size >= 1024 and (" (" .. U.size(size, true) .. ")") or "")) end
        print("   Dostep: " .. (fs.isReadOnly(s.path) and "tylko odczyt" or "odczyt i zapis"))
        print("    Naped: " .. tostring(fs.getDrive(s.path) or "-"))
        print("Utworzono: " .. when(a.created))
        print("Zmieniono: " .. when(a.modified or a.modification))
    end
end
U.exit()
