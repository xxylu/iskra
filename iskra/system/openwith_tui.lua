--[[
  Iskra OS - okno "Otworz za pomoca..."
  (wersja tekstowa dla komputerow bez trybu graficznego; uruchamia ja
  system/openwith.lua)
  Uzycie: openwith <plik>

  Pokazuje aplikacje z folderu aplikacji, ktore potrafia otworzyc plik
  (najpierw te, ktore znaja jego rozszerzenie). Opcja "Zawsze uzywaj"
  zapisuje wybor w ustawieniach uzytkownika.
]]

local path = ...
path = "/" .. fs.combine(path or "", "")
local th = ui.theme
local hb = ui.hitbox()
local name = fs.getName(path)
local isDir = fs.isDir(path)
local ext = name:match("^.+%.([%w_]+)$")
ext = ext and ext:lower() or ""
local remember = false
local handlers = gui.handlers(path)
local lastClick = { i = nil, t = 0 }

gui.setTitle("Otworz za pomoca")

local list = ui.list {
    render = function(h, _, selected, w)
        local mark = h.default and " (domyslna)" or (h.recommended and " *" or "")
        local text = " \7 " .. ui.trunc(h.name, w - 4 - #mark) .. mark
        local fg = ui.th(selected and "selectText" or "fg")
        local bg = ui.th(selected and "select" or "bg")
        return text, fg .. fg .. ui.hex(h.color or th.accent) .. string.rep(fg, #text - 3), string.rep(bg, #text)
    end,
}
list:setItems(handlers)
for i, h in ipairs(handlers) do
    if h.default then list.sel = i end
end

local function open()
    local h = handlers[list.sel]
    if not h then return false end
    gui.openFile(path, h.id, remember and ext ~= "" and not isDir)
    return true
end

local function draw()
    local w, hgt = term.getSize()
    hb:clear()
    ui.fill(1, 1, w, hgt, th.bg)
    ui.write(2, 1, ui.trunc("Plik: " .. name, w - 2), th.mutedText, th.bg)
    list.x, list.y, list.w, list.h = 2, 2, w - 2, math.max(1, hgt - 5)
    list:clamp()
    if #handlers == 0 then
        ui.write(2, 3, ui.trunc("Brak aplikacji dla tego pliku.", w - 2), th.fg, th.bg)
    else
        list:draw()
    end
    if ext ~= "" and not isDir then
        ui.checkbox(hb, "remember", 2, hgt - 2, ui.trunc("Zawsze dla plikow ." .. ext, w - 6), remember)
    end
    local bx = w - 18
    bx = bx + ui.button(hb, "ok", bx, hgt, "Otworz", "primary", #handlers == 0) + 1
    ui.button(hb, "cancel", bx, hgt, "Anuluj")
    term.setCursorBlink(false)
end

while true do
    draw()
    local ev, a, x, y = os.pullEvent()
    if ev == "mouse_click" then
        local id = hb:test(x, y)
        if id == "ok" then
            if open() then return end
        elseif id == "cancel" then
            return
        elseif id == "remember" then
            remember = not remember
        else
            local i = list:click(x, y)
            if i then
                local t = os.epoch("utc")
                if lastClick.i == i and t - lastClick.t < 500 then
                    if open() then return end
                end
                lastClick.i, lastClick.t = i, t
            end
        end
    elseif ev == "mouse_scroll" then
        list:scrollBy(a)
    elseif ev == "key" then
        if not list:key(a) then
            if a == keys.enter or a == keys.numPadEnter then
                if open() then return end
            elseif a == keys.space then
                remember = not remember
            end
        end
    end
end
