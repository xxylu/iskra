-- NexiOS - rm: usuwa pliki i katalogi (na zawsze, bez kosza)
--   rm [-r] [-f] [-i] [-d] [-v] sciezka...
--   -r, -R  usuwa katalogi z cala zawartoscia     -d  usuwa puste katalogi
--   -f      bez bledow o brakujacych plikach       -i  pyta przed kazdym usunieciem
--   -v      wypisuje, co usuwa
--   Do kosza przenosi pliki menedzer Pliki. Katalogu glownego / rm nie usunie.
--   Program CraftOS: delete.   Przyklady: rm notatka.txt   rm -r stary_projekt   rm *.tmp
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "rRfidv",
    long = { recursive = "r", force = "f", interactive = "i", dir = "d", verbose = "v" },
})
if not o then return U.exit() end
local rec = o.r or o.R
if #args == 0 then
    if not o.f then
        U.err("brak plikow")
        U.hint()
    end
    return U.exit()
end
local kbRead = (U.pipe and U.pipe.read) or read

for _, s in ipairs(U.expand(args)) do
    local p = s.path
    if not fs.exists(p) then
        if not o.f then U.err("nie mozna usunac '" .. s.name .. "': nie ma takiego pliku ani katalogu") end
    elseif p == "" then
        U.err("nie usune katalogu glownego /")
    elseif fs.isDir(p) and not rec and not (o.d and #fs.list(p) == 0) then
        U.err("nie mozna usunac '" .. s.name .. "': jest katalogiem (usuniecie katalogu: rm -r)")
    else
        local go = true
        if o.i then
            write(U.name .. ": usunac " .. (fs.isDir(p) and "katalog" or "plik") .. " '" .. s.name .. "'? (t/n) ")
            local a = (kbRead() or ""):lower()
            go = a:sub(1, 1) == "t" or a:sub(1, 1) == "y"
        end
        if go then
            local ok, e = pcall(fs.delete, p)
            if not ok then
                U.err("nie mozna usunac '" .. s.name .. "': " .. U.fsErr(e))
            elseif o.v then
                print("usunieto '" .. s.name .. "'")
            end
        end
    end
end
U.exit()
