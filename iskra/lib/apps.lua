--[[
  Iskra OS - rejestr aplikacji

  Kazda aplikacja to osobny folder, np. /iskra/apps/pliki/:
    app.lua   - opis aplikacji (tabela, patrz nizej)
    main.lua  - kod aplikacji
    icon.nft  - ikona 4x3 (format NFT: tekst + kolory; tlo "." albo " "
                oznacza przezroczystosc, czyli kolor tapety), albo
    icon.nfp  - ikona 4x3 narysowana w programie paint
    icon.ipx  - (opcjonalnie) ikona pikselowa 24x27 dla trybu graficznego;
                .nft/.nfp zostaje dla komputerow bez grafiki

  Pola app.lua:
    name      - nazwa w menu Start i na pasku tytulu
    label     - krotki podpis pod ikona na pulpicie (domyslnie name)
    main      - plik z kodem (domyslnie "main.lua"), ALBO
    command   - polecenie shella uruchamiane w oknie terminala
    w, h      - domyslny rozmiar okna (razem z paskiem tytulu)
    single    - true: tylko jedno okno tej aplikacji naraz
    desktop   - true: ikona na pulpicie (uzytkownik moze to zmienic)
    menu      - false: ukryj w menu Start
    color     - kolor znacznika w menu Start
    order     - kolejnosc w menu (mniejsze = wyzej)
    opens     - jakie pliki otwiera: lista rozszerzen, np. { "txt", "md" };
                "*" = dowolny plik, "" = plik bez rozszerzenia,
                "dir" = folder. Plik dostaje jako pierwszy argument.
    required  - true: aplikacja systemowa (instalator jej nie pomija)
    requires  - "graphics": tylko CraftOS-PC (tryb graficzny)
    lockTitle - true: shell nie zmienia tytulu okna
    baseTitle - true: tytul "Nazwa: program" (jak w Terminalu)
]]

local registry = {}

local HEXCHARS = "0123456789abcdef"

local function isHex(c) return c ~= "" and HEXCHARS:find(c, 1, true) ~= nil end

-- Rozszerzenie pliku (male litery) albo "" gdy go nie ma.
function registry.ext(name)
    local e = tostring(name):match("^.+%.([%w_]+)$")
    return e and e:lower() or ""
end

-- Ikona: trzy wiersze { tekst, kolory tekstu, kolory tla } po 4 znaki;
-- "." w kolorach oznacza kolor tapety.
local ICON_W, ICON_H = 4, 3

local function normalize(rows)
    local out = {}
    for r = 1, ICON_H do
        local row = rows[r] or { "", "", "" }
        local t = (row[1] .. string.rep(" ", ICON_W)):sub(1, ICON_W)
        local f = (row[2] .. string.rep("0", ICON_W)):sub(1, ICON_W)
        local b = (row[3] .. string.rep(".", ICON_W)):sub(1, ICON_W)
        out[r] = { t, f, b }
    end
    return out
end

