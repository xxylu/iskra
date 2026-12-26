--[[
  Iskra OS - dekoder PNG w czystej Lua (dla aplikacji Zrzuty)

  png.decode(data, opts) -> obraz albo nil, blad
    data - zawartosc pliku (napis bajtow)
    opts.maxW, opts.maxH - wieksze obrazy sa od razu zmniejszane o calkowita
                           krotnosc (srednia z kwadratu k x k pikseli), zeby
                           nie trzymac w pamieci milionow pikseli
    opts.background      - kolor 0xRRGGBB pod przezroczystymi pikselami
    opts.progress(f)     - wolane co jakis czas (f = 0..1); tu program moze
                           oddac sterowanie systemowi
  Obraz: { w, h, srcW, srcH, scale = k, rows = { {0xRRGGBB, ...}, ... } }

  png.info(data) -> szerokosc, wysokosc (tylko naglowek)

  Obslugiwane: wszystkie typy kolorow (szarosc, RGB, paleta, z kanalem
  alfa), glebie 1-16 bitow, przezroczystosc tRNS. Bez przeplotu (Adam7).
  Dekompresja (inflate) idzie strumieniowo: wiersze sa odfiltrowywane i
  zmniejszane w trakcie, w pamieci jest tylko okno 32 KB + 2 wiersze.
]]

local png = {}

local byte, char, floor = string.byte, string.char, math.floor

local POW = {}
for i = 0, 40 do POW[i] = 2 ^ i end

local SIGNATURE = "\137PNG\r\n\26\n"

local function u32(s, i)
    local a, b, c, d = byte(s, i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

-- ---------------------------------------------------------------------
-- Inflate (RFC 1951), dekodowanie Huffmana jak w "puff" z zlib
-- ---------------------------------------------------------------------
local LBASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
    131, 163, 195, 227, 258 }
local LEXT = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DBASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
    2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
local DEXT = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local CL_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

-- Kanoniczny kod Huffmana z dlugosci kodow lengths[0..n-1].
local function huffman(lengths, n)
    local counts = {}
    for i = 0, 15 do counts[i] = 0 end
    for s = 0, n - 1 do
        local l = lengths[s] or 0
        counts[l] = counts[l] + 1
    end
    local offs = { [1] = 0 }
    for len = 1, 14 do offs[len + 1] = offs[len] + counts[len] end
    local symbols = {}
    for s = 0, n - 1 do
        local l = lengths[s] or 0
        if l ~= 0 then
            symbols[offs[l]] = s
            offs[l] = offs[l] + 1
        end
    end
    return { counts = counts, symbols = symbols }
end

local FIXED_LIT, FIXED_DIST
do
    local l = {}
    for i = 0, 143 do l[i] = 8 end
    for i = 144, 255 do l[i] = 9 end
    for i = 256, 279 do l[i] = 7 end
    for i = 280, 287 do l[i] = 8 end
    FIXED_LIT = huffman(l, 288)
    local d = {}
    for i = 0, 29 do d[i] = 5 end
    FIXED_DIST = huffman(d, 30)
end

local function corrupt(what) error("Uszkodzony plik PNG (" .. what .. ")", 0) end

--[[ Rozpakowuje strumien zlib z data od pozycji pos. Kazdy bajt trafia do
     bufora cyklicznego win (rozmiar RS, indeksy 1..RS); po kazdym symbolu
     sprawdzamy, czy uzbieral sie caly wiersz obrazu - wtedy onData(n)
     (n = liczba wszystkich dotad wypakowanych bajtow) go przetwarza i
     zwraca, od ktorej pozycji znow zawolac. Zwraca false, gdy obraz gotowy. ]]
