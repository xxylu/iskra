--[[
  NexiOS - Scena 3D

  Programowy silnik 3D napisany w czystej Lua, bez zadnej akceleracji.
  Wszystko liczy procesor i rysuje do okna graficznego (256 kolorow):

    - rasteryzacja trojkatow wierszami, bufor glebokosci (1/z),
    - cieniowanie Gourauda z odblaskami Blinna-Phonga, swiatlo
      kierunkowe albo punktowe (ruchome),
    - tekstury z korekcja perspektywy (klawisz P: porownanie z mapowaniem
      afinicznym, jak w starych konsolach),
    - obcinanie trojkatow plaszczyzna bliska kamery, odrzucanie tylnych scian,
    - mgla zalezna od odleglosci i dithering (macierz Bayera 4x4),
    - cienie rzutowane na podloge i odbicia w lustrzanej posadzce,
    - teren z mapy wysokosci z woda i przelotem kamery,
    - galaktyka z tysiecy czasteczek z roznicowym obrotem ramion.

  Paleta: kazdy material to rampa 16 odcieni (od cienia do odblasku),
  dlatego oswietlenie to wybor odcienia w rampie, a dithering miesza
  sasiednie odcienie - plynne przejscia mimo palety.

  Sterowanie:
    1-5, Tab         - sceny (albo klikniecie w pasek na dole)
    mysz (lewy)      - obrot kamery, kolko - przyblizanie
    W                - siatka trojkatow
    D                - dithering wl./wyl.
    P                - korekcja perspektywy tekstur wl./wyl.
    Spacja           - pauza animacji
    R                - kamera od nowa
    H                - pomoc
]]

if not (gui and gui.graphics and gui.graphics()) then
    ui.alert("Scena 3D", "Ta aplikacja wymaga CraftOS-PC (tryb graficzny).")
    return
end

term.setGraphicsMode(2)

local floor, ceil, sqrt, sin, cos, abs, min, max, pi = math.floor, math.ceil, math.sqrt, math.sin, math.cos,
    math.abs, math.min, math.max, math.pi
local char, unpack = string.char, table.unpack or unpack
local random = math.random

local NS = 16          -- odcieni w rampie materialu
local TOP = NS - 1
local SKY = 176        -- rampa nieba: 176 (zenit) .. 191 (horyzont = kolor mgly)
local FOGC = SKY + TOP
local NEAR = 0.12

-- =====================================================================
-- Paleta
-- =====================================================================
local nextColor = 16

local function gam(v)
    if v <= 0 then return 0 elseif v >= 1 then return 1 end
    return v ^ (1 / 2.2)
end

-- Rampa materialu: odcien 0 = tylko swiatlo otoczenia, ~12 = pelne swiatlo
-- rozproszone, 15 = odblask (spec: jak jasny). Zwraca indeks pierwszego odcienia.
local function material(r, g, b, spec, amb)
    spec, amb = spec or 0.7, amb or 0.1
    local base = nextColor
    nextColor = nextColor + NS
    local lr, lg, lb = r ^ 2.2, g ^ 2.2, b ^ 2.2
    for k = 0, TOP do
        local t = k / TOP
        local d = min(1, t / 0.8)
        local s = max(0, (t - 0.8) / 0.2)
        s = s * s * spec
        local a = amb + (1 - amb) * d
        term.setPaletteColor(base + k, gam(lr * a + s), gam(lg * a + s), gam(lb * a + s))
    end
    return base
end

local function skyRamp(r0, g0, b0, r1, g1, b1)
    for k = 0, TOP do
        local t = k / TOP
        term.setPaletteColor(SKY + k, r0 + (r1 - r0) * t, g0 + (g1 - g0) * t, b0 + (b1 - b0) * t)
    end
end

-- =====================================================================
-- Bufory obrazu
-- =====================================================================
--[[ Scena jest renderowana w W x H pikseli, najwyzej BUDGET pikseli na
     klatke: w wiekszym oknie w mniejszej rozdzielczosci (skala RS >= 1,
     ulamkowa - obraz traci ostrosc stopniowo, bez skoku do 2x) i
     rozciagana na cale okno (CW x CH). Nakladka (napisy, paski) jest
     zawsze w rozdzielczosci okna, wiec nie rosnie razem z oknem. ]]
local BUDGET = 100000
local CW, CH, RS            -- rozmiar plotna okna i skala sceny
local W, H, N, CX, CY, FOC  -- bufor renderowania
local FB, ZB, ST = {}, {}, {}  -- kolor, glebokosc (1/z), znacznik cienia
local STAMP = 0
local DITH = {}
local BAY = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }
local opt = { dither = true, wire = false, persp = true, help = false, paused = false }
local SCALED = false        -- scena w innej rozdzielczosci niz okno
local SX, SY = {}, {}       -- kolumna / wiersz sceny dla kolumny / wiersza okna (od 0)
local COLREP = {}           -- COLREP[x] (od 1): kolor -> znak powtorzony tyle razy, ile kolumn okna ma kolumna sceny x
-- bufor nakladki w rozdzielczosci okna: wiersz y (od 0) jest w nim tylko,
-- gdy UROW[y] == USTAMP (rozwiniety ze sceny przed rysowaniem nakladki)
local UB, UROW, USTAMP = {}, {}, 0
local HB, HW, HH            -- bufor i rozmiar, na ktorym rysuje nakladka (UB albo FB)

local function buildDither()
    for r = 1, 4 do
        local row = {}
        for x = 0, W - 1 do
            row[x + 1] = opt.dither and (BAY[(r - 1) * 4 + x % 4 + 1] + 0.5) / 16 or 0.5
        end
        DITH[r] = row
    end
end

local REPS = {}             -- REPS[n][kolor] = znak koloru n razy
local function repsOf(n)
    local t = REPS[n]
    if not t then
        t = {}
        for c = 0, 255 do t[c] = char(c):rep(n) end
        REPS[n] = t
    end
    return t
end

local function resize()
    CW, CH = term.getSize(true)
    RS = max(1, sqrt(CW * CH / BUDGET))
    W, H = max(16, floor(CW / RS)), max(16, floor(CH / RS))
    N = W * H
    for i = 1, N do FB[i], ZB[i], ST[i] = 15, 0, 0 end
    for i = N + 1, #FB do FB[i], ZB[i], ST[i] = nil, nil, nil end
    CX, CY = W / 2, H / 2
    FOC = max(H * 1.05, W * 0.55)
    buildDither()
    SCALED = W ~= CW or H ~= CH
    UROW = {}
    if SCALED then
        for x = 0, CW - 1 do SX[x] = min(W - 1, floor(x * W / CW)) end
        for y = 0, CH - 1 do SY[y] = min(H - 1, floor(y * H / CH)) end
        local cnt = {}
        for x = 0, W - 1 do cnt[x] = 0 end
        for x = 0, CW - 1 do cnt[SX[x]] = cnt[SX[x]] + 1 end
        COLREP = {}
        for x = 0, W - 1 do COLREP[x + 1] = repsOf(cnt[x]) end
        local n = CW * CH
        for i = 1, n do UB[i] = 15 end
        for i = n + 1, #UB do UB[i] = nil end
        HB, HW, HH = UB, CW, CH
    else
        UB, SX, SY, COLREP = {}, {}, {}, {}
        HB, HW, HH = FB, W, H
    end
end

