--[[
  Iskra OS - Wiadomosci: czat miedzy komputerami (w stylu iMessage)

  Komputery musza miec modem (najlepiej bezprzewodowy albo ender modem).
  Rozmowy po lewej, dymki wiadomosci po prawej: moje - niebieskie po
  prawej stronie, cudze - szare po lewej. Pod ostatnia wiadomoscia stan:
  "Wysylanie...", "Dostarczono" albo "Nie dostarczono" (klik = ponow).

  * "Szukaj" - znajduje komputery z otwartymi Wiadomosciami w zasiegu,
  * "+"      - nowa rozmowa z komputerem o podanym numerze (ID),
  * Enter    - wysyla wiadomosc, kolko myszy - przewija rozmowe.
  Historia: ~/.iskra/wiadomosci.dat. Gdy okno jest w tle albo otwarta jest
  inna rozmowa, przychodzaca wiadomosc pokazuje powiadomienie.
]]

local PROTO = "iskra-czat"
local th = ui.theme
local hb = ui.hitbox()
local me = os.getComputerID()
local user = gui.user()
local label = os.getComputerLabel()
local myName = user .. "@" .. (label or ("#" .. me))
local DATA = fs.combine(gui.home(), ".iskra/wiadomosci.dat")
local MAX_HISTORY = 200

-- dymki: niebieskie (moje) i szare (cudze) w obu motywach
local C = {
    mine = colors.blue, mineText = colors.white,
    theirs = colors.lightGray, theirsText = colors.black,
}

-- ---------------------------------------------------------------------
-- Dane: kontakty (komputery) i historia rozmow
-- ---------------------------------------------------------------------
local db = { contacts = {}, msgs = {} }   -- klucze: ID komputera jako tekst
local current = nil                       -- ID biezacej rozmowy (tekst)
local scroll = 0                          -- przewiniecie od dolu (w wierszach)
local input, inputPos = "", 1
local status = nil
local pending = {}                        -- id timera -> wiadomosc czekajaca na potwierdzenie
local searchTimer = nil

local function load()
    local h = fs.open(DATA, "r")
    if not h then return end
    local data = textutils.unserialize(h.readAll() or "")
    h.close()
    if type(data) == "table" and type(data.contacts) == "table" and type(data.msgs) == "table" then
        db = data
    end
    -- wiadomosci "w drodze" z poprzedniego uruchomienia nie dostaly potwierdzenia
    for _, list in pairs(db.msgs) do
        for _, m in ipairs(list) do
            if m.status == "wysylanie" then m.status = "blad" end
        end
    end
end

local function save()
    local dir = fs.getDir(DATA)
    if not fs.isDir(dir) then fs.makeDir(dir) end
    local h = fs.open(DATA, "w")
    if h then
        h.write(textutils.serialize(db))
        h.close()
    end
end

local function contact(id, name)
    id = tostring(id)
    local c = db.contacts[id]
    if not c then
        c = { name = name or ("Komputer #" .. id), unread = 0 }
        db.contacts[id] = c
        db.msgs[id] = db.msgs[id] or {}
    elseif name and name ~= c.name then
        c.name = name
    end
    return c
end

