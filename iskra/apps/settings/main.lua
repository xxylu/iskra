--[[
  NexiOS - Ustawienia (wersja graficzna)

  Okno w trybie graficznym CraftOS-PC (256 kolorow), rysowane w pikselach
  biblioteka lib/pui.lua. Wyglad jak Ustawienia systemowe macOS: po lewej
  pasek boczny z kolorowymi ikonami kategorii (u gory karta konta), po
  prawej strona z zaokraglonymi kartami, przelacznikami, przyciskami
  segmentowymi, polami tekstowymi i "ptaszkami"; element pod kursorem
  jest podswietlony. Napisy z polskimi literami (czcionka proporcjonalna).
  W waskim oknie pasek boczny znika - jak na iPhonie: lista kategorii,
  a strona ma u gory przycisk powrotu.

  Strony:
    Konto       - zmiana wlasnego hasla, blokada ekranu, wylogowanie
    System      - autostart, domyslny motyw, etykieta komputera (jako root)
    Aplikacje   - instalowanie z repozytorium i odinstalowywanie aplikacji
                  (lib/appman.lua; systemowych nie mozna odinstalowac)
    Uaktualnienia - nowa wersja z GitHuba (lib/update.lua), instalacja jako root;
                  kanal: wersje stabilne (galaz main) albo beta (galaz test)
    Uzytkownicy - konta w systemie (dodawanie, usuwanie, hasla - jako root)
    Wyglad      - motyw jasny / ciemny, zegar na pasku zadan, cienie
    Tapeta      - obrazek (podglad w pikselach), tryb wyswietlania, kolor tla
    Ekran       - rozdzielczosc i skala pulpitu, odswiezanie okna CraftOS-PC
                  (gui.refreshRate), monitory i kopia pulpitu na nich
                  (gui.display / gui.setDisplay, gui/display.lua)
    Pulpit      - ktore aplikacje maja ikone na pulpicie, kosz, porzadkowanie
    Pliki       - domyslne aplikacje dla rozszerzen plikow

  Ustawienia wygladu, pulpitu i plikow sa osobne dla kazdego uzytkownika
  (~/.iskra/config). Zmiany systemowe wymagaja hasla roota.

  Bez trybu graficznego (CC w Minecrafcie) uruchamiana jest wersja
  tekstowa z tui.lua.
]]

local args = { ... }

if not (gui.graphics() and term.setGraphicsMode) then
    local dir = (type(app) == "table" and app.dir) or fs.combine(iskra.root, "apps/settings")
    local env = _ENV or (getfenv and getfenv(1)) or _G
    local fn, err = loadfile(fs.combine(dir, "tui.lua"), nil, env)
    if not fn then error(err, 0) end
    return fn(table.unpack(args))
end

local ROOT = iskra.root
local pui = dofile(fs.combine(ROOT, "lib/pui.lua"))
local wallpaperLib = dofile(fs.combine(ROOT, "lib/wallpaper.lua"))
local updLib = dofile(fs.combine(ROOT, "lib/update.lua"))
local FONT_DATA = dofile(fs.combine(ROOT, "lib/font.lua"))
local users = iskra.users
local F = pui.font(FONT_DATA)
local floor, min, max, ceil = math.floor, math.min, math.max, math.ceil

term.setGraphicsMode(2)
local PW, PH = term.getSize(true)
local S = pui.surface(PW, PH, 0)
local hb = pui.hitbox()

-- Paleta okna: kolory ikon (206-253, jak na pulpicie) i kolory
-- interfejsu (od 16, przydzielane na biezaco - takze do wygladzania).
local ICON_PAL = pui.iconPalette(fs.combine(ROOT, "icons/paleta.txt"))
for i, v in pairs(ICON_PAL) do term.setPaletteColor(i, v) end
local pal = pui.palette(16, 205, function(i, hex) term.setPaletteColor(i, hex) end)
for i, v in pairs(ICON_PAL) do pal:define(i, v) end

-- ---------------------------------------------------------------------
-- Kolory (jak w macOS / iOS)
-- ---------------------------------------------------------------------
local THEMES = pui.THEMES   -- wspolne kolory wszystkich aplikacji
-- kolory ikon kategorii i awatarow
local CAT = {
    account = 0xAF52DE, look = 0x0A84FF, wallpaper = 0x32ADE6, display = 0x30B0C7, desktop = 0x5E5CE6,
    files = 0xFF9F0A, users = 0x34C759, system = 0x8E8E93, updates = 0xFF453A, apps = 0x00A6A0,
}

local TH, kit, themeName = {}, nil, nil
local preview = { key = nil }

local function applyTheme()
    themeName = gui.config("theme") == "dark" and "dark" or "light"
    pal:reset()
    -- TH zmieniany w miejscu: kontrolki (kit) i otwarte okna modalne
    -- od razu widza nowe kolory
    for k in pairs(TH) do TH[k] = nil end
    for k, v in pairs(THEMES[themeName]) do TH[k] = pal:color(v) end
    TH.cat = {}
    for k, v in pairs(CAT) do TH.cat[k] = pal:color(v) end
    kit = kit or pui.kit(F, pal, TH)
    preview.key = nil
    S:invalidate()
end