-- wiersz bufora buf (n pikseli od s) jako napis
local function rowString(buf, s, n)
    if n <= 4000 then return char(unpack(buf, s, s + n - 1)) end
    local parts = {}
    for a = s, s + n - 1, 4000 do parts[#parts + 1] = char(unpack(buf, a, min(a + 3999, s + n - 1))) end
    return table.concat(parts)
end

-- wiersz sceny sy rozciagniety na szerokosc okna
local TMP = {}
local function sceneRow(sy)
    local s = sy * W
    for x = 1, W do
        local v = FB[s + x]
        TMP[x] = COLREP[x][v] or char(floor(v)):rep(#COLREP[x][0])
    end
    return table.concat(TMP, "", 1, W)
end

-- wiersze okna y0..y1 do bufora nakladki (rozwiniete ze sceny)
local function need(y0, y1)
    if not SCALED then return end
    for y = max(0, y0), min(CH - 1, y1) do
        if UROW[y] ~= USTAMP then
            local s, d = SY[y] * W + 1, y * CW + 1
            for x = 0, CW - 1 do UB[d + x] = FB[s + SX[x]] end
            UROW[y] = USTAMP
        end
    end
end

local OUT = {}
local function present()
    local k = 0
    if SCALED then
        local lastY, last = -1, nil
        for y = 0, CH - 1 do
            k = k + 1
            if UROW[y] == USTAMP then
                OUT[k] = rowString(UB, y * CW + 1, CW)
            else
                local sy = SY[y]
                if sy ~= lastY then last, lastY = sceneRow(sy), sy end
                OUT[k] = last
            end
        end
    else
        for y = 0, H - 1 do
            k = k + 1
            OUT[k] = rowString(FB, y * W + 1, W)
        end
    end
    for i = k + 1, #OUT do OUT[i] = nil end
    term.drawPixels(0, 0, OUT)
end

-- =====================================================================
-- Kamera i swiatlo
-- =====================================================================
local cam = { x = 0, y = 0, z = -6, yaw = 0, pitch = 0.3, dist = 6, tx = 0, ty = 0, tz = 0 }
local RX, RY, RZ, UX, UY, UZ, FX, FY, FZ = 1, 0, 0, 0, 1, 0, 0, 0, 1
local light = { x = 0.5, y = 0.7, z = -0.5, point = nil }
local fog = { on = false, start = 8, stop = 16 }

local function lookAt(tx, ty, tz)
    local fx, fy, fz = tx - cam.x, ty - cam.y, tz - cam.z
    local l = sqrt(fx * fx + fy * fy + fz * fz)
    fx, fy, fz = fx / l, fy / l, fz / l
    local rx, rz = fz, -fx                     -- prawo = gora x przod
    l = sqrt(rx * rx + rz * rz)
    if l < 1e-6 then rx, rz, l = 1, 0, 1 end
    rx, rz = rx / l, rz / l
    RX, RY, RZ = rx, 0, rz
    UX, UY, UZ = fy * rz, fz * rx - fx * rz, -fy * rx  -- gora = przod x prawo
    FX, FY, FZ = fx, fy, fz
end

local function orbit()
    local cp = cos(cam.pitch)
    cam.x = cam.tx - cam.dist * cp * sin(cam.yaw)
    cam.y = cam.ty + cam.dist * sin(cam.pitch)
    cam.z = cam.tz - cam.dist * cp * cos(cam.yaw)
    lookAt(cam.tx, cam.ty, cam.tz)
end

local function setLight(x, y, z)
    local l = sqrt(x * x + y * y + z * z)
    light.x, light.y, light.z = x / l, y / l, z / l
end

-- Obrot: R = Ry(ay) * Rx(ax) * Rz(az), zapisany w R[1..9] (wierszami).
local function rotation(R, ax, ay, az)
    local ca, sa, cb, sb, cc, sc = cos(ax), sin(ax), cos(ay), sin(ay), cos(az), sin(az)
    R[1], R[2], R[3] = cb * cc + sb * sa * sc, -cb * sc + sb * sa * cc, sb * ca
    R[4], R[5], R[6] = ca * sc, ca * cc, -sa
    R[7], R[8], R[9] = -sb * cc + cb * sa * sc, sb * sc + cb * sa * cc, cb * ca
    return R
end

local function instance(x, y, z, s)
    return { R = rotation({}, 0, 0, 0), x = x or 0, y = y or 0, z = z or 0, s = s or 1 }
end

-- =====================================================================
-- Rasteryzacja
-- =====================================================================
local stats = { tris = 0 }
local WIRE, nWire = {}, 0

-- Trojkat cieniowany Gouraudem (z: 1/z, t: odcien 0-15, f: mgla 0-1).
local function triG(x0, y0, z0, t0, f0, x1, y1, z1, t1, f1, x2, y2, z2, t2, f2, mb)
    if y1 < y0 then x0, y0, z0, t0, f0, x1, y1, z1, t1, f1 = x1, y1, z1, t1, f1, x0, y0, z0, t0, f0 end
    if y2 < y0 then x0, y0, z0, t0, f0, x2, y2, z2, t2, f2 = x2, y2, z2, t2, f2, x0, y0, z0, t0, f0 end
    if y2 < y1 then x1, y1, z1, t1, f1, x2, y2, z2, t2, f2 = x2, y2, z2, t2, f2, x1, y1, z1, t1, f1 end
    local dy02 = y2 - y0
    if dy02 <= 0 then return end
    local ys, ye = ceil(y0 - 0.5), ceil(y2 - 0.5) - 1
    if ys < 0 then ys = 0 end
    if ye > H - 1 then ye = H - 1 end
    local fb, zb, w = FB, ZB, W
    for y = ys, ye do
        local py = y + 0.5
        local a = (py - y0) / dy02
        local xa, za, ta, fa = x0 + (x2 - x0) * a, z0 + (z2 - z0) * a, t0 + (t2 - t0) * a, f0 + (f2 - f0) * a
        local xb, zz, tb, fz
        if py < y1 then
            local b = (py - y0) / (y1 - y0)
            xb, zz, tb, fz = x0 + (x1 - x0) * b, z0 + (z1 - z0) * b, t0 + (t1 - t0) * b, f0 + (f1 - f0) * b
        else
            local d = y2 - y1
            local b = d > 0 and (py - y1) / d or 1
            xb, zz, tb, fz = x1 + (x2 - x1) * b, z1 + (z2 - z1) * b, t1 + (t2 - t1) * b, f1 + (f2 - f1) * b
        end
        if xa > xb then xa, xb, za, zz, ta, tb, fa, fz = xb, xa, zz, za, tb, ta, fz, fa end
        local xs, xe = ceil(xa - 0.5), ceil(xb - 0.5) - 1
        if xs < 0 then xs = 0 end
        if xe > w - 1 then xe = w - 1 end
        if xs <= xe then
            local dx = xb - xa
            local dz, dt, df = (zz - za) / dx, (tb - ta) / dx, (fz - fa) / dx
            local o = xs + 0.5 - xa
            local z, t, f = za + dz * o, ta + dt * o, fa + df * o
            local row = y * w + 1
            local dith = DITH[y % 4 + 1]
            for x = xs, xe do
                local i = row + x
                if z > zb[i] then
                    zb[i] = z
                    local d = dith[x + 1]
                    if f > d then
                        fb[i] = FOGC
                    else
                        local s = floor(t + d)
                        if s < 0 then s = 0 elseif s > TOP then s = TOP end
                        fb[i] = mb + s
                    end
                end
                z, t, f = z + dz, t + dt, f + df
            end
        end
    end
end

-- Trojkat z tekstura (u, v - juz pomnozone przez 1/z, gdy korekcja
-- perspektywy jest wlaczona). Tekstura: TB - rampa materialu, TO - jasnosc
-- teksela. stip - polprzezroczystosc ditheringiem (lustro) albo nil.
local function triT(x0, y0, z0, t0, u0, v0, x1, y1, z1, t1, u1, v1, x2, y2, z2, t2, u2, v2, tex, stip)
    if y1 < y0 then x0, y0, z0, t0, u0, v0, x1, y1, z1, t1, u1, v1 = x1, y1, z1, t1, u1, v1, x0, y0, z0, t0, u0, v0 end
    if y2 < y0 then x0, y0, z0, t0, u0, v0, x2, y2, z2, t2, u2, v2 = x2, y2, z2, t2, u2, v2, x0, y0, z0, t0, u0, v0 end
    if y2 < y1 then x1, y1, z1, t1, u1, v1, x2, y2, z2, t2, u2, v2 = x2, y2, z2, t2, u2, v2, x1, y1, z1, t1, u1, v1 end
    local dy02 = y2 - y0
    if dy02 <= 0 then return end
    local ys, ye = ceil(y0 - 0.5), ceil(y2 - 0.5) - 1
    if ys < 0 then ys = 0 end
    if ye > H - 1 then ye = H - 1 end
    local fb, zb, w = FB, ZB, W
    local TB, TO, TS = tex.TB, tex.TO, tex.TS
    local persp = opt.persp
    for y = ys, ye do
        local py = y + 0.5
        local a = (py - y0) / dy02
        local xa, za, ta, ua, va = x0 + (x2 - x0) * a, z0 + (z2 - z0) * a, t0 + (t2 - t0) * a,
            u0 + (u2 - u0) * a, v0 + (v2 - v0) * a
        local xb, zz, tb, ub, vb
        if py < y1 then
            local b = (py - y0) / (y1 - y0)
            xb, zz, tb, ub, vb = x0 + (x1 - x0) * b, z0 + (z1 - z0) * b, t0 + (t1 - t0) * b,
                u0 + (u1 - u0) * b, v0 + (v1 - v0) * b
        else
            local d = y2 - y1
            local b = d > 0 and (py - y1) / d or 1
            xb, zz, tb, ub, vb = x1 + (x2 - x1) * b, z1 + (z2 - z1) * b, t1 + (t2 - t1) * b,
                u1 + (u2 - u1) * b, v1 + (v2 - v1) * b
        end
        if xa > xb then xa, xb, za, zz, ta, tb, ua, ub, va, vb = xb, xa, zz, za, tb, ta, ub, ua, vb, va end
        local xs, xe = ceil(xa - 0.5), ceil(xb - 0.5) - 1
        if xs < 0 then xs = 0 end
        if xe > w - 1 then xe = w - 1 end
        if xs <= xe then
            local dx = xb - xa
            local dz, dt, du, dv = (zz - za) / dx, (tb - ta) / dx, (ub - ua) / dx, (vb - va) / dx
            local o = xs + 0.5 - xa
            local z, t, u, v = za + dz * o, ta + dt * o, ua + du * o, va + dv * o
            local row = y * w + 1
            local dith = DITH[y % 4 + 1]
            for x = xs, xe do
                local i = row + x
                if z > zb[i] then
                    local d = dith[x + 1]
                    if not stip or d < stip then
                        zb[i] = z
                        local uu, vv = u, v
                        if persp then uu, vv = u / z, v / z end
                        local ti = (floor(vv) % TS) * TS + floor(uu) % TS + 1
                        local s = floor(t + d) + TO[ti]
                        if s < 0 then s = 0 elseif s > TOP then s = TOP end
                        fb[i] = TB[ti] + s
                    end
                end
                z, t, u, v = z + dz, t + dt, u + du, v + dv
            end
        end
    end
end

-- Cien: przyciemnia (o amount odcieni) piksele podlogi, kazdy najwyzej raz.
local function triS(x0, y0, z0, x1, y1, z1, x2, y2, z2, amount)
    if y1 < y0 then x0, y0, z0, x1, y1, z1 = x1, y1, z1, x0, y0, z0 end
    if y2 < y0 then x0, y0, z0, x2, y2, z2 = x2, y2, z2, x0, y0, z0 end
    if y2 < y1 then x1, y1, z1, x2, y2, z2 = x2, y2, z2, x1, y1, z1 end
    local dy02 = y2 - y0
    if dy02 <= 0 then return end
    local ys, ye = ceil(y0 - 0.5), ceil(y2 - 0.5) - 1
    if ys < 0 then ys = 0 end
    if ye > H - 1 then ye = H - 1 end
    local fb, zb, st, w, stamp = FB, ZB, ST, W, STAMP
    for y = ys, ye do
        local py = y + 0.5
        local a = (py - y0) / dy02
        local xa, za = x0 + (x2 - x0) * a, z0 + (z2 - z0) * a
        local xb, zz
        if py < y1 then
            local b = (py - y0) / (y1 - y0)
            xb, zz = x0 + (x1 - x0) * b, z0 + (z1 - z0) * b
        else
            local d = y2 - y1
            local b = d > 0 and (py - y1) / d or 1
            xb, zz = x1 + (x2 - x1) * b, z1 + (z2 - z1) * b
        end
        if xa > xb then xa, xb, za, zz = xb, xa, zz, za end
        local xs, xe = ceil(xa - 0.5), ceil(xb - 0.5) - 1
        if xs < 0 then xs = 0 end
        if xe > w - 1 then xe = w - 1 end
        if xs <= xe then
            local dz = (zz - za) / (xb - xa)
            local z = za + dz * (xs + 0.5 - xa)
            local row = y * w + 1
            for x = xs, xe do
                local i = row + x
                if st[i] ~= stamp and z >= zb[i] * 0.995 then
                    st[i] = stamp
                    local v = fb[i]
                    if v >= 16 and v < SKY then
                        local b = v - (v - 16) % NS
                        local s = v - b - amount
                        fb[i] = s < 0 and b or b + s
                    end
                end
                z = z + dz
            end
        end
    end
end

local function line(x0, y0, x1, y1, c)
    if abs(x0) > 30000 or abs(y0) > 30000 or abs(x1) > 30000 or abs(y1) > 30000 then return end
    x0, y0, x1, y1 = floor(x0), floor(y0), floor(x1), floor(y1)
    local dx, dy = abs(x1 - x0), -abs(y1 - y0)
    local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
    local err = dx + dy
    for _ = 1, 6000 do
        if x0 >= 0 and x0 < W and y0 >= 0 and y0 < H then FB[y0 * W + x0 + 1] = c end
        if x0 == x1 and y0 == y1 then return end
        local e2 = 2 * err
        if e2 >= dy then err, x0 = err + dy, x0 + sx end
        if e2 <= dx then err, y0 = err + dx, y0 + sy end
    end
end

local function wire(ax, ay, bx, by, cx, cy)
    local n = nWire
    WIRE[n + 1], WIRE[n + 2], WIRE[n + 3], WIRE[n + 4], WIRE[n + 5], WIRE[n + 6] = ax, ay, bx, by, cx, cy
    nWire = n + 6
end

-- =====================================================================
-- Siatki
-- =====================================================================
local function newMesh()
    return { x = {}, y = {}, z = {}, nx = {}, ny = {}, nz = {}, f = {}, fm = {}, nv = 0, nf = 0,
        spec = 0.55, shin = 24 }
end

local function addV(m, x, y, z, nx, ny, nz, u, v)
    local n = m.nv + 1
    m.nv = n
    m.x[n], m.y[n], m.z[n] = x, y, z
    local l = sqrt(nx * nx + ny * ny + nz * nz)
    if l == 0 then l = 1 end
    m.nx[n], m.ny[n], m.nz[n] = nx / l, ny / l, nz / l
    if u then
        m.u, m.v = m.u or {}, m.v or {}
        m.u[n], m.v[n] = u, v
    end
    return n
end

-- Trojkat zawsze przeciwnie do wskazowek zegara patrzac z zewnatrz
-- (zgodnie z normalnymi wierzcholkow) - wtedy dziala odrzucanie tylnych scian.
local function addF(m, a, b, c, mat)
    local X, Y, Z = m.x, m.y, m.z
    local ux, uy, uz = X[b] - X[a], Y[b] - Y[a], Z[b] - Z[a]
    local vx, vy, vz = X[c] - X[a], Y[c] - Y[a], Z[c] - Z[a]
    local gx, gy, gz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
    local sx = m.nx[a] + m.nx[b] + m.nx[c]
    local sy = m.ny[a] + m.ny[b] + m.ny[c]
    local sz = m.nz[a] + m.nz[b] + m.nz[c]
    if gx * sx + gy * sy + gz * sz < 0 then b, c = c, b end
    local k = m.nf + 1
    m.nf = k
    m.f[k * 3 - 2], m.f[k * 3 - 1], m.f[k * 3] = a, b, c
    m.fm[k] = mat
end

local function sphere(m, r, seg, rings, mat, cx, cy, cz)
    cx, cy, cz = cx or 0, cy or 0, cz or 0
    local base = m.nv
    for j = 0, rings do
        local th = pi * j / rings
        for i = 0, seg do
            local ph = 2 * pi * i / seg
            local nx, ny, nz = sin(th) * cos(ph), cos(th), sin(th) * sin(ph)
            addV(m, cx + r * nx, cy + r * ny, cz + r * nz, nx, ny, nz, i / seg * 64, j / rings * 32)
        end
    end
    for j = 0, rings - 1 do
        for i = 0, seg - 1 do
            local a = base + j * (seg + 1) + i + 1
            local b = a + seg + 1
            if j > 0 then addF(m, a, a + 1, b + 1, mat) end
            if j < rings - 1 then addF(m, a, b + 1, b, mat) end
        end
    end
    return m
end

local function torus(m, R, r, seg, sides, matFn)
    local base = m.nv
    for i = 0, seg - 1 do
        local a = 2 * pi * i / seg
        local ca, sa = cos(a), sin(a)
        for j = 0, sides - 1 do
            local b = 2 * pi * j / sides
            local cb, sb = cos(b), sin(b)
            addV(m, (R + r * cb) * ca, r * sb, (R + r * cb) * sa, cb * ca, sb, cb * sa)
        end
    end
    for i = 0, seg - 1 do
        local i2 = (i + 1) % seg
        for j = 0, sides - 1 do
            local j2 = (j + 1) % sides
            local a, b = base + i * sides + j + 1, base + i2 * sides + j + 1
            local c, d = base + i2 * sides + j2 + 1, base + i * sides + j2 + 1
            local mat = matFn(i, j)
            addF(m, a, b, c, mat)
            addF(m, a, c, d, mat)
        end
    end
    return m
end

-- Wezel torusa (P, Q): rura wokol krzywej, rama Freneta liczona numerycznie.
local function torusKnot(P, Q, R, r, tube, seg, sides, matFn)
    local m = newMesh()
    local function C(t)
        local cq = cos(Q * t)
        return (R + r * cq) * cos(P * t), r * sin(Q * t), (R + r * cq) * sin(P * t)
    end
    local e = 0.002
    for i = 0, seg - 1 do
        local t = 2 * pi * i / seg
        local x, y, z = C(t)
        local x1, y1, z1 = C(t + e)
        local x0, y0, z0 = C(t - e)
        local tx, ty, tz = x1 - x0, y1 - y0, z1 - z0
        local ax, ay, az = x1 + x0 - 2 * x, y1 + y0 - 2 * y, z1 + z0 - 2 * z
        local bx, by, bz = ty * az - tz * ay, tz * ax - tx * az, tx * ay - ty * ax
        local l = sqrt(bx * bx + by * by + bz * bz)
        bx, by, bz = bx / l, by / l, bz / l
        local nx, ny, nz = by * tz - bz * ty, bz * tx - bx * tz, bx * ty - by * tx
        l = sqrt(nx * nx + ny * ny + nz * nz)
        nx, ny, nz = nx / l, ny / l, nz / l
        for j = 0, sides - 1 do
            local a = 2 * pi * j / sides
            local ca, sa = cos(a), sin(a)
            local ox, oy, oz = nx * ca + bx * sa, ny * ca + by * sa, nz * ca + bz * sa
            addV(m, x + ox * tube, y + oy * tube, z + oz * tube, ox, oy, oz)
        end
    end
    for i = 0, seg - 1 do
        local i2 = (i + 1) % seg
        for j = 0, sides - 1 do
            local j2 = (j + 1) % sides
            local a, b = i * sides + j + 1, i2 * sides + j + 1
            local c, d = i2 * sides + j2 + 1, i * sides + j2 + 1
            local mat = matFn(i, j)
            addF(m, a, b, c, mat)
            addF(m, a, c, d, mat)
        end
    end
    return m
end

local BOXF = {
    { 0, 0, -1, 1, 0, 0, 0, 1, 0 }, { 0, 0, 1, -1, 0, 0, 0, 1, 0 },
    { 1, 0, 0, 0, 0, 1, 0, 1, 0 }, { -1, 0, 0, 0, 0, -1, 0, 1, 0 },
    { 0, 1, 0, 1, 0, 0, 0, 0, 1 }, { 0, -1, 0, 1, 0, 0, 0, 0, -1 },
}

local function box(m, hs, div, mat, uvs)
    for _, f in ipairs(BOXF) do
        local base = m.nv
        for b = 0, div do
            for a = 0, div do
                local su, sv = a / div * 2 - 1, b / div * 2 - 1
                addV(m, (f[1] + f[4] * su + f[7] * sv) * hs, (f[2] + f[5] * su + f[8] * sv) * hs,
                    (f[3] + f[6] * su + f[9] * sv) * hs, f[1], f[2], f[3], a / div * uvs, (1 - b / div) * uvs)
            end
        end
        for b = 0, div - 1 do
            for a = 0, div - 1 do
                local v00 = base + b * (div + 1) + a + 1
                addF(m, v00, v00 + 1, v00 + div + 2, mat)
                addF(m, v00, v00 + div + 2, v00 + div + 1, mat)
            end
        end
    end
    return m
end

local function plane(m, size, div, y, mat, uvs)
    local base = m.nv
    for b = 0, div do
        for a = 0, div do
            addV(m, (a / div * 2 - 1) * size, y, (b / div * 2 - 1) * size, 0, 1, 0, a / div * uvs, (1 - b / div) * uvs)
        end
    end
    for b = 0, div - 1 do
        for a = 0, div - 1 do
            local v00 = base + b * (div + 1) + a + 1
            addF(m, v00, v00 + 1, v00 + div + 2, mat)
            addF(m, v00, v00 + div + 2, v00 + div + 1, mat)
        end
    end
    return m
end

-- Tekstura TSxTS: fn(x, y) -> rampa materialu, przesuniecie jasnosci.
local function texture(TS, fn)
    local TB, TO = {}, {}
    for y = 0, TS - 1 do
        for x = 0, TS - 1 do
            local b, o = fn(x, y)
            TB[y * TS + x + 1], TO[y * TS + x + 1] = b, o or 0
        end
    end
    return { TB = TB, TO = TO, TS = TS }
end

-- =====================================================================
-- Przeksztalcenia i rysowanie siatek
-- =====================================================================
local VX, VY, VZ, VT, VF, SX, SY, IZ, VU, VV, PU, PV = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}

-- Model -> swiat -> oswietlenie -> kamera -> ekran. inst.mirror = y lustra
-- (odbicie liczone po oswietleniu - odbity obiekt jest oswietlony jak oryginal).
local function transform(m, inst)
    local R = inst.R
    local r1, r2, r3, r4, r5, r6, r7, r8, r9 = R[1], R[2], R[3], R[4], R[5], R[6], R[7], R[8], R[9]
    local s, px, py, pz = inst.s, inst.x, inst.y, inst.z
    local mir = inst.mirror
    local MX, MY, MZ, MNX, MNY, MNZ, MU, MV = m.x, m.y, m.z, m.nx, m.ny, m.nz, m.u, m.v
    local cx0, cy0, cz0 = cam.x, cam.y, cam.z
    local LX, LY, LZ, PL = light.x, light.y, light.z, light.point
    local fogOn, f0, fr = fog.on, fog.start, 1 / (fog.stop - fog.start)
    local shin, specK = m.shin, m.spec
    local ofs = inst.ofs or 0
    local emissive = m.emissive
    local persp = opt.persp
    local rx, ry, rz, ux, uy, uz, fx, fy, fz = RX, RY, RZ, UX, UY, UZ, FX, FY, FZ
    local cxs, cys, foc = CX, CY, FOC
    for i = 1, m.nv do
        local x, y, z = MX[i], MY[i], MZ[i]
        local wx = (r1 * x + r2 * y + r3 * z) * s + px
        local wy = (r4 * x + r5 * y + r6 * z) * s + py
        local wz = (r7 * x + r8 * y + r9 * z) * s + pz
        local t
        if emissive then
            t = TOP
        else
            local nx, ny, nz = MNX[i], MNY[i], MNZ[i]
            local wnx = r1 * nx + r2 * ny + r3 * nz
            local wny = r4 * nx + r5 * ny + r6 * nz
            local wnz = r7 * nx + r8 * ny + r9 * nz
            local lx, ly, lz = LX, LY, LZ
            if PL then
                lx, ly, lz = PL.x - wx, PL.y - wy, PL.z - wz
                local l = sqrt(lx * lx + ly * ly + lz * lz)
                lx, ly, lz = lx / l, ly / l, lz / l
            end
            local diff = wnx * lx + wny * ly + wnz * lz
            t = 0
            if diff > 0 then
                local vx, vy, vz = cx0 - wx, cy0 - wy, cz0 - wz
                local vl = sqrt(vx * vx + vy * vy + vz * vz)
                local hx, hy, hz = lx + vx / vl, ly + vy / vl, lz + vz / vl
                local hl = sqrt(hx * hx + hy * hy + hz * hz)
                local sp = (wnx * hx + wny * hy + wnz * hz) / hl
                t = diff * 0.8
                if sp > 0 then t = t + specK * sp ^ shin end
                if t > 1 then t = 1 end
            end
            t = t * TOP + ofs
        end
        if mir then wy = 2 * mir - wy end
        VT[i] = t
        local dx, dy, dz = wx - cx0, wy - cy0, wz - cz0
        local cz = dx * fx + dy * fy + dz * fz
        local cx = dx * rx + dy * ry + dz * rz
        local cy = dx * ux + dy * uy + dz * uz
        VX[i], VY[i], VZ[i] = cx, cy, cz
        if fogOn then
            local f = (cz - f0) * fr
            VF[i] = f < 0 and 0 or (f > 1 and 1 or f)
        else
            VF[i] = 0
        end
        local u, v = MU and MU[i] or 0, MV and MV[i] or 0
        VU[i], VV[i] = u, v
        if cz > NEAR then
            local iz = 1 / cz
            SX[i], SY[i], IZ[i] = cxs + foc * cx * iz, cys - foc * cy * iz, iz
            if persp then PU[i], PV[i] = u * iz, v * iz else PU[i], PV[i] = u, v end
        end
    end
end

-- Obcinanie trojkata plaszczyzna z = NEAR (wynik: 3 albo 4 wierzcholki).
local CL = {}
for i = 1, 4 do CL[i] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } end
local CI = { 0, 0, 0 }

