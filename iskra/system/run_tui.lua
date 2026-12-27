--[[
  Iskra OS - okno "Uruchom...", wersja tekstowa (komputery bez trybu
  graficznego; uruchamia ja system/run.lua): nazwa aplikacji (np. files,
  taskmgr) albo dowolne polecenie shella (np. "edit notatki.txt", "ls rom").
]]

local w, h = term.getSize()
local hb = ui.hitbox()
local th = ui.theme

local function draw()
    w, h = term.getSize()
    hb:clear()
    ui.fill(1, 1, w, h, th.bg)
    ui.write(2, 2, ui.trunc("Aplikacja albo polecenie:", w - 2), th.fg, th.bg)
    ui.fill(2, 3, w - 2, 1, th.field)
    local bx = w - 18
    bx = bx + ui.button(hb, "ok", bx, h - 1, "Uruchom", "primary") + 1
    ui.button(hb, "cancel", bx, h - 1, "Anuluj")
end

draw()
local field = ui.textField(3, 3, w - 4, "")

local function execute(cmd)
    cmd = cmd and cmd:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if cmd == "" then return end
    local word, rest = cmd:match("^(%S+)%s*(.*)$")
    for _, app in ipairs(gui.apps()) do
        if app.id == word or app.name:lower() == cmd:lower() then
            if rest ~= "" and app.id == word then
                gui.open(app.id, rest)
            else
                gui.open(app.id)
            end
            return
        end
    end
    gui.run(cmd, true)
end

while true do
    local ev = table.pack(os.pullEvent())
    if ev[1] == "mouse_click" then
        local id = hb:test(ev[3], ev[4])
        if id == "ok" then
            execute(field.submit())
            return
        elseif id == "cancel" then
            return
        end
        field.feed(table.unpack(ev, 1, ev.n))
    elseif ev[1] == "key" or ev[1] == "char" or ev[1] == "paste" or ev[1] == "key_up" then
        field.feed(table.unpack(ev, 1, ev.n))
        if field.done then
            execute(field.result)
            return
        end
    end
end
