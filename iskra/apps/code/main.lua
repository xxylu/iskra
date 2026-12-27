--[[
  Iskra OS - Code: edytor kodu (Kod w stylu VS Code + pomysly z Consult)
  Uzycie: code [plik | folder]

  Wersja graficzna: pasek menu, karty, pasek boczny z drzewem plikow,
  pasek szukania, podpowiedzi, okna dialogowe i strona ustawien w stylu
  systemu (czcionka z polskimi literami); sam kod - czcionka CC (stala
  szerokosc) narysowana w pikselach, z kolorowaniem skladni.
  Bez trybu graficznego - wersja tekstowa z tui.lua.

  * kolorowanie skladni Lua i C/C++ (.cpp, .c, .h: slowa kluczowe i typy,
    napisy, komentarze, liczby, #include, biblioteka standardowa, funkcje),
    numery linii, podswietlanie pary nawiasow i biezacej linii
  * schematy kolorow (Automatyczny, Jasny, Ciemny, Consult, DOS, Monokai,
    Papier) i wlasne kolory dla kazdego rodzaju tekstu - Widok > Ustawienia
  * podpowiedzi: uzupelnianie nazw z API i z pliku (Tab), opis funkcji
    przy otwartym nawiasie (np. fs.open(sciezka, tryb))
  * pasek menu (F10 albo klik; strzalki przechodza miedzy menu)
  * karty z wieloma plikami, pasek boczny z drzewem folderu (Ctrl+B)
  * zaznaczanie myszka i Shift+strzalki, wspolny schowek systemu,
    cofanie / ponawianie, tryb nadpisywania (Insert)
  * automatyczne wciecia, domykanie nawiasow i cudzyslowow
  * szukaj / zamien / idz do linii / szybkie otwieranie pliku (Ctrl+P)
  * znaki specjalne (F7) - tablica wszystkich 256 znakow CC
  * sprawdzanie skladni w trakcie pisania (blad na czerwono przy numerze)
  * F5 - zapisz i uruchom (C/C++ przez polecenie cpp), F4 - terminal w
    folderze pliku, F1 - skroty
  * zapis pliku systemowego pyta o haslo roota
  Ustawienia: ~/.iskra/code.cfg (mozna tez edytowac jako plik).
]]

local ENV = _ENV or getfenv(1)
local args = { ... }
local papp = assert(loadfile(fs.combine(iskra.root, "lib/papp.lua"), nil, ENV))()
if not papp.available() then return papp.fallback("tui.lua", ENV, table.unpack(args)) end
local pui = papp.pui
local A = papp.new()
local INDENT = 4
local VERSION = "2.0"
local hints = dofile(fs.combine(app and app.dir or fs.combine(iskra.root, "apps/code"), "hints.lua"))

-- ---------------------------------------------------------------------
-- Ustawienia (~/.iskra/code.cfg)
-- ---------------------------------------------------------------------
local home = gui.home()
local CFG_PATH = fs.combine(home, ".iskra/code.cfg")
local DEFAULTS = {
    scheme = "auto",          -- schemat kolorow (auto = wg motywu systemu)
    colors = {},              -- wlasne kolory: { kw = "red", ... }
    tabSize = 4,
    autocomplete = true,      -- lista podpowiedzi w trakcie pisania
    signatures = true,        -- opis funkcji na pasku stanu
    autoClose = true,         -- domykanie nawiasow i cudzyslowow
    lineHighlight = true,     -- podswietlenie biezacej linii
    blockCursor = false,      -- kursor jako odwrocony blok (jak w Consult)
    menuBar = true,           -- pasek menu u gory
    wrapCursor = true,        -- strzalka na koncu linii przechodzi do nastepnej
}
local cfg = {}

-- Rodzaje tekstu, ktorym mozna zmienic kolor (klucz, nazwa, przyklad)
local COLOR_KEYS = {
    { "bg", "Tło", "      " }, { "fg", "Tekst", "x = y" }, { "kw", "Słowa kluczowe", "local" },
    { "str", "Napisy", "\"tekst\"" }, { "com", "Komentarze", "-- uwaga" }, { "num", "Liczby", "42" },
    { "const", "Stałe", "true" }, { "builtin", "Wbudowane", "print" }, { "fn", "Funkcje", "rysuj(" },
    { "op", "Operatory", "= + ," }, { "sel", "Zaznaczenie", " zazn " }, { "line", "Bieżąca linia", "      " },
    { "gutterFg", "Numery linii", "12" }, { "status", "Pasek stanu", " Ln 1 " },
}
local COLOR_NAMES = {
    "white", "orange", "magenta", "lightBlue", "yellow", "lime", "pink", "gray",
    "lightGray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
local COLOR_PL = {
    white = "biały", orange = "pomarańczowy", magenta = "magenta", lightBlue = "jasnoniebieski",
    yellow = "żółty", lime = "limonkowy", pink = "różowy", gray = "szary", lightGray = "jasnoszary",
    cyan = "turkusowy", purple = "fioletowy", blue = "niebieski", brown = "brązowy", green = "zielony",
    red = "czerwony", black = "czarny",
}

local function loadCfg()
    cfg = {}
    for k, v in pairs(DEFAULTS) do cfg[k] = v end
    cfg.colors = {}
    local h = fs.open(CFG_PATH, "r")
    if not h then return true end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(data) ~= "table" then return false, "Uszkodzony plik ustawień - użyto domyślnych" end
    local bad = {}
    for k, v in pairs(data) do
        if DEFAULTS[k] ~= nil and type(v) == type(DEFAULTS[k]) then
            cfg[k] = v
        elseif k ~= "colors" then
            bad[#bad + 1] = tostring(k)
        end
    end
    cfg.colors = {}
    if type(data.colors) == "table" then
        for k, v in pairs(data.colors) do
            if type(v) == "string" and colors[v] then cfg.colors[k] = v else bad[#bad + 1] = "colors." .. tostring(k) end
        end
    end
    if cfg.tabSize ~= 2 and cfg.tabSize ~= 4 and cfg.tabSize ~= 8 then cfg.tabSize = 4 end
    if #bad > 0 then return false, "Złe wartości w ustawieniach: " .. table.concat(bad, ", ") end
    return true
end

local function saveCfg()
    pcall(function()
        local dir = fs.getDir(CFG_PATH)
        if not fs.isDir(dir) then fs.makeDir(dir) end
        local h = fs.open(CFG_PATH, "w")
        h.write("-- Ustawienia edytora Code (Iskra OS). Kolory: nazwy z API colors, np. \"red\".\n"
            .. "-- scheme: auto, jasny, ciemny, consult, dos, monokai, papier\n"
            .. textutils.serialize(cfg) .. "\n")
        h.close()
    end)
end

-- ---------------------------------------------------------------------
-- Kolory: schematy + wlasne zmiany
-- ---------------------------------------------------------------------
local SCHEMES = {
    jasny = {
        bg = colors.white, fg = colors.black, line = colors.white,
        gutterFg = colors.lightGray, gutterCur = colors.gray,
        kw = colors.purple, str = colors.red, com = colors.green, num = colors.blue,
        const = colors.orange, builtin = colors.cyan, fn = colors.brown, op = colors.gray,
        sel = colors.lightBlue, selFg = colors.black, find = colors.yellow, bracket = colors.lightGray,
        side = colors.lightGray, sideFg = colors.black, sideDir = colors.black, sideSel = colors.white,
        tab = colors.lightGray, tabFg = colors.gray, tabActive = colors.white, tabActiveFg = colors.black,
        bar = colors.lightGray, barFg = colors.black, field = colors.white, fieldFg = colors.black,
        status = colors.blue, statusFg = colors.white,
    },
    ciemny = {
        bg = colors.black, fg = colors.white, line = colors.gray,
        gutterFg = colors.gray, gutterCur = colors.lightGray,
        kw = colors.magenta, str = colors.orange, com = colors.green, num = colors.yellow,
        const = colors.lightBlue, builtin = colors.lightBlue, fn = colors.cyan, op = colors.lightGray,
        sel = colors.blue, selFg = colors.white, find = colors.brown, bracket = colors.gray,
        side = colors.gray, sideFg = colors.white, sideDir = colors.yellow, sideSel = colors.lightGray,
        tab = colors.gray, tabFg = colors.lightGray, tabActive = colors.black, tabActiveFg = colors.white,
        bar = colors.gray, barFg = colors.white, field = colors.black, fieldFg = colors.white,
        status = colors.blue, statusFg = colors.white,
    },
    -- kolory edytora Consult (cosu)
    consult = {
        bg = colors.black, fg = colors.white, line = colors.gray,
        gutterFg = colors.gray, gutterCur = colors.lightGray,
        kw = colors.red, str = colors.green, com = colors.gray, num = colors.magenta,
        const = colors.magenta, builtin = colors.yellow, fn = colors.orange, op = colors.cyan,
        sel = colors.blue, selFg = colors.white, find = colors.brown, bracket = colors.gray,
        side = colors.gray, sideFg = colors.white, sideDir = colors.yellow, sideSel = colors.lightGray,
        tab = colors.gray, tabFg = colors.lightGray, tabActive = colors.black, tabActiveFg = colors.white,
        bar = colors.lightGray, barFg = colors.black, field = colors.white, fieldFg = colors.black,
        status = colors.blue, statusFg = colors.white,
    },
    -- niebieski ekran jak w edytorach z DOS-a
    dos = {
        bg = colors.blue, fg = colors.white, line = colors.blue,
        gutterFg = colors.lightBlue, gutterCur = colors.white,
        kw = colors.yellow, str = colors.cyan, com = colors.lightGray, num = colors.pink,
        const = colors.pink, builtin = colors.lime, fn = colors.white, op = colors.lightBlue,
        sel = colors.lightGray, selFg = colors.black, find = colors.brown, bracket = colors.cyan,
        side = colors.cyan, sideFg = colors.black, sideDir = colors.blue, sideSel = colors.white,
        tab = colors.lightGray, tabFg = colors.black, tabActive = colors.blue, tabActiveFg = colors.yellow,
        bar = colors.lightGray, barFg = colors.black, field = colors.white, fieldFg = colors.black,
        status = colors.cyan, statusFg = colors.black,
    },
    monokai = {
        bg = colors.black, fg = colors.white, line = colors.gray,
        gutterFg = colors.gray, gutterCur = colors.white,
        kw = colors.pink, str = colors.yellow, com = colors.gray, num = colors.purple,
        const = colors.purple, builtin = colors.cyan, fn = colors.lime, op = colors.pink,
        sel = colors.brown, selFg = colors.white, find = colors.orange, bracket = colors.gray,
        side = colors.gray, sideFg = colors.white, sideDir = colors.lime, sideSel = colors.lightGray,
        tab = colors.gray, tabFg = colors.lightGray, tabActive = colors.black, tabActiveFg = colors.white,
        bar = colors.gray, barFg = colors.white, field = colors.black, fieldFg = colors.white,
        status = colors.purple, statusFg = colors.white,
    },
    papier = {
        bg = colors.white, fg = colors.gray, line = colors.white,
        gutterFg = colors.lightGray, gutterCur = colors.black,
        kw = colors.black, str = colors.brown, com = colors.lightGray, num = colors.brown,
        const = colors.black, builtin = colors.black, fn = colors.gray, op = colors.lightGray,
        sel = colors.yellow, selFg = colors.black, find = colors.orange, bracket = colors.lightGray,
        side = colors.white, sideFg = colors.gray, sideDir = colors.black, sideSel = colors.lightGray,
        tab = colors.white, tabFg = colors.lightGray, tabActive = colors.lightGray, tabActiveFg = colors.black,
        bar = colors.lightGray, barFg = colors.black, field = colors.white, fieldFg = colors.black,
        status = colors.lightGray, statusFg = colors.black,
    },
}
local SCHEME_ORDER = { "auto", "jasny", "ciemny", "consult", "dos", "monokai", "papier" }
local SCHEME_LABEL = {
    auto = "Automatyczny", jasny = "Jasny", ciemny = "Ciemny", consult = "Consult",
    dos = "DOS (niebieski)", monokai = "Monokai", papier = "Papier",
}

local S
local function loadScheme()
    local name = cfg.scheme
    if name == "auto" or not SCHEMES[name] then name = gui.theme() == "dark" and "ciemny" or "jasny" end
    S = {}
    for k, v in pairs(SCHEMES[name]) do S[k] = v end
    for k, v in pairs(cfg.colors or {}) do
        if colors[v] then S[k] = colors[v] end
    end
    if not cfg.lineHighlight then S.line = S.bg end
    S.err = colors.red
    INDENT = cfg.tabSize or 4
end
local cfgOk, cfgErr = loadCfg()
loadScheme()

-- Wspolny schowek systemu (gui.clipboard) - kopiowanie miedzy oknami;
-- bez niego wlasny schowek edytora.
local localClip = ""
local function setClip(text)
    localClip = text
    if gui.setClipboard then pcall(gui.setClipboard, text) end
end
local function getClip()
    if gui.clipboard then
        local ok, t = pcall(gui.clipboard)
        if ok and type(t) == "string" then return t end
    end
    return localClip
end

local HEX = {}
for i = 0, 15 do HEX[2 ^ i] = ("0123456789abcdef"):sub(i + 1, i + 1) end
local function hx(c) return HEX[c] or "0" end

-- ---------------------------------------------------------------------
-- Kolorowanie skladni Lua (stan na poczatku linii: false albo "c:N"/"s:N"
-- dla wielowierszowych komentarzy i napisow [=[ ]=])
-- ---------------------------------------------------------------------
local function set(list)
    local t = {}
    for w in list:gmatch("%S+") do t[w] = true end
    return t
end
local KW = set "and break do else elseif end for function goto if in local not or repeat return then until while"
local CONST = set "true false nil self"
local BUILTIN = set [[print write read printError sleep error assert type tostring tonumber pairs ipairs
    pcall xpcall select next require load loadfile dofile setmetatable getmetatable rawget rawset rawequal
    unpack table string math os fs term colors colours keys shell multishell peripheral textutils
    coroutine parallel window paintutils http rednet redstone settings io bit32 _G _ENV
    gui ui kernel iskra app]]

local function tokenize(line, state)
    local spans, n, i = {}, #line, 1
    local function add(s, e, k) spans[#spans + 1] = { s, e, k } end
    if state then
        local kind, level = state:sub(1, 1), tonumber(state:sub(3))
        local s, e = line:find("]" .. ("="):rep(level) .. "]", 1, true)
        local key = kind == "c" and "com" or "str"
        if not s then
            add(1, n, key)
            return spans, state
        end
        add(1, e, key)
        i = e + 1
    end
    while i <= n do
        local c = line:sub(i, i)
        if c == "-" and line:sub(i + 1, i + 1) == "-" then
            local eq = line:match("^%[(=*)%[", i + 2)
            if eq then
                local s, e = line:find("]" .. eq .. "]", i + 4 + #eq, true)
                if not s then
                    add(i, n, "com")
                    return spans, "c:" .. #eq
                end
                add(i, e, "com")
                i = e + 1
            else
                add(i, n, "com")
                return spans, false
            end
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = line:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c then break
                else j = j + 1 end
            end
            add(i, math.min(j, n), "str")
            i = j + 1
        elseif c == "[" and line:match("^%[=*%[", i) then
            local eq = line:match("^%[(=*)%[", i)
            local s, e = line:find("]" .. eq .. "]", i + 2 + #eq, true)
            if not s then
                add(i, n, "str")
                return spans, "s:" .. #eq
            end
            add(i, e, "str")
            i = e + 1
        elseif c:match("%d") or (c == "." and line:sub(i + 1, i + 1):match("%d")) then
            local e = line:match("^0[xX]%x*()", i) or line:match("^%d*%.?%d*[eE][%+%-]?%d+()", i)
                or line:match("^%d*%.?%d*()", i)
            add(i, e - 1, "num")
            i = e
        elseif c:match("[%a_]") then
            local word, e = line:match("^([%w_]+)()", i)
            local prev = line:sub(i - 1, i - 1)
            local key
            if KW[word] then key = "kw"
            elseif CONST[word] then key = "const"
            elseif BUILTIN[word] and prev ~= "." and prev ~= ":" then key = "builtin"
            elseif line:match("^%s*[%(\"'{]", e) then key = "fn" end
            if key then add(i, e - 1, key) end
            i = e
        elseif c:match("[%+%-%*/%%%^#=~<>%.:;,%(%)%[%]{}]") then
            add(i, i, "op")
            i = i + 1
        else
            i = i + 1
        end
    end
    return spans, false
end

-- ---------------------------------------------------------------------
-- Kolorowanie skladni C/C++ (stan na poczatku linii: false albo "C" -
-- wewnatrz komentarza /* ... */). Kolory jak dla Lua: slowa kluczowe i
-- typy - kw, true/false/NULL/stale - const, biblioteka standardowa -
-- builtin, wywolania funkcji - fn, dyrektywy # - kw, <naglowek> - str.
-- ---------------------------------------------------------------------
local CPP_KW = set [[if else for while do switch case default break continue return goto sizeof new delete
    using namespace typedef struct class public private protected template typename const static extern
    inline virtual operator this try catch throw enum union volatile register auto constexpr static_cast
    const_cast dynamic_cast reinterpret_cast friend explicit mutable noexcept
    int long short char bool float double void signed unsigned string size_t int64_t int32_t uint64_t
    uint32_t wchar_t]]
local CPP_CONST = set [[true false nullptr NULL EOF INT_MAX INT_MIN LLONG_MAX LLONG_MIN LONG_MAX LONG_MIN
    UINT_MAX ULLONG_MAX SHRT_MAX CHAR_MAX RAND_MAX M_PI M_E INFINITY npos stdin stdout stderr
    EXIT_SUCCESS EXIT_FAILURE CLOCKS_PER_SEC]]
local CPP_LIB = set [[std cout cin cerr clog endl ends flush getline printf scanf puts putchar getchar
    fgets fprintf sprintf max min swap sort reverse fill abs labs llabs fabs sqrt cbrt pow exp log log10 log2
    sin cos tan asin acos atan atan2 sinh cosh tanh floor ceil round trunc fmod hypot to_string stoi stol
    stoll stod stof atoi atol atof strlen strcmp strcpy strcat strncpy memset memcpy rand srand time clock
    exit system isdigit isalpha isalnum isspace isupper islower ispunct isxdigit toupper tolower setw
    setprecision setfill fixed scientific boolalpha left right ios ios_base numeric_limits greater less
    vector map set pair stack queue deque priority_queue unordered_map unordered_set make_pair gcd __gcd
    begin end size length substr find push_back pop_back]]

local function tokenizeCpp(line, state)
    local spans, n, i = {}, #line, 1
    local function add(s, e, k) spans[#spans + 1] = { s, e, k } end
    if state == "C" then
        local e = line:find("*/", 1, true)
        if not e then
            add(1, n, "com")
            return spans, "C"
        end
        add(1, e + 1, "com")
        i = e + 2
    end
    -- dyrektywa preprocesora: #include <naglowek>, #define ...
    local hs = i == 1 and line:match("^%s*()#")
    if hs then
        local de = line:match("^#%s*[%a_]*()", hs)
        add(hs, de - 1, "kw")
        i = de
        local a, b = line:match("^%s*()<[^>]*>()", i)
        if a then
            add(a, b - 1, "str")
            i = b
        end
    end
    while i <= n do
        local c = line:sub(i, i)
        local c2 = line:sub(i + 1, i + 1)
        if c == "/" and c2 == "/" then
            add(i, n, "com")
            return spans, false
        elseif c == "/" and c2 == "*" then
            local e = line:find("*/", i + 2, true)
            if not e then
                add(i, n, "com")
                return spans, "C"
            end
            add(i, e + 1, "com")
            i = e + 2
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = line:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c then break
                else j = j + 1 end
            end
            add(i, math.min(j, n), "str")
            i = j + 1
        elseif c:match("%d") or (c == "." and c2:match("%d")) then
            local e = line:match("^0[xX][%x']*()", i) or line:match("^0[bB][01']*()", i)
                or line:match("^[%d']*%.?%d*[eE][%+%-]?%d+()", i) or line:match("^[%d']*%.?[%d']*()", i)
            e = line:match("^[uUlLfF]*()", e)
            add(i, e - 1, "num")
            i = e
        elseif c:match("[%a_]") then
            local word, e = line:match("^([%w_]+)()", i)
            local prev = line:sub(i - 1, i - 1)
            local member = prev == "." or line:sub(i - 2, i - 1) == "->"
            local key
            if CPP_KW[word] then key = "kw"
            elseif CPP_CONST[word] then key = "const"
            elseif line:match("^%s*%(", e) then key = (CPP_LIB[word] and not member) and "builtin" or "fn"
            elseif CPP_LIB[word] and not member then key = "builtin" end
            if key then add(i, e - 1, key) end
            i = e
        elseif c:match("[%+%-%*/%%%^&|!~=<>%?:;,%.%(%)%[%]{}]") then
            add(i, i, "op")
            i = i + 1
        else
            i = i + 1
        end
    end
    return spans, false
end

local function tokenizeFor(lang, line, state)
    if lang == "cpp" then return tokenizeCpp(line, state) end
    return tokenize(line, state)
end
local function hasSyntax(lang) return lang == "lua" or lang == "cpp" end
local CPP_EXT = { cpp = true, cc = true, cxx = true, c = true, h = true, hpp = true }

-- ---------------------------------------------------------------------
-- Dokumenty
-- ---------------------------------------------------------------------
local docs, current = {}, nil
local workspace = fs.combine(home, "")
local showSide = true
local tree = { expanded = {}, scroll = 0, items = {}, dirty = true }
local bar = nil            -- pasek wprowadzania (szukaj, zamien, idz do...)
local message, messageErr = nil, false
local mods = { ctrl = false, shift = false, alt = false }
local L = {}               -- uklad ekranu (liczony w layout)
local lastClick = { x = 0, y = 0, t = 0 }
local checkTimer, pasteTimer, lastPaste = nil, nil, -1
local dragging = false

local function say(text, err)
    message, messageErr = text, err and true or false
end

local function langOf(path)
    if not path then return "lua" end
    local ext = path:match("^.+%.([%w_]+)$")
    if not ext or ext:lower() == "lua" then return "lua" end
    if CPP_EXT[ext:lower()] then return "cpp" end
    return "text"
end

local function newDoc(path, lines)
    return {
        path = path, name = path and fs.getName(path) or "bez nazwy", lines = lines or { "" },
        cx = 1, cy = 1, sx = 0, sy = 0, anchor = nil, wantX = nil, modified = false,
        undo = {}, redo = {}, states = {}, validTo = 0, lang = langOf(path),
    }
end

local function doc() return current and docs[current] or nil end

local function splitLines(data)
    local lines = {}
    for line in (data .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    if #lines == 0 then lines[1] = "" end
    return lines
end

local function readFile(path)
    local h, err = fs.open(path, "r")
    if not h then return nil, err end
    local data = h.readAll() or ""
    h.close()
    return data
end

local lastTitle = nil
local function updateTitle()
    local d = doc()
    local t = d and ("Code - " .. pui.ascii(d.name) .. (d.modified and " *" or "")) or "Code"
    if t ~= lastTitle then
        gui.setTitle(t)
        lastTitle = t
    end
end

local function invalidate(d, y)
    if d.validTo > y then d.validTo = y end
end

local function stateAt(d, i)
    if not hasSyntax(d.lang) then return false end
    if d.validTo < 1 then
        d.states[1] = false
        d.validTo = 1
    end
    while d.validTo < i do
        local k = d.validTo
        local _, e = tokenizeFor(d.lang, d.lines[k] or "", d.states[k])
        d.states[k + 1] = e
        d.validTo = k + 1
    end
    return d.states[i]
end

-- Otwiera plik w nowej karcie (albo przelacza na juz otwarta).
local function openFile(path)
    path = fs.combine(path, "")
    for i, d in ipairs(docs) do
        if d.path == path then
            current = i
            return d
        end
    end
    if fs.isDir(path) then
        workspace = path
        tree.dirty, tree.scroll = true, 0
        showSide = true
        say("Folder: /" .. path)
        return nil
    end
    local lines = { "" }
    local tabs = false
    if fs.exists(path) then
        local data, err = readFile(path)
        if not data then
            say("Nie można otworzyć: " .. tostring(err), true)
            return nil
        end
        if data:find("\t") then
            tabs = true
            data = data:gsub("\t", string.rep(" ", INDENT))
        end
        lines = splitLines(data)
    end
    local d = newDoc(path, lines)
    d.rom = fs.getDrive(path) == "rom"
    docs[#docs + 1] = d
    current = #docs
    if not fs.exists(path) then say("Nowy plik: /" .. path)
    elseif tabs then say("Tabulatory zamieniono na spacje")
    elseif d.rom then say("Plik tylko do odczytu (ROM)")
    else say(nil) end
    return d
end

-- ---------------------------------------------------------------------
-- Zaznaczenie, cofanie, edycja
-- ---------------------------------------------------------------------
local function selRange(d)
    local a = d.anchor
    if not a or (a[1] == d.cx and a[2] == d.cy) then return nil end
    local x1, y1, x2, y2 = a[1], a[2], d.cx, d.cy
    if y2 < y1 or (y2 == y1 and x2 < x1) then x1, y1, x2, y2 = x2, y2, x1, y1 end
    return y1, x1, y2, x2
end

local function selectedText(d)
    local y1, x1, y2, x2 = selRange(d)
    if not y1 then return nil end
    if y1 == y2 then return d.lines[y1]:sub(x1, x2 - 1) end
    local out = { d.lines[y1]:sub(x1) }
    for y = y1 + 1, y2 - 1 do out[#out + 1] = d.lines[y] end
    out[#out + 1] = d.lines[y2]:sub(1, x2 - 1)
    return table.concat(out, "\n")
end

local function copyLines(lines)
    local c = {}
    for i = 1, #lines do c[i] = lines[i] end
    return c
end

-- Zapamietuje stan do cofania. Kolejne podobne zmiany (np. pisanie)
-- lacza sie w jeden krok.
local function checkpoint(d, kind)
    local now = os.clock()
    local le = d.lastEdit
    if not (le and kind ~= "other" and le.kind == kind and now - le.time < 1.5
        and le.cx == d.cx and le.cy == d.cy) then
        d.undo[#d.undo + 1] = { lines = copyLines(d.lines), cx = d.cx, cy = d.cy }
        if #d.undo > 200 then table.remove(d.undo, 1) end
    end
    d.redo = {}
    d.lastEdit = { kind = kind, time = now }
end

local function scheduleCheck()
    checkTimer = os.startTimer(0.6)
end

local function finishEdit(d, fromLine)
    d.modified = true
    d.wantX = nil
    if d.lastEdit then d.lastEdit.cx, d.lastEdit.cy = d.cx, d.cy end
    invalidate(d, fromLine or 1)
    scheduleCheck()
end

local function readonly(d)
    if d.rom or d.help then
        say("Plik tylko do odczytu", true)
        return true
    end
    return false
end

local function deleteSelection(d)
    local y1, x1, y2, x2 = selRange(d)
    d.anchor = nil
    if not y1 then return false end
    local a, b = d.lines[y1]:sub(1, x1 - 1), d.lines[y2]:sub(x2)
    for _ = y1 + 1, y2 do table.remove(d.lines, y1 + 1) end
    d.lines[y1] = a .. b
    d.cx, d.cy = x1, y1
    return true
end

local function insertText(d, text)
    deleteSelection(d)
    local line = d.lines[d.cy]
    local before, after = line:sub(1, d.cx - 1), line:sub(d.cx)
    local parts = splitLines(text)
    if #parts == 1 then
        d.lines[d.cy] = before .. text .. after
        d.cx = d.cx + #text
        return
    end
    d.lines[d.cy] = before .. parts[1]
    for k = 2, #parts do table.insert(d.lines, d.cy + k - 1, parts[k]) end
    local last = d.cy + #parts - 1
    d.lines[last] = d.lines[last] .. after
    d.cy, d.cx = last, #parts[#parts] + 1
end

local function edit(d, kind, fn)
    if readonly(d) then return end
    local from = math.min(d.cy, d.anchor and d.anchor[2] or d.cy)
    checkpoint(d, kind)
    fn()
    finishEdit(d, math.max(1, from - 1))
end

local function restore(d, from, to)
    if #from == 0 then return false end
    to[#to + 1] = { lines = copyLines(d.lines), cx = d.cx, cy = d.cy }
    local s = table.remove(from)
    d.lines, d.cx, d.cy = s.lines, s.cx, s.cy
    d.anchor, d.lastEdit = nil, nil
    d.modified = true
    invalidate(d, 1)
    scheduleCheck()
    return true
end

local function indentOf(line) return #line:match("^ *") end

-- Linia otwiera blok (nastepna linia dostaje wciecie)?
local function opensBlock(line, lang)
    if lang == "cpp" then
        -- C/C++: { albo ( na koncu (bez komentarza //)
        local t = line:gsub("//.*$", ""):gsub("%s+$", "")
        return t:match("[%({]$") ~= nil
    end
    local t = line:gsub("%-%-.*$", ""):gsub("%s+$", "")
    if t:match("[%({]$") then return true end
    if t:match("%f[%w_]then$") or t:match("%f[%w_]do$") or t:match("%f[%w_]else$")
        or t:match("^%s*repeat$") then return true end
    if t:match("%f[%w_]function%s*[%w_.:]*%s*%(.-%)$") then return true end
    return false
end

local function prevNonEmpty(d, y)
    for k = y - 1, 1, -1 do
        if d.lines[k]:match("%S") then return d.lines[k] end
    end
end

-- Po wpisaniu "end", "else", "until", "}" ... - cofniecie wciecia.
local function autoDedent(d)
    local line = d.lines[d.cy]
    local word = line:match("^%s*(%S+)$")
    if not (word == "end" or word == "else" or word == "elseif" or word == "until" or word == "}" or word == ")") then
        return
    end
    -- w C/C++ "else" stoi zwykle pod "}" - cofamy tylko klamre i nawias
    if d.lang == "cpp" and word ~= "}" and word ~= ")" then return end
    local prev = prevNonEmpty(d, d.cy)
    if not prev then return end
    local target = opensBlock(prev, d.lang) and indentOf(prev) or math.max(0, indentOf(prev) - INDENT)
    local cur = indentOf(line)
    if cur > target then
        d.lines[d.cy] = string.rep(" ", target) .. line:sub(cur + 1)
        d.cx = d.cx - (cur - target)
    end
end

local PAIRS = { ["("] = ")", ["["] = "]", ["{"] = "}", ['"'] = '"', ["'"] = "'" }
local CLOSERS = { [")"] = true, ["]"] = true, ["}"] = true, ['"'] = true, ["'"] = true }

local overwrite = false   -- tryb nadpisywania (klawisz Insert)

local function typeChar(d, c)
    local line = d.lines[d.cy]
    local nextc = line:sub(d.cx, d.cx)
    -- przeskok nad domykajacym znakiem
    if cfg.autoClose and not d.anchor and CLOSERS[c] and nextc == c then
        d.cx = d.cx + 1
        return
    end
    edit(d, "type", function()
        local sel = selectedText(d)
        if overwrite and not sel and nextc ~= "" then
            d.lines[d.cy] = line:sub(1, d.cx - 1) .. c .. line:sub(d.cx + 1)
            d.cx = d.cx + 1
            return
        end
        if not cfg.autoClose then
            insertText(d, c)
            if c:match("[%a}%)]") then autoDedent(d) end
            return
        end
        if PAIRS[c] and sel and not sel:find("\n") then
            insertText(d, c .. sel .. PAIRS[c])
            return
        end
        local prevc = line:sub(d.cx - 1, d.cx - 1)
        local quote = (c == '"' or c == "'")
        if PAIRS[c] and not sel and (nextc == "" or nextc:match("[%s%)%]},]"))
            and not (quote and prevc:match("[%w_]")) then
            insertText(d, c .. PAIRS[c])
            d.cx = d.cx - 1
        else
            insertText(d, c)
        end
        if c:match("[%a}%)]") then autoDedent(d) end
    end)
end

local function newline(d)
    edit(d, "other", function()
        deleteSelection(d)
        local line = d.lines[d.cy]
        local before, after = line:sub(1, d.cx - 1), line:sub(d.cx)
        local ind = indentOf(before)
        local extra = (hasSyntax(d.lang) and opensBlock(before, d.lang)) and INDENT or 0
        local pad = string.rep(" ", ind + extra)
        after = after:gsub("^%s+", "")
        local closing = after:match("^[%)%]}]")
        if extra > 0 and closing and before:match("[%(%[{]%s*$") then
            -- "{|}" -> klamra na osobnej linii pod spodem
            d.lines[d.cy] = before:gsub("%s+$", "")
            table.insert(d.lines, d.cy + 1, pad)
            table.insert(d.lines, d.cy + 2, string.rep(" ", ind) .. after)
            d.cy, d.cx = d.cy + 1, #pad + 1
        else
            d.lines[d.cy] = before:gsub("%s+$", function(sp) return before:match("^%s*$") and sp or "" end)
            table.insert(d.lines, d.cy + 1, pad .. after)
            d.cy, d.cx = d.cy + 1, #pad + 1
        end
    end)
end

local function backspace(d)
    if not d.anchor and d.cx == 1 and d.cy == 1 then return end
    edit(d, "back", function()
        if deleteSelection(d) then return end
        local line = d.lines[d.cy]
        if d.cx > 1 then
            local before = line:sub(1, d.cx - 1)
            local n = 1
            if before:match("^ +$") then n = (#before - 1) % INDENT + 1 end -- do poprzedniego wciecia
            local pc, nc = line:sub(d.cx - 1, d.cx - 1), line:sub(d.cx, d.cx)
            local after = line:sub(d.cx)
            if PAIRS[pc] and PAIRS[pc] == nc and n == 1 then after = after:sub(2) end
            d.lines[d.cy] = line:sub(1, d.cx - 1 - n) .. after
            d.cx = d.cx - n
        else
            local prev = d.lines[d.cy - 1]
            d.lines[d.cy - 1] = prev .. line
            table.remove(d.lines, d.cy)
            d.cy, d.cx = d.cy - 1, #prev + 1
        end
    end)
end

local function delete(d)
    local line = d.lines[d.cy]
    if not d.anchor and d.cx > #line and d.cy == #d.lines then return end
    edit(d, "del", function()
        if deleteSelection(d) then return end
        if d.cx <= #line then
            d.lines[d.cy] = line:sub(1, d.cx - 1) .. line:sub(d.cx + 1)
        else
            d.lines[d.cy] = line .. d.lines[d.cy + 1]
            table.remove(d.lines, d.cy + 1)
        end
    end)
end

-- Linie objete zaznaczeniem (albo biezaca linia).
local function selectedLines(d)
    local y1, _, y2, x2 = selRange(d)
    if not y1 then return d.cy, d.cy end
    if x2 == 1 and y2 > y1 then y2 = y2 - 1 end
    return y1, y2
end

local function indentLines(d, dir)
    edit(d, "other", function()
        local y1, y2 = selectedLines(d)
        local shift = {}
        for y = y1, y2 do
            local line = d.lines[y]
            if dir > 0 then
                if line ~= "" then
                    d.lines[y] = string.rep(" ", INDENT) .. line
                    shift[y] = INDENT
                end
            else
                local n = math.min(INDENT, indentOf(line))
                d.lines[y] = line:sub(n + 1)
                shift[y] = -n
            end
        end
        if d.anchor and shift[d.anchor[2]] then
            d.anchor[1] = math.max(1, d.anchor[1] + shift[d.anchor[2]])
        end
        if shift[d.cy] then d.cx = math.max(1, d.cx + shift[d.cy]) end
        d.cx = math.min(d.cx, #d.lines[d.cy] + 1)
    end)
end

local function toggleComment(d)
    edit(d, "other", function()
        local y1, y2 = selectedLines(d)
        local all = true
        local minInd = math.huge
        for y = y1, y2 do
            local l = d.lines[y]
            if l:match("%S") then
                if not l:match("^%s*%-%-") then all = false end
                minInd = math.min(minInd, indentOf(l))
            end
        end
        if minInd == math.huge then minInd = 0 end
        for y = y1, y2 do
            local l = d.lines[y]
            if all then
                d.lines[y] = l:gsub("^(%s*)%-%- ?", "%1", 1)
            elseif l:match("%S") then
                d.lines[y] = l:sub(1, minInd) .. "-- " .. l:sub(minInd + 1)
            end
        end
        d.cx = math.min(d.cx, #d.lines[d.cy] + 1)
        d.anchor = nil
    end)
end

local function moveLine(d, dir)
    local y1, y2 = selectedLines(d)
    if (dir < 0 and y1 == 1) or (dir > 0 and y2 == #d.lines) then return end
    edit(d, "other", function()
        if dir < 0 then
            local l = table.remove(d.lines, y1 - 1)
            table.insert(d.lines, y2, l)
        else
            local l = table.remove(d.lines, y2 + 1)
            table.insert(d.lines, y1, l)
        end
        d.cy = d.cy + dir
        if d.anchor then d.anchor[2] = d.anchor[2] + dir end
    end)
end

-- ---------------------------------------------------------------------
-- Ruch kursora
-- ---------------------------------------------------------------------
local function isWord(c) return c ~= "" and c:match("[%w_]") ~= nil end

local function wordLeft(d)
    local line = d.lines[d.cy]
    local x = d.cx - 1
    if x < 1 then
        if d.cy > 1 then d.cy = d.cy - 1; d.cx = #d.lines[d.cy] + 1 end
        return
    end
    while x > 1 and not isWord(line:sub(x, x)) do x = x - 1 end
    while x > 1 and isWord(line:sub(x - 1, x - 1)) do x = x - 1 end
    d.cx = x
end

local function wordRight(d)
    local line = d.lines[d.cy]
    local x = d.cx
    if x > #line then
        if d.cy < #d.lines then d.cy = d.cy + 1; d.cx = 1 end
        return
    end
    while x <= #line and not isWord(line:sub(x, x)) do x = x + 1 end
    while x <= #line and isWord(line:sub(x, x)) do x = x + 1 end
    d.cx = x
end

local function clampCursor(d)
    d.cy = math.max(1, math.min(#d.lines, d.cy))
    d.cx = math.max(1, math.min(#d.lines[d.cy] + 1, d.cx))
end

local function ensureVisible(d)
    if not L.rows then return end
    if d.cy - 1 < d.sy then d.sy = d.cy - 1 end
    if d.cy > d.sy + L.rows then d.sy = d.cy - L.rows end
    if d.cx - 1 < d.sx then d.sx = math.max(0, d.cx - 1 - 4) end
    if d.cx - 1 >= d.sx + L.textW then d.sx = d.cx - L.textW + 4 end
    d.sy = math.max(0, math.min(d.sy, math.max(0, #d.lines - 1)))
end

local function move(d, key)
    local shift = mods.shift
    if shift and not d.anchor then d.anchor = { d.cx, d.cy } end
    if not shift and d.anchor then
        local y1, x1, y2, x2 = selRange(d)
        d.anchor = nil
        if y1 and (key == keys.left or key == keys.right) and not mods.ctrl then
            if key == keys.left then d.cx, d.cy = x1, y1 else d.cx, d.cy = x2, y2 end
            return
        end
    end
    local keepX = false
    if key == keys.left then
        if mods.ctrl then wordLeft(d)
        elseif d.cx > 1 then d.cx = d.cx - 1
        elseif d.cy > 1 and cfg.wrapCursor then d.cy = d.cy - 1; d.cx = #d.lines[d.cy] + 1 end
    elseif key == keys.right then
        if mods.ctrl then wordRight(d)
        elseif d.cx <= #d.lines[d.cy] then d.cx = d.cx + 1
        elseif d.cy < #d.lines and cfg.wrapCursor then d.cy = d.cy + 1; d.cx = 1 end
    elseif key == keys.up or key == keys.down or key == keys.pageUp or key == keys.pageDown then
        local step = (key == keys.up or key == keys.down) and 1 or math.max(1, (L.rows or 10) - 1)
        if key == keys.up or key == keys.pageUp then step = -step end
        d.wantX = d.wantX or d.cx
        d.cy = math.max(1, math.min(#d.lines, d.cy + step))
        d.cx = math.min(d.wantX, #d.lines[d.cy] + 1)
        keepX = true
    elseif key == keys.home then
        if mods.ctrl then d.cy = 1; d.cx = 1
        else
            local ind = indentOf(d.lines[d.cy]) + 1
            d.cx = (d.cx == ind) and 1 or ind
        end
    elseif key == keys["end"] then
        if mods.ctrl then d.cy = #d.lines end
        d.cx = #d.lines[d.cy] + 1
    end
    if not keepX then d.wantX = nil end
    if d.anchor and d.anchor[1] == d.cx and d.anchor[2] == d.cy then d.anchor = nil end
end

-- Para nawiasu przy kursorze: { {x, y}, {x, y} } albo nil.
local OPEN = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local CLOSE = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local function bracketPair(d)
    local line = d.lines[d.cy]
    for _, x in ipairs { d.cx, d.cx - 1 } do
        local c = line:sub(x, x)
        if x >= 1 and (OPEN[c] or CLOSE[c]) then
            local dir = OPEN[c] and 1 or -1
            local other = OPEN[c] or CLOSE[c]
            local depth, y, i, steps = 0, d.cy, x, 0
            while y >= 1 and y <= #d.lines and steps < 20000 do
                local l = d.lines[y]
                while i >= 1 and i <= #l do
                    local ch = l:sub(i, i)
                    if ch == c then depth = depth + 1
                    elseif ch == other then
                        depth = depth - 1
                        if depth == 0 then return { { x, d.cy }, { i, y } } end
                    end
                    i = i + dir
                    steps = steps + 1
                end
                y = y + dir
                if y >= 1 and y <= #d.lines then i = dir > 0 and 1 or #d.lines[y] end
            end
            return nil
        end
    end
end

-- ---------------------------------------------------------------------
-- Pliki: zapis, zamykanie, uruchamianie
-- ---------------------------------------------------------------------
local function writeFile(path, data)
    local dir = fs.getDir(path)
    if dir ~= "" and not fs.isDir(dir) then fs.makeDir(dir) end
    local h, err = fs.open(path, "w")
    if not h then return false, err end
    h.write(data)
    h.close()
    return true
end

local openBar

local function save(d, path)
    if d.help then return false end
    if d.settingsPage then
        say("Ustawienia zapisują się od razu")
        return true
    end
    path = path or d.path
    if not path then
        openBar("saveas")
        return false
    end
    path = fs.combine(path, "")
    if fs.getDrive(fs.getDir(path)) == "rom" or (fs.exists(path) and fs.getDrive(path) == "rom") then
        say("Nie można zapisać na ROM", true)
        return false
    end
    local data = table.concat(d.lines, "\n")
    local pok, res, werr = pcall(writeFile, path, data)
    local ok, err = pok and res, (pok and werr) or (not pok and res) or nil
    if not ok then
        local msg = tostring(err)
        if msg:find("Access denied", 1, true) then
            local done, wok, werr = A:asRoot("Zapis /" .. path .. " wymaga hasła roota.", writeFile, path, data)
            if not done then
                say("Nie zapisano", true)
                return false
            elseif not wok then
                say(tostring(werr), true)
                return false
            end
        else
            say("Błąd zapisu: " .. msg, true)
            return false
        end
    end
    d.path, d.name = path, fs.getName(path)
    local lang = langOf(path)
    if lang ~= d.lang then
        d.lang = lang
        invalidate(d, 1)
    end
    d.modified = false
    tree.dirty = true
    say("Zapisano /" .. path)
    if path == fs.combine(CFG_PATH, "") then
        -- zapisany plik ustawien: wczytaj od razu
        local ok, err = loadCfg()
        loadScheme()
        for _, o in ipairs(docs) do invalidate(o, 1) end
        say(ok and "Wczytano ustawienia" or err, not ok)
    end
    return true
end

local function closeDoc(i)
    local d = docs[i]
    if not d then return true end
    if d.modified then
        local r = A:dialog {
            title = "Zapisać zmiany?", text = "Plik " .. d.name .. " ma niezapisane zmiany. Jeśli go nie zapiszesz, zostaną utracone.",
            buttons = { "Zapisz", "Nie zapisuj", "Anuluj" },
        }
        if r == 1 then
            current = i
            if not save(d) then return false end
        elseif r ~= 2 then
            return false
        end
    end
    table.remove(docs, i)
    if #docs == 0 then current = nil
    elseif current and current >= i then current = math.max(1, current - 1) end
    return true
end

-- naglowek .h/.hpp nie jest programem (nie ma main)
local function isHeader(d)
    local ext = d.path and d.path:match("%.([%w_]+)$")
    return ext and (ext:lower() == "h" or ext:lower() == "hpp")
end

local function run(d)
    if not hasSyntax(d.lang) or d.help or (d.lang == "cpp" and d.path and isHeader(d)) then
        say("Uruchomić można tylko program Lua albo C/C++", true)
        return
    end
    if d.modified or not d.path then
        if not save(d) then return end
    end
    if d.lang == "cpp" then
        -- polecenie cpp (iskra/bin/cpp.lua) w oknie terminala
        gui.run('cpp "/' .. d.path .. '"', true)
    else
        gui.run('"/' .. d.path .. '"', true)
    end
    say("Uruchomiono /" .. d.path)
end

-- kompilator C/C++ (iskra/lib/cpp) - wczytywany przy pierwszym uzyciu
local cppLib = nil
local function cppCompiler()
    if cppLib == nil then
        cppLib = false
        local dir = "/" .. fs.combine(iskra.root, "lib/cpp")
        local loader = loadfile(fs.combine(dir, "init.lua"))
        if loader then
            local ok, lib = pcall(loader, dir)
            if ok then cppLib = lib end
        end
    end
    return cppLib or nil
end

local function check(d)
    if not d then return end
    if d.lang == "cpp" then
        -- sprawdzenie programem cpp: bledy jak przy uruchamianiu (bez .h)
        local lib = not isHeader(d) and cppCompiler()
        if not lib then
            d.err = nil
            return
        end
        local res = lib.compile(table.concat(d.lines, "\n"))
        if res.ok or res.internal then
            d.err = nil
        else
            d.err = { line = (res.line and res.line > 0) and res.line or 1, msg = res.msg }
        end
        return
    end
    if d.lang ~= "lua" then return end
    local fn, err = load(table.concat(d.lines, "\n"), "=" .. d.name, "t", {})
    if fn then
        d.err = nil
        return
    end
    local line, msg = tostring(err):match(":(%d+): (.*)$")
    d.err = { line = tonumber(line) or 1, msg = msg or tostring(err) }
end

local HELP = {
    "Code - skroty klawiszowe",
    "",
    "Plik",
    "  Ctrl+N          nowy plik",
    "  Ctrl+O          otworz plik (Tab - podpowiedz)",
    "  Ctrl+P          szybkie otwieranie pliku z folderu",
    "  Ctrl+S          zapisz (plik systemowy - haslem roota)",
    "  Ctrl+W          zamknij karte",
    "  Ctrl+Tab        nastepna karta",
    "  F5              zapisz i uruchom program (Lua, C/C++)",
    "  F4              terminal w folderze pliku",
    "",
    "Edycja",
    "  Ctrl+Z, Ctrl+Y  cofnij, ponow",
    "  Ctrl+C, X, V    kopiuj, wytnij, wklej (wspolny schowek",
    "                  systemu - dziala miedzy oknami)",
    "  Ctrl+A          zaznacz wszystko",
    "  Ctrl+D          duplikuj linie",
    "  Ctrl+K          usun linie",
    "  Ctrl+/          komentarz -- (linia albo zaznaczenie)",
    "  Alt+Gora/Dol    przesun linie",
    "  Tab, Shift+Tab  wciecie / cofniecie wciecia",
    "  Shift+strzalki  zaznaczanie, Ctrl+strzalki - o slowo",
    "  Insert          wstawianie / nadpisywanie",
    "  F7              znaki specjalne (wszystkie 256 znakow CC)",
    "",
    "Podpowiedzi",
    "  Lista pojawia sie w trakcie pisania: Gora/Dol - wybor,",
    "  Tab - wstaw, Ctrl+Spacja - pokaz recznie. Na pasku stanu",
    "  opis funkcji, w ktorej nawiasach stoi kursor.",
    "  Litera po lewej: f funkcja, m modul, v wartosc,",
    "  k slowo kluczowe, a nazwa z tego pliku.",
    "",
    "Szukanie",
    "  Ctrl+F          szukaj (Enter/Dol - nastepny, Gora - poprz.)",
    "  Ctrl+H          zamien (Tab - przejscie miedzy polami)",
    "  Ctrl+G          idz do linii",
    "",
    "Widok",
    "  F10             pasek menu (strzalki, Enter)",
    "  Ctrl+B          pasek boczny z plikami",
    "  Ctrl+,          ustawienia: schemat i kolory skladni,",
    "                  podpowiedzi, wciecie, kursor...",
    "  F1              ta pomoc",
    "",
    "Mysz: klik - kursor, przeciaganie - zaznaczanie, dwuklik -",
    "slowo, klik w numer linii - cala linia, kolko - przewijanie,",
    "prawy przycisk na pliku w pasku bocznym - menu.",
    "",
    "Uwaga: Ctrl+S, Ctrl+R i Ctrl+T trzeba nacisnac krotko -",
    "przytrzymane wylaczaja / restartuja komputer albo koncza",
    "program (tak dziala CraftOS).",
}

local function showHelp()
    for i, d in ipairs(docs) do
        if d.help then current = i return end
    end
    local d = newDoc(nil, copyLines(HELP))
    d.name, d.help, d.lang = "Skróty", true, "text"
    docs[#docs + 1] = d
    current = #docs
end

-- ---------------------------------------------------------------------
-- Pasek boczny (drzewo plikow)
-- ---------------------------------------------------------------------
local function buildTree()
    tree.items = {}
    local count = 0
    local function walk(dir, depth)
        local ok, names = pcall(fs.list, dir)
        if not ok then return end
        local entries = {}
        for _, name in ipairs(names) do
            if name:sub(1, 1) ~= "." then
                local path = fs.combine(dir, name)
                entries[#entries + 1] = { path = path, name = name, dir = fs.isDir(path), depth = depth }
            end
        end
        table.sort(entries, function(a, b)
            if a.dir ~= b.dir then return a.dir end
            return a.name:lower() < b.name:lower()
        end)
        for _, e in ipairs(entries) do
            count = count + 1
            if count > 400 then return end
            tree.items[#tree.items + 1] = e
            if e.dir and tree.expanded[e.path] then walk(e.path, depth + 1) end
        end
    end
    walk(workspace, 0)
    tree.dirty = false
end

local function sideMenu(item, x, y)
    local dir = item and (item.dir and item.path or fs.getDir(item.path)) or workspace
    local items = { { label = "Nowy plik..." }, { label = "Nowy folder..." } }
    local acts = { "newfile", "newdir" }
    local function add(label, act)
        items[#items + 1] = label == "-" and "-" or { label = label }
        acts[#items] = act
    end
    if item then
        add("-")
        add("Zmień nazwę...", "rename")
        add("Usuń", "delete")
    end
    add("-")
    add("Odśwież", "refresh")
    add("Folder domowy", "home")
    local c = A:menu(x, y, items)
    local act = c and acts[c]
    local function try(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then say((tostring(err):gsub("^.-:%d+: ", "")), true) end
        return ok
    end
    local where = dir == "" and "/" or ("/" .. dir)
    if act == "newfile" then
        local name = A:prompt("Nowy plik", "Nazwa pliku w " .. where .. ":", "nowy.lua")
        if name and name ~= "" then
            local path = fs.combine(dir, name)
            if fs.exists(path) then say("Plik już istnieje", true)
            elseif try(writeFile, path, "") then
                if fs.exists(path) then openFile(path) else say("Brak uprawnień do zapisu", true) end
            end
        end
    elseif act == "newdir" then
        local name = A:prompt("Nowy folder", "Nazwa folderu w " .. where .. ":", "nowy")
        if name and name ~= "" then
            if try(fs.makeDir, fs.combine(dir, name)) then tree.expanded[dir] = true end
        end
    elseif act == "rename" then
        local name = A:prompt("Zmień nazwę", "Nowa nazwa dla " .. item.name .. ":", item.name)
        if name and name ~= "" and name ~= item.name then
            local dest = fs.combine(fs.getDir(item.path), name)
            if try(fs.move, item.path, dest) then
                for _, d in ipairs(docs) do
                    if d.path == item.path then d.path, d.name = dest, name end
                end
            end
        end
    elseif act == "delete" then
        if A:confirm("Usuń", "Usunąć " .. item.name .. (item.dir and " z całą zawartością" or "") .. "?", "Usuń", "Anuluj", true) then
            try(fs.delete, item.path)
        end
    elseif act == "home" then
        workspace = fs.combine(home, "")
        tree.scroll = 0
    end
    tree.dirty = true
end

-- ---------------------------------------------------------------------
-- Pasek wprowadzania (szukaj, zamien, idz do linii, otworz...)
-- ---------------------------------------------------------------------
local function field(text) return { text = text or "", pos = #(text or "") + 1 } end

local BARS = {
    find = { "Szukaj:" }, replace = { "Szukaj:", "Zamien:" }, line = { "Linia:" },
    open = { "Otworz:" }, saveas = { "Zapisz jako:" }, quick = { "Plik:" },
}

-- Wszystkie wystapienia szukanego tekstu: lista { y, x }.
local function findAll(d, q)
    local out = {}
    if q == "" then return out end
    for y, line in ipairs(d.lines) do
        local from = 1
        while true do
            local s = line:find(q, from, true)
            if not s then break end
            out[#out + 1] = { y, s }
            from = s + math.max(1, #q)
            if #out > 2000 then return out end
        end
    end
    return out
end

local function quickFiles()
    local list = {}
    local function walk(dir, depth)
        if depth > 6 or #list > 500 then return end
        local ok, names = pcall(fs.list, dir)
        if not ok then return end
        for _, name in ipairs(names) do
            if name:sub(1, 1) ~= "." and name ~= "rom" then
                local path = fs.combine(dir, name)
                if fs.isDir(path) then walk(path, depth + 1) else list[#list + 1] = path end
            end
        end
    end
    walk(workspace, 0)
    table.sort(list)
    return list
end

local function quickFilter()
    local q = bar.fields[1].text:lower()
    local out = {}
    for _, p in ipairs(bar.files) do
        local rel = workspace == "" and p or p:sub(#workspace + 2)
        local l, i, ok = rel:lower(), 1, true
        for c in q:gmatch(".") do
            local j = l:find(c, i, true)
            if not j then ok = false break end
            i = j + 1
        end
        if ok then out[#out + 1] = { path = p, rel = rel, exact = l:find(q, 1, true) ~= nil } end
    end
    table.sort(out, function(a, b)
        if a.exact ~= b.exact then return a.exact end
        return #a.rel < #b.rel
    end)
    bar.matches = out
    bar.sel = math.min(math.max(1, bar.sel or 1), math.max(1, #out))
end

function openBar(kind)
    local d = doc()
    local prev = bar
    bar = { kind = kind, fields = {}, active = 1 }
    for i = 1, #BARS[kind] do bar.fields[i] = field("") end
    if kind == "find" or kind == "replace" then
        local sel = d and selectedText(d)
        local q = (sel and not sel:find("\n")) and sel or (prev and prev.fields[1] and (prev.kind == "find" or prev.kind == "replace") and prev.fields[1].text) or ""
        bar.fields[1] = field(q)
    elseif kind == "saveas" then
        bar.fields[1] = field(d and d.path and ("/" .. d.path) or ("/" .. fs.combine(workspace, "nowy.lua")))
    elseif kind == "open" then
        bar.fields[1] = field("/" .. (workspace ~= "" and (workspace .. "/") or ""))
    elseif kind == "quick" then
        bar.files = quickFiles()
        quickFilter()
    end
end

local function closeBar() bar = nil end

local function gotoMatch(d, dir)
    local q = bar.fields[1].text
    local m = findAll(d, q)
    bar.count = #m
    if #m == 0 then
        bar.index = 0
        return
    end
    local pick
    local cy, cx = d.cy, d.cx
    if dir == 0 then
        -- od poczatku biezacego zaznaczenia (szukanie w trakcie pisania)
        local y1, x1 = selRange(d)
        if y1 then cy, cx = y1, x1 end
        for i, p in ipairs(m) do
            if p[1] > cy or (p[1] == cy and p[2] >= cx) then pick = i break end
        end
        pick = pick or 1
    elseif dir > 0 then
        for i, p in ipairs(m) do
            if p[1] > cy or (p[1] == cy and p[2] >= cx) then pick = i break end
        end
        pick = pick or 1
    else
        local y1, x1 = selRange(d)
        if y1 then cy, cx = y1, x1 end
        for i = #m, 1, -1 do
            local p = m[i]
            if p[1] < cy or (p[1] == cy and p[2] < cx) then pick = i break end
        end
        pick = pick or #m
    end
    local p = m[pick]
    d.anchor = { p[2], p[1] }
    d.cy, d.cx = p[1], p[2] + #q
    bar.index = pick
    ensureVisible(d)
end

local function replaceOne(d)
    local q, r = bar.fields[1].text, bar.fields[2].text
    if q == "" then return end
    if selectedText(d) == q then
        edit(d, "other", function() insertText(d, r) end)
    end
    gotoMatch(d, 1)
end

local function replaceAll(d)
    local q, r = bar.fields[1].text, bar.fields[2].text
    if q == "" then return end
    local n = 0
    edit(d, "other", function()
        for y, line in ipairs(d.lines) do
            local out, from = {}, 1
            while true do
                local s = line:find(q, from, true)
                if not s then break end
                out[#out + 1] = line:sub(from, s - 1) .. r
                from = s + #q
                n = n + 1
            end
            if from > 1 then
                out[#out + 1] = line:sub(from)
                d.lines[y] = table.concat(out)
            end
        end
        d.anchor = nil
        clampCursor(d)
    end)
    say("Zamieniono: " .. n)
end

local function submitBar()
    local d = doc()
    local f = bar.fields[1]
    if bar.kind == "line" then
        local n = tonumber(f.text)
        if d and n then
            d.anchor = nil
            d.cy = math.max(1, math.min(#d.lines, math.floor(n)))
            d.cx = indentOf(d.lines[d.cy]) + 1
            ensureVisible(d)
        end
        closeBar()
    elseif bar.kind == "open" then
        local path = f.text
        closeBar()
        if path ~= "" then openFile(path) end
    elseif bar.kind == "saveas" then
        local path = f.text
        closeBar()
        if d and path ~= "" then
            if fs.isDir(path) then
                say("To jest folder", true)
            else
                save(d, path)
            end
        end
    elseif bar.kind == "quick" then
        local m = bar.matches[bar.sel]
        closeBar()
        if m then openFile(m.path) end
    elseif bar.kind == "find" then
        if d then gotoMatch(d, 1) end
    elseif bar.kind == "replace" then
        if d then
            if bar.active == 1 then gotoMatch(d, 1) else replaceOne(d) end
        end
    end
end

local function barKey(k)
    local f = bar.fields[bar.active]
    local d = doc()
    if k == keys.enter or k == keys.numPadEnter then
        submitBar()
    elseif k == keys.backspace then
        if f.pos > 1 then
            f.text = f.text:sub(1, f.pos - 2) .. f.text:sub(f.pos)
            f.pos = f.pos - 1
        end
    elseif k == keys.delete then
        f.text = f.text:sub(1, f.pos - 1) .. f.text:sub(f.pos + 1)
    elseif k == keys.left then f.pos = math.max(1, f.pos - 1)
    elseif k == keys.right then f.pos = math.min(#f.text + 1, f.pos + 1)
    elseif k == keys.home then f.pos = 1
    elseif k == keys["end"] then f.pos = #f.text + 1
    elseif k == keys.tab then
        if bar.kind == "replace" then
            bar.active = bar.active % 2 + 1
        elseif bar.kind == "open" or bar.kind == "saveas" then
            -- podpowiedz nazwy (jak w shellu)
            local text = f.text
            local dir = text:sub(1, 1) == "/" and "" or workspace
            local ok, list = pcall(fs.complete, text:gsub("^/", ""), dir, true, true)
            if ok and list and #list > 0 then
                local common = list[1]
                for i = 2, #list do
                    local j = 0
                    while j < #common and common:sub(j + 1, j + 1) == list[i]:sub(j + 1, j + 1) do j = j + 1 end
                    common = common:sub(1, j)
                end
                f.text = text .. common
                f.pos = #f.text + 1
            end
        end
        return
    elseif k == keys.up or k == keys.down then
        if bar.kind == "quick" then
            bar.sel = math.max(1, math.min(#bar.matches, bar.sel + (k == keys.up and -1 or 1)))
        elseif d and (bar.kind == "find" or bar.kind == "replace") then
            gotoMatch(d, k == keys.up and -1 or 1)
        end
        return
    else
        return
    end
    if k ~= keys.enter and k ~= keys.numPadEnter then
        if bar and bar.kind == "quick" then quickFilter() end
        if bar and d and (bar.kind == "find" or bar.kind == "replace") and bar.active == 1 then gotoMatch(d, 0) end
    end
end

local function barText(text)
    local f = bar.fields[bar.active]
    text = text:gsub("[\r\n].*$", "")
    f.text = f.text:sub(1, f.pos - 1) .. text .. f.text:sub(f.pos)
    f.pos = f.pos + #text
    local d = doc()
    if bar.kind == "quick" then quickFilter() end
    if d and (bar.kind == "find" or bar.kind == "replace") and bar.active == 1 then gotoMatch(d, 0) end
end

-- ---------------------------------------------------------------------
-- Rysowanie (piksele): interfejs czcionka systemu, kod czcionka CC
-- ---------------------------------------------------------------------
local W, H = A.W, A.H
local menuOpen = nil       -- numer otwartego menu (pasek rysowany tez bez cfg.menuBar)
local CW, LH = 6, 9        -- komorka kodu (czcionka CC)
local F = A.F
local PX = {}              -- kolory schematu -> indeksy palety okna
-- wspolne rzeczy interfejsu (tabela - glowny blok ma limit zmiennych lokalnych)
local UI = { MENU_H = 15, TAB_H = 18, BAR_ROW = 22, STATUS_H = 15, ROW = 14, blink = true }
local ac = nil             -- lista podpowiedzi: { items, sel, scroll, len, prefixBase }
local AC_ROWS = 6
local AC_MARK = { fn = "f", mod = "m", var = "v", kw = "k", word = "a" }
UI.MENU_NAMES = { "Plik", "Edycja", "Szukaj", "Widok", "Uruchom", "Pomoc" }
local drawPopup, drawSettings

-- czcionka CC: punkty (r * 6 + kolumna) kazdego znaku
local GLYPH = {}
do
    local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local lut = {}
    for i = 1, #ALPHA do lut[ALPHA:byte(i)] = i - 1 end
    local data = A.FONT
    for c = 0, 255 do
        local pts = {}
        for r = 0, 8 do
            local v = lut[data:byte(c * 9 + r + 1) or 65] or 0
            for col = 0, 5 do
                if math.floor(v / 2 ^ (5 - col)) % 2 == 1 then pts[#pts + 1] = r * 6 + col end
            end
        end
        GLYPH[c] = pts
    end
end

-- Znak czcionki CC w (x, y) kolorem c.
local function glyph(x, y, ch, c)
    local g = GLYPH[ch]
    if not g or #g == 0 then return end
    local SF = A.S
    if x < SF.cx1 or x + 5 > SF.cx2 or y < SF.cy1 or y + 8 > SF.cy2 then
        for k = 1, #g do
            local p = g[k]
            local r = math.floor(p / 6)
            SF:set(x + p - r * 6, y + r, c)
        end
        return
    end
    local px, sw = SF.px, SF.w
    for k = 1, #g do
        local p = g[k]
        local r = math.floor(p / 6)
        px[(y + r) * sw + x + (p - r * 6) + 1] = c
    end
end

local function ccText(x, y, s, c)
    for i = 1, #s do glyph(x + (i - 1) * CW, y, s:byte(i), c) end
    return x + #s * CW
end
UI.ccText = ccText

-- Kolory schematu (kolory CC) -> paleta okna. Schemat automatyczny dostaje
-- odcienie pasujace do motywu systemu (tlo, biezaca linia, zaznaczenie...).
UI.AUTO_TUNE = {
    jasny = { bg = 0xFFFFFF, fg = 0x1D1D1F, line = 0xF2F4F8, sel = 0xB3D7FF, gutterFg = 0xAEAEB2, gutterCur = 0x48484A,
        find = 0xFFE08A, bracket = 0xD8DCE3, const = 0xC8811A, op = 0x8E8E93 },
    ciemny = { bg = 0x1E1E20, fg = 0xE8E8ED, line = 0x2A2A2E, sel = 0x3F638B, gutterFg = 0x5A5A5E, gutterCur = 0xC7C7CC,
        find = 0x7A6420, bracket = 0x48484C, com = 0x6FBF5F, op = 0xA1A1A6 },
}
function UI.colors()
    local tune = nil
    if cfg.scheme == "auto" or not SCHEMES[cfg.scheme] then
        tune = UI.AUTO_TUNE[gui.theme() == "dark" and "ciemny" or "jasny"]
    end
    for k, v in pairs(S) do
        local hex = pui.SYSTEM[tonumber(hx(v), 16)] or 0
        if tune and tune[k] and not cfg.colors[k] then hex = tune[k] end
        PX[k] = A.pal:color(hex)
    end
    if not cfg.lineHighlight then PX.line = PX.bg end
    PX.err = A.TH.danger
    PX.white = A.pal:color(0xFFFFFF)
end

function UI.layout()
    W, H = A.W, A.H
    local d = doc()
    L.menuH = cfg.menuBar and UI.MENU_H or 0
    L.tabY = L.menuH
    L.sideW = (showSide and W >= 200) and math.min(120, math.floor(W * 0.3)) or 0
    L.barY = L.tabY + UI.TAB_H
    L.barH = bar and #bar.fields * UI.BAR_ROW or 0
    L.top = L.barY + L.barH
    L.statusY = H - UI.STATUS_H
    L.edX = L.sideW
    local n = d and #d.lines or 1
    L.gutterW = math.max(3, #tostring(n)) * CW + 10
    L.textX = L.edX + L.gutterW + 2
    L.edH = math.max(LH, L.statusY - L.top)
    L.rows = math.max(1, math.floor((L.edH - 2) / LH))
    L.textW = math.max(1, math.floor((W - L.textX - 6) / CW))
end

function UI.menuTitleRect(i)
    local x = 4
    for k = 1, i - 1 do x = x + F:width(UI.MENU_NAMES[k]) + 12 end
    return x, F:width(UI.MENU_NAMES[i]) + 12
end

function UI.drawMenuBar()
    if L.menuH == 0 then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    SF:fill(0, 0, W, L.menuH, TH.side)
    local last = 0
    for i, name in ipairs(UI.MENU_NAMES) do
        local x, w = UI.menuTitleRect(i)
        if x + w > W - 4 then break end
        if menuOpen == i then
            SF:rrect(x, 1, w, L.menuH - 2, 4, TH.toolOn, pal, TH.side)
        elseif A.hover == "menu" .. i then
            SF:rrect(x, 1, w, L.menuH - 2, 4, TH.toolHover, pal, TH.side)
        end
        A:text(x + 6, 4, name, TH.text)
        A.hb:add("menubar", x, 0, w, L.menuH, i, "menu" .. i)
        last = x + w
    end
    local tw = A:width("Code")
    if last + 12 + tw < W - 8 then A:text(W - 8 - tw, 4, "Code", TH.sub) end
end

function UI.tabWidth(d) return math.min(130, F:width(d.name) + 30) end

function UI.drawTabs()
    local SF, TH, pal = A.S, A.TH, A.pal
    local y, h = L.tabY, UI.TAB_H
    local x0 = L.edX
    SF:fill(x0, y, W - x0, h, TH.side)
    SF:fill(x0, y + h - 1, W - x0, 1, TH.sideLine)
    local right = W - 2
    if not cfg.menuBar then
        right = W - 24
        A:tool("menu", W - 22, y + 1, "menu", nil, { w = 18, on = menuOpen ~= nil })
    end
    -- od ktorej karty zaczac, zeby aktywna byla widoczna
    local first = 1
    if current then
        local total = 0
        for i = current, 1, -1 do
            total = total + UI.tabWidth(docs[i])
            if total > right - x0 - 2 then break end
            first = i
        end
    end
    local x = x0
    local close = pui.SYMBOLS.close
    for i = first, #docs do
        local d = docs[i]
        local w = UI.tabWidth(d)
        if x + w > right then break end
        local active = i == current
        local hov = A.hover == "tab" .. i or A.hover == "tc" .. i
        local fg
        if active then
            SF:fill(x, y, w, h, PX.bg)
            SF:fill(x, y, w, 2, A.focused and TH.accent or TH.sideLine)
            if x > x0 then SF:fill(x, y, 1, h, TH.sideLine) end
            SF:fill(x + w - 1, y, 1, h, TH.sideLine)
            fg = PX.fg
        else
            if hov then SF:fill(x, y, w - 1, h - 1, TH.sideHover) end
            SF:fill(x + w - 1, y + 4, 1, h - 8, TH.sideLine)
            fg = hov and TH.text or TH.sub
        end
        A:text(x + 9, y + 6, A:fit(d.name, w - 30), fg)
        -- zamkniecie karty (kolko = niezapisane zmiany)
        local cx = x + w - 15
        if d.modified and A.hover ~= "tc" .. i then
            SF:disc(cx + 1, y + 6, 6, active and PX.fg or TH.sub, pal, active and PX.bg or TH.side)
        elseif active or hov then
            if A.hover == "tc" .. i then
                SF:rrect(cx - 3, y + 3, close.w + 6, h - 6, 3, active and A.pal:mix(PX.bg, PX.fg, 0.15) or TH.toolHover, pal)
            end
            SF:symbol("close", cx, y + 7, fg)
        end
        A.hb:add("tab", x, y, w - 18, h, i, "tab" .. i)
        A.hb:add("tabclose", x + w - 18, y, 18, h, i, "tc" .. i)
        x = x + w
    end
end

function UI.drawSide()
    if L.sideW == 0 then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    local w = L.sideW
    if tree.dirty then buildTree() end
    local y0 = L.tabY
    local bottom = L.statusY
    SF:fill(0, y0, w, bottom - y0, TH.side)
    SF:fill(w - 1, y0, 1, bottom - y0, TH.sideLine)
    local name = fs.getName(workspace)
    if workspace == "" or name == "root" then name = "Komputer" end
    A:text(8, y0 + 6, A:fit(pui.upper(name), w - 32), TH.head)
    A.hb:add("sidehead", 0, y0, w - 22, UI.TAB_H)
    A:tool("sidemore", w - 22, y0 + 1, "more", nil, { w = 18, bg = TH.side })
    local top = y0 + UI.TAB_H
    local ROW = UI.ROW
    local rows = math.max(1, math.floor((bottom - top - 2) / ROW))
    tree.scroll = math.max(0, math.min(tree.scroll, #tree.items - rows))
    local d = doc()
    A.hb:add("sideempty", 0, top, w - 1, bottom - top)
    local old = SF:clip(0, top, w - 1, bottom - top)
    for r = 1, rows + 1 do
        local idx = tree.scroll + r
        local it = tree.items[idx]
        if not it then break end
        local y = top + 1 + (r - 1) * ROW
        local key = "it" .. idx
        if d and d.path == it.path then
            SF:rrect(4, y, w - 10, ROW, 4, TH.toolOn, pal, TH.side)
        elseif A.hover == key then
            SF:rrect(4, y, w - 10, ROW, 4, TH.toolHover, pal, TH.side)
        end
        local x = 7 + it.depth * 8
        if it.dir then
            local open = tree.expanded[it.path]
            SF:symbol(open and "chevD" or "chevR", x + (open and 0 or 1), y + (open and 5 or 4), TH.sub)
        end
        x = x + 9
        local ic = A:fileIcon(it.name, it.dir, true)
        if ic then SF:image(ic, x, y) end
        x = x + 15
        A:text(x, y + 4, A:fit(it.name, w - x - 8), TH.text)
        if y + ROW <= bottom then A.hb:add("item", 4, y, w - 10, ROW, it, key) end
    end
    SF:unclip(old)
    A:scrollbar("sidescroll", w - 5, top, bottom - top, #tree.items * ROW + 4, rows * ROW, tree.scroll * ROW)
end

-- Pole paska wprowadzania (tekst { text, pos }; pos - znak za kursorem).
function UI.drawField(f, x, y, w, active)
    local SF, TH, pal = A.S, A.TH, A.pal
    if active then
        SF:rrect(x - 1, y - 1, w + 2, 18, 5, pal:mix(TH.side, TH.accent, 0.45), pal, TH.side)
        SF:box(x, y, w, 16, 4, TH.field, TH.accent, pal)
    else
        SF:box(x, y, w, 16, 4, TH.field, TH.fieldBorder, pal, TH.side)
    end
    local before = f.text:sub(1, f.pos - 1)
    local cx = before == "" and 0 or F:width(before) + 1
    local inner = w - 12
    f.off = f.off or 0
    if cx - f.off > inner then f.off = cx - inner end
    if cx - f.off < 0 then f.off = cx end
    local old = SF:clip(x + 4, y + 2, w - 8, 12)
    A:text(x + 6 - f.off, y + 5, f.text, TH.text)
    if active and UI.blink and A.focused then SF:fill(x + 6 - f.off + cx, y + 3, 1, 10, TH.accent) end
    SF:unclip(old)
    f.px, f.py, f.pw = x, y, w
end

UI.BAR_LABELS = {
    find = { "Szukaj" }, replace = { "Szukaj", "Zamień na" }, line = { "Idź do linii" },
    open = { "Otwórz" }, saveas = { "Zapisz jako" }, quick = { "Plik" },
}

function UI.drawBar()
    if not bar then return end
    local SF, TH = A.S, A.TH
    local x0, w = L.edX, W - L.edX
    local labels = UI.BAR_LABELS[bar.kind]
    local lw = 0
    for _, l in ipairs(labels) do lw = math.max(lw, A:width(l)) end
    for i, f in ipairs(bar.fields) do
        local y = L.barY + (i - 1) * UI.BAR_ROW
        SF:fill(x0, y, w, UI.BAR_ROW, TH.side)
        if i == #bar.fields then SF:fill(x0, y + UI.BAR_ROW - 1, w, 1, TH.sideLine) end
        A:text(x0 + 8, y + 8, labels[i], TH.sub)
        local fx = x0 + 8 + lw + 8
        local rx = W - 6
        local finding = bar.kind == "find" or bar.kind == "replace"
        if i == 1 then
            rx = rx - 18
            A:tool("barclose", rx, y + 3, "close", nil, { w = 18 })
            if finding then
                rx = rx - 20
                A:tool("barnext", rx, y + 3, "chevD", nil, { w = 18 })
                rx = rx - 20
                A:tool("barprev", rx, y + 3, "chevU", nil, { w = 18 })
            end
            if finding and bar.count then
                local extra = bar.count == 0 and "brak" or (bar.index .. " z " .. bar.count)
                local ew = A:width(extra)
                rx = rx - 6 - ew
                A:text(rx, y + 8, extra, bar.count == 0 and TH.danger or TH.sub)
            end
        elseif bar.kind == "replace" then
            local w2 = A:width("Wszystkie") + 16
            rx = rx - w2
            A:button("repall", rx, y + 4, "Wszystkie", nil, w2, { bg = TH.side })
            local w1 = A:width("Zamień") + 16
            rx = rx - 4 - w1
            A:button("repone", rx, y + 4, "Zamień", "primary", w1, { bg = TH.side })
        end
        local fw = math.max(30, rx - 8 - fx)
        UI.drawField(f, fx, y + 3, fw, bar.active == i)
        A.hb:add("field", fx, y + 3, fw, 16, i)
    end
end

function UI.drawWelcome()
    local SF = A.S
    local x0, w = L.edX, W - L.edX
    local ah = L.statusY - L.top
    SF:fill(x0, L.top, w, ah, PX.bg)
    local lines = {
        { "Ctrl+N", "nowy plik" }, { "Ctrl+O", "otwórz plik" }, { "Ctrl+P", "szybkie otwieranie" },
        { "Ctrl+B", "pasek boczny" }, { "F10", "pasek menu" }, { "F1", "skróty klawiszowe" },
        { "Ctrl+,", "ustawienia i kolory" },
    }
    local icon = A:appIcon(app and app.dir)
    local blockH = 14 + #lines * 11
    if icon and ah >= blockH + icon.h + 12 then blockH = blockH + icon.h + 5 else icon = nil end
    local y = L.top + math.max(4, math.floor((ah - blockH) / 2))
    if icon then
        SF:image(icon, x0 + math.floor((w - icon.w) / 2), y)
        y = y + icon.h + 5
    end
    A:center(x0, w, y, "Code " .. VERSION, PX.fg, true)
    y = y + 15
    local kw, dw = 0, 0
    for _, l in ipairs(lines) do
        kw = math.max(kw, A:width(l[1]))
        dw = math.max(dw, A:width(l[2]))
    end
    local bx = x0 + math.floor((w - (kw + 10 + dw)) / 2)
    for _, l in ipairs(lines) do
        if y + 8 > L.statusY then break end
        A:text(bx + kw - A:width(l[1]), y, l[1], PX.gutterFg)
        A:text(bx + kw + 10, y, l[2], PX.fg)
        y = y + 11
    end
end

function UI.drawEditor(d)
    local SF, TH, pal = A.S, A.TH, A.pal
    local sel1y, sel1x, sel2y, sel2x = selRange(d)
    local pair = bracketPair(d)
    local q = bar and (bar.kind == "find" or bar.kind == "replace") and bar.fields[1].text or ""
    local x0, top, bottom = L.edX, L.top, L.statusY
    SF:fill(x0, top, W - x0, bottom - top, PX.bg)
    A.hb:add("editor", L.edX + L.gutterW, top, W - L.edX - L.gutterW - 6, bottom - top)
    local syn = hasSyntax(d.lang)
    local old = SF:clip(x0, top, W - x0, bottom - top)
    local lastCol = d.sx + L.textW + 1
    for r = 1, L.rows + 1 do
        local i = d.sy + r
        local line = d.lines[i]
        local y = top + 1 + (r - 1) * LH
        if not line or y >= bottom then break end
        local rowBg = (i == d.cy) and PX.line or PX.bg
        if rowBg ~= PX.bg then SF:fill(x0, y, W - x0, LH, rowBg) end
        -- numer linii (blad skladni - na czerwono)
        local gfg = (i == d.cy) and PX.gutterCur or PX.gutterFg
        if d.err and d.err.line == i then
            SF:rrect(x0 + 3, y, L.gutterW - 6, LH, 3, PX.err, pal, rowBg)
            gfg = PX.white
        end
        local num = tostring(i)
        ccText(x0 + L.gutterW - 6 - #num * CW, y, num, gfg)
        A.hb:add("gutter", x0, y, L.gutterW, LH, i)
        -- kolory skladni
        local fg = {}
        if syn then
            local spans = tokenizeFor(d.lang, line, stateAt(d, i))
            for _, sp in ipairs(spans) do
                local c = PX[sp[3]]
                for k = math.max(sp[1], d.sx + 1), math.min(sp[2], lastCol) do fg[k] = c end
            end
        end
        -- tlo: wyniki szukania, para nawiasow, zaznaczenie
        local bg = {}
        if q ~= "" then
            local from = 1
            while true do
                local s = line:find(q, from, true)
                if not s or s > lastCol then break end
                for k = s, s + #q - 1 do bg[k] = PX.find end
                from = s + math.max(1, #q)
            end
        end
        if pair then
            for _, p in ipairs(pair) do
                if p[2] == i then bg[p[1]] = PX.bracket end
            end
        end
        local selFrom, selTo
        if sel1y and i >= sel1y and i <= sel2y then
            selFrom = (i == sel1y) and sel1x or 1
            selTo = (i == sel2y) and (sel2x - 1) or (#line + 1)
        end
        for k = d.sx + 1, math.min(lastCol, #line + 1) do
            local cx = L.textX + (k - d.sx - 1) * CW
            local b = bg[k]
            local fc = fg[k] or PX.fg
            if selFrom and k >= selFrom and k <= selTo then
                b = PX.sel
                if not fg[k] or S.sel == S.find then fc = PX.selFg end
            end
            if b then SF:fill(cx, y, CW, LH, b) end
            local ch = line:byte(k)
            if ch and ch ~= 32 then
                local under = b or rowBg
                if fc == under then fc = (under == PX.bg) and PX.fg or PX.bg end
                glyph(cx, y, ch, fc)
            end
        end
    end
    -- kursor (kreska albo blok)
    if not bar and A.focused and UI.blink then
        local col, row = d.cx - 1 - d.sx, d.cy - 1 - d.sy
        if col >= 0 and col <= L.textW and row >= 0 and row <= L.rows then
            local cx, cy = L.textX + col * CW, top + 1 + row * LH
            if cfg.blockCursor or overwrite then
                SF:fill(cx, cy, CW, LH, PX.fg)
                local ch = d.lines[d.cy]:byte(d.cx)
                if ch and ch ~= 32 then glyph(cx, cy, ch, PX.bg) end
            else
                SF:fill(cx - 1, cy, 1, LH, PX.fg)
            end
        end
    end
    SF:unclip(old)
    A:scrollbar("edscroll", W - 5, top, bottom - top, (#d.lines + L.rows - 1) * LH, L.rows * LH, d.sy * LH)
end

function UI.drawQuick()
    if not (bar and bar.kind == "quick") then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    local x, w = L.edX + 8, math.min(W - L.edX - 16, 240)
    local n = math.min(#bar.matches, 10, math.floor((L.statusY - L.top - 14) / 14))
    local h = math.max(1, n) * 14 + 8
    local y = L.top + 2
    SF:shadow(x, y, w, h, 6, pal, 1.3)
    SF:box(x, y, w, h, 6, TH.menu, TH.menuBorder, pal)
    A.hb:add("quickbg", x, y, w, h)
    local first = math.max(0, (bar.sel or 1) - n)
    for r = 1, n do
        local idx = first + r
        local m = bar.matches[idx]
        local yy = y + 4 + (r - 1) * 14
        local sel = idx == bar.sel
        if sel then SF:rrect(x + 4, yy, w - 8, 14, 4, TH.menuSel, pal) end
        local ic = A:fileIcon(fs.getName(m.path), false, true)
        if ic then SF:image(ic, x + 8, yy) end
        local name, dir = fs.getName(m.rel), fs.getDir(m.rel)
        local tx = A:text(x + 24, yy + 4, A:fit(name, w - 34), sel and TH.menuSelText or TH.menuText)
        local rest = x + w - 10 - (tx + 6)
        if dir ~= "" and rest > 20 then A:text(tx + 6, yy + 4, A:fit(dir, rest), sel and TH.menuSelText or TH.sub) end
        A.hb:add("quickitem", x + 4, yy, w - 8, 14, idx)
    end
    if n == 0 then A:text(x + 12, y + 5, "Brak plików", TH.sub) end
end

function UI.drawStatus()
    local SF, TH = A.S, A.TH
    local d = doc()
    local y = L.statusY
    A:bar(y, UI.STATUS_H, true)
    local ty = y + 5
    local left = ""
    if d and d.settingsPage then
        left = "Ustawienia zapisują się od razu"
    elseif d then
        left = "Ln " .. d.cy .. ", Kol " .. d.cx
        local t = selectedText(d)
        if t then left = left .. " (" .. #t .. " zazn.)" end
    end
    local right = ""
    if d and not d.settingsPage then
        local lang = d.lang == "lua" and "Lua" or (d.lang == "cpp" and "C/C++" or "Tekst")
        right = (overwrite and "NAD   " or "") .. "Spacje: " .. INDENT .. "   " .. lang .. (d.rom and "   tylko odczyt" or "")
        if W < 280 then right = (overwrite and "NAD  " or "") .. lang end
    end
    local mid, midErr = message, messageErr
    -- opis funkcji: wybranej podpowiedzi albo tej, w ktorej nawiasach stoi kursor
    if not mid and cfg.signatures and d and d.lang == "lua" and not d.settingsPage then
        local sig
        if ac and ac.items[ac.sel] then
            sig = hints.signature(ac.prefixBase .. ac.items[ac.sel].label)
        else
            local name = hints.callAt(d.lines[d.cy]:sub(1, d.cx - 1))
            sig = name and hints.signature(name)
        end
        if sig then mid = sig end
    end
    if not mid and d and d.err then
        mid, midErr = "Błąd w linii " .. d.err.line .. ": " .. d.err.msg, true
    end
    local lx = A:text(8, ty, left, TH.sub)
    local rw = A:width(right)
    A:text(W - 8 - rw, ty, right, TH.sub)
    if mid then
        local x = lx + 14
        local w = W - 8 - rw - 14 - x
        if w > 24 then
            if midErr then
                SF:disc(x, ty, 7, TH.danger, A.pal, TH.side)
                x, w = x + 11, w - 11
            end
            A:text(x, ty, A:fit(mid, w), midErr and TH.danger or TH.text)
        end
    end
end

-- Lista podpowiedzi pod kursorem
drawPopup = function(d)
    if not (ac and d) or d.settingsPage then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    local w = 70
    for _, it in ipairs(ac.items) do w = math.max(w, A:width(it.label) + 30) end
    w = math.min(w, 180, W - L.textX - 4)
    local n = math.min(#ac.items, AC_ROWS)
    local RH = 13
    local h = n * RH + 6
    local cx = L.textX + (d.cx - 1 - d.sx - ac.len) * CW - 4
    local cyTop = L.top + 1 + (d.cy - 1 - d.sy) * LH
    local x = math.max(L.textX - 4, math.min(cx, W - w - 4))
    local y = cyTop + LH + 2
    if y + h > L.statusY - 2 then y = cyTop - h - 2 end
    if y < L.top then y = L.top end
    ac.scroll = math.max(0, math.min(ac.scroll, #ac.items - n))
    if ac.sel <= ac.scroll then ac.scroll = ac.sel - 1 end
    if ac.sel > ac.scroll + n then ac.scroll = ac.sel - n end
    SF:shadow(x, y, w, h, 5, pal, 1.2)
    SF:box(x, y, w, h, 5, TH.menu, TH.menuBorder, pal)
    A.hb:add("acbg", x, y, w, h)
    for r = 1, n do
        local i = ac.scroll + r
        local it = ac.items[i]
        local yy = y + 3 + (r - 1) * RH
        local sel = i == ac.sel
        if sel then SF:rrect(x + 3, yy, w - 6, RH, 3, TH.menuSel, pal) end
        local mark = AC_MARK[it.kind] or " "
        local mc = ({ fn = PX.fn, kw = PX.kw, mod = PX.builtin, var = PX.const })[it.kind] or TH.sub
        A:text(x + 9, yy + 3, mark, sel and TH.menuSelText or mc, true)
        A:text(x + 21, yy + 3, A:fit(it.label, w - 28), sel and TH.menuSelText or TH.menuText)
        A.hb:add("acitem", x + 3, yy, w - 6, RH, i)
    end
    if #ac.items > n then SF:symbol("chevD", x + w - 12, y + h - 7, TH.sub) end
end

function UI.draw()
    UI.colors()
    UI.layout()
    local d = doc()
    if d and not d.settingsPage then
        clampCursor(d)
        ensureVisible(d)
    end
    A.S:fill(0, 0, W, H, A.TH.page)
    UI.drawMenuBar()
    UI.drawSide()
    UI.drawTabs()
    UI.drawBar()
    if d and d.settingsPage then drawSettings(d)
    elseif d then UI.drawEditor(d) else UI.drawWelcome() end
    UI.drawQuick()
    drawPopup(d)
    UI.drawStatus()
    if UI.drawOverlays then UI.drawOverlays() end
    updateTitle()
end
function A:draw() UI.draw() end

-- ---------------------------------------------------------------------
-- Polecenia
-- ---------------------------------------------------------------------
local function newFile()
    docs[#docs + 1] = newDoc(nil)
    current = #docs
end

local function nextTab()
    if #docs > 0 then current = current % #docs + 1 end
end

local function copy(d, cut)
    local t = selectedText(d)
    if not t then
        -- bez zaznaczenia: cala linia
        t = d.lines[d.cy] .. "\n"
        if cut and not readonly(d) then
            edit(d, "other", function()
                if #d.lines > 1 then table.remove(d.lines, d.cy) else d.lines[1] = "" end
                clampCursor(d)
            end)
        end
    elseif cut and not readonly(d) then
        edit(d, "other", function() deleteSelection(d) end)
    end
    setClip(t)
    say(cut and "Wycięto" or "Skopiowano")
end

local function paste(d, text)
    if not text or text == "" then return end
    text = text:gsub("\r", ""):gsub("\t", string.rep(" ", INDENT))
    edit(d, "other", function()
        if text:sub(-1) == "\n" and not d.anchor and not text:sub(1, -2):find("\n") then
            -- skopiowana cala linia: wklej nad biezaca
            table.insert(d.lines, d.cy, text:sub(1, -2))
            d.cy = d.cy + 1
        else
            insertText(d, text)
        end
    end)
end

local function tryQuit()
    local dirty = 0
    for _, d in ipairs(docs) do
        if d.modified then dirty = dirty + 1 end
    end
    if dirty == 0 then return true end
    if gui.cancelClose then gui.cancelClose() end
    local r = A:dialog {
        title = "Zapisać zmiany?",
        text = (dirty == 1 and "Jeden plik ma niezapisane zmiany." or ("Pliki z niezapisanymi zmianami: " .. dirty .. "."))
            .. " Zapisać przed zamknięciem?",
        buttons = { "Zapisz", "Odrzuć", "Anuluj" },
    }
    if r == 2 then return true end
    if r ~= 1 then return false end
    for i, d in ipairs(docs) do
        if d.modified then
            current = i
            if not save(d) then return false end
        end
    end
    return true
end

local CTRL = {}
CTRL[keys.s] = function(d) if d then save(d) end end
CTRL[keys.n] = function() newFile() end
CTRL[keys.o] = function() openBar("open") end
CTRL[keys.p] = function() openBar("quick") end
CTRL[keys.w] = function() if current then closeDoc(current) end end
CTRL[keys.b] = function() showSide = not showSide end
CTRL[keys.tab] = function() nextTab() end
CTRL[keys.f] = function(d) if d then if bar and bar.kind == "find" then closeBar() else openBar("find") end end end
CTRL[keys.h] = function(d) if d then openBar("replace") end end
CTRL[keys.g] = function(d) if d then openBar("line") end end
CTRL[keys.z] = function(d)
    if not d then return end
    if mods.shift then
        if not restore(d, d.redo, d.undo) then say("Nie ma czego ponowić") end
    elseif not restore(d, d.undo, d.redo) then say("Nie ma czego cofnąć") end
end
CTRL[keys.y] = function(d) if d and not restore(d, d.redo, d.undo) then say("Nie ma czego ponowić") end end
CTRL[keys.a] = function(d)
    if d then
        d.anchor = { 1, 1 }
        d.cy, d.cx = #d.lines, #d.lines[#d.lines] + 1
    end
end
CTRL[keys.c] = function(d) if d then copy(d, false) end end
CTRL[keys.x] = function(d) if d then copy(d, true) end end
CTRL[keys.v] = function(d)
    -- wklejenie z wlasnego schowka, chyba ze CraftOS przysle "paste"
    if d and os.clock() - lastPaste > 0.2 then pasteTimer = os.startTimer(0.1) end
end
CTRL[keys.d] = function(d)
    if d then edit(d, "other", function()
        local y1, y2 = selectedLines(d)
        for k = y2, y1, -1 do table.insert(d.lines, y2 + 1, d.lines[k]) end
        d.cy = d.cy + (y2 - y1 + 1)
        if d.anchor then d.anchor[2] = d.anchor[2] + (y2 - y1 + 1) end
    end) end
end
CTRL[keys.k] = function(d)
    if d then edit(d, "other", function()
        local y1, y2 = selectedLines(d)
        for _ = y1, y2 do
            if #d.lines > 1 then table.remove(d.lines, y1) else d.lines[1] = "" end
        end
        d.anchor = nil
        d.cy = math.min(y1, #d.lines)
        clampCursor(d)
    end) end
end
if keys.slash then CTRL[keys.slash] = function(d) if d then toggleComment(d) end end end

local MODKEYS = {
    [keys.leftCtrl] = "ctrl", [keys.rightCtrl] = "ctrl",
    [keys.leftShift] = "shift", [keys.rightShift] = "shift",
    [keys.leftAlt] = "alt", [keys.rightAlt] = "alt",
}

-- ---------------------------------------------------------------------
-- Podpowiedzi (uzupelnianie nazw)
-- ---------------------------------------------------------------------
local wordCache = { d = nil, at = -10, words = {} }

local function docWords(d)
    if wordCache.d ~= d or os.clock() - wordCache.at > 2 then
        wordCache = { d = d, at = os.clock(), words = hints.words(d.lines, d.cy) }
    end
    return wordCache.words
end

local function acClose() ac = nil end

-- Czy kursor stoi w napisie albo komentarzu (tam nie podpowiadamy).
local function inStringOrComment(d)
    local x = d.cx - 1
    if x < 1 then return false end
    for _, sp in ipairs((tokenizeFor(d.lang, d.lines[d.cy], stateAt(d, d.cy)))) do
        if (sp[3] == "str" or sp[3] == "com") and x >= sp[1] and x <= sp[2] then
            -- zaraz za zamknietym napisem mozna pisac dalej
            local line = d.lines[d.cy]
            local closed = sp[3] == "str" and x == sp[2] and sp[2] > sp[1]
                and line:sub(sp[2], sp[2]) == line:sub(sp[1], sp[1])
            if not closed then return true end
        end
    end
    return false
end

local function acUpdate(d, force)
    if not d or d.lang ~= "lua" or d.settingsPage or d.anchor or not (cfg.autocomplete or force) then
        ac = nil
        return
    end
    if inStringOrComment(d) then ac = nil return end
    local before = d.lines[d.cy]:sub(1, d.cx - 1)
    local expr = before:match("[%a_][%w_%.:]*$") or ""
    if expr == "" then ac = nil return end
    local items, len = hints.complete(before, _ENV, docWords(d))
    if #items == 0 then ac = nil return end
    local keep = ac and ac.items[ac.sel] and ac.items[ac.sel].label
    ac = { items = items, sel = 1, scroll = 0, len = len, prefixBase = expr:sub(1, #expr - len) }
    if keep then
        for i, it in ipairs(items) do if it.label == keep then ac.sel = i end end
    end
end

local function acAccept(d)
    local it = ac and ac.items[ac.sel]
    ac = nil
    if not (it and d) then return end
    edit(d, "type", function()
        if it.insert:sub(-1) == "(" and cfg.autoClose and d.lines[d.cy]:sub(d.cx, d.cx) ~= "(" then
            insertText(d, it.insert .. ")")
            d.cx = d.cx - 1
        else
            insertText(d, it.insert)
        end
    end)
    if it.kind == "mod" then acUpdate(d) end
end

-- ---------------------------------------------------------------------
-- Znaki specjalne (F7) - tablica 256 znakow czcionki CC (okienko nad
-- edytorem; klawisze i mysz trafiaja do niego, dopoki jest otwarte)
-- ---------------------------------------------------------------------
local charSel = 1
local NO_INSERT = { [0] = true, [10] = true, [13] = true }

local function insertChar(ch)
    local d = doc()
    if bar then
        barText(ch)
    elseif d and not d.settingsPage and not readonly(d) then
        edit(d, "type", function()
            deleteSelection(d)
            insertText(d, ch)
        end)
    end
end

local function openChars() UI.chars = { scroll = 0 } end

function UI.drawChars()
    local C = UI.chars
    if not C then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    local cw, chh = 8, 11
    local cols = (W >= 32 * cw + 24) and 32 or 16
    local total = 256 / cols
    local rows = math.max(2, math.min(total, math.floor((H - 8 - 50) / chh)))
    local w, h = cols * cw + 16, rows * chh + 50
    local x = math.floor((W - w) / 2)
    local y = math.max(2, math.min(L.top, math.floor((H - h) / 2)))
    local selRow = math.floor(charSel / cols)
    if selRow < C.scroll then C.scroll = selRow end
    if selRow >= C.scroll + rows then C.scroll = selRow - rows + 1 end
    C.scroll = math.max(0, math.min(C.scroll, total - rows))
    C.cols, C.rows = cols, rows
    SF:shadow(x, y, w, h, 6, pal, 1.4)
    SF:box(x, y, w, h, 6, TH.menu, TH.menuBorder, pal)
    A.hb:add("charsbg", x, y, w, h)
    A:text(x + 10, y + 7, "Znaki specjalne", TH.menuText, true)
    A:tool("charsclose", x + w - 24, y + 3, "close", nil, { w = 18, bg = TH.menu })
    local gx, gy = x + 8, y + 22
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local code = (C.scroll + r) * cols + c
            local cx, cy = gx + c * cw, gy + r * chh
            local on = code == charSel
            if on then SF:rrect(cx, cy, cw, chh, 2, TH.menuSel, pal, TH.menu) end
            if not NO_INSERT[code] then glyph(cx + 1, cy + 1, code, on and TH.menuSelText or TH.menuText) end
            A.hb:add("char", cx, cy, cw, chh, code)
        end
    end
    local info = NO_INSERT[charSel] and ("Znak " .. charSel .. " (nie do wstawienia)") or ("Znak " .. charSel .. "   \\" .. charSel)
    local iy = gy + rows * chh + 8
    local ix = A:text(x + 10, iy, info, TH.sub)
    if not NO_INSERT[charSel] then glyph(ix + 6, iy - 1, charSel, TH.menuText) end
    local hint = "Enter lub klik - wstaw"
    if A:width(hint) + ix + 30 < x + w - 10 then A:text(x + w - 10 - A:width(hint), iy, hint, TH.sub) end
end

-- Zdarzenie dla okienka znakow; true = obsluzone.
function UI.charsEvent(ev)
    local C = UI.chars
    if not C then return false end
    local name = ev[1]
    local cols = C.cols or 32
    if name == "key" then
        local k = ev[2]
        if MODKEYS[k] then return false end
        if k == keys.left then charSel = (charSel - 1) % 256
        elseif k == keys.right then charSel = (charSel + 1) % 256
        elseif k == keys.up then charSel = (charSel - cols) % 256
        elseif k == keys.down then charSel = (charSel + cols) % 256
        elseif k == keys.enter or k == keys.numPadEnter then
            if not NO_INSERT[charSel] then insertChar(string.char(charSel)) end
        elseif k == keys.f7 or k == keys.backspace or k == keys.tab then
            UI.chars = nil
        end
        return true
    elseif name == "char" or name == "paste" then
        return true
    elseif name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        local id = z and z.id
        if id == "char" then
            charSel = z.data
            if not NO_INSERT[charSel] then insertChar(string.char(charSel)) end
        elseif id == "charsclose" or id ~= "charsbg" then
            UI.chars = nil
        end
        return true
    elseif name == "mouse_scroll" then
        C.scroll = math.max(0, C.scroll + ev[2])
        charSel = (charSel + ev[2] * cols) % 256
        return true
    elseif name == "mouse_drag" or name == "mouse_up" then
        return true
    end
    return false
end

-- ---------------------------------------------------------------------
-- Strona ustawien (karta "Ustawienia", Ctrl+,)
-- ---------------------------------------------------------------------
local OPTIONS = {
    { "autocomplete", "Podpowiedzi w trakcie pisania (Tab)" },
    { "signatures", "Opis funkcji na pasku stanu" },
    { "autoClose", "Domykanie nawiasów i cudzysłowów" },
    { "lineHighlight", "Podświetlanie bieżącej linii" },
    { "blockCursor", "Kursor blokowy (jak w Consult)" },
    { "menuBar", "Pasek menu u góry" },
    { "wrapCursor", "Strzałki przechodzą do sąsiedniej linii" },
}

local function colorName(c)
    for _, n in ipairs(COLOR_NAMES) do if colors[n] == c then return n end end
    return "?"
end

local function applyCfg()
    saveCfg()
    loadScheme()
    for _, d in ipairs(docs) do invalidate(d, 1) end
end

local function openSettings()
    for i, d in ipairs(docs) do
        if d.settingsPage then current = i return end
    end
    local d = newDoc(nil, { "" })
    d.name, d.settingsPage, d.lang = "Ustawienia", true, "text"
    docs[#docs + 1] = d
    current = #docs
end

local function settingsRows()
    local rows = {}
    local function add(r) rows[#rows + 1] = r end
    add { kind = "title", text = "Ustawienia edytora Code" }
    add { kind = "blank" }
    add { kind = "scheme" }
    add { kind = "blank" }
    add { kind = "head", text = "Kolory (klik - zmien)" }
    for _, c in ipairs(COLOR_KEYS) do add { kind = "color", key = c[1], label = c[2], sample = c[3] } end
    add { kind = "blank" }
    add { kind = "head", text = "Opcje" }
    for _, o in ipairs(OPTIONS) do add { kind = "option", key = o[1], label = o[2] } end
    add { kind = "tab" }
    add { kind = "blank" }
    add { kind = "buttons" }
    add { kind = "note", text = "Plik: ~/" .. CFG_PATH:sub(#fs.combine(home, "") + 2) }
    return rows
end

-- kolory do zmiany na stronie ustawien (pasek stanu ma kolory systemu)
UI.COLOR_ROWS = {}
for _, c in ipairs(COLOR_KEYS) do
    if c[1] ~= "status" then UI.COLOR_ROWS[#UI.COLOR_ROWS + 1] = c end
end

-- Strona ustawien w stylu aplikacji Ustawienia (karty z wierszami).
-- d.sy - przewiniecie w pikselach.
drawSettings = function(d)
    local SF, TH, pal, hb = A.S, A.TH, A.pal, A.hb
    local x0, top = L.edX, L.top
    local aw, ah = W - L.edX, L.statusY - L.top
    local z0 = #hb.zones
    SF:fill(x0, top, aw, ah, TH.page)
    local old = SF:clip(x0, top, aw, ah)
    local cw = math.min(aw - 24, 320)
    local cx = x0 + math.floor((aw - cw) / 2)
    local RH = 22
    local y = top + 10 - d.sy
    A:text(cx + 4, y, "Ustawienia edytora", TH.text, true)
    y = y + 18
    local function section(title, n)
        A:text(cx + 6, y, pui.upper(title), TH.head)
        y = y + 11
        SF:rrect(cx, y, cw, n * RH, 6, TH.card, pal, TH.page)
        local y0 = y
        y = y + n * RH + 12
        return y0
    end
    local function line(yy) SF:fill(cx + 10, yy, cw - 10, 1, TH.sep) end

    -- schemat kolorow
    local y0 = section("Schemat kolorów", 1)
    A:text(cx + 10, y0 + 8, "Schemat", TH.text)
    local pw = math.min(150, cw - 80)
    A:popup("schemepop", cx + cw - 10 - pw, y0 + 4, pw, SCHEME_LABEL[cfg.scheme] or cfg.scheme, TH.card)

    -- kolory skladni
    y0 = section("Kolory - kliknij, aby zmienić", #UI.COLOR_ROWS)
    local showSample = cw >= 240
    for i, c in ipairs(UI.COLOR_ROWS) do
        local yy = y0 + (i - 1) * RH
        if i > 1 then line(yy) end
        local key = c[1]
        A:text(cx + 10, yy + 8, c[2], TH.text)
        local custom = cfg.colors[key] ~= nil
        local name = (COLOR_PL[colorName(S[key])] or "?") .. (custom and " *" or "")
        local nw = A:width(name)
        local nx = cx + cw - 10 - nw
        A:text(nx, yy + 8, name, TH.sub)
        local dx = nx - 15
        SF:disc(dx, yy + 6, 11, pal:mix(PX[key], TH.text, 0.25), pal, TH.card)
        SF:disc(dx + 1, yy + 7, 9, PX[key], pal)
        if showSample then
            local sw = 56
            local sx = dx - 8 - sw
            local fgc, bgc = PX[key], PX.bg
            if key == "bg" or key == "line" then fgc, bgc = PX.fg, PX[key]
            elseif key == "sel" then fgc, bgc = PX.selFg, PX[key] end
            SF:box(sx, yy + 4, sw, 14, 3, bgc, TH.cardBorder, pal, TH.card)
            local sample = c[3]:sub(1, 8)
            UI.ccText(sx + math.floor((sw - #sample * CW) / 2), yy + 7, sample, fgc)
        end
        hb:add("set", cx, yy, cw, RH, { kind = "color", key = key }, "col_" .. key)
    end

    -- opcje
    y0 = section("Opcje", #OPTIONS)
    for i, o in ipairs(OPTIONS) do
        local yy = y0 + (i - 1) * RH
        if i > 1 then line(yy) end
        A:text(cx + 10, yy + 8, A:fit(o[2], cw - 50), TH.text)
        A:switch("opt_" .. o[1], cx + cw - 34, yy + 4, cfg[o[1]], TH.card)
        hb:add("set", cx, yy, cw, RH, { kind = "option", key = o[1] }, "opt_" .. o[1])
    end

    -- wciecie
    y0 = section("Wcięcie", 1)
    A:text(cx + 10, y0 + 8, "Spacje na poziom", TH.text)
    local segs = { { id = "ind2", label = "2" }, { id = "ind4", label = "4" }, { id = "ind8", label = "8" } }
    local sw = A:segWidth(segs)
    A:segmented(cx + cw - 10 - sw, y0 + 4, segs, "ind" .. cfg.tabSize, TH.card)

    -- przyciski i plik ustawien
    local bx = cx
    bx = bx + A:button("set", bx, y, "Edytuj jako plik", nil, nil, { bg = TH.page, data = { kind = "editfile" }, key = "set_edit" }) + 6
    A:button("set", bx, y, "Przywróć domyślne", nil, nil, { bg = TH.page, data = { kind = "reset" }, key = "set_reset" })
    y = y + 24
    A:text(cx + 4, y, A:fit("Plik: ~/" .. CFG_PATH:sub(#fs.combine(home, "") + 2), cw - 8), TH.sub)
    y = y + 16
    SF:unclip(old)
    -- strefy klikniec tylko w widocznej czesci strony
    for k = #hb.zones, z0 + 1, -1 do
        local z = hb.zones[k]
        local y1, y2 = math.max(z.y, top), math.min(z.y + z.h, L.statusY)
        if y2 <= y1 then table.remove(hb.zones, k) else z.y, z.h = y1, y2 - y1 end
    end
    local total = y + d.sy - top
    d.settingsH = total
    if d.sy > math.max(0, total - ah) then d.sy = math.max(0, total - ah) end
    A:scrollbar("setscroll", W - 5, top, ah, total, ah, d.sy)
end

-- Okienko wyboru koloru (16 kolek CC i "Domyslny").
function UI.drawPicker()
    local p = UI.picker
    if not p then return end
    local SF, TH, pal = A.S, A.TH, A.pal
    local cols, ds, step = 8, 14, 18
    local w, h = cols * step + 12, 2 * step + 38
    local x = math.max(4, math.min(p.x, W - w - 4))
    local y = p.y
    if y + h > H - 4 then y = math.max(4, p.y - h - 28) end
    SF:shadow(x, y, w, h, 6, pal, 1.3)
    SF:box(x, y, w, h, 6, TH.menu, TH.menuBorder, pal)
    A.hb:add("pickbg", x, y, w, h)
    local cur = S[p.key]
    local label = COLOR_PL[colorName(cur)] or ""
    for i, n in ipairs(COLOR_NAMES) do
        local cx = x + 8 + ((i - 1) % cols) * step
        local cy = y + 8 + math.floor((i - 1) / cols) * step
        local ci = pal:color(pui.SYSTEM[i - 1])
        if colors[n] == cur then
            SF:disc(cx - 2, cy - 2, ds + 4, TH.accent, pal, TH.menu)
            SF:disc(cx - 1, cy - 1, ds + 2, TH.menu, pal, TH.accent)
        elseif A.hover == "pick" .. i then
            SF:disc(cx - 2, cy - 2, ds + 4, TH.toolOn, pal, TH.menu)
            SF:disc(cx - 1, cy - 1, ds + 2, TH.menu, pal, TH.toolOn)
            label = COLOR_PL[n]
        end
        SF:disc(cx, cy, ds, pal:mix(ci, TH.text, 0.2), pal, TH.menu)
        SF:disc(cx + 1, cy + 1, ds - 2, ci, pal)
        A.hb:add("pick", cx - 2, cy - 2, step, step, n, "pick" .. i)
    end
    local by = y + 8 + 2 * step + 4
    local bw = A:width("Domyślny") + 16
    A:text(x + 9, by + 4, A:fit(label, w - bw - 24), TH.sub)
    A:button("pickdef", x + w - 8 - bw, by, "Domyślny", nil, bw, { bg = TH.menu, disabled = cfg.colors[p.key] == nil })
end

function UI.drawOverlays()
    UI.drawChars()
    UI.drawPicker()
end

-- Zdarzenie dla okienka kolorow; true = obsluzone.
function UI.pickerEvent(ev)
    local p = UI.picker
    if not p then return false end
    local name = ev[1]
    if name == "key" then
        if MODKEYS[ev[2]] then return false end
        if ev[2] == keys.backspace or ev[2] == keys.tab or ev[2] == keys.enter then UI.picker = nil end
        return true
    elseif name == "char" or name == "paste" or name == "mouse_drag" or name == "mouse_up" or name == "mouse_scroll" then
        return true
    elseif name == "mouse_click" then
        local z = A.hb:test(ev[3], ev[4])
        local id = z and z.id
        if id == "pick" then
            cfg.colors[p.key] = z.data
            if p.key == "line" then cfg.lineHighlight = true end
            applyCfg()
            UI.picker = nil
        elseif id == "pickdef" then
            cfg.colors[p.key] = nil
            applyCfg()
            UI.picker = nil
        elseif id ~= "pickbg" then
            UI.picker = nil
        end
        return true
    end
    return false
end

local function settingsClick(data, x, y)
    if data.kind == "scheme" then
        local idx = 1
        for i, n in ipairs(SCHEME_ORDER) do if n == cfg.scheme then idx = i end end
        idx = (idx - 1 + data.dir) % #SCHEME_ORDER + 1
        cfg.scheme = SCHEME_ORDER[idx]
        cfg.colors = {}       -- nowy schemat bez wczesniejszych zmian
        applyCfg()
        say("Schemat: " .. SCHEME_LABEL[cfg.scheme])
    elseif data.kind == "schemeMenu" then
        local items = {}
        for i, n in ipairs(SCHEME_ORDER) do items[i] = { label = SCHEME_LABEL[n], checked = cfg.scheme == n } end
        local c = A:menu(x, y, items)
        if c and SCHEME_ORDER[c] ~= cfg.scheme then
            cfg.scheme = SCHEME_ORDER[c]
            cfg.colors = {}
            applyCfg()
            say("Schemat: " .. SCHEME_LABEL[cfg.scheme])
        end
    elseif data.kind == "color" then
        UI.picker = { key = data.key, x = x - 70, y = y + 12 }
    elseif data.kind == "option" then
        cfg[data.key] = not cfg[data.key]
        applyCfg()
    elseif data.kind == "tab" then
        cfg.tabSize = data.n
        applyCfg()
    elseif data.kind == "editfile" then
        saveCfg()
        openFile(CFG_PATH)
        say("Zapisz plik (Ctrl+S), aby wczytać zmiany")
    elseif data.kind == "reset" then
        for k, v in pairs(DEFAULTS) do cfg[k] = v end
        cfg.colors = {}
        applyCfg()
        say("Przywrócono domyślne ustawienia")
    end
end

-- ---------------------------------------------------------------------
-- Pasek menu: Plik, Edycja, Szukaj, Widok, Uruchom, Pomoc
-- ---------------------------------------------------------------------
local quitRequested = false

local function openTerminal()
    local d = doc()
    local dir = (d and d.path) and fs.getDir(d.path) or workspace
    gui.open("terminal", "/" .. dir)
    say("Terminal: /" .. dir)
end

local function saveAll()
    local n = 0
    for _, d in ipairs(docs) do
        if d.modified and d.path then
            if save(d) then n = n + 1 end
        end
    end
    say("Zapisano plików: " .. n)
end

local function about()
    A:dialog {
        title = "Code " .. VERSION,
        text = "Edytor kodu Iskra OS. Łączy Kod (karty, drzewo plików, "
            .. "szukanie, cofanie) z pomysłami z edytora Consult (sammyforreal): pasek menu, "
            .. "podpowiedzi z API, znaki specjalne, własne kolory.",
        buttons = { "OK" },
    }
end

local function menuItems(i)
    local d = doc()
    local nod = d == nil or d.settingsPage
    if i == 1 then
        return {
            { "Nowy plik", "Ctrl+N", newFile },
            { "Otwórz...", "Ctrl+O", function() openBar("open") end },
            { "Szybko otwórz...", "Ctrl+P", function() openBar("quick") end },
            "-",
            { "Zapisz", "Ctrl+S", function() save(d) end, nod },
            { "Zapisz jako...", "", function() openBar("saveas") end, nod },
            { "Zapisz wszystko", "", saveAll },
            "-",
            { "Zamknij kartę", "Ctrl+W", function() closeDoc(current) end, current == nil },
            { "Zakończ", "", function() quitRequested = true end },
        }
    elseif i == 2 then
        return {
            { "Cofnij", "Ctrl+Z", function() CTRL[keys.z](d) end, nod },
            { "Ponów", "Ctrl+Y", function() CTRL[keys.y](d) end, nod },
            "-",
            { "Wytnij", "Ctrl+X", function() copy(d, true) end, nod },
            { "Kopiuj", "Ctrl+C", function() copy(d, false) end, nod },
            { "Wklej", "Ctrl+V", function() paste(d, getClip()) end, nod },
            { "Zaznacz wszystko", "Ctrl+A", function() CTRL[keys.a](d) end, nod },
            "-",
            { "Duplikuj linię", "Ctrl+D", function() CTRL[keys.d](d) end, nod },
            { "Usuń linię", "Ctrl+K", function() CTRL[keys.k](d) end, nod },
            { "Komentarz", "Ctrl+/", function() toggleComment(d) end, nod },
            "-",
            { "Znaki specjalne...", "F7", openChars },
            { "Nadpisywanie", "Ins", function() overwrite = not overwrite end, false, overwrite },
        }
    elseif i == 3 then
        return {
            { "Szukaj...", "Ctrl+F", function() openBar("find") end, nod },
            { "Zamień...", "Ctrl+H", function() openBar("replace") end, nod },
            { "Idź do linii...", "Ctrl+G", function() openBar("line") end, nod },
            "-",
            { "Następna karta", "Ctrl+Tab", nextTab, #docs < 2 },
        }
    elseif i == 4 then
        local function toggle(key) return function() cfg[key] = not cfg[key]; applyCfg() end end
        return {
            { "Pasek boczny", "Ctrl+B", function() showSide = not showSide end, false, showSide },
            { "Pasek menu", "", toggle("menuBar"), false, cfg.menuBar },
            { "Podpowiedzi", "", toggle("autocomplete"), false, cfg.autocomplete },
            { "Opisy funkcji", "", toggle("signatures"), false, cfg.signatures },
            { "Bieżąca linia", "", toggle("lineHighlight"), false, cfg.lineHighlight },
            "-",
            { "Schemat: " .. (SCHEME_LABEL[cfg.scheme] or "?"), "", function()
                settingsClick({ kind = "scheme", dir = 1 })
            end },
            { "Ustawienia...", "Ctrl+,", openSettings },
        }
    elseif i == 5 then
        return {
            { "Uruchom", "F5", function() run(d) end, nod },
            { "Terminal w folderze", "F4", openTerminal },
            { "Sprawdź składnię", "", function()
                check(d)
                if d and d.err then say("Błąd w linii " .. d.err.line .. ": " .. d.err.msg, true)
                else say("Składnia poprawna") end
            end, nod or (d and not hasSyntax(d.lang)) },
        }
    else
        return {
            { "Skróty klawiszowe", "F1", showHelp },
            { "O programie...", "", about },
        }
    end
end

local function firstEnabled(items, from, dir)
    local n = #items
    local i = from
    for _ = 1, n do
        i = (i - 1) % n + 1
        local it = items[i]
        if type(it) == "table" and not it[4] then return i end
        i = i + dir
    end
    return nil
end

-- Rozwijane menu paska (lewo/prawo - sasiednie menu, gora/dol, Enter,
-- mysz). byKey - otwarte klawiszem (pierwsza pozycja zaznaczona).
-- Akcja uruchamia sie po zamknieciu menu.
local function openMenu(i, byKey)
    while i do
        menuOpen = i
        A:refresh()
        local items = menuItems(i)
        local list = {}
        for k, it in ipairs(items) do
            if it == "-" then
                list[k] = "-"
            else
                list[k] = { label = it[1], hint = (it[2] ~= "" and it[2]) or nil, disabled = it[4] and true or nil,
                    checked = it[5] and true or nil }
            end
        end
        -- pod tytulem na pasku menu albo pod przyciskiem menu (bez paska)
        local x, y = UI.menuTitleRect(i), L.menuH + 1
        if not cfg.menuBar then x, y = W - 22, L.tabY + UI.TAB_H end
        local c = A:menu(x, y, list, { nav = true, sel = byKey and firstEnabled(items, 1, 1) or nil })
        if c == "prev" or c == "next" then
            i = (i - 1 + (c == "prev" and -1 or 1)) % #UI.MENU_NAMES + 1
            byKey = true
        else
            menuOpen = nil
            local it = c and items[c]
            if type(it) == "table" and not it[4] then it[3]() end
            return
        end
    end
end

local function onKey(k)
    local m = MODKEYS[k]
    if m then
        mods[m] = true
        return
    end
    local d = doc()
    if k == keys.f1 then showHelp() return end
    if k == keys.f5 then if d and not d.settingsPage then run(d) end return end
    if k == keys.f4 then openTerminal() return end
    if k == keys.f7 then openChars() return end
    if k == keys.f10 then openMenu(1, true) return end
    if mods.ctrl and k == keys.comma then openSettings() return end
    if mods.ctrl and k == keys.space then
        if d then acUpdate(d, true) end
        if not ac then say("Brak podpowiedzi") end
        return
    end
    if k == keys.insert then
        overwrite = not overwrite
        say(overwrite and "Tryb nadpisywania" or "Tryb wstawiania")
        return
    end
    if mods.ctrl and CTRL[k] then
        acClose()
        CTRL[k](d)
        if d then ensureVisible(d) end
        return
    end
    if bar then
        barKey(k)
        return
    end
    if not d then return end
    if d.settingsPage then
        if k == keys.up or k == keys.pageUp then d.sy = math.max(0, d.sy - (k == keys.up and 22 or 110))
        elseif k == keys.down or k == keys.pageDown then d.sy = d.sy + (k == keys.down and 22 or 110) end
        return
    end
    message = nil
    -- lista podpowiedzi: gora/dol wybiera, Tab wstawia
    if ac then
        if k == keys.up or k == keys.down or k == keys.pageUp or k == keys.pageDown then
            local step = (k == keys.up or k == keys.down) and 1 or AC_ROWS
            if k == keys.up or k == keys.pageUp then step = -step end
            ac.sel = (ac.sel - 1 + step) % #ac.items + 1
            return
        elseif k == keys.tab then
            acAccept(d)
            ensureVisible(d)
            return
        elseif k ~= keys.backspace then
            acClose()
        end
    end
    if mods.alt and (k == keys.up or k == keys.down) then
        moveLine(d, k == keys.up and -1 or 1)
    elseif k == keys.left or k == keys.right or k == keys.up or k == keys.down or k == keys.home
        or k == keys["end"] or k == keys.pageUp or k == keys.pageDown then
        move(d, k)
    elseif k == keys.enter or k == keys.numPadEnter then
        newline(d)
    elseif k == keys.backspace then
        local open = ac ~= nil
        backspace(d)
        if open then acUpdate(d) end
    elseif k == keys.delete then
        delete(d)
    elseif k == keys.tab then
        local y1, _, y2 = selRange(d)
        if mods.shift or (y1 and y1 ~= y2) then
            indentLines(d, mods.shift and -1 or 1)
        else
            edit(d, "type", function()
                deleteSelection(d)
                insertText(d, string.rep(" ", INDENT - (d.cx - 1) % INDENT))
            end)
        end
    end
    ensureVisible(d)
end

local function onChar(c)
    mods.ctrl = false -- znak oznacza, ze Ctrl nie jest wcisniety
    if bar then
        barText(c)
        return
    end
    local d = doc()
    if not d or d.settingsPage then return end
    message = nil
    typeChar(d, c)
    if c:match("[%w_%.:]") then acUpdate(d) else acClose() end
    ensureVisible(d)
end

-- ---------------------------------------------------------------------
-- Mysz (wspolrzedne w pikselach okna)
-- ---------------------------------------------------------------------
function UI.posAt(d, x, y)
    local line = math.max(1, math.min(#d.lines, d.sy + math.floor((y - L.top - 1) / LH) + 1))
    local col = math.max(1, math.min(#d.lines[line] + 1, d.sx + math.floor((x - L.textX + CW / 2) / CW) + 1))
    return col, line
end

function UI.inEditor(x, y)
    return x >= L.edX + L.gutterW and y >= L.top and y < L.statusY
end

-- pozycja w polu paska dla klikniecia w x
function UI.fieldPos(f, x)
    local rel = x - ((f.px or 0) + 6) + (f.off or 0)
    local best, bd = 1, math.huge
    for p = 1, #f.text + 1 do
        local before = f.text:sub(1, p - 1)
        local cx = before == "" and 0 or F:width(before) + 1
        local dd = math.abs(cx - rel)
        if dd < bd then best, bd = p, dd end
    end
    return best
end

function UI.editorMenu(d, x, y)
    local hasSel = selRange(d) ~= nil
    local ro = (d.rom or d.help) and true or nil
    local c = A:menu(x, y, {
        { label = "Wytnij", hint = "Ctrl+X", disabled = ro },
        { label = "Kopiuj", hint = "Ctrl+C" },
        { label = "Wklej", hint = "Ctrl+V", disabled = ro },
        "-",
        { label = "Zaznacz wszystko", hint = "Ctrl+A" },
        { label = "Komentarz", hint = "Ctrl+/", disabled = ro },
        "-",
        { label = hasSel and "Szukaj zaznaczenia" or "Szukaj...", hint = "Ctrl+F" },
        { label = "Idź do linii...", hint = "Ctrl+G" },
    })
    if c == 1 then copy(d, true)
    elseif c == 2 then copy(d, false)
    elseif c == 3 then paste(d, getClip())
    elseif c == 5 then CTRL[keys.a](d)
    elseif c == 6 then toggleComment(d)
    elseif c == 8 then openBar("find")
    elseif c == 9 then openBar("line") end
end

function UI.onClick(button, x, y)
    local z = A.hb:test(x, y)
    local id, data = z and z.id, z and z.data
    local d = doc()
    UI.dragScroll = nil
    if id == "tab" then
        if button == 1 then current = data end
        return
    elseif id == "tabclose" then
        closeDoc(data)
        return
    elseif id == "menu" then
        openMenu(1)
        return
    elseif id == "menubar" then
        openMenu(data)
        return
    elseif id == "acitem" then
        if ac then
            ac.sel = data
            acAccept(d)
        end
        return
    elseif id == "acbg" or id == "quickbg" then
        return
    elseif id == "set" then
        settingsClick(data, x, y)
        return
    elseif id == "schemepop" then
        settingsClick({ kind = "schemeMenu" }, z.x, z.y + z.h + 2)
        return
    elseif id == "ind2" or id == "ind4" or id == "ind8" then
        settingsClick({ kind = "tab", n = tonumber(id:sub(4)) }, x, y)
        return
    elseif id == "barclose" then
        closeBar()
        return
    elseif id == "barnext" or id == "barprev" then
        if d then gotoMatch(d, id == "barnext" and 1 or -1) end
        return
    elseif id == "repone" then
        if d then replaceOne(d) end
        return
    elseif id == "repall" then
        if d then replaceAll(d) end
        return
    elseif id == "field" then
        bar.active = data
        local f = bar.fields[data]
        f.pos = UI.fieldPos(f, x)
        return
    elseif id == "quickitem" then
        bar.sel = data
        submitBar()
        return
    elseif id == "item" then
        if button == 2 then
            sideMenu(data, x, y)
        elseif data.dir then
            tree.expanded[data.path] = not tree.expanded[data.path]
            tree.dirty = true
        else
            openFile(data.path)
            local nd = doc()
            if nd then check(nd) end
        end
        return
    elseif id == "sidemore" then
        sideMenu(nil, z.x, z.y + z.h + 2)
        return
    elseif id == "sidehead" or id == "sideempty" then
        if button == 2 then sideMenu(nil, x, y) end
        return
    elseif id == "sidescroll" then
        UI.dragScroll = z
        tree.scroll = math.floor(A:scrollTo(z, y) / UI.ROW + 0.5)
        return
    elseif id == "setscroll" then
        UI.dragScroll = z
        if d then d.sy = A:scrollTo(z, y) end
        return
    elseif id == "edscroll" then
        UI.dragScroll = z
        if d then
            d.sy = math.floor(A:scrollTo(z, y) / LH + 0.5)
            if d.cy - 1 < d.sy then d.cy = d.sy + 1 end
            if d.cy > d.sy + L.rows then d.cy = d.sy + L.rows end
            d.cx = math.min(d.cx, #d.lines[d.cy] + 1)
        end
        return
    end
    if bar and bar.kind == "quick" then closeBar() end
    acClose()
    if not d or d.settingsPage then return end
    if id == "gutter" and data and d.lines[data] then
        -- klik w numer linii: zaznacz cala linie
        d.anchor = { 1, data }
        if data < #d.lines then d.cy, d.cx = data + 1, 1 else d.cy, d.cx = data, #d.lines[data] + 1 end
        dragging = false
        return
    end
    if not UI.inEditor(x, y) then return end
    local cx, cy = UI.posAt(d, x, y)
    if button == 2 then
        local y1, x1, y2, x2 = selRange(d)
        local inside = y1 and (cy > y1 or (cy == y1 and cx >= x1)) and (cy < y2 or (cy == y2 and cx <= x2))
        if not inside then
            d.anchor = nil
            d.cx, d.cy = cx, cy
        end
        A:refresh()
        UI.editorMenu(d, x, y)
        return
    end
    local t = os.epoch("utc")
    if lastClick.x == cx and lastClick.y == cy and t - lastClick.t < 450 then
        -- dwuklik: zaznacz slowo
        local line = d.lines[cy]
        local a, b = cx, cx
        while a > 1 and isWord(line:sub(a - 1, a - 1)) do a = a - 1 end
        while b <= #line and isWord(line:sub(b, b)) do b = b + 1 end
        d.anchor = { a, cy }
        d.cx, d.cy = b, cy
        lastClick.t = 0
        dragging = false
        return
    end
    lastClick = { x = cx, y = cy, t = t }
    if mods.shift then
        d.anchor = d.anchor or { d.cx, d.cy }
    else
        d.anchor = { cx, cy }
    end
    d.cx, d.cy, d.wantX = cx, cy, nil
    dragging = true
end

function UI.onDrag(x, y)
    local d = doc()
    local z = UI.dragScroll
    if z then
        if z.id == "sidescroll" then
            tree.scroll = math.floor(A:scrollTo(z, y) / UI.ROW + 0.5)
        elseif d and z.id == "setscroll" then
            d.sy = A:scrollTo(z, y)
        elseif d and z.id == "edscroll" then
            d.sy = math.floor(A:scrollTo(z, y) / LH + 0.5)
            if d.cy - 1 < d.sy then d.cy = d.sy + 1 end
            if d.cy > d.sy + L.rows then d.cy = math.min(#d.lines, d.sy + L.rows) end
            d.cx = math.min(d.cx, #d.lines[d.cy] + 1)
        end
        return
    end
    if not (d and dragging) then return end
    -- przeciaganie poza edytor przewija
    if y < L.top and d.sy > 0 then d.sy = d.sy - 1 end
    if y >= L.statusY and d.sy + L.rows < #d.lines then d.sy = d.sy + 1 end
    local cx, cy = UI.posAt(d, math.max(L.textX, x), math.max(L.top, math.min(L.statusY - 1, y)))
    d.cx, d.cy = cx, cy
end

function UI.onScroll(dir, x, y)
    if x < L.sideW and y >= L.tabY then
        tree.scroll = math.max(0, tree.scroll + dir * 2)
        return
    end
    if UI.chars then return end
    local d = doc()
    if not d then return end
    if d.settingsPage then
        d.sy = math.max(0, d.sy + dir * 22)
        return
    end
    if ac then
        ac.sel = math.max(1, math.min(#ac.items, ac.sel + dir))
        return
    end
    d.sy = math.max(0, math.min(#d.lines - 1, d.sy + dir * 3))
    -- kursor zostaje na miejscu; jesli wyszedl poza widok, przesuwamy go
    if d.cy - 1 < d.sy then d.cy = d.sy + 1 end
    if d.cy > d.sy + L.rows then d.cy = d.sy + L.rows end
    d.cx = math.min(d.cx, #d.lines[d.cy] + 1)
end

-- ---------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------
if args[1] then
    local path = args[1]
    if path:sub(1, 1) ~= "/" then path = fs.combine(shell.dir(), path) end
    path = fs.combine(path, "")
    if fs.isDir(path) then
        workspace = path
    else
        workspace = fs.getDir(path)
        openFile(path)
        local d = doc()
        if d then check(d) end
    end
end
if not fs.isDir(workspace) then workspace = fs.combine(home, "") end

if not cfgOk then say(cfgErr, true) end

-- motyw systemu: paleta okna od nowa (kolory schematu licza sie w draw)
function A:onTheme() loadScheme() end

-- zdarzenia w czasie menu i okien dialogowych (sprawdzanie skladni)
function A:onModalEvent(ev)
    if ev[1] == "timer" and ev[2] == checkTimer then
        checkTimer = nil
        check(doc())
        return true
    elseif ev[1] == "key_up" then
        local m = MODKEYS[ev[2]]
        if m then mods[m] = false end
    end
end

function UI.startBlink()
    UI.blink = true
    if UI.blinkTimer then os.cancelTimer(UI.blinkTimer) end
    UI.blinkTimer = os.startTimer(0.5)
end

UI.INPUT = { key = true, char = true, paste = true, mouse_click = true, mouse_drag = true, mouse_scroll = true }
UI.startBlink()
A:refresh()
while true do
    if quitRequested then
        quitRequested = false
        if tryQuit() then break end
        A:refresh()
    end
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    local dirty, consumed = A:handle(ev)
    if UI.INPUT[name] then
        UI.startBlink()
        dirty = true
    end
    if name == "terminate" then
        if tryQuit() then break end
        dirty = true
    elseif consumed then
        -- obsluzone przez szkielet aplikacji
    elseif UI.chars and UI.charsEvent(ev) then
        -- okienko znakow
    elseif UI.picker and UI.pickerEvent(ev) then
        -- okienko kolorow
    elseif name == "key" then
        onKey(ev[2])
    elseif name == "key_up" then
        local m = MODKEYS[ev[2]]
        if m then mods[m] = false end
    elseif name == "char" then
        onChar(ev[2])
    elseif name == "paste" then
        lastPaste = os.clock()
        pasteTimer = nil
        if bar then barText(ev[2]) elseif doc() then paste(doc(), ev[2]) end
        acClose()
    elseif name == "mouse_click" then
        UI.onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_drag" then
        UI.onDrag(ev[3], ev[4])
    elseif name == "mouse_up" then
        dragging = false
        UI.dragScroll = nil
        local d = doc()
        if d and d.anchor and d.anchor[1] == d.cx and d.anchor[2] == d.cy then d.anchor = nil end
        dirty = true
    elseif name == "mouse_scroll" then
        UI.onScroll(ev[2], ev[3], ev[4])
    elseif name == "timer" then
        if ev[2] == UI.blinkTimer then
            UI.blink = not UI.blink
            UI.blinkTimer = os.startTimer(0.5)
            dirty = A.focused
        elseif ev[2] == checkTimer then
            checkTimer = nil
            check(doc())
            dirty = true
        elseif ev[2] == pasteTimer then
            pasteTimer = nil
            if doc() then paste(doc(), getClip()) end
            dirty = true
        end
    elseif name == "iskra_focus" then
        if not ev[2] then mods.ctrl, mods.shift, mods.alt = false, false, false end
        tree.dirty = true
    end
    if dirty then A:refresh() end
end
