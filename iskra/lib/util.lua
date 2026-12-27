--[[
  Iskra OS - drobne funkcje wspolne dla programow (tekst, pliki, nazwy)

  Bez grafiki i bez stanu - laduja ja aplikacje pikselowe i tekstowe:
      local util = dofile(fs.combine(iskra.root, "lib/util.lua"))

  Komunikaty sa po polsku w UTF-8; programy tekstowe przepuszczaja je
  przez ui.ascii (robia to tez okna dialogowe z lib/ui.lua).
]]

local util = {}

-- ---------------------------------------------------------------------
-- Tekst
-- ---------------------------------------------------------------------
function util.trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end

-- Komunikat bledu bez "plik:linia: " na poczatku.
function util.errmsg(err) return (tostring(err):gsub("^.-:%d+: ", "")) end

function util.quote(s) return '"' .. s .. '"' end

function util.clamp(v, lo, hi)
    if hi < lo then return lo end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- Polska odmiana liczebnika: util.plural(5, "plik", "pliki", "plików") -> "5 plików".
function util.plural(n, one, few, many)
    local word
    if n == 1 then
        word = one
    elseif n % 10 >= 2 and n % 10 <= 4 and (n % 100 < 10 or n % 100 >= 20) then
        word = few
    else
        word = many
    end
    return n .. " " .. word
end

-- ---------------------------------------------------------------------
-- Nazwy plikow
-- ---------------------------------------------------------------------
-- Blad nazwy pliku (bez ukosnikow i znakow specjalnych) albo nil.
function util.badName(name)
    if name == nil or name:match("^%s*$") then return "Nazwa nie może być pusta." end
    if name == "." or name == ".." or name:find("[/\\:%*%?\"<>|]") then
        return "Nazwa nie może zawierać znaków / \\ : * ? \" < > |"
    end
    if #name > 60 then return "Nazwa jest za długa." end
    return nil
end

-- "notatki.TXT" -> "notatki", "txt"; bez rozszerzenia -> nazwa, "".
function util.splitExt(name)
    local base, ext = name:match("^(.+)%.([%w_]+)$")
    if base then return base, ext:lower() end
    return name, ""
end

-- Proponowana nazwa kopii: "plik.lua" -> "plik_kopia.lua".
function util.copyName(name)
    local base, x = name:match("^(.-)(%.[^.]*)$")
    if not base or base == "" then base, x = name, "" end
    return base .. "_kopia" .. x
end

-- Sciezka wpisana przez uzytkownika: bezwzgledna ("/...") albo wzgledem dir.
function util.resolve(dir, path)
    if path:sub(1, 1) == "/" then return fs.combine(path, "") end
    return fs.combine(dir, path)
end

-- ---------------------------------------------------------------------
-- Pliki
-- ---------------------------------------------------------------------
-- Cala zawartosc pliku (binary - bajty bez zmian) albo nil i blad.
function util.read(path, binary)
    if not fs.exists(path) or fs.isDir(path) then return nil, "Nie ma pliku " .. path end
    local h, err = fs.open(path, binary and "rb" or "r")
    if not h then return nil, err end
    local data = h.readAll() or ""
    h.close()
    return data
end

-- Zapisuje plik (tworzy brakujacy katalog). true albo nil i blad.
function util.write(path, data, binary)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.isDir(dir) then
        local ok, err = pcall(fs.makeDir, dir)
        if not ok then return nil, util.errmsg(err) end
    end
    local h, err = fs.open(path, binary and "wb" or "w")
    if not h then return nil, err end
    h.write(data)
    h.close()
    return true
end

-- Tabela zapisana textutils.serialize (albo nil).
function util.readTable(path)
    local data = util.read(path)
    local t = data and textutils.unserialize(data)
    return type(t) == "table" and t or nil
end

function util.writeTable(path, t)
    return util.write(path, textutils.serialize(t))
end

return util
