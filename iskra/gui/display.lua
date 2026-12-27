--[[
  Iskra OS - ekrany: rozdzielczosc logiczna, skala, monitory, kopia pulpitu

  Pulpit rysuje klatke w rozdzielczosci logicznej (W x H komorek po 6 x 9
  pikseli), a ten modul rozciaga ja na prawdziwy ekran (najblizszy
  sasiad). Rozdzielczosc logiczna = ekran x ulamek rozdzielczosci
  (display.RES) / skala (display.SCALES, 100-150%), np. ekran 306 x 171
  przy skali 125% -> pulpit 240 x 135 pikseli, wszystko wieksze.

  Monitory (peryferia "monitor"; w CraftOS-PC z trybem graficznym) moga
  pokazywac kopie pulpitu: kazdy ma wlasna rozdzielczosc i skale -
  pulpit jest wpisywany (z zachowaniem proporcji, czarne pasy) w ich
  logiczna rozdzielczosc, a ta rozciagana na caly monitor (skala tekstu
  0.5, czyli najwiecej pikseli).

  Ustawienia: plik iskra/etc/display (textutils.serialize):
      { main = { res = 1, scale = 100 },
        monitors = { [nazwa] = { res = 1, scale = 100, mirror = true } } }

  Uzycie (gui/wm.lua):
      local D = display.new { term = ekran, path = ..., palette = DEFAULT_PALETTE }
      W, H = D:size()                       -- komorki pulpitu
      D:bind(drawPixels, setPalette)        -- prawdziwe funkcje ekranu
      D:drawPixels(x, y, wiersze)           -- zamiast term.drawPixels
      D:setPalette(i, r, g, b)
      px, py = D:mouse(px, py)              -- piksel ekranu -> piksel pulpitu
      D:event(ev)  -> true: przerysuj cala klatke (np. nowy monitor)
]]

local display = {}

local FW, FH = 6, 9
local floor, min, max = math.floor, math.min, math.max
local srep, tconcat, byte = string.rep, table.concat, string.byte

display.SCALES = { 100, 110, 125, 150 }
display.RES = { 1, 0.9, 0.8, 0.75, 2 / 3, 0.5 }
display.MIN_W, display.MIN_H = 26, 12   -- jak minimum ekranu w iskra.lua
local BORDER = 15                        -- kolor pasow kopii pulpitu (czarny)
local CACHE_MAX = 400

local CHR = {}
for i = 0, 255 do CHR[i] = string.char(i) end

--[[ Mapowanie osi: L logicznych pikseli -> P pikseli ekranu, przy czym
     ekran ma logicznie M pikseli, a obraz zajmuje w nich C pikseli od
     przesuniecia o (pasy po bokach). Piksel ekranu p pokazuje piksel
     floor((floor(p * M / P) - o) * L / C). Wynik: cnt[l] - ile pikseli
     ekranu pokazuje piksel l, start[l] - pierwszy z nich. ]]
local function axis(L, P, M, C, o)
    M, C, o = M or P, C or M or P, o or 0
    local cnt, start = {}, {}
    for l = 0, L - 1 do cnt[l] = 0 end
    local first = nil
    for p = 0, P - 1 do
        local c = floor(p * M / P) - o
        if c >= 0 and c < C then
            local l = floor(c * L / C)
            cnt[l] = cnt[l] + 1
            first = first or p
        end
    end
    local s = first or 0
    for l = 0, L - 1 do
        start[l] = s
        s = s + cnt[l]
    end
    start[L] = s
    return { L = L, P = P, cnt = cnt, start = start }
end

local function toString(row)
    if type(row) == "string" then return row end
    local parts = {}
    for i = 1, #row do parts[i] = CHR[row[i]] or CHR[0] end
    return tconcat(parts)
end

-- Rozciaga wiersz pikseli (od logicznego x0) wg osi ax.
local function scaleRow(s, x0, ax)
    local cnt = ax.cnt
    local parts, np = {}, 0
    local cur, acc = nil, 0
    for i = 1, #s do
        local b = byte(s, i)
        local c = cnt[x0 + i - 1] or 0
        if b == cur then
            acc = acc + c
        else
            if acc > 0 then
                np = np + 1
                parts[np] = srep(CHR[cur], acc)
            end
            cur, acc = b, c
        end
    end
    if acc > 0 then
        np = np + 1
        parts[np] = srep(CHR[cur], acc)
    end
    return tconcat(parts)
end

