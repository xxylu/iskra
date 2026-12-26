--[[
  Iskra OS - Ustawienia (wersja graficzna)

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
    Wyglad      - motyw jasny / ciemny, zegar na pasku zadan, cienie
    Tapeta      - obrazek (podglad w pikselach), tryb wyswietlania, kolor tla
    Pulpit      - ktore aplikacje maja ikone na pulpicie, porzadkowanie ikon
    Pliki       - domyslne aplikacje dla rozszerzen plikow
    Uzytkownicy - konta w systemie (dodawanie, usuwanie, hasla - jako root)
    System      - autostart, domyslny motyw, etykieta komputera (jako root)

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
local THEMES = {
    light = {
        page = 0xF2F2F7, side = 0xE7E7EC, sideLine = 0xD3D3D8, sideHover = 0xDADAE0,
        card = 0xFFFFFF, cardBorder = 0xE1E1E6, sep = 0xE6E6EB, hover = 0xF0F0F5,
        text = 0x1C1C1E, sub = 0x8A8A8F, head = 0x6D6D72,
        accent = 0x0A7AFF, accentText = 0xFFFFFF, sel = 0x0A7AFF, selText = 0xFFFFFF, selSub = 0xCFE4FF,
        danger = 0xFF3B30, ok = 0x34C759,
        btn = 0xE5E5EA, btnText = 0x1C1C1E, btnShadow = 0xCDCDD2,
        on = 0x34C759, off = 0xE2E2E7, knob = 0xFFFFFF,
        seg = 0xE3E3E8, segSel = 0xFFFFFF, segText = 0x1C1C1E,
        field = 0xFFFFFF, fieldBorder = 0xC9C9CE,
        menu = 0xFAFAFC, menuBorder = 0xC6C6CC, menuSel = 0x0A7AFF, menuSelText = 0xFFFFFF,
        menuText = 0x1C1C1E, menuDisabled = 0xB0B0B5, menuSep = 0xE0E0E5, dialog = 0xFAFAFC,
        toast = 0x2C2C2E, toastText = 0xF2F2F7, scroll = 0xC2C2C7, bar = 0xECECF1,
    },
    dark = {
        page = 0x1C1C1E, side = 0x252527, sideLine = 0x37373A, sideHover = 0x313134,
        card = 0x2C2C2E, cardBorder = 0x3A3A3C, sep = 0x3A3A3C, hover = 0x363639,
        text = 0xF2F2F7, sub = 0x98989F, head = 0x8E8E93,
        accent = 0x0A84FF, accentText = 0xFFFFFF, sel = 0x0A84FF, selText = 0xFFFFFF, selSub = 0xCFE4FF,
        danger = 0xFF453A, ok = 0x30D158,
        btn = 0x3D3D40, btnText = 0xF2F2F7, btnShadow = 0x1F1F21,
        on = 0x30D158, off = 0x48484B, knob = 0xFFFFFF,
        seg = 0x3A3A3D, segSel = 0x636367, segText = 0xF2F2F7,
        field = 0x1C1C1E, fieldBorder = 0x4A4A4D,
        menu = 0x2E2E31, menuBorder = 0x4A4A4E, menuSel = 0x0A84FF, menuSelText = 0xFFFFFF,
        menuText = 0xF2F2F7, menuDisabled = 0x6A6A6F, menuSep = 0x434346, dialog = 0x2E2E31,
        toast = 0xE5E5EA, toastText = 0x1C1C1E, scroll = 0x5A5A5E, bar = 0x1E1E21,
    },
}
-- kolory ikon kategorii i awatarow
local CAT = {
    account = 0xAF52DE, look = 0x0A84FF, wallpaper = 0x32ADE6, desktop = 0x5E5CE6,
    files = 0xFF9F0A, users = 0x34C759, system = 0x8E8E93,
}
local AVATARS = { 0xFF9F0A, 0x34C759, 0x0A84FF, 0xAF52DE, 0xFF375F, 0x32ADE6, 0xE8A800, 0x5E5CE6 }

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
    { id = "look", label = "Wygląd", sym = "look" },
    { id = "wallpaper", label = "Tapeta", sym = "picture" },
    { id = "desktop", label = "Pulpit", sym = "monitor" },
    { id = "files", label = "Pliki", sym = "folder" },
    { id = "users", label = "Użytkownicy", sym = "users", group = true },
    { id = "system", label = "System", sym = "gear" },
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
local function footer(y, text)
    local lines = F:wrap(text, cardW - 16)
    for i, l in ipairs(lines) do S:text(F, cardX + 8, y + 5 + (i - 1) * 10, l, TH.sub) end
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

local function avatarColor(name)
    local n = 0
    for i = 1, #name do n = n + name:byte(i) end
    return pal:color(AVATARS[n % #AVATARS + 1])
end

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
-- Tapeta: lista obrazkow i podglad
-- ---------------------------------------------------------------------
local function wallpaperName(path)
    if not path then return "Jednolity kolor" end
    local name = fs.getName(path)
    local preset = fs.combine(ROOT, "wallpapers")
    if fs.getDir(fs.combine(path, "")) == fs.combine(preset, "") then
        local n = name:gsub("%.[^.]+$", "")
        return (n:sub(1, 1):upper() .. n:sub(2))
    end
    return name
end

-- Wbudowane tapety + pliki .nfp/.nft/.bimg/.iwp z katalogu domowego
-- (do 4 poziomow, bez ukrytych folderow).
local function findWallpapers()
    local list = { { label = "Brak (sam kolor)", path = nil } }
    local presets = fs.combine(ROOT, "wallpapers")
    if fs.isDir(presets) then
        local names = fs.list(presets)
        table.sort(names)
        for _, n in ipairs(names) do
            if wallpaperLib.EXT[wallpaperLib.ext(n) or ""] then
                local base = n:gsub("%.[^.]+$", "")
                list[#list + 1] = { label = base:sub(1, 1):upper() .. base:sub(2), path = "/" .. fs.combine(presets, n), preset = true }
            end
        end
    end
    local home = gui.home()
    local found = 0
    local function scan(dir, depth)
        if depth > 4 or found >= 60 then return end
        local ok, names = pcall(fs.list, dir)
        if not ok then return end
        table.sort(names)
        for _, n in ipairs(names) do
            local p = fs.combine(dir, n)
            if fs.isDir(p) then
                if n:sub(1, 1) ~= "." then scan(p, depth + 1) end
            elseif wallpaperLib.EXT[wallpaperLib.ext(n) or ""] then
                found = found + 1
                local rel = p:sub(#fs.combine(home, "") + 2)
                list[#list + 1] = { label = "~/" .. rel, path = "/" .. p }
            end
        end
    end
    scan(fs.combine(home, ""), 1)
    -- biezaca tapeta spoza listy (np. ustawiona z Plikow)
    local cur = gui.config("wallpaperImage")
    if cur then
        local known = false
        for _, e in ipairs(list) do if e.path == cur then known = true end end
        if not known then list[#list + 1] = { label = cur, path = cur } end
    end
    return list
end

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
        local h = fs.open(path, "rb")
        if not h then
            preview.err = "Nie można otworzyć pliku"
            return nil, preview.err
        end
        local data = h.readAll() or ""
        h.close()
        local err
        img, err = wallpaperLib.parse(data, wallpaperLib.ext(path))
        if not img then
            preview.err = tostring(err or "Nieznany format pliku")
            return nil, preview.err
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
    wpList = wpList or findWallpapers()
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
        S:text(F, tx, y + 12, F:fit(wallpaperName(cur), tw, true), TH.text, true)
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
    actionRow("arrange", y, "Uporządkuj ikony")
    return footer(y + RH, "Ikony można też przeciągać myszką po pulpicie.")
end

-- Rozszerzenia znane aplikacjom + te wybrane przez uzytkownika.
local function fileTypes()
    local apps = gui.apps()
    local assoc = gui.assoc()
    local exts, seen = {}, {}
    local function addExt(e)
        if e ~= "*" and e ~= "dir" and e ~= "" and not seen[e] then
            seen[e] = true
            exts[#exts + 1] = e
        end
    end
    for _, a in ipairs(apps) do
        for _, e in ipairs(a.opens or {}) do addExt(e) end
    end
    for e in pairs(assoc) do addExt(e) end
    table.sort(exts)
    local out = {}
    for _, e in ipairs(exts) do
        local best, any = {}, {}
        for _, a in ipairs(apps) do
            local hit = false
            for _, o in ipairs(a.opens or {}) do
                if o == e then hit = "best" elseif o == "*" and not hit then hit = "any" end
            end
            if hit == "best" then best[#best + 1] = a elseif hit == "any" then any[#any + 1] = a end
        end
        for _, a in ipairs(any) do best[#best + 1] = a end
        local cur = assoc[e]
        local name
        for _, a in ipairs(best) do
            if a.id == cur then name = a.name end
        end
        out[#out + 1] = {
            ext = e, handlers = best, chosen = cur ~= nil, cur = cur,
            app = name or (best[1] and best[1].name) or "-",
        }
    end
    return out
end

local function drawFiles(y)
    y = title(y, "Pliki")
    y = header(y, "Domyślne aplikacje")
    local types = fileTypes()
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
    local sessions = {}
    for _, s in ipairs(gui.sessions()) do sessions[s.user] = s.active and "aktywny" or "zalogowany" end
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

local function autostart()
    return fs.exists("/startup/iskra.lua")
end

local sysIcon = nil
local function drawSystem(y)
    y = title(y, "System")
    card(y, 46)
    if sysIcon == nil then
        sysIcon = pui.loadIpx(fs.combine(ROOT, "apps/about/icon.ipx"), ICON_PAL) or false
    end
    if sysIcon then
        S:image(sysIcon, L, y + 9)
    else
        catIcon(L, y + 9, PAGES[#PAGES], 24)
    end
    local tx = L + 32
    S:text(F, tx, y + 8, F:fit("Iskra OS " .. iskra.version, R - tx, true), TH.text, true)
    S:text(F, tx, y + 19, F:fit("Jądro " .. kernel.version, R - tx), TH.sub)
    local cl = os.getComputerLabel()
    S:text(F, tx, y + 30, F:fit("Komputer #" .. os.getComputerID() .. (cl and (" \"" .. cl .. "\"") or ""), R - tx), TH.sub)
    y = y + 46 + 12

    y = header(y, "Ustawienia systemowe")
    card(y, 4 * RH)
    local ry = y
    rowZone("autostart", ry)
    label(ry, "Uruchamiaj przy starcie", R - L - 30)
    switch("autostart", R - 23, ry + 2, autostart())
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
}

local function drawSidebar()
    S:fill(0, 0, SBW, PH, TH.side)
    S:fill(SBW - 1, 0, 1, PH, TH.sideLine)
    local me = tostring(gui.user())
    local y = 6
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
    if wide and not page then page = "look" end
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
-- zdarzenia, ktore przychodza, gdy otwarte jest menu albo dialog
function appCtx.onEvent(ev)
    if ev[1] == "iskra_theme" then
        applyTheme()
        return true
    elseif ev[1] == "timer" and ev[2] == messageTimer then
        message, messageTimer = nil, nil
    end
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
    form = nil
    setFocus(nil)
    if id == "wallpaper" then wpList = nil end
end

local function changePassword()
    local v = {}
    for _, fl in ipairs(form) do v[fl.id] = fl.f.text end
    local me = gui.user()
    if v.new == "" then return say("Nowe hasło nie może być puste", "error") end
    if v.new ~= v.new2 then
        form[#form].f:set("")
        return say("Hasła się różnią", "error")
    end
    local ok, err = users.setPassword(me, v.new, v.old)
    if ok then
        say("Hasło zostało zmienione")
        form = nil
        setFocus(nil)
    else
        say(err, "error")
        if form[1].id == "old" then form[1].f:set("") end
    end
end

local function addUser()
    local name = kit:prompt(appCtx, "Nowe konto", "Nazwa konta (małe litery, cyfry):", "")
    if not name or name == "" then return end
    local ok, err = users.validName(name)
    if not ok then return say(err, "error") end
    if users.exists(name) then return say("Konto " .. name .. " już istnieje", "error") end
    local pw = kit:prompt(appCtx, "Nowe konto", "Hasło dla " .. name .. ":", nil, true)
    if not pw or pw == "" then return end
    local pw2 = kit:prompt(appCtx, "Nowe konto", "Powtórz hasło:", nil, true)
    if pw ~= pw2 then return say("Hasła się różnią", "error") end
    local done, res, rerr = asRoot("Dodawanie kont wymaga hasła roota.", users.add, name, pw)
    if done then
        if res then say("Dodano konto " .. name) else say(rerr, "error") end
    end
end

local function userPassword(name)
    local pw = kit:prompt(appCtx, "Zmiana hasła", "Nowe hasło dla " .. name .. ":", nil, true)
    if not pw or pw == "" then return end
    local pw2 = kit:prompt(appCtx, "Zmiana hasła", "Powtórz hasło:", nil, true)
    if pw ~= pw2 then return say("Hasła się różnią", "error") end
    local done, res, rerr = asRoot("Zmiana hasła innego konta wymaga hasła roota.", users.setPassword, name, pw)
    if done then
        if res then say("Zmieniono hasło: " .. name) else say(rerr, "error") end
    end
end

local function delUser(name)
    if name == "root" then return end
    for _, s in ipairs(gui.sessions()) do
        if s.user == name then return say(name .. " jest zalogowany - najpierw musi się wylogować", "error") end
    end
    if not kit:confirm(appCtx, "Usuń konto", "Usunąć konto " .. name .. "?", "Usuń", "Anuluj", true) then return end
    local wipe = kit:confirm(appCtx, "Usuń konto", "Usunąć też pliki z katalogu " .. users.home(name) .. "?",
        "Usuń pliki", "Zostaw", true)
    local done, res, rerr = asRoot("Usuwanie kont wymaga hasła roota.", function()
        local ok, err = users.remove(name)
        if ok and wipe then users.removeHome(name) end
        return ok, err
    end)
    if done then
        if res then say("Usunięto konto " .. name) else say(rerr, "error") end
    end
end

local function setAutostart(on)
    local done, res = asRoot("Zmiana autostartu wymaga hasła roota.", function()
        if on then
            if fs.exists("/startup") and not fs.isDir("/startup") then
                error("Plik /startup już istnieje - dopisz do niego: shell.run(\"/iskra.lua\")", 0)
            end
            if not fs.isDir("/startup") then fs.makeDir("/startup") end
            local h = assert(fs.open("/startup/iskra.lua", "w"))
            h.write('shell.run("' .. ROOT:gsub("/iskra$", "") .. '/iskra.lua")\n')
            h.close()
        elseif fs.exists("/startup/iskra.lua") then
            fs.delete("/startup/iskra.lua")
        end
        return true
    end)
    if done and res then say(on and "Autostart włączony" or "Autostart wyłączony") end
end

local function setSystemSetting(key, value, text)
    local done, res = asRoot("Ustawienia systemu wymagają hasła roota.", function()
        settings.set(key, value)
        return settings.save()
    end)
    if done then
        if res then say(text) else say("Nie udało się zapisać ustawień", "error") end
    end
end

local function chooseApp(t, x, y)
    local items = { { label = "Automatycznie", checked = not t.chosen }, "-" }
    for _, a in ipairs(t.handlers) do items[#items + 1] = { label = a.name, checked = t.cur == a.id } end
    local c = kit:menu(appCtx, x, y, items)
    if c == 1 then
        gui.setAssoc(t.ext, nil)
        say("Pliki ." .. t.ext .. ": wybór automatyczny")
    elseif c and c > 2 then
        local a = t.handlers[c - 2]
        gui.setAssoc(t.ext, a.id)
        say("Pliki ." .. t.ext .. ": " .. a.name)
    end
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
    elseif id:sub(1, 6) == "theme:" then
        gui.setConfig("theme", id:sub(7))
    elseif id:sub(1, 3) == "wp:" then
        local v = id:sub(4)
        gui.setConfig("wallpaper", v ~= "default" and tonumber(v) or nil)
    elseif id == "shadows" then
        gui.setConfig("shadows", gui.config("shadows") == false)
    elseif id == "wpitem" then
        local ok, err = gui.setWallpaperImage(data.path)
        if not ok then say(err, "error") end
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
        local path = kit:prompt(appCtx, "Tapeta z pliku", "Ścieżka do pliku .nfp, .nft, .bimg albo .iwp:", gui.home() .. "/")
        if path and path ~= "" then
            if path:sub(1, 1) ~= "/" then path = fs.combine(gui.home(), path) end
            local ok, err = gui.setWallpaperImage(path)
            if ok then wpList = nil else say(err, "error") end
        end
    elseif id:sub(1, 6) == "clock:" then
        gui.setConfig("clock", id:sub(7))
    elseif id:sub(1, 5) == "icon:" then
        local appId = id:sub(6)
        for _, a in ipairs(gui.apps()) do
            if a.id == appId then gui.setDesktopApp(appId, not a.desktop) end
        end
    elseif id == "arrange" then
        gui.resetIcons()
        say("Ikony uporządkowane")
    elseif id == "type" then
        chooseApp(data, x, y + 4)
    elseif id == "passwd" then
        changePassword()
    elseif id == "lock" then
        gui.lock()
    elseif id == "logout" then
        if kit:confirm(appCtx, "Wyloguj", "Zamknąć wszystkie programy i wylogować?", "Wyloguj", "Anuluj", true) then
            gui.logout()
        end
    elseif id == "user" then
        local c = kit:menu(appCtx, x, y + 4, {
            { label = "Zmień hasło..." },
            { label = "Usuń konto...", disabled = data == "root" },
        })
        if c == 1 then userPassword(data) elseif c == 2 then delUser(data) end
    elseif id == "useradd" then
        addUser()
    elseif id == "autostart" then
        setAutostart(not autostart())
    elseif id:sub(1, 9) == "deftheme:" then
        setSystemSetting("iskra.theme", id:sub(10), "Zapisano motyw dla nowych kont")
    elseif id == "label" then
        local text = kit:prompt(appCtx, "Etykieta komputera", "Nowa etykieta (puste = brak):", os.getComputerLabel() or "")
        if text then
            local done = asRoot("Zmiana etykiety wymaga hasła roota.", os.setComputerLabel, text ~= "" and text or nil)
            if done then say("Zmieniono etykietę") end
        end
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
    if name == "mouse_click" then
        onClick(ev[2], ev[3], ev[4])
    elseif name == "mouse_move" then
        local z = ev[3] and hb:test(ev[3], ev[4])
        local k = (z and z.id ~= "nop") and z.key or nil
        dirty = k ~= hover
        hover = k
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
    elseif name == "iskra_focus" then
        if not ev[2] then hover = nil end
    else
        dirty = false
    end
    if dirty then
        render()
        present()
    end
end