local function inflate(data, pos, win, RS, onData, firstCall)
    local bitbuf, bitcnt = 0, 0
    local n = 0
    local nextCall = firstCall

    local function getbits(k)
        while bitcnt < k do
            local b = byte(data, pos)
            if not b then corrupt("koniec danych") end
            bitbuf = bitbuf + b * POW[bitcnt]
            pos = pos + 1
            bitcnt = bitcnt + 8
        end
        local p = POW[k]
        local v = bitbuf % p
        bitbuf = (bitbuf - v) / p
        bitcnt = bitcnt - k
        return v
    end

    local function decode(h)
        local counts, symbols = h.counts, h.symbols
        local code, first, index = 0, 0, 0
        for len = 1, 15 do
            if bitcnt == 0 then
                local b = byte(data, pos)
                if not b then corrupt("koniec danych") end
                bitbuf, bitcnt, pos = b, 8, pos + 1
            end
            local bit = bitbuf % 2
            bitbuf = (bitbuf - bit) / 2
            bitcnt = bitcnt - 1
            code = code + bit
            local count = counts[len]
            if code - count < first then return symbols[index + code - first] end
            index = index + count
            first = (first + count) * 2
            code = code * 2
        end
        corrupt("kod Huffmana")
    end

    local function dynamicTables()
        local nlen = getbits(5) + 257
        local ndist = getbits(5) + 1
        local ncode = getbits(4) + 4
        if nlen > 286 or ndist > 30 then corrupt("tablice kodow") end
        local cl = {}
        for i = 1, 19 do cl[CL_ORDER[i]] = i <= ncode and getbits(3) or 0 end
        local clh = huffman(cl, 19)
        local lengths = {}
        local i = 0
        while i < nlen + ndist do
            local sym = decode(clh)
            if sym < 16 then
                lengths[i] = sym
                i = i + 1
            else
                local len, rep = 0, 0
                if sym == 16 then
                    if i == 0 then corrupt("powtorzenie bez dlugosci") end
                    len, rep = lengths[i - 1], 3 + getbits(2)
                elseif sym == 17 then
                    rep = 3 + getbits(3)
                else
                    rep = 11 + getbits(7)
                end
                if i + rep > nlen + ndist then corrupt("za duzo dlugosci") end
                for _ = 1, rep do
                    lengths[i] = len
                    i = i + 1
                end
            end
        end
        local lit, dist = {}, {}
        for s = 0, nlen - 1 do lit[s] = lengths[s] end
        for s = 0, ndist - 1 do dist[s] = lengths[nlen + s] end
        return huffman(lit, nlen), huffman(dist, ndist)
    end

    -- naglowek zlib
    local cmf, flg = byte(data, pos, pos + 1)
    if not flg or cmf % 16 ~= 8 or (cmf * 256 + flg) % 31 ~= 0 then corrupt("naglowek zlib") end
    if floor(flg / 32) % 2 == 1 then corrupt("slownik zlib") end
    pos = pos + 2

    repeat
        local final = getbits(1)
        local btype = getbits(2)
        if btype == 0 then
            -- blok bez kompresji: reszta biezacego bajtu jest pomijana
            bitbuf, bitcnt = 0, 0
            local a, b, c, d = byte(data, pos, pos + 3)
            if not d then corrupt("koniec danych") end
            local len = a + b * 256
            if len + c + d * 256 ~= 65535 then corrupt("dlugosc bloku") end
            pos = pos + 4
            if pos + len - 1 > #data then corrupt("koniec danych") end
            for i = pos, pos + len - 1 do
                win[n % RS + 1] = byte(data, i)
                n = n + 1
                if n >= nextCall then
                    nextCall = onData(n)
                    if not nextCall then return end
                end
            end
            pos = pos + len
        elseif btype == 3 then
            corrupt("typ bloku")
        else
            local lit, dist
            if btype == 1 then lit, dist = FIXED_LIT, FIXED_DIST else lit, dist = dynamicTables() end
            while true do
                local sym = decode(lit)
                if sym < 256 then
                    win[n % RS + 1] = sym
                    n = n + 1
                elseif sym == 256 then
                    break
                else
                    sym = sym - 256
                    if sym > 29 then corrupt("dlugosc") end
                    local len = LBASE[sym] + getbits(LEXT[sym])
                    local ds = decode(dist)
                    if ds > 29 then corrupt("odleglosc") end
                    local d = DBASE[ds + 1] + getbits(DEXT[ds + 1])
                    if d > n then corrupt("odleglosc") end
                    local src = n - d
                    for _ = 1, len do
                        win[n % RS + 1] = win[src % RS + 1]
                        n = n + 1
                        src = src + 1
                    end
                end
                if n >= nextCall then
                    nextCall = onData(n)
                    if not nextCall then return end
                end
            end
        end
    until final == 1
    onData(n, true)