function registry.parseNft(data)
    local rows, row = {}, { "", "", "" }
    local fg, bg = "0", "."
    local i = 1
    while i <= #data do
        local c = data:sub(i, i)
        if c == "\31" and i < #data then
            i = i + 1
            local v = data:sub(i, i)
            fg = isHex(v) and v or "."
        elseif c == "\30" and i < #data then
            i = i + 1
            local v = data:sub(i, i)
            bg = isHex(v) and v or "."
        elseif c == "\n" then
            rows[#rows + 1] = row
            row, fg, bg = { "", "", "" }, "0", "."
        elseif c ~= "\r" then
            row[1], row[2], row[3] = row[1] .. c, row[2] .. fg, row[3] .. bg
        end
        i = i + 1
    end
    if row[1] ~= "" then rows[#rows + 1] = row end
    return normalize(rows)
end

function registry.parseNfp(data)
    local rows = {}
    for line in (data .. "\n"):gmatch("(.-)\r?\n") do
        local bg = line:gsub("[^0-9a-f]", ".")
        rows[#rows + 1] = { string.rep(" ", #bg), string.rep("0", #bg), bg }
    end
    return normalize(rows)
end

local function readFile(path)
    local h = fs.open(path, "r")
    if not h then return nil end
    local data = h.readAll() or ""
    h.close()
    return data
end

-- Wczytuje ikone z folderu aplikacji (icon.nft albo icon.nfp).
function registry.loadIcon(dir)
    local nft = readFile(fs.combine(dir, "icon.nft"))
    if nft then return registry.parseNft(nft) end
    local nfp = readFile(fs.combine(dir, "icon.nfp"))
    if nfp then return registry.parseNfp(nfp) end
    return nil
end

--[[ Ikony pikselowe (.ipx, tryb graficzny): plik tekstowy
       -- komentarz
       ipx 24 27
       27 wierszy po 24 pary znakow: ".." przezroczysty, "::" cien
       (przyciemniona tapeta pod ikona), 00-0f kolory systemowe,
       ce-fd kolory palety ikon (/iskra/icons/paleta.txt).
     Wynik: { w, h, rows } - rows[y] to napis bajtow (indeksy kolorow,
     255 = przezroczysty, 254 = cien). Ikona jest zawsze 24x27 (mniejsza
     jest wysrodkowana). ]]
local IPX_W, IPX_H = 24, 27
registry.IPX_W, registry.IPX_H = IPX_W, IPX_H
registry.IPX_CLEAR, registry.IPX_SHADOW = 255, 254
local ICON_DIR = "/iskra/icons"

-- Paleta ikon: indeks (206-253) -> kolor 0xRRGGBB. Kompozytor trzyma te
-- kolory na tych samych miejscach prawdziwej palety, o ile okna ich nie zajmuja.
registry.ICON_FIRST, registry.ICON_LAST = 206, 253
registry.ICON_PALETTE = {}
do
    local h = fs.open(fs.combine(ICON_DIR, "paleta.txt"), "r")
    if h then
        for line in ((h.readAll() or "") .. "\n"):gmatch("(.-)\r?\n") do
            local i, c = line:match("^%s*(%x%x)%s+#?(%x%x%x%x%x%x)%s*$")
            i = i and tonumber(i, 16)
            if i and i >= registry.ICON_FIRST and i <= registry.ICON_LAST then
                registry.ICON_PALETTE[i] = tonumber(c, 16)
            end
        end
        h.close()
    end
end

function registry.parseIpx(data)
    local w, h
    local rows = {}
    local CLEAR, SHADOW = string.char(255), string.char(254)
    for line in (tostring(data) .. "\n"):gmatch("(.-)\r?\n") do
        if not w then
            local a, b = line:match("^%s*ipx%s+(%d+)%s+(%d+)%s*$")
            if a then w, h = tonumber(a), tonumber(b) end
        elseif not line:match("^%s*%-%-") and not line:match("^%s*#") and line:match("%S") and #rows < h then
            local px = {}
            for k = 1, w do
                local t = line:sub(k * 2 - 1, k * 2)
                local v
                if t == "::" then
                    v = 254
                else
                    v = tonumber(t, 16)
                    if not (v and (v < 16 or registry.ICON_PALETTE[v])) then v = 255 end
                end
                px[k] = string.char(v)
            end
            rows[#rows + 1] = table.concat(px)
        end
    end
    if not w or w < 1 or h < 1 or w > IPX_W or h > IPX_H or #rows == 0 then return nil end
    -- do pelnego rozmiaru ikony (wysrodkowanie w poziomie, do gory w pionie)
    local left = math.floor((IPX_W - w) / 2)
    local out = {}
    for y = 1, IPX_H do
        local r = rows[y] or ""
        out[y] = CLEAR:rep(left) .. r .. CLEAR:rep(IPX_W - left - #r)
    end
    return { w = IPX_W, h = IPX_H, rows = out }
end

function registry.loadPixelIcon(path)
    local data = readFile(path)
    return data and registry.parseIpx(data) or nil
end

-- Domyslna ikona aplikacji bez wlasnej grafiki.
local DEFAULT_ICON = normalize {
    { "\159\143\143\144", "7777", "...." },
    { " ?? ", "0000", "7777" },
    { "\130\131\131\129", "7777", "...." },
}

-- Ikony typow plikow (dla pulpitu).
local FILE_ICONS = {
    dir = normalize {
        { "\131\131\143\143", "....", "1144" },
        { "    ", "0000", "4444" },
        { "\140\140\140\140", "1111", "4444" },
    },
    lua = normalize {
        { "   \130", "000.", "bbbb" },
        { "lua ", "0000", "bbbb" },
        { "  >_", "0000", "bbbb" },
    },
    text = normalize {
        { "\140\140 \130", "888.", "0000" },
        { "\140\140\140 ", "8888", "0000" },
        { "\140\140\140 ", "8888", "0000" },
    },
    image = normalize {
        { " \7 \130", "343.", "3333" },
        { "    ", "0000", "3333" },
        { "\143\143\143\143", "5555", "dddd" },
    },
    cpp = normalize {
        { "   \130", "000.", "eeee" },
        { "c++ ", "0000", "eeee" },
        { "  >_", "0000", "eeee" },
    },
    c = normalize {
        { "   \130", "000.", "9999" },
        { " c  ", "0000", "9999" },
        { "  >_", "0000", "9999" },
    },
    program = normalize {
        { "   \130", "000.", "7777" },
        { " >_ ", "0000", "7777" },
        { "    ", "0000", "7777" },
    },
    other = normalize {
        { "   \130", "000.", "8888" },
        { "    ", "0000", "8888" },
        { "    ", "0000", "8888" },
    },
    -- kosz na pulpicie: pusty i pelny (biale kartki nad kublem)
    trash = normalize {
        { "\143\143\143\143", "8888", "...." },
        { "\149\149\149\149", "8888", "7777" },
        { "\149\149\149\149", "8888", "7777" },
    },
    trash_full = normalize {
        { "\159\143\143\144", "0000", "...." },
        { "\149\149\149\149", "8888", "7777" },
        { "\149\149\149\149", "8888", "7777" },
    },
}
local KIND = {
    lua = "lua", [""] = "program",
    txt = "text", md = "text", log = "text", cfg = "text", json = "text", conf = "text", csv = "text",
    nfp = "image", nft = "image", bimg = "image", iwp = "image", png = "image", ipx = "image",
    cpp = "cpp", cc = "cpp", h = "cpp", c = "c",
}

function registry.fileKind(name, isDir)
    if isDir then return "dir" end
    return KIND[registry.ext(name)] or "other"
end

function registry.fileIcon(name, isDir)
    return FILE_ICONS[registry.fileKind(name, isDir)]
end

-- Ikona tekstowa rodzaju ("dir", "lua", ..., "trash", "trash_full").
function registry.kindIcon(kind) return FILE_ICONS[kind] end

-- Ikony pikselowe rodzajow plikow: /iskra/icons/<rodzaj>.ipx (wczytane raz).
local filePixel = {}
function registry.kindPixelIcon(kind)
    if filePixel[kind] == nil then
        filePixel[kind] = registry.loadPixelIcon(fs.combine(ICON_DIR, kind .. ".ipx")) or false
    end
    return filePixel[kind] or nil
end

function registry.filePixelIcon(name, isDir)
    return registry.kindPixelIcon(registry.fileKind(name, isDir))
end

--[[ Wykonuje fn z limitem instrukcji (opisy aplikacji uzytkownikow czyta
     pulpit, ktory dziala jako root - petla bez konca nie moze go zawiesic). ]]
function registry.limited(fn, limit)
    local co = coroutine.create(fn)
    if debug and debug.sethook then
        debug.sethook(co, function() error("Przekroczono limit czasu wykonania", 2) end, "", limit or 200000)
    end
    local ok, res = coroutine.resume(co)
    if ok and coroutine.status(co) ~= "dead" then return false, "Kod nie moze czekac na zdarzenia" end
    return ok, res
end

-- Kopia kolorow (opis aplikacji nie dostaje prawdziwej tablicy colors).
local function colorsCopy()
    local c = {}
    for k, v in pairs(colors) do
        if type(v) == "number" then c[k] = v end
    end
    return c
end

-- Wczytuje opis jednej aplikacji z folderu. Zwraca tabele albo nil, blad.
function registry.loadApp(dir)
    local path = fs.combine(dir, "app.lua")
    local c = colorsCopy()
    local env = { colors = c, colours = c }
    local h = fs.open(path, "r")
    if not h then return nil, path .. ": brak pliku" end
    local code = h.readAll() or ""
    h.close()
    local fn, err = load(code, "@/" .. path, "t", env)
    if not fn then return nil, err end
    local ok, m = registry.limited(fn)
    if not ok then return nil, m end
    if type(m) ~= "table" or getmetatable(m) ~= nil then return nil, path .. ": opis aplikacji musi zwracac tabele" end
    -- tylko proste wartosci (napisy, liczby, wartosci logiczne, listy napisow)
    for k, v in pairs(m) do
        local t = type(v)
        if t == "function" or t == "thread" or t == "userdata" then m[k] = nil end
        if t == "table" then
            local clean = {}
            for i, e in ipairs(v) do if type(e) == "string" then clean[i] = e end end
            m[k] = clean
        end
    end
    m.id = fs.getName(dir)
    m.dir = "/" .. fs.combine(dir, "")
    m.name = tostring(m.name or m.id)
    if not m.command then
        m.main = "/" .. fs.combine(dir, m.main or "main.lua")
    end
    local own = registry.loadIcon(dir)
    m.icon = own or DEFAULT_ICON
    -- ikona pikselowa: wlasna, a bez zadnej ikony - domyslna pikselowa
    m.pixelIcon = registry.loadPixelIcon(fs.combine(dir, "icon.ipx"))
    if not m.pixelIcon and not own then m.pixelIcon = registry.loadPixelIcon(fs.combine(ICON_DIR, "app.ipx")) end
    m.order = tonumber(m.order) or 50
    if type(m.opens) == "string" then m.opens = { m.opens } end
    m.opens = type(m.opens) == "table" and m.opens or {}
    return m
end

--[[ Przeszukuje foldery z aplikacjami. Aplikacja z pozniejszego folderu
     nie zastepuje wczesniejszej o tym samym id. Zwraca liste i bledy. ]]
function registry.scan(dirs)
    local list, seen, errors = {}, {}, {}
    for _, base in ipairs(dirs) do
        if fs.isDir(base) then
            local names = fs.list(base)
            table.sort(names)
            for _, name in ipairs(names) do
                local dir = fs.combine(base, name)
                if not seen[name] and fs.isDir(dir) and fs.exists(fs.combine(dir, "app.lua")) then
                    local m, err = registry.loadApp(dir)
                    if m then
                        seen[name] = true
                        list[#list + 1] = m
                    else
                        errors[#errors + 1] = tostring(err)
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.name:lower() < b.name:lower()
    end)
    return list, errors
end

-- Czy aplikacja otwiera dany plik? Zwraca 2 dla jawnie wymienionego
-- rozszerzenia, 1 dla "*" i false, gdy nie.
function registry.accepts(app, name, isDir)
    local ext = isDir and "dir" or registry.ext(name)
    local any = false
    for _, e in ipairs(app.opens) do
        if e == ext then return 2 end
        if e == "*" and not isDir then any = true end
    end
    return any and 1 or false
end

-- Aplikacje, ktore moga otworzyc plik: najpierw te, ktore wymieniaja
-- rozszerzenie, potem uniwersalne ("*").
function registry.handlers(apps, name, isDir)
    local best, rest = {}, {}
    for _, app in ipairs(apps) do
        local a = registry.accepts(app, name, isDir)
        if a == 2 then best[#best + 1] = app elseif a == 1 then rest[#rest + 1] = app end
    end
    for _, app in ipairs(rest) do best[#best + 1] = app end
    return best
end

return registry
