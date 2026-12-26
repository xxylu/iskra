--[[
  Iskra OS - tapety z obrazkow

  Obslugiwane pliki:
    .nfp   - obrazek z programu "paint" (i z Paint w Iskrze): jeden znak =
             jeden piksel (kolor 0-f, spacja = przezroczysty),
    .nft   - "tekst z kolorami" (\30 = kolor tla, \31 = kolor tekstu),
    .bimg  - format "blit image" (np. z konwertera sanjuuni: zdjecia PNG/JPG
             -> obrazek CC); liczy sie pierwsza klatka, wlasna paleta jest
             pomijana (zmienilaby kolory calego systemu),
    .iwp   - tapeta rysowana: opis sceny (np. "scene = zorza"), obraz liczy
             system w pelnej rozdzielczosci ekranu (tryby nie maja znaczenia).

  Tryby:
    fill    - Wypelnij: obraz pokrywa caly ekran, nadmiar jest przycinany
    stretch - Rozciagnij: dokladnie na caly ekran (bez zachowania proporcji)
    fit     - Dopasuj: caly obraz widoczny, po bokach kolor tla
    center  - Wysrodkuj: oryginalny rozmiar, na srodku
    tile    - Sasiadujaco: oryginalny rozmiar, powtarzany jak kafelki

  Przy skalowaniu (fill, stretch, fit) obraz jest probkowany w rozdzielczosci
  "polowek" komorki: znak CC 128-159 dzieli komorke na 2x3 piksele, wiec
  tapeta ma 2x dokladniejsza szerokosc i 3x wysokosc niz zwykle kolory tla.
  Komorka moze miec najwyzej 2 kolory - trzeci zamieniamy na blizszy.

  Modul bez stanu: parse() -> obraz, render() -> wiersze { tekst, fg, tlo }
  dla calego ekranu (blit), gotowe do zapamietania.
]]

local wallpaper = {}

wallpaper.EXT = { nfp = true, nft = true, bimg = true, iwp = true }
wallpaper.MODES = { "fill", "stretch", "fit", "center", "tile" }
wallpaper.MODE_LABEL = {
    fill = "Wypelnij", stretch = "Rozciagnij", fit = "Dopasuj", center = "Wysrodkuj", tile = "Kafelki",
}
wallpaper.MAX_BYTES = 512 * 1024
local MAX_W, MAX_H = 512, 384

local HEXS = "0123456789abcdef"
local isHex = {}
for i = 1, 16 do isHex[HEXS:sub(i, i)] = true end
local HEXCH = {}            -- 0-15 -> znak hex
for i = 0, 15 do HEXCH[i] = HEXS:sub(i + 1, i + 1) end

-- domyslna paleta CC (do wyboru blizszego koloru i kontrastu napisow)
local RGB = {
    ["0"] = { 240, 240, 240 }, ["1"] = { 242, 178, 51 }, ["2"] = { 229, 127, 216 }, ["3"] = { 153, 178, 242 },
    ["4"] = { 222, 222, 108 }, ["5"] = { 127, 204, 25 }, ["6"] = { 242, 178, 204 }, ["7"] = { 76, 76, 76 },
    ["8"] = { 153, 153, 153 }, ["9"] = { 76, 153, 178 }, ["a"] = { 178, 102, 229 }, ["b"] = { 51, 102, 204 },
    ["c"] = { 127, 102, 76 }, ["d"] = { 87, 166, 78 }, ["e"] = { 204, 76, 76 }, ["f"] = { 17, 17, 17 },
}

local function dist(a, b)
    local p, q = RGB[a], RGB[b]
    local dr, dg, db = p[1] - q[1], p[2] - q[2], p[3] - q[3]
    return dr * dr * 3 + dg * dg * 4 + db * db * 2
end

-- Kolor napisu czytelny na danym tle: "f" (czarny) albo "0" (bialy).
function wallpaper.textOn(hex)
    local c = RGB[hex] or RGB["9"]
    local lum = 0.3 * c[1] + 0.59 * c[2] + 0.11 * c[3]
    return lum > 150 and "f" or "0"
end

function wallpaper.ext(path)
    local e = tostring(path):match("%.([^./]+)$")
    return e and e:lower()
end