end

-- ---------------------------------------------------------------------
-- Pliki PNG
-- ---------------------------------------------------------------------
local CHANNELS = { [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 }
local DEPTHS = {
    [0] = { [1] = true, [2] = true, [4] = true, [8] = true, [16] = true },
    [2] = { [8] = true, [16] = true },
    [3] = { [1] = true, [2] = true, [4] = true, [8] = true },
    [4] = { [8] = true, [16] = true },
    [6] = { [8] = true, [16] = true },
}

-- Czyta kawalki pliku. Zwraca naglowek, palete, tRNS i polaczone IDAT.
local function chunks(data)
    if data:sub(1, 8) ~= SIGNATURE then return nil, "To nie jest plik PNG" end
    local pos = 9
    local hdr, plte, trns, idat = nil, nil, nil, {}
    while pos + 7 <= #data do
        local len = u32(data, pos)
        local typ = data:sub(pos + 4, pos + 7)
        local body = data:sub(pos + 8, pos + 7 + len)
        if #body < len then return nil, "Plik PNG jest uciety" end
        if typ == "IHDR" then
            if len < 13 then return nil, "Zly naglowek PNG" end
            hdr = {
                w = u32(body, 1), h = u32(body, 5), depth = byte(body, 9), ctype = byte(body, 10),
                compression = byte(body, 11), filter = byte(body, 12), interlace = byte(body, 13),
            }
        elseif typ == "PLTE" then
            plte = {}
            for i = 0, floor(len / 3) - 1 do
                local r, g, b = byte(body, i * 3 + 1, i * 3 + 3)
                plte[i] = r * 65536 + g * 256 + b
            end
        elseif typ == "tRNS" then
            trns = body
        elseif typ == "IDAT" then
            idat[#idat + 1] = body
        elseif typ == "IEND" then
            break
        end
        pos = pos + 12 + len
    end
    if not hdr then return nil, "Brak naglowka PNG" end
    return hdr, plte, trns, table.concat(idat)
end

function png.info(data)
    if type(data) ~= "string" or data:sub(1, 8) ~= SIGNATURE or #data < 24 then return nil end
    return u32(data, 17), u32(data, 21)
end

function png.decode(data, opts)
    opts = opts or {}
    local hdr, plte, trns, idat = chunks(data)
    if not hdr then return nil, plte end
    local W, H, depth, ctype = hdr.w, hdr.h, hdr.depth, hdr.ctype
    if W < 1 or H < 1 then return nil, "Pusty obraz" end
    if W * H > 40000000 then return nil, ("Obraz jest za duzy (%dx%d)"):format(W, H) end
    if not CHANNELS[ctype] or not DEPTHS[ctype][depth] then
        return nil, ("Nieobslugiwany rodzaj PNG (kolor %d, %d bit)"):format(ctype, depth)
    end
    if hdr.compression ~= 0 or hdr.filter ~= 0 then return nil, "Nieznana metoda kompresji PNG" end
    if hdr.interlace ~= 0 then return nil, "PNG z przeplotem (interlace) nie jest obslugiwany" end
    if ctype == 3 and not plte then return nil, "Brak palety w pliku PNG" end
    if #idat == 0 then return nil, "Brak danych obrazu" end

    local bgc = opts.background or 0x333333
    local bgR, bgG, bgB = floor(bgc / 65536) % 256, floor(bgc / 256) % 256, bgc % 256

    -- przezroczystosc: alfa palety albo kolor-klucz (szarosc / RGB)
    local palAlpha, keyGray, keyR, keyG, keyB
    if trns then
        if ctype == 3 then
            palAlpha = {}
            for i = 1, #trns do palAlpha[i - 1] = byte(trns, i) end
        elseif ctype == 0 and #trns >= 2 then
            keyGray = byte(trns, 1) * 256 + byte(trns, 2)
        elseif ctype == 2 and #trns >= 6 then
            keyR = byte(trns, 1) * 256 + byte(trns, 2)
            keyG = byte(trns, 3) * 256 + byte(trns, 4)
            keyB = byte(trns, 5) * 256 + byte(trns, 6)
        end
    end
    -- paleta jako trzy tablice (z nalozona przezroczystoscia)
    local pR, pG, pB = {}, {}, {}
    if ctype == 3 then
        for i = 0, 255 do
            local c = plte[i] or 0
            local r, g, b = floor(c / 65536), floor(c / 256) % 256, c % 256
            local a = palAlpha and palAlpha[i] or 255
            if a < 255 then
                r = (r * a + bgR * (255 - a)) / 255
                g = (g * a + bgG * (255 - a)) / 255
                b = (b * a + bgB * (255 - a)) / 255
            end
            pR[i], pG[i], pB[i] = r, g, b
        end
    end

    local channels = CHANNELS[ctype]
    local bitsPP = channels * depth
    local bpp = math.max(1, floor(bitsPP / 8))     -- bajty na piksel (do filtrow)
    local stride = math.ceil(W * bitsPP / 8)
    local rowLen = stride + 1                      -- + bajt filtra

    -- zmniejszanie o k (srednia z kwadratu k x k)
    local maxW, maxH = opts.maxW or 1024, opts.maxH or 1024
    local k = math.max(1, math.ceil(W / maxW), math.ceil(H / maxH))
    local OW, OH = math.ceil(W / k), math.ceil(H / k)
    local colOut, colCnt = {}, {}
    for x = 1, W do
        local o = floor((x - 1) / k) + 1
        colOut[x] = o
        colCnt[o] = (colCnt[o] or 0) + 1
    end
    local accR, accG, accB = {}, {}, {}
    for o = 1, OW do accR[o], accG[o], accB[o] = 0, 0, 0 end
    local accRows = 0
    local rows = {}

    local prev, cur = {}, {}
    for i = 1, stride do prev[i], cur[i] = 0, 0 end
    local rowR, rowG, rowB = {}, {}, {}

    local maxv = POW[depth] - 1
    local is16 = depth == 16

    -- bajty wiersza (po odfiltrowaniu) -> kolory pikseli rowR/G/B
    local function convert()
        if depth < 8 then
            local ppb = 8 / depth          -- pikseli w bajcie
            local mask = POW[depth]
            local x = 1
            for i = 1, stride do
                local v = cur[i]
                for j = ppb - 1, 0, -1 do
                    if x > W then break end
                    local s = floor(v / POW[j * depth]) % mask
                    if ctype == 3 then
                        rowR[x], rowG[x], rowB[x] = pR[s], pG[s], pB[s]
                    else
                        local gray = s * 255 / maxv
                        if keyGray and s == keyGray then
                            rowR[x], rowG[x], rowB[x] = bgR, bgG, bgB
                        else
                            rowR[x], rowG[x], rowB[x] = gray, gray, gray
                        end
                    end
                    x = x + 1
                end
            end
            return
        end
        local step = is16 and 2 or 1
        local i = 1
        for x = 1, W do
            local r, g, b, a
            if ctype == 2 then
                r, g, b = cur[i], cur[i + step], cur[i + 2 * step]
                if keyR then
                    local fr, fg, fb = r, g, b
                    if is16 then fr, fg, fb = r * 256 + cur[i + 1], g * 256 + cur[i + 3], b * 256 + cur[i + 5] end
                    if fr == keyR and fg == keyG and fb == keyB then a = 0 end
                end
            elseif ctype == 6 then
                r, g, b, a = cur[i], cur[i + step], cur[i + 2 * step], cur[i + 3 * step]
            elseif ctype == 3 then
                local s = cur[i]
                r, g, b = pR[s], pG[s], pB[s]
            elseif ctype == 0 then
                r = cur[i]
                if keyGray and (is16 and r * 256 + cur[i + 1] or r) == keyGray then a = 0 end
                g, b = r, r
            else -- 4: szarosc + alfa
                r, a = cur[i], cur[i + step]
                g, b = r, r
            end
            if a and a < 255 then
                r = (r * a + bgR * (255 - a)) / 255
                g = (g * a + bgG * (255 - a)) / 255
                b = (b * a + bgB * (255 - a)) / 255
            end
            rowR[x], rowG[x], rowB[x] = r, g, b
            i = i + bpp
        end
    end

    local function emitRow()
        local out = {}
        for o = 1, OW do
            local cnt = colCnt[o] * accRows
            local r = floor(accR[o] / cnt + 0.5)
            local g = floor(accG[o] / cnt + 0.5)
            local b = floor(accB[o] / cnt + 0.5)
            out[o] = r * 65536 + g * 256 + b
            accR[o], accG[o], accB[o] = 0, 0, 0
        end
        rows[#rows + 1] = out
        accRows = 0
    end

    -- bufor cykliczny: okno LZ77 (32 KB) + zapas na niewypakowane wiersze
    local RS = 32768 + 2 * rowLen + 1024
    local win = {}
    local consumed, y = 0, 0
    local progress = opts.progress
    local lastProgress = os.clock()

    local function processRow()
        local base = consumed
        local ft = win[base % RS + 1]
        local p = base + 1
        if ft == 0 then
            for i = 1, stride do cur[i] = win[(p + i - 1) % RS + 1] end
        elseif ft == 1 then
            for i = 1, stride do
                local v = win[(p + i - 1) % RS + 1]
                if i > bpp then v = v + cur[i - bpp] end
                cur[i] = v % 256
            end
        elseif ft == 2 then
            for i = 1, stride do cur[i] = (win[(p + i - 1) % RS + 1] + prev[i]) % 256 end
        elseif ft == 3 then
            for i = 1, stride do
                local left = i > bpp and cur[i - bpp] or 0
                cur[i] = (win[(p + i - 1) % RS + 1] + floor((left + prev[i]) / 2)) % 256
            end
        elseif ft == 4 then
            for i = 1, stride do
                local a = i > bpp and cur[i - bpp] or 0
                local b = prev[i]
                local c = i > bpp and prev[i - bpp] or 0
                local pa = b - c
                local pb = a - c
                local pc = pa + pb
                if pa < 0 then pa = -pa end
                if pb < 0 then pb = -pb end
                if pc < 0 then pc = -pc end
                local pr
                if pa <= pb and pa <= pc then pr = a elseif pb <= pc then pr = b else pr = c end
                cur[i] = (win[(p + i - 1) % RS + 1] + pr) % 256
            end
        else
            corrupt("filtr wiersza")
        end
        consumed = consumed + rowLen
        y = y + 1

        convert()
        for x = 1, W do
            local o = colOut[x]
            accR[o] = accR[o] + rowR[x]
            accG[o] = accG[o] + rowG[x]
            accB[o] = accB[o] + rowB[x]
        end
        accRows = accRows + 1
        if accRows == k or y == H then emitRow() end
        prev, cur = cur, prev

        if progress and os.clock() - lastProgress > 0.1 then
            progress(y / H)
            lastProgress = os.clock()
        end
    end

    local function onData(n, finished)
        while y < H and n - consumed >= rowLen do processRow() end
        if y >= H then return false end
        if finished then corrupt("za malo danych") end
        return consumed + rowLen
    end

    local ok, err = pcall(inflate, idat, 1, win, RS, onData, rowLen)
    if not ok then return nil, tostring(err) end
    if y < H then return nil, "Uszkodzony plik PNG (za malo danych)" end
    if progress then progress(1) end
    return { w = OW, h = OH, srcW = W, srcH = H, scale = k, rows = rows }
end

return png
