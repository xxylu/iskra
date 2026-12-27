--[[
  Code - podpowiedzi: uzupelnianie kodu i opisy funkcji

  complete(prefix, env, words) - lista propozycji dla tekstu przed kursorem
    (z API dostepnych w programach - textutils.complete, jak w Consult -
    oraz ze slow kluczowych i nazw uzytych w pliku),
  signature(name) - opis funkcji, np. "fs.open(sciezka, tryb) -> uchwyt".
]]

local hints = {}

local KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
    "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
}

-- Opisy funkcji: nazwa -> "parametry -> wynik  opis"
local SIG = {
    -- podstawowe
    ["print"] = "(...)  wypisuje wartosci i przechodzi do nowej linii",
    ["write"] = "(tekst) -> linie  wypisuje bez nowej linii (zawija)",
    ["printError"] = "(...)  wypisuje na czerwono",
    ["read"] = "([zastap, historia, uzupelnij, domyslny]) -> tekst  wczytuje linie",
    ["sleep"] = "(sekundy)  czeka",
    ["error"] = "(wiadomosc [, poziom])  zglasza blad",
    ["assert"] = "(warunek [, wiadomosc]) -> warunek",
    ["pcall"] = "(f, ...) -> ok, wynik|blad  wywolanie z lapaniem bledow",
    ["xpcall"] = "(f, obsluga, ...) -> ok, wynik",
    ["tostring"] = "(v) -> tekst",
    ["tonumber"] = "(v [, podstawa]) -> liczba|nil",
    ["type"] = "(v) -> \"nil\"|\"number\"|\"string\"|\"table\"|\"function\"...",
    ["pairs"] = "(t) -> iterator  po wszystkich kluczach",
    ["ipairs"] = "(t) -> iterator  po 1, 2, 3...",
    ["select"] = "(n|\"#\", ...) -> wartosci od n-tej / liczba",
    ["next"] = "(t [, klucz]) -> klucz, wartosc",
    ["setmetatable"] = "(t, meta) -> t",
    ["getmetatable"] = "(t) -> meta",
    ["rawget"] = "(t, k) -> v",
    ["rawset"] = "(t, k, v) -> t",
    ["load"] = "(kod [, nazwa, tryb, env]) -> funkcja|nil, blad",
    ["loadfile"] = "(sciezka [, tryb, env]) -> funkcja|nil, blad",
    ["dofile"] = "(sciezka) -> wyniki",
    ["require"] = "(modul) -> wartosc  np. require(\"cc.pretty\")",
    ["unpack"] = "(t [, i, j]) -> wartosci",
    -- fs
    ["fs.open"] = "(sciezka, tryb) -> uchwyt|nil, blad  tryb: r w a rb wb ab",
    ["fs.exists"] = "(sciezka) -> bool",
    ["fs.isDir"] = "(sciezka) -> bool",
    ["fs.isReadOnly"] = "(sciezka) -> bool",
    ["fs.list"] = "(folder) -> { nazwy }",
    ["fs.find"] = "(wzorzec) -> { sciezki }  np. \"*/*.lua\"",
    ["fs.makeDir"] = "(sciezka)  tworzy folder (z nadrzednymi)",
    ["fs.delete"] = "(sciezka)  usuwa plik albo folder",
    ["fs.move"] = "(skad, dokad)",
    ["fs.copy"] = "(skad, dokad)",
    ["fs.combine"] = "(sciezka, ...) -> sciezka  laczy czesci",
    ["fs.getName"] = "(sciezka) -> nazwa",
    ["fs.getDir"] = "(sciezka) -> folder nadrzedny",
    ["fs.getSize"] = "(sciezka) -> bajty",
    ["fs.getFreeSpace"] = "(sciezka) -> bajty",
    ["fs.getCapacity"] = "(sciezka) -> bajty",
    ["fs.attributes"] = "(sciezka) -> { size, isDir, created, modified }",
    ["fs.getDrive"] = "(sciezka) -> \"hdd\"|\"rom\"|...",
    -- term
    ["term.write"] = "(tekst)  pisze w miejscu kursora",
    ["term.blit"] = "(tekst, kolory, tla)  napisy z kolorami (cyfry hex 0-f)",
    ["term.clear"] = "()  czysci ekran",
    ["term.clearLine"] = "()  czysci linie kursora",
    ["term.setCursorPos"] = "(x, y)",
    ["term.getCursorPos"] = "() -> x, y",
    ["term.setCursorBlink"] = "(bool)",
    ["term.getSize"] = "() -> szerokosc, wysokosc",
    ["term.scroll"] = "(n)  przewija o n linii",
    ["term.setTextColor"] = "(kolor)  np. colors.red",
    ["term.setTextColour"] = "(kolor)",
    ["term.setBackgroundColor"] = "(kolor)",
    ["term.setBackgroundColour"] = "(kolor)",
    ["term.getTextColor"] = "() -> kolor",
    ["term.getBackgroundColor"] = "() -> kolor",
    ["term.isColor"] = "() -> bool  czy kolorowy (zaawansowany)",
    ["term.redirect"] = "(cel) -> poprzedni",
    ["term.current"] = "() -> terminal",
    ["term.native"] = "() -> terminal",
    ["term.setPaletteColor"] = "(kolor, r, g, b | 0xRRGGBB)",
    ["term.getPaletteColor"] = "(kolor) -> r, g, b",
    -- os
    ["os.pullEvent"] = "([filtr]) -> zdarzenie, ...",
    ["os.pullEventRaw"] = "([filtr]) -> zdarzenie, ...  (lapie tez terminate)",
    ["os.queueEvent"] = "(nazwa, ...)",
    ["os.startTimer"] = "(sekundy) -> id  zdarzenie \"timer\"",
    ["os.cancelTimer"] = "(id)",
    ["os.setAlarm"] = "(czas_gry) -> id",
    ["os.time"] = "([\"ingame\"|\"utc\"|\"local\"]) -> godzina",
    ["os.clock"] = "() -> sekundy od startu",
    ["os.epoch"] = "([\"utc\"|\"local\"|\"ingame\"]) -> milisekundy",
    ["os.date"] = "([format, czas]) -> tekst|tabela",
    ["os.day"] = "() -> dzien gry",
    ["os.getComputerID"] = "() -> id",
    ["os.getComputerLabel"] = "() -> etykieta|nil",
    ["os.setComputerLabel"] = "(etykieta)",
    ["os.run"] = "(env, sciezka, ...) -> ok",
    ["os.shutdown"] = "()",
    ["os.reboot"] = "()",
    -- textutils
    ["textutils.serialize"] = "(v [, opcje]) -> tekst  zapis tabeli jako Lua",
    ["textutils.unserialize"] = "(tekst) -> v",
    ["textutils.serializeJSON"] = "(v [, opcje]) -> json",
    ["textutils.unserializeJSON"] = "(json [, opcje]) -> v",
    ["textutils.slowPrint"] = "(tekst [, znakow_na_s])",
    ["textutils.slowWrite"] = "(tekst [, znakow_na_s])",
    ["textutils.formatTime"] = "(czas [, 24h]) -> tekst",
    ["textutils.tabulate"] = "(kolor|tabela, ...)  wypisuje kolumny",
    ["textutils.pagedPrint"] = "(tekst [, linie]) -> linie",
    ["textutils.urlEncode"] = "(tekst) -> tekst",
    ["textutils.complete"] = "(tekst [, env]) -> { uzupelnienia }",
    -- string
    ["string.sub"] = "(s, i [, j]) -> fragment",
    ["string.find"] = "(s, wzorzec [, od, zwykly]) -> poczatek, koniec, ...",
    ["string.match"] = "(s, wzorzec [, od]) -> przechwycenia",
    ["string.gmatch"] = "(s, wzorzec) -> iterator",
    ["string.gsub"] = "(s, wzorzec, zamiana [, n]) -> s, ile",
    ["string.format"] = "(format, ...) -> tekst  np. \"%d %s %.2f\"",
    ["string.rep"] = "(s, n [, sep]) -> tekst",
    ["string.upper"] = "(s) -> tekst",
    ["string.lower"] = "(s) -> tekst",
    ["string.len"] = "(s) -> dlugosc",
    ["string.byte"] = "(s [, i, j]) -> kody",
    ["string.char"] = "(kod, ...) -> tekst",
    ["string.reverse"] = "(s) -> tekst",
    -- table
    ["table.insert"] = "(t, [poz,] v)",
    ["table.remove"] = "(t [, poz]) -> v",
    ["table.concat"] = "(t [, sep, i, j]) -> tekst",
    ["table.sort"] = "(t [, porownaj])",
    ["table.unpack"] = "(t [, i, j]) -> wartosci",
    ["table.pack"] = "(...) -> { n = ile, ... }",
    -- math
    ["math.floor"] = "(x) -> calkowita w dol",
    ["math.ceil"] = "(x) -> calkowita w gore",
    ["math.max"] = "(x, ...) -> najwieksza",
    ["math.min"] = "(x, ...) -> najmniejsza",
    ["math.random"] = "([m [, n]]) -> losowa",
    ["math.randomseed"] = "(x)",
    ["math.abs"] = "(x) -> |x|",
    ["math.sqrt"] = "(x) -> pierwiastek",
    ["math.sin"] = "(radiany) -> sinus",
    ["math.cos"] = "(radiany) -> cosinus",
    ["math.fmod"] = "(x, y) -> reszta",
    -- peripheral, rednet, redstone
    ["peripheral.find"] = "(typ [, filtr]) -> urzadzenia...  np. \"monitor\"",
    ["peripheral.wrap"] = "(strona) -> urzadzenie",
    ["peripheral.call"] = "(strona, metoda, ...) -> wynik",
    ["peripheral.getNames"] = "() -> { strony }",
    ["peripheral.getType"] = "(strona) -> typ",
    ["peripheral.hasType"] = "(strona, typ) -> bool",
    ["peripheral.isPresent"] = "(strona) -> bool",
    ["peripheral.getMethods"] = "(strona) -> { metody }",
    ["rednet.open"] = "(strona_modemu)",
    ["rednet.close"] = "([strona])",
    ["rednet.send"] = "(id, wiadomosc [, protokol]) -> ok",
    ["rednet.broadcast"] = "(wiadomosc [, protokol])",
    ["rednet.receive"] = "([protokol, limit_s]) -> id, wiadomosc, protokol",
    ["rednet.host"] = "(protokol, nazwa)",
    ["rednet.lookup"] = "(protokol [, nazwa]) -> id...",
    ["rednet.isOpen"] = "([strona]) -> bool",
    ["redstone.setOutput"] = "(strona, bool)",
    ["redstone.getInput"] = "(strona) -> bool",
    ["redstone.setAnalogOutput"] = "(strona, 0-15)",
    ["redstone.getAnalogInput"] = "(strona) -> 0-15",
    -- colors, paintutils, window, http, shell, parallel, settings
    ["colors.combine"] = "(kolor, ...) -> zbior",
    ["colors.subtract"] = "(zbior, kolor, ...) -> zbior",
    ["colors.test"] = "(zbior, kolor) -> bool",
    ["colors.toBlit"] = "(kolor) -> znak hex",
    ["colors.fromBlit"] = "(znak) -> kolor",
    ["colors.packRGB"] = "(r, g, b) -> 0xRRGGBB",
    ["colors.unpackRGB"] = "(0xRRGGBB) -> r, g, b",
    ["paintutils.loadImage"] = "(sciezka) -> obraz  (.nfp)",
    ["paintutils.drawImage"] = "(obraz, x, y)",
    ["paintutils.drawPixel"] = "(x, y [, kolor])",
    ["paintutils.drawLine"] = "(x1, y1, x2, y2 [, kolor])",
    ["paintutils.drawBox"] = "(x1, y1, x2, y2 [, kolor])",
    ["paintutils.drawFilledBox"] = "(x1, y1, x2, y2 [, kolor])",
    ["window.create"] = "(rodzic, x, y, szer, wys [, widoczne]) -> okno",
    ["http.get"] = "(url [, naglowki, binarnie]) -> odpowiedz|nil, blad",
    ["http.post"] = "(url, dane [, naglowki]) -> odpowiedz",
    ["http.request"] = "(url | { url, method, body, headers, binary })  zdarzenie http_success",
    ["http.checkURL"] = "(url) -> ok, blad",
    ["shell.run"] = "(polecenie, ...) -> ok",
    ["shell.dir"] = "() -> biezacy folder",
    ["shell.setDir"] = "(folder)",
    ["shell.resolve"] = "(sciezka) -> pelna sciezka",
    ["shell.resolveProgram"] = "(nazwa) -> sciezka",
    ["shell.getRunningProgram"] = "() -> sciezka",
    ["shell.openTab"] = "(polecenie, ...) -> id  (w Iskrze: nowe okno)",
    ["parallel.waitForAny"] = "(f1, f2, ...)  konczy po pierwszej",
    ["parallel.waitForAll"] = "(f1, f2, ...)  czeka na wszystkie",
    ["settings.get"] = "(nazwa [, domyslna]) -> wartosc",
    ["settings.set"] = "(nazwa, wartosc)",
    ["settings.save"] = "([sciezka]) -> ok",
    ["settings.define"] = "(nazwa, { description, default, type })",
    ["keys.getName"] = "(kod) -> nazwa klawisza",
    -- NexiOS: gui
    ["gui.notify"] = "(tekst [, \"info\"|\"ok\"|\"warn\"|\"error\"])  powiadomienie",
    ["gui.setTitle"] = "(tytul)  tytul okna",
    ["gui.getTitle"] = "() -> tytul",
    ["gui.open"] = "(id_aplikacji, ...)  uruchamia aplikacje",
    ["gui.openProgram"] = "(sciezka [, { title, w, h, args }])  program w nowym oknie",
    ["gui.openFile"] = "(sciezka [, id_aplikacji])  otwiera plik/folder",
    ["gui.openWith"] = "(sciezka)  okno \"Otworz za pomoca\"",
    ["gui.run"] = "(polecenie [, czekaj])  w nowym terminalu",
    ["gui.close"] = "()  zamyka wlasne okno",
    ["gui.cancelClose"] = "()  po \"terminate\": nie zamykaj (np. pytanie o zapis)",
    ["gui.isFocused"] = "() -> bool",
    ["gui.focus"] = "([pid])",
    ["gui.user"] = "() -> nazwa uzytkownika",
    ["gui.home"] = "() -> katalog domowy",
    ["gui.desktop"] = "() -> folder pulpitu",
    ["gui.config"] = "(klucz) -> wartosc  theme, wallpaper, clock...",
    ["gui.setConfig"] = "(klucz, wartosc) -> ok, blad",
    ["gui.theme"] = "() -> \"light\"|\"dark\"",
    ["gui.setWallpaper"] = "(kolor|nil)",
    ["gui.setWallpaperImage"] = "(sciezka|nil [, tryb]) -> ok, blad",
    ["gui.clipboard"] = "() -> tekst  wspolny schowek",
    ["gui.setClipboard"] = "(tekst)  kopiuje do wspolnego schowka",
    ["gui.sudo"] = "(powod, f, ...) -> ok, ...  f jako root (pyta o haslo)",
    ["gui.apps"] = "() -> { aplikacje }",
    ["gui.windows"] = "() -> { okna }",
    ["gui.graphics"] = "() -> bool  tryb pikselowy CraftOS-PC",
    -- NexiOS: ui
    ["ui.write"] = "(x, y, tekst, kolor, tlo)",
    ["ui.fill"] = "(x, y, szer, wys, kolor)",
    ["ui.center"] = "(y, tekst, kolor, tlo [, x, szer])",
    ["ui.pad"] = "(tekst, szer [, \"left\"|\"right\"|\"center\"]) -> tekst",
    ["ui.trunc"] = "(tekst, szer) -> tekst (z \"..\")",
    ["ui.wrap"] = "(tekst, szer) -> { linie }",
    ["ui.hitbox"] = "() -> hb  strefy klikniec: hb:add, hb:test(x, y)",
    ["ui.button"] = "(hb, id, x, y, napis [, styl, wylaczony]) -> szerokosc",
    ["ui.checkbox"] = "(hb, id, x, y, napis, zaznaczony) -> szerokosc",
    ["ui.radio"] = "(hb, id, x, y, napis, wybrany) -> szerokosc",
    ["ui.menu"] = "(x, y, { pozycje }) -> numer|nil",
    ["ui.dialog"] = "({ title, text, buttons }) -> numer przycisku",
    ["ui.alert"] = "(tytul, tekst)",
    ["ui.confirm"] = "(tytul, tekst [, tak, nie]) -> bool",
    ["ui.prompt"] = "(tytul, tekst [, domyslny]) -> tekst|nil",
    ["ui.password"] = "(tytul, tekst) -> haslo|nil",
    ["ui.list"] = "({ items, x, y, w, h, ... })",
    ["ui.formatSize"] = "(bajty) -> \"1.2 KB\"",
    ["ui.formatTime"] = "(sekundy) -> \"1:05\"",
    -- NexiOS: kernel
    ["kernel.spawn"] = "({ path|fn, name, args, user }) -> pid",
    ["kernel.kill"] = "(pid [, natychmiast])",
    ["kernel.list"] = "() -> { procesy }",
    ["kernel.info"] = "(pid) -> { pid, name, user, ... }",
    ["kernel.getpid"] = "() -> pid",
    ["kernel.whoami"] = "() -> uzytkownik",
    ["kernel.send"] = "(pid|nazwa, ...)  zdarzenie \"ipc\" u odbiorcy",
    ["kernel.receive"] = "([limit_s]) -> nadawca, ...",
    ["kernel.register"] = "(nazwa)  nazwa uslugi dla kernel.send",
    ["kernel.lookup"] = "(nazwa) -> pid",
    ["kernel.wait"] = "(pid) -> ok, blad",
    ["kernel.log"] = "(poziom, wiadomosc, ...)",
    ["kernel.uptime"] = "() -> sekundy",
    ["kernel.sudo"] = "(haslo, f, ...) -> ok, ...",
}
hints.SIG = SIG

