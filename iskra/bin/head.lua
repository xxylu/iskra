-- NexiOS - head: pierwsze linie plikow (domyslnie 10)
--   head [-n N] [-c N] [-q] [plik...]      head -5 plik  (to samo co -n 5)
--   -n N   pierwsze N linii; -n -N - wszystko poza ostatnimi N liniami
--   -c N   pierwsze N bajtow
--   -q     bez naglowkow "==> plik <==" przy kilku plikach
--   Przyklady: head log.txt   head -n 3 *.txt   ls -l | head -5
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "qv", values = "nc", digits = true,
    long = { lines = "n", bytes = "c", quiet = "q", silent = "q", verbose = "v" },
})
if not o then return U.exit() end
local n = o["#"] or 10
if o.n then
    n = U.number(o.n, "linii")
    if not n then return U.exit() end
end
local bytes = o.c and U.number(o.c, "bajtow")
if o.c and not bytes then return U.exit() end
local srcs = U.sources(files)
if not srcs then return U.exit() end

for k, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        if (#srcs > 1 and not o.q) or o.v then
            if k > 1 then print() end
            print("==> " .. (src.stdin and "dane z potoku" or src.name) .. " <==")
        end
        if bytes then
            local part = bytes >= 0 and s:sub(1, bytes) or s:sub(1, math.max(0, #s + bytes))
            write(part)
            if not U.piped and part ~= "" and part:sub(-1) ~= "\n" then print() end
        else
            local L = U.lines(s)
            local last = n >= 0 and math.min(n, #L) or math.max(0, #L + n)
            for i = 1, last do print(L[i]) end
        end
    end
end
U.exit()