local function emitClip(p, q, r, mb, tex, stip)
    if tex then
        local pu, pv, qu, qv, ru, rv = p[6], p[7], q[6], q[7], r[6], r[7]
        if opt.persp then
            pu, pv, qu, qv, ru, rv = pu * p[10], pv * p[10], qu * q[10], qv * q[10], ru * r[10], rv * r[10]
        end
        triT(p[8], p[9], p[10], p[4], pu, pv, q[8], q[9], q[10], q[4], qu, qv, r[8], r[9], r[10], r[4], ru, rv, tex, stip)
    else
        triG(p[8], p[9], p[10], p[4], p[5], q[8], q[9], q[10], q[4], q[5], r[8], r[9], r[10], r[4], r[5], mb)
    end
    if opt.wire then wire(p[8], p[9], q[8], q[9], r[8], r[9]) end
end

local function clipTri(a, b, c, mb, cull, sign, tex, stip)
    CI[1], CI[2], CI[3] = a, b, c
    local n = 0
    for e = 1, 3 do
        local i, j = CI[e], CI[e % 3 + 1]
        local zi, zj = VZ[i], VZ[j]
        if zi > NEAR then
            n = n + 1
            local p = CL[n]
            p[1], p[2], p[3], p[4], p[5], p[6], p[7] = VX[i], VY[i], zi, VT[i], VF[i], VU[i], VV[i]
        end
        if (zi > NEAR) ~= (zj > NEAR) then
            local s = (NEAR - zi) / (zj - zi)
            n = n + 1
            local p = CL[n]
            p[1], p[2], p[3] = VX[i] + (VX[j] - VX[i]) * s, VY[i] + (VY[j] - VY[i]) * s, NEAR
            p[4], p[5] = VT[i] + (VT[j] - VT[i]) * s, VF[i] + (VF[j] - VF[i]) * s
            p[6], p[7] = VU[i] + (VU[j] - VU[i]) * s, VV[i] + (VV[j] - VV[i]) * s
        end
    end
    if n < 3 then return end
    for k = 1, n do
        local p = CL[k]
        local iz = 1 / p[3]
        p[8], p[9], p[10] = CX + FOC * p[1] * iz, CY - FOC * p[2] * iz, iz
    end
    local p1, p2, p3 = CL[1], CL[2], CL[3]
    if cull then
        local cr = (p2[8] - p1[8]) * (p3[9] - p1[9]) - (p2[9] - p1[9]) * (p3[8] - p1[8])
        if cr * sign <= 0 then return end
    end
    for k = 2, n - 1 do
        emitClip(p1, CL[k], CL[k + 1], mb, tex, stip)
        stats.tris = stats.tris + 1
    end