-- ---------------------------------------------------------------------
-- Wczytywanie
-- Obraz: { w, h, pixel = true|false, rows = { {tekst, fg, tlo}, ... } }
-- ("." w fg/tle = przezroczysty -> kolor tla pulpitu)
-- ---------------------------------------------------------------------
local function normalize(rows, pixelImage)
    local w = 0
    for _, r in ipairs(rows) do w = math.max(w, #r[1]) end
    if w == 0 or #rows == 0 then return nil, "Obraz jest pusty" end
    if w > MAX_W or #rows > MAX_H then
        return nil, ("Obraz jest za duzy (%dx%d, najwyzej %dx%d)"):format(w, #rows, MAX_W, MAX_H)
    end
    for _, r in ipairs(rows) do
        local n = w - #r[1]
        if n > 0 then
            r[1], r[2], r[3] = r[1] .. (" "):rep(n), r[2] .. ("."):rep(n), r[3] .. ("."):rep(n)
        end
    end
    return { w = w, h = #rows, rows = rows, pixel = pixelImage }
end

local function parseNfp(data)
    local rows = {}
    for line in (data .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", ""):lower()
        local bg = line:gsub("[^0-9a-f]", ".")
        rows[#rows + 1] = { (" "):rep(#bg), ("."):rep(#bg), bg }
    end
    while #rows > 0 and not rows[#rows][3]:find("[^.]") do rows[#rows] = nil end
    return normalize(rows, true)
end

local function parseNft(data)
    local rows, row = {}, { "", "", "" }
    local fg, bg = "0", "."
    local i = 1
    while i <= #data do
        local c = data:sub(i, i)
        if (c == "\31" or c == "\30") and i < #data then
            i = i + 1
            local v = data:sub(i, i):lower()
            if c == "\31" then fg = isHex[v] and v or "." else bg = isHex[v] and v or "." end
        elseif c == "\n" then
            rows[#rows + 1] = row
            row, fg, bg = { "", "", "" }, "0", "."
        elseif c ~= "\r" then
            row[1], row[2], row[3] = row[1] .. c, row[2] .. fg, row[3] .. bg
        end
        i = i + 1
    end
    if row[1] ~= "" then rows[#rows + 1] = row end
    return normalize(rows, false)
end

-- Czytnik literalow Lua (tabele, napisy, liczby, true/false/nil) - plik
-- .bimg to dane, wiec nie wykonujemy go jako kodu.
local function readLiteral(src)
    local pos, n = 1, #src
    local depth = 0
    local function skip()
        while pos <= n do
            local c = src:sub(pos, pos)
            if c:match("%s") then
                pos = pos + 1
            elseif src:sub(pos, pos + 1) == "--" then
                local lb = src:match("^%-%-%[(=*)%[", pos)
                if lb then
                    local e = src:find("]" .. lb .. "]", pos, true)
                    pos = e and (e + #lb + 2) or n + 1
                else
                    local e = src:find("\n", pos, true)
                    pos = e and (e + 1) or n + 1
                end
            else
                return
            end
        end
    end
    local value
    local ESC = { a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v",
        ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["\n"] = "\n" }
    local function str(q)
        pos = pos + 1
        local out = {}
        while true do
            if pos > n then error("niezamkniety napis", 0) end
            local c = src:sub(pos, pos)
            if c == q then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                local d = src:sub(pos + 1, pos + 1)
                if ESC[d] then
                    out[#out + 1] = ESC[d]
                    pos = pos + 2
                elseif d == "x" then
                    out[#out + 1] = string.char(tonumber(src:sub(pos + 2, pos + 3), 16) or 0)
                    pos = pos + 4
                elseif d == "z" then
                    pos = pos + 2
                    while src:sub(pos, pos):match("%s") do pos = pos + 1 end
                elseif d:match("%d") then
                    local digits = src:match("^%d%d?%d?", pos + 1)
                    out[#out + 1] = string.char(math.min(255, tonumber(digits)))
                    pos = pos + 1 + #digits
                else
                    error("zla sekwencja w napisie", 0)
                end
            elseif c == "\n" then
                error("niezamkniety napis", 0)
            else
                local e = src:find("[\\\n" .. q .. "]", pos)
                e = e or n + 1
                out[#out + 1] = src:sub(pos, e - 1)
                pos = e
            end
        end
    end
    local function tbl()
        depth = depth + 1
        if depth > 20 then error("za gleboko zagniezdzone tabele", 0) end
        pos = pos + 1
        local t, i = {}, 1
        while true do
            skip()
            local c = src:sub(pos, pos)
            if c == "}" then
                pos = pos + 1
                depth = depth - 1
                return t
            end
            local key
            if c == "[" and src:sub(pos + 1, pos + 1) ~= "[" and src:sub(pos + 1, pos + 1) ~= "=" then
                pos = pos + 1
                key = value()
                skip()
                if src:sub(pos, pos) ~= "]" then error("oczekiwano ]", 0) end
                pos = pos + 1
                skip()
                if src:sub(pos, pos) ~= "=" then error("oczekiwano =", 0) end
                pos = pos + 1
            else
                local name, e = src:match("^([%a_][%w_]*)%s*=()", pos)
                if name and src:sub(e, e) ~= "=" then
                    key, pos = name, e
                end
            end
            local v = value()
            if key == nil then
                t[i] = v
                i = i + 1
            else
                t[key] = v
            end
            skip()
            c = src:sub(pos, pos)
            if c == "," or c == ";" then
                pos = pos + 1
            elseif c ~= "}" then
                error("oczekiwano , albo }", 0)
            end
        end
    end
    value = function()
        skip()
        local c = src:sub(pos, pos)
        if c == "{" then return tbl() end
        if c == '"' or c == "'" then return str(c) end
        local lb = src:match("^%[(=*)%[", pos)
        if lb then
            local s = pos + #lb + 2
            if src:sub(s, s) == "\n" then s = s + 1 end
            local e = src:find("]" .. lb .. "]", s, true)
            if not e then error("niezamkniety napis", 0) end
            pos = e + #lb + 2
            return src:sub(s, e - 1)
        end
        for word, v in pairs { ["true"] = true, ["false"] = false, ["nil"] = false } do
            if src:match("^" .. word .. "%f[^%w_]", pos) then
                pos = pos + #word
                if word == "nil" then return nil end
                return v
            end
        end
        local num = src:match("^%-?0[xX]%x+", pos) or src:match("^%-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if num and num ~= "" and num ~= "-" then
            pos = pos + #num
            return tonumber(num)
        end
        error("nieoczekiwany znak \"" .. c .. "\" (pozycja " .. pos .. ")", 0)
    end
    skip()
    if src:match("^return%f[^%w_]", pos) then pos = pos + 6 end
    local v = value()
    skip()
    if pos <= n then error("nadmiarowe dane na koncu pliku", 0) end
    return v
end

local function parseBimg(data)
    local ok, img = pcall(readLiteral, data)
    if not ok then return nil, "Uszkodzony plik .bimg: " .. tostring(img) end
    if type(img) ~= "table" then return nil, "Uszkodzony plik .bimg" end
    local frame = img[1]
    if type(frame) ~= "table" then return nil, "Plik .bimg nie ma zadnej klatki" end
    local rows = {}
    for i, line in ipairs(frame) do
        if type(line) ~= "table" or type(line[1]) ~= "string" or type(line[2]) ~= "string"
            or type(line[3]) ~= "string" then
            return nil, "Uszkodzony wiersz " .. i .. " w pliku .bimg"
        end
        local t = line[1]
        local f = line[2]:lower():gsub("[^0-9a-f]", "."):sub(1, #t)
        local b = line[3]:lower():gsub("[^0-9a-f]", "."):sub(1, #t)
        f = f .. ("."):rep(#t - #f)
        b = b .. ("."):rep(#t - #b)
        rows[#rows + 1] = { t, f, b }
        if #rows > MAX_H then break end
    end
    return normalize(rows, false)
end

-- ---------------------------------------------------------------------
-- Tapety rysowane (.iwp)
--
-- Plik .iwp to tylko opis sceny - linie "klucz = wartosc" (komentarze
-- zaczynaja sie od "--" albo "#"), np.:
--     scene = zorza
--     seed = 7
-- Obraz liczy system dla biezacego ekranu: w trybie graficznym w
-- prawdziwych pikselach (1 piksel sceny = 1 piksel ekranu, wiec tapeta
-- jest ostra na kazdym rozmiarze), w trybie tekstowym w "polowkach"
-- komorek. Kod scen jest czescia systemu - z pliku nic sie nie wykonuje.
-- Scena: fn(szerokosc, wysokosc, ziarno, unit, glyph, fw, fh) -> wiersze
-- (napisy, bajt = kolor 0-15); unit - ile pikseli ekranu na piksel sceny.
-- ---------------------------------------------------------------------
local SCENES = {}
wallpaper.SCENES = SCENES

do
local floor, sin, abs, sqrt, max, min = math.floor, math.sin, math.abs, math.sqrt, math.max, math.min
local TAU = math.pi * 2
local CH = {}
for i = 0, 255 do CH[i] = string.char(i) end

local WHITE, ORANGE, MAGENTA, LBLUE, YELLOW, LIME, PINK, GRAY = 0, 1, 2, 3, 4, 5, 6, 7
local LGRAY, CYAN, PURPLE, BLUE, BROWN, GREEN, RED, BLACK = 8, 9, 10, 11, 12, 13, 14, 15

-- Liczby pseudolosowe: to samo ziarno = ta sama tapeta.
local function lcg(seed)
    local s = floor(seed or 1) % 2147483647
    if s <= 0 then s = s + 2147483646 end
    return function(a, b)
        s = (s * 16807) % 2147483647
        local r = (s - 1) / 2147483646
        if a then return a + floor(r * (b - a + 1)) end
        return r
    end
end

-- Szum 0-1 zalezny tylko od (x, y) - iskry na wodzie, kratery.
local function hash2(x, y, seed)
    local h = (x * 374761 + y * 668265 + seed * 9871 + 12345) % 2147483647
    h = (h * 16807) % 2147483647
    h = (h * 16807) % 2147483647
    return h / 2147483647
end

-- Gladki szum 1D (n punktow kontrolnych) i suma oktaw.
local function smoothNoise(rand, n)
    local pts = {}
    for i = 0, n + 1 do pts[i] = rand() end
    return function(t)
        local p = t * n
        local i = floor(p)
        local f = p - i
        f = f * f * (3 - 2 * f)
        local a, b = pts[i] or pts[n], pts[i + 1] or pts[n + 1]
        return a + (b - a) * f
    end
end

local function fractal(rand, octaves, first)
    local layers = {}
    for o = 1, octaves do layers[o] = smoothNoise(rand, first * 2 ^ (o - 1)) end
    return function(t)
        local v, amp, total = 0, 1, 0
        for o = 1, octaves do
            v = v + layers[o](t) * amp
            total = total + amp
            amp = amp * 0.5
        end
        return v / total
    end
end

-- Progi ditheringu Bayera 4x4: dwa kolory udaja kolor posredni.
local BAYER = {}
do
    local m = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }
    for y = 0, 3 do
        local r = {}
        for x = 0, 3 do r[x] = (m[y * 4 + x + 1] + 0.5) / 16 end
        BAYER[y] = r
    end
end

-- Odbicie w wodzie: jasne kolory o ton ciemniejsze.
local DARK = { [0] = LGRAY, BROWN, PURPLE, CYAN, ORANGE, GREEN, MAGENTA, GRAY,
    GRAY, BLUE, PURPLE, BLUE, BROWN, GREEN, BROWN, BLACK }

--[[ Zorza: zorza polarna nad osniezonymi gorami i jeziorem, ksiezyc,
     gwiazdy. Duzo roznych tel pod napisami: czern, granat, jasny snieg,
     drobne smugi zorzy, ditheringi i odbicia. ]]
SCENES.zorza = function(pw, ph, seed, unit)
    local u = unit or 1
    local rand = lcg(seed)
    local hy = floor(ph * 0.74)                  -- brzeg jeziora
    -- gory: daleki lancuch (szary, osniezony) i bliskie wzgorza z lasem
    local farN, baseN, backN, nearN = fractal(rand, 6, 2), fractal(rand, 4, 2), fractal(rand, 5, 3), fractal(rand, 5, 3)
    local ridgeF, ridgeB, smooth, hill, nearTop, snowY, lit = {}, {}, {}, {}, {}, {}, {}
    for x = 0, pw - 1 do
        local t = x / pw
        -- "grzbietowy" szum: ostre szczyty tam, gdzie szum przechodzi przez 0,5
        local r = 1 - abs(farN(t) * 2 - 1)
        smooth[x] = ph * (0.71 - 0.1 * baseN(t) - 0.27 * r ^ 2.2)
        ridgeF[x] = floor(smooth[x] + rand() * 1.6 / u)
        -- dalsze pasmo (granatowe, za glownym)
        local rb = 1 - abs(backN(t) * 2 - 1)
        ridgeB[x] = floor(ph * (0.56 - 0.21 * rb ^ 1.3) + rand() * 1.2 / u)
        hill[x] = floor(ph * (0.655 + 0.07 * nearN(t)))
        nearTop[x] = hill[x]
    end
    local win = max(2, floor(6 / u))
    for x = 0, pw - 1 do
        -- zbocze opadajace w prawo jest oswietlone (ksiezyc z prawej)
        lit[x] = smooth[min(pw - 1, x + win)] > smooth[max(0, x - win)] + 0.5
        snowY[x] = ph * (0.52 + 0.015 * sin(x * u * 0.043)) + sin(x * u * 0.17) * 1.5 / u
    end
    -- swierki na wzgorzach
    local x = rand(0, 4)
    while x < pw do
        local th = max(2, floor(ph * (0.025 + rand() * 0.045)))
        local hw = max(1, floor(th * (0.2 + rand() * 0.12)))
        local base = hill[x] + 1
        for dx = -hw, hw do
            local xx = x + dx
            if xx >= 0 and xx < pw then
                local tt = base - floor(th * (1 - abs(dx) / (hw + 1)) + 0.5)
                if tt < nearTop[xx] then nearTop[xx] = tt end
            end
        end
        x = x + max(1, floor(hw * (0.8 + rand() * 2)))
        if rand() < 0.07 then x = x + floor(pw * (0.02 + rand() * 0.07)) end
    end

    -- zorza: kurtyny (dolna krawedz falujaca, w gore zanikaja, pionowe smugi)
    local curtains = {}
    local function curtain(c0, a1, f1, a2, f2, h0, h1, fh, strength, hue)
        local p = {}
        for i = 1, 6 do p[i] = rand() * TAU end
        local base, height, ray = {}, {}, {}
        local yMin, yMax = ph, 0
        for xx = 0, pw - 1 do
            local t, px = xx / pw, xx * u
            local b = ph * (c0 + a1 * sin(TAU * f1 * t + p[1]) + a2 * sin(TAU * f2 * t + p[2]))
            local h = max(2, ph * (h0 + h1 * sin(TAU * fh * t + p[3])))
            local r = (0.5 + 0.5 * sin(px * 0.23 + p[4])) * (0.55 + 0.45 * sin(px * 0.051 + p[5]))
            r = (0.3 + 0.7 * r) * strength * (0.55 + 0.45 * sin(TAU * t * 0.8 + p[6]))
            base[xx], height[xx], ray[xx] = b, h, r
            if b - h * 3 < yMin then yMin = b - h * 3 end
            if b > yMax then yMax = b end
        end
        curtains[#curtains + 1] = {
            base = base, height = height, ray = ray, hue = hue,
            yMin = floor(yMin), yMax = floor(yMax + 4 / u) + 1,
        }
    end
    curtain(0.37, 0.05, 0.9, 0.02, 2.7, 0.14, 0.04, 1.7, 1.0, 0)
    curtain(0.22, 0.04, 1.3, 0.02, 3.1, 0.08, 0.025, 2.3, 0.9, 0.3)
    local FALL = {}
    for i = 0, 96 do FALL[i] = math.exp(-i / 32 * 2.3) end

    -- ksiezyc (sierp) z poswiata
    local mx, my = floor(pw * 0.8), floor(ph * 0.15)
    local R = max(2, floor(min(pw, ph) * 0.05))
    local G = R * 1.8
    local sx, sy, sr2 = mx + R * 0.45, my - R * 0.3, (R * 0.88) ^ 2
    local gy1, gy2, gx1, gx2 = floor(my - G), floor(my + G) + 1, floor(mx - G), floor(mx + G) + 1

    -- gwiazdy (gesciej wysoko), kilka jasnych z krzyzykiem
    local stars = {}
    local function star(sx0, sy0, c)
        if sy0 < 0 then return end
        local row = stars[sy0]
        if not row then row = {} stars[sy0] = row end
        row[sx0] = c
    end
    for _ = 1, floor(pw * hy * u / 360) do
        local y = floor(rand() ^ 1.5 * hy * 0.85)
        local xx = rand(0, pw - 1)
        local r = rand()
        star(xx, y, r < 0.2 and WHITE or (r < 0.65 and LGRAY or GRAY))
        if u == 1 and r < 0.025 and xx > 0 and xx < pw - 1 and y > 0 then
            star(xx, y, WHITE)
            star(xx - 1, y, LGRAY) star(xx + 1, y, LGRAY)
            star(xx, y - 1, LGRAY) star(xx, y + 1, LGRAY)
        end
    end

    local rows, out = {}, {}
    for y = 0, hy - 1 do
        local by = BAYER[y % 4]
        local t = y / hy
        -- niebo: czern, nisko nad gorami granatowa poswiata
        local pb = (t - 0.35) / 0.65
        pb = pb > 0 and pb ^ 1.8 * 0.55 or 0
        local srow = stars[y]
        local act, na = {}, 0
        for i = 1, #curtains do
            local c = curtains[i]
            if y >= c.yMin and y <= c.yMax then na = na + 1 act[na] = c end
        end
        local glowRow = y >= gy1 and y <= gy2
        local dy = y - my
        for xx = 0, pw - 1 do
            local th = by[xx % 4]
            local col
            if y >= nearTop[xx] then
                col = BLACK
            elseif y >= ridgeF[xx] then
                local s0 = snowY[xx]
                if y < s0 then
                    col = lit[xx] and WHITE or LGRAY
                elseif y < s0 + 3 / u and th < 0.5 then
                    col = LGRAY                      -- postrzepiona granica sniegu
                else
                    -- skala: szara, nizej coraz ciemniejsza
                    local p = ((y - ridgeF[xx]) / (hy - ridgeF[xx]) - 0.3) * 0.9
                    col = (p > th) and BLACK or GRAY
                end
            elseif y >= ridgeB[xx] then
                -- dalsze pasmo: granat (rowna szachownica niebieski/czarny),
                -- czapy sniegu tylko przy grani wysokich szczytow
                local s1 = min(ph * 0.42 + sin(xx * u * 0.09) * 2 / u, ridgeB[xx] + ph * 0.035)
                local even = (xx + y) % 2 == 0
                if y < s1 then
                    col = even and LGRAY or BLUE
                else
                    col = even and BLUE or BLACK
                end
            else
                col = (pb > th) and BLUE or BLACK
                local st = srow and srow[xx]
                if st then col = st end
                if glowRow and xx >= gx1 and xx <= gx2 then
                    local dx = xx - mx
                    local d2 = dx * dx + dy * dy
                    if d2 <= R * R then
                        local ex, ey = xx - sx, y - sy
                        if ex * ex + ey * ey > sr2 then
                            col = (d2 > (R - 1) * (R - 1)) and LGRAY or WHITE
                            if col == WHITE and hash2(xx, y, seed) < 0.07 then col = LGRAY end
                        else
                            col = BLACK
                        end
                    elseif not st then
                        local g = 1 - (sqrt(d2) - R) / (G - R)
                        if g > 0 and g * g * 0.6 > th then col = (g > 0.85 and th < 0.3) and CYAN or BLUE end
                    end
                end
                for i = 1, na do
                    local c = act[i]
                    local d = c.base[xx] - y
                    local I
                    if d < 0 then
                        I = 1 + d * u / 4             -- miekka dolna krawedz (4 piksele)
                    else
                        I = FALL[floor(d / c.height[xx] * 32)] or 0
                    end
                    if I > 0 and I * c.ray[xx] * 1.7 > th then
                        local tt = (d > 0 and d / c.height[xx] or 0) + c.hue
                        col = tt < 0.1 and LIME or (tt < 0.5 and GREEN or (tt < 0.9 and CYAN or PURPLE))
                    end
                end
            end
            out[xx + 1] = CH[col]
        end
        rows[y + 1] = table.concat(out, "", 1, pw)
    end

    -- jezioro: odbicie (falujace, ciemniejsze), ksiezycowa sciezka
    local lakeH = ph - hy
    local phase = rand() * TAU
    for y = hy, ph - 1 do
        local k = y - hy
        local t = k / lakeH
        local ys = hy - 1 - floor(k * 1.5)
        if ys < 0 then ys = 0 end
        local src = rows[ys + 1]
        local dx = floor(sin(k * u * 0.85 + phase) * (0.6 + t * 3.2) / u + 0.5)
        local by = BAYER[y % 4]
        local fade = t > 0.5 and (t - 0.5) * 1.4 or 0
        local dark2 = k % 2 == 1
        local mw = R * (0.6 + t * 2.2)
        local pathRow = u > 1 or k % 3 == 1
        for xx = 0, pw - 1 do
            local sx0 = xx + dx
            if sx0 < 0 then sx0 = 0 elseif sx0 >= pw then sx0 = pw - 1 end
            local c = DARK[src:byte(sx0 + 1)] or BLACK
            if dark2 then c = DARK[c] end         -- co drugi wiersz ciemniejszy: tafla
            if fade > by[xx % 4] then c = BLACK end
            if pathRow and abs(xx - mx) < mw then
                local hs = hash2(floor((xx + k * 7) / 4), y, seed)
                if hs < 0.5 - t * 0.3 then c = (hs < 0.12) and WHITE or LGRAY end
            end
            if k == 0 and hash2(xx, 7, seed) < 0.2 then c = GRAY end
            out[xx + 1] = CH[c]
        end
        rows[y + 1] = table.concat(out, "", 1, pw)
    end
    return rows
end

--[[ Plansza testowa: 16 kolorow, wzory co 1-2 piksele, gradienty, paski
     coraz gestsze, okrag z krzyzem i napis czcionka CC - do sprawdzania,
     jak wygladaja litery (podpisy ikon, okna, cienie) na roznych tlach. ]]
SCENES.plansza = function(pw, ph, seed, unit, glyph, fw, fh)
    local u = unit or 1
    local BARS = { WHITE, LGRAY, GRAY, BLACK, RED, ORANGE, YELLOW, LIME,
        GREEN, CYAN, LBLUE, BLUE, PURPLE, MAGENTA, PINK, BROWN }
    local GRAYS = { BLACK, GRAY, LGRAY, WHITE }
    local HUES = { PURPLE, BLUE, CYAN, GREEN, LIME, YELLOW, ORANGE, RED, MAGENTA }
    local B = {}
    for i, f in ipairs { 0.40, 0.47, 0.53, 0.59, 0.65, 0.77, 0.89 } do B[i] = floor(ph * f) end
    -- paski coraz gestsze: od 8 do 1 piksela
    local sweep, acc = {}, 0
    for x = 0, pw - 1 do
        local period = max(2, (16 - 14 * x / pw) / u)
        acc = acc + 2 / period
        sweep[x] = (floor(acc) % 2 == 0) and WHITE or BLACK
    end
    local cx, cy = (pw - 1) / 2, (ph - 1) / 2
    local R = min(pw, ph) * 0.42
    local ring = max(1, 2 / u)
    local R2 = R * 0.2
    -- napisy czcionka CC (powiekszone), biale z czarnym obrysem
    local texts, glyphs = {}, {}
    local function addText(s, scale, yc)
        if not glyph then return end
        local w, h = #s * fw * scale, fh * scale
        texts[#texts + 1] = { s = s, sc = scale, x0 = floor(cx - w / 2 + 0.5), y0 = floor(yc - h / 2 + 0.5), w = w, h = h }
    end
    local s1 = max(1, floor(min(pw, ph) / 100))
    addText("Plansza", s1, cy - R * 0.55)
    addText("tekst testowy 6x9", max(1, floor(s1 / 2)), cy + R * 0.5)
    local function on(tx, px, py)
        local gx, gy = floor((px - tx.x0) / tx.sc), floor((py - tx.y0) / tx.sc)
        if gx < 0 or gy < 0 or gy >= fh or gx >= #tx.s * fw then return false end
        local code = tx.s:byte(floor(gx / fw) + 1)
        local g = glyphs[code]
        if not g then g = glyph(code) or {} glyphs[code] = g end
        local v, bit = g[gy + 1] or 0, 2 ^ (fw - 1 - gx % fw)
        return v % (bit * 2) >= bit
    end

    local rows, out = {}, {}
    for y = 0, ph - 1 do
        local by = BAYER[y % 4]
        local band = 8
        for i = 1, 7 do if y < B[i] then band = i break end end
        local dy = y - cy
        local tl, nt = {}, 0
        for _, tx in ipairs(texts) do
            if y >= tx.y0 - 1 and y <= tx.y0 + tx.h then nt = nt + 1 tl[nt] = tx end
        end
        for x = 0, pw - 1 do
            local col
            if band == 1 then
                col = BARS[floor(x * 16 / pw) + 1]
            elseif band == 2 then
                col = ((x + y) % 2 == 0) and WHITE or BLACK
            elseif band == 3 then
                col = ((floor(x / 2) + floor(y / 2)) % 2 == 0) and WHITE or BLACK
            elseif band == 4 then
                col = (x % 2 == 0) and WHITE or BLACK
            elseif band == 5 then
                col = (y % 2 == 0) and WHITE or BLACK
            elseif band == 6 then
                local t = x / max(1, pw - 1) * 3
                local i = min(2, floor(t))
                col = (t - i > by[x % 4]) and GRAYS[i + 2] or GRAYS[i + 1]
            elseif band == 7 then
                local t = x / max(1, pw - 1) * (#HUES - 1)
                local i = min(#HUES - 2, floor(t))
                col = (t - i > by[x % 4]) and HUES[i + 2] or HUES[i + 1]
            else
                col = sweep[x]
            end
            local dx = x - cx
            local r = sqrt(dx * dx + dy * dy)
            local e = abs(r - R)
            if e < ring then
                col = WHITE
            elseif e < ring + 1 then
                col = BLACK
            elseif r < R then
                local adx, ady = abs(dx), abs(dy)
                if adx < 0.6 or ady < 0.6 or abs(r - R2) < ring * 0.5 then
                    col = WHITE
                elseif adx < 1.6 or ady < 1.6 or abs(r - R2) < ring * 0.5 + 1 then
                    col = BLACK
                end
            end
            for i = 1, nt do
                local tx = tl[i]
                if x >= tx.x0 - 1 and x <= tx.x0 + tx.w then
                    if on(tx, x, y) then
                        col = WHITE
                    elseif on(tx, x - 1, y) or on(tx, x + 1, y) or on(tx, x, y - 1) or on(tx, x, y + 1)
                        or on(tx, x - 1, y - 1) or on(tx, x + 1, y + 1) or on(tx, x - 1, y + 1) or on(tx, x + 1, y - 1) then
                        col = BLACK
                    end
                end
            end
            out[x + 1] = CH[col]
        end
        rows[y + 1] = table.concat(out, "", 1, pw)
    end
    return rows
end
end

local function parseIwp(data)
    local opts = {}
    for line in (data .. "\n"):gmatch("([^\n]*)\n") do
        local l = line:gsub("\r$", "")
        if not l:match("^%s*%-%-") and not l:match("^%s*#") then
            local k, v = l:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k then opts[k:lower()] = v end
        end
    end
    local scene = (opts.scene or ""):lower()
    if not SCENES[scene] then
        local names = {}
        for k in pairs(SCENES) do names[#names + 1] = k end
        table.sort(names)
        return nil, "Nieznana scena \"" .. scene .. "\" (dostepne: " .. table.concat(names, ", ") .. ")"
    end
    local seed = math.floor(tonumber(opts.seed) or 1)
    return { procedural = true, scene = scene, seed = seed, w = 1, h = 1, rows = {} }
end

-- Zamienia zawartosc pliku na obraz. ext: "nfp" | "nft" | "bimg" | "iwp".
function wallpaper.parse(data, ext)
    if type(data) ~= "string" then return nil, "Brak danych" end
    if #data > wallpaper.MAX_BYTES then return nil, "Plik jest za duzy (najwyzej 512 KB)" end
    if ext == "nfp" then return parseNfp(data) end
    if ext == "nft" then return parseNft(data) end
    if ext == "bimg" then return parseBimg(data) end
    if ext == "iwp" then return parseIwp(data) end
    return nil, "Nieobslugiwany format (dozwolone: .nfp, .nft, .bimg, .iwp)"
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------

-- Kolor komorki obrazu: tekst, fg, tlo (z kolorem tla zamiast przezroczystosci).
local function cellAt(img, x, y, base)
    local r = img.rows[y]
    local t, f, b = r[1]:sub(x, x), r[2]:sub(x, x), r[3]:sub(x, x)
    if b == "." then b = base end
    if f == "." then f = b end
    return t, f, b
end

-- 6 pikseli komorki (TL TR ML MR BL BR) obrazu w rozdzielczosci "polowek".
local function cellPixels(img, x, y, base)
    local t, f, b = cellAt(img, x, y, base)
    local code = t:byte() or 32
    if img.pixel or code < 128 or code > 159 then
        return b, b, b, b, b, b
    end
    local bits = code - 128
    local px = {}
    for i = 1, 5 do
        px[i] = (bits % 2 == 1) and f or b
        bits = math.floor(bits / 2)
    end
    return px[1], px[2], px[3], px[4], px[5], b
end

-- 6 pikseli -> znak, fg, tlo (najwyzej 2 kolory; prawy dolny piksel = tlo).
local function encode(px)
    local count, order = {}, {}
    for i = 1, 6 do
        local c = px[i]
        if not count[c] then order[#order + 1] = c end
        count[c] = (count[c] or 0) + 1
    end
    if #order == 1 then return " ", order[1], order[1] end
    table.sort(order, function(a, b)
        if count[a] ~= count[b] then return count[a] > count[b] end
        return a < b
    end)
    local a, b = order[1], order[2]
    if #order > 2 then
        for i = 1, 6 do
            local c = px[i]
            if c ~= a and c ~= b then px[i] = (dist(c, a) <= dist(c, b)) and a or b end
        end
    end
    local bg = px[6]
    local fg = (bg == a) and b or a
    local bits = 0
    for i = 5, 1, -1 do
        bits = bits * 2
        if px[i] == fg then bits = bits + 1 end
    end
    if bits == 0 then return " ", bg, bg end
    return string.char(128 + bits), fg, bg
end

-- Dla innych programow (np. ekran logowania rysuje na tapecie):
-- 6 pikseli komorki <-> znak, fg, tlo.
function wallpaper.decodeCell(ch, f, b)
    local img = { pixel = false, rows = { { ch, f, b } } }
    return { cellPixels(img, 1, 1, b) }
end
function wallpaper.encodeCell(px)
    local copy = {}
    for i = 1, 6 do copy[i] = px[i] end
    return encode(copy)
end

-- Siatka "polowek" calego obrazu (szerokosc 2*w, wysokosc 3*h).
local function subGrid(img, base)
    local grid = {}
    for y = 1, img.h do
        local r1, r2, r3 = {}, {}, {}
        for x = 1, img.w do
            local a, b, c, d, e, f = cellPixels(img, x, y, base)
            local i = 2 * x - 1
            r1[i], r1[i + 1] = a, b
            r2[i], r2[i + 1] = c, d
            r3[i], r3[i + 1] = e, f
        end
        grid[3 * y - 2], grid[3 * y - 1], grid[3 * y] = r1, r2, r3
    end
    return grid
end

local function emptyLines(W, H, base)
    local lines = {}
    for y = 1, H do lines[y] = { (" "):rep(W), (base):rep(W), (base):rep(W) } end
    return lines
end

-- Skalowanie: obraz zajmuje prostokat (ox, oy, tw, th) w komorkach ekranu
-- (moze wychodzic poza ekran - wtedy jest przyciety).
local function renderScaled(img, W, H, base, ox, oy, tw, th)
    local grid = subGrid(img, base)
    local gw, gh = img.w * 2, img.h * 3
    local sx0, sy0, sw, sh = ox * 2, oy * 3, tw * 2, th * 3
    local function sample(X, Y)
        local ix = math.floor((X - sx0) * gw / sw)
        local iy = math.floor((Y - sy0) * gh / sh)
        if ix < 0 or iy < 0 or ix >= gw or iy >= gh then return base end
        return grid[iy + 1][ix + 1]
    end
    local lines = {}
    local px = {}
    for y = 1, H do
        local t, f, b = {}, {}, {}
        local Y = (y - 1) * 3
        for x = 1, W do
            local X = (x - 1) * 2
            px[1], px[2] = sample(X + 0.5, Y + 0.5), sample(X + 1.5, Y + 0.5)
            px[3], px[4] = sample(X + 0.5, Y + 1.5), sample(X + 1.5, Y + 1.5)
            px[5], px[6] = sample(X + 0.5, Y + 2.5), sample(X + 1.5, Y + 2.5)
            t[x], f[x], b[x] = encode(px)
        end
        lines[y] = { table.concat(t), table.concat(f), table.concat(b) }
    end
    return lines
end

-- Bez skalowania: komorki 1:1 (zachowuje tez zwykle znaki z .nft/.bimg).
local function renderExact(img, W, H, base, tile)
    local ox = math.floor((W - img.w) / 2)
    local oy = math.floor((H - img.h) / 2)
    local lines = {}
    for y = 1, H do
        local t, f, b = {}, {}, {}
        for x = 1, W do
            local ix, iy
            if tile then
                ix, iy = (x - 1) % img.w + 1, (y - 1) % img.h + 1
            else
                ix, iy = x - ox, y - oy
            end
            if ix >= 1 and iy >= 1 and ix <= img.w and iy <= img.h then
                t[x], f[x], b[x] = cellAt(img, ix, iy, base)
            else
                t[x], f[x], b[x] = " ", base, base
            end
        end
        lines[y] = { table.concat(t), table.concat(f), table.concat(b) }
    end
    return lines
end

-- ---------------------------------------------------------------------
-- Tryb graficzny: tapeta w prawdziwych pikselach
--
-- Kazda komorka obrazu to 6x9 pikseli: znak rysowany czcionka CC (takze
-- "polowki" 128-159 ze zdjec z sanjuuni), bez limitu dwoch kolorow na
-- komorke ekranu. Skalowanie (fill/fit/stretch) - najblizszy piksel.
-- Wynik: tablica napisow, bajt = indeks koloru 0-15.
-- ---------------------------------------------------------------------
local CHR = {}
for i = 0, 255 do CHR[i] = string.char(i) end

local HEXNUM = {}
for i = 1, 16 do HEXNUM[HEXS:sub(i, i)] = i - 1 end

-- Jasnosc koloru (hex albo indeks 0-15), 0-255.
function wallpaper.luminance(c)
    if type(c) == "number" then c = HEXS:sub(c + 1, c + 1) end
    local p = RGB[c] or RGB["9"]
    return 0.3 * p[1] + 0.59 * p[2] + 0.11 * p[3]
end

--[[ img - obraz z parse() albo nil (sam kolor), pw x ph - rozmiar w pikselach,
     fw, fh - rozmiar znaku w pikselach, glyph(kod) - wiersze znaku (fh liczb
     0-63, najstarszy bit = lewa kolumna). yieldFn - wolane co kilka wierszy
     (duze ekrany, zeby nie przekroczyc limitu czasu CC). ]]
function wallpaper.renderPixels(img, mode, pw, ph, base, fw, fh, glyph, yieldFn)
    base = isHex[base] and base or "9"
    local baseB = CHR[HEXNUM[base]]
    local blank = baseB:rep(pw)
    local rows = {}
    if not img then
        for y = 1, ph do rows[y] = blank end
        return rows
    end
    if img.procedural then
        -- tapeta rysowana: piksel sceny = piksel ekranu
        return SCENES[img.scene](pw, ph, img.seed, 1, glyph, fw, fh)
    end
    -- komorki obrazu jako liczby
    local codes, fgs, bgs = {}, {}, {}
    for y = 1, img.h do
        local r = img.rows[y]
        local cy, fy, by = {}, {}, {}
        for x = 1, img.w do
            local t, f, b = cellAt(img, x, y, base)
            cy[x] = img.pixel and 32 or (t:byte() or 32)
            fy[x], by[x] = HEXNUM[f] or 0, HEXNUM[b] or 15
        end
        codes[y], fgs[y], bgs[y] = cy, fy, by
    end
    local iw, ih = img.w * fw, img.h * fh
    local cellsW, cellsH = math.floor(pw / fw), math.floor(ph / fh)
    -- polozenie obrazu na ekranie (w pikselach) i mapowanie wspolrzednych
    local colCell, colBit, rowCell, rowSub = {}, {}, {}, {}
    local function mapAxis(n, size, isz, cellSz, cellOut, subOut, scaled, origin, span, tile)
        for p = 0, n - 1 do
            local s
            if tile then
                s = p % isz
            elseif scaled then
                s = math.floor((p + 0.5 - origin) * isz / span)
            else
                s = p - origin
            end
            if s >= 0 and s < isz then
                cellOut[p] = math.floor(s / cellSz) + 1
                subOut[p] = s % cellSz
            end
        end
    end
    if mode == "center" or mode == "tile" then
        local ox = math.floor((cellsW - img.w) / 2) * fw
        local oy = math.floor((cellsH - img.h) / 2) * fh
        mapAxis(pw, pw, iw, fw, colCell, colBit, false, ox, nil, mode == "tile")
        mapAxis(ph, ph, ih, fh, rowCell, rowSub, false, oy, nil, mode == "tile")
    else
        local tw, th, ox, oy
        if mode == "stretch" then
            tw, th, ox, oy = pw, ph, 0, 0
        else
            local s
            if mode == "fit" then s = math.min(pw / iw, ph / ih) else s = math.max(pw / iw, ph / ih) end
            tw, th = iw * s, ih * s
            ox, oy = (pw - tw) / 2, (ph - th) / 2
        end
        mapAxis(pw, pw, iw, fw, colCell, colBit, true, ox, tw, false)
        mapAxis(ph, ph, ih, fh, rowCell, rowSub, true, oy, th, false)
    end
    for p = 0, pw - 1 do
        if colBit[p] then colBit[p] = 2 ^ (fw - 1 - colBit[p]) end
    end
    local glyphs = {}
    local done = {}        -- gotowe wiersze obrazu (powiekszenie, kafelki)
    local out = {}
    -- kafelki: wiersz to powtorzony jeden okres obrazu (iw pikseli)
    local rowW = (mode == "tile" and iw < pw) and iw or pw
    for y = 0, ph - 1 do
        local cy, sub = rowCell[y], rowSub[y]
        if not cy then
            rows[y + 1] = blank
        else
            local key = cy * 64 + sub
            local row = done[key]
            if not row then
                local cc, cf, cb = codes[cy], fgs[cy], bgs[cy]
                for x = 0, rowW - 1 do
                    local cx = colCell[x]
                    if cx then
                        local code = cc[cx]
                        local g = glyphs[code]
                        if not g then
                            g = glyph(code) or {}
                            glyphs[code] = g
                        end
                        local v, bit = g[sub + 1] or 0, colBit[x]
                        if v % (bit * 2) >= bit then out[x + 1] = CHR[cf[cx]] else out[x + 1] = CHR[cb[cx]] end
                    else
                        out[x + 1] = baseB
                    end
                end
                row = table.concat(out, "", 1, rowW)
                if rowW < pw then row = row:rep(math.ceil(pw / rowW)):sub(1, pw) end
                done[key] = row
                if yieldFn and y % 32 == 31 then yieldFn() end
            end
            rows[y + 1] = row
        end
    end
    return rows
end

-- Tapeta rysowana w trybie tekstowym: scena w "polowkach" komorek
-- (2x3 na komorke), kazda komorka -> znak 128-159 z dwoma kolorami.
local function sceneCells(img, W, H)
    local rows = SCENES[img.scene](W * 2, H * 3, img.seed, 3)
    local lines, px = {}, {}
    for y = 1, H do
        local r1, r2, r3 = rows[3 * y - 2], rows[3 * y - 1], rows[3 * y]
        local t, f, b = {}, {}, {}
        for x = 1, W do
            local i = 2 * x - 1
            px[1], px[2] = HEXCH[r1:byte(i)], HEXCH[r1:byte(i + 1)]
            px[3], px[4] = HEXCH[r2:byte(i)], HEXCH[r2:byte(i + 1)]
            px[5], px[6] = HEXCH[r3:byte(i)], HEXCH[r3:byte(i + 1)]
            t[x], f[x], b[x] = encode(px)
        end
        lines[y] = { table.concat(t), table.concat(f), table.concat(b) }
    end
    return lines
end

-- Tapeta na ekran W x H. base - kolor tla (hex) pod przezroczystymi
-- miejscami i obok obrazu.
function wallpaper.render(img, mode, W, H, base)
    base = isHex[base] and base or "9"
    if not img then return emptyLines(W, H, base) end
    if img.procedural then return sceneCells(img, W, H) end
    if mode == "center" then return renderExact(img, W, H, base, false) end
    if mode == "tile" then return renderExact(img, W, H, base, true) end
    if mode == "stretch" then return renderScaled(img, W, H, base, 0, 0, W, H) end
    -- fill / fit: skala wspolna dla obu osi (komorka obrazu = komorka ekranu)
    local s
    if mode == "fit" then
        s = math.min(W / img.w, H / img.h)
    else
        s = math.max(W / img.w, H / img.h)
    end
    local tw, th = img.w * s, img.h * s
    return renderScaled(img, W, H, base, (W - tw) / 2, (H - th) / 2, tw, th)
end

return wallpaper
