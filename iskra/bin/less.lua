-- NexiOS - less: przegladanie tekstu strona po stronie
--   less [-N] [-S] [plik...]      polecenie | less
--   -N  numery linii      -S  dlugie linie obciete (bez zawijania)
--   Klawisze: strzalki, PgUp/PgDn, spacja - strona dalej, b - strona wstecz, Enter - linia,
--   g/G - poczatek/koniec, /tekst - szukaj (n - nastepne, N - poprzednie), kolko myszy, q - koniec
--   Tekst krotszy niz ekran jest po prostu wypisywany.
--   Przyklady: less notatki.txt   ls -lR / | less   man ls | less
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "NSFRX", values = "T",
    long = { ["LINE-NUMBERS"] = "N", ["chop-long-lines"] = "S", title = "T" },
})
if not o then return U.exit() end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local lines, title = {}, nil
for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        if #srcs > 1 then lines[#lines + 1] = "==> " .. src.name .. " <==" end
        for _, l in ipairs(U.lines(s)) do lines[#lines + 1] = l end
        title = title or (src.stdin and "(potok)" or src.name)
    end
end
if #srcs > 1 then title = #srcs .. " plikow" end
title = o.T or title

-- w srodku potoku albo do pliku - jak cat
if U.piped then
    for _, l in ipairs(lines) do print(l) end
    return U.exit()
end

local function tabs(l)
    if not l:find("\t", 1, true) then return l end
    local out = {}
    for c in l:gmatch(".") do
        if c == "\t" then
            out[#out + 1] = (" "):rep(4 - (#table.concat(out) % 4))
        else
            out[#out + 1] = c
        end
    end
    return table.concat(out)
end

local w, h = term.getSize()
local rows
local function build()
    rows = {}
    for i, l in ipairs(lines) do
        l = tabs(l)
        if o.N then l = ("%5d "):format(i) .. l end
        if o.S or #l <= w then
            rows[#rows + 1] = { l:sub(1, w), i }
        else
            for p = 1, #l, w do rows[#rows + 1] = { l:sub(p, p + w - 1), i } end
        end
    end
end
build()

-- miesci sie na ekranie: wypisz i koniec
if #rows <= h - 1 then
    for _, r in ipairs(rows) do print(r[1]) end
    return U.exit()
end

local kbRead = (U.pipe and U.pipe.read) or read
local top, status, query, hit = 1, nil, nil, nil
local function page() return math.max(1, h - 1) end
local function maxTop() return math.max(1, #rows - page() + 1) end
local function scroll(d) top = math.max(1, math.min(maxTop(), top + d)) end

local function draw()
    term.setBackgroundColor(colors.black)
    for y = 1, page() do
        term.setCursorPos(1, y)
        term.clearLine()
        local r = rows[top + y - 1]
        if r then
            term.setTextColor(colors.white)
            term.write(r[1])
            -- znalezione miejsca w odwroconych kolorach
            if query and query ~= "" then
                local low, q = r[1]:lower(), query:lower()
                local s = low:find(q, 1, true)
                while s do
                    term.setCursorPos(s, y)
                    term.setBackgroundColor(colors.white)
                    term.setTextColor(colors.black)
                    term.write(r[1]:sub(s, s + #q - 1))
                    s = low:find(q, s + #q, true)
                end
                term.setBackgroundColor(colors.black)
                term.setTextColor(colors.white)
            end
        else
            term.setTextColor(colors.gray)
            term.write("~")
        end
    end
    term.setCursorPos(1, h)
    term.setBackgroundColor(colors.lightGray)
    term.setTextColor(colors.black)
    term.clearLine()
    local info = status
    if not info then
        local last = math.min(#rows, top + page() - 1)
        local pct = math.floor(last / #rows * 100 + 0.5)
        info = title .. "  " .. top .. "-" .. last .. "/" .. #rows .. (last >= #rows and "  (KONIEC)" or ("  " .. pct .. "%"))
            .. "  q - koniec"
    end
    term.write(info:sub(1, w))
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
end

-- szuka od wiersza from w kierunku step (1 - w dol, -1 - w gore)
local function search(from, step)
    if not query or query == "" then return end
    local q = query:lower()
    local i = from
    while i >= 1 and i <= #rows do
        if rows[i][1]:lower():find(q, 1, true) then
            hit = i
            top = math.max(1, math.min(maxTop(), i))
            return
        end
        i = i + step
    end
    status = "Nie znaleziono: " .. query
end

term.setCursorBlink(false)
while true do
    draw()
    local ev = { os.pullEventRaw() }
    local e = ev[1]
    -- komunikat (np. "Nie znaleziono") do nastepnego klawisza
    if e == "char" or e == "key" or e == "mouse_scroll" then status = nil end
    if e == "terminate" then
        break
    elseif e == "char" then
        local c = ev[2]
        if c == "q" or c == "Q" then
            break
        elseif c == " " or c == "f" then
            scroll(page())
        elseif c == "b" then
            scroll(-page())
        elseif c == "j" or c == "e" then
            scroll(1)
        elseif c == "k" or c == "y" then
            scroll(-1)
        elseif c == "d" then
            scroll(math.floor(page() / 2))
        elseif c == "u" then
            scroll(-math.floor(page() / 2))
        elseif c == "g" or c == "<" then
            top = 1
        elseif c == "G" or c == ">" then
            top = maxTop()
        elseif c == "/" then
            term.setCursorPos(1, h)
            term.setBackgroundColor(colors.black)
            term.setTextColor(colors.white)
            term.clearLine()
            term.write("/")
            term.setCursorBlink(true)
            local q = kbRead()
            term.setCursorBlink(false)
            if q and q ~= "" then query = q end
            search(top, 1)
        elseif c == "n" or c == "N" then
            -- od ostatniego trafienia, jesli jest na ekranie
            local seen = hit and hit >= top and hit < top + page()
            if c == "n" then search((seen and hit or top) + 1, 1) else search((seen and hit or top) - 1, -1) end
        end
    elseif e == "key" then
        local k = ev[2]
        if k == keys.down or k == keys.enter then
            scroll(1)
        elseif k == keys.up then
            scroll(-1)
        elseif k == keys.pageDown then
            scroll(page())
        elseif k == keys.pageUp then
            scroll(-page())
        elseif k == keys.home then
            top = 1
        elseif k == keys["end"] then
            top = maxTop()
        end
    elseif e == "mouse_scroll" then
        scroll(ev[2] * 3)
    elseif e == "term_resize" then
        w, h = term.getSize()
        build()
        scroll(0)
    end
end
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
U.exit()