-- Rysuje wiersze (logiczne x, y) na terminalu draw przez osie ax, ay.
local function blitScaled(draw, x, y, rows, ax, ay, cache)
    local out, n, oy = {}, 0, nil
    for i = 1, #rows do
        local ly = y + i - 1
        local c = ay.cnt[ly]
        if c and c > 0 then
            local r = toString(rows[i])
            local sr = cache and x == 0 and cache[r]
            if not sr then
                sr = scaleRow(r, x, ax)
                if cache and x == 0 then
                    if cache.n >= CACHE_MAX then
                        for k in pairs(cache) do cache[k] = nil end
                        cache.n = 0
                    end
                    cache[r] = sr
                    cache.n = cache.n + 1
                end
            end
            oy = oy or ay.start[ly]
            for _ = 1, c do
                n = n + 1
                out[n] = sr
            end
        end
    end
    if n > 0 and ax.start[x] then draw(ax.start[x], oy, out) end
end

local function copy(t)
    if type(t) ~= "table" then return t end
    local r = {}
    for k, v in pairs(t) do r[k] = copy(v) end
    return r
end

local function validScale(s)
    for _, v in ipairs(display.SCALES) do if v == s then return s end end
    return 100
end

local function validRes(f)
    for _, v in ipairs(display.RES) do if math.abs(v - (f or 0)) < 1e-6 then return v end end
    return 1
end

-- ---------------------------------------------------------------------
local D = {}
D.__index = D

function display.new(opts)
    local d = setmetatable({
        term = opts.term, path = opts.path, defaultPalette = opts.palette or {},
        cfg = { main = { res = 1, scale = 100 }, monitors = {} },
        pal = {}, mons = {}, cache = { n = 0 },
    }, D)
    d:load()
    d:compute()
    return d
end

function D:load()
    if not self.path or not fs.exists(self.path) then return end
    local h = fs.open(self.path, "r")
    if not h then return end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(data) ~= "table" then return end
    local main = type(data.main) == "table" and data.main or {}
    self.cfg.main = { res = validRes(main.res), scale = validScale(main.scale) }
    self.cfg.monitors = {}
    for name, m in pairs(type(data.monitors) == "table" and data.monitors or {}) do
        if type(name) == "string" and type(m) == "table" then
            self.cfg.monitors[name] = { res = validRes(m.res), scale = validScale(m.scale), mirror = m.mirror == true }
        end
    end
end

-- Zapis (wolany w procesie pulpitu - plik w katalogu systemu).
function D:save()
    self.dirty = false
    if not self.path then return false end
    local ok = pcall(function()
        local dir = fs.getDir(self.path)
        if dir ~= "" and not fs.isDir(dir) then fs.makeDir(dir) end
        local h = assert(fs.open(self.path, "w"))
        h.write(textutils.serialize(self.cfg))
        h.close()
    end)
    return ok
end

-- Komorki pulpitu dla ekranu Wn x Hn przy ustawieniach (res, scale).
function display.logical(Wn, Hn, res, scale)
    local k = (res or 1) * 100 / (scale or 100)
    local W = min(Wn, max(display.MIN_W, floor(Wn * k + 1e-6)))
    local H = min(Hn, max(display.MIN_H, floor(Hn * k + 1e-6)))
    return W, H
end

-- Przelicza rozdzielczosc pulpitu (po zmianie ustawien albo ekranu).
function D:compute()
    local Wn, Hn = self.term.getSize()
    local m = self.cfg.main
    local W, H = display.logical(Wn, Hn, m.res, m.scale)
    self.Wn, self.Hn, self.W, self.H = Wn, Hn, W, H
    self.scaled = W ~= Wn or H ~= Hn
    self.ax, self.ay = nil, nil
    if self.scaled then
        self.ax = axis(W * FW, Wn * FW)
        self.ay = axis(H * FH, Hn * FH)
    end
    self.cache = { n = 0 }
    for _, mon in pairs(self.mons) do
        if mon.p then self:layoutMirror(mon) end
    end
    return W, H
end

function D:size() return self.W, self.H end

-- Prawdziwe funkcje ekranu (po pixel.install w pulpicie).
function D:bind(drawPixels, setPalette)
    self.rawDraw, self.rawPal = drawPixels, setPalette
end

function D:drawPixels(x, y, rows)
    if self.scaled then
        blitScaled(self.rawDraw, x, y, rows, self.ax, self.ay, self.cache)
    else
        self.rawDraw(x, y, rows)
    end
    for _, m in pairs(self.mons) do
        if m.p and m.ax then
            local ok = pcall(blitScaled, m.p.drawPixels, x, y, rows, m.ax, m.ay, m.cache)
            if not ok then m.p = nil end
        end
    end
end

function D:setPalette(i, r, g, b)
    self.pal[i] = { r, g, b }
    self.rawPal(i, r, g, b)
    for _, m in pairs(self.mons) do
        if m.p then pcall(m.p.setPaletteColor, i, r, g, b) end
    end
