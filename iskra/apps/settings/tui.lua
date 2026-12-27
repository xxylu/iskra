--[[
  Iskra OS - Ustawienia (wersja tekstowa)

  Uzywana na komputerach bez trybu graficznego (CC w Minecrafcie) -
  na CraftOS-PC Ustawienia sa rysowane w pikselach (main.lua).

  Wyglad w stylu macOS / iOS: po lewej pasek boczny z kolorowymi ikonami
  kategorii (u gory karta konta), po prawej strona z zaokraglonymi
  kartami, przelacznikami, przyciskami segmentowymi i "ptaszkami".
  W waskim oknie pasek boczny znika - jak na iPhonie: lista kategorii,
  a strona ma u gory przycisk "< Ustawienia".

  Strony:
    Konto       - zmiana wlasnego hasla, blokada ekranu, wylogowanie
    System      - autostart, tryb ekranu (informacja), etykieta komputera (jako root)
    Aplikacje   - instalowanie z repozytorium i odinstalowywanie (lib/appman.lua)
    Uzytkownicy - konta w systemie (dodawanie, usuwanie, hasla - jako root)
    Wyglad      - motyw jasny / ciemny, zegar na pasku zadan, cienie
    Tapeta      - obrazek, tryb wyswietlania i kolor tla
    Pulpit      - ktore aplikacje maja ikone na pulpicie, kosz, porzadkowanie ikon
    Pliki       - domyslne aplikacje dla rozszerzen plikow
  (uaktualnienia systemu w trybie tekstowym: polecenie update)

  Ustawienia wygladu, pulpitu i plikow sa osobne dla kazdego uzytkownika
  (~/.iskra/config). Zmiany systemowe wymagaja hasla roota.
]]

local args = { ... }
local users = iskra.users
local wallpaperLib = dofile(fs.combine(iskra.root, "lib/wallpaper.lua"))
local hb = ui.hitbox()
local W, H = term.getSize()
local page = "system" -- biezaca strona; nil = lista kategorii (waskie okno)
local wpList = nil
local preview = { key = nil, lines = nil, err = nil }
local message, messageLevel = nil, "ok"
local form = nil      -- formularz zmiany hasla (strona Konto)
local scroll = 0

-- Waskie okno (ponizej tej szerokosci): nawigacja jak w iOS.
local SIDEBAR_MIN_W = 45
local SW = 15         -- szerokosc paska bocznego

