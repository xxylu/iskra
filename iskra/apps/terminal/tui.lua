--[[
  NexiOS - Terminal: zwykly shell CraftOS w oknie (wersja tekstowa - bez trybu graficznego).

  Uzycie: terminal [--hold] [polecenie...]
    bez argumentow  - interaktywny shell (startuje w katalogu domowym)
    polecenie       - uruchamia polecenie i zamyka okno
    --hold          - po zakonczeniu polecenia czeka na klawisz
    /sciezka/plik   - (z "Otworz za pomoca") uruchamia program i czeka
    /sciezka/folder - interaktywny shell w tym folderze

  W terminalu dzialaja tez polecenia systemu: ps, kill, open, sudo, su,
  whoami, passwd, useradd, userdel, users.
  "bg <program>" i "fg <program>" otwieraja program w nowym oknie.
]]

local args = { ... }
local hold = false
if args[1] == "--hold" then
    hold = true
    table.remove(args, 1)
end
-- plik przekazany przez pulpit / menedzer plikow: uruchom go;
-- folder (np. z Code - F4): interaktywny shell w tym folderze
local startDir
if #args == 1 and args[1]:sub(1, 1) == "/" and fs.isDir(args[1]) then
    startDir = fs.combine(args[1], "")
    args = {}
elseif #args == 1 and args[1]:sub(1, 1) == "/" and fs.exists(args[1]) and not fs.isDir(args[1]) then
    local ext = (args[1]:match("%.([%w_]+)$") or ""):lower()
    if ext == "cpp" or ext == "cc" or ext == "c" then
        args = { "cpp", '"' .. args[1] .. '"' }   -- program w C/C++ (bin/cpp.lua)
    else
        args = { '"' .. args[1] .. '"' }
    end
    hold = true
end

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)

-- Nowy shell dostaje "rodzica" (sciezki, aliasy) i nasze multishell,
-- wiec bg/fg/shell.openTab otwieraja okna na pulpicie. Interaktywny
-- shell zaczyna w katalogu domowym uzytkownika.
local home = startDir or (gui.home and gui.home() or "/")
local parent = setmetatable({
    dir = function() return fs.combine(home, "") end,
}, { __index = shell })
if #args == 0 then
    term.setTextColor(colors.yellow)
    print("NexiOS " .. iskra.version .. " - uzytkownik " .. kernel.whoami())
    term.setTextColor(colors.white)
end
-- "polecenie &" uruchamia w tle (zamiana linii na "bgrun polecenie")
local withJobs = dofile(fs.combine(iskra.root, "lib/jobs.lua"))
if #args > 0 and withJobs.rewrite then
    local line = table.concat(args, " ")
    local cmd = withJobs.rewrite(line)
    if cmd ~= line then args = { cmd } end
end
os.run(withJobs.env({ shell = parent, multishell = multishell }, read), "/rom/programs/shell.lua", table.unpack(args))

if hold then
    term.setCursorBlink(false)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.yellow)
    if term.getCursorPos() > 1 then print() end
    write("[Koniec - nacisnij klawisz]")
    repeat
        local ev = os.pullEvent()
    until ev == "key" or ev == "mouse_click"
end