end

-- Piksel prawdziwego ekranu -> piksel pulpitu.
function D:mouse(px, py)
    if not self.scaled then return px, py end
    local lw, lh = self.W * FW, self.H * FH
    local x = floor(px * lw / (self.Wn * FW))
    local y = floor(py * lh / (self.Hn * FH))
    return max(0, min(lw - 1, x)), max(0, min(lh - 1, y))
end

-- ---------------------------------------------------------------------
-- Monitory
-- ---------------------------------------------------------------------
local function isMonitor(name)
    if peripheral.hasType then return peripheral.hasType(name, "monitor") end
    return peripheral.getType(name) == "monitor"
end

-- Rozmiar monitora w pikselach przy skali tekstu 0.5 (najwiecej pikseli).
local function nativeSize(p, mirrored)
    local w, h = p.getSize()
    if not mirrored and p.getTextScale then
        local ts = p.getTextScale() or 1
        w, h = floor(w * ts / 0.5 + 0.5), floor(h * ts / 0.5 + 0.5)
    end
    return w * FW, h * FH
end

function D:monitorCfg(name)
    local c = self.cfg.monitors[name]
    if not c then
        c = { res = 1, scale = 100, mirror = false }
        self.cfg.monitors[name] = c
    end
    return c
end

-- Ustawia kopie pulpitu: logiczna rozdzielczosc monitora i wpisany w nia pulpit.
function D:layoutMirror(m)
    local p, c = m.p, self:monitorCfg(m.name)
    local ok, cw, ch = pcall(p.getSize)
    if not ok then m.p = nil return end
    local PWm, PHm = cw * FW, ch * FH
    local MW = max(1, floor(PWm * c.res * 100 / c.scale))
    local MH = max(1, floor(PHm * c.res * 100 / c.scale))
    local LW, LH = self.W * FW, self.H * FH
    local k = min(MW / LW, MH / LH)
    local CW, CH = max(1, floor(LW * k)), max(1, floor(LH * k))
    m.ax = axis(LW, PWm, MW, CW, floor((MW - CW) / 2))
    m.ay = axis(LH, PHm, MH, CH, floor((MH - CH) / 2))
    m.cache = { n = 0 }
    m.w, m.h = PWm, PHm
    -- pasy wokol obrazu (cala reszta zostanie narysowana z klatka)
    local blank = srep(CHR[BORDER], PWm)
    local rows = {}
    for i = 1, PHm do rows[i] = blank end
    pcall(p.drawPixels, 0, 0, rows)
end

function D:startMirror(m)
    local p = peripheral.wrap(m.name)
    if not (p and p.setGraphicsMode and p.drawPixels) then
        m.unsupported = true
        return false
    end
    m.p = p
    if m.oldScale == nil and p.getTextScale then m.oldScale = p.getTextScale() end
    pcall(p.setTextScale, 0.5)
    pcall(p.setGraphicsMode, 2)
    for i = 0, 255 do
        local c = self.pal[i]
        if c then pcall(p.setPaletteColor, i, c[1], c[2], c[3]) end
    end
    self:layoutMirror(m)
    return true
end

function D:stopMirror(m)
    local p = m.p or (peripheral.isPresent(m.name) and peripheral.wrap(m.name))
    m.p, m.ax, m.ay = nil, nil, nil
    if not p then return end
    pcall(function()
        p.setGraphicsMode(0)
        for i = 0, 15 do
            local v = self.defaultPalette[i]
            if v then
                p.setPaletteColor(2 ^ i, floor(v / 65536) % 256 / 255, floor(v / 256) % 256 / 255, v % 256 / 255)
            end
        end
        if m.oldScale then p.setTextScale(m.oldScale) end
        p.setBackgroundColor(colors.black)
        p.clear()
    end)
    m.oldScale = nil
end

--[[ Odswieza liste monitorow i stan kopii pulpitu. Zwraca true, gdy
     trzeba przerysowac cala klatke (nowa kopia albo nowy uklad). ]]
function D:scan()
    if not peripheral then return false end
    local found, full = {}, false
    for _, name in ipairs(peripheral.getNames()) do
        if isMonitor(name) then found[name] = true end
    end
    for name in pairs(found) do
        local m = self.mons[name]
        if not m then
            m = { name = name }
            self.mons[name] = m
        end
        local c = self.cfg.monitors[name]
        local want = c and c.mirror and self.rawDraw ~= nil
        if want and not m.p then
            if self:startMirror(m) then full = true end
        elseif not want and m.p then
            self:stopMirror(m)
        end
    end
    for name, m in pairs(self.mons) do
        if not found[name] then self.mons[name] = nil end
    end
    return full