end

local function drawFaces(m, inst)
    local F, FM = m.f, m.fm
    local cull = not m.double
    local sign = inst.mirror and -1 or 1
    local tex, stip = m.tex, inst.stip
    local wireOn = opt.wire
    local drawn = 0
    for k = 1, m.nf do
        local a, b, c = F[k * 3 - 2], F[k * 3 - 1], F[k * 3]
        local za, zb, zc = VZ[a], VZ[b], VZ[c]
        if za > NEAR and zb > NEAR and zc > NEAR then
            local ax, ay, bx, by, cx, cy = SX[a], SY[a], SX[b], SY[b], SX[c], SY[c]
            local cr = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
            if (not cull or cr * sign > 0) and not (ax < 0 and bx < 0 and cx < 0) and not (ay < 0 and by < 0 and cy < 0)
                and not (ax > W and bx > W and cx > W) and not (ay > H and by > H and cy > H) then
                if tex then
                    triT(ax, ay, IZ[a], VT[a], PU[a], PV[a], bx, by, IZ[b], VT[b], PU[b], PV[b],
                        cx, cy, IZ[c], VT[c], PU[c], PV[c], tex, stip)
                else
                    triG(ax, ay, IZ[a], VT[a], VF[a], bx, by, IZ[b], VT[b], VF[b], cx, cy, IZ[c], VT[c], VF[c], FM[k])
                end
                drawn = drawn + 1
                if wireOn then wire(ax, ay, bx, by, cx, cy) end
            end
        elseif za > NEAR or zb > NEAR or zc > NEAR then
            clipTri(a, b, c, FM[k], cull, sign, tex, stip)
        end
    end
    stats.tris = stats.tris + drawn
