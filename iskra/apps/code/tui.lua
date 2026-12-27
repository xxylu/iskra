--[[
  Iskra OS - Code: edytor kodu (Kod w stylu VS Code + pomysly z Consult)
  (wersja tekstowa - bez trybu graficznego)
  Uzycie: code [plik | folder]

  * kolorowanie skladni Lua i C/C++ (.cpp, .c, .h: slowa kluczowe i typy,
    napisy, komentarze, liczby, #include, biblioteka standardowa, funkcje),
    numery linii, podswietlanie pary nawiasow i biezacej linii
  * schematy kolorow (Jasny, Ciemny, Consult, DOS, Monokai, Papier) i wlasne
    kolory dla kazdego rodzaju tekstu - Widok > Ustawienia (Ctrl+,)
  * podpowiedzi: uzupelnianie nazw z API i z pliku (Tab), opis funkcji
    przy otwartym nawiasie (np. fs.open(sciezka, tryb))
  * pasek menu (F10 albo klik; strzalki przechodza miedzy menu - jak w Consult)
  * karty z wieloma plikami, pasek boczny z drzewem folderu (Ctrl+B)
  * zaznaczanie myszka i Shift+strzalki, wspolny schowek systemu (kopiowanie
    miedzy oknami), cofanie / ponawianie, tryb nadpisywania (Insert)
  * automatyczne wciecia, domykanie nawiasow i cudzyslowow
  * szukaj / zamien / idz do linii / szybkie otwieranie pliku (Ctrl+P)
  * znaki specjalne (F7) - tablica wszystkich 256 znakow CC
  * sprawdzanie skladni w trakcie pisania (blad na czerwono przy numerze)
  * F5 - zapisz i uruchom (C/C++ przez polecenie cpp), F4 - terminal w
    folderze pliku, F1 - skroty
  * zapis pliku systemowego pyta o haslo roota
  Ustawienia: ~/.iskra/code.cfg (mozna tez edytowac jako plik).
]]

local args = { ... }
local th = ui.theme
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
    { "bg", "Tlo", "      " }, { "fg", "Tekst", "x = y" }, { "kw", "Slowa kluczowe", "local" },
    { "str", "Napisy", "\"tekst\"" }, { "com", "Komentarze", "-- uwaga" }, { "num", "Liczby", "42" },
    { "const", "Stale", "true" }, { "builtin", "Wbudowane", "print" }, { "fn", "Funkcje", "rysuj(" },
    { "op", "Operatory", "= + ," }, { "sel", "Zaznaczenie", " zazn " }, { "line", "Biezaca linia", "      " },
    { "gutterFg", "Numery linii", "12" }, { "status", "Pasek stanu", " Ln 1 " },
}
local COLOR_NAMES = {
    "white", "orange", "magenta", "lightBlue", "yellow", "lime", "pink", "gray",
    "lightGray", "cyan", "purple", "blue", "brown", "green", "red", "black",
}
local COLOR_PL = {
    white = "bialy", orange = "pomaranczowy", magenta = "magenta", lightBlue = "jasnoniebieski",
    yellow = "zolty", lime = "limonkowy", pink = "rozowy", gray = "szary", lightGray = "jasnoszary",
    cyan = "turkusowy", purple = "fioletowy", blue = "niebieski", brown = "brazowy", green = "zielony",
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
    if type(data) ~= "table" then return false, "Uszkodzony plik ustawien - uzyto domyslnych" end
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
    if #bad > 0 then return false, "Zle wartosci w ustawieniach: " .. table.concat(bad, ", ") end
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
    auto = "Automatyczny (motyw)", jasny = "Jasny", ciemny = "Ciemny", consult = "Consult",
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
local hb = ui.hitbox()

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

local function updateTitle()
    local d = doc()
    gui.setTitle(d and ("Code - " .. d.name .. (d.modified and " *" or "")) or "Code")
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
            say("Nie mozna otworzyc: " .. tostring(err), true)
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
        say("Ustawienia zapisuja sie od razu")
        return true
    end
    path = path or d.path
    if not path then
        openBar("saveas")
        return false
    end
    path = fs.combine(path, "")
    if fs.getDrive(fs.getDir(path)) == "rom" or (fs.exists(path) and fs.getDrive(path) == "rom") then
        say("Nie mozna zapisac na ROM", true)
        return false
    end
    local data = table.concat(d.lines, "\n")
    local pok, res, werr = pcall(writeFile, path, data)
    local ok, err = pok and res, (pok and werr) or (not pok and res) or nil
    if not ok then
        local msg = tostring(err)
        if msg:find("Access denied", 1, true) then
            local done, wok, werr = gui.sudo("Zapis /" .. path .. " wymaga hasla roota.", writeFile, path, data)
            if not done then
                say(wok == "Anulowano" and "Nie zapisano" or tostring(wok), true)
                return false
            elseif not wok then
                say(tostring(werr), true)
                return false
            end
        else
            say("Blad zapisu: " .. msg, true)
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
        local r = ui.dialog {
            title = "Code", text = "Zapisac zmiany w pliku " .. d.name .. "?",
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
        say("Uruchomic mozna tylko program Lua albo C/C++", true)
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
    d.name, d.help, d.lang = "Skroty", true, "text"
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
    local items = { "Nowy plik", "Nowy folder" }
    if item then
        items[#items + 1] = "-"
        items[#items + 1] = "Zmien nazwe"
        items[#items + 1] = "Usun"
    end
    items[#items + 1] = "-"
    items[#items + 1] = "Odswiez"
    items[#items + 1] = "Folder domowy"
    local c = ui.menu(x, y, items)
    local label = c and items[c]
    local function try(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then say((tostring(err):gsub("^.-:%d+: ", "")), true) end
        return ok
    end
    if label == "Nowy plik" then
        local name = ui.prompt("Nowy plik", "Nazwa pliku w /" .. dir .. ":", "nowy.lua")
        if name and name ~= "" then
            local path = fs.combine(dir, name)
            if fs.exists(path) then say("Plik juz istnieje", true)
            elseif try(writeFile, path, "") then
                local ok = fs.exists(path)
                if ok then openFile(path) else say("Brak uprawnien do zapisu", true) end
            end
        end
    elseif label == "Nowy folder" then
        local name = ui.prompt("Nowy folder", "Nazwa folderu w /" .. dir .. ":", "nowy")
        if name and name ~= "" then
            if try(fs.makeDir, fs.combine(dir, name)) then tree.expanded[dir] = true end
        end
    elseif label == "Zmien nazwe" then
        local name = ui.prompt("Zmien nazwe", "Nowa nazwa dla " .. item.name .. ":", item.name)
        if name and name ~= "" and name ~= item.name then
            local dest = fs.combine(fs.getDir(item.path), name)
            if try(fs.move, item.path, dest) then
                for _, d in ipairs(docs) do
                    if d.path == item.path then d.path, d.name = dest, name end
                end
            end
        end
    elseif label == "Usun" then
        if ui.confirm("Usun", "Usunac " .. item.name .. (item.dir and " z cala zawartoscia" or "") .. "?", "Usun", "Anuluj") then
            try(fs.delete, item.path)
        end
    elseif label == "Folder domowy" then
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
-- Rysowanie
-- ---------------------------------------------------------------------
local W, H
local menuOpen = nil       -- numer otwartego menu (pasek rysowany tez bez cfg.menuBar)

local function layout()
    W, H = term.getSize()
    local d = doc()
    L.sideW = (showSide and W >= 30) and math.min(16, math.floor(W / 3)) or 0
    L.barH = bar and #bar.fields or 0
    L.menuH = (cfg.menuBar or menuOpen) and 1 or 0
    L.tabY = 1 + L.menuH
    L.top = L.tabY + 1 + L.barH
    L.rows = math.max(1, H - L.top)
    L.edX = L.sideW + 1
    local n = d and #d.lines or 1
    L.gutterW = math.max(3, #tostring(n)) + 1
    L.textX = L.edX + L.gutterW
    L.textW = math.max(1, W - L.textX + 1)
end

local function writeAt(x, y, text, fg, bg)
    term.setCursorPos(x, y)
    term.setTextColor(fg)
    term.setBackgroundColor(bg)
    term.write(text)
end

local function drawTabs()
    local ty = L.tabY
    term.setCursorPos(1, ty)
    term.setBackgroundColor(S.tab)
    term.clearLine()
    local menuX = cfg.menuBar and W + 1 or W - 2
    local x = 1
    -- od ktorej karty zaczac, zeby aktywna byla widoczna
    local first = 1
    local function width(d) return #d.name + 4 end
    if current then
        local total = 0
        for i = current, 1, -1 do
            total = total + width(docs[i])
            if total > menuX - 1 then break end
            first = i
        end
    end
    for i = first, #docs do
        local d = docs[i]
        local w = width(d)
        if x + w - 1 > menuX - 1 then break end
        local active = i == current
        local bg = active and S.tabActive or S.tab
        local fg = active and S.tabActiveFg or S.tabFg
        writeAt(x, ty, " " .. d.name .. " ", fg, bg)
        local mark = d.modified and "\7" or "\215"
        writeAt(x + w - 2, ty, mark, d.modified and colors.orange or fg, bg)
        writeAt(x + w - 1, ty, " ", fg, bg)
        hb:add("tab", x, ty, w - 2, 1, i)
        hb:add("tabclose", x + w - 2, ty, 1, 1, i)
        x = x + w
    end
    if not cfg.menuBar then
        writeAt(menuX, ty, " = ", S.statusFg, S.status)
        hb:add("menu", menuX, ty, 3, 1)
    end
end

local function drawSide()
    if L.sideW == 0 then return end
    local w = L.sideW
    if tree.dirty then buildTree() end
    local d = doc()
    writeAt(1, L.top - L.barH, ui.pad(" " .. (fs.getName(workspace) == "root" and "/" or fs.getName(workspace)):upper(), w),
        S.sideFg, S.side)
    hb:add("sidehead", 1, L.top - L.barH, w, 1)
    local rows = H - (L.top - L.barH)
    tree.scroll = math.max(0, math.min(tree.scroll, #tree.items - rows + 1))
    for r = 1, rows - 1 do
        local y = L.top - L.barH + r
        local it = tree.items[tree.scroll + r]
        if it then
            local icon = it.dir and (tree.expanded[it.path] and "\31" or "\16") or " "
            local text = ui.pad(string.rep(" ", it.depth) .. icon .. it.name, w)
            local sel = d and d.path == it.path
            writeAt(1, y, text, it.dir and S.sideDir or S.sideFg, sel and S.sideSel or S.side)
            hb:add("item", 1, y, w, 1, it)
        else
            writeAt(1, y, string.rep(" ", w), S.sideFg, S.side)
            hb:add("sideempty", 1, y, w, 1)
        end
    end
end

local function drawBar()
    if not bar then return end
    local x0 = L.edX
    local w = W - x0 + 1
    for i, f in ipairs(bar.fields) do
        local y = L.tabY + i
        local label = BARS[bar.kind][i]
        term.setCursorPos(x0, y)
        term.setBackgroundColor(S.bar)
        term.write(string.rep(" ", w))
        writeAt(x0 + 1, y, label, S.barFg, S.bar)
        local fx = x0 + #label + 2
        local extra = ""
        if i == 1 and (bar.kind == "find" or bar.kind == "replace") then
            extra = bar.count and ((bar.count == 0 and "brak" or (bar.index .. "/" .. bar.count))) or ""
        end
        local buttons = (i == 1) and 3 or (bar.kind == "replace" and 10 or 0)
        local fw = math.max(4, w - (fx - x0) - #extra - buttons - 3)
        local shown = f.text
        local off = math.max(0, f.pos - fw)
        shown = shown:sub(off + 1, off + fw)
        writeAt(fx, y, ui.pad(shown, fw), S.fieldFg, S.field)
        f.screenX, f.screenY, f.off = fx, y, off
        if extra ~= "" then writeAt(fx + fw + 1, y, extra, S.barFg, S.bar) end
        if i == 1 then
            writeAt(W - 2, y, " \215 ", S.barFg, S.bar)
            hb:add("barclose", W - 2, y, 3, 1)
        elseif bar.kind == "replace" then
            ui.button(hb, "repone", W - 10, y, "1", "normal")
            ui.button(hb, "repall", W - 6, y, "Wsz", "primary")
        end
        hb:add("field", fx, y, fw, 1, i)
    end
end

local function drawWelcome()
    local x0, w = L.edX, W - L.edX + 1
    for r = 0, L.rows - 1 do writeAt(x0, L.top + r, string.rep(" ", w), S.fg, S.bg) end
    local lines = {
        { "Code " .. VERSION, S.kw }, { "", S.fg },
        { "Ctrl+N   nowy plik", S.fg }, { "Ctrl+O   otworz plik", S.fg },
        { "Ctrl+P   szybkie otwieranie", S.fg }, { "Ctrl+B   pasek boczny", S.fg },
        { "F10      menu, F1 skroty", S.fg },
        { "Ctrl+,   ustawienia i kolory", S.fg },
    }
    local y = L.top + math.max(0, math.floor((L.rows - #lines) / 2))
    for _, l in ipairs(lines) do
        if y > H - 1 then break end
        local text = ui.trunc(l[1], w - 2)
        writeAt(x0 + math.max(0, math.floor((w - 28) / 2)), y, text, l[2], S.bg)
        y = y + 1
    end
end

local function drawEditor(d)
    local sel1y, sel1x, sel2y, sel2x = selRange(d)
    local pair = bracketPair(d)
    local q = bar and (bar.kind == "find" or bar.kind == "replace") and bar.fields[1].text or ""
    local fgDefault = hx(S.fg)
    for r = 1, L.rows do
        local y = L.top + r - 1
        local i = d.sy + r
        local line = d.lines[i]
        -- numer linii
        local gbg, gfg = S.bg, S.gutterFg
        if i == d.cy then gfg = S.gutterCur end
        if d.err and d.err.line == i then gbg, gfg = S.err, colors.white end
        local num = line and tostring(i) or ""
        writeAt(L.edX, y, string.rep(" ", L.gutterW - 1 - #num) .. num .. " ", gfg, gbg)
        if line then hb:add("gutter", L.edX, y, L.gutterW, 1, i) end
        if not line then
            writeAt(L.textX, y, string.rep(" ", L.textW), S.fg, S.bg)
        else
            -- kolory skladni
            local fg = {}
            if hasSyntax(d.lang) then
                local spans = tokenizeFor(d.lang, line, stateAt(d, i))
                for _, sp in ipairs(spans) do
                    local c = hx(S[sp[3]])
                    for k = math.max(sp[1], d.sx + 1), math.min(sp[2], d.sx + L.textW) do fg[k] = c end
                end
            end
            -- tlo: wyniki szukania, zaznaczenie, para nawiasow
            local bg = {}
            if q ~= "" then
                local from = 1
                while true do
                    local s = line:find(q, from, true)
                    if not s or s > d.sx + L.textW then break end
                    for k = s, s + #q - 1 do bg[k] = hx(S.find) end
                    from = s + math.max(1, #q)
                end
            end
            if pair then
                for _, p in ipairs(pair) do
                    if p[2] == i then bg[p[1]] = hx(S.bracket) end
                end
            end
            local selFrom, selTo
            if sel1y and i >= sel1y and i <= sel2y then
                selFrom = (i == sel1y) and sel1x or 1
                selTo = (i == sel2y) and (sel2x - 1) or (#line + 1)
            end
            local t, f, b = {}, {}, {}
            local bgDefault = hx(i == d.cy and S.line or S.bg)
            for k = d.sx + 1, d.sx + L.textW do
                local ch = line:sub(k, k)
                if ch == "" then ch = " " end
                local fc, bc = fg[k] or fgDefault, bg[k] or bgDefault
                if selFrom and k >= selFrom and k <= selTo then
                    bc = hx(S.sel)
                    if not fg[k] or S.sel == S.find then fc = hx(S.selFg) end
                end
                -- napis w kolorze tla (np. szary komentarz na podswietlonej linii)
                if fc == bc and ch ~= " " then fc = (bc == hx(S.bg)) and hx(S.fg) or hx(S.bg) end
                t[#t + 1], f[#f + 1], b[#b + 1] = ch, fc, bc
            end
            term.setCursorPos(L.textX, y)
            term.blit(table.concat(t), table.concat(f), table.concat(b))
        end
    end
end

local function drawQuick()
    if not (bar and bar.kind == "quick") then return end
    local x0, w = L.edX + 2, math.min(W - L.edX - 3, 40)
    local n = math.min(#bar.matches, L.rows - 1, 10)
    for r = 1, n do
        local m = bar.matches[r]
        local sel = r == bar.sel
        writeAt(x0, L.top + r - 1, ui.pad(" " .. m.rel, w), sel and S.selFg or S.barFg, sel and S.sel or S.bar)
        hb:add("quickitem", x0, L.top + r - 1, w, 1, r)
    end
    if n == 0 then writeAt(x0, L.top, ui.pad(" (brak plikow)", w), S.barFg, S.bar) end
end

local drawMenuBar, drawPopup, drawSettings
local ac = nil             -- lista podpowiedzi: { items, sel, scroll, len, prefixBase }

local function drawStatus()
    local d = doc()
    term.setCursorPos(1, H)
    term.setBackgroundColor(S.status)
    term.clearLine()
    local left = ""
    if d and d.settingsPage then
        left = " Ustawienia - zapisuja sie od razu"
    elseif d then
        left = " Ln " .. d.cy .. ", Kol " .. d.cx
        local t = selectedText(d)
        if t then left = left .. " (" .. #t .. " zazn.)" end
    end
    local right = (d and not d.settingsPage) and ((overwrite and "NAD " or "") .. "Spacje:" .. INDENT .. " "
        .. (d.lang == "lua" and "Lua" or (d.lang == "cpp" and "C/C++" or "Tekst")) .. (d.rom and " RO" or "") .. " ") or ""
    if W < 40 and d and not d.settingsPage then
        right = (overwrite and "NAD " or "") .. (d.lang == "lua" and "Lua " or (d.lang == "cpp" and "C++ " or "Txt "))
    end
    local mid, midErr = message, messageErr
    -- opis funkcji: wybranej podpowiedzi albo tej, w ktorej nawiasach stoi kursor
    if not mid and cfg.signatures and d and d.lang == "lua" and not d.settingsPage then
        local sig
        if ac and ac.items[ac.sel] then
            local it = ac.items[ac.sel]
            sig = hints.signature(ac.prefixBase .. it.label)
        else
            local name = hints.callAt(d.lines[d.cy]:sub(1, d.cx - 1))
            sig = name and hints.signature(name)
        end
        if sig then mid = sig end
    end
    if not mid and d and d.err then
        mid, midErr = "Blad l." .. d.err.line .. ": " .. d.err.msg, true
    end
    writeAt(1, H, left, S.statusFg, S.status)
    if mid then
        local x = #left + 2
        local w = W - x - #right
        if w > 3 then
            writeAt(x, H, " " .. ui.trunc(mid, w - 2) .. " ", colors.white, midErr and S.err or S.status)
        end
    end
    writeAt(W - #right + 1, H, right, S.statusFg, S.status)
end

-- Pasek menu (jak w Consult: Plik, Edycja, ...)
local MENU_NAMES = { "Plik", "Edycja", "Szukaj", "Widok", "Uruchom", "Pomoc" }
local function menuTitleX(i)
    local x = 2
    for k = 1, i - 1 do x = x + #MENU_NAMES[k] + 2 end
    return x
end

drawMenuBar = function()
    if not (cfg.menuBar or menuOpen) then return end
    writeAt(1, 1, string.rep(" ", W), S.barFg, S.bar)
    for i, name in ipairs(MENU_NAMES) do
        local x = menuTitleX(i)
        if x + #name > W then break end
        local on = menuOpen == i
        writeAt(x - 1, 1, " " .. name .. " ", on and S.selFg or S.barFg, on and S.sel or S.bar)
        hb:add("menubar", x - 1, 1, #name + 2, 1, i)
    end
    local right = "Code"
    if menuTitleX(#MENU_NAMES + 1) + #right < W then
        writeAt(W - #right, 1, right, S.gutterFg == S.bar and S.barFg or S.gutterFg, S.bar)
    end
end

-- Lista podpowiedzi pod kursorem
local AC_ROWS = 6
local AC_MARK = { fn = "f", mod = "m", var = "v", kw = "k", word = "a" }

drawPopup = function(d)
    if not (ac and d) or d.settingsPage then return end
    local w = 6
    for _, it in ipairs(ac.items) do w = math.max(w, #it.label + 3) end
    w = math.min(w, 26, W - L.textX)
    local n = math.min(#ac.items, AC_ROWS)
    local cx = L.textX + d.cx - 1 - d.sx - ac.len
    local cy = L.top + d.cy - 1 - d.sy
    local x = math.max(L.textX, math.min(cx, W - w + 1))
    local y = cy + 1
    if y + n - 1 > H - 1 then y = cy - n end
    if y < L.top then y = L.top end
    ac.scroll = math.max(0, math.min(ac.scroll, #ac.items - n))
    if ac.sel <= ac.scroll then ac.scroll = ac.sel - 1 end
    if ac.sel > ac.scroll + n then ac.scroll = ac.sel - n end
    for r = 1, n do
        local i = ac.scroll + r
        local it = ac.items[i]
        local sel = i == ac.sel
        local bg = sel and S.sel or S.bar
        local fg = sel and S.selFg or S.barFg
        local mark = AC_MARK[it.kind] or " "
        writeAt(x, y + r - 1, mark .. " " .. ui.pad(ui.trunc(it.label, w - 2), w - 2), fg, bg)
        local mc = ({ fn = S.fn, kw = S.kw, mod = S.builtin, var = S.const })[it.kind]
        if mc and mc ~= bg then writeAt(x, y + r - 1, mark, mc, bg) end
        hb:add("acitem", x, y + r - 1, w, 1, i)
    end
    if #ac.items > n then
        writeAt(x + w - 1, y + n - 1, "\31", S.barFg, S.bar)
    end
end

local function draw()
    layout()
    hb:clear()
    local d = doc()
    if d and not d.settingsPage then
        clampCursor(d)
        ensureVisible(d)
    end
    drawMenuBar()
    drawTabs()
    drawSide()
    drawBar()
    if d and d.settingsPage then drawSettings(d)
    elseif d then drawEditor(d) else drawWelcome() end
    drawQuick()
    drawPopup(d)
    drawStatus()
    -- kursor
    if bar then
        local f = bar.fields[bar.active]
        term.setCursorPos(f.screenX + f.pos - 1 - (f.off or 0), f.screenY)
        term.setTextColor(S.fieldFg)
        term.setCursorBlink(true)
    elseif d and not d.settingsPage then
        local x, y = L.textX + d.cx - 1 - d.sx, L.top + d.cy - 1 - d.sy
        if x >= L.textX and x <= W and y >= L.top and y < H then
            if cfg.blockCursor then
                -- kursor blokowy: odwrocone kolory znaku pod kursorem
                local ch = d.lines[d.cy]:sub(d.cx, d.cx)
                if ch == "" then ch = " " end
                term.setCursorPos(x, y)
                term.blit(ch, hx(S.bg), hx(S.fg))
                term.setCursorBlink(false)
            else
                term.setCursorPos(x, y)
                term.setTextColor(S.fg)
                term.setCursorBlink(true)
            end
        else
            term.setCursorBlink(false)
        end
    else
        term.setCursorBlink(false)
    end
    updateTitle()
end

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
    say(cut and "Wycieto" or "Skopiowano")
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
    local r = ui.dialog {
        title = "Code", text = "Niezapisane pliki: " .. dirty .. ". Zapisac przed zamknieciem?",
        buttons = { "Zapisz", "Odrzuc", "Anuluj" },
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
        if not restore(d, d.redo, d.undo) then say("Nie ma czego ponowic") end
    elseif not restore(d, d.undo, d.redo) then say("Nie ma czego cofnac") end
end
CTRL[keys.y] = function(d) if d and not restore(d, d.redo, d.undo) then say("Nie ma czego ponowic") end end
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
-- Znaki specjalne (F7) - tablica 256 znakow czcionki CC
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

local function openChars()
    local w, h = 34, 12
    while true do
        draw()
        local x0 = math.max(1, math.floor((W - w) / 2) + 1)
        local y0 = math.max(1, math.min(L.top, H - h))
        local box = hb
        writeAt(x0, y0, ui.pad(" Znaki specjalne", w - 3) .. " \215 ", S.selFg, S.sel)
        for r = 0, 7 do
            local t, f, b = { " " }, { hx(S.barFg) }, { hx(S.bar) }
            for c = 0, 31 do
                local code = r * 32 + c
                local ch = NO_INSERT[code] and " " or string.char(code)
                local selc = code == charSel
                t[#t + 1] = ch
                f[#f + 1] = hx(selc and S.selFg or S.barFg)
                b[#b + 1] = hx(selc and S.sel or S.bar)
            end
            t[#t + 1], f[#f + 1], b[#b + 1] = " ", hx(S.barFg), hx(S.bar)
            term.setCursorPos(x0, y0 + 1 + r)
            term.blit(table.concat(t), table.concat(f), table.concat(b))
        end
        local info = NO_INSERT[charSel] and ("Znak " .. charSel .. " (nie do wstawienia)")
            or ("Znak " .. charSel .. "  \\" .. charSel .. "  ")
        writeAt(x0, y0 + 9, ui.pad(" " .. info, w), S.barFg, S.bar)
        writeAt(x0, y0 + 10, ui.pad(" Enter/klik - wstaw, F7 - zamknij", w), S.gutterFg == S.bar and S.barFg or S.barFg, S.bar)
        writeAt(x0, y0 + 11, string.rep(" ", w), S.barFg, S.bar)
        term.setCursorBlink(false)
        local ev = table.pack(os.pullEventRaw())
        local name = ev[1]
        if name == "terminate" then
            os.queueEvent("terminate")
            return
        elseif name == "key" then
            local k = ev[2]
            if k == keys.left then charSel = (charSel - 1) % 256
            elseif k == keys.right then charSel = (charSel + 1) % 256
            elseif k == keys.up then charSel = (charSel - 32) % 256
            elseif k == keys.down then charSel = (charSel + 32) % 256
            elseif k == keys.enter or k == keys.numPadEnter then
                if not NO_INSERT[charSel] then insertChar(string.char(charSel)) end
            elseif k == keys.f7 or k == keys.backspace or k == keys.tab then
                return
            end
        elseif name == "mouse_click" then
            local mx, my = ev[3], ev[4]
            local col, row = mx - x0 - 1, my - y0 - 1
            if my == y0 and mx >= x0 + w - 3 then
                return
            elseif col >= 0 and col < 32 and row >= 0 and row < 8 then
                charSel = row * 32 + col
                if not NO_INSERT[charSel] then insertChar(string.char(charSel)) end
            elseif mx < x0 or mx >= x0 + w or my < y0 or my >= y0 + h then
                return
            end
        elseif name == "mouse_scroll" then
            charSel = (charSel + ev[2] * 32) % 256
        elseif name == "timer" and ev[2] == checkTimer then
            checkTimer = nil
            check(doc())
        elseif name == "key_up" then
            local m = ({ [keys.leftCtrl] = "ctrl", [keys.rightCtrl] = "ctrl", [keys.leftShift] = "shift",
                [keys.rightShift] = "shift" })[ev[2]]
            if m then mods[m] = false end
        end
    end
end

-- ---------------------------------------------------------------------
-- Strona ustawien (karta "Ustawienia", Ctrl+,)
-- ---------------------------------------------------------------------
local OPTIONS = {
    { "autocomplete", "Podpowiedzi w trakcie pisania (Tab)" },
    { "signatures", "Opis funkcji na pasku stanu" },
    { "autoClose", "Domykanie nawiasow i cudzyslowow" },
    { "lineHighlight", "Podswietlanie biezacej linii" },
    { "blockCursor", "Kursor blokowy (jak w Consult)" },
    { "menuBar", "Pasek menu u gory" },
    { "wrapCursor", "Strzalki przechodza do sasiedniej linii" },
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

drawSettings = function(d)
    local x0, w = L.edX, W - L.edX + 1
    local rows = settingsRows()
    d.sy = math.max(0, math.min(d.sy, #rows - L.rows))
    for r = 1, L.rows do
        local y = L.top + r - 1
        writeAt(x0, y, string.rep(" ", w), S.fg, S.bg)
        local row = rows[d.sy + r]
        local x = x0 + 2
        if row then
            if row.kind == "title" then
                writeAt(x, y, row.text, S.kw, S.bg)
            elseif row.kind == "head" then
                writeAt(x, y, row.text, S.com, S.bg)
            elseif row.kind == "note" then
                writeAt(x, y, ui.trunc(row.text, w - 3), S.gutterFg, S.bg)
            elseif row.kind == "scheme" then
                writeAt(x, y, "Schemat:", S.fg, S.bg)
                local label = ui.pad(SCHEME_LABEL[cfg.scheme] or cfg.scheme, 20, "center")
                writeAt(x + 9, y, "<", S.selFg, S.sel)
                writeAt(x + 10, y, label, S.fg, S.line ~= S.bg and S.line or S.bar)
                writeAt(x + 30, y, ">", S.selFg, S.sel)
                hb:add("set", x + 9, y, 1, 1, { kind = "scheme", dir = -1 })
                hb:add("set", x + 10, y, 21, 1, { kind = "scheme", dir = 1 })
            elseif row.kind == "color" then
                writeAt(x, y, ui.pad(row.label, 16), S.fg, S.bg)
                local c = S[row.key]
                writeAt(x + 16, y, "   ", c, c)
                local name = COLOR_PL[colorName(c)] or "?"
                local custom = cfg.colors[row.key] ~= nil
                writeAt(x + 20, y, ui.trunc(name .. (custom and " *" or ""), 15), S.gutterFg, S.bg)
                -- przyklad w tym kolorze
                local sx = x + 36
                if sx + #row.sample <= W then
                    local fgc, bgc = c, S.bg
                    if row.key == "bg" or row.key == "line" then fgc, bgc = S.fg, c
                    elseif row.key == "sel" then fgc, bgc = S.selFg, c
                    elseif row.key == "status" then fgc, bgc = S.statusFg, c end
                    writeAt(sx, y, row.sample, fgc, bgc)
                end
                hb:add("set", x, y, w - 2, 1, { kind = "color", key = row.key })
            elseif row.kind == "option" then
                local on = cfg[row.key]
                writeAt(x, y, on and "[x] " or "[ ] ", on and S.kw or S.fg, S.bg)
                writeAt(x + 4, y, ui.trunc(row.label, w - 7), S.fg, S.bg)
                hb:add("set", x, y, w - 2, 1, { kind = "option", key = row.key })
            elseif row.kind == "tab" then
                writeAt(x, y, "Wciecie (spacje):", S.fg, S.bg)
                local bx = x + 18
                for _, n in ipairs { 2, 4, 8 } do
                    local on = cfg.tabSize == n
                    writeAt(bx, y, on and ("(" .. n .. ")") or (" " .. n .. " "), on and S.kw or S.fg, S.bg)
                    hb:add("set", bx, y, 3, 1, { kind = "tab", n = n })
                    bx = bx + 4
                end
            elseif row.kind == "buttons" then
                local b1, b2 = " Edytuj jako plik ", " Przywroc domyslne "
                writeAt(x, y, b1, S.selFg, S.sel)
                hb:add("set", x, y, #b1, 1, { kind = "editfile" })
                if x + #b1 + 1 + #b2 <= W then
                    writeAt(x + #b1 + 1, y, b2, S.barFg, S.bar)
                    hb:add("set", x + #b1 + 1, y, #b2, 1, { kind = "reset" })
                end
            end
        end
    end
end

-- Okienko wyboru koloru: 16 pol, zwraca nazwe koloru albo nil.
local function pickColor(x, y, current)
    local w, h = 26, 4
    x = math.max(1, math.min(x, W - w + 1))
    y = math.max(1, math.min(y, H - h))
    local sel = 1
    for i, n in ipairs(COLOR_NAMES) do if colors[n] == current then sel = i end end
    while true do
        writeAt(x, y, ui.pad(" Kolor: " .. COLOR_PL[COLOR_NAMES[sel]], w - 3) .. " \215 ", S.selFg, S.sel)
        for r = 0, 1 do
            writeAt(x, y + 1 + r, " ", S.barFg, S.bar)
            for c = 1, 8 do
                local i = r * 8 + c
                local col = colors[COLOR_NAMES[i]]
                local mark = (i == sel) and "\7" or " "
                local mfg = (col == colors.white or col == colors.yellow or col == colors.lime
                    or col == colors.lightGray or col == colors.pink) and colors.black or colors.white
                writeAt(x + 1 + (c - 1) * 3, y + 1 + r, " " .. mark .. " ", mfg, col)
            end
            writeAt(x + 25, y + 1 + r, " ", S.barFg, S.bar)
        end
        writeAt(x, y + 3, ui.pad(" Enter - wybierz", w), S.barFg, S.bar)
        local ev = table.pack(os.pullEventRaw())
        if ev[1] == "terminate" then
            os.queueEvent("terminate")
            return nil
        elseif ev[1] == "key" then
            local k = ev[2]
            if k == keys.left then sel = (sel - 2) % 16 + 1
            elseif k == keys.right then sel = sel % 16 + 1
            elseif k == keys.up or k == keys.down then sel = (sel + 7) % 16 + 1
            elseif k == keys.enter or k == keys.numPadEnter then return COLOR_NAMES[sel]
            elseif k == keys.backspace or k == keys.tab then return nil end
        elseif ev[1] == "mouse_click" then
            local mx, my = ev[3], ev[4]
            if my == y and mx >= x + w - 3 then return nil end
            local c, r = math.floor((mx - x - 1) / 3) + 1, my - y - 1
            if r >= 0 and r <= 1 and c >= 1 and c <= 8 and mx > x and mx < x + 25 then
                return COLOR_NAMES[r * 8 + c]
            end
            if mx < x or mx >= x + w or my < y or my >= y + h then return nil end
        end
    end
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
    elseif data.kind == "color" then
        local name = pickColor(x, y + 1, S[data.key])
        if name then
            cfg.colors[data.key] = name
            if data.key == "line" then cfg.lineHighlight = true end
            applyCfg()
        end
    elseif data.kind == "option" then
        cfg[data.key] = not cfg[data.key]
        applyCfg()
    elseif data.kind == "tab" then
        cfg.tabSize = data.n
        applyCfg()
    elseif data.kind == "editfile" then
        saveCfg()
        openFile(CFG_PATH)
        say("Zapisz plik (Ctrl+S), aby wczytac zmiany")
    elseif data.kind == "reset" then
        for k, v in pairs(DEFAULTS) do cfg[k] = v end
        cfg.colors = {}
        applyCfg()
        say("Przywrocono domyslne ustawienia")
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
    say("Zapisano plikow: " .. n)
end

local function about()
    ui.dialog {
        title = "O programie",
        text = "Code " .. VERSION .. " - edytor kodu Iskra OS. Laczy Kod (karty, drzewo plikow, "
            .. "szukanie, cofanie) z pomyslami z edytora Consult (sammyforreal): pasek menu, "
            .. "podpowiedzi z API, znaki specjalne, wlasne kolory.",
        buttons = { "OK" },
    }
end

local function menuItems(i)
    local d = doc()
    local nod = d == nil or d.settingsPage
    if i == 1 then
        return {
            { "Nowy plik", "Ctrl+N", newFile },
            { "Otworz...", "Ctrl+O", function() openBar("open") end },
            { "Szybko otworz", "Ctrl+P", function() openBar("quick") end },
            "-",
            { "Zapisz", "Ctrl+S", function() save(d) end, nod },
            { "Zapisz jako...", "", function() openBar("saveas") end, nod },
            { "Zapisz wszystko", "", saveAll },
            "-",
            { "Zamknij karte", "Ctrl+W", function() closeDoc(current) end, current == nil },
            { "Zakoncz", "", function() quitRequested = true end },
        }
    elseif i == 2 then
        return {
            { "Cofnij", "Ctrl+Z", function() CTRL[keys.z](d) end, nod },
            { "Ponow", "Ctrl+Y", function() CTRL[keys.y](d) end, nod },
            "-",
            { "Wytnij", "Ctrl+X", function() copy(d, true) end, nod },
            { "Kopiuj", "Ctrl+C", function() copy(d, false) end, nod },
            { "Wklej", "Ctrl+V", function() paste(d, getClip()) end, nod },
            { "Zaznacz wszystko", "Ctrl+A", function() CTRL[keys.a](d) end, nod },
            "-",
            { "Duplikuj linie", "Ctrl+D", function() CTRL[keys.d](d) end, nod },
            { "Usun linie", "Ctrl+K", function() CTRL[keys.k](d) end, nod },
            { "Komentarz", "Ctrl+/", function() toggleComment(d) end, nod },
            "-",
            { "Znaki specjalne", "F7", openChars },
            { "Nadpisywanie", "Ins", function() overwrite = not overwrite end, false, overwrite },
        }
    elseif i == 3 then
        return {
            { "Szukaj", "Ctrl+F", function() openBar("find") end, nod },
            { "Zamien", "Ctrl+H", function() openBar("replace") end, nod },
            { "Idz do linii", "Ctrl+G", function() openBar("line") end, nod },
            "-",
            { "Nastepna karta", "Ctrl+Tab", nextTab, #docs < 2 },
        }
    elseif i == 4 then
        local function toggle(key) return function() cfg[key] = not cfg[key]; applyCfg() end end
        return {
            { "Pasek boczny", "Ctrl+B", function() showSide = not showSide end, false, showSide },
            { "Pasek menu", "", toggle("menuBar"), false, cfg.menuBar },
            { "Podpowiedzi", "", toggle("autocomplete"), false, cfg.autocomplete },
            { "Opisy funkcji", "", toggle("signatures"), false, cfg.signatures },
            { "Biezaca linia", "", toggle("lineHighlight"), false, cfg.lineHighlight },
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
            { "Sprawdz skladnie", "", function()
                check(d)
                if d and d.err then say("Blad l." .. d.err.line .. ": " .. d.err.msg, true)
                else say("Skladnia poprawna") end
            end, nod or (d and not hasSyntax(d.lang)) },
        }
    else
        return {
            { "Skroty klawiszowe", "F1", showHelp },
            { "O programie", "", about },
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

-- Rozwijane menu z obsluga klawiatury (lewo/prawo - inne menu, gora/dol,
-- Enter) i myszy. Akcja uruchamia sie po zamknieciu menu.
local function openMenu(i)
    local sel = nil
    local action
    while true do
        menuOpen = i
        draw()
        local items = menuItems(i)
        local w = 10
        for _, it in ipairs(items) do
            if type(it) == "table" then w = math.max(w, #it[1] + #it[2] + 6) end
        end
        local x = math.max(1, math.min(menuTitleX(i) - 1, W - w))
        local y = 2
        local h = math.min(#items, H - 2)
        sel = sel or firstEnabled(items, 1, 1)
        -- cien (jak w Consult)
        local shadow = (S.bg == colors.black) and colors.gray or colors.black
        for r = 1, h do writeAt(x + w, y + r, " ", shadow, shadow) end
        writeAt(x + 1, y + h, string.rep(" ", w), shadow, shadow)
        for r = 1, h do
            local it = items[r]
            if it == "-" then
                writeAt(x, y + r - 1, string.rep("\140", w), S.gutterFg == S.bar and S.barFg or S.gutterFg, S.bar)
            else
                local on = r == sel
                local fg = it[4] and (S.gutterFg ~= S.bar and S.gutterFg or S.bg) or (on and S.selFg or S.barFg)
                local bg = on and S.sel or S.bar
                local mark = it[5] and "\7" or " "
                local text = mark .. it[1]
                text = text .. string.rep(" ", math.max(1, w - #text - #it[2] - 1)) .. it[2] .. " "
                writeAt(x, y + r - 1, text:sub(1, w), fg, bg)
            end
        end
        term.setCursorBlink(false)
        local ev = table.pack(os.pullEventRaw())
        local name = ev[1]
        if name == "terminate" then
            os.queueEvent("terminate")
            break
        elseif name == "key" then
            local k = ev[2]
            if k == keys.left or k == keys.right then
                i = (i - 1 + (k == keys.left and -1 or 1)) % #MENU_NAMES + 1
                sel = nil
            elseif k == keys.up or k == keys.down then
                local dir = k == keys.up and -1 or 1
                sel = firstEnabled(items, (sel or 0) + dir, dir) or sel
            elseif k == keys.enter or k == keys.numPadEnter or k == keys.space then
                local it = items[sel or 0]
                if type(it) == "table" and not it[4] then action = it[3] break end
            elseif k == keys.f10 or k == keys.tab or k == keys.backspace then
                break
            end
        elseif name == "mouse_click" then
            local mx, my = ev[3], ev[4]
            if my == 1 then
                local hit
                for k = 1, #MENU_NAMES do
                    local tx = menuTitleX(k) - 1
                    if mx >= tx and mx < tx + #MENU_NAMES[k] + 2 then hit = k end
                end
                if not hit or hit == i then break end
                i, sel = hit, nil
            elseif mx >= x and mx < x + w and my >= y and my < y + h then
                local it = items[my - y + 1]
                if type(it) == "table" and not it[4] then action = it[3] break end
            else
                break
            end
        elseif name == "timer" and ev[2] == checkTimer then
            checkTimer = nil
            check(doc())
        elseif name == "key_up" then
            local m = MODKEYS[ev[2]]
            if m then mods[m] = false end
        end
    end
    menuOpen = nil
    if action then action() end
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
    if k == keys.f10 then openMenu(1) return end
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
        if k == keys.up or k == keys.pageUp then d.sy = math.max(0, d.sy - (k == keys.up and 1 or 5))
        elseif k == keys.down or k == keys.pageDown then d.sy = d.sy + (k == keys.down and 1 or 5) end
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
-- Mysz
-- ---------------------------------------------------------------------
local function posAt(d, x, y)
    local line = math.max(1, math.min(#d.lines, d.sy + (y - L.top) + 1))
    local col = math.max(1, math.min(#d.lines[line] + 1, d.sx + (x - L.textX) + 1))
    return col, line
end

local function inEditor(x, y)
    return x >= L.edX and y >= L.top and y < H
end

local function onClick(button, x, y)
    local id, data = hb:test(x, y)
    local d = doc()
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
    elseif id == "set" then
        settingsClick(data, x, y)
        return
    elseif id == "barclose" then
        closeBar()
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
        f.pos = math.max(1, math.min(#f.text + 1, x - f.screenX + 1 + (f.off or 0)))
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
        end
        return
    elseif id == "sidehead" or id == "sideempty" then
        if button == 2 or id == "sidehead" then sideMenu(nil, x, y) end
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
    if not inEditor(x, y) then return end
    local cx, cy = posAt(d, x, y)
    if button == 2 then
        local items = { "Wytnij", "Kopiuj", "Wklej", "-", "Zaznacz wszystko", "Komentarz", "-", "Szukaj", "Idz do linii" }
        local c = ui.menu(x, y, items)
        if c == 1 then copy(d, true)
        elseif c == 2 then copy(d, false)
        elseif c == 3 then paste(d, getClip())
        elseif c == 5 then CTRL[keys.a](d)
        elseif c == 6 then toggleComment(d)
        elseif c == 8 then openBar("find")
        elseif c == 9 then openBar("line") end
        return
    end
    local t = os.epoch("utc")
    if lastClick.x == x and lastClick.y == y and t - lastClick.t < 400 then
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
    lastClick = { x = x, y = y, t = t }
    if mods.shift then
        d.anchor = d.anchor or { d.cx, d.cy }
    else
        d.anchor = { cx, cy }
    end
    d.cx, d.cy, d.wantX = cx, cy, nil
    dragging = true
end

local function onDrag(x, y)
    local d = doc()
    if not (d and dragging) then return end
    -- przeciaganie poza edytor przewija
    if y < L.top and d.sy > 0 then d.sy = d.sy - 1 end
    if y >= H and d.sy + L.rows < #d.lines then d.sy = d.sy + 1 end
    local cx, cy = posAt(d, math.max(L.textX, x), math.max(L.top, math.min(H - 1, y)))
    d.cx, d.cy = cx, cy
end

local function onScroll(dir, x, y)
    if x <= L.sideW then
        tree.scroll = math.max(0, tree.scroll + dir)
        return
    end
    local d = doc()
    if not d then return end
    if d.settingsPage then
        d.sy = math.max(0, d.sy + dir)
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

while true do
    if quitRequested then
        quitRequested = false
        if tryQuit() then break end
    end
    draw()
    local ev = table.pack(os.pullEventRaw())
    local name = ev[1]
    if name == "terminate" then
        if tryQuit() then break end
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
    elseif name == "mouse_click" then
        onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_drag" then
        onDrag(ev[3], ev[4])
    elseif name == "mouse_up" then
        dragging = false
        local d = doc()
        if d and d.anchor and d.anchor[1] == d.cx and d.anchor[2] == d.cy then d.anchor = nil end
    elseif name == "mouse_scroll" then
        onScroll(ev[2], ev[3], ev[4])
    elseif name == "timer" then
        if ev[2] == checkTimer then
            checkTimer = nil
            check(doc())
        elseif ev[2] == pasteTimer then
            pasteTimer = nil
            if doc() then paste(doc(), getClip()) end
        end
    elseif name == "iskra_focus" then
        if not ev[2] then mods.ctrl, mods.shift, mods.alt = false, false, false end
        tree.dirty = true
    elseif name == "iskra_theme" then
        loadScheme()
    end
    if name == "mouse_click" or name == "paste" then
        -- klik poza lista podpowiedzi ja zamyka (wybor z listy - w onClick)
        if name == "paste" then acClose() end
    end
end
term.setCursorBlink(false)
