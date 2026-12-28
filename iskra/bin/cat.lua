-- NexiOS - cat: wypisuje zawartosc plikow
--   cat [-n] [-b] [-s] [-A] [plik...]
--   -n  numeruje wszystkie linie         -b  numeruje niepuste linie
--   -s  laczy kolejne puste linie w jedna
--   -A  pokazuje tabulatory (^I) i konce linii ($)
--   Bez plikow (albo plik "-") - dane z potoku.
--   Przyklady: cat notatki.txt   cat -n *.lua   ls | cat -n   cat a.txt b.txt > razem.txt
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, files = U.parse({ ... }, {
    flags = "nbsA",
    long = { number = "n", ["number-nonblank"] = "b", ["squeeze-blank"] = "s", ["show-all"] = "A" },
})
if not o then return U.exit() end
local srcs = U.sources(files)
if not srcs then return U.exit() end

local plain = not (o.n or o.b or o.s or o.A)
local n, blank = 0, false
for _, src in ipairs(srcs) do
    local s = U.content(src)
    if s then
        if plain and U.piped then
            write(s)   -- w potoku i do pliku - dokladnie tak, jak w pliku
        else
            for _, l in ipairs(U.lines(s)) do
                local empty = l == ""
                if not (o.s and empty and blank) then
                    if o.A then l = l:gsub("\t", "^I") .. "$" end
                    if (o.b and not empty) or (o.n and not o.b) then
                        n = n + 1
                        print(("%6d  %s"):format(n, l))
                    else
                        print(l)
                    end
                end
                blank = empty
            end
        end
    end
end
U.exit()
