-- NexiOS - uname: nazwa i wersja systemu
--   uname [-a] [-s] [-n] [-r] [-v] [-m] [-o]
--   -s  nazwa systemu (domyslnie)    -n  nazwa komputera    -r  wersja    -v  nazwa wydania
--   -m  komputer (CraftOS-PC albo ComputerCraft)    -o  system pod spodem (CraftOS)    -a  wszystko
local U = iskra and loadfile(fs.combine(iskra.root, "lib/coreutils.lua"), nil, _ENV or getfenv(1))
if not U then printError("Ten program dziala tylko w NexiOS.") return end
U = U()

local o, args = U.parse({ ... }, {
    flags = "asnrvmoip",
    long = {
        all = "a", ["kernel-name"] = "s", nodename = "n", ["kernel-release"] = "r",
        ["kernel-version"] = "v", machine = "m", ["operating-system"] = "o",
    },
})
if not o then return U.exit() end
if #args > 0 then
    U.err("nieznany argument '" .. args[1] .. "'")
    U.hint()
    return U.exit()
end
-- numer wersji i nazwa wydania z pliku .version (np. "1.0.9 Vanguard")
local release, name = tostring(iskra.version or ""), nil
local h = fs.open(fs.combine(fs.getDir(iskra.root), ".version"), "rb")
if h then
    local head = (h.readLine() or ""):gsub("^\239\187\191", ""):gsub("^%s*%[?(.-)%]?%s*$", "%1")
    h.close()
    local v, n = head:match("^[vV]?(%d[%d%.]*)%s*(.-)%s*$")
    if v then release, name = v:gsub("%.+$", ""), n:gsub("^[%-:(]%s*", ""):gsub("%)$", "") end
end
local host = type(_HOST) == "string" and _HOST or ""
local machine = host:find("CraftOS%-PC") and "craftos-pc" or "computercraft"
local parts = {}
local function add(flag, value)
    if o.a or o[flag] then parts[#parts + 1] = value end
end
add("s", "NexiOS")
add("n", U.hostname())
add("r", release)
add("v", (name and name ~= "") and name or "-")
add("m", machine)
add("o", os.version and os.version() or "CraftOS")
if #parts == 0 then parts[1] = "NexiOS" end
print(table.concat(parts, " "))