end

local function drawMesh(m, inst)
    transform(m, inst)
    drawFaces(m, inst)
end

-- Cien siatki rzutowany wzdluz swiatla na plaszczyzne y = gy.
local function drawShadow(m, inst, gy, amount)
    local R = inst.R
    local r1, r2, r3, r4, r5, r6, r7, r8, r9 = R[1], R[2], R[3], R[4], R[5], R[6], R[7], R[8], R[9]
    local s, px, py, pz = inst.s, inst.x, inst.y, inst.z
    local LX, LY, LZ = light.x, light.y, light.z
    for i = 1, m.nv do
        local x, y, z = m.x[i], m.y[i], m.z[i]
        local wx = (r1 * x + r2 * y + r3 * z) * s + px
        local wy = (r4 * x + r5 * y + r6 * z) * s + py
        local wz = (r7 * x + r8 * y + r9 * z) * s + pz
        local k = (wy - gy) / LY
        wx, wy, wz = wx - LX * k, gy + 0.003, wz - LZ * k
        local dx, dy, dz = wx - cam.x, wy - cam.y, wz - cam.z
        local cz = dx * FX + dy * FY + dz * FZ
        VZ[i] = cz
        if cz > NEAR then
            local iz = 1 / cz
            SX[i] = CX + FOC * (dx * RX + dy * RY + dz * RZ) * iz
            SY[i] = CY - FOC * (dx * UX + dy * UY + dz * UZ) * iz
            IZ[i] = iz
        end
    end
    local F = m.f
    for k = 1, m.nf do
        local a, b, c = F[k * 3 - 2], F[k * 3 - 1], F[k * 3]
        if VZ[a] > NEAR and VZ[b] > NEAR and VZ[c] > NEAR then
            triS(SX[a], SY[a], IZ[a], SX[b], SY[b], IZ[b], SX[c], SY[c], IZ[c], amount)
        end
    end
end

-- Tlo: gradient nieba zalezny od nachylenia kamery (horyzont = kolor mgly).
local function background(scale)
    scale = scale or 2.2
    local fb, zb, w = FB, ZB, W
    for y = 0, H - 1 do
        local k = (CY - y - 0.5) / FOC
        local dy = FY + UY * k
        local l = sqrt((FX + UX * k) ^ 2 + dy * dy + (FZ + UZ * k) ^ 2)
        local e = dy / l * scale
        if e < 0 then e = 0 elseif e > 1 then e = 1 end
        local v = (1 - e) * TOP
        local row = y * w + 1
        local dith = DITH[y % 4 + 1]
        for x = 0, w - 1 do
            local s = floor(v + dith[x + 1])
            if s > TOP then s = TOP end
            fb[row + x] = SKY + s
            zb[row + x] = 0
        end
    end
end

-- Kolo na tle (slonce, poswiata) - tylko tam, gdzie jeszcze nic nie ma.
-- mode: nil - pelne kolo w odcieniu bright, "fade" - odcien maleje ku
-- krawedzi, "stipple" - rzednace kropki koloru bright (poswiata na niebie).
local function disc(cx, cy, r, mb, bright, mode)
    for y = max(0, floor(cy - r)), min(H - 1, ceil(cy + r)) do
        local dith = DITH[y % 4 + 1]
        for x = max(0, floor(cx - r)), min(W - 1, ceil(cx + r)) do
            local d = sqrt((x + 0.5 - cx) ^ 2 + (y + 0.5 - cy) ^ 2) / r
            if d <= 1 then
                local i = y * W + x + 1
                if ZB[i] == 0 then
                    if mode == "stipple" then
                        local q = 1 - d
                        if q * q * 0.85 > dith[x + 1] then FB[i] = mb + bright end
                    else
                        local s = floor(bright - (mode == "fade" and d * d * bright or 0) + dith[x + 1])
                        if s >= 0 then FB[i] = mb + min(TOP, s) end
                    end
                end
            end
        end
    end
end

-- Kierunek swiata -> punkt na ekranie (albo nil, gdy za kamera).
local function projectDir(dx, dy, dz)
    local cz = dx * FX + dy * FY + dz * FZ
    if cz <= 0.05 then return nil end
    return CX + FOC * (dx * RX + dy * RY + dz * RZ) / cz, CY - FOC * (dx * UX + dy * UY + dz * UZ) / cz
end

