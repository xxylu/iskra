-- NexiOS - tail: ostatnie linie plikow (domyslnie 10)
--   tail [-n N] [-c N] [-f] [-q] [plik...]      tail -5 plik  (to samo co -n 5)
--   -n N   ostatnie N linii; -n +N - od linii N do konca
--   -c N   ostatnie N bajtow
--   -f     sledzi plik: wypisuje nowe linie, gdy sie pojawia (Ctrl+T konczy)
--   -q     bez naglowkow "==> plik <==" przy kilku plikach
--   Przyklady: tail log.txt   tail -n +2 dane.csv   tail -f /tmp/log.txt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "fqv", values = "nc", digits = true,
    long = { lines = "n", bytes = "c", follow = "f", quiet = "q", silent = "q", verbose = "v" },
})
if not o then return U.exit() end
local n, fromStart = o["#"] or 10, false
if o.n then
    fromStart = o.n:sub(1, 1) == "+"
    n = U.number(fromStart and o.n:sub(2) or o.n, "linii")
    if not n then return U.exit() end
    n = math.abs(n)
end
local bytes = o.c and U.number(o.c, "bajtow")
if o.c and not bytes then return U.exit() end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local sizes = {}
for k, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        if (#srcs > 1 and not o.q) or o.v then
            if k > 1 then print() end
            print("==> " .. (src.stdin and "dane z potoku" or src.name) .. " <==")
        end
        if bytes then
            local part = s:sub(math.max(1, #s - math.abs(bytes) + 1))
            write(part)
            if not U.piped and part ~= "" and part:sub(-1) ~= "\n" then print() end
        else
            local L = U.lines(s)
            local first = fromStart and math.max(1, n) or math.max(1, #L - n + 1)
            for i = first, #L do print(L[i]) end
        end
        sizes[k] = #s
    end
end

-- -f: dopisywane linie (co pol sekundy)
if o.f then
    local last = nil
    while true do
        os.sleep(0.5)
        for k, src in ipairs(srcs) do
            if not src.stdin and sizes[k] and fs.exists(src.path) then
                local size = fs.getSize(src.path)
                if size ~= sizes[k] then
                    local s = U.read(src.path) or ""
                    if #srcs > 1 and last ~= k then print("==> " .. src.name .. " <==") end
                    last = k
                    if #s < sizes[k] then
                        printError(U.name .. ": " .. src.name .. ": plik obciety")
                        write(s)
                    else
                        write(s:sub(sizes[k] + 1))
                    end
                    sizes[k] = #s
                end
            end
        end
    end
end
U.exit()