local ACCOUNT = { id = "account", label = "Konto", icon = "\2", color = colors.magenta }
local PAGES = {
    { id = "system", label = "System", icon = "\164", color = colors.gray },
    { id = "apps", label = "Aplikacje", icon = "\25", color = colors.cyan },
    { id = "users", label = "Uzytkownicy", icon = "\1", color = colors.green, group = true },
    { id = "look", label = "Wyglad", icon = "\4", color = colors.blue, group = true },
    { id = "wallpaper", label = "Tapeta", icon = "\30", color = colors.cyan },
    { id = "desktop", label = "Pulpit", icon = "\22", color = colors.purple },
    { id = "files", label = "Pliki", icon = "\26", color = colors.orange },
}
local ORDER = { ACCOUNT }
for _, p in ipairs(PAGES) do ORDER[#ORDER + 1] = p end

local WALLPAPERS = {
    colors.cyan, colors.lightBlue, colors.blue, colors.green,
    colors.purple, colors.brown, colors.gray, colors.black,
}

-- Kolory w stylu macOS / iOS dla motywu jasnego i ciemnego.
local PALETTES = {
    light = {
        side = colors.white, sideText = colors.black, sideSub = colors.gray,
        sel = colors.blue, selText = colors.white, selSub = colors.lightBlue,
        page = colors.lightGray, title = colors.black, head = colors.gray,
        card = colors.white, text = colors.black, sub = colors.gray, accent = colors.blue,
        btn = colors.lightGray, btnText = colors.black, seg = colors.lightGray, segText = colors.black,
        on = colors.lime, off = colors.lightGray, knob = colors.white,
        danger = colors.red, ok = colors.green, error = colors.red,
    },
    dark = {
        side = colors.gray, sideText = colors.white, sideSub = colors.lightGray,
        sel = colors.blue, selText = colors.white, selSub = colors.lightBlue,
        page = colors.black, title = colors.white, head = colors.lightGray,
        card = colors.gray, text = colors.white, sub = colors.lightGray, accent = colors.lightBlue,
        btn = colors.black, btnText = colors.white, seg = colors.black, segText = colors.white,
        on = colors.lime, off = colors.black, knob = colors.white,
        danger = colors.red, ok = colors.lime, error = colors.red,
    },
}
local P = PALETTES.light

-- Uklad biezacej klatki (liczony w draw)
local wide = true
local x0, cw = 1, W            -- obszar strony
local cardX, cardW, L, R = 1, W, 1, W  -- karta i jej wnetrze (tekst od L do R)

-- napisy z common.lua sa w UTF-8 - czcionka CC nie ma polskich liter
local function say(text, level)
    message, messageLevel = text ~= nil and ui.ascii(text) or nil, level or "ok"
end

-- Wykonuje fn jako root (pyta o haslo). Zwraca wynik fn albo nil.
local function asRoot(reason, fn, ...)
    local ok, done, a, b = pcall(gui.sudo, reason, fn, ...)
    if not ok then
        say((tostring(done):gsub("^.-:%d+: ", "")), "error")
        return nil
    end
    if not done then
        if a ~= "Anulowano" then say(a, "error") end
        return nil
    end
    return true, a, b
end

-- logika wspolna z wersja pikselowa (tapety, typy plikow, konta, system)
local C = dofile(fs.combine((type(app) == "table" and app.dir) or fs.combine(iskra.root, "apps/settings"), "common.lua")) {
    gui = gui, users = users, root = iskra.root, wallpaperLib = wallpaperLib,
    say = say, asRoot = asRoot,
    prompt = function(t, text, default, mask)
        if mask then return ui.password(t, text) end
        return ui.prompt(t, text, default)
    end,
    confirm = function(t, text, yes, no) return ui.confirm(t, text, yes, no) end,
    menu = function(x, y, items) return ui.menu(x, y, items) end,
}

-- ---------------------------------------------------------------------
-- Kontrolki
-- ---------------------------------------------------------------------
local function blitAt(x, y, ch, fg, bg)
    term.setCursorPos(x, y)
    term.blit(ch, ui.hex(fg), ui.hex(bg))
end

-- Zaokraglone konce: w rogach komorki brzegowej (pol znaku x 1/3
-- wysokosci, znaki teletekstu 128-159) przeswituje kolor tla "out".
local function capL(x, y, h, col, out)
    if h == 1 then return blitAt(x, y, "\145", out, col) end
    blitAt(x, y, "\129", out, col)
    blitAt(x, y + h - 1, "\144", out, col)
end

local function capR(x, y, h, col, out)
    if h == 1 then return blitAt(x, y, "\157", col, out) end
    blitAt(x, y, "\130", out, col)
    blitAt(x, y + h - 1, "\159", col, out)
end

local function corners(x, y, w, h, col, out)
    capL(x, y, h, col, out)
    capR(x + w - 1, y, h, col, out)
end

-- Karta (grupa wierszy) na tle strony.
local function card(y, h)
    if h <= 0 then return end
    ui.fill(cardX, y, cardW, h, P.card)
    corners(cardX, y, cardW, h, P.card, P.page)
end

-- Naglowek sekcji nad karta (jak w iOS: wersaliki, szary).
local function header(y, text)
    ui.write(cardX + 1, y, ui.trunc(text:upper(), cardW - 2), P.head, P.page)
    return y + 1
end

-- Opis pod karta.
local function footer(y, text)
    local lines = ui.wrap(text, cardW - 2)
    for i, l in ipairs(lines) do ui.write(cardX + 1, y + i - 1, l, P.head, P.page) end
    return y + #lines
end

-- Duzy tytul strony (w waskim oknie tytul jest w pasku nawigacji).
local function pageTitle(y, text)
    if not wide and page then return y end
    ui.write(cardX + 1, y, ui.trunc(text, cardW - 2), P.title, P.page)
    return y + 2
end

local function label(y, text, w, fg, x)
    x = x or L
    ui.write(x, y, ui.trunc(text, w or (R - x + 1)), fg or P.text, P.card)
end

-- Tekst wyrownany do prawej (konczy sie w kolumnie x2). Zwraca kolumne poczatku.
local function rightText(x2, y, text, fg)
    ui.write(x2 - #text + 1, y, text, fg, P.card)
    return x2 - #text + 1
end

-- Ikona kategorii: kolorowy kwadrat z bialym symbolem.
local function icon(x, y, p, bg)
    local c, fg = p.color, colors.white
    if c == bg then c, fg = colors.white, p.color end
    ui.write(x, y, p.icon, fg, c)
end

-- Przelacznik (jak w iOS): zielony z galka po prawej = wlaczony.
local function switch(id, x, y, value)
    local track = value and P.on or P.off
    ui.write(x, y, value and "  \7 " or " \7  ", P.knob, track)
    corners(x, y, 4, 1, track, P.card)
    hb:add(id, x, y, 4, 1)
end

-- Przycisk-pigulka. Zwraca szerokosc.
local function pill(id, x, y, text, bg, fg, data)
    text = " " .. text .. " "
    ui.write(x, y, text, fg, bg)
    corners(x, y, #text, 1, bg, P.card)
    if id then hb:add(id, x, y, #text, 1, data) end
    return #text
end

-- Przycisk segmentowy. opts: { { id, label }, ... }, cur - id wybranego.
local function segWidth(opts)
    local w = 0
    for _, o in ipairs(opts) do w = w + #o.label + 2 end
    return w
end

local function segmented(x, y, opts, cur)
    for i, o in ipairs(opts) do
        local sel = o.id == cur
        local bg = sel and P.sel or P.seg
        local text = " " .. o.label .. " "
        ui.write(x, y, text, sel and P.selText or P.segText, bg)
        if i == 1 then capL(x, y, 1, bg, P.card) end
        if i == #opts then capR(x + #text - 1, y, 1, bg, P.card) end
        hb:add(o.id, x, y, #text, 1)
        x = x + #text
    end
end

-- "Ptaszek" z dwoch komorek teletekstu (zaznaczona pozycja listy).
local function checkmark(x, y)
    term.setCursorPos(x, y)
    term.blit("\155\134", ui.hex(P.card) .. ui.hex(P.accent), ui.hex(P.accent) .. ui.hex(P.card))
end

local function chevron(y) ui.write(R, y, ">", P.sub, P.card) end

-- Wiersz karty z ikona, etykieta i strzalka (nawigacja).
local function navRow(id, y, p, text, sub)
    icon(L, y, p, P.card)
    label(y, text, R - L - 3 - (sub and #sub + 1 or 0), P.text, L + 2)
    if sub then rightText(R - 2, y, sub, P.sub) end
    chevron(y)
    hb:add(id, cardX, y, cardW, 1)
end

-- Wiersz-przycisk (tekst w kolorze akcentu, jak w iOS).
local function actionRow(id, y, text, fg)
    label(y, text, nil, fg or P.accent)
    hb:add(id, cardX, y, cardW, 1)
end

-- ---------------------------------------------------------------------
-- Strony
-- ---------------------------------------------------------------------
-- Podglad: tapeta liczona dla prawdziwego ekranu i zmniejszona do ramki.
local function previewLines(path, mode, base, pw, ph)
    local scr = kernel.screen()
    local key = table.concat({ tostring(path), mode, base, pw, ph, scr.w, scr.h }, "|")
    if preview.key == key then return preview.lines, preview.err end
    preview.key, preview.lines, preview.err = key, nil, nil
    local img
    if path then
        local err
        img, err = C.loadWallpaper(path)
        if not img then
            preview.err = ui.ascii(err)
            return nil, preview.err
        end
    end
    local full = wallpaperLib.render(img, mode, scr.w, scr.h - 1, base)
    local small = { w = scr.w, h = #full, rows = full, pixel = false }
    preview.lines = wallpaperLib.render(small, "stretch", pw, ph, base)
    return preview.lines
end

-- Miniatura motywu: tapeta, okno ze "swiatlami" i linijkami tekstu.
local function themeTile(x, y, name)
    local wp, body = "9", "0"
    if name == "dark" then wp, body = "f", "7" end
    local fg, bg = wp .. ("8"):rep(8) .. wp, wp .. body:rep(8) .. wp
    term.setCursorPos(x, y)
    term.blit("      \7\7\7 ", wp .. "bbbbb" .. "15e" .. wp, wp .. ("b"):rep(8) .. wp)
    term.setCursorPos(x, y + 1)
    term.blit("  \140\140\140\140\140   ", fg, bg)
    term.setCursorPos(x, y + 2)
    term.blit("  \140\140\140     ", fg, bg)
    corners(x, y, 10, 3, 2 ^ tonumber(wp, 16), P.card)
end

local function drawLook(y)
    y = pageTitle(y, "Wyglad")
    local theme = gui.config("theme")
    y = header(y, "Motyw")
    card(y, 6)
    local tw = 10
    local x1 = L + math.max(0, math.floor((R - L + 1 - 2 * tw - 4) / 2))
    for i, t in ipairs { { "light", "Jasny" }, { "dark", "Ciemny" } } do
        local x = x1 + (i - 1) * (tw + 4)
        themeTile(x, y + 1, t[1])
        local lx = x + math.floor((tw - #t[2] - 2) / 2)
        if theme == t[1] then
            pill(nil, lx, y + 4, t[2], P.sel, P.selText)
        else
            ui.write(lx + 1, y + 4, t[2], P.text, P.card)
        end
        hb:add("theme:" .. t[1], x, y + 1, tw, 4)
    end
    y = y + 7

    y = header(y, "Pasek zadan i okna")
    card(y, 2)
    local opts = { { id = "clock:game", label = "Czas gry" }, { id = "clock:real", label = "Rzeczywisty" } }
    if segWidth(opts) + 7 > R - L + 1 then opts[1].label, opts[2].label = "Gra", "Real" end
    label(y, "Zegar", R - L - segWidth(opts))
    segmented(R - segWidth(opts) + 1, y, opts, gui.config("clock") == "real" and "clock:real" or "clock:game")
    label(y + 1, "Cienie okien i menu", R - L - 5)
    hb:add("shadows", cardX, y + 1, cardW, 1)
    switch("shadows", R - 3, y + 1, gui.config("shadows") ~= false)
    return y + 2
end

-- Probka koloru tapety: zaokraglona "pigulka" z kropka, gdy wybrana.
local function swatch(x, y, c, selected)
    local dark = c == colors.black or c == colors.gray or c == colors.blue or c == colors.purple
        or c == colors.brown or c == colors.green
    if c == P.card then
        -- kolor jak tlo karty: sam obrys
        local ring = selected and P.accent or P.sub
        term.setCursorPos(x, y)
        term.blit("\153\140\153", ui.hex(P.card):rep(2) .. ui.hex(ring), ui.hex(ring):rep(2) .. ui.hex(P.card))
    else
        ui.write(x, y, selected and " \7 " or "   ", dark and colors.white or colors.black, c)
        corners(x, y, 3, 1, c, P.card)
    end
    hb:add("wp:" .. c, x, y, 3, 1)
end

local function drawWallpaper(y)
    y = pageTitle(y, "Tapeta")
    wpList = wpList or C.findWallpapers()
    local cur = gui.config("wallpaperImage")
    local mode = gui.config("wallpaperMode")
    local base = colors.toBlit(gui.config("wallpaper"))
    -- podglad i tryb
    local inner = R - L + 1
    local pw = math.max(10, math.min(16, math.floor(inner / 2)))
    local scr = kernel.screen()
    local ph = math.max(3, math.min(6, math.floor(pw * (scr.h - 1) / scr.w * 2 / 3 + 0.5)))
    card(y, ph + 2)
    local lines, err = previewLines(cur, mode, base, pw, ph)
    for r = 1, ph do
        if lines then
            term.setCursorPos(L, y + r)
            term.blit(lines[r][1], lines[r][2], lines[r][3])
        else
            ui.write(L, y + r, (" "):rep(pw), P.text, P.btn)
        end
    end
    if lines then
        -- zaokraglone rogi podgladu (w kolorze tla jego narozy)
        local function at(r, c) return 2 ^ tonumber(lines[r][3]:sub(c, c), 16) end
        blitAt(L, y + 1, "\129", P.card, at(1, 1))
        blitAt(L + pw - 1, y + 1, "\130", P.card, at(1, pw))
        blitAt(L, y + ph, "\144", P.card, at(ph, 1))
        blitAt(L + pw - 1, y + ph, "\159", at(ph, pw), P.card)
    else
        corners(L, y + 1, pw, ph, P.btn, P.card)
    end
    if err then
        local el = ui.wrap(err, pw - 2)
        for i = 1, math.min(#el, ph) do ui.write(L + 1, y + i, el[i], P.error, P.btn) end
    end
    local tx = L + pw + 2
    local tw = R - tx + 1
    label(y + 1, C.wallpaperName(cur), tw, P.text, tx)
    -- tapeta rysowana (.iwp) zawsze wypelnia ekran - tryb nie ma znaczenia
    local drawn = cur and wallpaperLib.ext(cur) == "iwp"
    label(y + 2, drawn and (gui.graphics() and "Rysowana" or "Rysowana (uproszcz.)")
        or (cur and "Obrazek" or "Bez obrazka"), tw, P.sub, tx)
    if cur and not drawn then
        pill("wpmode", tx, y + ph, ui.trunc(wallpaperLib.MODE_LABEL[mode], tw - 4) .. " \18", P.btn, P.btnText)
    end
    y = y + ph + 3

    -- kolor tla
    y = header(y, "Kolor tla")
    local perRow = math.max(1, math.floor((inner + 1) / 4))
    local rows = math.ceil(#WALLPAPERS / perRow)
    card(y, rows + 1)
    local wp = gui.config("wallpaper")
    for i, c in ipairs(WALLPAPERS) do
        local r, col = math.floor((i - 1) / perRow), (i - 1) % perRow
        swatch(L + col * 4, y + r, c, c == wp)
    end
    actionRow("wp:default", y + rows, "Kolor domyslny motywu")
    y = y + rows + 2

    -- lista obrazkow
    y = header(y, "Obrazek")
    card(y, #wpList + 2)
    for i, e in ipairs(wpList) do
        local ry = y + i - 1
        label(ry, e.label, R - L - 2, P.text)
        if e.path == cur then checkmark(R - 1, ry) end
        hb:add("wpitem", cardX, ry, cardW, 1, e)
    end
    actionRow("wppath", y + #wpList, "Inny plik...")
    actionRow("wprescan", y + #wpList + 1, "Odswiez liste")
    return y + #wpList + 2
end

local function drawDesktop(y)
    y = pageTitle(y, "Pulpit")
    y = header(y, "Ikony aplikacji")
    local list = gui.apps()
    card(y, #list)
    for i, app in ipairs(list) do
        local ry = y + i - 1
        local c = app.color or colors.gray
        ui.write(L, ry, " ", nil, c == P.card and P.sub or c)
        label(ry, app.name, R - L - 4, P.text, L + 2)
        if app.desktop then checkmark(R - 1, ry) end
        hb:add("icon:" .. app.id, cardX, ry, cardW, 1)
    end
    y = y + #list
    y = footer(y, "Zaznaczone aplikacje maja ikone na pulpicie.") + 1
    card(y, 1)
    label(y, "Kosz na pulpicie", R - L - 5)
    hb:add("trashicon", cardX, y, cardW, 1)
    switch("trashicon", R - 3, y, gui.config("trashIcon") ~= false)
    y = y + 2
    card(y, 1)
    actionRow("arrange", y, "Uporzadkuj ikony")
    return footer(y + 1, "Ikony mozna tez przeciagac myszka po pulpicie.")
end

local function drawFiles(y)
    y = pageTitle(y, "Pliki")
    y = header(y, "Domyslne aplikacje")
    local types = C.fileTypes()
    card(y, #types)
    for i, t in ipairs(types) do
        local ry = y + i - 1
        local name = ui.trunc(t.app, math.max(4, R - L - 10))
        label(ry, "." .. t.ext, R - L - #name - 3, P.text)
        rightText(R - 2, ry, name, t.chosen and P.accent or P.sub)
        chevron(ry)
        hb:add("type", cardX, ry, cardW, 1, t)
    end
    return footer(y + #types, "Kliknij typ pliku, aby wybrac aplikacje. Szara nazwa - wybor automatyczny.")
end

local function drawAccount(y)
    local me = gui.user()
    y = pageTitle(y, "Konto")
    card(y, 2)
    icon(L, y, ACCOUNT, P.card)
    label(y, tostring(me), nil, P.text, L + 2)
    label(y + 1, "Katalog domowy: " .. gui.home(), nil, P.sub, L + 2)
    y = y + 3

    y = header(y, "Zmiana hasla")
    if not form then
        local fields = {}
        if me ~= "root" then fields[#fields + 1] = { id = "old", label = "Obecne", mask = "*" } end
        fields[#fields + 1] = { id = "new", label = "Nowe", mask = "*" }
        fields[#fields + 1] = { id = "new2", label = "Powtorz", mask = "*" }
        form = ui.form { fields = fields, labelW = 9, gap = 1 }
    end
    local n = #form.fields
    card(y, n + 1)
    form.bg = P.card
    form:layout(L, y, R - L + 1)
    local bw = #"Zmien haslo" + 2
    pill("passwd", R - bw + 1, y + n, "Zmien haslo", P.sel, P.selText)
    y = y + n + 2

    card(y, 2)
    actionRow("lock", y, "Zablokuj ekran")
    actionRow("logout", y + 1, "Wyloguj", P.danger)
    return y + 2
end

local function drawUsers(y)
    y = pageTitle(y, "Uzytkownicy")
    y = header(y, "Konta w systemie")
    local list = users.list()
    local sessions = C.sessionStates()
    card(y, #list)
    for i, name in ipairs(list) do
        local ry = y + i - 1
        local state = sessions[name] or ""
        icon(L, ry, { icon = "\2", color = name == "root" and colors.red or colors.green }, P.card)
        label(ry, name, R - L - #state - 5, P.text, L + 2)
        rightText(R - 2, ry, state, P.sub)
        chevron(ry)
        hb:add("user", cardX, ry, cardW, 1, name)
    end
    y = y + #list + 1
    card(y, 1)
    actionRow("useradd", y, "Dodaj konto...")
    return footer(y + 1, "Kliknij konto, aby zmienic haslo albo je usunac. Zmiany wymagaja hasla roota.")
end

local function drawSystem(y)
    y = pageTitle(y, "System")
    card(y, 3)
    icon(L, y, PAGES[1], P.card)
    label(y, "Iskra OS " .. iskra.version, nil, P.text, L + 2)
    label(y + 1, "Jadro " .. kernel.version, nil, P.sub, L + 2)
    local cl = os.getComputerLabel()
    label(y + 2, "Komputer #" .. os.getComputerID() .. (cl and (" \"" .. cl .. "\"") or ""), nil, P.sub, L + 2)
    y = y + 4

    y = header(y, "Ustawienia systemowe")
    -- tryb ekranu nie jest do wyboru: na CraftOS-PC zawsze graficzny
    local gfx = gui.graphics()
    local n = 4
    card(y, n)
    -- przelaczniki nie leza jeden pod drugim (zlalyby sie w jeden pasek)
    local ry = y
    label(ry, "Uruchamiaj przy starcie", R - L - 5)
    hb:add("autostart", cardX, ry, cardW, 1)
    switch("autostart", R - 3, ry, C.autostart())
    ry = ry + 1
    local def = settings.get("iskra.theme") == "dark" and "deftheme:dark" or "deftheme:light"
    local opts = { { id = "deftheme:light", label = "Jasny" }, { id = "deftheme:dark", label = "Ciemny" } }
    label(ry, "Domyslny motyw", R - L - segWidth(opts))
    segmented(R - segWidth(opts) + 1, ry, opts, def)
    ry = ry + 1
    local modeText = gfx and "Graficzny" or "Tekstowy"
    label(ry, "Tryb ekranu", R - L - #modeText - 1)
    rightText(R, ry, modeText, P.sub)
    ry = ry + 1
    local cur = cl or "brak"
    label(ry, "Etykieta", R - L - 3)
    rightText(R - 2, ry, ui.trunc(cur, math.max(4, R - L - 12)), P.sub)
    chevron(ry)
    hb:add("label", cardX, ry, cardW, 1)
    return footer(y + n, (gfx and "" or "Ten komputer nie ma trybu graficznego (wymaga CraftOS-PC). ")
        .. "Domyslny motyw dotyczy nowych kont. Zmiany wymagaja hasla roota.")
end

-- Aplikacje (common.lua, lib/appman.lua): lista z przyciskami.
local appList = nil
local function drawApps(y)
    y = pageTitle(y, "Aplikacje")
    if not appList then appList = C.apps() end
    local groups = {}
    for _, a in ipairs(appList) do
        groups[a.group] = groups[a.group] or {}
        table.insert(groups[a.group], a)
    end
    for gi = 1, 3 do
        local g = groups[gi]
        if g then
            y = header(y, ui.ascii(C.APP_GROUPS[gi]))
            card(y, #g)
            for i, a in ipairs(g) do
                local ry = y + i - 1
                local c = a.installed and (a.color or colors.gray) or P.sub
                ui.write(L, ry, " ", nil, c == P.card and P.sub or c)
                local right
                if a.system and a.installed then
                    right = "systemowa"
                    rightText(R, ry, right, P.sub)
                elseif a.installed then
                    right = " Odinstaluj "
                    pill("app:uninstall", R - #right + 1, ry, "Odinstaluj", P.btn, P.btnText, a)
                else
                    right = " Zainstaluj "
                    pill("app:install", R - #right + 1, ry, "Zainstaluj", P.sel, P.selText, a)
                end
                label(ry, ui.ascii(a.name), R - L - #right - 3, a.installed and P.text or P.sub, L + 2)
            end
            y = y + #g + 1
        end
    end
    return footer(y - 1, "Aplikacje z repozytorium github.com/" .. C.appman.update.source()
        .. ". Systemowych nie mozna odinstalowac. Zmiany wymagaja hasla roota.")
end

-- Lista kategorii (waskie okno, jak ekran glowny Ustawien w iOS).
local function drawRoot(y)
    y = pageTitle(y, "Ustawienia")
    card(y, 2)
    icon(L, y, ACCOUNT, P.card)
    label(y, tostring(gui.user()), R - L - 3, P.text, L + 2)
    label(y + 1, "Konto i haslo", R - L - 3, P.sub, L + 2)
    chevron(y)
    hb:add("page:account", cardX, y, cardW, 2)
    y = y + 3
    local groups, cur = {}, nil
    for _, p in ipairs(PAGES) do
        if p.group or not cur then
            cur = {}
            groups[#groups + 1] = cur
        end
        cur[#cur + 1] = p
    end
    for _, g in ipairs(groups) do
        card(y, #g)
        for i, p in ipairs(g) do navRow("page:" .. p.id, y + i - 1, p, p.label) end
        y = y + #g + 1
    end
    return y - 1
end

local DRAW = {
    look = drawLook, wallpaper = drawWallpaper, desktop = drawDesktop, files = drawFiles,
    account = drawAccount, users = drawUsers, system = drawSystem, apps = drawApps,
}

local function drawSidebar()
    ui.fill(1, 1, SW, H, P.side)
    local y = 2
    -- karta konta u gory (jak konto Apple w macOS)
    local sel = page == "account"
    local bg = sel and P.sel or P.side
    ui.fill(1, y, SW, 2, bg)
    icon(2, y, ACCOUNT, bg)
    ui.write(4, y, ui.trunc(tostring(gui.user()), SW - 4), sel and P.selText or P.sideText, bg)
    ui.write(4, y + 1, ui.trunc("Twoje konto", SW - 4), sel and P.selSub or P.sideSub, bg)
    if sel then corners(1, y, SW, 2, bg, P.side) end
    hb:add("page:account", 1, y, SW, 2)
    y = y + 3
    for _, p in ipairs(PAGES) do
        if p.group then y = y + 1 end
        sel = page == p.id
        bg = sel and P.sel or P.side
        ui.fill(1, y, SW, 1, bg)
        icon(2, y, p, bg)
        ui.write(4, y, ui.trunc(p.label, SW - 4), sel and P.selText or P.sideText, bg)
        if sel then corners(1, y, SW, 1, bg, P.side) end
        hb:add("page:" .. p.id, 1, y, SW, 1)
        y = y + 1
    end
    if y < H then
        ui.write(2, H, ui.trunc("Iskra OS " .. iskra.version, SW - 2), P.sideSub, P.side)
    end
end

local function pageLabel(id)
    for _, p in ipairs(ORDER) do if p.id == id then return p.label end end
    return ""
end

local function draw()
    W, H = term.getSize()
    P = PALETTES[ui.themeName] or PALETTES.light
    wide = W >= SIDEBAR_MIN_W
    if wide and not page then page = PAGES[1].id end
    hb:clear()
    x0 = wide and SW + 1 or 1
    cw = W - x0 + 1
    cardX, cardW = x0 + 1, cw - 2
    L, R = cardX + 1, cardX + cardW - 2
    if wide then drawSidebar() end
    ui.fill(x0, 1, cw, H, P.page)

    -- tresc strony (przewijana); w waskim oknie pod paskiem nawigacji
    local top = (not wide and page) and 2 or 1
    local y0 = top + 1 - scroll
    local last = (page and DRAW[page] or drawRoot)(y0)
    local maxScroll = math.max(0, (last - y0 + 2) - (H - top + 1))
    if scroll > maxScroll then
        scroll = maxScroll
        return draw()
    end

    if not wide and page then
        ui.fill(1, 1, W, 1, P.page)
        hb:add("nop", 1, 1, W, 1)
        local name = pageLabel(page)
        ui.write(2, 1, "< Ustawienia", P.accent, P.page)
        hb:add("back", 1, 1, 13, 1)
        -- tytul na srodku, o ile nie zachodzi na przycisk powrotu
        if math.floor((W - #name) / 2) >= 15 then ui.center(1, name, P.title, P.page) end
    end
    if message then
        local text = ui.trunc(message, cw - 6)
        local bw = #text + 4
        local bx = x0 + math.floor((cw - bw) / 2)
        ui.fill(x0, H, cw, 1, P.page)
        ui.write(bx, H, "  " .. text .. " ", P.text, P.card)
        ui.write(bx + 1, H, "\7", messageLevel == "error" and P.error or P.ok, P.card)
        capL(bx, H, 1, P.card, P.page)
        capR(bx + bw - 1, H, 1, P.card, P.page)
        hb:add("nop", x0, H, cw, 1)
    end
    if page == "account" and form then
        form:draw()
        -- zaokraglone pola tekstowe; kursor wraca do aktywnego pola
        for _, fl in ipairs(form.fields) do
            capL(fl.fx, fl.y, 1, ui.theme.field, P.card)
            capR(fl.fx + fl.fw - 1, fl.y, 1, ui.theme.field, P.card)
        end
        local fl = form.fields[form.cur]
        if fl and fl.tf then fl.tf.focus() end
    else
        term.setCursorBlink(false)
    end
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function openPage(id)
    page = id
    scroll = 0
    if form then form:blur() end
    form = nil
    if id == "wallpaper" then wpList = nil end
    if id == "apps" then appList = nil end
end

-- Instalacja aplikacji: haslo roota, pobieranie (postep na dole), zapis.
local function installApp(a)
    if not asRoot(C.APP_ROOT, function() return true end) then return end
    local upd = C.appman.update
    local t = upd.task(C.appman.download, a.id)
    local ok, res = upd.wait(t, function(tt)
        say(tt.total > 0 and ("Pobieranie " .. tt.count .. " z " .. tt.total) or "Laczenie z repozytorium...")
        draw()
    end)
    message = nil
    if not ok then
        say("Instalacja nie powiodla sie: " .. tostring(res), "error")
    else
        C.finishInstall(res, a.name)
    end
    appList = nil
end

-- zmiana wlasnego hasla (sprawdzenie i komunikaty - common.lua)
local function changePassword()
    local r = C.changePassword(form:values())
    if r == "ok" then
        form = nil
    elseif r == "mismatch" then
        form:set("new2", "")
    elseif r == "failed" and form.fields[1].id == "old" then
        form:set("old", "")
    end
end

local function onClick(button, x, y)
    local id, data = hb:test(x, y)
    if not id then
        if page == "account" and form then form:event("mouse_click", button, x, y) end
        return
    end
    if id == "nop" then return end
    message = nil
    if id:sub(1, 5) == "page:" then
        openPage(id:sub(6))
    elseif id == "back" then
        openPage(nil)
    elseif id == "wpmode" then
        local items = {}
        for _, m in ipairs(wallpaperLib.MODES) do
            items[#items + 1] = { label = wallpaperLib.MODE_LABEL[m] .. (m == gui.config("wallpaperMode") and " \7" or "") }
        end
        local c = ui.menu(x, y + 1, items)
        if c then gui.setConfig("wallpaperMode", wallpaperLib.MODES[c]) end
    elseif id == "wprescan" then
        wpList = nil
    elseif id == "wppath" then
        if C.wallpaperFromFile() then wpList = nil end
    elseif id == "type" then
        C.chooseApp(data, x, y + 1)
    elseif id == "passwd" then
        changePassword()
    elseif id == "user" then
        C.userMenu(data, x, y + 1)
    elseif id == "app:install" then
        installApp(data)
    elseif id == "app:uninstall" then
        C.uninstallApp(data)
        appList = nil
    else
        C.click(id, data) -- motyw, tapeta, ikony, konta, system (common.lua)
    end
end

-- ---------------------------------------------------------------------
-- Petla glowna
-- ---------------------------------------------------------------------
-- "settings look" (np. z menu pulpitu "Tapeta...") otwiera wybor tapety
if args[1] == "look" or args[1] == "wallpaper" then
    page = "wallpaper"
elseif args[1] then
    for _, p in ipairs(ORDER) do if p.id == args[1] then page = p.id end end
end
draw()
while true do
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if name == "mouse_click" then
        onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_scroll" then
        scroll = math.max(0, scroll + ev[2] * 2)
    elseif page == "account" and form and (name == "key" or name == "char" or name == "paste" or name == "key_up") then
        if form:event(table.unpack(ev, 1, ev.n)) == "submit" then changePassword() end
    elseif name == "key" and (ev[2] == keys.pageUp or ev[2] == keys.pageDown) then
        scroll = math.max(0, scroll + (ev[2] == keys.pageUp and -(H - 2) or (H - 2)))
    elseif name == "key" and wide and (ev[2] == keys.up or ev[2] == keys.down) then
        -- strzalki: poprzednia / nastepna strona z paska bocznego
        for i, p in ipairs(ORDER) do
            if p.id == page then
                openPage(ORDER[(i + (ev[2] == keys.up and -2 or 0)) % #ORDER + 1].id)
                break
            end
        end
    elseif name == "key" and not wide and page and ev[2] == keys.backspace then
        openPage(nil)
    end
    draw()
end