end

-- Zdarzenia peryferiow; true - przerysuj cala klatke.
function D:event(ev)
    local name = ev[1]
    if name == "peripheral" or name == "peripheral_detach" then
        return self:scan()
    elseif name == "monitor_resize" then
        local m = self.mons[ev[2]]
        if m and m.p then
            self:layoutMirror(m)
            return true
        end
    end
    return false
end

-- Przy zamykaniu pulpitu: monitory wracaja do trybu tekstowego.
function D:shutdown()
    for _, m in pairs(self.mons) do
        if m.p then self:stopMirror(m) end
    end
end

-- ---------------------------------------------------------------------
-- Ustawienia (dla aplikacji Ustawienia przez gui.display / gui.setDisplay)
-- ---------------------------------------------------------------------
local function resOptions(PWn, PHn, cellW, cellH, minW, minH)
    local out, seen = {}, {}
    for _, f in ipairs(display.RES) do
        local w, h = floor(PWn * f / cellW + 1e-6), floor(PHn * f / cellH + 1e-6)
        if w >= minW and h >= minH then
            local key = w .. "x" .. h
            if not seen[key] then
                seen[key] = true
                out[#out + 1] = { res = f, w = w * cellW, h = h * cellH }
            end
        end
    end
    return out
end

-- Opis ekranow: { main = {...}, monitors = { {...}, ... }, scales, emulator }.
function D:info()
    local m = self.cfg.main
    local main = {
        name = "main", res = m.res, scale = m.scale,
        w = self.Wn * FW, h = self.Hn * FH, lw = self.W * FW, lh = self.H * FH,
        cols = self.W, rows = self.H,
        options = resOptions(self.Wn * FW, self.Hn * FH, FW, FH, display.MIN_W, display.MIN_H),
    }
    for _, s in ipairs(display.SCALES) do
        -- czy przy tej skali pulpit nie bylby mniejszy niz minimum
        main["fits" .. s] = floor(self.Wn * m.res * 100 / s + 1e-6) >= display.MIN_W
            and floor(self.Hn * m.res * 100 / s + 1e-6) >= display.MIN_H
    end
    local list = {}
    if peripheral then
        for _, name in ipairs(peripheral.getNames()) do
            if isMonitor(name) then
                local mon = self.mons[name] or { name = name }
                local c = self.cfg.monitors[name] or { res = 1, scale = 100, mirror = false }
                local p = mon.p or peripheral.wrap(name)
                local ok, w, h = pcall(nativeSize, p, mon.p ~= nil)
                if not ok then w, h = 0, 0 end
                list[#list + 1] = {
                    name = name, res = c.res, scale = c.scale, mirror = c.mirror and mon.p ~= nil,
                    w = w, h = h, graphics = (p and p.setGraphicsMode) ~= nil,
                    options = resOptions(w, h, 1, 1, 1, 1),
                }
            end
        end
        table.sort(list, function(a, b) return a.name < b.name end)
    end
    return { main = main, monitors = list, scales = display.SCALES, emulator = periphemu ~= nil }
end

--[[ Zmienia ustawienie: target "main" albo nazwa monitora, key "res",
     "scale" albo "mirror". Zwraca "resize" (zmienil sie rozmiar pulpitu),
     "redraw" (przerysuj klatke) albo nil. ]]
function D:set(target, key, value)
    local before = copy(self.cfg)
    if target == "main" then
        local m = self.cfg.main
        if key == "res" then m.res = validRes(value)
        elseif key == "scale" then m.scale = validScale(value)
        else return nil end
        self.dirty = true
        local W, H = self.W, self.H
        self:compute()
        if W ~= self.W or H ~= self.H then return "resize", before end
        return "redraw", before
    end
    local c = self:monitorCfg(target)
    if key == "res" then c.res = validRes(value)
    elseif key == "scale" then c.scale = validScale(value)
    elseif key == "mirror" then c.mirror = value == true
    else return nil end
    self.dirty = true
    local m = self.mons[target]
    if not m then
        self:scan()
        m = self.mons[target]
    end
    if not m then return nil end
    if key == "mirror" then
        if c.mirror and not m.p then self:startMirror(m)
        elseif not c.mirror and m.p then self:stopMirror(m) end
    elseif m.p then
        self:layoutMirror(m)
    end
    return "redraw", before
end

-- Przywraca cale ustawienia (np. po "Przywroc" w Ustawieniach).
function D:restore(cfg)
    self.cfg = copy(cfg)
    self.dirty = true
    self:compute()
    self:scan()
end

function D:config() return copy(self.cfg) end

return display
