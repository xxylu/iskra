--[[
  Iskra OS - usluga "devmon" (dziala w tle, bez okna)

  Nasluchuje zdarzen o urzadzeniach i wysyla przez IPC do uslugi "wm"
  (pulpitu) prosbe o pokazanie powiadomienia. Przyklad uslugi systemowej
  i komunikacji miedzy procesami.
]]

kernel.register("devmon")

local function notify(text, level)
    kernel.send("wm", "notify", text, level or "info")
end

local known = {}
for _, name in ipairs(peripheral.getNames()) do
    known[name] = peripheral.getType(name)
end

while true do
    local ev, side = os.pullEvent()
    if ev == "peripheral" then
        local kind = peripheral.getType(side) or "urzadzenie"
        known[side] = kind
        notify("Podlaczono: " .. kind .. " (" .. side .. ")", "ok")
    elseif ev == "peripheral_detach" then
        notify("Odlaczono: " .. (known[side] or "urzadzenie") .. " (" .. side .. ")", "warn")
        known[side] = nil
    elseif ev == "disk" then
        local name = disk.getLabel(side) or disk.getMountPath(side) or side
        notify("Wlozono dyskietke: " .. name, "ok")
    elseif ev == "disk_eject" then
        notify("Wysunieto dyskietke (" .. side .. ")", "info")
    end
end
