-- NexiOS - echo: wypisuje tekst
--   echo [-n] [-e] tekst...
--   -n  bez przejscia do nowej linii      -e  rozumie \n \t \\ w tekscie
--   Przyklady: echo Witaj   echo "pierwsza linia" > plik.txt   echo $HOME   echo -e "a\nb"
local args = { ... }
local newline, escapes = true, false
while args[1] and args[1]:match("^%-[neE]+$") do
    local f = table.remove(args, 1)
    if f:find("n", 1, true) then newline = false end
    if f:find("e", 1, true) then escapes = true end
    if f:find("E", 1, true) then escapes = false end
end
local text = table.concat(args, " ")
if escapes then
    local map = { n = "\n", t = "\t", ["\\"] = "\\", a = "\a", r = "\r", ["0"] = "\0" }
    local cut = text:find("\\c", 1, true)
    if cut then
        text = text:sub(1, cut - 1)
        newline = false
    end
    text = text:gsub("\\(.)", function(c) return map[c] or ("\\" .. c) end)
end
write(text)
if newline then print() end
