-- NexiOS - man: pomoc do polecen
--   man                 lista polecen NexiOS z opisami
--   man polecenie       opis i opcje polecenia (to samo co: polecenie --help)
--   man -k slowo        polecenia, w ktorych opisie jest slowo
--   Linie polecen: potoki |, przekierowania > >> < 2>, &&, ||, ;, ~, $HOME - man sh.
--   Programy CraftOS (edit, lua, paint...) maja pomoc w poleceniu help.
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, { values = "k", long = { apropos = "k" } })
if not o then return U.exit() end
local BIN = fs.combine(iskra.root, "bin")

-- tekst na ekranie przez less (gdy dluzszy niz ekran), w potoku - wprost
local function show(lines, title)
    local _, h = term.getSize()
    if U.piped or #lines < h then
        for _, l in ipairs(lines) do print(l) end
        return
    end
    if not fs.isDir("tmp") then pcall(fs.makeDir, "tmp") end
    local tmp = "/tmp/man-" .. tostring(iskra.kernel.getpid() or 0) .. ".txt"
    local ok = U.write(tmp:sub(2), table.concat(lines, "\n") .. "\n")
    if not ok then
        for _, l in ipairs(lines) do print(l) end
        return
    end
    shell.execute("less", "--title=" .. (title or "man"), tmp)
    pcall(fs.delete, tmp)
end

local function commands()
    local list = {}
    for _, f in ipairs(fs.list(BIN)) do
        if f:match("%.lua$") then
            local name = f:gsub("%.lua$", "")
            local head = U.header(fs.combine(BIN, f))
            local desc = (head[1] or ""):match("^[^:]*:%s*(.*)$") or ""
            list[#list + 1] = { name = name, desc = desc }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

local SH = {
    "sh: linia polecen w terminalu NexiOS",
    "  a | b           wyjscie a trafia na wejscie b (np. ls | grep lua)",
    "  a > plik        wyjscie do pliku; >> - dopisanie na koncu pliku",
    "  a < plik        wejscie z pliku (np. sort < imiona.txt)",
    "  a 2> plik       bledy do pliku (2>> - dopisanie); 2>&1 - bledy razem z wyjsciem",
    "  /dev/null       nigdzie (np. ls brak 2> /dev/null)",
    "  a ; b           po kolei      a && b - b po sukcesie a      a || b - b po bledzie a",
    "  a &             w tle (lista: jobs, zatrzymanie: kill PID)",
    "  'tekst'         doslownie      \"tekst\" - ze zmiennymi      \\x - znak x doslownie",
    "  ~  ~/Pulpit     katalog domowy (~jan - katalog uzytkownika jan)",
    "  $HOME $USER $PWD $HOSTNAME $PATH $?   zmienne (lista: printenv)",
    "  Tab podpowiada polecenia i pliki, strzalki - poprzednie polecenia.",
}

if o.k then
    local q = o.k:lower()
    local any = false
    for _, c in ipairs(commands()) do
        if (c.name .. " " .. c.desc):lower():find(q, 1, true) then
            print(c.name .. " - " .. c.desc)
            any = true
        end
    end
    if not any then
        U.err("nic nie pasuje do '" .. o.k .. "'")
    end
    return U.exit()
end

if #args == 0 then
    local list = commands()
    local w = 0
    for _, c in ipairs(list) do w = math.max(w, #c.name) end
    local lines = { "Polecenia NexiOS (szczegoly: man polecenie albo polecenie --help):", "" }
    for _, c in ipairs(list) do lines[#lines + 1] = "  " .. c.name .. (" "):rep(w - #c.name + 2) .. c.desc end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Linia polecen (potoki, przekierowania): man sh"
    lines[#lines + 1] = "Programy CraftOS (edit, lua, paint, list...): help"
    show(lines)
    return
end

for k, name in ipairs(args) do
    if k > 1 then print() end
    local file = fs.combine(BIN, name .. ".lua")
    if name == "sh" or name == "shell" or name == "bash" then
        show(SH, "man sh")
    elseif fs.exists(file) then
        show(U.header(file), "man " .. name)
    else
        local topic = help and help.lookup(name)
        if topic then
            local s = U.read(topic)
            show(s and U.lines(s) or {}, "man " .. name)
        else
            U.err("brak pomocy dla '" .. name .. "'")
        end
    end
end
U.exit()