-- =====================================================================
-- Tekst (czcionka systemu) i elementy nakladki
-- =====================================================================
local GL = {}
do
    local ok, data = pcall(dofile, "/iskra/lib/font.lua")
    if ok and type(data) == "string" then
        local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        local lut = {}
        for i = 1, #A do lut[A:byte(i)] = i - 1 end
        for c = 0, 255 do
            local pts = {}
            for r = 0, 8 do
                local v = lut[data:byte(c * 9 + r + 1) or 65] or 0
                for col = 0, 5 do
                    if floor(v / 2 ^ (5 - col)) % 2 == 1 then
                        pts[#pts + 1] = col
                        pts[#pts + 1] = r
                    end
                end
            end
            GL[c] = pts
        end
    end
end

local function plot(x, y, c)
    if x >= 0 and x < W and y >= 0 and y < H then FB[y * W + x + 1] = c end
end

-- piksel nakladki (rozdzielczosc okna; wiersz musi byc w need)
local function hplot(x, y, c)
    if x >= 0 and x < HW and y >= 0 and y < HH then HB[y * HW + x + 1] = c end
end

local function text(x, y, s, col, shadow)
    need(y, y + 10)
    for k = 1, #s do
        local pts = GL[s:byte(k)]
        if pts then
            local ox = x + (k - 1) * 6
            if shadow then
                for p = 1, #pts, 2 do hplot(ox + pts[p] + 1, y + pts[p + 1] + 1, shadow) end
            end
            for p = 1, #pts, 2 do hplot(ox + pts[p], y + pts[p + 1], col) end
        end
    end
end

-- Czcionka systemu (proporcjonalna, z polskimi literami) z lib/pui.lua;
-- rysuje wprost do bufora nakladki (ten sam uklad co powierzchnia pui).
-- Bez niej - czcionka CC (text).
local PF, SURF
do
    local root = (iskra and iskra.root) or "/iskra"
    local ok, lib = pcall(dofile, fs.combine(root, "lib/pui.lua"))
    local ok2, data = pcall(dofile, fs.combine(root, "lib/font.lua"))
    if ok and type(lib) == "table" and ok2 and type(data) == "string" then
        PF = lib.font(data)
        SURF = setmetatable({}, getmetatable(lib.surface(1, 1)))
    end
end

local function ptext(x, y, s, col, bold, shadow)
    if not PF then
        text(x, y, s, col, shadow)
        return x + #s * 6
    end
    need(y, y + 10)
    SURF.px, SURF.w, SURF.h = HB, HW, HH
    SURF.cx1, SURF.cy1, SURF.cx2, SURF.cy2 = 0, 0, HW - 1, HH - 1
    if shadow then SURF:text(PF, x + 1, y + 1, s, shadow, bold) end
    return SURF:text(PF, x, y, s, col, bold)
end
local function pwidth(s, bold) return PF and PF:width(s, bold) or #s * 6 end
local function pfit(s, w)
    if PF then return PF:fit(s, w) end
    local n = math.floor(w / 6)
    return #s > n and (s:sub(1, math.max(0, n - 1)) .. "~") or s
end

-- prostokat z zaokraglonymi rogami (1 piksel)
local function pill(x0, y0, x1, y1, col)
    need(y0, y1)
    for y = max(0, y0), min(HH - 1, y1) do
        local edge = (y == y0 or y == y1)
        for x = max(0, x0 + (edge and 1 or 0)), min(HW - 1, x1 - (edge and 1 or 0)) do HB[y * HW + x + 1] = col end
    end
end

-- "Szyba": przyciemnia prostokat o k odcieni (piksele z ramp), reszta -> czern.
local function glass(x0, y0, x1, y1, k)
    need(y0, y1)
    for y = max(0, y0), min(HH - 1, y1) do
        local row = y * HW + 1
        for x = max(0, x0), min(HW - 1, x1) do
            local i = row + x
            local v = HB[i]
            if v >= 16 then
                local b = v - (v - 16) % NS
                local s = v - b - k
                HB[i] = s < 0 and b or b + s
            else
                HB[i] = 15
            end
        end
    end
end

-- =====================================================================
-- Sceny
-- =====================================================================
local T = 0          -- czas animacji (s)
local scenes = {}
local current

-- 1. Wezel torusa: cieniowanie Gourauda, odblaski, ruchome swiatlo punktowe.
scenes[1] = {
    name = "Węzeł", title = "Węzeł torusa (2,3)",
    info = "Gouraud + odblaski Blinna-Phonga, światło punktowe",
    init = function(S)
        skyRamp(0.02, 0.01, 0.06, 0.22, 0.10, 0.30)
        local gold = material(1.0, 0.68, 0.20, 0.95, 0.06)
        local teal = material(0.12, 0.66, 0.78, 0.95, 0.06)
        local white = material(1, 0.95, 0.85, 0, 1)
        S.knot = torusKnot(2, 3, 1.55, 0.62, 0.40, 132, 10, function(i)
            return floor(i / 11) % 2 == 0 and gold or teal
        end)
        S.knot.shin, S.knot.spec = 14, 0.75
        S.orb = sphere(newMesh(), 0.16, 10, 6, white)
        S.orb.emissive = true
        S.ki, S.oi = instance(), instance()
        cam.dist, cam.pitch, cam.yaw = 7, 0.42, 0
        cam.tx, cam.ty, cam.tz = 0, 0, 0
        fog.on = false
        light.point = { x = 0, y = 0, z = 0 }
    end,
    update = function(S)
        rotation(S.ki.R, T * 0.31, T * 0.47, T * 0.13)
        local a = T * 0.9
        light.point.x, light.point.y, light.point.z = cos(a) * 3.3, 1.4 + sin(T * 0.7) * 1.2, sin(a) * 3.3
        S.oi.x, S.oi.y, S.oi.z = light.point.x, light.point.y, light.point.z
        orbit()
    end,
    draw = function(S)
        background(1.6)
        drawMesh(S.knot, S.ki)
        drawMesh(S.orb, S.oi)
    end,
}

-- 2. Tekstury: przenikajace sie szesciany (bufor glebokosci) i podloga.
scenes[2] = {
    name = "Tekstury", title = "Tekstury i bufor głębokości",
    info = "korekcja perspektywy (P), przenikanie brył",
    init = function(S)
        skyRamp(0.08, 0.10, 0.22, 0.52, 0.60, 0.78)
        local wood = material(0.66, 0.44, 0.20, 0.15)
        local wood2 = material(0.42, 0.26, 0.11, 0.1)
        local brick = material(0.72, 0.30, 0.20, 0.1)
        local mortar = material(0.80, 0.77, 0.70, 0.05)
        local light_ = material(0.86, 0.86, 0.90, 0.5)
        local dark = material(0.16, 0.18, 0.26, 0.5)
        local red = material(0.95, 0.28, 0.16, 0.8)
        local TS = 32
        S.crate = box(newMesh(), 1.0, 3, wood, TS)
        S.crate.tex = texture(TS, function(x, y)
            local edge = x < 3 or y < 3 or x > 28 or y > 28
            local diag = abs(x - y) < 2.5 or abs(x - (31 - y)) < 2.5
            if edge then return wood2, ((x + y) % 7 == 0) and -1 or 1 end
            if diag then return wood2, 2 end
            local grain = floor(sin(y * 1.7 + sin(x * 0.4) * 1.5) * 1.5)
            return wood, grain - (y % 8 == 0 and 3 or 0)
        end)
        S.bricks = box(newMesh(), 0.8, 3, brick, TS)
        S.bricks.tex = texture(TS, function(x, y)
            local row = floor(y / 8)
            local xo = (x + (row % 2) * 8) % 16
            if y % 8 == 7 or xo == 15 then return mortar, -2 end
            local id = (floor((x + (row % 2) * 8) / 16) * 7 + row * 13) % 5
            return brick, id - 2 + ((x * 3 + y * 5) % 4 == 0 and -1 or 0)
        end)
        S.bricks.spec = 0.25
        local FT = 64
        S.floor = plane(newMesh(), 9, 6, -1.9, light_, FT * 2)
        S.floor.tex = texture(FT, function(x, y)
            local c = (floor(x / 32) + floor(y / 32)) % 2 == 0
            return c and light_ or dark, 0
        end)
        -- znak "3D" (czcionka systemu, 2x) w jasnych polach podlogi
        do
            local TB = S.floor.tex.TB
            for k, ch in ipairs({ ("3"):byte(), ("D"):byte() }) do
                local g = GL[ch] or {}
                for p = 1, #g, 2 do
                    for dy = 0, 1 do
                        for dx = 0, 1 do
                            local x, y = 5 + (k - 1) * 12 + g[p] * 2 + dx, 7 + g[p + 1] * 2 + dy
                            TB[y * FT + x + 1] = red
                            TB[(y + 32) * FT + x + 32 + 1] = red
                        end
                    end
                end
            end
        end
        S.floor.spec = 0.4
        S.ci, S.bi, S.fi = instance(-0.45, 0.1, 0), instance(0.55, 0.25, 0.2), instance()
        cam.dist, cam.pitch, cam.yaw = 6.2, 0.38, 0.5
        cam.tx, cam.ty, cam.tz = 0, -0.2, 0
        fog.on = false
        light.point = nil
        setLight(-0.5, 0.8, -0.35)
    end,
    update = function(S)
        rotation(S.ci.R, T * 0.37, T * 0.53, 0)
        rotation(S.bi.R, T * 0.61, -T * 0.29, T * 0.43)
        S.ci.y = 0.1 + sin(T * 0.8) * 0.15
        orbit()
    end,
    draw = function(S)
        background(1.4)
        drawMesh(S.floor, S.fi)
        drawMesh(S.crate, S.ci)
        drawMesh(S.bricks, S.bi)
    end,
}

-- 3. Teren: mapa wysokosci, woda z falami, mgla, przelot kamery.
local HMN = 64
local HM, HNX, HNY, HNZ = {}, {}, {}, {}

local function buildHeightmap(seed)
    math.randomseed(seed)
    for i = 0, HMN * HMN - 1 do HM[i] = 0 end
    local amp, total = 1, 0
    for oct = 0, 4 do
        local p = 4 * 2 ^ oct
        local L = {}
        for i = 0, p * p - 1 do L[i] = random() end
        local cell = HMN / p
        for z = 0, HMN - 1 do
            local fz = z / cell
            local iz = floor(fz)
            local tz = fz - iz
            tz = tz * tz * (3 - 2 * tz)
            local z0, z1 = iz % p, (iz + 1) % p
            for x = 0, HMN - 1 do
                local fx = x / cell
                local ix = floor(fx)
                local tx = fx - ix
                tx = tx * tx * (3 - 2 * tx)
                local x0, x1 = ix % p, (ix + 1) % p
                local a = L[z0 * p + x0] + (L[z0 * p + x1] - L[z0 * p + x0]) * tx
                local b = L[z1 * p + x0] + (L[z1 * p + x1] - L[z1 * p + x0]) * tx
                local k = z * HMN + x
                HM[k] = HM[k] + (a + (b - a) * tz) * amp
            end
        end
        total = total + amp
        amp = amp * 0.5
    end
    for i = 0, HMN * HMN - 1 do
        local h = (HM[i] / total - 0.45) * 2.2
        HM[i] = h > 0 and h ^ 1.4 * 9.5 or h * 5
    end
    for z = 0, HMN - 1 do
        for x = 0, HMN - 1 do
            local hl = HM[z * HMN + (x - 1) % HMN]
            local hr = HM[z * HMN + (x + 1) % HMN]
            local hd = HM[((z - 1) % HMN) * HMN + x]
            local hu = HM[((z + 1) % HMN) * HMN + x]
            local nx, ny, nz = hl - hr, 2, hd - hu
            local l = sqrt(nx * nx + ny * ny + nz * nz)
            local k = z * HMN + x
            HNX[k], HNY[k], HNZ[k] = nx / l, ny / l, nz / l
        end
    end
end

local function heightAt(x, z)
    local ix, iz = floor(x), floor(z)
    local tx, tz = x - ix, z - iz
    local function h(a, b) return HM[(b % HMN) * HMN + a % HMN] end
    local a = h(ix, iz) + (h(ix + 1, iz) - h(ix, iz)) * tx
    local b = h(ix, iz + 1) + (h(ix + 1, iz + 1) - h(ix, iz + 1)) * tx
    return a + (b - a) * tz
end

scenes[3] = {
    name = "Teren", title = "Teren z mapy wysokości",
    info = "mgła, woda z falami, obcinanie płaszczyzną bliską",
    init = function(S)
        -- dzien: slonce z boku (wyrazna rzezba terenu), lekka mgla w oddali
        skyRamp(0.20, 0.38, 0.80, 0.80, 0.87, 0.96)
        S.water = material(0.10, 0.32, 0.66, 1.0, 0.2)
        S.sand = material(0.90, 0.80, 0.54, 0.05, 0.18)
        S.grass = material(0.36, 0.64, 0.20, 0.05, 0.16)
        S.forest = material(0.15, 0.42, 0.14, 0.05, 0.16)
        S.rock = material(0.54, 0.48, 0.43, 0.15, 0.16)
        S.snow = material(0.97, 0.98, 1.0, 0.35, 0.3)
        S.sun = material(1.0, 0.94, 0.72, 0, 1)
        buildHeightmap(11)
        local G = 36
        S.G = G
        local m = newMesh()
        for j = 0, G - 1 do
            for i = 0, G - 1 do addV(m, i, 0, j, 0, 1, 0) end
        end
        for j = 0, G - 2 do
            for i = 0, G - 2 do
                local v00 = j * G + i + 1
                addF(m, v00, v00 + G, v00 + G + 1, S.grass)
                addF(m, v00, v00 + G + 1, v00 + 1, S.grass)
            end
        end
        m.spec, m.shin = 0.7, 30
        S.mesh, S.raw = m, {}
        S.inst = instance()
        S.speed = 3.2
        -- start: 12 jednostek przed najglebszym miejscem jeziora, przodem do niego
        local best, bx, bz = math.huge, 0, 0
        for k = 0, HMN * HMN - 1 do
            if HM[k] < best then best, bx, bz = HM[k], k % HMN, floor(k / HMN) end
        end
        cam.yaw, cam.pitch = 0.6, -0.24
        cam.x, cam.z = bx - sin(cam.yaw) * 12, bz - cos(cam.yaw) * 12
        cam.y = max(0, heightAt(cam.x, cam.z)) + 5
        fog.on, fog.start, fog.stop = true, 13, G * 0.64
        light.point = nil
        setLight(0.78, 0.52, 0.34)
    end,
    update = function(S, dt)
        local fx, fz = sin(cam.yaw), cos(cam.yaw)
        if not opt.paused then
            cam.x, cam.z = cam.x + fx * S.speed * dt, cam.z + fz * S.speed * dt
        end
        -- kamera ponad terenem (najwyzszy punkt w okolicy), plynnie
        local g = 0
        for k = 0, 3 do
            g = max(g, heightAt(cam.x + fx * k * 1.5, cam.z + fz * k * 1.5))
        end
        local target = g + 5.2
        cam.y = cam.y + (target - cam.y) * min(1, dt * 1.6)
        local cp = cos(cam.pitch)
        lookAt(cam.x + fx * cp, cam.y + sin(cam.pitch), cam.z + fz * cp)
        -- siatka wokol miejsca przed kamera
        local G, m, raw = S.G, S.mesh, S.raw
        local ox = floor(cam.x + fx * G * 0.42) - floor(G / 2)
        local oz = floor(cam.z + fz * G * 0.42) - floor(G / 2)
        local X, Y, Z, NX, NY, NZ = m.x, m.y, m.z, m.nx, m.ny, m.nz
        for j = 0, G - 1 do
            local gz = oz + j
            for i = 0, G - 1 do
                local gx = ox + i
                local k = j * G + i + 1
                local hk = (gz % HMN) * HMN + gx % HMN
                local h = HM[hk]
                X[k], Z[k], raw[k] = gx, gz, h
                if h < 0 then
                    Y[k] = 0
                    local wx = 0.16 * sin(gx * 1.9 + T * 2.3) + 0.08 * sin(gz * 2.7 - T * 1.7)
                    local wz = 0.16 * cos(gz * 1.4 + T * 1.9)
                    local l = sqrt(wx * wx + 1 + wz * wz)
                    NX[k], NY[k], NZ[k] = wx / l, 1 / l, wz / l
                else
                    Y[k] = h
                    NX[k], NY[k], NZ[k] = HNX[hk], HNY[hk], HNZ[hk]
                end
            end
        end
        local F, FM = m.f, m.fm
        for f = 1, m.nf do
            local a, b, c = F[f * 3 - 2], F[f * 3 - 1], F[f * 3]
            local h = (raw[a] + raw[b] + raw[c]) / 3
            local ny = (NY[a] + NY[b] + NY[c]) / 3
            local mat
            if raw[a] < 0 and raw[b] < 0 and raw[c] < 0 then
                mat = S.water
            elseif h < 0.45 then
                mat = S.sand
            elseif h > 5.6 + sin(X[a] * 0.7) * 0.7 then
                mat = ny < 0.62 and S.rock or S.snow
            elseif ny < 0.7 then
                mat = S.rock
            elseif h > 2.6 + sin(Z[a] * 0.9 + X[a] * 0.4) * 0.9 then
                mat = S.forest
            else
                mat = S.grass
            end
            FM[f] = mat
        end
    end,
    draw = function(S)
        background(2.6)
        local sx, sy = projectDir(light.x, light.y, light.z)
        if sx then
            disc(sx, sy, H * 0.2, S.sun, TOP, "stipple")
            disc(sx, sy, H * 0.05, S.sun, TOP)
        end
        drawMesh(S.mesh, S.inst)
    end,
    drag = function(S, dx, dy)
        cam.yaw = cam.yaw + dx * 0.012
        cam.pitch = max(-0.8, min(0.3, cam.pitch - dy * 0.008))
    end,
    zoom = function(S, d)
        S.speed = max(0, min(12, S.speed - d * 0.8))
    end,
}

-- 4. Lustrzana posadzka: odbicia i cienie rzutowane.
scenes[4] = {
    name = "Odbicia", title = "Odbicia i cienie",
    info = "lustro (dithering), cienie rzucane na posadzkę",
    init = function(S)
        skyRamp(0.03, 0.03, 0.07, 0.30, 0.32, 0.42)
        local tileA = material(0.86, 0.86, 0.90, 0.6)
        local tileB = material(0.22, 0.24, 0.34, 0.6)
        local blue = material(0.20, 0.42, 0.96, 0.95)
        local orange = material(1.0, 0.48, 0.10, 0.95)
        local gold = material(1.0, 0.76, 0.24, 0.95)
        local red = material(0.92, 0.18, 0.22, 0.95)
        S.cube = box(newMesh(), 0.72, 2, blue, 1)
        S.cube.shin = 30
        S.ball = sphere(newMesh(), 0.7, 20, 12, orange)
        S.ball.shin = 50
        S.ring = torus(newMesh(), 0.62, 0.22, 28, 10, function(i) return i % 4 < 2 and gold or red end)
        S.ring.shin = 40
        local TS = 16
        S.floor = plane(newMesh(), 7, 8, 0, tileA, TS * 7)
        S.floor.tex = texture(TS, function(x, y)
            local c = (floor(x / 8) + floor(y / 8)) % 2 == 0
            local edge = x % 8 == 0 or y % 8 == 0
            return c and tileA or tileB, edge and -2 or 0
        end)
        S.floor.spec = 0.3
        S.items = {
            { m = S.cube, i = instance(-1.7, 0.95, 0.2) },
            { m = S.ball, i = instance(1.7, 0.7, -0.3) },
            { m = S.ring, i = instance(0, 1.05, 1.7) },
        }
        S.fi = instance()
        cam.dist, cam.pitch, cam.yaw = 7.2, 0.45, -0.3
        cam.tx, cam.ty, cam.tz = 0, 0.5, 0
        fog.on = false
        light.point = nil
        setLight(-0.55, 0.9, -0.4)
    end,
    update = function(S)
        local it = S.items
        rotation(it[1].i.R, T * 0.5, T * 0.8, 0)
        it[1].i.y = 1.0 + sin(T * 1.3) * 0.15
        it[2].i.y = 0.7 + abs(sin(T * 2.1)) * 1.3
        rotation(it[3].i.R, T * 1.1, T * 0.4, 0.3)
        orbit()
    end,
    draw = function(S)
        background(1.5)
        for _, it in ipairs(S.items) do
            it.i.mirror, it.i.ofs = 0, -3
            drawMesh(it.m, it.i)
            it.i.mirror, it.i.ofs = nil, nil
        end
        S.fi.stip = 0.62
        drawMesh(S.floor, S.fi)
        for _, it in ipairs(S.items) do drawMesh(it.m, it.i) end
        STAMP = STAMP + 1
        for _, it in ipairs(S.items) do drawShadow(it.m, it.i, 0, 6) end
    end,
}

-- 5. Galaktyka: czasteczki, roznicowy obrot ramion, gwiazdy w tle.
scenes[5] = {
    name = "Galaktyka", title = "Galaktyka spiralna",
    info = "4000 cząsteczek z buforem głębokości",
    init = function(S)
        skyRamp(0.0, 0.0, 0.02, 0.03, 0.02, 0.08)
        local blue = material(0.55, 0.70, 1.0, 0.5, 0)
        local yellow = material(1.0, 0.86, 0.55, 0.5, 0)
        local pink = material(1.0, 0.42, 0.62, 0.4, 0)
        local core = material(1.0, 0.96, 0.86, 0.6, 0)
        local dust = material(0.55, 0.36, 0.80, 0.2, 0)
        S.core = core
        math.randomseed(1234)
        local R, A, Y, M, B = {}, {}, {}, {}, {}
        local n = 4000
        local function gauss() return (random() + random() + random() - 1.5) end
        for i = 1, n do
            local r, a, mat, b
            if i <= 700 then
                r = 0.05 + abs(gauss()) * 0.45
                a = random() * 2 * pi
                mat, b = random() < 0.6 and core or yellow, 11 + random() * 4
            else
                local arm = i % 2
                r = 0.25 + random() ^ 1.4 * 4.2
                a = arm * pi + r * 1.35 + gauss() * (0.22 + 0.18 / r)
                local q = random()
                if q < 0.10 then mat, b = pink, 12 + random() * 3
                elseif q < 0.28 then mat, b = dust, 7 + random() * 4
                elseif q < 0.45 then mat, b = yellow, 9 + random() * 4
                else mat, b = blue, 9 + random() * 6 end
            end
            R[i], A[i], M[i], B[i] = r, a, mat, b
            Y[i] = gauss() * 0.16 * max(0.15, 1 - r / 4.8)
        end
        S.R, S.A, S.Y, S.M, S.B, S.n = R, A, Y, M, B, n
        local stars = {}
        for i = 1, 300 do
            local x, y, z = gauss(), gauss(), gauss()
            local l = sqrt(x * x + y * y + z * z) + 1e-9
            stars[i] = { x / l, y / l, z / l, random() < 0.2 and 14 or 8 + floor(random() * 4) }
        end
        S.stars, S.blue = stars, blue
        cam.dist, cam.pitch, cam.yaw = 7.5, 0.55, 0
        cam.tx, cam.ty, cam.tz = 0, 0, 0
        fog.on = false
        light.point = nil
    end,
    update = function(S) orbit() end,
    draw = function(S)
        background(1.2)
        for _, s in ipairs(S.stars) do
            local x, y = projectDir(s[1], s[2], s[3])
            if x then plot(floor(x), floor(y), S.blue + s[4] - 6) end
        end
        -- poswiata jadra
        local dx, dy, dz = -cam.x, -cam.y, -cam.z
        local cz = dx * FX + dy * FY + dz * FZ
        if cz > NEAR then
            local sx = CX + FOC * (dx * RX + dy * RY + dz * RZ) / cz
            local sy = CY - FOC * (dx * UX + dy * UY + dz * UZ) / cz
            disc(sx, sy, FOC * 1.1 / cz, S.core, 7, "fade")
        end
        local R, A, Y, M, B = S.R, S.A, S.Y, S.M, S.B
        local cx0, cy0, cz0 = cam.x, cam.y, cam.z
        local rx, ry, rz, ux, uy, uz, fx, fy, fz = RX, RY, RZ, UX, UY, UZ, FX, FY, FZ
        local fb, zb, w, h = FB, ZB, W, H
        local count = 0
        for i = 1, S.n do
            local r = R[i]
            local a = A[i] - T * 0.32 / (0.35 + r)
            local x, y, z = r * cos(a) - cx0, Y[i] - cy0, r * sin(a) - cz0
            local pz = x * fx + y * fy + z * fz
            if pz > NEAR then
                local iz = 1 / pz
                local sx = floor(CX + FOC * (x * rx + y * ry + z * rz) * iz)
                local sy = floor(CY - FOC * (x * ux + y * uy + z * uz) * iz)
                if sx >= 0 and sx < w and sy >= 0 and sy < h then
                    local k = sy * w + sx + 1
                    if iz > zb[k] then
                        zb[k] = iz
                        local s = floor(B[i] - (pz - cam.dist) * 1.1)
                        if s > TOP then s = TOP end
                        if s >= 0 then
                            fb[k] = M[i] + s
                            count = count + 1
                            if iz > 0.28 and sx + 1 < w and sy + 1 < h then
                                local s2 = M[i] + max(0, s - 4)
                                fb[k + 1], fb[k + w] = s2, s2
                            end
                        end
                    end
                end
            end
        end
        stats.points = count
    end,
}

-- =====================================================================
-- Nakladka: tytul, licznik klatek, pasek scen, pomoc
-- =====================================================================
local fps, frameMs = 0, 0
local TABS = {}

local TAB_H = 15     -- wysokosc paska scen (u dolu)

local function hud()
    local S = current
    USTAMP = USTAMP + 1 -- nowa klatka: wiersze nakladki od nowa ze sceny
    -- gorny pasek: tytul i licznik klatek
    glass(0, 0, HW - 1, 12, 6)
    ptext(6, 3, S.title, 0, true, 15)
    local right = HW >= 200 and ("%d kl/s   %d ms"):format(fps, frameMs) or ("%d kl/s"):format(fps)
    ptext(HW - pwidth(right) - 6, 3, right, 8, false, 15)
    -- pasek scen (przyciski jak w systemie)
    TABS = {}
    local y0 = HH - TAB_H
    glass(0, y0, HW - 1, HH - 1, 6)
    local full = 6
    for _, sc in ipairs(scenes) do full = full + pwidth(sc.name) + 16 end
    local x = 4
    for i, sc in ipairs(scenes) do
        local label = full <= HW and sc.name or tostring(i)
        local wpx = pwidth(label) + 14
        local on = i == S.index
        if on then pill(x, y0 + 2, x + wpx - 1, HH - 3, 11) end
        ptext(x + 7, y0 + 5, label, on and 0 or 8, false, not on and 15 or nil)
        TABS[i] = { x, x + wpx - 1 }
        x = x + wpx + 2
    end
    -- statystyki i opis sceny
    local st = ("%d trójkątów"):format(stats.tris)
    if stats.points then st = ("%d punktów"):format(stats.points) end
    local stw = pwidth(st)
    if HH > 40 then ptext(HW - stw - 6, 16, st, 8, false, 15) end
    if S.info and HH > 60 then
        local room = HW - 18 - stw
        if room > 40 then ptext(6, 16, pfit(S.info, room), 8, false, 15) end
    end
    if opt.help then
        local function onoff(v) return v and "wł." or "wył." end
        local lines = {
            { "1-5, Tab", "sceny" },
            { "mysz", "obrót kamery" },
            { "kółko", "przybliżenie" },
            { "W", "siatka: " .. onoff(opt.wire) },
            { "D", "dithering: " .. onoff(opt.dither) },
            { "P", "perspektywa: " .. onoff(opt.persp) },
            { "Spacja", "pauza" },
            { "R", "kamera od nowa" },
            { "H", "pomoc" },
        }
        local kw, dw = 0, 0
        for _, l in ipairs(lines) do
            kw = max(kw, pwidth(l[1]))
            dw = max(dw, pwidth(l[2]))
        end
        local wpx = kw + 12 + dw
        local x0 = floor((HW - wpx) / 2) - 8
        local y1 = floor((HH - #lines * 11) / 2) - 6
        glass(x0, y1, x0 + wpx + 16, y1 + #lines * 11 + 10, 9)
        for i, l in ipairs(lines) do
            local yy = y1 + 7 + (i - 1) * 11
            ptext(x0 + 8 + kw - pwidth(l[1]), yy, l[1], 8, false, 15)
            ptext(x0 + 8 + kw + 12, yy, l[2], 0, false, 15)
        end
    elseif HH > 50 then
        ptext(6, y0 - 11, "H - pomoc", 8, false, 15)
    end
end

-- =====================================================================
-- Petla glowna
-- =====================================================================
local function setScene(i)
    local S = scenes[i]
    if not S then return end
    nextColor = 16
    S.index = i
    S.data = {}
    stats.points = nil
    S.init(S.data)
    current = S
end

local function render()
    stats.tris, nWire = 0, 0
    current.draw(current.data)
    if opt.wire then
        for k = 1, nWire, 6 do
            local w = WIRE
            line(w[k], w[k + 1], w[k + 2], w[k + 3], 5)
            line(w[k + 2], w[k + 3], w[k + 4], w[k + 5], 5)
            line(w[k + 4], w[k + 5], w[k], w[k + 1], 5)
        end
    end
    hud()
end

resize()
setScene(1)

local FRAME = 1 / 30
local timer = os.startTimer(0)
local last = os.epoch("utc")
local frames, fpsStart = 0, last
local dragging, mx, my = false, 0, 0
local idle = 0

while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "timer" and a == timer then
        local now = os.epoch("utc")
        local dt = min(0.1, (now - last) / 1000)
        last = now
        if not opt.paused then T = T + dt end
        idle = idle + dt
        if idle > 4 and not current.drag and not dragging then cam.yaw = cam.yaw + dt * 0.18 end
        current.update(current.data, dt)
        render()
        present()
        frames = frames + 1
        local done = os.epoch("utc")
        frameMs = done - now
        if done - fpsStart >= 1000 then
            fps = floor(frames * 1000 / (done - fpsStart) + 0.5)
            frames, fpsStart = 0, done
        end
        timer = os.startTimer(max(0.005, FRAME - frameMs / 1000))
    elseif ev == "mouse_click" then
        local x, y = b, c -- pasek scen jest w rozdzielczosci okna (nakladka)
        local hit = false
        if y >= HH - TAB_H then
            for i, t in ipairs(TABS) do
                if x >= t[1] and x <= t[2] then setScene(i) hit = true end
            end
        end
        dragging, mx, my = not hit, b, c
        idle = 0
    elseif ev == "mouse_drag" and dragging then
        local dx, dy = (b - mx) / RS, (c - my) / RS
        mx, my = b, c
        if current.drag then
            current.drag(current.data, dx, dy)
        else
            cam.yaw = cam.yaw + dx * 0.012
            cam.pitch = max(-0.2, min(1.35, cam.pitch + dy * 0.01))
        end
        idle = 0
    elseif ev == "mouse_up" then
        dragging = false
    elseif ev == "mouse_scroll" then
        if current.zoom then
            current.zoom(current.data, a)
        else
            cam.dist = max(2.5, min(18, cam.dist * (a > 0 and 1.12 or 1 / 1.12)))
        end
        idle = 0
    elseif ev == "key" then
        if a >= keys.one and a <= keys.five then
            setScene(a - keys.one + 1)
        elseif a == keys.tab then
            setScene(current.index % #scenes + 1)
        elseif a == keys.w then
            opt.wire = not opt.wire
        elseif a == keys.d then
            opt.dither = not opt.dither
            buildDither()
        elseif a == keys.p then
            opt.persp = not opt.persp
        elseif a == keys.space then
            opt.paused = not opt.paused
        elseif a == keys.h then
            opt.help = not opt.help
        elseif a == keys.r then
            setScene(current.index)
        end
    elseif ev == "term_resize" then
        resize()
    end
end