-- ---------------------------------------------------------------------
-- Strony i stan
-- ---------------------------------------------------------------------
local ACCOUNT = { id = "account", label = "Konto", sym = "person" }
local PAGES = {
    { id = "system", label = "System", sym = "gear" },
    { id = "apps", label = "Aplikacje", sym = "download" },
    { id = "updates", label = "Uaktualnienia", sym = "refresh" },
    { id = "users", label = "Użytkownicy", sym = "users", group = true },
    { id = "look", label = "Wygląd", sym = "look", group = true },
    { id = "wallpaper", label = "Tapeta", sym = "picture" },
    { id = "display", label = "Ekran", sym = "monitor" },
    { id = "desktop", label = "Pulpit", sym = "grid" },
    { id = "files", label = "Pliki", sym = "folder" },
}
local ORDER = { ACCOUNT }
for _, p in ipairs(PAGES) do ORDER[#ORDER + 1] = p end

local WALLPAPERS = {
    colors.cyan, colors.lightBlue, colors.blue, colors.green,
    colors.purple, colors.brown, colors.gray, colors.black,
}
local MODE_LABEL = { fill = "Wypełnij", stretch = "Rozciągnij", fit = "Dopasuj", center = "Wyśrodkuj", tile = "Kafelki" }

local page = nil      -- biezaca strona; nil = lista kategorii (waskie okno)
local scroll, contentH = 0, 0
local side = { scroll = 0, h = 0, follow = false } -- przewijanie paska bocznego
local hover = nil     -- klucz strefy pod kursorem
local message, messageLevel, messageTimer = nil, "ok", nil
local form = nil      -- pola zmiany hasla (strona Konto)
local focusField = nil
local blink, blinkTimer = true, nil
local wpList = nil
local appIcons = {}

-- uklad biezacej klatki (liczony w render)
local SBW, NAVH, RH = 100, 22, 18
local wide = true
local CX, CW, VY, VH = 0, PW, 0, PH       -- obszar strony i jej widoczna czesc
local cardX, cardW, L, R = 0, PW, 0, PW   -- karta i jej wnetrze (od L do R wlacznie)

local appCtx = { S = S }   -- dla okien modalnych (menu, dialogi)

local function say(text, level)
    message, messageLevel = tostring(text), level or "ok"
    if messageTimer then os.cancelTimer(messageTimer) end
    messageTimer = os.startTimer(4)
end

local function sysIndex(c) return tonumber(colors.toBlit(c), 16) or 15 end

-- Wykonuje fn jako root (okno z haslem roota). Zwraca true i wyniki fn albo nil.
local function asRoot(reason, fn, ...)
    local fargs = table.pack(...)
    local function run(pw) return table.pack(pcall(kernel.sudo, pw, fn, table.unpack(fargs, 1, fargs.n))) end
    local res
    if kernel.sudoValid() then
        res = run(nil)
    else
        local text = reason or "Ta operacja wymaga uprawnień roota."
        for attempt = 1, 3 do
            local pw = kit:prompt(appCtx, "Hasło roota", attempt == 1 and text or ("Nieprawidłowe hasło. " .. text), nil, true)
            if not pw then return nil end
            res = run(pw)
            if not res[1] or res[2] then break end
        end
    end
    if not res[1] then
        say((tostring(res[2]):gsub("^.-:%d+: ", "")), "error")
        return nil
    end
    if not res[2] then
        say(res[3] or "Nieprawidłowe hasło roota", "error")
        return nil
    end
    return true, res[3], res[4]
end

-- logika wspolna z wersja tekstowa (tapety, typy plikow, konta, system)
local C = dofile(fs.combine((type(app) == "table" and app.dir) or fs.combine(ROOT, "apps/settings"), "common.lua")) {
    gui = gui, users = users, root = ROOT, wallpaperLib = wallpaperLib,
    say = say, asRoot = asRoot,
    prompt = function(t, text, default, mask) return kit:prompt(appCtx, t, text, default, mask) end,
    confirm = function(t, text, yes, no, danger) return kit:confirm(appCtx, t, text, yes, no, danger) end,
    menu = function(x, y, items) return kit:menu(appCtx, x, y, items) end,
}

-- ---------------------------------------------------------------------
-- Elementy strony
-- ---------------------------------------------------------------------
local function title(y, text)
    if not wide and page then return y end
    S:text(F, cardX + 2, y + 2, text, TH.text, true)
    return y + 9 + 10
end

-- naglowek sekcji nad karta (jak w iOS: wersaliki, szary)
local function header(y, text)
    S:text(F, cardX + 8, y + 1, pui.upper(text), TH.head)
    return y + 8 + 4
end

local function card(y, h) S:box(cardX, y, cardW, h, 7, TH.card, TH.cardBorder, pal, TH.page) end
local function sep(y) S:fill(L, y, R - L + 1, 1, TH.sep) end

-- opis pod karta
local function footer(y, text, fg)
    local lines = F:wrap(text, cardW - 16)
    for i, l in ipairs(lines) do S:text(F, cardX + 8, y + 5 + (i - 1) * 10, l, fg or TH.sub) end
    return y + 5 + #lines * 10 + 2
end

-- strefa klikniecia wiersza karty (z podswietleniem pod kursorem)
local function rowZone(id, y, data, key, h)
    key = key or id
    h = h or RH
    if hover == key then S:rrect(cardX + 3, y + 1, cardW - 6, h - 2, 5, TH.hover, pal) end
    hb:add(id, cardX, y, cardW, h, data, key)
end

local function label(y, text, maxW, fg, x)
    x = x or L
    S:text(F, x, y + 6, F:fit(text, maxW or (R - x + 1)), fg or TH.text)
end

local function rightText(x2, y, text, fg)
    local w = F:width(text)
    S:text(F, x2 - w + 1, y + 6, text, fg or TH.sub)
    return x2 - w + 1
end

local function chevron(y) S:symbol("chevR", R - 3, y + 7, TH.sub) end
local function check(y) S:symbol("check", R - 6, y + 6, TH.accent) end

-- ikona kategorii: zaokraglony kwadrat w kolorze kategorii z bialym symbolem
local function catIcon(x, y, p, size)
    size = size or 12
    S:rrect(x, y, size, size, 3, TH.cat[p.id] or TH.sub, pal)
    local sym = pui.SYMBOLS[p.sym]
    if sym then S:symbol(p.sym, x + floor((size - sym.w) / 2), y + floor((size - sym.h + 1) / 2), 0) end
end

-- kolor jak na ekranie logowania i w menu Start (pui.avatarHex)
local function avatarColor(name) return pal:color(pui.avatarHex(name)) end

local function avatar(x, y, d, name, color)
    S:disc(x, y, d, color or avatarColor(name), pal)
    local ch = (name:sub(1, 1) or "?"):upper()
    local bold = d >= 16
    S:text(F, x + floor((d - F:width(ch, bold)) / 2), y + floor((d - 7) / 2), ch, 0, bold)
end

-- wiersz-przycisk (tekst w kolorze akcentu, jak w iOS)
local function actionRow(id, y, text, fg)
    rowZone(id, y)
    label(y, text, nil, fg or TH.accent)
end

-- przycisk z lista (jak NSPopUpButton): etykieta i strzalki gora/dol
local function popupButton(id, x, y, w, text)
    local fill = hover == id and pal:mix(TH.btn, TH.text, 0.08) or TH.btn
    S:rrect(x, y + 1, w, 14, 4, TH.btnShadow, pal, TH.card)
    S:rrect(x, y, w, 14, 4, fill, pal, TH.card)
    S:text(F, x + 7, y + 4, F:fit(text, w - 22), TH.btnText)
    S:symbol("updown", x + w - 11, y + 4, TH.btnText)
    hb:add(id, x, y, w, 15)
end

local function button(id, x, y, text, style, data)
    local w = F:width(text) + 16
    kit:button(S, x, y, text, style, w, hover == id, TH.card)
    hb:add(id, x, y, w, 15, data)
    return w
end

local function switch(id, x, y, on)
    kit:switch(S, x, y, on, TH.card)
end

-- przycisk segmentowy wyrownany do prawej (konczy sie w kolumnie R)
local function segmented(y, opts, cur)
    local _, total = kit:segWidths(opts)
    local rects = kit:segmented(S, R - total + 1, y, opts, cur, hover, TH.card)
    for _, r in ipairs(rects) do hb:add(r.id, r.x, r.y, r.w, r.h) end
    return total
end

-- mala ikona aplikacji (12 x 13) z icon.ipx albo kwadrat z litera
local function appIcon(a, x, y)
    local ic = appIcons[a.id]
    if ic == nil then
        ic = false
        local img = a.dir and pui.loadIpx(fs.combine(a.dir, "icon.ipx"), ICON_PAL)
        if img then ic = pui.minify(img, 2) end
        appIcons[a.id] = ic
    end
    if ic then
        S:image(ic, x, y)
    else
        S:rrect(x, y, 12, 12, 3, sysIndex(a.color or colors.gray), pal)
        local ch = (a.name or "?"):sub(1, 1):upper()
        S:text(F, x + floor((12 - F:width(ch, true)) / 2), y + 3, ch, 0, true)
    end
end

-- ---------------------------------------------------------------------
-- Tapeta: podglad (lista obrazkow - common.lua)
-- ---------------------------------------------------------------------
local GLYPHS, GLUT = {}, {}
do
    local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, #A do GLUT[A:byte(i)] = i - 1 end
end
local function glyphRows(code)
    local g = GLYPHS[code]
    if not g then
        g = {}
        for r = 0, 8 do g[r + 1] = GLUT[FONT_DATA:byte(code * 9 + r + 1) or 65] or 0 end
        GLYPHS[code] = g
    end
    return g
end

-- Podglad: tapeta liczona w pikselach dla prawdziwego ekranu i zmniejszona
-- do pw x ph, z paskiem zadan na dole (jak na pulpicie).
local function previewImage(path, mode, base, pw, ph)
    local scr = kernel.screen()
    local key = table.concat({ tostring(path), mode, base, pw, ph, scr.w, scr.h, themeName }, "|")
    if preview.key == key then return preview.img, preview.err end
    preview.key, preview.img, preview.err = key, nil, nil
    local img
    if path then
        local err
        img, err = C.loadWallpaper(path)
        if not img then
            preview.err = err
            return nil, err
        end
    end
    local fw, fh = scr.w * 6, scr.h * 9
    local ok, rows = pcall(wallpaperLib.renderPixels, img, mode, fw, fh, base, 6, 9, glyphRows)
    if not ok then
        preview.err = tostring(rows)
        return nil, preview.err
    end
    local barH = max(2, floor(ph * 2 / scr.h + 0.5))
    local tint = {}
    local out = {}
    for j = 0, ph - 1 do
        local src = rows[floor((j + 0.5) * fh / ph) + 1] or ""
        local t = {}
        for i = 0, pw - 1 do
            local v = src:byte(floor((i + 0.5) * fw / pw) + 1) or 15
            if j >= ph - barH then
                if not tint[v] then tint[v] = pal:mix(v, TH.bar, 0.8) end
                v = tint[v]
            end
            t[i + 1] = v
        end
        out[j + 1] = string.char(table.unpack(t))
    end
    preview.img = { w = pw, h = ph, rows = out }
    return preview.img
end

-- ---------------------------------------------------------------------
-- Strony
-- ---------------------------------------------------------------------
-- Miniatura motywu: tapeta, okno z paskiem tytulu, "swiatlami" i tekstem.
local function themeTile(x, y, w, h, name)
    local dark = name == "dark"
    S:rrect(x, y, w, h, 6, pal:color(dark and 0x22303F or 0x6CB8F0), pal, TH.card)
    local wx, wy, ww, wh = x + 8, y + 7, w - 16, h - 14
    S:rrect(wx, wy + 1, ww, wh, 3, pal:color(dark and 0x111821 or 0x4A90CF), pal)
    S:rrect(wx, wy, ww, wh, 3, pal:color(dark and 0x3A3A3C or 0xFFFFFF), pal)
    S:rrect(wx, wy, ww, 7, 3, 11, pal)
    S:fill(wx, wy + 4, ww, 3, 11)
    S:fill(wx + ww - 13, wy + 2, 2, 2, 1)
    S:fill(wx + ww - 9, wy + 2, 2, 2, 5)
    S:fill(wx + ww - 5, wy + 2, 2, 2, 14)
    local lc = pal:color(dark and 0x6A6A70 or 0xC9C9CE)
    S:fill(wx + 4, wy + 11, ww - 14, 2, lc)
    S:fill(wx + 4, wy + 16, ww - 22, 2, lc)
    -- pasek zadan na dole miniatury
    S:fill(x + 4, y + h - 4, w - 8, 1, pal:color(dark and 0x1E1E21 or 0xECECF1))
end

local function drawLook(y)
    y = title(y, "Wygląd")
    local theme = gui.config("theme")
    y = header(y, "Motyw")
    local tw, th = 66, 42
    local ch = 10 + th + 8 + 7 + 10
    card(y, ch)
    local gap = 22
    local tx = cardX + floor((cardW - (2 * tw + gap)) / 2)
    for i, t in ipairs { { "light", "Jasny" }, { "dark", "Ciemny" } } do
        local x = tx + (i - 1) * (tw + gap)
        local sel = theme == t[1]
        local key = "theme:" .. t[1]
        if sel or hover == key then
            S:rrect(x - 3, y + 7, tw + 6, th + 6, 9, sel and TH.accent or TH.sep, pal, TH.card)
            S:rrect(x - 1, y + 9, tw + 2, th + 2, 7, TH.card, pal)
        end
        themeTile(x, y + 10, tw, th, t[1])
        local lw = F:width(t[2], sel)
        S:text(F, x + floor((tw - lw) / 2), y + 10 + th + 8, t[2], sel and TH.text or TH.sub, sel)
        hb:add(key, x - 3, y + 7, tw + 6, th + 20)
    end
    y = y + ch + 12

    y = header(y, "Pasek zadań i okna")
    card(y, 2 * RH)
    local opts = { { id = "clock:game", label = "Czas gry" }, { id = "clock:real", label = "Rzeczywisty" } }
    local _, sw = kit:segWidths(opts)
    if sw + F:width("Zegar") + 12 > R - L + 1 then opts[1].label, opts[2].label = "Gra", "Real" end
    label(y, "Zegar", R - L - sw - 8)
    segmented(y + 2, opts, gui.config("clock") == "real" and "clock:real" or "clock:game")
    sep(y + RH)
    rowZone("shadows", y + RH)
    label(y + RH, "Cienie okien i menu", R - L - 30)
    switch("shadows", R - 23, y + RH + 2, gui.config("shadows") ~= false)
    return y + 2 * RH
end

-- Probka koloru tapety (kolo; wybrana - z obwodka w kolorze akcentu).
local function swatch(x, y, c, selected)
    local key = "wp:" .. c
    local idx = sysIndex(c)
    if selected or hover == key then
        S:disc(x - 3, y - 3, 22, selected and TH.accent or TH.sep, pal)
        S:disc(x - 1, y - 1, 18, TH.card, pal)
    end
    S:disc(x, y, 16, idx, pal)
    if pal:hex(idx) == pal:hex(TH.card) or (themeName == "dark" and idx == 15) then
        -- kolor jak tlo karty: cienka obwodka
        S:disc(x, y, 16, TH.fieldBorder, pal)
        S:disc(x + 1, y + 1, 14, idx, pal)
    end
    hb:add(key, x - 3, y - 3, 22, 22)
end

local function drawWallpaper(y)
    y = title(y, "Tapeta")
    wpList = wpList or C.findWallpapers()
    local cur = gui.config("wallpaperImage")
    local mode = gui.config("wallpaperMode")
    local base = colors.toBlit(gui.config("wallpaper"))
    local scr = kernel.screen()
    local inner = R - L + 1
    -- podglad i tryb
    local pw = max(48, min(128, floor(inner * 0.48)))
    local ph = floor(pw * scr.h * 9 / (scr.w * 6) + 0.5)
    local chh = ph + 20
    card(y, chh)
    local px, py = L, y + 10
    local img, err = previewImage(cur, mode, base, pw, ph)
    if img then
        S:image(img, px, py)
        S:roundCorners(px, py, pw, ph, 4, TH.card, pal)
    else
        S:rrect(px, py, pw, ph, 4, TH.btn, pal, TH.card)
        local el = F:wrap(err or "", pw - 10)
        for i = 1, min(#el, floor((ph - 6) / 10)) do S:text(F, px + 5, py + 5 + (i - 1) * 10, el[i], TH.danger) end
    end
    local tx = px + pw + 10
    local tw = R - tx + 1
    if tw >= 30 then
        S:text(F, tx, y + 12, F:fit(C.wallpaperName(cur), tw, true), TH.text, true)
        -- tapeta rysowana (.iwp) zawsze wypelnia ekran - tryb nie ma znaczenia
        local drawn = cur and wallpaperLib.ext(cur) == "iwp"
        S:text(F, tx, y + 24, F:fit(drawn and "Rysowana" or (cur and "Obrazek" or "Bez obrazka"), tw), TH.sub)
        if cur and not drawn then
            popupButton("wpmode", tx, y + chh - 25, min(tw, F:width(MODE_LABEL[mode] or mode) + 23), MODE_LABEL[mode] or mode)
        end
    end
    y = y + chh + 12

    -- kolor tla
    y = header(y, "Kolor tła")
    local step = max(18, min(24, floor((inner - 16) / (#WALLPAPERS - 1))))
    local per = max(1, floor((inner - 16) / step) + 1)
    local rows = ceil(#WALLPAPERS / per)
    local sh = 8 + rows * 24
    card(y, sh + RH)
    local wp = gui.config("wallpaper")
    for i, c in ipairs(WALLPAPERS) do
        local r, col = floor((i - 1) / per), (i - 1) % per
        swatch(L + 3 + col * step, y + 10 + r * 24, c, c == wp)
    end
    sep(y + sh)
    actionRow("wp:default", y + sh, "Kolor domyślny motywu")
    y = y + sh + RH + 12

    -- lista obrazkow
    y = header(y, "Obrazek")
    local n = #wpList + 2
    card(y, n * RH)
    for i, e in ipairs(wpList) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        rowZone("wpitem", ry, e, "wpitem:" .. i)
        label(ry, e.label, R - L - 14)
        if e.path == cur then check(ry) end
    end
    local ay = y + #wpList * RH
    sep(ay)
    actionRow("wppath", ay, "Inny plik...")
    sep(ay + RH)
    actionRow("wprescan", ay + RH, "Odśwież listę")
    return y + n * RH
end

local function drawDesktop(y)
    y = title(y, "Pulpit")
    y = header(y, "Ikony aplikacji")
    local list = gui.apps()
    card(y, #list * RH)
    for i, a in ipairs(list) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        rowZone("icon:" .. a.id, ry)
        appIcon(a, L, ry + 3)
        label(ry, a.name, R - L - 32, TH.text, L + 18)
        if a.desktop then check(ry) end
    end
    y = y + #list * RH
    y = footer(y, "Zaznaczone aplikacje mają ikonę na pulpicie.") + 6
    card(y, RH)
    rowZone("trashicon", y)
    label(y, "Kosz na pulpicie", R - L - 30)
    switch("trashicon", R - 23, y + 2, gui.config("trashIcon") ~= false)
    y = y + RH + 12
    card(y, RH)
    actionRow("arrange", y, "Uporządkuj ikony")
    return footer(y + RH, "Ikony można też przeciągać myszką po pulpicie.")
end

local function drawFiles(y)
    y = title(y, "Pliki")
    y = header(y, "Domyślne aplikacje")
    local types = C.fileTypes()
    card(y, max(1, #types) * RH)
    for i, t in ipairs(types) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        rowZone("type", ry, t, "type:" .. t.ext)
        local name = F:fit(t.app, max(30, floor((R - L) / 2)))
        local nx = rightText(R - 9, ry, name, t.chosen and TH.accent or TH.sub)
        label(ry, "." .. t.ext, nx - L - 6)
        chevron(ry)
    end
    return footer(y + max(1, #types) * RH,
        "Kliknij typ pliku, aby wybrać aplikację. Szara nazwa - wybór automatyczny.")
end

local function makeForm(me)
    form = {}
    if me ~= "root" then form[#form + 1] = { id = "old", label = "Obecne", f = pui.field { mask = true } } end
    form[#form + 1] = { id = "new", label = "Nowe", f = pui.field { mask = true } }
    form[#form + 1] = { id = "new2", label = "Powtórz", f = pui.field { mask = true } }
end

local function drawAccount(y)
    local me = tostring(gui.user())
    y = title(y, "Konto")
    card(y, 44)
    avatar(L, y + 8, 28, me)
    S:text(F, L + 38, y + 12, F:fit(me, R - L - 38, true), TH.text, true)
    S:text(F, L + 38, y + 24, F:fit("Katalog domowy: " .. gui.home(), R - L - 38), TH.sub)
    y = y + 44 + 12

    y = header(y, "Zmiana hasła")
    if not form then makeForm(me) end
    local fh = #form * 22 + 6
    card(y, fh)
    local lw = 0
    for _, fl in ipairs(form) do lw = max(lw, F:width(fl.label)) end
    local fx = L + lw + 10
    for i, fl in ipairs(form) do
        local ry = y + 4 + (i - 1) * 22
        S:text(F, L, ry + 6, fl.label, TH.text)
        fl.f:draw(kit, S, fx, ry + 1, R - fx + 1, focusField == fl, blink, TH.card)
        hb:add("field", L, ry, R - L + 1, 20, fl, "field:" .. fl.id)
    end
    y = y + fh + 6
    local bw = F:width("Zmień hasło") + 16
    button("passwd", cardX + cardW - bw, y, "Zmień hasło", "primary")
    y = y + 15 + 12

    card(y, 2 * RH)
    actionRow("lock", y, "Zablokuj ekran")
    sep(y + RH)
    actionRow("logout", y + RH, "Wyloguj", TH.danger)
    return y + 2 * RH
end

local function drawUsers(y)
    y = title(y, "Użytkownicy")
    y = header(y, "Konta w systemie")
    local list = users.list()
    local sessions = C.sessionStates()
    card(y, #list * RH)
    for i, name in ipairs(list) do
        local ry = y + (i - 1) * RH
        if i > 1 then sep(ry) end
        rowZone("user", ry, name, "user:" .. name)
        avatar(L, ry + 3, 12, name, name == "root" and pal:color(0xFF453A) or nil)
        local state = sessions[name] or ""
        local sx = state ~= "" and rightText(R - 9, ry, state, TH.sub) or R - 9
        label(ry, name, sx - L - 24, TH.text, L + 18)
        chevron(ry)
    end
    y = y + #list * RH + 12
    card(y, RH)
    actionRow("useradd", y, "Dodaj konto...")
    return footer(y + RH, "Kliknij konto, aby zmienić hasło albo je usunąć. Zmiany wymagają hasła roota.")
end

local sysIcon = nil
local function systemIcon(x, y)
    if sysIcon == nil then
        sysIcon = pui.loadIpx(fs.combine(ROOT, "apps/about/icon.ipx"), ICON_PAL) or false
    end
    if sysIcon then
        S:image(sysIcon, x, y)
    else
        catIcon(x, y, ORDER[#ORDER], 24)
    end
end

local function drawSystem(y)
    y = title(y, "System")
    card(y, 46)
    systemIcon(L, y + 9)
    local tx = L + 32
    S:text(F, tx, y + 8, F:fit("NexiOS " .. iskra.version, R - tx, true), TH.text, true)
    S:text(F, tx, y + 19, F:fit("Jądro " .. kernel.version, R - tx), TH.sub)
    local cl = os.getComputerLabel()
    S:text(F, tx, y + 30, F:fit("Komputer #" .. os.getComputerID() .. (cl and (" \"" .. cl .. "\"") or ""), R - tx), TH.sub)
    y = y + 46 + 12

    y = header(y, "Ustawienia systemowe")
    card(y, 4 * RH)
    local ry = y
    rowZone("autostart", ry)
    label(ry, "Uruchamiaj przy starcie", R - L - 30)
    switch("autostart", R - 23, ry + 2, C.autostart())
    ry = ry + RH
    sep(ry)
    local opts = { { id = "deftheme:light", label = "Jasny" }, { id = "deftheme:dark", label = "Ciemny" } }
    local _, sw = kit:segWidths(opts)
    label(ry, "Domyślny motyw", R - L - sw - 3)
    segmented(ry + 2, opts, settings.get("iskra.theme") == "dark" and "deftheme:dark" or "deftheme:light")
    ry = ry + RH
    sep(ry)
    local modeText = "Graficzny"
    local mx = rightText(R, ry, modeText, TH.sub)
    label(ry, "Tryb ekranu", mx - L - 6)
    ry = ry + RH
    sep(ry)
    rowZone("label", ry)
    local cur = cl or "brak"
    local lx = rightText(R - 9, ry, F:fit(cur, max(30, floor((R - L) / 2))), TH.sub)
    label(ry, "Etykieta", lx - L - 6)
    chevron(ry)
    return footer(y + 4 * RH, "Domyślny motyw dotyczy nowych kont. Zmiany wymagają hasła roota.")
end

-- ---------------------------------------------------------------------
-- Ekran: rozdzielczosc i skala pulpitu, monitory (gui.display, gui/display.lua)
-- ---------------------------------------------------------------------
local function resText(o, recommended)
    return o.w .. " × " .. o.h .. (recommended and " (zalecana)" or "")
end

-- biezaca opcja rozdzielczosci ekranu / monitora d (i jej numer)
local function curRes(d)
    for i, o in ipairs(d.options) do
        if math.abs(o.res - d.res) < 1e-6 then return o, i end
    end
    return d.options[1], 1
end

local function findMonitor(info, name)
    for _, m in ipairs(info.monitors) do if m.name == name then return m end end
end

-- wiersze "Rozdzielczosc" i "Skala" (na juz narysowanej karcie)
local function displayRows(y, info, d, target)
    local o = curRes(d)
    local text = o and resText(o) or "-"
    local pw = min(F:width(text) + 26, max(60, floor((R - L) * 0.62)))
    label(y, "Rozdzielczość", R - L - pw - 6)
    popupButton("disp:res:" .. target, R - pw + 1, y + 2, pw, text)
    y = y + RH
    sep(y)
    local opts = {}
    for _, sc in ipairs(info.scales) do
        opts[#opts + 1] = { id = "disp:scale:" .. target .. ":" .. sc, label = sc .. "%" }
    end
    local _, sw = kit:segWidths(opts)
    if sw + F:width("Skala") + 12 <= R - L + 1 then
        label(y, "Skala", R - L - sw - 8)
        segmented(y + 2, opts, "disp:scale:" .. target .. ":" .. d.scale)
    else
        local t = d.scale .. "%"
        local w2 = F:width(t) + 26
        label(y, "Skala", R - L - w2 - 6)
        popupButton("disp:scalemenu:" .. target, R - w2 + 1, y + 2, w2, t)
    end
    return y + RH
end

-- czestotliwosci odswiezania do wyboru (Hz)
local REFRESH = { 20, 30, 60 }

local function drawDisplay(y)
    y = title(y, "Ekran")
    local info = gui.display and gui.display()
    if not info then
        card(y, RH)
        label(y, "Ustawienia ekranu wymagają trybu graficznego", nil, TH.sub)
        return footer(y + RH, "Skalę i rozdzielczość można zmieniać w CraftOS-PC (tryb graficzny).")
    end
    local m = info.main
    y = header(y, "Ekran komputera")
    card(y, 3 * RH)
    local ry = displayRows(y, info, m, "main")
    sep(ry)
    local area = m.cols .. " × " .. m.rows .. " znaków"
    local ax = rightText(R, ry, area, TH.sub)
    label(ry, "Pulpit", ax - L - 6)
    y = footer(y + 3 * RH, "Zmiana rozdzielczości lub skali może wpłynąć na wyświetlany obraz: wszystko"
        .. " będzie większe i mniej ostre, a okna mogą zmienić rozmiar. Po zmianie masz 15 s na potwierdzenie.")
    y = y + 8

    -- odswiezanie okna CraftOS-PC (config clockSpeed)
    local hz = gui.refreshRate and gui.refreshRate()
    if hz then
        y = header(y, "Okno CraftOS-PC")
        card(y, RH)
        local opts, known = {}, false
        for _, v in ipairs(REFRESH) do
            if v == hz then known = true end
            if not known and v > hz then
                opts[#opts + 1] = { id = "disp:hz:" .. hz, label = hz .. " Hz" }
                known = true
            end
            opts[#opts + 1] = { id = "disp:hz:" .. v, label = v .. " Hz" }
        end
        if not known then opts[#opts + 1] = { id = "disp:hz:" .. hz, label = hz .. " Hz" } end
        local _, sw = kit:segWidths(opts)
        local text = "Odświeżanie ekranu"
        if sw + F:width(text) + 12 <= R - L + 1 then
            label(y, text, R - L - sw - 8)
            segmented(y + 2, opts, "disp:hz:" .. hz)
        else
            local t = hz .. " Hz"
            local w2 = F:width(t) + 26
            label(y, text, R - L - w2 - 6)
            popupButton("disp:hzmenu", R - w2 + 1, y + 2, w2, t)
        end
        y = footer(y + RH, "Ile razy na sekundę CraftOS-PC pokazuje obraz. Przy 60 Hz okna i kursor poruszają"
            .. " się płynniej, ale emulator bardziej obciąża procesor. Ustawienie dotyczy całego CraftOS-PC.")
        y = y + 8
    end

    y = header(y, "Monitory")
    if #info.monitors == 0 then
        local rows = info.emulator and 2 or 1
        card(y, rows * RH)
        label(y, "Brak podłączonych monitorów", nil, TH.sub)
        if info.emulator then
            sep(y + RH)
            actionRow("disp:add", y + RH, "Dodaj monitor wirtualny")
        end
        y = y + rows * RH
    else
        for k, mon in ipairs(info.monitors) do
            if k > 1 then y = y + 10 end
            local rows = 1 + (mon.graphics and 3 or 1) + (info.emulator and 1 or 0)
            card(y, rows * RH)
            ry = y
            local sx = rightText(R, ry, mon.w .. " × " .. mon.h, TH.sub)
            S:text(F, L, ry + 6, F:fit("Monitor " .. mon.name, sx - L - 6, true), TH.text, true)
            ry = ry + RH
            sep(ry)
            if mon.graphics then
                rowZone("disp:mirror:" .. mon.name, ry)
                label(ry, "Pokazuj kopię pulpitu", R - L - 30)
                switch("disp:mirror:" .. mon.name, R - 23, ry + 2, mon.mirror)
                ry = ry + RH
                sep(ry)
                ry = displayRows(ry, info, mon, mon.name)
            else
                label(ry, "Kopia pulpitu wymaga trybu graficznego", nil, TH.sub)
                ry = ry + RH
            end
            if info.emulator then
                sep(ry)
                actionRow("disp:remove:" .. mon.name, ry, "Odłącz monitor", TH.danger)
            end
            y = y + rows * RH
        end
        if info.emulator then
            y = y + 10
            card(y, RH)
            actionRow("disp:add", y, "Dodaj monitor wirtualny")
            y = y + RH
        end
    end
    return footer(y, "Kopia pulpitu pokazuje na monitorze to samo co ekran komputera, wpisane"
        .. " w rozdzielczość monitora z zachowaniem proporcji.")
end

-- ---------------------------------------------------------------------
-- Uaktualnienia (lib/update.lua)
-- ---------------------------------------------------------------------
-- stan: idle | checking | uptodate | available | downloading | installed
local upd = { state = "idle" }

-- ---------------------------------------------------------------------
-- Aplikacje: instalowanie i odinstalowywanie (common.lua, lib/appman.lua)
-- ---------------------------------------------------------------------
local apps = { list = nil, task = nil, id = nil }   -- list - lista z C.apps()
local AH = 28                                       -- wysokosc wiersza aplikacji

-- wiersz aplikacji: ikona, nazwa, opis i przycisk (albo stan) po prawej
local function appRow(a, ry)
    local busy = apps.task ~= nil
    if a.installed then
        appIcon(a, L, ry + 8)
    else
        -- niezainstalowana: wyszarzona
        S:rrect(L, ry + 8, 12, 12, 3, TH.sep, pal)
        local ch = (a.name or "?"):sub(1, 1):upper()
        S:text(F, L + floor((12 - F:width(ch, true)) / 2), ry + 11, ch, TH.sub, true)
    end
    local rx = R + 1
    if apps.id == a.id and apps.task then
        local t = apps.task
        local st = t.total > 0 and ("Pobieranie " .. t.count .. " z " .. t.total) or "Łączenie..."
        rx = rightText(R, ry + 5, st, TH.accent)
    elseif a.system and a.installed then
        rx = rightText(R, ry + 5, "Systemowa", TH.sub)
    elseif a.installed then
        local w = F:width("Odinstaluj") + 16
        rx = R + 1 - w
        if busy then
            kit:button(S, rx, ry + 7, "Odinstaluj", nil, w, false, TH.card)
        else
            button("app:uninstall", rx, ry + 7, "Odinstaluj", nil, a)
        end
    else
        local w = F:width("Zainstaluj") + 16
        rx = R + 1 - w
        kit:button(S, rx, ry + 7, "Zainstaluj", "primary", w, hover == "app:install:" .. a.id and not busy, TH.card)
        if not busy then hb:add("app:install", rx, ry + 7, w, 15, a, "app:install:" .. a.id) end
    end
    local tx, tw = L + 18, rx - L - 18 - 6
    local fg = a.installed and TH.text or TH.sub
    S:text(F, tx, ry + 6, F:fit(a.name, tw, true), fg, true)
    S:text(F, tx, ry + 17, F:fit(a.desc or "", tw), a.installed and TH.sub or TH.menuDisabled)
end

local function drawApps(y)
    y = title(y, "Aplikacje")
    if not apps.list then apps.list = C.apps() end
    local groups = {}
    for _, a in ipairs(apps.list) do
        groups[a.group] = groups[a.group] or {}
        table.insert(groups[a.group], a)
    end
    for gi = 1, 3 do
        local g = groups[gi]
        if g then
            y = header(y, C.APP_GROUPS[gi])
            card(y, #g * AH)
            for i, a in ipairs(g) do
                local ry = y + (i - 1) * AH
                if i > 1 then S:fill(L + 18, ry, R - L - 17, 1, TH.sep) end
                appRow(a, ry)
            end
            y = y + #g * AH + 12
        end
    end
    return footer(y - 12, "Aplikacje instaluje się z repozytorium github.com/" .. updLib.source()
        .. ". Aplikacji systemowych nie można odinstalować. Zmiany wymagają hasła roota.")
end

local function drawUpdates(y)
    y = title(y, "Uaktualnienia")
    local cur = updLib.current()
    local st = upd.state
    card(y, 46)
    systemIcon(L, y + 9)
    local tx = L + 32
    S:text(F, tx, y + 8, F:fit("NexiOS " .. updLib.label(cur), R - tx, true), TH.text, true)
    local line, col = "Zainstalowana wersja", TH.sub
    if st == "checking" then
        line = "Sprawdzanie uaktualnień..."
    elseif st == "uptodate" then
        line, col = "System jest aktualny", TH.ok
    elseif st == "available" or st == "downloading" then
        line, col = upd.check and upd.check.back and "Dostępna jest wersja stabilna" or "Dostępna jest nowa wersja",
            TH.accent
    elseif st == "installed" then
        line, col = "Zainstalowano - uruchom ponownie", TH.accent
    end
    S:text(F, tx, y + 19, F:fit(line, R - tx), col)
    local repo, branch, channel, manual = updLib.source()
    local where = "github.com/" .. repo .. (branch ~= updLib.CHANNELS.stable and (", gałąź " .. branch) or "")
    local sub = upd.at and ("Sprawdzono o " .. upd.at) or ("Źródło: " .. where)
    S:text(F, tx, y + 30, F:fit(sub, R - tx), TH.sub)
    y = y + 46
    if upd.err then y = footer(y, upd.err, TH.danger) - 2 end
    y = y + 12

    if st == "idle" or st == "uptodate" or st == "checking" then
        card(y, RH)
        if st == "checking" then
            label(y, "Sprawdzanie...", nil, TH.sub)
        else
            actionRow("upd:check", y, "Sprawdź uaktualnienia")
        end
        y = y + RH
    elseif st == "available" or st == "downloading" then
        local info = upd.check.remote
        y = header(y, upd.check.back and "Wersja stabilna" or (info.pre and "Nowa wersja beta" or "Nowa wersja"))
        -- punkty listy zmian (kazdy moze miec kilka linii)
        local tw = R - (L + 9) + 1
        local items, n = {}, 0
        for _, note in ipairs(info.notes) do
            local lines = {}
            for part in (note .. "\n"):gmatch("([^\n]*)\n") do
                for _, l in ipairs(F:wrap(part, tw)) do lines[#lines + 1] = l end
            end
            items[#items + 1] = lines
            n = n + #lines
        end
        local listH = 6 + 11 + (#items > 0 and 4 or 0) + n * 10 + (#items > 1 and (#items - 1) * 3 or 0) + 5
        card(y, listH + RH)
        S:text(F, L, y + 7, F:fit("NexiOS " .. updLib.label(info), R - L, true), TH.text, true)
        local ly = y + 6 + 11 + 4
        for _, lines in ipairs(items) do
            S:disc(L + 1, ly + 2, 3, TH.sub, pal)
            for _, l in ipairs(lines) do
                S:text(F, L + 9, ly, l, TH.text)
                ly = ly + 10
            end
            ly = ly + 3
        end
        local ry = y + listH
        sep(ry)
        if st == "available" then
            actionRow("upd:install", ry, upd.check.back and "Pobierz i zainstaluj wersję stabilną" or "Pobierz i zainstaluj")
        else
            local t = upd.task
            local total, done = t and t.total or 0, t and t.count or 0
            local status = total > 0 and ("Pobieranie " .. done .. " z " .. total) or "Pobieranie..."
            local cx = rightText(R, ry, "Anuluj", TH.accent)
            hb:add("upd:cancel", cx - 4, ry, R - cx + 8, RH)
            label(ry, status, cx - L - 70)
            local bx, bw = L + F:width(status) + 8, cx - 10 - (L + F:width(status) + 8)
            if bw > 20 then
                S:rrect(bx, ry + 7, bw, 5, 2, TH.sep, pal)
                local fw = total > 0 and floor(bw * done / total) or 0
                if fw >= 4 then S:rrect(bx, ry + 7, fw, 5, 2, TH.accent, pal) end
            end
        end
        y = ry + RH
    elseif st == "installed" then
        card(y, RH)
        actionRow("upd:reboot", y, "Uruchom ponownie teraz")
        y = y + RH
    end
    y = footer(y, "Nowe wersje pochodzą z repozytorium " .. where .. ". Instalacja"
        .. " wymaga hasła roota i nie zmienia kont, plików w katalogach domowych ani ustawień ekranu.")
    y = y + 8

    -- kanal: wersje stabilne albo beta (lib/update.lua)
    y = header(y, "Kanał uaktualnień")
    card(y, RH)
    if manual then
        local t = F:fit(branch .. " (ustawiona ręcznie)", max(30, floor((R - L) * 0.6)))
        local bx = rightText(R, y, t, TH.sub)
        label(y, "Gałąź", bx - L - 6)
        return footer(y + RH, "Gałąź ustawiona poleceniem set iskra.update.branch ma pierwszeństwo przed kanałem."
            .. " Aby wybierać kanał, usuń ją: set iskra.update.branch nil (jako root).")
    end
    local opts = { { id = "upd:chan:stable", label = "Stabilne" }, { id = "upd:chan:beta", label = "Beta" } }
    local _, sw = kit:segWidths(opts)
    local text = "Instaluj wersje"
    if sw + F:width(text) + 12 <= R - L + 1 then
        label(y, text, R - L - sw - 8)
        segmented(y + 2, opts, "upd:chan:" .. channel)
    else
        local t = channel == "beta" and "Beta" or "Stabilne"
        local w2 = F:width(t) + 26
        label(y, text, R - L - w2 - 6)
        popupButton("upd:chanmenu", R - w2 + 1, y + 2, w2, t)
    end
    return footer(y + RH, "Wersje beta mają nowe funkcje wcześniej niż wersje stabilne, ale mogą zawierać błędy."
        .. " Pochodzą z gałęzi " .. updLib.CHANNELS.beta .. ". Do wersji stabilnych można wrócić w każdej chwili."
        .. " Zmiana wymaga hasła roota.")
end

-- Lista kategorii (waskie okno, jak ekran glowny Ustawien w iOS).
local function drawRoot(y)
    S:text(F, cardX + 2, y + 2, "Ustawienia", TH.text, true)
    y = y + 9 + 10
    local me = tostring(gui.user())
    card(y, 34)
    rowZone("page:account", y, nil, nil, 34)
    avatar(L, y + 6, 22, me)
    S:text(F, L + 30, y + 8, F:fit(me, R - L - 40, true), TH.text, true)
    S:text(F, L + 30, y + 19, F:fit("Konto i hasło", R - L - 40), TH.sub)
    S:symbol("chevR", R - 3, y + 15, TH.sub)
    y = y + 34 + 12
    local groups, cur = {}, nil
    for _, p in ipairs(PAGES) do
        if p.group or not cur then
            cur = {}
            groups[#groups + 1] = cur
        end
        cur[#cur + 1] = p
    end
    for _, g in ipairs(groups) do
        card(y, #g * RH)
        for i, p in ipairs(g) do
            local ry = y + (i - 1) * RH
            if i > 1 then S:fill(L + 18, ry, R - L - 17, 1, TH.sep) end
            rowZone("page:" .. p.id, ry)
            catIcon(L, ry + 3, p)
            label(ry, p.label, R - L - 30, TH.text, L + 18)
            chevron(ry)
        end
        y = y + #g * RH + 12
    end
    return y - 12
end

local DRAW = {
    look = drawLook, wallpaper = drawWallpaper, desktop = drawDesktop, files = drawFiles,
    account = drawAccount, users = drawUsers, system = drawSystem,
    display = drawDisplay, updates = drawUpdates, apps = drawApps,
}

local function drawSidebar()
    S:fill(0, 0, SBW, PH, TH.side)
    S:fill(SBW - 1, 0, 1, PH, TH.sideLine)
    local me = tostring(gui.user())
    -- wysokosc listy; gdy sie nie miesci - przewijana kolkiem myszy
    local total = 6 + 28 + 6 + 6
    for _, p in ipairs(PAGES) do total = total + 16 + (p.group and 4 or 0) end
    side.h = total
    local maxS = max(0, total - PH)
    if side.follow then
        side.follow = false
        local fy = 6 + 28 + 6
        for _, p in ipairs(PAGES) do
            if p.group then fy = fy + 4 end
            if p.id == page then
                if fy - side.scroll < 4 then side.scroll = fy - 4 end
                if fy + 16 - side.scroll > PH - 4 then side.scroll = fy + 16 - PH + 4 end
            end
            fy = fy + 16
        end
        if page == "account" then side.scroll = 0 end
    end
    side.scroll = max(0, min(side.scroll, maxS))
    local y = 6 - side.scroll
    -- karta konta u gory (jak konto Apple w macOS)
    local sel = page == "account"
    if sel or hover == "page:account" then
        S:rrect(5, y, SBW - 11, 28, 6, sel and TH.sel or TH.sideHover, pal, TH.side)
    end
    avatar(10, y + 4, 20, me)
    S:text(F, 35, y + 6, F:fit(me, SBW - 38, true), sel and TH.selText or TH.text, true)
    S:text(F, 35, y + 17, F:fit("Twoje konto", SBW - 38), sel and TH.selSub or TH.sub)
    hb:add("page:account", 0, y, SBW, 28)
    y = y + 28 + 6
    for _, p in ipairs(PAGES) do
        if p.group then y = y + 4 end
        sel = page == p.id
        local key = "page:" .. p.id
        if sel or hover == key then
            S:rrect(5, y, SBW - 11, 16, 5, sel and TH.sel or TH.sideHover, pal, TH.side)
        end
        catIcon(10, y + 2, p)
        S:text(F, 28, y + 5, F:fit(p.label, SBW - 36), sel and TH.selText or TH.text)
        hb:add(key, 0, y, SBW, 16)
        y = y + 16
    end
    if maxS > 0 then
        local th = max(12, floor(PH * PH / total))
        local ty = floor((PH - th) * side.scroll / maxS)
        S:rrect(SBW - 5, ty + 2, 3, th - 4, 1, TH.scroll, pal)
    end
end

local function pageLabel(id)
    for _, p in ipairs(ORDER) do if p.id == id then return p.label end end
    return ""
end

-- pasek nawigacji (waskie okno): "< Ustawienia" i tytul strony
local function drawNav()
    S:fill(0, 0, PW, NAVH, TH.page)
    S:fill(0, NAVH - 1, PW, 1, TH.sep)
    hb:add("nop", 0, 0, PW, NAVH)
    local text = "Ustawienia"
    local bw = 6 + 4 + 4 + F:width(text) + 6
    if hover == "back" then S:rrect(3, 3, bw, 16, 5, TH.hover, pal, TH.page) end
    S:symbol("chevL", 9, 8, TH.accent)
    S:text(F, 17, 8, text, TH.accent)
    hb:add("back", 3, 3, bw, 16)
    local name = pageLabel(page)
    local tw = F:width(name, true)
    local tx = floor((PW - tw) / 2)
    if tx > bw + 10 then S:text(F, tx, 8, name, TH.text, true) end
end

local function render()
    PW, PH = S.w, S.h
    wide = PW >= 270
    if wide and not page then page = PAGES[1].id end
    hb:clear()
    S:unclip()
    S:fill(0, 0, PW, PH, TH.page)
    CX = wide and SBW or 0
    CW = PW - CX
    VY = (not wide and page) and NAVH or 0
    VH = PH - VY
    cardX, cardW = CX + 10, max(60, CW - 20)
    L, R = cardX + 9, cardX + cardW - 10
    if wide then drawSidebar() end

    -- tresc strony (przewijana); w waskim oknie pod paskiem nawigacji
    local old = S:clip(CX, VY, CW, VH)
    local y0 = VY + 8 - scroll
    local last = (page and DRAW[page] or drawRoot)(y0)
    S:unclip(old)
    contentH = last - y0 + 8 + 14
    local maxScroll = max(0, contentH - VH)
    if scroll > maxScroll then
        scroll = maxScroll
        return render()
    end
    if not wide and page then drawNav() end

    -- pasek przewijania
    if contentH > VH then
        local th = max(14, floor(VH * VH / contentH))
        local ty = VY + floor((VH - th) * scroll / maxScroll)
        S:rrect(PW - 5, ty + 2, 3, th - 4, 1, TH.scroll, pal)
    end

    -- komunikat na dole (znika po kilku sekundach albo po kliknieciu)
    if message then
        local text = F:fit(message, CW - 44)
        local w = F:width(text) + 32
        local x = CX + floor((CW - w) / 2)
        local y = PH - 26
        S:shadow(x, y, w, 18, 9, pal, 1.4)
        S:rrect(x, y, w, 18, 9, TH.toast, pal)
        S:disc(x + 8, y + 5, 8, messageLevel == "error" and TH.danger or TH.ok, pal)
        S:text(F, x + 22, y + 6, text, TH.toastText)
        hb:add("toast", x, y, w, 18)
    end
end

local function present() S:present(term) end
appCtx.render, appCtx.present = render, present

-- Postep zadan w tle (uaktualnienia, instalacja aplikacji - lib/update.lua):
-- po zakonczeniu nastepny krok.
local updStep, appStep
local function updEvent(ev)
    local t = upd.task
    if t and t:event(ev) then
        if t.done then updStep() end
        return true
    end
    t = apps.task
    if t and t:event(ev) then
        if t.done then appStep() end
        return true
    end
    return false
end

-- zdarzenia, ktore przychodza, gdy otwarte jest menu albo dialog
function appCtx.onEvent(ev)
    if ev[1] == "iskra_theme" then
        applyTheme()
        return true
    elseif ev[1] == "timer" and ev[2] == messageTimer then
        message, messageTimer = nil, nil
    elseif updEvent(ev) then
        return true
    end
end
-- zmiana rozmiaru okna przy otwartym dialogu (np. po zmianie skali ekranu)
function appCtx.onResize()
    local w, h = term.getSize(true)
    S:resize(w, h, TH.page)
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function setFocus(fl)
    focusField = fl
    blink = true
    if blinkTimer then os.cancelTimer(blinkTimer) blinkTimer = nil end
    if fl then blinkTimer = os.startTimer(0.5) end
end

local function openPage(id)
    page = id
    scroll = 0
    side.follow = true
    form = nil
    setFocus(nil)
    if id == "wallpaper" then wpList = nil end
    if id == "apps" then apps.list = nil end
end

-- zmiana wlasnego hasla (sprawdzenie i komunikaty - common.lua)
local function changePassword()
    local v = {}
    for _, fl in ipairs(form) do v[fl.id] = fl.f.text end
    local r = C.changePassword(v)
    if r == "ok" then
        form = nil
        setFocus(nil)
    elseif r == "mismatch" then
        form[#form].f:set("")
    elseif r == "failed" and form[1].id == "old" then
        form[1].f:set("")
    end
end

-- Ekran: zmiana ustawienia (ekran komputera - z ostrzezeniem i 15 s na
-- potwierdzenie, potem powrot do poprzednich; monitory - od razu).
local function changeDisplay(target, key, value, info)
    local d = target == "main" and info.main or findMonitor(info, target)
    if not d or value == nil or d[key] == value then return end
    if target ~= "main" then
        if not gui.setDisplay(target, key, value) then say("Nie udało się zmienić ustawień monitora", "error") end
        return
    end
    if key == "scale" and not info.main["fits" .. value] then
        return say("Ekran jest za mały na skalę " .. value .. "%", "error")
    end
    local what = key == "res" and "rozdzielczość" or "skalę"
    if not kit:confirm(appCtx, "Zmienić " .. what .. " ekranu?",
        "Może to wpłynąć na wyświetlany obraz: wszystko będzie większe i mniej ostre,"
        .. " a okna mogą zmienić rozmiar i położenie.", "Zmień", "Anuluj") then
        return
    end
    local before = info.config
    if not gui.setDisplay("main", key, value) then return say("Nie udało się zmienić ustawień ekranu", "error") end
    local r = kit:dialog(appCtx, {
        title = "Zachować te ustawienia?", buttons = { "Zachowaj", "Przywróć" }, timeout = 15,
        tick = function(left)
            return "Jeśli obraz jest nieczytelny, poprzednie ustawienia wrócą za " .. left .. " s."
        end,
    })
    if r == 1 then
        say("Zapisano ustawienia ekranu")
    else
        gui.restoreDisplay(before)
        say("Przywrócono poprzednie ustawienia ekranu")
    end
end

local function setRefresh(hz)
    if not hz or hz == gui.refreshRate() then return end
    if gui.setRefreshRate(hz) then
        say("Odświeżanie ekranu: " .. hz .. " Hz")
    else
        say("Nie udało się zmienić odświeżania ekranu", "error")
    end
end

local function displayClick(id, z)
    local info = gui.display and gui.display()
    if not info then return end
    local kind, rest = id:match("^disp:(%a+):?(.*)$")
    if kind == "hz" then
        return setRefresh(tonumber(rest))
    elseif kind == "hzmenu" then
        local cur, items = gui.refreshRate(), {}
        for i, v in ipairs(REFRESH) do items[i] = { label = v .. " Hz", checked = v == cur } end
        local c = kit:menu(appCtx, z.x, z.y + z.h + 2, items)
        if c then setRefresh(REFRESH[c]) end
        return
    elseif kind == "add" then
        if not periphemu then return end
        local n = 0
        while peripheral.isPresent("monitor_" .. n) do n = n + 1 end
        local ok, res = pcall(periphemu.create, "monitor_" .. n, "monitor")
        if ok and res ~= false then
            say("Dodano monitor monitor_" .. n)
        else
            say("Nie udało się dodać monitora", "error")
        end
        return
    elseif kind == "remove" then
        if periphemu and kit:confirm(appCtx, "Odłączyć monitor?", "Monitor " .. rest .. " zniknie z komputera.",
            "Odłącz", "Anuluj", true) then
            local ok, res = pcall(periphemu.remove, rest)
            if not ok or res == false then say("Nie udało się odłączyć monitora", "error") end
        end
        return
    end
    local target, arg = (rest or ""):match("^([^:]+):?(.*)$")
    local d = target == "main" and info.main or (target and findMonitor(info, target))
    if not d then return end
    if kind == "mirror" then
        gui.setDisplay(target, "mirror", not d.mirror)
        local now = findMonitor(gui.display(), target)
        if not d.mirror and not (now and now.mirror) then say("Ten monitor nie pokaże kopii pulpitu", "error") end
    elseif kind == "res" then
        local items = {}
        for i, o in ipairs(d.options) do
            items[i] = { label = resText(o, i == 1), checked = math.abs(o.res - d.res) < 1e-6 }
        end
        local c = kit:menu(appCtx, z.x, z.y + z.h + 2, items)
        if c then changeDisplay(target, "res", d.options[c].res, info) end
    elseif kind == "scale" then
        changeDisplay(target, "scale", tonumber(arg), info)
    elseif kind == "scalemenu" then
        local items = {}
        for i, sc in ipairs(info.scales) do items[i] = { label = sc .. "%", checked = sc == d.scale } end
        local c = kit:menu(appCtx, z.x, z.y + z.h + 2, items)
        if c then changeDisplay(target, "scale", info.scales[c], info) end
    end
end

-- Uaktualnienia: sprawdzanie -> (nowa wersja) -> pobieranie -> instalacja jako root.
local UPD_ROOT = "Instalacja uaktualnienia wymaga hasła roota."

function updStep()
    local t = upd.task
    if not t or not t.done then return end
    upd.task = nil
    if upd.state == "checking" then
        upd.at = os.date and os.date("%H:%M") or nil
        if t.ok then
            upd.check = t.result
            upd.state = (t.result.newer or t.result.back) and "available" or "uptodate"
        else
            upd.state, upd.err = "idle", t.err
        end
    elseif upd.state == "downloading" then
        upd.state = "available"
        if t.cancelled then return end
        if not t.ok then
            upd.err = "Pobieranie nie powiodło się: " .. tostring(t.err)
            return
        end
        local done, n, err = asRoot(UPD_ROOT, updLib.install, t.result)
        if done and n then
            upd.state = "installed"
            say("Zainstalowano NexiOS " .. updLib.label(t.result.info))
        elseif done then
            upd.err = "Instalacja nie powiodła się: " .. tostring(err)
        end
    end
end

-- Aplikacje: pobrana paczka -> zapis jako root.
function appStep()
    local t = apps.task
    if not t or not t.done then return end
    local id = apps.id
    apps.task, apps.id = nil, nil
    local a = nil
    for _, e in ipairs(apps.list or {}) do if e.id == id then a = e end end
    if t.cancelled then return end
    if not t.ok then
        say("Instalacja nie powiodła się: " .. tostring(t.err), "error")
        return
    end
    C.finishInstall(t.result, a and a.name or id)
    appIcons[id] = nil
    apps.list = nil
end

local function appInstall(a)
    if apps.task or not a then return end
    -- haslo roota od razu (zapamietane na kilka minut - wystarczy do zapisu)
    if not asRoot(C.APP_ROOT, function() return true end) then return end
    apps.id = a.id
    apps.task = updLib.task(C.appman.download, a.id)
    appStep()
end

local function updCheck()
    if upd.task then return end
    upd.state, upd.err, upd.check = "checking", nil, nil
    upd.task = updLib.task(updLib.check)
    updStep()
end

local function updInstall()
    if upd.task or not upd.check then return end
    -- haslo roota od razu (zapamietane na kilka minut - wystarczy do instalacji)
    if not asRoot(UPD_ROOT, function() return true end) then return end
    upd.state, upd.err = "downloading", nil
    upd.task = updLib.task(updLib.download, upd.check)
    updStep()
end

-- Kanal uaktualnien (stable / beta): zapis jako root, potem sprawdzenie.
local function updChannel(ch)
    if upd.task or ch == updLib.channel() then return end
    local ok
    if ch == "beta" then
        ok = kit:confirm(appCtx, "Przełączyć na wersje beta?",
            "Wersje beta mają nowe funkcje wcześniej, ale mogą zawierać błędy. Do wersji stabilnych"
            .. " można wrócić w każdej chwili.", "Przełącz", "Anuluj")
    else
        ok = kit:confirm(appCtx, "Wrócić do wersji stabilnych?",
            updLib.current().pre and "Po sprawdzeniu uaktualnień będzie można zainstalować najnowszą wersję"
            .. " stabilną. Pliki, których w niej nie ma, zostaną usunięte." or "System będzie dostawał tylko"
            .. " wersje stabilne.", "Przełącz", "Anuluj")
    end
    if not ok then return end
    local done, res, err = asRoot("Zmiana kanału uaktualnień wymaga hasła roota.", updLib.setChannel, ch)
    if not done then return end
    if not res then return say(err or "Nie udało się zmienić kanału", "error") end
    say(ch == "beta" and "Kanał uaktualnień: beta" or "Kanał uaktualnień: wersje stabilne")
    upd.state, upd.check, upd.err, upd.at = "idle", nil, nil, nil
    updCheck()
end

local function onClick(button, x, y)
    local z = hb:test(x, y)
    if not (z and z.id == "field") and focusField then setFocus(nil) end
    if not z then return end
    local id, data = z.id, z.data
    if id == "nop" then return end
    if id == "toast" then
        message = nil
        return
    end
    if id == "field" then
        if focusField ~= data then setFocus(data) end
        data.f:click(F, x)
        blink = true
    elseif id:sub(1, 5) == "page:" then
        message = nil
        openPage(id:sub(6))
    elseif id == "back" then
        openPage(nil)
    elseif id == "wpmode" then
        local items = {}
        for _, m in ipairs(wallpaperLib.MODES) do
            items[#items + 1] = { label = MODE_LABEL[m] or m, checked = m == gui.config("wallpaperMode") }
        end
        local c = kit:menu(appCtx, z.x, z.y + z.h + 2, items)
        if c then gui.setConfig("wallpaperMode", wallpaperLib.MODES[c]) end
    elseif id == "wprescan" then
        wpList = nil
        say("Lista tapet odświeżona")
    elseif id == "wppath" then
        if C.wallpaperFromFile() then wpList = nil end
    elseif id == "type" then
        C.chooseApp(data, x, y + 4)
    elseif id == "passwd" then
        changePassword()
    elseif id == "user" then
        C.userMenu(data, x, y + 4)
    elseif id:sub(1, 5) == "disp:" then
        displayClick(id, z)
    elseif id == "app:install" then
        appInstall(data)
    elseif id == "app:uninstall" then
        if C.uninstallApp(data) then
            appIcons[data.id] = nil
        end
        apps.list = nil
    elseif id == "upd:check" then
        updCheck()
    elseif id == "upd:install" then
        updInstall()
    elseif id:sub(1, 9) == "upd:chan:" then
        updChannel(id:sub(10))
    elseif id == "upd:chanmenu" then
        local cur = updLib.channel()
        local c = kit:menu(appCtx, z.x, z.y + z.h + 2, {
            { label = "Stabilne", checked = cur == "stable" }, { label = "Beta", checked = cur == "beta" },
        })
        if c then updChannel(c == 1 and "stable" or "beta") end
    elseif id == "upd:cancel" then
        if upd.task then
            upd.task:cancel()
            updStep()
        end
    elseif id == "upd:reboot" then
        if kit:confirm(appCtx, "Uruchomić ponownie?", "Wszystkie programy zostaną zamknięte.", "Uruchom ponownie", "Anuluj") then
            kernel.shutdown("reboot")
        end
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

applyTheme()
render()
present()
while true do
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    local dirty = true
    if updEvent(ev) then
        -- postep uaktualnien (przerysuj)
    elseif name == "mouse_click" then
        onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_move" then
        local z = ev[3] and hb:test(ev[3], ev[4])
        local k = (z and z.id ~= "nop") and z.key or nil
        dirty = k ~= hover
        hover = k
    elseif name == "mouse_scroll" and wide and ev[3] and ev[3] < SBW then
        local old = side.scroll
        side.scroll = max(0, min(side.scroll + ev[2] * 16, side.h - PH))
        dirty = side.scroll ~= old
    elseif name == "mouse_scroll" then
        local old = scroll
        scroll = max(0, scroll + ev[2] * 18)
        dirty = scroll ~= old
    elseif name == "timer" then
        if ev[2] == blinkTimer then
            blink = not blink
            blinkTimer = focusField and os.startTimer(0.5) or nil
        elseif ev[2] == messageTimer then
            message, messageTimer = nil, nil
        else
            dirty = false
        end
    elseif focusField and (name == "char" or name == "paste" or name == "key") then
        local r = focusField.f:event(name, ev[2])
        if r == "tab" or r == "submit" then
            local idx = 1
            for i, fl in ipairs(form or {}) do if fl == focusField then idx = i end end
            if r == "submit" and idx == #form then
                changePassword()
            else
                setFocus(form[idx % #form + 1])
            end
        elseif r then
            blink = true
        else
            dirty = false
        end
    elseif name == "key" then
        local k = ev[2]
        if k == keys.pageUp or k == keys.pageDown then
            scroll = max(0, scroll + (k == keys.pageUp and -(VH - 20) or (VH - 20)))
        elseif wide and (k == keys.up or k == keys.down) then
            -- strzalki: poprzednia / nastepna strona z paska bocznego
            for i, p in ipairs(ORDER) do
                if p.id == page then
                    openPage(ORDER[(i + (k == keys.up and -2 or 0)) % #ORDER + 1].id)
                    break
                end
            end
        elseif not wide and page and k == keys.backspace then
            openPage(nil)
        else
            dirty = false
        end
    elseif name == "term_resize" then
        local w, h = term.getSize(true)
        S:resize(w, h, TH.page)
    elseif name == "iskra_theme" then
        applyTheme()
    elseif name == "peripheral" or name == "peripheral_detach" or name == "monitor_resize" then
        dirty = page == "display"
    elseif name == "iskra_focus" then
        if not ev[2] then hover = nil end
        if ev[2] and page == "apps" and not apps.task then apps.list = nil end
    else
        dirty = false
    end
    if dirty then
        render()
        present()
    end
end