local function addMessage(id, m)
    local list = db.msgs[id]
    list[#list + 1] = m
    while #list > MAX_HISTORY do table.remove(list, 1) end
    db.contacts[id].last = m.time
end

-- ---------------------------------------------------------------------
-- Siec (rednet)
-- ---------------------------------------------------------------------
local function openModems()
    local any = false
    for _, side in ipairs(peripheral.getNames()) do
        if peripheral.hasType(side, "modem") then
            if not rednet.isOpen(side) then pcall(rednet.open, side) end
            any = true
        end
    end
    return any
end

local hasModem = openModems()

local function newId()
    return ("%d-%d-%d"):format(me, os.epoch("utc"), math.random(1, 99999))
end

local function send(id, m)
    m.status = "wysylanie"
    rednet.send(tonumber(id), { type = "msg", id = m.id, text = m.text, name = myName, time = m.time }, PROTO)
    pending[os.startTimer(4)] = { contact = id, msg = m }
end

local function search()
    if not hasModem then
        status = "Brak modemu - podlacz modem do komputera"
        return
    end
    rednet.broadcast({ type = "hello", name = myName }, PROTO)
    status = "Szukam komputerow w zasiegu..."
    searchTimer = os.startTimer(2)
end

local function onNetwork(sender, msg)
    if type(msg) ~= "table" then return end
    local id = tostring(sender)
    if msg.type == "hello" or msg.type == "here" then
        contact(id, msg.name)
        if searchTimer or (status and status:find("^Nikogo")) then status = nil end
        if msg.type == "hello" then
            rednet.send(sender, { type = "here", name = myName }, PROTO)
        end
        save()
    elseif msg.type == "msg" and type(msg.text) == "string" then
        local c = contact(id, msg.name)
        -- potwierdzenie odbioru (stan "Dostarczono" u nadawcy)
        rednet.send(sender, { type = "ack", id = msg.id }, PROTO)
        for _, m in ipairs(db.msgs[id]) do
            if m.id == msg.id then return end -- duplikat (ponowiona wysylka)
        end
        addMessage(id, { id = msg.id, text = msg.text:sub(1, 1000), mine = false, time = os.epoch("utc") })
        local visible = gui.isFocused() and current == id
        if visible then
            scroll = 0
        else
            c.unread = (c.unread or 0) + 1
            gui.notify(c.name .. ": " .. msg.text, "info")
        end
        save()
    elseif msg.type == "ack" then
        for _, m in ipairs(db.msgs[id] or {}) do
            if m.id == msg.id and m.mine then
                m.status = "ok"
                save()
            end
        end
    end
end

-- ---------------------------------------------------------------------
-- Rysowanie
-- ---------------------------------------------------------------------
local W, H, listW

local function sortedContacts()
    local list = {}
    for id, c in pairs(db.contacts) do list[#list + 1] = { id = id, c = c } end
    table.sort(list, function(a, b)
        local la, lb = a.c.last or 0, b.c.last or 0
        if la ~= lb then return la > lb end
        return a.c.name < b.c.name
    end)
    return list
end

-- Zamienia wiadomosci rozmowy na wiersze ekranu (od gory do dolu).
local function buildRows(id, width)
    local rows = {}
    local maxW = math.max(8, math.floor(width * 0.75))
    local list = db.msgs[id] or {}
    local lastMine
    for i, m in ipairs(list) do
        if m.mine then lastMine = i end
    end
    for i, m in ipairs(list) do
        local prev = list[i - 1]
        if prev and prev.mine ~= m.mine then rows[#rows + 1] = { blank = true } end
        local lines = ui.wrap(m.text, maxW - 2)
        local bw = 0
        for _, l in ipairs(lines) do bw = math.max(bw, #l) end
        for _, l in ipairs(lines) do
            rows[#rows + 1] = { text = " " .. ui.pad(l, bw) .. " ", mine = m.mine }
        end
        if m.mine and (i == lastMine or m.status ~= "ok") then
            local st = m.status == "ok" and "Dostarczono" or (m.status == "wysylanie" and "Wysylanie..."
                or "Nie dostarczono - ponow")
            rows[#rows + 1] = { note = st, mine = true, failed = m.status == "blad", msg = m }
        end
    end
    return rows
end

local function draw()
    W, H = term.getSize()
    hb:clear()
    ui.fill(1, 1, W, H, th.bg)
    listW = (W >= 36) and math.min(14, math.floor(W / 3)) or 0
    local cx = listW + 1                       -- poczatek rozmowy
    local cw = W - listW

    -- pasek gorny
    ui.fill(1, 1, W, 1, th.panel)
    if listW > 0 then ui.write(2, 1, "Rozmowy", th.panelText, th.panel) end
    local title = current and db.contacts[current] and db.contacts[current].name or "Wiadomosci"
    ui.center(1, ui.trunc(title, cw - 14), th.panelText, th.panel, cx, cw - 12)
    local bx = W - 11
    bx = bx + ui.button(hb, "new", bx, 1, "+", "primary") + 1
    ui.button(hb, "search", bx, 1, "Szukaj", "flat")
    if listW == 0 and current then ui.button(hb, "back", 1, 1, "<", "flat") end

    -- lista rozmow
    if listW > 0 or not current then
        local lw = listW > 0 and listW or W
        if listW > 0 then ui.fill(1, 2, lw, H - 1, th.muted) end
        local y = 2
        for _, e in ipairs(sortedContacts()) do
            if y > H then break end
            local sel = e.id == current
            local unread = (e.c.unread or 0) > 0
            local bg = sel and th.select or (listW > 0 and th.muted or th.bg)
            local fg = sel and th.selectText or th.fg
            ui.write(1, y, ui.pad(" " .. e.c.name, lw), fg, bg)
            if unread then
                local badge = " " .. e.c.unread .. " "
                ui.write(lw - #badge + 1, y, badge, colors.white, colors.blue)
            end
            hb:add("contact", 1, y, lw, 1, e.id)
            y = y + 1
        end
        if not next(db.contacts) then
            local msg = hasModem and "Kliknij Szukaj albo +" or "Brak modemu"
            ui.write(2, 3, ui.trunc(msg, lw - 2), th.mutedText, listW > 0 and th.muted or th.bg)
        end
        if listW == 0 then
            if status then ui.write(1, H, ui.trunc(status, W), th.mutedText, th.bg) end
            term.setCursorBlink(false)
            return
        end
    end

    -- rozmowa
    local top, bottom = 2, H - 2
    if not current then
        ui.center(math.floor(H / 2), "Wybierz rozmowe", th.mutedText, th.bg, cx, cw)
        if status then ui.center(math.floor(H / 2) + 1, ui.trunc(status, cw - 2), th.mutedText, th.bg, cx, cw) end
        term.setCursorBlink(false)
        return
    end
    local rows = buildRows(current, cw - 2)
    local visible = bottom - top + 1
    scroll = math.max(0, math.min(scroll, #rows - visible))
    local first = #rows - visible - scroll + 1
    for r = 1, visible do
        local row = rows[first + r - 1]
        local y = top + r - 1
        if row and not row.blank then
            if row.note then
                local text = ui.trunc(row.note, cw - 2)
                ui.write(W - #text, y, text, row.failed and th.error or th.mutedText, th.bg)
                if row.failed then hb:add("retry", W - #text, y, #text, 1, row.msg) end
            elseif row.mine then
                ui.write(W - #row.text, y, row.text, C.mineText, C.mine)
            else
                ui.write(cx + 1, y, row.text, C.theirsText, C.theirs)
            end
        end
    end

    -- pole wiadomosci
    if status then ui.write(cx + 1, H - 1, ui.trunc(status, cw - 2), th.mutedText, th.bg) end
    local fw = cw - 10
    ui.fill(cx + 1, H, fw, 1, th.field)
    local off = math.max(0, inputPos - fw + 1)
    local shown = input:sub(off + 1, off + fw - 1)
    if input == "" then
        ui.write(cx + 2, H, ui.trunc("Wiadomosc", fw - 2), th.mutedText, th.field)
    else
        ui.write(cx + 2, H, shown, th.fieldText, th.field)
    end
    hb:add("field", cx + 1, H, fw, 1)
    ui.button(hb, "send", W - 7, H, "Wyslij", "primary", not hasModem)
    term.setCursorPos(cx + 2 + inputPos - 1 - off, H)
    term.setTextColor(th.fieldText)
    term.setCursorBlink(true)
end

-- ---------------------------------------------------------------------
-- Akcje
-- ---------------------------------------------------------------------
local function openChat(id)
    current = id
    scroll = 0
    local c = db.contacts[id]
    if c then c.unread = 0 end
    status = nil
    save()
end

local function sendInput()
    local text = input:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" or not current then return end
    if not hasModem then
        status = "Brak modemu"
        return
    end
    local m = { id = newId(), text = text, mine = true, time = os.epoch("utc") }
    addMessage(current, m)
    send(current, m)
    input, inputPos, scroll = "", 1, 0
    save()
end

local function newChat()
    local id = ui.prompt("Nowa rozmowa", "Numer (ID) komputera:", "")
    id = id and tonumber(id)
    if not id then return end
    if id == me then
        status = "To jest ten komputer (#" .. me .. ")"
        return
    end
    contact(tostring(id))
    openChat(tostring(id))
end

local function typeText(text)
    text = text:gsub("[\r\n]", " ")
    input = input:sub(1, inputPos - 1) .. text .. input:sub(inputPos)
    inputPos = inputPos + #text
end

local function onKey(k)
    if k == keys.enter or k == keys.numPadEnter then sendInput()
    elseif k == keys.backspace then
        if inputPos > 1 then
            input = input:sub(1, inputPos - 2) .. input:sub(inputPos)
            inputPos = inputPos - 1
        end
    elseif k == keys.delete then input = input:sub(1, inputPos - 1) .. input:sub(inputPos + 1)
    elseif k == keys.left then inputPos = math.max(1, inputPos - 1)
    elseif k == keys.right then inputPos = math.min(#input + 1, inputPos + 1)
    elseif k == keys.home then inputPos = 1
    elseif k == keys["end"] then inputPos = #input + 1
    elseif k == keys.up or k == keys.down then
        -- przelaczanie rozmow strzalkami
        local list = sortedContacts()
        for i, e in ipairs(list) do
            if e.id == current then
                local n = list[i + (k == keys.up and -1 or 1)]
                if n then openChat(n.id) end
                return
            end
        end
        if list[1] then openChat(list[1].id) end
    elseif k == keys.pageUp then scroll = scroll + 5
    elseif k == keys.pageDown then scroll = math.max(0, scroll - 5)
    end
end

-- ---------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------
math.randomseed(os.epoch("utc") + me)
load()
local list = sortedContacts()
if list[1] then openChat(list[1].id) end
if hasModem then
    search()
else
    status = "Brak modemu - podlacz modem do komputera"
end

while true do
    draw()
    local ev = table.pack(os.pullEvent())
    local name = ev[1]
    if name == "rednet_message" and ev[4] == PROTO then
        onNetwork(ev[2], ev[3])
    elseif name == "timer" then
        if pending[ev[2]] then
            local p = pending[ev[2]]
            pending[ev[2]] = nil
            if p.msg.status == "wysylanie" then
                p.msg.status = "blad"
                save()
            end
        elseif ev[2] == searchTimer then
            searchTimer = nil
            local n = 0
            for _ in pairs(db.contacts) do n = n + 1 end
            if n > 0 then
                status = nil
            else
                status = "Nikogo nie znaleziono - druga osoba musi miec otwarte Wiadomosci"
            end
        end
    elseif name == "mouse_click" then
        local id, data = hb:test(ev[3], ev[4])
        if id == "contact" then openChat(data)
        elseif id == "new" then newChat()
        elseif id == "search" then search()
        elseif id == "back" then current = nil
        elseif id == "send" then sendInput()
        elseif id == "retry" and current then send(current, data)
        elseif id == "field" then
            inputPos = math.max(1, math.min(#input + 1, ev[3] - (listW + 2) + 1))
        end
    elseif name == "mouse_scroll" then
        scroll = math.max(0, scroll - ev[2])
    elseif name == "char" then
        typeText(ev[2])
    elseif name == "paste" then
        typeText(ev[2])
    elseif name == "key" then
        onKey(ev[2])
    elseif name == "peripheral" or name == "peripheral_detach" then
        hasModem = openModems()
        status = (not hasModem) and "Brak modemu - podlacz modem do komputera" or nil
    elseif name == "iskra_focus" and ev[2] and current and db.contacts[current] then
        db.contacts[current].unread = 0
    end
end
