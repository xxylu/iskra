--[[
  Iskra OS - Demo grafiki (CraftOS-PC, tryb 256 kolorow)

  Fraktal Mandelbrota w 240 kolorach i rysowanie myszka z dokladnoscia
  do piksela - w zwyklym oknie, obok innych programow.
    lewy przycisk  - rysowanie
    prawy przycisk - gumka
    kolko myszy    - przyblizanie / oddalanie wokol kursora
    R              - fraktal od nowa
]]

if not (gui.graphics and gui.graphics()) then
    ui.alert("Demo grafiki", "To demo wymaga CraftOS-PC (term.setGraphicsMode).")
    return
end

term.setGraphicsMode(2)

-- Paleta 16-255: od granatu przez zielen do czerwieni (0-15 zostaja systemowe).
local function hsv(h, s, v)
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    i = i % 6
    if i == 0 then return v, t, p
    elseif i == 1 then return q, v, p
    elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v
    elseif i == 4 then return t, p, v
    end
    return v, p, q
end
for i = 16, 255 do
    local t = (i - 16) / 239
    term.setPaletteColor(i, hsv(0.66 - 0.66 * t, 0.85, 0.35 + 0.65 * t))
end

local START = { cx = -0.6, cy = 0, scale = 3.2 } -- srodek i szerokosc widoku
local view = { cx = START.cx, cy = START.cy, scale = START.scale }

local function render()
    local w, h = term.getSize(true)
    local maxIter = 64
    local step = view.scale / w
    local x0 = view.cx - view.scale / 2
    local y0 = view.cy - step * h / 2
    for py = 0, h - 1 do
        local ci = y0 + py * step
        local row = {}
        for px = 0, w - 1 do
            local cr = x0 + px * step
            local zr, zi, n = 0, 0, 0
            while n < maxIter and zr * zr + zi * zi <= 4 do
                zr, zi = zr * zr - zi * zi + cr, 2 * zr * zi + ci
                n = n + 1
            end
            row[px + 1] = n == maxIter and 15 or 16 + math.floor(n * 239 / maxIter)
        end
        term.drawPixels(0, py, { string.char(table.unpack(row)) })
        if py % 6 == 5 then sleep(0) end -- nie blokujemy innych okien
    end
end

-- Pedzel 3x3; przy szybkim ruchu myszy laczymy punkty odcinkiem.
local last
local function brush(x, y, color)
    term.drawPixels(x - 1, y - 1, color, 3, 3)
end
local function stroke(x, y, color)
    if last then
        local dx, dy = x - last[1], y - last[2]
        local steps = math.max(math.abs(dx), math.abs(dy))
        for i = 1, steps do
            brush(last[1] + math.floor(dx * i / steps + 0.5), last[2] + math.floor(dy * i / steps + 0.5), color)
        end
    else
        brush(x, y, color)
    end
    last = { x, y }
end

gui.notify("Demo grafiki: lewy - rysuj, prawy - gumka, kolko - zoom, R - od nowa", "info")
render()

while true do
    local ev, a, x, y = os.pullEvent()
    if ev == "mouse_click" then
        last = nil
        stroke(x, y, a == 1 and 0 or 15)
    elseif ev == "mouse_drag" then
        stroke(x, y, a == 1 and 0 or 15)
    elseif ev == "mouse_up" then
        last = nil
    elseif ev == "mouse_scroll" then
        local w, h = term.getSize(true)
        local step = view.scale / w
        local mx = view.cx - view.scale / 2 + x * step
        local my = view.cy - step * h / 2 + y * step
        local f = a < 0 and 0.6 or 1 / 0.6
        view.scale = view.scale * f
        view.cx = mx + (view.cx - mx) * f
        view.cy = my + (view.cy - my) * f
        render()
    elseif ev == "key" and a == keys.r then
        view = { cx = START.cx, cy = START.cy, scale = START.scale }
        render()
    elseif ev == "term_resize" then
        render()
    end
end