-- Opis funkcji dla nazwy (np. "fs.open", "string.format", "s:sub").
function hints.signature(name)
    if not name then return nil end
    name = name:gsub("%($", "")
    local s = SIG[name]
    if s then return name .. s end
    -- metody napisow: s:sub(...) -> string.sub
    local method = name:match(":([%w_]+)$")
    if method and SIG["string." .. method] then return ":" .. method .. SIG["string." .. method] end
    return nil
end

-- Nazwa funkcji, w ktorej nawiasach stoi kursor (tekst linii przed kursorem).
function hints.callAt(before)
    local depth = 0
    for i = #before, 1, -1 do
        local c = before:sub(i, i)
        if c == ")" then
            depth = depth + 1
        elseif c == "(" then
            if depth == 0 then
                local name = before:sub(1, i - 1):match("([%a_][%w_%.:]*)%s*$")
                if not name then return nil end
                -- numer parametru = przecinki od nawiasu (poza zagniezdzeniem)
                local arg, d = 1, 0
                for k = i + 1, #before do
                    local ch = before:sub(k, k)
                    if ch == "(" or ch == "{" or ch == "[" then d = d + 1
                    elseif ch == ")" or ch == "}" or ch == "]" then d = d - 1
                    elseif ch == "," and d == 0 then arg = arg + 1 end
                end
                return name, arg
            end
            depth = depth - 1
        end
    end
    return nil
