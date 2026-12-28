-- NexiOS - printenv: zmienne linii polecen ($HOME, $USER, $PWD...)
--   printenv            wszystkie zmienne (NAZWA=wartosc)
--   printenv NAZWA...   wartosci podanych zmiennych
--   W linii polecen: echo $HOME, cd $HOME/Pulpit, ls ${PWD}.
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {})
if not o then return U.exit() end
local V = U.vars()
V["?"] = nil
if #args == 0 or U.name == "env" then
    local names = {}
    for k in pairs(V) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do print(k .. "=" .. V[k]) end
    return
end
for _, a in ipairs(args) do
    if V[a] then print(V[a]) else U.ok = false end
end
U.exit()