end

-- Slowa z dokumentu (nazwy zmiennych i funkcji) do podpowiedzi.
function hints.words(lines, skipY)
    local set = {}
    for i, line in ipairs(lines) do
        if i ~= skipY then
            for w in line:gmatch("[%a_][%w_]*") do
                if #w >= 3 then set[w] = true end
            end
        end
        if i > 3000 then break end
    end
    return set
end

-- Propozycje dla tekstu przed kursorem. Zwraca { {label, insert, kind} }
-- (insert - tekst dopisywany po kursorze) oraz dlugosc slowa.
function hints.complete(before, env, words)
    local expr = before:match("[%a_][%w_%.:]*$") or ""
    if expr == "" then
        if before:match("[%.:]$") then return {} end
        return {}
    end
    local out, seen = {}, {}
    local last = expr:match("[%w_]*$")
    local function add(label, insert, kind)
        if insert == "" or seen[label] then return end
        seen[label] = true
        out[#out + 1] = { label = label, insert = insert, kind = kind }
    end
    -- API (fs.op -> "en(") - tak jak Consult: textutils.complete na srodowisku
    local ok, list = pcall(textutils.complete, expr, env)
    if ok and type(list) == "table" then
        table.sort(list)
        for _, suffix in ipairs(list) do
            local kind = suffix:sub(-1) == "(" and "fn" or (suffix:sub(-1) == "." and "mod" or "var")
            add(last .. suffix, suffix, kind)
        end
    end
    if not expr:find("[%.:]") and #last >= 1 then
        for _, kw in ipairs(KEYWORDS) do
            if kw:sub(1, #last) == last then add(kw, kw:sub(#last + 1), "kw") end
        end
        local extra = {}
        for w in pairs(words or {}) do
            if w ~= last and w:sub(1, #last) == last then extra[#extra + 1] = w end
        end
        table.sort(extra)
        for _, w in ipairs(extra) do add(w, w:sub(#last + 1), "word") end
    end
    -- najpierw krotsze dopasowania z API, potem reszta (stabilnie)
    return out, #last
end

return hints
